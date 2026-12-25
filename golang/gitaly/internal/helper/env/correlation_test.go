package env

import (
	"context"
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/labkit/correlation"
)

func TestContextWithCorrelationFromEnv(t *testing.T) {
	ctx := context.Background()

	t.Run("set", func(t *testing.T) {
		t.Setenv(CorrelationIDKey, "correlation-1")
		require.Equal(t, "correlation-1", correlation.ExtractFromContext(ContextWithCorrelationFromEnv(ctx)))
	})

	t.Run("unset", func(t *testing.T) {
		t.Setenv(CorrelationIDKey, "")
		ctx := correlation.ContextWithCorrelation(ctx, "from-rpc")
		require.Equal(t, "from-rpc", correlation.ExtractFromContext(ContextWithCorrelationFromEnv(ctx)))
	})
}

func TestAppendCorrelationID(t *testing.T) {
	ctx := context.Background()
	env := []string{"PATH=/bin"}

	require.Equal(t,
		[]string{"PATH=/bin", "CORRELATION_ID=correlation-1"},
		AppendCorrelationID(correlation.ContextWithCorrelation(ctx, "correlation-1"), env),
	)
	require.Equal(t, env, AppendCorrelationID(correlation.ContextWithCorrelation(ctx, ""), env))
}
