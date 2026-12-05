package storage

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	v4 "github.com/aws/aws-sdk-go-v2/aws/signer/v4"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	s3types "github.com/aws/aws-sdk-go-v2/service/s3/types"
	"github.com/cockroachdb/errors"
)

// presignURLTTL bounds how long a client has to *initiate* the request.
// S3 validates the signature at request start. Once the transfer begins
// in-window it can run as long as needed. Because we serve presigned URLs
// via a 307 redirect, the client follows immediately, so there is no idle
// gap to budget for. Keep this short so a leaked URL has limited utility.
const presignURLTTL = 60 * time.Second

// noSuchBucketCode is how S3 services name a missing bucket in their error
// documents.
const noSuchBucketCode = "NoSuchBucket"

// s3ErrorCodePattern finds the Code element of an S3 error document, whatever
// element the service wraps the fields in.
var s3ErrorCodePattern = regexp.MustCompile(`(?s)<Code>\s*(.*?)\s*</Code>`)

var _ Presigner = (*S3PresignBackend)(nil)
var _ BucketChecker = (*S3PresignBackend)(nil)

type S3PresignBackend struct {
	scheme        string
	bucket        string
	endpoint      string
	client        *s3.Client
	presignClient *s3.PresignClient
}

func (*S3PresignBackend) Type() Type { return TypeS3Presign }

func (b *S3PresignBackend) Scheme() string { return b.scheme }

// NewS3PresignBackend constructs a Presigner backed by an S3-compatible
// service (AWS S3, MinIO, Cloudflare R2). Credentials are supplied directly
// to avoid implicit AWS_* env / ~/.aws/config lookups. The scheme is the URI
// prefix used to form canonical object locations and must end with "://".
//
// region accepts "auto" for S3-compatible services that ignore regions
// (MinIO, R2); real AWS S3 needs its actual region, e.g. "us-east-1".
// pathStyle selects path-style addressing ("<endpoint>/<bucket>/<key>");
// leave it on for MinIO/R2 and off for AWS virtual-hosted buckets.
func NewS3PresignBackend(scheme, bucket, accessKeyID, secretAccessKey, endpoint, region string, pathStyle bool) (*S3PresignBackend, error) {
	if bucket == "" {
		return nil, errors.New("BUCKET is required")
	}
	if accessKeyID == "" {
		return nil, errors.New("ACCESS_KEY_ID is required")
	}
	if secretAccessKey == "" {
		return nil, errors.New("SECRET_ACCESS_KEY is required")
	}
	if endpoint == "" {
		return nil, errors.New("ENDPOINT is required")
	}
	if _, err := url.Parse(endpoint); err != nil {
		return nil, errors.Wrapf(err, "parse endpoint %q", endpoint)
	}
	if region == "" {
		region = "auto"
	}

	client := s3.NewFromConfig(aws.Config{
		Region:      region,
		Credentials: credentials.NewStaticCredentialsProvider(accessKeyID, secretAccessKey, ""),
	}, func(o *s3.Options) {
		o.BaseEndpoint = aws.String(endpoint)
		o.UsePathStyle = pathStyle
	})
	return newS3PresignBackendWithClient(client, scheme, bucket, endpoint), nil
}

func newS3PresignBackendWithClient(client *s3.Client, scheme, bucket, endpoint string) *S3PresignBackend {
	return &S3PresignBackend{
		scheme:        scheme,
		bucket:        bucket,
		endpoint:      endpoint,
		client:        client,
		presignClient: s3.NewPresignClient(client),
	}
}

// URI returns the canonical {scheme}{bucket}/{oid} location. Pure function,
// safe to call without I/O.
func (b *S3PresignBackend) URI(oid string) string {
	return b.scheme + b.bucket + "/" + oid
}

// PresignPut returns a presigned PUT URL that pins the body's SHA-256 to oid
// via x-amz-checksum-sha256, so the backend server-side validates the upload
// and rejects mismatches with HTTP 400 BadDigest. Content-Length is also
// included so the size is signed.
//
// Note: x-amz-content-sha256 cannot be used here. AWS sigv4 mandates
// UNSIGNED-PAYLOAD as the canonical-request HashedPayload for query-string
// presigned URLs (S3 sigv4-query-string-auth spec), so signing the body hash
// into x-amz-content-sha256 produces a signature that S3 rejects.
func (b *S3PresignBackend) PresignPut(ctx context.Context, oid string, size int64) (string, map[string]string, error) {
	rawOID, err := hex.DecodeString(oid)
	if err != nil {
		return "", nil, errors.Wrapf(err, "decode oid %q", oid)
	}
	checksumB64 := base64.StdEncoding.EncodeToString(rawOID)

	req, err := b.presignClient.PresignPutObject(ctx, &s3.PutObjectInput{
		Bucket:         aws.String(b.bucket),
		Key:            aws.String(oid),
		ContentLength:  aws.Int64(size),
		ChecksumSHA256: aws.String(checksumB64),
	}, func(o *s3.PresignOptions) {
		o.Expires = presignURLTTL
		o.Presigner = v4.NewSigner(func(so *v4.SignerOptions) {
			so.DisableURIPathEscaping = true
			// DisableHeaderHoisting keeps x-amz-checksum-sha256 as a signed
			// header instead of hoisting it to a query parameter, which is
			// what makes S3 enforce the checksum on PUT.
			// https://github.com/aws/aws-sdk-go-v2/issues/2610
			so.DisableHeaderHoisting = true
		})
	})
	if err != nil {
		return "", nil, errors.Wrap(err, "presign put object")
	}

	headers := map[string]string{
		"x-amz-checksum-sha256": checksumB64,
		"Content-Length":        strconv.FormatInt(size, 10),
	}
	return req.URL, headers, nil
}

