package repository

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"regexp"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/command"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/gitaly/storage"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
)

const (
	surroundContext = "2"

	// searchFilesFilterMaxLength controls the maximum length of the regular
	// expression to thwart excessive resource usage when filtering
	searchFilesFilterMaxLength = 1000

	// The bounds of one content search. It shares its node with clones and
	// pushes, so git-grep is stopped as soon as either count is reached.
	searchContentMaxMatchedLines = 100
	searchContentMaxLines        = 500
	// searchContentMaxLineBytes cuts long lines (minified files); it covers
	// the "<ref>:<path>" prefix of the line too.
	searchContentMaxLineBytes = 2048
)

var contentDelimiter = []byte("--\n")

func (s *server) SearchFilesByContent(req *gitalypb.SearchFilesByContentRequest, stream gitalypb.RepositoryService_SearchFilesByContentServer) error {
	// Cancelling stops git-grep once enough has been read.
	ctx, cancel := context.WithCancel(stream.Context())
	defer cancel()

	if err := validateSearchFilesRequest(ctx, s.locator, req); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	// git-grep reads every line of the query as a pattern of its own.
	if strings.ContainsAny(req.GetQuery(), "\r\n\x00") {
		return structerr.NewInvalidArgument("query must be a single line")
	}

	repo := s.localrepo(req.GetRepository())

	var caseFlags []gitcmd.Option
	if !req.GetCaseSensitive() {
		caseFlags = []gitcmd.Option{gitcmd.Flag{Name: "--ignore-case"}}
	}

	cmd, err := repo.Exec(ctx, gitcmd.Command{
		Name: "grep",
		Flags: append(caseFlags,
			gitcmd.Flag{Name: "-I"},
			gitcmd.Flag{Name: "--line-number"},
			gitcmd.Flag{Name: "--null"},
			gitcmd.ValueFlag{Name: "--before-context", Value: surroundContext},
			gitcmd.ValueFlag{Name: "--after-context", Value: surroundContext},
			// The query is never a regular expression, and one search
			// never takes more than one core.
			gitcmd.Flag{Name: "--fixed-strings"},
			gitcmd.ValueFlag{Name: "--threads", Value: "1"},
			gitcmd.ValueFlag{Name: "-e", Value: req.GetQuery()},
		),
		Args: []string{
			string(req.GetRef()),
		},
	}, gitcmd.WithSetupStdout())
	if err != nil {
		return structerr.NewInternal("cmd start failed: %w", err)
	}

	stopped, err := sendSearchFilesResultChunked(cmd, req.GetQuery(), req.GetCaseSensitive(), stream)
	if err != nil {
		return structerr.NewInternal("sending chunked response failed: %w", err)
	}
	if stopped {
		return nil
	}

	// git-grep exits with 1 when nothing matches.
	if err := cmd.Wait(); err != nil {
		if code, ok := command.ExitStatus(err); !ok || code != 1 {
			return structerr.NewInternal("grep failed: %w", err)
		}
	}

	return nil
}

// readCappedLine reads one line and keeps at most searchContentMaxLineBytes of
// it, so a huge line is never held in memory as a whole. The reader's buffer
// must be that size.
func readCappedLine(reader *bufio.Reader) ([]byte, error) {
	chunk, err := reader.ReadSlice('\n')
	line := bytes.Clone(chunk)
	if !errors.Is(err, bufio.ErrBufferFull) {
		return line, err
	}

	for errors.Is(err, bufio.ErrBufferFull) {
		_, err = reader.ReadSlice('\n')
	}

	return append(line, '\n'), err
}

// isMatchedLine tells a matched line from a context line: with --null both
// read "<ref>:<path>\x00<number>\x00<content>". Without caseSensitive the
// needle is already lower case.
func isMatchedLine(line, needle []byte, caseSensitive bool) bool {
	fields := bytes.SplitN(line, []byte{0}, 3)
	if len(fields) != 3 {
		return false
	}

	content := fields[2]
	if !caseSensitive {
		content = bytes.ToLower(content)
	}

	return bytes.Contains(content, needle)
}

func sendMatchInChunks(buf []byte, stream gitalypb.RepositoryService_SearchFilesByContentServer) error {
	sw := streamio.NewWriter(func(p []byte) error {
		return stream.Send(&gitalypb.SearchFilesByContentResponse{MatchData: bytes.Clone(p)})
	})

	if _, err := io.Copy(sw, bytes.NewReader(buf)); err != nil {
		return err
	}

	return stream.Send(&gitalypb.SearchFilesByContentResponse{EndOfMatch: true})
}

