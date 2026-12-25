package backup

import (
	"bufio"
	"bytes"
	"context"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
)

// fakeS3 is a minimal path-style S3 server: enough of PutObject, GetObject, HeadObject and the
// multipart upload calls to exercise S3Sink the way MinIO or another self-hosted storage would.
type fakeS3 struct {
	t       *testing.T
	bucket  string
	mu      sync.Mutex
	objects map[string][]byte
	uploads map[string]map[int][]byte
	aborted int
	headers []http.Header
}

func newFakeS3(t *testing.T, bucket string) (*fakeS3, *httptest.Server) {
	f := &fakeS3{
		t:       t,
		bucket:  bucket,
		objects: map[string][]byte{},
		uploads: map[string]map[int][]byte{},
	}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	return f, srv
}

func (f *fakeS3) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()

	f.headers = append(f.headers, r.Header.Clone())

	auth := r.Header.Get("Authorization")
	if !strings.HasPrefix(auth, "AWS4-HMAC-SHA256 Credential=test-access-key/") {
		http.Error(w, "unsigned request: "+auth, http.StatusForbidden)
		return
	}

	prefix := "/" + f.bucket + "/"
	if !strings.HasPrefix(r.URL.Path, prefix) {
		// Not path-style: the bucket would be in the host name.
		http.Error(w, "bucket missing in path "+r.URL.Path, http.StatusBadRequest)
		return
	}
	key := strings.TrimPrefix(r.URL.Path, prefix)
	query := r.URL.Query()

	body, err := readS3Body(r)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}

	switch {
	case r.Method == http.MethodPost && query.Has("uploads"):
		id := fmt.Sprintf("upload-%d", len(f.uploads)+1)
		f.uploads[id] = map[int][]byte{}
		fmt.Fprintf(w, `<InitiateMultipartUploadResult><Bucket>%s</Bucket><Key>%s</Key><UploadId>%s</UploadId></InitiateMultipartUploadResult>`, f.bucket, key, id)
	case r.Method == http.MethodPut && query.Has("uploadId"):
		parts, ok := f.uploads[query.Get("uploadId")]
		if !ok {
			http.Error(w, "no such upload", http.StatusNotFound)
			return
		}
		n, _ := strconv.Atoi(query.Get("partNumber"))
		parts[n] = body
		w.Header().Set("ETag", fmt.Sprintf(`"part-%d"`, n))
	case r.Method == http.MethodPost && query.Has("uploadId"):
		parts, ok := f.uploads[query.Get("uploadId")]
		if !ok {
			http.Error(w, "no such upload", http.StatusNotFound)
			return
		}
		var complete struct {
			Parts []struct {
				PartNumber int
			} `xml:"Part"`
		}
		require.NoError(f.t, xml.Unmarshal(body, &complete))
		require.Len(f.t, complete.Parts, len(parts))
		numbers := make([]int, 0, len(parts))
		for n := range parts {
			numbers = append(numbers, n)
		}
		sort.Ints(numbers)
		var object []byte
		for _, n := range numbers {
			object = append(object, parts[n]...)
		}
		f.objects[key] = object
		delete(f.uploads, query.Get("uploadId"))
		fmt.Fprintf(w, `<CompleteMultipartUploadResult><Bucket>%s</Bucket><Key>%s</Key><ETag>"complete"</ETag></CompleteMultipartUploadResult>`, f.bucket, key)
	case r.Method == http.MethodDelete && query.Has("uploadId"):
		delete(f.uploads, query.Get("uploadId"))
		f.aborted++
		w.WriteHeader(http.StatusNoContent)
	case r.Method == http.MethodPut:
		f.objects[key] = body
		w.Header().Set("ETag", `"object"`)
	case r.Method == http.MethodGet || r.Method == http.MethodHead:
		object, ok := f.objects[key]
		if !ok {
			w.Header().Set("Content-Type", "application/xml")
			w.WriteHeader(http.StatusNotFound)
			if r.Method == http.MethodGet {
				fmt.Fprintf(w, `<Error><Code>NoSuchKey</Code><Message>The specified key does not exist.</Message><Key>%s</Key></Error>`, key)
			}
			return
		}
		w.Header().Set("Content-Length", strconv.Itoa(len(object)))
		if r.Method == http.MethodGet {
			_, _ = w.Write(object)
		}
	default:
		http.Error(w, "unexpected request "+r.Method+" "+r.URL.String(), http.StatusNotImplemented)
	}
}

