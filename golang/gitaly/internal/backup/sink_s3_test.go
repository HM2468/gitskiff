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
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gocloud.dev/blob"
)

// fakeS3 is a minimal path-style S3 server: enough of PutObject, GetObject, HeadObject and the
// multipart upload calls to exercise the S3 sink the way MinIO or another self-hosted storage would.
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
	if r.URL.Path == "/"+f.bucket {
		// Bucket-level requests such as ListObjectsV2.
		r.URL.Path = prefix
	}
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
	case r.Method == http.MethodGet && key == "" && query.Get("list-type") == "2":
		var keys []string
		for k := range f.objects {
			if strings.HasPrefix(k, query.Get("prefix")) {
				keys = append(keys, k)
			}
		}
		sort.Strings(keys)
		w.Header().Set("Content-Type", "application/xml")
		fmt.Fprintf(w, `<ListBucketResult><Name>%s</Name><Prefix>%s</Prefix><KeyCount>%d</KeyCount><IsTruncated>false</IsTruncated>`, f.bucket, query.Get("prefix"), len(keys))
		for _, k := range keys {
			fmt.Fprintf(w, `<Contents><Key>%s</Key><LastModified>2026-01-01T00:00:00Z</LastModified><Size>%d</Size></Contents>`, k, len(f.objects[k]))
		}
		fmt.Fprint(w, `</ListBucketResult>`)
	case r.Method == http.MethodDelete:
		delete(f.objects, key)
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

// The tests below run the gocloud s3blob driver behind StorageServiceSink against fakeS3. They
// guard the S3 URL forms the deployment documents (MinIO path-style endpoints, AWS regions,
// checksum modes, server-side encryption) across gocloud upgrades. An endpoint must carry its
// scheme: s3blob's disable_https does not apply to a custom endpoint.

func TestStorageServiceSink_S3(t *testing.T) {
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

			sink, err := ResolveSink(ctx, s3TestURL(srv, "backups", append([]string{"prefix", "gitaly/", "region", "eu-west-1"}, tc.params...)...))
			require.NoError(t, err)
			defer testhelper.MustClose(t, sink)
			require.IsType(t, &StorageServiceSink{}, sink)

			small := []byte("small backup")
			// Larger than the uploader's 8 MiB parts, so it goes through a multipart upload.
			large := bytes.Repeat([]byte("0123456789abcdef"), 20*1024*1024/16)

			for relativePath, data := range map[string][]byte{"small.bundle": small, "large.bundle": large} {
				w, err := sink.GetWriter(ctx, relativePath)
				require.NoError(t, err)
				for chunk := range slicesOf(data, 700*1024) {
					_, err := w.Write(chunk)
					require.NoError(t, err)
				}
				require.NoError(t, w.Close())
			}

			fake.mu.Lock()
			require.Equal(t, small, fake.objects["gitaly/small.bundle"])
			require.Equal(t, large, fake.objects["gitaly/large.bundle"])
			require.Empty(t, fake.uploads, "multipart uploads left open")
			fake.mu.Unlock()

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

func TestStorageServiceSink_S3_canceledWrite(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	fake, srv := newFakeS3(t, "backups")

	sink, err := ResolveSink(ctx, s3TestURL(srv, "backups"))
	require.NoError(t, err)
	defer testhelper.MustClose(t, sink)

	writeCtx, cancel := context.WithCancel(ctx)
	w, err := sink.GetWriter(writeCtx, "repo.bundle")
	require.NoError(t, err)
	_, err = w.Write(bytes.Repeat([]byte("x"), 3000))
	require.NoError(t, err)
	cancel()

	require.Error(t, w.Close())
	fake.mu.Lock()
	defer fake.mu.Unlock()
	require.NotContains(t, fake.objects, "repo.bundle")
	require.Empty(t, fake.uploads)
}

func TestStorageServiceSink_S3_serverSideEncryption(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	fake, srv := newFakeS3(t, "backups")

	sink, err := ResolveSink(ctx, s3TestURL(srv, "backups", "ssetype", "aws:kms", "kmskeyid", "key-1"))
	require.NoError(t, err)
	defer testhelper.MustClose(t, sink)

	w, err := sink.GetWriter(ctx, "repo.bundle")
	require.NoError(t, err)
	_, err = w.Write([]byte("data"))
	require.NoError(t, err)
	require.NoError(t, w.Close())

	fake.mu.Lock()
	defer fake.mu.Unlock()
	put := fake.headers[len(fake.headers)-1]
	require.Equal(t, "aws:kms", put.Get("X-Amz-Server-Side-Encryption"))
	require.Equal(t, "key-1", put.Get("X-Amz-Server-Side-Encryption-Aws-Kms-Key-Id"))
}

func TestStorageServiceSink_S3_invalidURLParameters(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)

	for _, tc := range []struct {
		desc   string
		uri    string
		errMsg string
	}{
		{desc: "AWS SDK v1 parameter", uri: "s3://bucket?disableSSL=true", errMsg: `unknown query parameter "disableSSL"`},
		{desc: "invalid path style", uri: "s3://bucket?use_path_style=yes", errMsg: `invalid value for "use_path_style"`},
		{desc: "invalid checksum mode", uri: "s3://bucket?request_checksum_calculation=never", errMsg: `invalid value for "request_checksum_calculation": "never"`},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			_, err := ResolveSink(ctx, tc.uri)
			require.ErrorContains(t, err, tc.errMsg)
		})
	}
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

