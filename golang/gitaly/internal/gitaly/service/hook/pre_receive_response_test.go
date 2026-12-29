package hook

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc"
)

type responseCapture struct {
	grpc.ServerStream
	responses []*gitalypb.PreReceiveHookResponse
}

func (s *responseCapture) Send(response *gitalypb.PreReceiveHookResponse) error {
	s.responses = append(s.responses, response)
	return nil
}

func (*responseCapture) Recv() (*gitalypb.PreReceiveHookRequest, error) { panic("unused") }

func TestPreReceiveResponseChunksLargeErrors(t *testing.T) {
	stream := &responseCapture{}
	message := strings.Repeat("error", 1024*1024)
	require.NoError(t, preReceiveHookResponse(stream, 1, message))
	var received strings.Builder
	for _, response := range stream.responses {
		require.LessOrEqual(t, len(response.GetStderr()), streamio.WriteBufferSize)
		require.Equal(t, int32(1), response.GetExitStatus().GetValue())
		received.Write(response.GetStderr())
	}
	require.Equal(t, message, received.String())
}
