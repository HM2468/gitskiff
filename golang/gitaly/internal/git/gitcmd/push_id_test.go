package gitcmd_test

import (
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
)

func TestPushIdentityAcrossHookPayloads(t *testing.T) {
	user := &gitcmd.UserDetails{UserID: "user-1", Protocol: "web"}
	pre := gitcmd.NewHooksPayload(config.Cfg{}, nil, nil, user, gitcmd.PreReceiveHook, nil)
	require.NotEmpty(t, pre.UserDetails.PushID)
	pushID := pre.UserDetails.PushID
	post := gitcmd.NewHooksPayload(config.Cfg{}, nil, nil, user, gitcmd.PostReceiveHook, nil)
	require.Equal(t, pushID, post.UserDetails.PushID)
	other := gitcmd.NewHooksPayload(config.Cfg{}, nil, nil, &gitcmd.UserDetails{UserID: "user-1"}, gitcmd.ReceivePackHooks, nil)
	require.NotEqual(t, pushID, other.UserDetails.PushID)
}
