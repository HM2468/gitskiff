package gitalyssh

import (
	"context"
	"io"

	"gitgate/internal/proxy"
	"gitskiff.dev/gitaly/v15/client"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc"
)

// UploadPack proxies an SSH git-upload-pack (git fetch) session to Gitaly
// over the sidechannel RPC: the pack exchange flows over a raw stream
// multiplexed on the gRPC connection. The stdin/stdout counters feed the
// session access log.
func UploadPack(ctx context.Context, conn *grpc.ClientConn, registry *client.SidechannelRegistry,
	stdin io.Reader, stdout, stderr io.Writer, req *gitalypb.SSHUploadPackWithSidechannelRequest) (int32, int64, int64, error) {

	reqCounter := &proxy.CountingReader{R: stdin}
	resCounter := &proxy.CountingWriter{W: stdout}

	result, err := client.UploadPackWithSidechannelWithResult(ctx, conn, registry, reqCounter, resCounter, stderr, req)
	return result.ExitCode, reqCounter.N, resCounter.N, err
}
