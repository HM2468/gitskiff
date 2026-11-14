package ref

import (
	"fmt"

	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func (s *server) FindAllRemoteBranches(req *gitalypb.FindAllRemoteBranchesRequest, stream gitalypb.RefService_FindAllRemoteBranchesServer) error {
	if err := validateFindAllRemoteBranchesRequest(req); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	if err := s.findAllRemoteBranches(req, stream); err != nil {
		return structerr.NewInternal("%w", err)
	}

	return nil
}

func (s *server) findAllRemoteBranches(req *gitalypb.FindAllRemoteBranchesRequest, stream gitalypb.RefService_FindAllRemoteBranchesServer) error {
	repo := s.localrepo(req.GetRepository())

	ctx := stream.Context()
	opts := buildFindRefsOpts(ctx, nil)
	return s.sendBranchesFromRefs(ctx, repo, []string{"refs/remotes/" + req.GetRemoteName()}, opts, nil, func(entries []branchCommit) error {
		branches := make([]*gitalypb.Branch, 0, len(entries))
		for _, entry := range entries {
			branches = append(branches, &gitalypb.Branch{Name: []byte(entry.name), TargetCommit: entry.commit})
		}
		return stream.Send(&gitalypb.FindAllRemoteBranchesResponse{Branches: branches})
	})
}

func validateFindAllRemoteBranchesRequest(req *gitalypb.FindAllRemoteBranchesRequest) error {
	if req.GetRepository() == nil {
		return fmt.Errorf("empty Repository")
	}

	if len(req.GetRemoteName()) == 0 {
		return fmt.Errorf("empty RemoteName")
	}

	return nil
}
