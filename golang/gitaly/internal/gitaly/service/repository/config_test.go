package repository

import (
	"bufio"
	"bytes"
	"context"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/transaction"
	"gitlab.com/gitlab-org/gitaly/v15/internal/grpc/metadata"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper/testserver"
	"gitlab.com/gitlab-org/gitaly/v15/internal/transaction/txinfo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/transaction/voting"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"gitlab.com/gitlab-org/gitaly/v15/streamio"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func TestGetConfig(t *testing.T) {
	t.Parallel()
	cfg, client := setupRepositoryServiceWithoutRepo(t)

	ctx := testhelper.Context(t)

	getConfig := func(
		t *testing.T,
		client gitalypb.RepositoryServiceClient,
		repo *gitalypb.Repository,
	) (string, error) {
		stream, err := client.GetConfig(ctx, &gitalypb.GetConfigRequest{
			Repository: repo,
		})
		require.NoError(t, err)

		reader := streamio.NewReader(func() ([]byte, error) {
			response, err := stream.Recv()
			var bytes []byte
			if response != nil {
				bytes = response.Data
			}
			return bytes, err
		})

		contents, err := io.ReadAll(reader)
		return string(contents), err
	}

	t.Run("normal repo", func(t *testing.T) {
		repo, _ := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{
			Seed: gittest.SeedGitLabTest,
		})

		config, err := getConfig(t, client, repo)
		require.NoError(t, err)

		expectedConfig := "[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = true\n"

		if runtime.GOOS == "darwin" {
			expectedConfig = expectedConfig + "\tignorecase = true\n\tprecomposeunicode = true\n"
		}
		require.Equal(t, expectedConfig, config)
	})

	t.Run("missing config", func(t *testing.T) {
		repo, repoPath := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{
			Seed: gittest.SeedGitLabTest,
		})

		configPath := filepath.Join(repoPath, "config")
		require.NoError(t, os.Remove(configPath))

		config, err := getConfig(t, client, repo)
		testhelper.RequireGrpcError(t, status.Errorf(codes.NotFound, "opening gitconfig: open %s: no such file or directory", configPath), err)
		require.Equal(t, "", config)
	})
}

func TestDeleteConfig(t *testing.T) {
	t.Parallel()
	cfg, client := setupRepositoryServiceWithoutRepo(t)

	testcases := []struct {
		desc    string
		addKeys []string
		reqKeys []string
		code    codes.Code
	}{
		{
			desc: "empty request",
		},
		{
			desc:    "keys that don't exist",
			reqKeys: []string{"test.foo", "test.bar"},
		},
		{
			desc:    "mix of keys that do and do not exist",
			addKeys: []string{"test.bar"},
			reqKeys: []string{"test.foo", "test.bar", "test.baz"},
		},
		{
			desc:    "receive.procReceiveRefs",
			addKeys: []string{"receive.procReceiveRefs"},
			reqKeys: []string{"receive.procReceiveRefs"},
		},
	}

	for _, tc := range testcases {
		t.Run(tc.desc, func(t *testing.T) {
			ctx := testhelper.Context(t)

			repo, repoPath := gittest.CloneRepo(t, cfg, cfg.Storages[0])

			for _, k := range tc.addKeys {
				gittest.Exec(t, cfg, "-C", repoPath, "config", k, "blabla")
			}

			//nolint:staticcheck
			_, err := client.DeleteConfig(ctx, &gitalypb.DeleteConfigRequest{Repository: repo, Keys: tc.reqKeys})
			if tc.code == codes.OK {
				require.NoError(t, err)
			} else {
				require.Equal(t, tc.code, status.Code(err), "expected grpc error code")
				return
			}

			actualConfig := gittest.Exec(t, cfg, "-C", repoPath, "config", "-l")
			scanner := bufio.NewScanner(bytes.NewReader(actualConfig))
			for scanner.Scan() {
				for _, k := range tc.reqKeys {
					require.False(t, strings.HasPrefix(scanner.Text(), k+"="), "key %q must not occur in config", k)
				}
			}

			require.NoError(t, scanner.Err())
		})
	}
}

func TestDeleteConfig_transactional(t *testing.T) {
	t.Parallel()

	var votes []voting.Vote
	txManager := transaction.MockManager{
		VoteFn: func(_ context.Context, _ txinfo.Transaction, vote voting.Vote, phase voting.Phase) error {
			votes = append(votes, vote)
			return nil
		},
	}

	ctx := testhelper.Context(t)
	cfg, client := setupRepositoryServiceWithoutRepo(t, testserver.WithTransactionManager(&txManager))
	repo, repoPath := gittest.CreateRepository(t, ctx, cfg)

	ctx, err := txinfo.InjectTransaction(ctx, 1, "node", true)
	require.NoError(t, err)
	ctx = metadata.IncomingToOutgoing(ctx)

	unmodifiedContents := testhelper.MustReadFile(t, filepath.Join(repoPath, "config"))
	gittest.Exec(t, cfg, "-C", repoPath, "config", "delete.me", "now")

	//nolint:staticcheck
	_, err = client.DeleteConfig(ctx, &gitalypb.DeleteConfigRequest{
		Repository: repo,
		Keys:       []string{"delete.me"},
	})
	require.NoError(t, err)

	require.Equal(t, []voting.Vote{
		voting.VoteFromData(unmodifiedContents),
		voting.VoteFromData(unmodifiedContents),
	}, votes)
}

