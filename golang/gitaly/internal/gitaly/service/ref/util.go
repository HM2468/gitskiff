package ref

import (
	"bytes"
	"fmt"

	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

var localBranchFormatFields = []string{"%(refname)", "%(objectname)"}

func parseRef(ref []byte) ([][]byte, error) {
	elements := bytes.Split(ref, []byte("\x00"))
	if len(elements) != len(localBranchFormatFields) {
		return nil, fmt.Errorf("error parsing ref %q", ref)
	}
	return elements, nil
}

func buildLocalBranch(name []byte, target *gitalypb.GitCommit) *gitalypb.FindLocalBranchResponse {
	response := &gitalypb.FindLocalBranchResponse{
		Name: name,
	}

	if target == nil {
		return response
	}

	response.Commit = target

	// all code below exists for compatibility and must be removed after
	// https://gitlab.com/gitlab-org/gitlab/issues/205685
	response.CommitId = target.GetId()
	response.CommitSubject = target.GetSubject()

	if author := target.GetAuthor(); author != nil {
		response.CommitAuthor = &gitalypb.FindLocalBranchCommitAuthor{
			Name:     author.GetName(),
			Email:    author.GetEmail(),
			Date:     author.GetDate(),
			Timezone: author.GetTimezone(),
		}
	}

	if committer := target.GetCommitter(); committer != nil {
		response.CommitCommitter = &gitalypb.FindLocalBranchCommitAuthor{
			Name:     committer.GetName(),
			Email:    committer.GetEmail(),
			Date:     committer.GetDate(),
			Timezone: committer.GetTimezone(),
		}
	}

	return response
}