// readS3Body returns the payload of a request, decoding the aws-chunked encoding the SDK uses
// to send trailing checksums.
func readS3Body(r *http.Request) ([]byte, error) {
	if !strings.Contains(r.Header.Get("Content-Encoding"), "aws-chunked") {
		return io.ReadAll(r.Body)
	}

	var out bytes.Buffer
	reader := bufio.NewReader(r.Body)
	for {
		line, err := reader.ReadString('\n')
		if err != nil {
			return nil, fmt.Errorf("read chunk header: %w", err)
		}
		sizeField, _, _ := strings.Cut(strings.TrimSpace(line), ";")
		size, err := strconv.ParseInt(sizeField, 16, 64)
		if err != nil {
			return nil, fmt.Errorf("parse chunk size %q: %w", line, err)
		}
		if size == 0 {
			// The trailer (checksum headers) follows; the payload is complete.
			return out.Bytes(), nil
		}
		if _, err := io.CopyN(&out, reader, size); err != nil {
			return nil, fmt.Errorf("read chunk: %w", err)
		}
		if _, err := reader.Discard(2); err != nil {
			return nil, fmt.Errorf("read chunk terminator: %w", err)
		}
	}
}

func s3TestURL(srv *httptest.Server, bucket string, params ...string) string {
	q := url.Values{}
	q.Set("endpoint", srv.URL)
	q.Set("use_path_style", "true")
	for i := 0; i+1 < len(params); i += 2 {
		q.Set(params[i], params[i+1])
	}
	return "s3://" + bucket + "?" + q.Encode()
}

func setS3TestCredentials(t *testing.T) {
	t.Setenv("AWS_ACCESS_KEY_ID", "test-access-key")
	t.Setenv("AWS_SECRET_ACCESS_KEY", "test-secret-key")
	t.Setenv("AWS_REGION", "")
	t.Setenv("AWS_CONFIG_FILE", "/nonexistent")
	t.Setenv("AWS_SHARED_CREDENTIALS_FILE", "/nonexistent")
}

func TestS3Sink(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)

	for _, tc := range []struct {
		desc   string
		params []string
	}{
		{desc: "default checksums"},
		{desc: "checksums only when required", params: []string{
			"request_checksum_calculation", "when_required",
			"response_checksum_validation", "when_required",
		}},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			fake, srv := newFakeS3(t, "backups")

			sink, err := ResolveSink(ctx, s3TestURL(srv, "backups", append([]string{"prefix", "gitaly", "region", "eu-west-1"}, tc.params...)...))
			require.NoError(t, err)
			defer testhelper.MustClose(t, sink)

			s3Sink, ok := sink.(*S3Sink)
			require.True(t, ok)
			// Small parts so that the large object goes through a multipart upload.
			s3Sink.partSize = 1024

			small := []byte("small backup")
			large := bytes.Repeat([]byte("0123456789abcdef"), 1000) // 16000 bytes, 16 parts

			for relativePath, data := range map[string][]byte{"small.bundle": small, "large.bundle": large} {
				w, err := sink.GetWriter(ctx, relativePath)
				require.NoError(t, err)
				// Write in odd-sized slices so that writes straddle part boundaries.
				for chunk := range slicesOf(data, 700) {
					_, err := w.Write(chunk)
					require.NoError(t, err)
				}
				require.NoError(t, w.Close())
			}

			require.Equal(t, small, fake.objects["gitaly/small.bundle"])
			require.Equal(t, large, fake.objects["gitaly/large.bundle"])
			require.Empty(t, fake.uploads, "multipart uploads left open")

			for relativePath, data := range map[string][]byte{"small.bundle": small, "large.bundle": large} {
				r, err := sink.GetReader(ctx, relativePath)
				require.NoError(t, err)
				got, err := io.ReadAll(r)
				require.NoError(t, err)
				require.NoError(t, r.Close())
				require.Equal(t, data, got)
			}

			exists, err := sink.Exists(ctx, "small.bundle")
			require.NoError(t, err)
			require.True(t, exists)

			exists, err = sink.Exists(ctx, "missing.bundle")
			require.NoError(t, err)
			require.False(t, exists)

			_, err = sink.GetReader(ctx, "missing.bundle")
			require.ErrorIs(t, err, ErrDoesntExist)

			signed, err := sink.SignedURL(ctx, "small.bundle", time.Hour)
			require.NoError(t, err)
			require.True(t, strings.HasPrefix(signed, srv.URL+"/backups/gitaly/small.bundle?"), signed)
			require.Contains(t, signed, "X-Amz-Signature=")
			require.Contains(t, signed, "%2Feu-west-1%2Fs3%2Faws4_request")
		})
	}
}

