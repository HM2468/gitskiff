package backup

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	awsconfig "github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/aws/aws-sdk-go-v2/service/s3/types"
	"github.com/aws/smithy-go"
	smithyhttp "github.com/aws/smithy-go/transport/http"
)

// s3Scheme is the URL scheme of S3Sink, the same as gocloud.dev's s3blob.
const s3Scheme = "s3"

// s3PartSize is the size of the parts a backup is uploaded in. S3 requires every part but the
// last to be at least 5 MiB, and allows at most 10,000 parts, so one object can grow to about
// 160 GiB. A writer holds one part in memory.
const s3PartSize = 16 * 1024 * 1024

// S3Sink stores backups in an S3-compatible object storage: AWS S3, MinIO, Ceph RGW and others
// that implement the S3 API. It talks to the storage with the AWS SDK for Go v2 and only uses
// the stable request API (PutObject and the multipart upload calls), so it neither depends on
// the deprecated upload manager nor on AWS SDK v1.
type S3Sink struct {
	client   *s3.Client
	presign  *s3.PresignClient
	bucket   string
	prefix   string
	sse      types.ServerSideEncryption
	kmsKeyID string
	checksum bool
	partSize int
}

// newS3Sink opens the bucket named by the host of an s3:// URL. The query parameters follow the
// names gocloud.dev's s3blob uses, so a URL keeps working when switching between the two:
//
//   - region: the region of the bucket; falls back to AWS_REGION and the shared config.
//   - endpoint: the base URL of an S3-compatible storage, e.g. http://minio:9000.
//   - use_path_style (or s3ForcePathStyle): "true" addresses the bucket as /bucket/key instead
//     of bucket.host/key. Most self-hosted storages, MinIO included, need it.
//   - disable_https: "true" uses http:// when the endpoint is given without a scheme.
//   - prefix: a key prefix all backups are stored under.
//   - profile: the shared config profile to read credentials and settings from.
//   - request_checksum_calculation, response_checksum_validation: "when_supported" (default)
//     or "when_required". Storages that reject the CRC32 checksums the SDK sends by default
//     need "when_required".
//   - ssetype (AES256, aws:kms, aws:kms:dsse) and kmskeyid: server-side encryption.
//   - awssdk: accepted for compatibility with gocloud URLs; only "v2" is supported.
//
// Credentials come from the default AWS chain: AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY
// (and AWS_SESSION_TOKEN), the shared credentials file, web identity tokens or instance roles.
func newS3Sink(ctx context.Context, u *url.URL) (*S3Sink, error) {
	if u.Host == "" {
		return nil, errors.New("s3 sink: bucket name missing in URL host")
	}

	sink := &S3Sink{
		bucket:   u.Host,
		checksum: true,
		partSize: s3PartSize,
	}

	var (
		loadOpts      []func(*awsconfig.LoadOptions) error
		endpoint      string
		usePathStyle  bool
		disableHTTPS  bool
		checksumModes []func(*s3.Options)
	)

	for key, values := range u.Query() {
		value := values[0]
		switch key {
		case "region":
			loadOpts = append(loadOpts, awsconfig.WithRegion(value))
		case "endpoint":
			endpoint = value
		case "use_path_style", "s3ForcePathStyle":
			v, err := strconv.ParseBool(value)
			if err != nil {
				return nil, fmt.Errorf("s3 sink: invalid value for %s: %w", key, err)
			}
			usePathStyle = v
		case "disable_https":
			v, err := strconv.ParseBool(value)
			if err != nil {
				return nil, fmt.Errorf("s3 sink: invalid value for %s: %w", key, err)
			}
			disableHTTPS = v
		case "prefix":
			sink.prefix = value
		case "profile":
			loadOpts = append(loadOpts, awsconfig.WithSharedConfigProfile(value))
		case "request_checksum_calculation":
			switch value {
			case "when_supported":
				checksumModes = append(checksumModes, func(o *s3.Options) {
					o.RequestChecksumCalculation = aws.RequestChecksumCalculationWhenSupported
				})
			case "when_required":
				sink.checksum = false
				checksumModes = append(checksumModes, func(o *s3.Options) {
					o.RequestChecksumCalculation = aws.RequestChecksumCalculationWhenRequired
				})
			default:
				return nil, fmt.Errorf("s3 sink: invalid value for %s: %q", key, value)
			}
		case "response_checksum_validation":
			switch value {
			case "when_supported":
				checksumModes = append(checksumModes, func(o *s3.Options) {
					o.ResponseChecksumValidation = aws.ResponseChecksumValidationWhenSupported
				})
			case "when_required":
				checksumModes = append(checksumModes, func(o *s3.Options) {
					o.ResponseChecksumValidation = aws.ResponseChecksumValidationWhenRequired
				})
			default:
				return nil, fmt.Errorf("s3 sink: invalid value for %s: %q", key, value)
			}
		case "ssetype":
			switch sse := types.ServerSideEncryption(value); sse {
			case types.ServerSideEncryptionAes256, types.ServerSideEncryptionAwsKms, types.ServerSideEncryptionAwsKmsDsse:
				sink.sse = sse
			default:
				return nil, fmt.Errorf("s3 sink: invalid value for %s: %q", key, value)
			}
		case "kmskeyid":
			sink.kmsKeyID = value
		case "awssdk":
			if value != "v2" && value != "V2" {
				return nil, fmt.Errorf("s3 sink: only AWS SDK v2 is supported, got awssdk=%q", value)
			}
		default:
			return nil, fmt.Errorf("s3 sink: unknown query parameter %q", key)
		}
	}

	if sink.kmsKeyID != "" && sink.sse == "" {
		sink.sse = types.ServerSideEncryptionAwsKms
	}

	if endpoint != "" && !strings.Contains(endpoint, "://") {
		if disableHTTPS {
			endpoint = "http://" + endpoint
		} else {
			endpoint = "https://" + endpoint
		}
	}

	cfg, err := awsconfig.LoadDefaultConfig(ctx, loadOpts...)
	if err != nil {
		return nil, fmt.Errorf("s3 sink: load AWS config: %w", err)
	}
	if cfg.Region == "" {
		// S3-compatible storages rarely care about the region, but request signing needs one.
		cfg.Region = "us-east-1"
	}

	sink.client = s3.NewFromConfig(cfg, append(checksumModes, func(o *s3.Options) {
		if endpoint != "" {
			o.BaseEndpoint = aws.String(endpoint)
		}
		o.UsePathStyle = usePathStyle
	})...)
	sink.presign = s3.NewPresignClient(sink.client)

	return sink, nil
}

