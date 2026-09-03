package maintenancehandler

import (
	"context"
	"io"
	"net"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/config"
	"gitlab.com/gitlab-org/gitaly/v15/internal/grpc/middleware/maintenancehandler/testdata"
	"gitlab.com/gitlab-org/gitaly/v15/internal/grpc/protoregistry"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/protobuf/types/known/emptypb"
)

const storage = "default"

func TestMain(m *testing.M) {
	InitHeavyMutatorCounters(config.Cfg{Storages: []config.Storage{{Name: storage}}})
}

func testHeavyMutatorCounter(t *testing.T, result [4]int) {
	counter, ok := HeavyMutatorCounterInstance(storage)
	assert.True(t, ok)
	defer counter.Clear()

	ctx := testhelper.Context(t)

	cli, cleanup := newTestSvc(t, ctx)
	defer cleanup()

	req := &testdata.RepoRequest{
		Repo: &gitalypb.Repository{
			GitAlternateObjectDirectories: []string{"1"},
			GitObjectDirectory:            "1",
			GlProjectPath:                 "1",
			GlRepository:                  "1",
			RelativePath:                  "1",
			StorageName:                   storage,
		},
	}

	t.Run("Unary", func(t *testing.T) {
		_, err := cli.Unary(ctx, req)
		assert.NoError(t, err)
		assert.Equal(t, result[0], counter.Len())
	})

	t.Run("StramOutput", func(t *testing.T) {
		req.Repo.RelativePath = "2"
		so, err := cli.StreamOutput(ctx, req)
		assert.NoError(t, err)

		_, err = so.Recv()
		assert.NoError(t, err)
		assert.Equal(t, result[1], counter.Len())
	})

	t.Run("StreamInput", func(t *testing.T) {
		req.Repo.RelativePath = "3"
		si, err := cli.StreamInput(ctx)
		assert.NoError(t, err)

		err = si.Send(req)
		assert.NoError(t, err)

		_, err = si.CloseAndRecv()
		assert.Equal(t, err, io.EOF)
		assert.Equal(t, result[2], counter.Len())
	})

	t.Run("Bidirectional", func(t *testing.T) {
		req.Repo.RelativePath = "4"
		b, err := cli.Bidirectional(ctx)
		assert.NoError(t, err)

		err = b.Send(req)
		assert.NoError(t, err)

		_, err = b.Recv()
		assert.Equal(t, err, io.EOF)
		assert.Equal(t, result[3], counter.Len())
	})
}

//go:generate make testdata/test.pb.go
func TestCounter(t *testing.T) {
	fullMethods = map[string]bool{
		"/maintenancehandler.testdata.Test/Unary":         true,
		"/maintenancehandler.testdata.Test/StreamOutput":  true,
		"/maintenancehandler.testdata.Test/StreamInput":   true,
		"/maintenancehandler.testdata.Test/Bidirectional": true,
	}

	testHeavyMutatorCounter(t, [4]int{1, 2, 3, 4})
}

func TestUnCounter(t *testing.T) {
	fullMethods = map[string]bool{}

	testHeavyMutatorCounter(t, [4]int{0, 0, 0, 0})
}

func newTestSvc(t testing.TB, ctx context.Context) (testdata.TestClient, func()) {
	reg, err := protoregistry.NewFromPaths("middleware/maintenancehandler/testdata/test.proto")
	require.NoError(t, err)

	srvr := grpc.NewServer(
		grpc.StreamInterceptor(StreamInterceptor(reg)),
		grpc.UnaryInterceptor(UnaryInterceptor(reg)),
	)
	testdata.RegisterTestServer(srvr, &testSvc{})

	lis, err := net.Listen("tcp", ":0")
	require.NoError(t, err)

	errQ := make(chan error)

	go func() {
		errQ <- srvr.Serve(lis)
	}()

	cleanup := func() {
		srvr.Stop()
		require.NoError(t, <-errQ)
	}

	cc, err := grpc.DialContext(
		ctx,
		lis.Addr().String(),
		grpc.WithBlock(),
		grpc.WithTransportCredentials(insecure.NewCredentials()),
	)
	require.NoError(t, err)

	return testdata.NewTestClient(cc), cleanup
}

type testSvc struct {
	testdata.UnimplementedTestServer
	repoRequests []*gitalypb.Repository
}

func (ts *testSvc) Unary(ctx context.Context, req *testdata.RepoRequest) (*emptypb.Empty, error) {
	return &emptypb.Empty{}, nil
}

func (ts *testSvc) StreamInput(stream testdata.Test_StreamInputServer) error {
	_, err := stream.Recv()
	return err
}

func (ts *testSvc) StreamOutput(req *testdata.RepoRequest, stream testdata.Test_StreamOutputServer) error {
	return stream.Send(&emptypb.Empty{})
}

func (ts *testSvc) Bidirectional(stream testdata.Test_BidirectionalServer) error {
	_, err := stream.Recv()
	return err
}
