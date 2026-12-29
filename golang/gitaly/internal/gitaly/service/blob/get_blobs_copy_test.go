package blob

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

// Send consumes data synchronously, as the real gRPC transport does. Capture
// copies it so later buffer reuse cannot hide data corruption in the tests.
type blobCopyStream struct {
	grpc.ServerStream
	ctx     context.Context
	capture bool
	data    []byte
	count   int
	err     error
}

func (s *blobCopyStream) Context() context.Context { return s.ctx }
func (s *blobCopyStream) Send(response *gitalypb.GetBlobsResponse) error {
	if s.err != nil {
		return s.err
	}
	s.count += len(response.GetData())
	if s.capture {
		s.data = append(s.data, response.GetData()...)
	}
	return nil
}

func TestSendBlobTreeEntry_copy(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, repo, path, _ := setup(ctx, t)
	content := bytes.Repeat([]byte("blob-data\x00\xff\n"), 10000)
	oid := gittest.WriteBlob(t, cfg, path, content)
	cache := catfile.NewCache(cfg)
	defer cache.Stop()
	reader, err := cache.ObjectReader(ctx, localrepo.NewTestRepo(t, cfg, repo))
	require.NoError(t, err)
	for _, limit := range []int64{-1, 0, 1, 32767, 32768, 32769, int64(len(content)) + 1} {
		t.Run(fmt.Sprint(limit), func(t *testing.T) {
			stream := &blobCopyStream{ctx: ctx, capture: true}
			response := &gitalypb.GetBlobsResponse{Oid: string(oid), Size: int64(len(content))}
			require.NoError(t, sendBlobTreeEntry(response, stream, reader, limit))
			want := len(content)
			if limit >= 0 && limit < int64(want) {
				want = int(limit)
			}
			require.True(t, bytes.Equal(content[:want], stream.data))
		})
	}
	// Send failure must still drain the object so the next request can reuse
	// the reader. An overstated size must preserve CopyN's short-read error.
	for _, fail := range []bool{true, false} {
		stream := &blobCopyStream{ctx: ctx}
		size := int64(len(content)) + 1
		if fail {
			stream.err = errors.New("send failed")
			size--
		}
		err := sendBlobTreeEntry(&gitalypb.GetBlobsResponse{Oid: string(oid), Size: size}, stream, reader, -1)
		require.Equal(t, codes.Unavailable, status.Code(err))
		if fail {
			require.Contains(t, err.Error(), "send failed")
		} else {
			require.Contains(t, err.Error(), "EOF")
		}
	}
	stream := &blobCopyStream{ctx: ctx, capture: true}
	require.NoError(t, sendBlobTreeEntry(&gitalypb.GetBlobsResponse{Oid: string(oid), Size: int64(len(content))}, stream, reader, -1))
	require.Equal(t, content, stream.data)
	t.Run("parallel requests", func(t *testing.T) {
		for i := 0; i < 8; i++ {
			t.Run(fmt.Sprint(i), func(t *testing.T) {
				t.Parallel()
				ctx, cancel := context.WithCancel(ctx)
				defer cancel()
				reader, err := cache.ObjectReader(ctx, localrepo.NewTestRepo(t, cfg, repo))
				require.NoError(t, err)
				for j := 0; j < 10; j++ {
					stream := &blobCopyStream{ctx: ctx, capture: true}
					require.NoError(t, sendBlobTreeEntry(&gitalypb.GetBlobsResponse{Oid: string(oid), Size: int64(len(content))}, stream, reader, -1))
					require.Equal(t, content, stream.data)
				}
			})
		}
	})
}

func TestGetBlobs_copyBuffersOverGRPC(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, repo, path, client := setup(ctx, t)
	contents := [][]byte{
		bytes.Repeat([]byte("first\x00\xff"), 10000),
		bytes.Repeat([]byte("second\n"), 12000),
	}
	commit := gittest.WriteCommit(t, cfg, path, gittest.WithTreeEntries(
		gittest.TreeEntry{Path: "first", Mode: "100644", Content: string(contents[0])},
		gittest.TreeEntry{Path: "second", Mode: "100644", Content: string(contents[1])},
	))
	for _, limit := range []int64{-1, 0, 32769} {
		t.Run(fmt.Sprint(limit), func(t *testing.T) {
			stream, err := client.GetBlobs(ctx, &gitalypb.GetBlobsRequest{
				Repository: repo, Limit: limit,
				RevisionPaths: []*gitalypb.GetBlobsRequest_RevisionPath{
					{Revision: string(commit), Path: []byte("first")},
					{Revision: string(commit), Path: []byte("second")},
				},
			})
			require.NoError(t, err)
			var received []*gitalypb.GetBlobsResponse
			for {
				response, err := stream.Recv()
				if errors.Is(err, io.EOF) {
					break
				}
				require.NoError(t, err)
				if response.GetOid() != "" {
					received = append(received, response)
				} else {
					require.NotEmpty(t, received)
					last := received[len(received)-1]
					last.Data = append(last.Data, response.GetData()...)
				}
			}
			require.Len(t, received, 2)
			for i, response := range received {
				require.Equal(t, int64(len(contents[i])), response.GetSize())
				require.Equal(t, gitalypb.ObjectType_BLOB, response.GetType())
				want := contents[i]
				if limit >= 0 {
					want = want[:limit]
				}
				require.True(t, bytes.Equal(want, response.GetData()))
			}
		})
	}
}

func BenchmarkSendBlobTreeEntry(b *testing.B) {
	for _, size := range []int{16 * 1024, 64 * 1024, 1024 * 1024} {
		b.Run(fmt.Sprint(size), func(b *testing.B) {
			ctx := testhelper.Context(b)
			cfg, repo, path, _ := setup(ctx, b)
			oid := gittest.WriteBlob(b, cfg, path, bytes.Repeat([]byte("x"), size))
			cache := catfile.NewCache(cfg)
			defer cache.Stop()
			reader, err := cache.ObjectReader(ctx, localrepo.NewTestRepo(b, cfg, repo))
			require.NoError(b, err)
			stream := &blobCopyStream{ctx: ctx}
			b.ReportAllocs()
			b.SetBytes(int64(size))
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				if err := sendBlobTreeEntry(&gitalypb.GetBlobsResponse{Oid: string(oid), Size: int64(size)}, stream, reader, -1); err != nil {
					b.Fatal(err)
				}
			}
			b.StopTimer()
			require.Equal(b, size*b.N, stream.count)
		})
	}
}
