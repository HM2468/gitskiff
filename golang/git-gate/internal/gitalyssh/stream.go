package gitalyssh

import (
	"fmt"
	"io"

	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

// StdoutStderrResponse is an interface for RPC responses that need to stream stderr and stdout
type StdoutStderrResponse interface {
	GetExitStatus() *gitalypb.ExitStatus
	GetStderr() []byte
	GetStdout() []byte
}

// Sender is a function that sends input data to the stream
type Sender func(chan error)

// Handler takes care of sending and receiving to and from the stream
func Handler(recv func() (StdoutStderrResponse, error), send func(chan error), stdout, stderr io.Writer) (int32, int64, error) {
	var (
		exitStatus int32
		sendBytes  int64
		err        error
		resp       StdoutStderrResponse
	)

	errC := make(chan error, 1)

	go send(errC)

	for {
		resp, err = recv()
		if err != nil {
			break
		}
		if resp.GetExitStatus() != nil {
			exitStatus = resp.GetExitStatus().GetValue()
		}

		if len(resp.GetStderr()) > 0 {
			b, err := stderr.Write(resp.GetStderr())
			if err != nil {
				break
			}
			sendBytes += int64(b)
		}

		if len(resp.GetStdout()) > 0 {
			b, err := stdout.Write(resp.GetStdout())
			if err != nil {
				break
			}
			sendBytes += int64(b)
		}
	}
	if err == io.EOF {
		err = nil
	}

	if err != nil {
		return exitStatus, sendBytes, err
	}

	select {
	case errSend := <-errC:
		if errSend != nil {
			// This should not happen
			errSend = fmt.Errorf("stdin send error: %v", errSend)
		}
		return exitStatus, sendBytes, errSend
	default:
		return exitStatus, sendBytes, nil
	}
}
