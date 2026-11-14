package gitcmd_test

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/featureflag"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
	"gitskiff.dev/gitaly/v15/internal/transaction/txinfo"
)

func TestHooksPayload(t *testing.T) {
	cfg, repo, _ := testcfg.BuildWithRepo(t)

	tx := txinfo.Transaction{
		ID:      1234,
		Node:    "primary",
		Primary: true,
	}

	t.Run("envvar has proper name", func(t *testing.T) {
		env, err := gitcmd.NewHooksPayload(cfg, repo, nil, nil, gitcmd.AllHooks, nil).Env()
		require.NoError(t, err)
		require.True(t, strings.HasPrefix(env, gitcmd.EnvHooksPayload+"="))
	})

	t.Run("roundtrip succeeds", func(t *testing.T) {
		env, err := gitcmd.NewHooksPayload(cfg, repo, nil, nil, gitcmd.PreReceiveHook, featureflag.Raw{"flag-key": "flag-value"}).Env()
		require.NoError(t, err)

		payload, err := gitcmd.HooksPayloadFromEnv([]string{
			"UNRELATED=value",
			env,
			"ANOTHOR=unrelated-value",
			gitcmd.EnvHooksPayload + "_WITH_SUFFIX=is-ignored",
		})
		require.NoError(t, err)

		require.Equal(t, gitcmd.HooksPayload{
			Repo:           repo,
			RuntimeDir:     cfg.RuntimeDir,
			InternalSocket: cfg.InternalSocketPath(),
			RequestedHooks: gitcmd.PreReceiveHook,
			FeatureFlags:   featureflag.Raw{"flag-key": "flag-value"},
		}, payload)
	})

	t.Run("roundtrip with transaction succeeds", func(t *testing.T) {
		env, err := gitcmd.NewHooksPayload(cfg, repo, &tx, nil, gitcmd.UpdateHook, nil).Env()
		require.NoError(t, err)

		payload, err := gitcmd.HooksPayloadFromEnv([]string{env})
		require.NoError(t, err)

		require.Equal(t, gitcmd.HooksPayload{
			Repo:           repo,
			RuntimeDir:     cfg.RuntimeDir,
			InternalSocket: cfg.InternalSocketPath(),
			Transaction:    &tx,
			RequestedHooks: gitcmd.UpdateHook,
		}, payload)
	})

	t.Run("missing envvar", func(t *testing.T) {
		_, err := gitcmd.HooksPayloadFromEnv([]string{"OTHER_ENV=foobar"})
		require.Error(t, err)
		require.Equal(t, gitcmd.ErrPayloadNotFound, err)
	})

	t.Run("bogus value", func(t *testing.T) {
		_, err := gitcmd.HooksPayloadFromEnv([]string{gitcmd.EnvHooksPayload + "=foobar"})
		require.Error(t, err)
	})

	t.Run("receive hooks payload", func(t *testing.T) {
		env, err := gitcmd.NewHooksPayload(cfg, repo, nil, &gitcmd.UserDetails{
			UserID:   "1234",
			Username: "user",
			Protocol: "ssh",
		}, gitcmd.PostReceiveHook, nil).Env()
		require.NoError(t, err)

		payload, err := gitcmd.HooksPayloadFromEnv([]string{
			env,
			"GL_ID=wrong",
			"GL_USERNAME=wrong",
			"GL_PROTOCOL=wrong",
		})
		require.NoError(t, err)

		require.Equal(t, gitcmd.HooksPayload{
			Repo:                repo,
			RuntimeDir:          cfg.RuntimeDir,
			InternalSocket:      cfg.InternalSocketPath(),
			InternalSocketToken: cfg.Auth.Token,
			UserDetails: &gitcmd.UserDetails{
				PushID:   payload.UserDetails.PushID,
				UserID:   "1234",
				Username: "user",
				Protocol: "ssh",
			},
			RequestedHooks: gitcmd.PostReceiveHook,
		}, payload)
	})
}

func TestHooksPayload_IsHookRequested(t *testing.T) {
	for _, tc := range []struct {
		desc       string
		configured gitcmd.Hook
		request    gitcmd.Hook
		expected   bool
	}{
		{
			desc:       "exact match",
			configured: gitcmd.PreReceiveHook,
			request:    gitcmd.PreReceiveHook,
			expected:   true,
		},
		{
			desc:       "hook matches a set",
			configured: gitcmd.PreReceiveHook | gitcmd.PostReceiveHook,
			request:    gitcmd.PreReceiveHook,
			expected:   true,
		},
		{
			desc:       "no match",
			configured: gitcmd.PreReceiveHook,
			request:    gitcmd.PostReceiveHook,
			expected:   false,
		},
		{
			desc:       "no match with a set",
			configured: gitcmd.PreReceiveHook | gitcmd.UpdateHook,
			request:    gitcmd.PostReceiveHook,
			expected:   false,
		},
		{
			desc:       "no match with nothing set",
			configured: 0,
			request:    gitcmd.PostReceiveHook,
			expected:   false,
		},
		{
			desc:       "pre-receive hook with AllHooks",
			configured: gitcmd.AllHooks,
			request:    gitcmd.PreReceiveHook,
			expected:   true,
		},
		{
			desc:       "post-receive hook with AllHooks",
			configured: gitcmd.AllHooks,
			request:    gitcmd.PostReceiveHook,
			expected:   true,
		},
		{
			desc:       "update hook with AllHooks",
			configured: gitcmd.AllHooks,
			request:    gitcmd.UpdateHook,
			expected:   true,
		},
		{
			desc:       "reference-transaction hook with AllHooks",
			configured: gitcmd.AllHooks,
			request:    gitcmd.ReferenceTransactionHook,
			expected:   true,
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			actual := gitcmd.HooksPayload{
				RequestedHooks: tc.configured,
			}.IsHookRequested(tc.request)
			require.Equal(t, tc.expected, actual)
		})
	}
}
