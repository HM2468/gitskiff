package maintenancehandler

import (
	"context"

	"github.com/grpc-ecosystem/go-grpc-middleware/logging/logrus/ctxlogrus"
	"github.com/prometheus/client_golang/prometheus"
	"gitlab.com/gitlab-org/labkit/log"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
	"gitskiff.dev/gitaly/v15/internal/grpc/protoregistry"
	"gitskiff.dev/gitaly/v15/internal/helper"
	"google.golang.org/grpc"
	"google.golang.org/protobuf/proto"
)

var (
	fullMethods = map[string]bool{
		"/gitaly.OperationService/UserCherryPick":        true,
		"/gitaly.OperationService/UserCommitFiles":       true,
		"/gitaly.OperationService/UserDeleteBranch":      true,
		"/gitaly.OperationService/UserDeleteTag":         true,
		"/gitaly.OperationService/UserMergeBranch":       true,
		"/gitaly.OperationService/UserMergeToRef":        true,
		"/gitaly.OperationService/UserRebaseConfirmable": true,
		"/gitaly.OperationService/UserRewriteCommit":     true,
		"/gitaly.OperationService/UserRevert":            true,
		"/gitaly.OperationService/UserSquash":            true,
		"/gitaly.RepositoryService/FetchInternal":        true,
		"/gitaly.RepositoryService/FetchSourceBranch":    true,
		"/gitaly.SmartHTTPService/PostReceivePack":       true,
		"/gitaly.SSHService/SSHReceivePack":              true,
	}

	heavyMutatorCounterMetric = prometheus.NewGaugeVec(
		prometheus.GaugeOpts{
			Name: "gitaly_heavy_mutator_counter_length",
			Help: "Length of heavy mutator counter",
		},
		[]string{"storage"},
	)
)

var heavyMutatorCounters map[string]*helper.LruCounter

// InitHeavyMutatorCounters creates one heavy mutator counter per configured storage.
func InitHeavyMutatorCounters(cfg config.Cfg) {
	prometheus.MustRegister(heavyMutatorCounterMetric)

	heavyMutatorCounters = make(map[string]*helper.LruCounter)
	for _, s := range cfg.Storages {
		heavyMutatorCounters[s.Name] = helper.NewLruCounter(10_000, 50)
	}
}

// HeavyMutatorCounterInstance returns the counter of a storage, and whether there is one.
func HeavyMutatorCounterInstance(storage string) (*helper.LruCounter, bool) {
	heavyMutatorCounter, ok := heavyMutatorCounters[storage]
	return heavyMutatorCounter, ok
}

// UnaryInterceptor returns a Unary Interceptor
func UnaryInterceptor(reg *protoregistry.Registry) grpc.UnaryServerInterceptor {
	return func(ctx context.Context, req interface{}, info *grpc.UnaryServerInfo, handler grpc.UnaryHandler) (interface{}, error) {
		heavyMutatorCount(ctx, req, info.FullMethod, reg)
		return handler(ctx, req)
	}
}

// StreamInterceptor returns a Stream Interceptor
func StreamInterceptor(reg *protoregistry.Registry) grpc.StreamServerInterceptor {
	return func(srv interface{}, stream grpc.ServerStream, info *grpc.StreamServerInfo, handler grpc.StreamHandler) error {
		wrapper := &wrappedStream{stream, info, reg, true}
		return handler(srv, wrapper)
	}
}

type wrappedStream struct {
	grpc.ServerStream
	info    *grpc.StreamServerInfo
	reg     *protoregistry.Registry
	initial bool
}

func (w *wrappedStream) RecvMsg(m interface{}) error {
	if err := w.ServerStream.RecvMsg(m); err != nil {
		return err
	}

	if !w.initial {
		return nil
	}

	w.initial = false

	heavyMutatorCount(w.Context(), m, w.info.FullMethod, w.reg)

	return nil
}

func heavyMutatorCount(ctx context.Context, req interface{}, fullMethod string, reg *protoregistry.Registry) {
	if _, ok := fullMethods[fullMethod]; !ok {
		return
	}

	mInfo, err := reg.LookupMethod(fullMethod)
	if err != nil {
		return
	}

	pbReq, ok := req.(proto.Message)
	if !ok {
		return
	}

	target, err := mInfo.TargetRepo(pbReq)
	if err != nil || target.GetStorageName() == "" || target.GetRelativePath() == "" {
		return
	}

	heavyMutatorCounter, ok := HeavyMutatorCounterInstance(target.GetStorageName())
	if !ok {
		return
	}

	count := heavyMutatorCounter.Incr(target.GetRelativePath())

	ctxlogrus.Extract(ctx).WithFields(log.Fields{
		"heavy_mutator_count": count,
	}).Info("heavy mutator count")

	heavyMutatorCounterMetric.WithLabelValues(target.GetStorageName()).
		Set(float64(heavyMutatorCounter.Len()))
}
