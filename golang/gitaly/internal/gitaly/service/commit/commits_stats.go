package commit

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strconv"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/helper/chunk"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"
)

var shortStatRegex = regexp.MustCompile(`\A \d+ files? changed, ((?P<insertions>\d+) insertions?\(\+\))?(, )?((?P<deletions>\d+) deletions?\(\-\))?`)

func (s *server) CommitsStats(stream gitalypb.CommitService_CommitsStatsServer) error {
	firstRequest, err := stream.Recv()
	if err != nil {
		return err
	}

	if err = validateCommitsStatsRequest(firstRequest); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	if err = s.commitsStats(stream, firstRequest); err != nil {
		return err
	}

	return nil
}

func (s *server) commitsStats(stream gitalypb.CommitService_CommitsStatsServer, firstRequest *gitalypb.CommitsStatsRequest) error {
	stdinReader, stdinWriter := io.Pipe()

	cmd, err := s.gitCmdFactory.New(stream.Context(), firstRequest.GetRepository(), gitcmd.Command{
		Name: "diff-tree",
		Flags: []gitcmd.Option{
			gitcmd.Flag{Name: "--stdin"},
			gitcmd.Flag{Name: "--shortstat"},
			gitcmd.Flag{Name: "--find-renames"},
			gitcmd.Flag{Name: "--root"},
			gitcmd.Flag{Name: "-c"},
		},
	}, gitcmd.WithStdin(stdinReader), gitcmd.WithSetupStdout())
	if err != nil {
		if _, ok := status.FromError(err); ok {
			return err
		}
		return status.Errorf(codes.Internal, "CommitsStats: Cmd Err: %v", err)
	}

	go streamToStdin(stream, firstRequest, stdinWriter) //nolint:errcheck // the goroutine has no receiver for its error

	diffChunker := chunk.New(&commitsStatsSender{stream: stream})

	if err := parseShortStats(bufio.NewReader(cmd), diffChunker); err != nil {
		return fmt.Errorf("commitsStats Parsing Err: %w", err)
	}

	stdinWriter.Close()

	if err := cmd.Wait(); err != nil {
		return err
	}

	return diffChunker.Flush()
}

func parseRequest(req *gitalypb.CommitsStatsRequest, stdin io.Writer) error {
	for _, rev := range req.GetCommitIds() {
		if err := git.ValidateObjectID(string(rev)); err != nil {
			return err
		}
		if _, err := fmt.Fprintln(stdin, string(rev)); err != nil {
			return err
		}
	}
	return nil
}

func streamToStdin(stream gitalypb.CommitService_CommitsStatsServer, firstRequest *gitalypb.CommitsStatsRequest, stdin io.WriteCloser) error {
	defer stdin.Close()

	if err := parseRequest(firstRequest, stdin); err != nil {
		return err
	}

	for {
		req, err := stream.Recv()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return err
		}

		if err := parseRequest(req, stdin); err != nil {
			return err
		}
	}

	return nil
}

func parseShortStats(reader *bufio.Reader, chunker *chunk.Chunker) error {
	for {
		stats, err := nextShortStats(reader)
		if err != nil {
			if errors.Is(err, io.EOF) {
				break
			}

			return fmt.Errorf("CommitsStats: nextShortStats err: %w", err)
		}

		if err := chunker.Send(stats); err != nil {
			return fmt.Errorf("CommitsStats: err sending to chunker: %w", err)
		}
	}

	return nil
}

func nextShortStats(reader *bufio.Reader) (*gitalypb.CommitStats, error) {
	stats := &gitalypb.CommitStats{}

	var line []byte
	var err error
	var match []string

	for {
		line, err = reader.ReadBytes('\n')
		if err != nil {
			return nil, err
		}

		lineStr := string(line[:len(line)-1])

		if line[0] == ' ' {
			match = shortStatRegex.FindStringSubmatch(lineStr)
			if len(match) != 0 {
				break
			}
		} else {
			if err := git.ValidateObjectID(lineStr); err != nil {
				return nil, err
			}
			stats.Oid = lineStr
		}
	}

	for i, name := range shortStatRegex.SubexpNames() {
		if i == 0 || len(name) == 0 || len(match[i]) == 0 {
			continue
		}

		n64, err := strconv.ParseInt(match[i], 10, 32)
		if err != nil {
			return nil, err
		}

		if name == "insertions" {
			stats.Additions = int32(n64)
		} else if name == "deletions" {
			stats.Deletions = int32(n64)
		}
	}

	return stats, nil
}

func validateCommitsStatsRequest(in *gitalypb.CommitsStatsRequest) error {
	if in.GetRepository() == nil {
		return errors.New("empty Repository")
	}
	return nil
}

type commitsStatsSender struct {
	response *gitalypb.CommitsStatsResponse
	stream   gitalypb.CommitService_CommitsStatsServer
}

func (c *commitsStatsSender) Append(m proto.Message) {
	c.response.Stats = append(c.response.Stats, m.(*gitalypb.CommitStats))
}

func (c *commitsStatsSender) Send() error { return c.stream.Send(c.response) }
func (c *commitsStatsSender) Reset()      { c.response = &gitalypb.CommitsStatsResponse{} }
