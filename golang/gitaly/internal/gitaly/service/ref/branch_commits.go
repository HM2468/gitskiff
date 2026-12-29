package ref

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strconv"
	"syscall"

	"gitskiff.dev/gitaly/v15/internal/command"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/helper/lines"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

func waitForRefListing(ctx context.Context, cmd *command.Command, limit, sent int) error {
	err := cmd.Wait()
	// A completed page deliberately leaves stdout unread. Preserve other
	// process errors and errors caused by cancellation.
	var exitErr *exec.ExitError //nolint:forbidigo // plain exec.Cmd error
	if limit > 0 && sent == limit && ctx.Err() == nil && errors.As(err, &exitErr) {
		if status, ok := exitErr.Sys().(syscall.WaitStatus); ok && status.Signaled() && status.Signal() == syscall.SIGPIPE {
			return nil
		}
	}
	return err
}

// rawRefObject is length-framed rather than newline/NUL-framed: raw commit
// bodies can contain either delimiter. Reusing the catfile parser preserves
// the fork's subject, signature, body truncation and legacy response semantics.
type rawRefObject struct {
	*io.LimitedReader
	oid  git.ObjectID
	size int64
}

func (o *rawRefObject) ObjectID() git.ObjectID             { return o.oid }
func (o *rawRefObject) ObjectType() string                 { return "commit" }
func (o *rawRefObject) ObjectSize() int64                  { return o.size }
func (o *rawRefObject) WriteTo(w io.Writer) (int64, error) { return io.Copy(w, o.LimitedReader) }

func readRefHeader(reader *bufio.Reader) ([4]string, error) {
	var fields [4]string
	for i := range fields {
		field, err := reader.ReadString(0)
		if err != nil {
			if i == 0 && field == "" && err == io.EOF {
				return fields, io.EOF
			}
			if err == io.EOF {
				err = io.ErrUnexpectedEOF
			}
			return fields, fmt.Errorf("reading ref header: %w", err)
		}
		fields[i] = field[:len(field)-1]
	}
	return fields, nil
}

func (s *server) sendLocalBranchesFromRefs(ctx context.Context, repo *localrepo.Repo, stream gitalypb.RefService_FindLocalBranchesServer, opts *findRefsOpts, sortBy string) error {
	return s.sendBranchesFromRefs(ctx, repo, []string{"refs/heads"}, opts, []gitcmd.Option{gitcmd.ValueFlag{Name: "--sort", Value: sortBy}}, func(entries []branchCommit) error {
		branches := make([]*gitalypb.FindLocalBranchResponse, 0, len(entries))
		for _, entry := range entries {
			branches = append(branches, buildLocalBranch([]byte(entry.name), entry.commit))
		}
		return stream.Send(&gitalypb.FindLocalBranchesResponse{Branches: branches})
	})
}

type branchCommit struct {
	name   string
	commit *gitalypb.GitCommit
}

func (s *server) sendBranchesFromRefs(ctx context.Context, repo *localrepo.Repo, patterns []string, opts *findRefsOpts, flags []gitcmd.Option, send func([]branchCommit) error) error {
	// raw/raw:size have been supported since before the fork's Git 2.47 floor.
	cmd, err := repo.Exec(ctx, gitcmd.Command{
		Name:  "for-each-ref",
		Flags: append([]gitcmd.Option{gitcmd.ValueFlag{Name: "--format", Value: "%(refname)%00%(objectname)%00%(objecttype)%00%(raw:size)%00%(raw)%00"}}, flags...),
		Args:  patterns,
	}, gitcmd.WithSetupStdout())
	if err != nil {
		return err
	}
	defer func() { _ = cmd.Wait() }()
	reader := bufio.NewReader(cmd)
	parser := catfile.NewParser()
	pastToken := opts.IsPageToken(nil)
	sent := 0
	var branches []branchCommit
	var fallback catfile.ObjectReader
	flush := func() error {
		if len(branches) == 0 {
			return nil
		}
		if err := send(branches); err != nil {
			return err
		}
		sent += len(branches)
		branches = nil
		return nil
	}
	for sent+len(branches) < opts.Limit {
		fields, err := readRefHeader(reader)
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return err
		}
		size, err := strconv.ParseInt(fields[3], 10, 64)
		if err != nil || size < 0 {
			return fmt.Errorf("invalid raw ref size %q", fields[3])
		}
		object := &rawRefObject{LimitedReader: &io.LimitedReader{R: reader, N: size}, oid: git.ObjectID(fields[1]), size: size}
		include := pastToken
		if !pastToken {
			pastToken = opts.IsPageToken([]byte(fields[0] + "\x00" + fields[1]))
		}
		var commit *gitalypb.GitCommit
		if include && fields[2] == "commit" {
			commit, err = parser.ParseCommit(object)
			if err != nil {
				return err
			}
		} else {
			if _, err := io.Copy(io.Discard, object); err != nil {
				return err
			}
		}
		if object.N != 0 {
			return io.ErrUnexpectedEOF
		}
		var suffix [2]byte
		if _, err := io.ReadFull(reader, suffix[:]); err != nil {
			return err
		}
		if !bytes.Equal(suffix[:], []byte{0, '\n'}) {
			return fmt.Errorf("invalid raw ref delimiter")
		}
		if !include {
			continue
		}
		if fields[2] != "commit" {
			// Preserve peeling/error behavior for unusual manually written refs.
			if fallback == nil {
				fallback, err = s.catfileCache.ObjectReader(ctx, repo)
				if err != nil {
					return err
				}
			}
			commit, err = catfile.GetCommit(ctx, fallback, git.Revision(fields[1]))
			if err != nil {
				return err
			}
		}
		branches = append(branches, branchCommit{name: fields[0], commit: commit})
		if len(branches) >= lines.ItemsPerMessage {
			if err := flush(); err != nil {
				return err
			}
		}
	}
	if !pastToken && opts.PageTokenError {
		return fmt.Errorf("could not find page token")
	}
	if err := flush(); err != nil {
		return err
	}
	return waitForRefListing(ctx, cmd, opts.Limit, sent)
}
