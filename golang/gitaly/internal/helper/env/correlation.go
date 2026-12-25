package env

import (
	"context"
	"os"

	"gitlab.com/gitlab-org/labkit/correlation"
)

// CorrelationIDKey is the environment variable that carries the correlation ID of an RPC to the
// processes Gitaly spawns (git, gitaly-hooks, gitaly-ssh, gitaly-lfs-smudge), so their logs can be
// tied to the RPC.
const CorrelationIDKey = "CORRELATION_ID"

// ContextWithCorrelationFromEnv returns ctx carrying the correlation ID found in CorrelationIDKey,
// or ctx itself if the variable is not set.
func ContextWithCorrelationFromEnv(ctx context.Context) context.Context {
	if id := os.Getenv(CorrelationIDKey); id != "" {
		return correlation.ContextWithCorrelation(ctx, id)
	}
	return ctx
}

// AppendCorrelationID appends CorrelationIDKey with the correlation ID of ctx to env, if ctx has one.
func AppendCorrelationID(ctx context.Context, env []string) []string {
	if id := correlation.ExtractFromContext(ctx); id != "" {
		return append(env, CorrelationIDKey+"="+id)
	}
	return env
}
