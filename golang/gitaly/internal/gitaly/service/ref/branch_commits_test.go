package ref

import (
	"errors"
	"fmt"
	"io"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/git/updateref"
	"gitskiff.dev/gitaly/v15/internal/helper"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func TestFindLocalBranches_rawCommitCompatibility(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg, client := setupRefServiceWithoutRepo(t)
	repo, path := gittest.CreateRepository(t, ctx, cfg)
	cache := catfile.NewCache(cfg)
	defer cache.Stop()
	reader, err := cache.ObjectReader(ctx, localrepo.NewTestRepo(t, cfg, repo))
	require.NoError(t, err)
	messages := []string{
		"", "subject\n\nbody\n", "\n\nsubject\ncontinued subject\n\nbody",
		"binary\x00\n\x00message\xff\n", "subject\n\n" + strings.Repeat("x", helper.MaxCommitOrTagMessageSize+1),
	}
	var expected []*gitalypb.FindLocalBranchResponse
	for i, message := range messages {
		name := fmt.Sprintf("branch-%d", i)
		oid := gittest.WriteCommit(t, cfg, path, gittest.WithBranch(name), gittest.WithMessage(strings.ReplaceAll(message, "\x00", "")),
			gittest.WithAuthorName("Raw Commit Author"), gittest.WithAuthorDate(time.Unix(1600000000, 0).In(time.FixedZone("offset", -7*3600))))
		header := strings.SplitN(string(gittest.Exec(t, cfg, "-C", path, "cat-file", "commit", string(oid))), "\n\n", 2)[0]
		if i == 2 {
			header += "\ngpgsig -----BEGIN SSH SIGNATURE-----\n ABCD\n -----END SSH SIGNATURE-----"
		}
		// hash-object also permits messages containing NUL bytes, which
		// commit-tree refuses but a pushed raw object may contain.
		oid = git.ObjectID(strings.TrimSpace(string(gittest.ExecOpts(t, cfg, gittest.ExecConfig{
			Stdin: strings.NewReader(header + "\n\n" + message),
		}, "-C", path, "hash-object", "--literally", "-t", "commit", "-w", "--stdin"))))
		gittest.Exec(t, cfg, "-C", path, "update-ref", "refs/heads/"+name, string(oid))
		gittest.Exec(t, cfg, "-C", path, "update-ref", "refs/remotes/origin/"+name, string(oid))
		commit, err := catfile.GetCommit(ctx, reader, git.Revision(oid))
		require.NoError(t, err)
		expected = append(expected, buildLocalBranch([]byte("refs/heads/"+name), commit))
	}
	stream, err := client.FindLocalBranches(ctx, &gitalypb.FindLocalBranchesRequest{Repository: repo})
	require.NoError(t, err)
	var received []*gitalypb.FindLocalBranchResponse
	for {
		response, err := stream.Recv()
		if errors.Is(err, io.EOF) {
			break
		}
		require.NoError(t, err)
		received = append(received, response.GetBranches()...)
	}
	require.Len(t, received, len(expected))
	for i := range expected {
		testhelper.ProtoEqual(t, expected[i], received[i])
	}
	allStream, err := client.FindAllBranches(ctx, &gitalypb.FindAllBranchesRequest{Repository: repo})
	require.NoError(t, err)
	all := readFindAllBranchesResponsesFromClient(t, allStream)
	remoteStream, err := client.FindAllRemoteBranches(ctx, &gitalypb.FindAllRemoteBranchesRequest{Repository: repo, RemoteName: "origin"})
	require.NoError(t, err)
	remote := readFindAllRemoteBranchesResponsesFromClient(t, remoteStream)
	require.Len(t, all, 2*len(expected))
	require.Len(t, remote, len(expected))
	for i, branch := range expected {
		remoteName := []byte(strings.Replace(string(branch.GetName()), "refs/heads/", "refs/remotes/origin/", 1))
		testhelper.ProtoEqual(t, &gitalypb.FindAllBranchesResponse_Branch{Name: branch.GetName(), Target: branch.GetCommit()}, all[i])
		testhelper.ProtoEqual(t, &gitalypb.FindAllBranchesResponse_Branch{Name: remoteName, Target: branch.GetCommit()}, all[len(expected)+i])
		testhelper.ProtoEqual(t, &gitalypb.Branch{Name: remoteName, TargetCommit: branch.GetCommit()}, remote[i])
	}
}

func BenchmarkFindLocalBranches(b *testing.B) {
	for _, count := range []int{100, 1000} {
		b.Run(fmt.Sprint(count), func(b *testing.B) {
			ctx := testhelper.Context(b)
			cfg, client := setupRefServiceWithoutRepo(b)
			repo, path := gittest.CreateRepository(b, ctx, cfg)
			oid := gittest.WriteCommit(b, cfg, path, gittest.WithBranch("branch-00000"), gittest.WithMessage("Benchmark subject\n\nBenchmark body\n"))
			updater, err := updateref.New(ctx, localrepo.NewTestRepo(b, cfg, repo))
			require.NoError(b, err)
			defer testhelper.MustClose(b, updater)
			require.NoError(b, updater.Start())
			for i := 1; i < count; i++ {
				require.NoError(b, updater.Create(git.ReferenceName(fmt.Sprintf("refs/heads/branch-%05d", i)), oid))
			}
			require.NoError(b, updater.Commit())
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				stream, err := client.FindLocalBranches(ctx, &gitalypb.FindLocalBranchesRequest{Repository: repo})
				if err != nil {
					b.Fatal(err)
				}
				received := 0
				for {
					response, err := stream.Recv()
					if errors.Is(err, io.EOF) {
						break
					}
					if err != nil {
						b.Fatal(err)
					}
					received += len(response.GetBranches())
				}
				if received != count {
					b.Fatalf("received %d branches, want %d", received, count)
				}
			}
			b.StopTimer()
		})
	}
}

