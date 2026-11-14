package limithandler

import (
	"context"
	"errors"
	"fmt"
	"sync"

	grpcmwtags "github.com/grpc-ecosystem/go-grpc-middleware/tags"
	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
	"google.golang.org/grpc"
)

type GateLimitedFunc func(error) (resp interface{}, err error)

const (
	GlobalReadKey  = "gate-global-read-key"
	GlobalWriteKey = "gate-global-write-key"
)

var (
	gateReadConcurrenLimitGauge = promauto.NewGauge(
		prometheus.GaugeOpts{
			Name: "gitaly_gate_read_concurren_limit",
			Help: "Gate rpc calls read concurren limit",
		},
	)

	gateWriteConcurrenLimitGauge = promauto.NewGauge(
		prometheus.GaugeOpts{
			Name: "gitaly_gate_write_concurren_limit",
			Help: "Gate rpc calls read concurren limit",
		},
	)

	gateReadConcurrenCurrentGauge = promauto.NewGauge(
		prometheus.GaugeOpts{
			Name: "gitaly_gate_read_concurren_current",
			Help: "Gate rpc calls read concurren",
		},
	)

	gateWriteConcurrenCurrentGauge = promauto.NewGauge(
		prometheus.GaugeOpts{
			Name: "gitaly_gate_write_concurren_current",
			Help: "Gate rpc calls write concurren",
		},
	)
)
var (
	ErrTooManyReadConnections  = errors.New("Storage server too many read connections")
	ErrTooManyWriteConnections = errors.New("Storage server too many write connections")

	GateReadOperationsMap = map[string]int{
		"/gitaly.SSHService/SSHUploadPackWithSidechannel":        1,
		"/gitaly.SSHService/SSHUploadArchive":                    1,
		"/gitaly.SmartHTTPService/InfoRefsUploadPack":            1,
		"/gitaly.SmartHTTPService/PostUploadPackWithSidechannel": 1,
	}

	GateWriteOperationsMap = map[string]int{
		"/gitaly.SSHService/SSHReceivePack":            1,
		"/gitaly.SmartHTTPService/InfoRefsReceivePack": 1,
		"/gitaly.SmartHTTPService/PostReceivePack":     1,
	}
)

type GateLimiter struct {
	concurrentMap map[string]int
	globalWrite   int
	globalRead    int
	mux           *sync.Mutex
}

type gateWrappedStream struct {
	grpc.ServerStream
	info        *grpc.StreamServerInfo
	GateLimiter *GateLimiter
	initial     bool
}

func NewGateLimiter(globalMaxRead, globalMaxWrite int) GateLimiter {
	gateReadConcurrenLimitGauge.Set(float64(globalMaxRead))
	gateWriteConcurrenLimitGauge.Set(float64(globalMaxWrite))

	return GateLimiter{
		globalWrite:   globalMaxWrite,
		globalRead:    globalMaxRead,
		mux:           &sync.Mutex{},
		concurrentMap: map[string]int{GlobalReadKey: 0, GlobalWriteKey: 0},
	}
}

func IsGateRequest(fullMethod string) bool {
	return IsGateReadRequest(fullMethod) || IsGateWriteRequest(fullMethod)
}

func IsGateWriteRequest(fullMethod string) bool {
	if _, ok := GateWriteOperationsMap[fullMethod]; ok {
		return true
	}

	return false
}

func IsGateReadRequest(fullMethod string) bool {
	if _, ok := GateReadOperationsMap[fullMethod]; ok {
		return true
	}

	return false
}

// getRepoAndConcurrentQuota returns the repo path from context tags.
// Per-repo concurrent quota is no longer supported; quota is always 0.
func (p *GateLimiter) getRepoAndConcurrentQuota(ctx context.Context) (string, int) {
	tags := grpcmwtags.Extract(ctx)
	ctxValue := tags.Values()["grpc.request.repoPath"]
	if ctxValue == nil {
		return "", 0
	}

	s, ok := ctxValue.(string)
	if !ok {
		return "", 0
	}

	return s, 0
}

func (p *GateLimiter) getCurrent(lockKey string) int {
	p.mux.Lock()
	defer p.mux.Unlock()

	p.concurrentMap[lockKey]++
	return p.concurrentMap[lockKey]
}

func (p *GateLimiter) putCurrent(lockKey string) {
	p.mux.Lock()
	defer p.mux.Unlock()

	p.concurrentMap[lockKey]--
	if p.concurrentMap[lockKey] <= 0 {
		delete(p.concurrentMap, lockKey)
	}
}

func (p *GateLimiter) Limit(ctx context.Context, fullMethod string, f GateLimitedFunc) (interface{}, error) {
	lockKey, srcq := p.getRepoAndConcurrentQuota(ctx)
	if lockKey == "" || srcq <= 0 {
		return f(nil)
	}

	rc := p.getCurrent(lockKey)
	defer p.putCurrent(lockKey)
	if rc > srcq {
		return f(fmt.Errorf("More than %d connections", srcq))
	}

	var key string
	var max int
	var err error
	var gauge prometheus.Gauge
	if IsGateWriteRequest(fullMethod) {
		key = GlobalWriteKey
		max = p.globalWrite
		err = ErrTooManyWriteConnections
		gauge = gateWriteConcurrenCurrentGauge
	} else {
		key = GlobalReadKey
		max = p.globalRead
		err = ErrTooManyReadConnections
		gauge = gateReadConcurrenCurrentGauge
	}

	gc := p.getCurrent(key)
	defer p.putCurrent(key)

	gauge.Set(float64(gc))

	if gc > max {
		return f(err)
	}

	return f(nil)
}

func (p *GateLimiter) UnaryInterceptor() grpc.UnaryServerInterceptor {
	return func(ctx context.Context, req interface{}, info *grpc.UnaryServerInfo, handler grpc.UnaryHandler) (interface{}, error) {
		// only filter gate request
		if !IsGateRequest(info.FullMethod) {
			return handler(ctx, req)
		}

		return p.Limit(ctx, info.FullMethod, func(err error) (interface{}, error) {
			if err != nil {
				return nil, err
			}
			return handler(ctx, req)
		})
	}
}

func (p *GateLimiter) StreamInterceptor() grpc.StreamServerInterceptor {
	return func(srv interface{}, stream grpc.ServerStream, info *grpc.StreamServerInfo, handler grpc.StreamHandler) error {
		// only filter gate request
		if !IsGateRequest(info.FullMethod) {
			return handler(srv, stream)
		}

		wrapper := &gateWrappedStream{stream, info, p, true}
		return handler(srv, wrapper)
	}
}

func (w *gateWrappedStream) RecvMsg(m interface{}) error {
	if err := w.ServerStream.RecvMsg(m); err != nil {
		return err
	}

	// Only perform limiting on the first request of a stream
	if !w.initial {
		return nil
	}

	w.initial = false

	ctx := w.Context()

	ready := make(chan struct{})
	errChan := make(chan error)
	go w.GateLimiter.Limit(ctx, w.info.FullMethod, func(err error) (interface{}, error) {
		if err == nil {
			close(ready)
			<-ctx.Done()
			return nil, nil
		}
		errChan <- err
		return nil, nil
	})

	select {
	case err := <-errChan:
		return err
	case <-ctx.Done():
		return ctx.Err()
	case <-ready:
		// It's our turn!
		return nil
	}
}
