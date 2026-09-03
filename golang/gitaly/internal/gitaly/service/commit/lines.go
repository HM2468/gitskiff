package commit

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"path/filepath"
	"strings"

	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/catfile"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitcmd"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	FIRST_FEW_BYTES = 8000
	MAX_FILES       = 100000
)

var excludeExt = []string{
	".bmp",
	".gif",
	".ico",
	".jpg",
	".jpeg",
	".png",
	".svg",

	".pdf",
	".zip",
	".gz",
	".tgz",
	".jar",
	".so",
	".dll",
}

func (s *server) CommitLines(ctx context.Context, req *gitalypb.CommitLinesRequest) (*gitalypb.CommitLinesResponse, error) {
	if err := git.ValidateRevision(req.GetRevision(), git.AllowEmptyRevision()); err != nil {
		return nil, structerr.NewInvalidArgument("%w", err)
	}

	repo := s.localrepo(req.GetRepository())

	revision := string(req.Revision)
	if revision == "" {
		defaultBranch, err := repo.GetDefaultBranch(ctx)
		if err != nil {
			return nil, err
		}
		revision = defaultBranch.String()
	}

	cmd, err := repo.Exec(ctx, gitcmd.Command{
		Name: "ls-tree",
		Flags: []gitcmd.Option{
			gitcmd.Flag{Name: "-z"},
			gitcmd.Flag{Name: "-r"},
			gitcmd.Flag{Name: "-l"},
			gitcmd.Flag{Name: "--full-tree"},
			gitcmd.Flag{Name: "--full-name"},
		},
		Args: []string{revision},
	}, gitcmd.WithSetupStdout())
	if err != nil {
		return nil, err
	}

	objectReader, err := s.catfileCache.ObjectReader(ctx, repo)
	if err != nil {
		return nil, err
	}

	var lines int64
	var files int64
	for parser := NewParser(cmd); ; {
		entry, err := parser.NextSimpleEntry()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}

		entryLines, err := parseEntry(ctx, req, objectReader, entry)
		if err != nil {
			return nil, err
		}
		lines += entryLines

		files += 1
		if files > MAX_FILES {
			return nil, fmt.Errorf("the number of files exceeds %d", MAX_FILES)
		}
	}

	return &gitalypb.CommitLinesResponse{Lines: lines}, nil
}

func parseEntry(ctx context.Context, req *gitalypb.CommitLinesRequest, objectReader catfile.ObjectReader, entry *gitalypb.TreeEntry) (lines int64, returnedErr error) {
	if entry.Type != gitalypb.TreeEntry_BLOB {
		return
	}

	if entry.Size > req.GetLimit() || entry.Size == 0 {
		return
	}

	if excludeByExt(string(entry.GetPath())) {
		return
	}

	blobObj, err := objectReader.Object(ctx, git.Revision(entry.Oid))
	if err != nil {
		return 0, status.Errorf(codes.Internal, "parseEntry: %v", err)
	}
	defer func() {
		if _, err := io.Copy(io.Discard, blobObj); err != nil && returnedErr == nil {
			returnedErr = status.Errorf(codes.Internal, "GetBlobs: discarding data: %v", err)
		}
	}()

	reader := bufio.NewReader(blobObj)
	blobSize := blobObj.Size

	var index int64
	for {
		c, err := reader.ReadByte()
		if err == io.EOF {
			break
		}
		if err != nil {
			return 0, err
		}

		index += 1
		if isNewline(index, c, blobSize) {
			lines += 1
		} else if isBinary(index, c) {
			return 0, nil
		}
	}

	return lines, nil
}

func excludeByExt(name string) bool {
	ext := filepath.Ext(name)
	if ext == "" {
		return false
	}
	ext = strings.ToLower(name)

	for _, v := range excludeExt {
		if v == ext {
			return true
		}
	}

	return false
}

func isNewline(index int64, current byte, blobSize int64) bool {
	return current == '\n' || index >= blobSize
}

func isBinary(index int64, current byte) bool {
	return index < FIRST_FEW_BYTES && current == 0
}
