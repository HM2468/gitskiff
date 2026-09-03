package commit

import (
	"bytes"
	"fmt"
	"io/ioutil"
	"strconv"
	"strings"

	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

func (s *server) GetInfoByShortLog(req *gitalypb.GetInfoByShortLogRequest, stream gitalypb.CommitService_GetInfoByShortLogServer) error {
	ctx := stream.Context()

	if err := validateGetInfoByShortLogRequest(req); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	subCmd := gitcmd.Command{
		Name:  "shortlog",
		Flags: []gitcmd.Option{gitcmd.Flag{Name: "--summary"}, gitcmd.Flag{Name: "--email"}, gitcmd.Flag{Name: "--numbered"}},
		Args:  []string{string(req.GetRevision())},
	}

	if group := req.GetGroup(); group == gitalypb.GetInfoByShortLogRequest_COMMITTER {
		subCmd.Flags = append(subCmd.Flags, gitcmd.Flag{Name: "--committer"})
	}

	cmd, err := s.gitCmdFactory.New(ctx, req.Repository, subCmd, gitcmd.WithSetupStdout())
	if err != nil {
		if _, ok := status.FromError(err); ok {
			return err
		}
		return status.Errorf(codes.Internal, "GetInfoByShortLog: cmd: %v", err)
	}

	shortLogStr, readAllErr := ioutil.ReadAll(cmd)
	if readAllErr != nil {
		return readAllErr
	}
	if err := cmd.Wait(); err != nil {
		return err
	}

	shortLogStr = bytes.TrimSpace(shortLogStr)
	if err := formatAndSend(string(shortLogStr), stream); err != nil {
		return err
	}
	return nil
}

func validateGetInfoByShortLogRequest(req *gitalypb.GetInfoByShortLogRequest) error {
	if req.GetRepository() == nil {
		return fmt.Errorf("empty Repository")
	}

	// check revision, don't allowed empty
	if err := git.ValidateRevision(req.GetRevision()); err != nil {
		return err
	}

	return nil
}

func formatAndSend(output string, stream gitalypb.CommitService_GetInfoByShortLogServer) error {
	res := &gitalypb.GetInfoByShortLogResponse{}
	res.Data = make(map[string]*gitalypb.GetInfoByShortLogResponse_Email)

	lines := strings.Split(output, "\n")

	for _, line := range lines {
		items := strings.SplitN(line, "\t", 2)
		items[0] = strings.TrimSpace(items[0])
		tmpCount, err := strconv.ParseInt(items[0], 10, 0)
		if err != nil {
			return err
		}
		items = strings.SplitN(items[1], " <", 2)
		tmpName := items[0]

		items = strings.Split(items[1], ">")
		tmpEmail := strings.ToLower(items[0])

		if res.Data[tmpEmail] == nil {
			e := &gitalypb.GetInfoByShortLogResponse_Email{
				Email: []byte(tmpEmail),
				Name:  []byte(tmpName),
				Count: tmpCount,
			}
			res.Data[tmpEmail] = e
		} else {
			res.Data[tmpEmail].Count += tmpCount
		}
	}

	return stream.Send(res)
}
