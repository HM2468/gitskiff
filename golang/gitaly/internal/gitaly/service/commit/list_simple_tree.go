package commit

import (
	"bufio"
	"bytes"
	"errors"
	"io"
	"math"
	"strconv"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/helper/chunk"
	"gitskiff.dev/gitaly/v15/internal/log"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
	"google.golang.org/protobuf/proto"
)

// ErrParse is returned when the parse of an entry was unsuccessful
var ErrParse = errors.New("failed to parse git ls-tree response")

func (s *server) ListSimpleTree(in *gitalypb.ListSimpleTreeRequest, stream gitalypb.CommitService_ListSimpleTreeServer) error {
	s.logger.WithFields(log.Fields{
		"Revision": in.GetRevision(),
	}).DebugContext(stream.Context(), "ListSimpleTree")

	if err := validateListSimpleTreeRequest(in); err != nil {
		return err
	}

	repo := s.localrepo(in.GetRepository())
	if _, err := repo.Path(); err != nil {
		return err
	}

	revision := string(in.GetRevision())
	if len(revision) == 0 {
		defaultBranch, err := repo.GetDefaultBranch(stream.Context())
		if err != nil {
			return structerr.NewNotFound("revision not found %q", revision)
		}

		if len(defaultBranch) == 0 {
			return status.Errorf(codes.FailedPrecondition, "repository does not have a default branch")
		}

		revision = string(defaultBranch)
	}

	contained, err := s.localrepo(repo).HasRevision(stream.Context(), git.Revision(revision))
	if err != nil {
		return structerr.NewInternal("%w", err)
	}

	if !contained {
		return stream.Send(&gitalypb.ListSimpleTreeResponse{})
	}

	if err := s.listSimpleTree(repo, revision, in, stream); err != nil {
		return structerr.NewInternal("%w", err)
	}

	return nil
}

func validateListSimpleTreeRequest(in *gitalypb.ListSimpleTreeRequest) error {
	if err := git.ValidateRevision(in.GetRevision(), git.AllowEmptyRevision()); err != nil {
		return structerr.NewInvalidArgument("%w", err)
	}
	return nil
}

func (s *server) listSimpleTree(repo gitcmd.RepositoryExecutor, revision string, in *gitalypb.ListSimpleTreeRequest, stream gitalypb.CommitService_ListSimpleTreeServer) error {
	subCmd := gitcmd.Command{
		Name:  "ls-tree",
		Flags: []gitcmd.Option{gitcmd.Flag{Name: "-z"}},
		Args:  []string{revision},
	}
	if in.GetLong() {
		subCmd.Flags = append(subCmd.Flags, gitcmd.Flag{Name: "-l"})
	}
	if in.GetRecursive() {
		subCmd.Flags = append(subCmd.Flags, gitcmd.Flag{Name: "-r"})
	}
	if in.GetTrees() {
		subCmd.Flags = append(subCmd.Flags, gitcmd.Flag{Name: "-t"})
	}
	count := in.GetMaxCount()
	if count <= 0 {
		count = math.MaxInt32
	}

	cmd, err := repo.Exec(stream.Context(), subCmd, gitcmd.WithSetupStdout())
	if err != nil {
		return err
	}

	sender := chunk.New(&ListSimpleTreeSender{stream: stream})

	for parser := NewParser(cmd); ; {
		entry, err := parser.NextSimpleEntry()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return err
		}

		entries := []*gitalypb.TreeEntry{
			entry,
		}

		if err := sender.Send(&gitalypb.ListSimpleTreeResponse{Entries: entries}); err != nil {
			return err
		}
		if count--; count <= 0 {
			break
		}
	}

	return sender.Flush()
}

func toTreeEntryType(s string) (gitalypb.TreeEntry_EntryType, error) {
	switch s {
	case "tree":
		return gitalypb.TreeEntry_TREE, nil
	case "blob":
		return gitalypb.TreeEntry_BLOB, nil
	case "commit":
		return gitalypb.TreeEntry_COMMIT, nil
	default:
		return -1, errors.New("unknown TreeEntry type")
	}
}

// Parser holds the necessary state for parsing the ls-tree output
type Parser struct {
	reader *bufio.Reader
}

// NewParser returns a new Parser
func NewParser(src io.Reader) *Parser {
	return &Parser{
		reader: bufio.NewReader(src),
	}
}

// NextSimpleEntry reads from git ls-tree -z -l -r command
// parses the tree entry and returns a *Entry.
func (p *Parser) NextSimpleEntry() (*gitalypb.TreeEntry, error) {
	data, err := p.reader.ReadBytes(0x00)
	if err != nil {
		return nil, err
	}

	split := bytes.SplitN(data, []byte("\t"), 2)
	if len(split) != 2 {
		return nil, ErrParse
	}

	entry := &gitalypb.TreeEntry{}

	// We know that the last byte in 'path' will be a zero byte.
	entry.Path = bytes.TrimRight(split[1], "\x00")
	line := bytes.SplitN(split[0], []byte(" "), 4)
	if len(line) == 3 {
		entry.Size = 0
	} else {
		objSizeStr := string(bytes.TrimSpace(line[3]))
		entry.Size, _ = strconv.ParseInt(objSizeStr, 10, 0)
	}

	mode, _ := strconv.ParseInt(string(line[0]), 8, 32)
	entry.Mode = int32(mode)
	entry.Oid = string(line[2])

	objTypeStr := string(line[1])
	entry.Type, err = toTreeEntryType(objTypeStr)
	if err != nil {
		return nil, err
	}

	return entry, nil
}

// ListSimpleTreeSender streams ListSimpleTree results in chunks.
type ListSimpleTreeSender struct {
	stream   gitalypb.CommitService_ListSimpleTreeServer
	response *gitalypb.ListSimpleTreeResponse
}

// Reset starts a new, empty response.
func (s *ListSimpleTreeSender) Reset() { s.response = &gitalypb.ListSimpleTreeResponse{} }

// Send sends the current response on the stream.
func (s *ListSimpleTreeSender) Send() error { return s.stream.Send(s.response) }

// Append adds one entry to the current response.
func (s *ListSimpleTreeSender) Append(m proto.Message) {
	s.response.Entries = append(s.response.Entries, m.(*gitalypb.ListSimpleTreeResponse).GetEntries()...)
}