func BenchmarkFindAllBranchRPCs(b *testing.B) {
	ctx := testhelper.Context(b)
	cfg, client := setupRefServiceWithoutRepo(b)
	repo, path := gittest.CreateRepository(b, ctx, cfg)
	oid := gittest.WriteCommit(b, cfg, path, gittest.WithMessage("benchmark\n\nbody"))
	updater, err := updateref.New(ctx, localrepo.NewTestRepo(b, cfg, repo))
	require.NoError(b, err)
	defer testhelper.MustClose(b, updater)
	require.NoError(b, updater.Start())
	for i := 0; i < 1000; i++ {
		require.NoError(b, updater.Create(git.ReferenceName(fmt.Sprintf("refs/heads/branch-%05d", i)), oid))
		require.NoError(b, updater.Create(git.ReferenceName(fmt.Sprintf("refs/remotes/origin/branch-%05d", i)), oid))
	}
	require.NoError(b, updater.Commit())
	for _, remote := range []bool{false, true} {
		name := "all"
		if remote {
			name = "remote"
		}
		b.Run(name, func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				count := 0
				if remote {
					stream, err := client.FindAllRemoteBranches(ctx, &gitalypb.FindAllRemoteBranchesRequest{Repository: repo, RemoteName: "origin"})
					require.NoError(b, err)
					for {
						response, err := stream.Recv()
						if errors.Is(err, io.EOF) {
							break
						}
						require.NoError(b, err)
						count += len(response.GetBranches())
					}
					require.Equal(b, 1000, count)
				} else {
					stream, err := client.FindAllBranches(ctx, &gitalypb.FindAllBranchesRequest{Repository: repo})
					require.NoError(b, err)
					for {
						response, err := stream.Recv()
						if errors.Is(err, io.EOF) {
							break
						}
						require.NoError(b, err)
						count += len(response.GetBranches())
					}
					require.Equal(b, 2000, count)
				}
			}
		})
	}
}
