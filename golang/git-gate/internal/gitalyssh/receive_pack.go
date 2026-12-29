package gitalyssh

import (
	"context"
	"io"

	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc"
)

// ReceivePack proxies an SSH git-receive-pack (git push) session to Gitaly
func ReceivePack(ctx context.Context, conn *grpc.ClientConn, stdin io.Reader, stdout, stderr io.Writer, req *gitalypb.SSHReceivePackRequest) (int32, int64, int64, error) {
	ctx2, cancel := context.WithCancel(ctx)
	defer cancel()

	ssh := gitalypb.NewSSHServiceClient(conn)
	receivePackStream, err := ssh.SSHReceivePack(ctx2)
	if err != nil {
		return 0, 0, 0, err
	}

	if err = receivePackStream.Send(req); err != nil {
		return 0, 0, 0, err
	}

	inWriter := streamio.NewWriter(func(p []byte) error {
		return receivePackStream.Send(&gitalypb.SSHReceivePackRequest{Stdin: p})
	})

	var reqBytes int64 = 0
	code, resBytes, err := Handler(func() (StdoutStderrResponse, error) {
		return receivePackStream.Recv()
	}, func(errC chan error) {
		b, errRecv := io.Copy(inWriter, stdin)
		reqBytes += b
		_ = receivePackStream.CloseSend()
		errC <- errRecv
	}, stdout, stderr)

	return code, reqBytes, resBytes, err
}