// sendSearchFilesResultChunked streams the matches until git-grep ends or one
// of the bounds is reached, which it reports as stopped.
func sendSearchFilesResultChunked(cmd *command.Command, query string, caseSensitive bool, stream gitalypb.RepositoryService_SearchFilesByContentServer) (stopped bool, _ error) {
	var buf []byte
	var lines, matched int
	if !caseSensitive {
		query = strings.ToLower(query)
	}
	needle := []byte(query)
	reader := bufio.NewReaderSize(cmd, searchContentMaxLineBytes)

	for !stopped {
		line, err := readCappedLine(reader)
		if errors.Is(err, io.EOF) {
			break
		} else if err != nil {
			return false, fmt.Errorf("read line: %w", err)
		}

		if bytes.Equal(line, contentDelimiter) {
			if err := sendMatchInChunks(buf, stream); err != nil {
				return false, err
			}

			buf = nil
			continue
		}

		buf = append(buf, line...)
		lines++
		if isMatchedLine(line, needle, caseSensitive) {
			matched++
		}
		stopped = matched >= searchContentMaxMatchedLines || lines >= searchContentMaxLines
	}

	if len(buf) > 0 {
		return stopped, sendMatchInChunks(buf, stream)
	}

	return stopped, nil
}

func (s *server) SearchFilesByName(req *gitalypb.SearchFilesByNameRequest, stream gitalypb.RepositoryService_SearchFilesByNameServer) error {
	ctx := stream.Context()

	if err := validateSearchFilesRequest(ctx, s.locator, req); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}

	var filter *regexp.Regexp
	if req.GetFilter() != "" {
		if len(req.GetFilter()) > searchFilesFilterMaxLength {
			return structerr.NewInvalidArgument("filter exceeds maximum length")
		}
		var err error
		filter, err = regexp.Compile(req.GetFilter())
		if err != nil {
			return structerr.NewInvalidArgument("filter did not compile: %w", err)
		}
	}

	repo := s.localrepo(req.GetRepository())

	objectHash, err := repo.ObjectHash(ctx)
	if err != nil {
		return fmt.Errorf("detecting object hash: %w", err)
	}

	cmd, err := repo.Exec(ctx, gitcmd.Command{
		Name: "ls-tree",
		Flags: []gitcmd.Option{
			gitcmd.Flag{Name: "--full-tree"},
			gitcmd.Flag{Name: "--name-status"},
			gitcmd.Flag{Name: "-r"},
			// We use -z to force NULL byte termination here to prevent git from
			// quoting and escaping unusual file names. Lstree parser would be a
			// more ideal solution. Unfortunately, it supports parsing full
			// output while we are interested in the filenames only.
			gitcmd.Flag{Name: "-z"},
		},
		Args: []string{
			string(req.GetRef()),
		},
		PostSepArgs: []string{
			req.GetQuery(),
		},
	}, gitcmd.WithSetupStdout())
	if err != nil {
		return structerr.NewInternal("cmd start failed: %w", err)
	}

	files, err := parseLsTree(objectHash, cmd, filter, int(req.GetOffset()), int(req.GetLimit()))
	if err != nil {
		return err
	}

	return stream.Send(&gitalypb.SearchFilesByNameResponse{Files: files})
}

type searchFilesRequest interface {
	GetRepository() *gitalypb.Repository
	GetRef() []byte
	GetQuery() string
}

func validateSearchFilesRequest(ctx context.Context, locator storage.Locator, req searchFilesRequest) error {
	if err := locator.ValidateRepository(req.GetRepository()); err != nil {
		return err
	}

	if len(req.GetQuery()) == 0 {
		return errors.New("no query given")
	}

	if len(req.GetRef()) == 0 {
		return errors.New("no ref given")
	}

	if bytes.HasPrefix(req.GetRef(), []byte("-")) {
		return errors.New("invalid ref argument")
	}

	return nil
}

func parseLsTree(objectHash git.ObjectHash, cmd *command.Command, filter *regexp.Regexp, offset int, limit int) ([][]byte, error) {
	var files [][]byte
	var index int
	parser := localrepo.NewParser(cmd, objectHash)

	for {
		path, err := parser.NextEntryPath()
		if err != nil {
			if errors.Is(err, io.EOF) {
				break
			}
			return nil, err
		}
		if filter != nil && !filter.Match(path) {
			continue
		}

		index++
		if index > offset {
			files = append(files, path)
		}
		if limit > 0 && len(files) >= limit {
			break
		}
	}

	return files, nil
}