func TestS3Sink_abortsFailedUpload(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	fake, srv := newFakeS3(t, "backups")

	sink, err := ResolveSink(ctx, s3TestURL(srv, "backups"))
	require.NoError(t, err)
	sink.(*S3Sink).partSize = 1024

	writeCtx, cancel := context.WithCancel(ctx)
	w, err := sink.GetWriter(writeCtx, "repo.bundle")
	require.NoError(t, err)
	_, err = w.Write(bytes.Repeat([]byte("x"), 3000))
	require.NoError(t, err)
	cancel()

	require.ErrorIs(t, w.Close(), context.Canceled)
	require.NotContains(t, fake.objects, "repo.bundle")
	require.Empty(t, fake.uploads)
	require.Equal(t, 1, fake.aborted)
}

func TestS3Sink_URLParameters(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)

	for _, tc := range []struct {
		desc   string
		uri    string
		errMsg string
	}{
		{desc: "bucket missing", uri: "s3://?endpoint=http://minio:9000", errMsg: "s3 sink: bucket name missing in URL host"},
		{desc: "unknown parameter", uri: "s3://bucket?disableSSL=true", errMsg: `s3 sink: unknown query parameter "disableSSL"`},
		{desc: "invalid path style", uri: "s3://bucket?use_path_style=yes", errMsg: `s3 sink: invalid value for use_path_style: strconv.ParseBool: parsing "yes": invalid syntax`},
		{desc: "invalid checksum mode", uri: "s3://bucket?request_checksum_calculation=never", errMsg: `s3 sink: invalid value for request_checksum_calculation: "never"`},
		{desc: "invalid encryption", uri: "s3://bucket?ssetype=rot13", errMsg: `s3 sink: invalid value for ssetype: "rot13"`},
		{desc: "AWS SDK v1", uri: "s3://bucket?awssdk=v1", errMsg: `s3 sink: only AWS SDK v2 is supported, got awssdk="v1"`},
		{desc: "AWS S3 with defaults", uri: "s3://bucket"},
		{desc: "legacy path style name and v2 marker", uri: "s3://bucket?s3ForcePathStyle=true&awssdk=v2&region=us-west-2"},
		{desc: "endpoint without scheme", uri: "s3://bucket?endpoint=minio:9000&disable_https=true&use_path_style=true"},
		{desc: "server-side encryption", uri: "s3://bucket?ssetype=aws:kms&kmskeyid=key-1"},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			sink, err := ResolveSink(ctx, tc.uri)
			if tc.errMsg != "" {
				require.EqualError(t, err, tc.errMsg)
				return
			}
			require.NoError(t, err)
			defer testhelper.MustClose(t, sink)
			require.IsType(t, &S3Sink{}, sink)
		})
	}
}

func TestS3Sink_endpointWithoutScheme(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	fake, srv := newFakeS3(t, "backups")

	host := strings.TrimPrefix(srv.URL, "http://")
	sink, err := ResolveSink(ctx, "s3://backups?use_path_style=true&disable_https=true&endpoint="+url.QueryEscape(host))
	require.NoError(t, err)

	w, err := sink.GetWriter(ctx, "repo.bundle")
	require.NoError(t, err)
	_, err = w.Write([]byte("data"))
	require.NoError(t, err)
	require.NoError(t, w.Close())
	require.Equal(t, []byte("data"), fake.objects["repo.bundle"])
}

func TestS3Sink_serverSideEncryption(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	fake, srv := newFakeS3(t, "backups")

	sink, err := ResolveSink(ctx, s3TestURL(srv, "backups", "kmskeyid", "key-1"))
	require.NoError(t, err)

	w, err := sink.GetWriter(ctx, "repo.bundle")
	require.NoError(t, err)
	_, err = w.Write([]byte("data"))
	require.NoError(t, err)
	require.NoError(t, w.Close())

	put := fake.headers[len(fake.headers)-1]
	require.Equal(t, "aws:kms", put.Get("X-Amz-Server-Side-Encryption"))
	require.Equal(t, "key-1", put.Get("X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"))
}

// slicesOf yields data in slices of at most size bytes.
func slicesOf(data []byte, size int) func(func([]byte) bool) {
	return func(yield func([]byte) bool) {
		for len(data) > 0 {
			n := min(size, len(data))
			if !yield(data[:n]) {
				return
			}
			data = data[n:]
		}
	}
}