// Close releases resources associated with the bucket communication. The S3 client holds none.
func (s *S3Sink) Close() error {
	return nil
}

func (s *S3Sink) key(relativePath string) string {
	if s.prefix == "" {
		return relativePath
	}
	return path.Join(s.prefix, relativePath)
}

// GetWriter returns a writer that uploads the written data to relativePath. The object only
// becomes visible when Close succeeds; an error or a canceled context aborts the upload.
func (s *S3Sink) GetWriter(ctx context.Context, relativePath string) (io.WriteCloser, error) {
	return &s3Writer{ctx: ctx, sink: s, key: s.key(relativePath)}, nil
}

// GetReader returns a reader to consume the data stored at relativePath. It is the caller's
// responsibility to Close the reader after usage.
func (s *S3Sink) GetReader(ctx context.Context, relativePath string) (io.ReadCloser, error) {
	out, err := s.client.GetObject(ctx, &s3.GetObjectInput{
		Bucket: aws.String(s.bucket),
		Key:    aws.String(s.key(relativePath)),
	})
	if err != nil {
		if isS3NotFound(err) {
			err = ErrDoesntExist
		}
		return nil, fmt.Errorf("s3 sink: new reader for %q: %w", relativePath, err)
	}
	return out.Body, nil
}

// SignedURL returns a URL that can be used to GET the blob for the duration specified in expiry.
func (s *S3Sink) SignedURL(ctx context.Context, relativePath string, expiry time.Duration) (string, error) {
	req, err := s.presign.PresignGetObject(ctx, &s3.GetObjectInput{
		Bucket: aws.String(s.bucket),
		Key:    aws.String(s.key(relativePath)),
	}, s3.WithPresignExpires(expiry))
	if err != nil {
		return "", fmt.Errorf("s3 sink: signed URL for %q: %w", relativePath, err)
	}
	return req.URL, nil
}

// Exists returns true if a blob exists at relativePath, false if it does not exist, or an error.
func (s *S3Sink) Exists(ctx context.Context, relativePath string) (bool, error) {
	_, err := s.client.HeadObject(ctx, &s3.HeadObjectInput{
		Bucket: aws.String(s.bucket),
		Key:    aws.String(s.key(relativePath)),
	})
	if err != nil {
		if isS3NotFound(err) {
			return false, nil
		}
		return false, fmt.Errorf("s3 sink: exists %q: %w", relativePath, err)
	}
	return true, nil
}

func isS3NotFound(err error) bool {
	var noSuchKey *types.NoSuchKey
	var notFound *types.NotFound
	if errors.As(err, &noSuchKey) || errors.As(err, &notFound) {
		return true
	}

	var apiErr smithy.APIError
	if errors.As(err, &apiErr) && (apiErr.ErrorCode() == "NoSuchKey" || apiErr.ErrorCode() == "NotFound") {
		return true
	}

	var respErr *smithyhttp.ResponseError
	return errors.As(err, &respErr) && respErr.HTTPStatusCode() == http.StatusNotFound
}

// s3Writer buffers one part at a time. Data that fits into a single part is stored with
// PutObject when the writer is closed; anything larger becomes a multipart upload.
type s3Writer struct {
	ctx      context.Context
	sink     *S3Sink
	key      string
	buf      bytes.Buffer
	uploadID *string
	parts    []types.CompletedPart
	err      error
	closed   bool
}

