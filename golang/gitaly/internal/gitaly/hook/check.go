package hook

import (
	"context"

	"gitskiff.dev/gitaly/v15/internal/gitlab"
)

// nolint: revive,stylecheck // This is unintentionally missing documentation.
func (m *GitLabHookManager) Check(ctx context.Context) (*gitlab.CheckInfo, error) {
	return m.gitlabClient.Check(ctx)
}