func TestStorageServiceSink_listAndDelete(t *testing.T) {
	setS3TestCredentials(t)
	ctx := testhelper.Context(t)
	_, srv := newFakeS3(t, "backups")

	for desc, uri := range map[string]string{
		"fileblob": testhelper.TempDir(t),
		"s3":       s3TestURL(srv, "backups"),
	} {
		t.Run(desc, func(t *testing.T) {
			sink, err := ResolveSink(ctx, uri)
			require.NoError(t, err)
			defer testhelper.MustClose(t, sink)

			for relativePath, data := range map[string]string{
				"repo/full/001.bundle": "bundle",
				"repo/full/001.refs":   "refs",
				"repo/LATEST":          "full",
				"repo-2/LATEST":        "other",
			} {
				w, err := sink.GetWriter(ctx, relativePath)
				require.NoError(t, err)
				_, err = io.WriteString(w, data)
				require.NoError(t, err)
				require.NoError(t, w.Close())
			}

			objects, err := sink.List(ctx, "repo/")
			require.NoError(t, err)
			sort.Slice(objects, func(i, j int) bool { return objects[i].Path < objects[j].Path })
			require.Equal(t, []SinkObject{
				{Path: "repo/LATEST", Size: 4},
				{Path: "repo/full/001.bundle", Size: 6},
				{Path: "repo/full/001.refs", Size: 4},
			}, objects)

			require.NoError(t, sink.Delete(ctx, "repo/full/001.bundle"))
			// Deleting what is already gone is not an error.
			require.NoError(t, sink.Delete(ctx, "repo/full/001.bundle"))

			exists, err := sink.Exists(ctx, "repo/full/001.bundle")
			require.NoError(t, err)
			require.False(t, exists)

			objects, err = sink.List(ctx, "repo-2/")
			require.NoError(t, err)
			require.Equal(t, []SinkObject{{Path: "repo-2/LATEST", Size: 5}}, objects)
		})
	}
}

// realS3URL returns the S3 URL of an S3-compatible storage to test against,
// with a prefix of its own that is emptied when the test ends, or skips the
// test. Set GITALY_TEST_S3_URL to an existing bucket, for the local MinIO:
//
//	GITALY_TEST_S3_URL='s3://gitskiff-gitaly-backups?endpoint=http://localhost:9000&use_path_style=true' \
//	AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... go test ./internal/backup/ -run RealS3
func realS3URL(t *testing.T) string {
	t.Helper()

	uri := os.Getenv("GITALY_TEST_S3_URL")
	if uri == "" {
		t.Skip("GITALY_TEST_S3_URL is not set")
	}
	disableS3KeepAlives(t)
	u, err := url.Parse(uri)
	require.NoError(t, err)
	q := u.Query()
	q.Set("prefix", fmt.Sprintf("gitaly-test-%d/", time.Now().UnixNano()))
	u.RawQuery = q.Encode()

	t.Cleanup(func() {
		ctx := context.Background()
		sink, err := ResolveSink(ctx, u.String())
		require.NoError(t, err)
		defer testhelper.MustClose(t, sink)
		objects, err := sink.List(ctx, "")
		require.NoError(t, err)
		for _, obj := range objects {
			require.NoError(t, sink.Delete(ctx, obj.Path))
		}
	})

	return u.String()
}

func TestStorageServiceSink_RealS3(t *testing.T) {
	ctx := testhelper.Context(t)
	sink, err := ResolveSink(ctx, realS3URL(t))
	require.NoError(t, err)
	defer testhelper.MustClose(t, sink)

	small := []byte("small backup")
	// Larger than the uploader's 8 MiB parts, so it goes through a multipart upload.
	large := bytes.Repeat([]byte("0123456789abcdef"), 20*1024*1024/16)

	for relativePath, data := range map[string][]byte{"repo/small.bundle": small, "repo/large.bundle": large} {
		w, err := sink.GetWriter(ctx, relativePath)
		require.NoError(t, err)
		_, err = w.Write(data)
		require.NoError(t, err)
		require.NoError(t, w.Close())

		r, err := sink.GetReader(ctx, relativePath)
		require.NoError(t, err)
		got, err := io.ReadAll(r)
		require.NoError(t, err)
		require.NoError(t, r.Close())
		require.Equal(t, data, got)
	}

	objects, err := sink.List(ctx, "repo/")
	require.NoError(t, err)
	require.Len(t, objects, 2)

	signed, err := sink.SignedURL(ctx, "repo/small.bundle", time.Minute)
	require.NoError(t, err)
	req, err := http.NewRequestWithContext(context.Background(), http.MethodGet, signed, nil)
	require.NoError(t, err)
	resp, err := http.DefaultClient.Do(req)
	require.NoError(t, err)
	got, err := io.ReadAll(resp.Body)
	require.NoError(t, err)
	require.NoError(t, resp.Body.Close())
	require.Equal(t, http.StatusOK, resp.StatusCode, string(got))
	require.Equal(t, small, got)

	_, err = sink.GetReader(ctx, "repo/missing.bundle")
	require.ErrorIs(t, err, ErrDoesntExist)

	require.NoError(t, sink.Delete(ctx, "repo/large.bundle"))
	exists, err := sink.Exists(ctx, "repo/large.bundle")
	require.NoError(t, err)
	require.False(t, exists)
}

// disableS3KeepAlives makes the S3 buckets opened during the test close each
// connection after its request, so the package's goroutine leak check does not
// trip over keep-alive connections to a real S3 endpoint. The AWS SDK clones
// the transport it is configured with, so idle connections could not be
// closed afterwards.
func disableS3KeepAlives(t *testing.T) {
	blob.DefaultURLMux().SetOptions(&blob.URLOpenerOptions{
		ConfigureHTTPTransport: func(_ string, transport *http.Transport) {
			transport.DisableKeepAlives = true
		},
	})
	t.Cleanup(func() { blob.DefaultURLMux().SetOptions(nil) })
}
