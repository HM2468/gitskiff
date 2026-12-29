package hook

import (
	"context"

	"gitskiff.dev/gitaly/v15/internal/gitlab"
)

// Check reports whether the Rails API is reachable.
func (m *GitLabHookManager) Check(ctx context.Context) (*gitlab.CheckInfo, error) {
	return m.gitlabClient.Check(ctx)
}
