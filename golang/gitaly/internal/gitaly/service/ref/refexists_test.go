package ref

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
)

func TestRefExists(t *testing.T) {
	ctx := testhelper.Context(t)
	_, repo, _, client := setupRefService(ctx, t)

	badRepo := &gitalypb.Repository{StorageName: "invalid", RelativePath: "/etc/"}

	tests := []struct {
		name    string
		ref     string
		want    bool
		repo    *gitalypb.Repository
		wantErr codes.Code
	}{
		{"master", "refs/heads/master", true, repo, codes.OK},
		{"v1.0.0", "refs/tags/v1.0.0", true, repo, codes.OK},
		{"quoted", "refs/heads/'test'", true, repo, codes.OK},
		{"unicode exists", "refs/heads/ʕ•ᴥ•ʔ", true, repo, codes.OK},
		{"unicode missing", "refs/tags/अस्तित्वहीन", false, repo, codes.OK},
		{"spaces", "refs/ /heads", false, repo, codes.OK},
		{"haxxors", "refs/; rm -rf /tmp/*", false, repo, codes.OK},
		{"dashes", "--", false, repo, codes.InvalidArgument},
		{"blank", "", false, repo, codes.InvalidArgument},
		{"not tags or branches", "refs/heads/remotes/origin", false, repo, codes.OK},
		{"wildcards", "refs/heads/*", false, repo, codes.OK},
		{"invalid repos", "refs/heads/master", false, badRepo, codes.InvalidArgument},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			req := &gitalypb.RefExistsRequest{Repository: tt.repo, Ref: []byte(tt.ref)}

			got, err := client.RefExists(ctx, req)

			if structerr.GRPCCode(err) != tt.wantErr {
				t.Errorf("server.RefExists() error = %v, wantErr %v", err, tt.wantErr)
				return
			}

			if tt.wantErr != codes.OK {
				if got != nil {
					t.Errorf("server.RefExists() = %v, want null", got)
				}
				return
			}

			if got.GetValue() != tt.want {
				t.Errorf("server.RefExists() = %v, want %v", got.GetValue(), tt.want)
			}
		})
	}
}

func TestRefExists_danglingReference(t *testing.T) {
	t.Parallel()

	ctx := testhelper.Context(t)
	cfg, repo, repoPath, client := setupRefService(ctx, t)

	removeObject := func(t *testing.T, oid git.ObjectID) {
		hex := oid.String()
		require.NoError(t, os.Remove(filepath.Join(repoPath, "objects", hex[0:2], hex[2:])))
	}

	// The packed case must be set up first: pack-refs runs before any object is
	// deleted, and refs written afterwards stay loose.
	packedDanglingCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithMessage("packed dangling"))
	packedDanglingRef := git.ReferenceName("refs/keep-around/" + packedDanglingCommitID.String())
	gittest.WriteRef(t, cfg, repoPath, packedDanglingRef, packedDanglingCommitID)
	gittest.Exec(t, cfg, "-C", repoPath, "pack-refs", "--all")
	removeObject(t, packedDanglingCommitID)

	danglingCommitID := gittest.WriteCommit(t, cfg, repoPath, gittest.WithMessage("dangling"))
	danglingRef := git.ReferenceName("refs/keep-around/" + danglingCommitID.String())
	gittest.WriteRef(t, cfg, repoPath, danglingRef, danglingCommitID)
	removeObject(t, danglingCommitID)

	for _, tc := range []struct {
		desc     string
		ref      git.ReferenceName
		commitID git.ObjectID
	}{
		{"dangling reference", danglingRef, danglingCommitID},
		{"packed dangling reference", packedDanglingRef, packedDanglingCommitID},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			_, err := client.RefExists(ctx, &gitalypb.RefExistsRequest{
				Repository: repo,
				Ref:        []byte(tc.ref),
			})
			testhelper.RequireGrpcError(t, structerr.NewFailedPrecondition(
				"reference %q points to missing object %s", tc.ref, tc.commitID,
			).WithDetail(&gitalypb.RefExistsError{
				Error: &gitalypb.RefExistsError_UnresolvableReference{
					UnresolvableReference: &gitalypb.ReferenceUnresolvableError{
						ReferenceName: []byte(tc.ref),
						Oid:           tc.commitID.String(),
					},
				},
			}), err)
		})
	}
}