func TestSetConfig(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, client := setupRepositoryServiceWithoutRepo(t)

	testcases := []struct {
		desc     string
		entries  []*gitalypb.SetConfigRequest_Entry
		expected []string
		code     codes.Code
	}{
		{
			desc: "empty request",
		},
		{
			desc: "mix of different types",
			entries: []*gitalypb.SetConfigRequest_Entry{
				{Key: "test.foo1", Value: &gitalypb.SetConfigRequest_Entry_ValueStr{ValueStr: "hello world"}},
				{Key: "test.foo2", Value: &gitalypb.SetConfigRequest_Entry_ValueInt32{ValueInt32: 1234}},
				{Key: "test.foo3", Value: &gitalypb.SetConfigRequest_Entry_ValueBool{ValueBool: true}},
			},
			expected: []string{
				"test.foo1=hello world",
				"test.foo2=1234",
				"test.foo3=true",
			},
		},
		{
			desc: "receive.procReceiveRefs",
			entries: []*gitalypb.SetConfigRequest_Entry{
				{Key: "receive.procReceiveRefs", Value: &gitalypb.SetConfigRequest_Entry_ValueStr{ValueStr: "refs/heads/"}},
			},
		},
		{
			desc: "receive.denyNonFastForwards",
			entries: []*gitalypb.SetConfigRequest_Entry{
				{Key: "receive.denyNonFastForwards", Value: &gitalypb.SetConfigRequest_Entry_ValueBool{ValueBool: true}},
			},
		},
		{
			desc: "http.proxy",
			entries: []*gitalypb.SetConfigRequest_Entry{
				{Key: "http.proxy", Value: &gitalypb.SetConfigRequest_Entry_ValueStr{ValueStr: "http://127.0.0.1:xxx"}},
			},
		},
	}

	for _, tc := range testcases {
		t.Run(tc.desc, func(t *testing.T) {
			repoProto, testRepoPath := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{
				SkipCreationViaService: true,
			})

			//nolint:staticcheck
			_, err := client.SetConfig(ctx, &gitalypb.SetConfigRequest{Repository: repoProto, Entries: tc.entries})

			if tc.code != codes.OK {
				require.Equal(t, tc.code, status.Code(err), "expected grpc error code")
				return
			}

			require.NoError(t, err)

			actualConfigBytes := gittest.Exec(t, cfg, "-C", testRepoPath, "config", "--local", "-l")
			scanner := bufio.NewScanner(bytes.NewReader(actualConfigBytes))

			var actualConfig []string
			for scanner.Scan() {
				actualConfig = append(actualConfig, scanner.Text())
			}
			require.NoError(t, scanner.Err())

			for _, entry := range tc.expected {
				require.Contains(t, actualConfig, entry)
			}
		})
	}
}

func TestSetConfigTransactional(t *testing.T) {
	t.Parallel()

	var votes []voting.Vote
	txManager := transaction.MockManager{
		VoteFn: func(_ context.Context, _ txinfo.Transaction, vote voting.Vote, phase voting.Phase) error {
			votes = append(votes, vote)
			return nil
		},
	}

	ctx := testhelper.Context(t)
	cfg, client := setupRepositoryServiceWithoutRepo(t, testserver.WithTransactionManager(&txManager))

	repoProto, repoPath := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{
		SkipCreationViaService: true,
	})

	ctx, err := txinfo.InjectTransaction(ctx, 1, "node", true)
	require.NoError(t, err)
	ctx = metadata.IncomingToOutgoing(ctx)

	unmodifiedContents := testhelper.MustReadFile(t, filepath.Join(repoPath, "config"))

	//nolint:staticcheck
	_, err = client.SetConfig(ctx, &gitalypb.SetConfigRequest{
		Repository: repoProto,
		Entries: []*gitalypb.SetConfigRequest_Entry{
			{
				Key: "set.me",
				Value: &gitalypb.SetConfigRequest_Entry_ValueStr{
					ValueStr: "something",
				},
			},
		},
	})
	require.NoError(t, err)

	modifiedContents := string(unmodifiedContents) + "[set]\n\tme = something\n"
	require.Equal(t, []voting.Vote{
		voting.VoteFromData([]byte(modifiedContents)),
		voting.VoteFromData([]byte(modifiedContents)),
	}, votes)
}
