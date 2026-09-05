package gitalyssh

import (
	"context"
	"io"

	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc"
)

// UploadPack proxies an SSH git-upload-pack (git fetch) session to Gitaly
func UploadPack(ctx context.Context, conn *grpc.ClientConn, stdin io.Reader, stdout, stderr io.Writer, req *gitalypb.SSHUploadPackRequest) (int32, int64, int64, error) {
	ctx2, cancel := context.WithCancel(ctx)
	defer cancel()

	ssh := gitalypb.NewSSHServiceClient(conn)
	uploadPackStream, err := ssh.SSHUploadPack(ctx2)
	if err != nil {
		return 0, 0, 0, err
	}

	if err = uploadPackStream.Send(req); err != nil {
		return 0, 0, 0, err
	}

	inWriter := streamio.NewWriter(func(p []byte) error {
		return uploadPackStream.Send(&gitalypb.SSHUploadPackRequest{Stdin: p})
	})

	var reqBytes int64 = 0
	code, resBytes, err := Handler(func() (StdoutStderrResponse, error) {
		return uploadPackStream.Recv()
	}, func(errC chan error) {
		b, errRecv := io.Copy(inWriter, stdin)
		reqBytes += b
		uploadPackStream.CloseSend()
		errC <- errRecv
	}, stdout, stderr)

	return code, reqBytes, resBytes, err
}