func (w *s3Writer) Write(p []byte) (int, error) {
	if w.err != nil {
		return 0, w.err
	}
	if w.closed {
		return 0, errors.New("s3 sink: write to closed writer")
	}

	written := len(p)
	for len(p) > 0 {
		n := min(w.sink.partSize-w.buf.Len(), len(p))
		w.buf.Write(p[:n])
		p = p[n:]

		if w.buf.Len() == w.sink.partSize {
			if err := w.uploadPart(); err != nil {
				w.fail(err)
				return 0, w.err
			}
		}
	}

	return written, nil
}

func (w *s3Writer) Close() error {
	if w.closed {
		return w.err
	}
	w.closed = true

	if w.err != nil {
		return w.err
	}
	if err := w.ctx.Err(); err != nil {
		w.fail(err)
		return w.err
	}

	if w.uploadID == nil {
		input := &s3.PutObjectInput{
			Bucket:       aws.String(w.sink.bucket),
			Key:          aws.String(w.key),
			Body:         bytes.NewReader(w.buf.Bytes()),
			CacheControl: aws.String("no-store, no-transform"),
			ContentType:  aws.String("application/octet-stream"),
		}
		w.sink.applyEncryption(&input.ServerSideEncryption, &input.SSEKMSKeyId)
		if _, err := w.sink.client.PutObject(w.ctx, input); err != nil {
			w.err = fmt.Errorf("s3 sink: put %q: %w", w.key, err)
		}
		return w.err
	}

	if w.buf.Len() > 0 {
		if err := w.uploadPart(); err != nil {
			w.fail(err)
			return w.err
		}
	}

	if _, err := w.sink.client.CompleteMultipartUpload(w.ctx, &s3.CompleteMultipartUploadInput{
		Bucket:          aws.String(w.sink.bucket),
		Key:             aws.String(w.key),
		UploadId:        w.uploadID,
		MultipartUpload: &types.CompletedMultipartUpload{Parts: w.parts},
	}); err != nil {
		w.fail(fmt.Errorf("complete multipart upload: %w", err))
	}
	return w.err
}

func (w *s3Writer) uploadPart() error {
	if w.uploadID == nil {
		input := &s3.CreateMultipartUploadInput{
			Bucket:       aws.String(w.sink.bucket),
			Key:          aws.String(w.key),
			CacheControl: aws.String("no-store, no-transform"),
			ContentType:  aws.String("application/octet-stream"),
		}
		if w.sink.checksum {
			input.ChecksumAlgorithm = types.ChecksumAlgorithmCrc32
		}
		w.sink.applyEncryption(&input.ServerSideEncryption, &input.SSEKMSKeyId)

		out, err := w.sink.client.CreateMultipartUpload(w.ctx, input)
		if err != nil {
			return fmt.Errorf("create multipart upload: %w", err)
		}
		w.uploadID = out.UploadId
	}

	partNumber := int32(len(w.parts) + 1)
	input := &s3.UploadPartInput{
		Bucket:     aws.String(w.sink.bucket),
		Key:        aws.String(w.key),
		UploadId:   w.uploadID,
		PartNumber: aws.Int32(partNumber),
		Body:       bytes.NewReader(w.buf.Bytes()),
	}
	if w.sink.checksum {
		input.ChecksumAlgorithm = types.ChecksumAlgorithmCrc32
	}

	out, err := w.sink.client.UploadPart(w.ctx, input)
	if err != nil {
		return fmt.Errorf("upload part %d: %w", partNumber, err)
	}

	w.parts = append(w.parts, types.CompletedPart{
		ETag:          out.ETag,
		PartNumber:    aws.Int32(partNumber),
		ChecksumCRC32: out.ChecksumCRC32,
	})
	w.buf.Reset()

	return nil
}

// fail records err and aborts a started multipart upload, so the storage does not keep the
// uploaded parts around. The abort uses a fresh context because w.ctx may be the reason for the
// failure.
func (w *s3Writer) fail(err error) {
	w.err = fmt.Errorf("s3 sink: upload %q: %w", w.key, err)
	w.closed = true

	if w.uploadID == nil {
		return
	}

	ctx, cancel := context.WithTimeout(context.WithoutCancel(w.ctx), time.Minute)
	defer cancel()
	_, _ = w.sink.client.AbortMultipartUpload(ctx, &s3.AbortMultipartUploadInput{
		Bucket:   aws.String(w.sink.bucket),
		Key:      aws.String(w.key),
		UploadId: w.uploadID,
	})
	w.uploadID = nil
}

func (s *S3Sink) applyEncryption(sse *types.ServerSideEncryption, kmsKeyID **string) {
	if s.sse == "" {
		return
	}
	*sse = s.sse
	if s.kmsKeyID != "" {
		*kmsKeyID = aws.String(s.kmsKeyID)
	}
}