// PresignGet returns a presigned GET URL. No headers are required: the URL
// alone is sufficient for retrieval.
func (b *S3PresignBackend) PresignGet(ctx context.Context, uri string) (string, error) {
	return b.presignGet(ctx, uri, s3.GetObjectInput{})
}

// PresignGetAttachment is PresignGet with the Content-Disposition signed
// into the URL as response-content-disposition: the object store answers the
// GET with that header, so a browser saves the object under a file name.
func (b *S3PresignBackend) PresignGetAttachment(ctx context.Context, uri, contentDisposition string) (string, error) {
	return b.presignGet(ctx, uri, s3.GetObjectInput{ResponseContentDisposition: aws.String(contentDisposition)})
}

func (b *S3PresignBackend) presignGet(ctx context.Context, uri string, input s3.GetObjectInput) (string, error) {
	key, err := b.keyFromURI(uri)
	if err != nil {
		return "", err
	}
	input.Bucket = aws.String(b.bucket)
	input.Key = aws.String(key)
	req, err := b.presignClient.PresignGetObject(ctx, &input, func(o *s3.PresignOptions) {
		o.Expires = presignURLTTL
	})
	if err != nil {
		return "", errors.Wrap(err, "presign get object")
	}
	return req.URL, nil
}

// CheckBucket asks the service whether the configured bucket exists. A HEAD
// answer carries no error document, so a missing bucket comes back as a
// plain NotFound; it is reported as ErrBucketNotFound, naming the bucket and
// the endpoint so the log says what is missing where.
func (b *S3PresignBackend) CheckBucket(ctx context.Context) error {
	_, err := b.client.HeadBucket(ctx, &s3.HeadBucketInput{
		Bucket: aws.String(b.bucket),
	})
	if err == nil {
		return nil
	}
	var notFound *s3types.NotFound
	if errors.As(err, &notFound) {
		return errors.Wrapf(ErrBucketNotFound, "bucket %q at %s: create it on the object store, or point BUCKET at an existing bucket", b.bucket, b.endpoint)
	}
	return errors.Wrapf(err, "check bucket %q at %s", b.bucket, b.endpoint)
}

// Head returns the object's size, or ErrNotFound if the object does not
// exist. A missing bucket is told apart as ErrBucketNotFound. Used at verify
// time to confirm the client's presigned upload landed.
func (b *S3PresignBackend) Head(ctx context.Context, uri string) (int64, error) {
	key, err := b.keyFromURI(uri)
	if err != nil {
		return 0, err
	}
	out, err := b.client.HeadObject(ctx, &s3.HeadObjectInput{
		Bucket: aws.String(b.bucket),
		Key:    aws.String(key),
	})
	if err != nil {
		var notFound *s3types.NotFound
		if errors.As(err, &notFound) {
			// Without an error document a missing bucket reads exactly like
			// a missing object; only the bucket itself can tell them apart.
			if bucketErr := b.CheckBucket(ctx); bucketErr != nil {
				return 0, bucketErr
			}
			return 0, errors.WithStack(ErrNotFound)
		}
		return 0, errors.Wrapf(err, "head object %q", key)
	}
	if out.ContentLength == nil {
		return 0, errors.Newf("missing Content-Length on head response for %q", key)
	}
	return *out.ContentLength, nil
}

// Delete removes the object. Returns nil if already absent.
func (b *S3PresignBackend) Delete(ctx context.Context, uri string) error {
	key, err := b.keyFromURI(uri)
	if err != nil {
		return err
	}
	// S3 DeleteObject is idempotent: deleting a missing key returns success.
	if _, err := b.client.DeleteObject(ctx, &s3.DeleteObjectInput{
		Bucket: aws.String(b.bucket),
		Key:    aws.String(key),
	}); err != nil {
		return errors.Wrapf(err, "delete object %q", key)
	}
	return nil
}

// keyFromURI extracts the object key from a {scheme}{bucket}/{key} URI. The
// bucket is asserted to match the configured backend's bucket so a stale URI
// from a different bucket can't accidentally read or write the wrong bytes.
func (b *S3PresignBackend) keyFromURI(uri string) (string, error) {
	rest, ok := strings.CutPrefix(uri, b.scheme)
	if !ok {
		return "", errors.Newf("uri %q does not have scheme %q", uri, b.scheme)
	}
	bucket, key, ok := strings.Cut(rest, "/")
	if !ok || key == "" {
		return "", errors.Newf("uri %q is missing a key", uri)
	}
	if bucket != b.bucket {
		return "", errors.Newf("uri %q references bucket %q but backend is configured for %q", uri, bucket, b.bucket)
	}
	return key, nil
}

// ResponseError turns a non-2xx answer from object storage into an error,
// for requests sent to a presigned URL with a plain HTTP client: no SDK call
// was made, so there is no error type to inspect, only the status and the S3
// error document in the body. A missing bucket is reported as
// ErrBucketNotFound; anything else keeps the status and the document.
func ResponseError(operation string, status int, body []byte) error {
	if s3ErrorCode(body) == noSuchBucketCode {
		return errors.Wrapf(ErrBucketNotFound, "%s: storage answered %d", operation, status)
	}
	return errors.Newf("%s: storage answered %d: %s", operation, status, body)
}

// s3ErrorCode returns the Code of an S3 error document, or "" when the body
// is not one.
func s3ErrorCode(body []byte) string {
	m := s3ErrorCodePattern.FindSubmatch(body)
	if m == nil {
		return ""
	}
	return string(m[1])
}
