package gittest_test

import (
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gittest"
	"gitlab.com/gitlab-org/gitaly/v15/internal/helper/text"
	"gitlab.com/gitlab-org/gitaly/v15/internal/testhelper/testcfg"
)

func TestWriteCommit(t *testing.T) {
	cfg, _, repoPath := testcfg.BuildWithRepo(t)

	treeEntryA := gittest.TreeEntry{Path: "file", Mode: "100644", Content: "something"}

	treeA := gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{treeEntryA})
	treeB := gittest.WriteTree(t, cfg, repoPath, []gittest.TreeEntry{
		{Path: "file", Mode: "100644", Content: "changed"},
	})
	commitA := gittest.WriteCommit(t, cfg, repoPath, gittest.WithTree(treeA))
	commitB := gittest.WriteCommit(t, cfg, repoPath, gittest.WithTree(treeB))

	for _, tc := range []struct {
		desc                string
		opts                []gittest.WriteCommitOption
		expectedCommit      string
		expectedTreeEntries []gittest.TreeEntry
		expectedRevUpdate   git.Revision
	}{
		{
			desc: "no options",
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
		},
		{
			desc: "with commit message",
			opts: []gittest.WriteCommitOption{
				gittest.WithMessage("my custom message\n\nfoobar\n"),
			},
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"my custom message",
				"",
				"foobar",
			}, "\n"),
		},
		{
			desc: "with author",
			opts: []gittest.WriteCommitOption{
				gittest.WithAuthorName("John Doe"),
				gittest.WithAuthorDate(time.Date(2005, 4, 7, 15, 13, 13, 0, time.FixedZone("UTC-7", -7*60*60))),
			},
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author John Doe <scrooge@mcduck.com> 1112911993 -0700",
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
		},
		{
			desc: "with committer",
			opts: []gittest.WriteCommitOption{
				gittest.WithCommitterName("John Doe"),
				gittest.WithCommitterDate(time.Date(2005, 4, 7, 15, 13, 13, 0, time.FixedZone("UTC-7", -7*60*60))),
			},
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer John Doe <scrooge@mcduck.com> 1112911993 -0700",
				"",
				"message",
			}, "\n"),
		},
		{
			desc: "with no parents",
			opts: []gittest.WriteCommitOption{
				gittest.WithParents(),
			},
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
		},
		{
			desc: "with multiple parents",
			opts: []gittest.WriteCommitOption{
				gittest.WithParents(commitA, commitB),
			},
			expectedCommit: strings.Join([]string{
				"tree " + treeA.String(),
				"parent " + commitA.String(),
				"parent " + commitB.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
		},
		{
			desc: "with branch",
			opts: []gittest.WriteCommitOption{
				gittest.WithBranch("foo"),
			},
			expectedCommit: strings.Join([]string{
				"tree " + gittest.DefaultObjectHash.EmptyTreeOID.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
			expectedRevUpdate: "refs/heads/foo",
		},
		{
			desc: "with tree entry",
			opts: []gittest.WriteCommitOption{
				gittest.WithTreeEntries(treeEntryA),
			},
			expectedCommit: strings.Join([]string{
				"tree " + treeA.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
			expectedTreeEntries: []gittest.TreeEntry{treeEntryA},
		},
		{
			desc: "with tree",
			opts: []gittest.WriteCommitOption{
				gittest.WithTree(treeA),
			},
			expectedCommit: strings.Join([]string{
				"tree " + treeA.String(),
				"author " + gittest.DefaultCommitterSignature,
				"committer " + gittest.DefaultCommitterSignature,
				"",
				"message",
			}, "\n"),
			expectedTreeEntries: []gittest.TreeEntry{
				{
					Content: "something",
					Mode:    "100644",
					Path:    "file",
				},
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			oid := gittest.WriteCommit(t, cfg, repoPath, tc.opts...)

			commit := gittest.Exec(t, cfg, "-C", repoPath, "cat-file", "-p", oid.String())

			require.Equal(t, tc.expectedCommit, text.ChompBytes(commit))

			if tc.expectedTreeEntries != nil {
				gittest.RequireTree(t, cfg, repoPath, oid.String(), tc.expectedTreeEntries)
			}

			if tc.expectedRevUpdate != "" {
				updatedOID := gittest.Exec(t, cfg, "-C", repoPath, "rev-parse", tc.expectedRevUpdate.String())
				require.Equal(t, oid, git.ObjectID(text.ChompBytes(updatedOID)))
			}
		})
	}
}
