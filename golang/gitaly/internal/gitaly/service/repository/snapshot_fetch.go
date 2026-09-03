package repository

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	gitalyerrors "gitlab.com/gitlab-org/gitaly/v15/internal/errors"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/gitpipe"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/localrepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/remoterepo"
	"gitlab.com/gitlab-org/gitaly/v15/internal/git/updateref"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage/mode"
	"gitlab.com/gitlab-org/gitaly/v15/internal/gitaly/storage/mode/permission"
	"gitlab.com/gitlab-org/gitaly/v15/internal/log"
	"gitlab.com/gitlab-org/gitaly/v15/internal/structerr"
	"gitlab.com/gitlab-org/gitaly/v15/proto/go/gitalypb"
)

const (
	RefDateFormat = "refs/namespaces/YYYY-mm-dd/"
	DateDir       = "_enbk"
	DateFileMode  = permission.OwnerRead | permission.OwnerWrite
)

func (s *server) validateSnapshotFetchRequest(req *gitalypb.SnapshotFetchRequest) error {
	if req.GetRepository() == nil {
		return structerr.NewInvalidArgument("%w", gitalyerrors.ErrEmptyRepository)
	}

	if req.GetSourceRepository() == nil {
		return structerr.NewInvalidArgument("empty Source Repository")
	}

	if req.GetPruneExpire() == "" {
		return structerr.NewInvalidArgument("empty Prune Expire")
	}

	return nil
}

func (s *server) SnapshotFetch(ctx context.Context, req *gitalypb.SnapshotFetchRequest) (*gitalypb.SnapshotFetchResponse, error) {
	if err := s.validateSnapshotFetchRequest(req); err != nil {
		return nil, err
	}

	targetRepo := s.localrepo(req.GetRepository())

	sourceRepo, err := remoterepo.New(ctx, req.GetSourceRepository(), s.conns)
	if err != nil {
		return nil, structerr.NewInternal("%w", err)
	}

	namespace := time.Now().Format("2006-01-02")

	if err := targetRepo.FetchInternal(
		ctx,
		req.GetSourceRepository(),
		[]string{
			fmt.Sprintf("+refs/*:refs/namespaces/%s/refs/*", namespace),
		},
		localrepo.FetchOpts{
			Force:               true,
			Prune:               true,
			Tags:                localrepo.FetchOptsTagsNone,
			DisableTransactions: true,
		},
	); err != nil {
		return nil, fmt.Errorf("fetch internal: %w", err)
	}

	if err := updateDefaultBranch(ctx, targetRepo, sourceRepo, namespace); err != nil {
		log.Default().WithError(err).Warn("update default branch failed")
	}

	backtimes, err := expireNamespace(ctx, targetRepo, req.GetPruneExpire())
	if err != nil {
		return nil, err
	}

	return &gitalypb.SnapshotFetchResponse{
		Backtime:  dateToInt32(namespace),
		Backtimes: backtimes,
	}, nil
}

func updateDefaultBranch(ctx context.Context, targetRepo *localrepo.Repo, sourceRepo *remoterepo.Repo, namespace string) error {
	defaultBranch, err := sourceRepo.GetDefaultBranch(ctx)
	if err != nil {
		return err
	}

	repoPath, err := targetRepo.Path()
	if err != nil {
		return err
	}

	dir := filepath.Join(repoPath, DateDir)
	if _, err := os.Stat(dir); err != nil {
		if !os.IsNotExist(err) {
			return err
		}
		if err := os.MkdirAll(dir, mode.Directory); err != nil {
			return err
		}
	}

	path := filepath.Join(dir, namespace)
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, DateFileMode)
	if err != nil {
		return err
	}
	defer file.Close()

	if _, err := file.WriteString(string(defaultBranch) + "\n"); err != nil {
		return err
	}

	return nil
}

func expireNamespace(ctx context.Context, repo *localrepo.Repo, expire string) (backtimes []int32, returnedErr error) {
	minDate, err := timeParse(expire)
	if err != nil {
		return nil, err
	}

	updater, err := updateref.New(ctx, repo)
	if err != nil {
		return nil, err
	}
	defer func() {
		updater.Close()
	}()

	if err := updater.Start(); err != nil {
		return nil, err
	}

	it := gitpipe.ForEachRef(
		ctx,
		repo,
		[]string{"refs/namespaces/"},
	)
	for it.Next() {
		refName := it.ObjectName()
		if len(refName) < len(RefDateFormat) {
			continue
		}

		data, err := timeParse(string(refName)[16:26])
		if err != nil {
			continue
		}

		if data.Before(minDate) {
			updater.Delete(git.ReferenceName(refName))
		}
	}

	if err := updater.Prepare(); err != nil {
		return nil, err
	}

	if err := updater.Commit(); err != nil {
		return nil, err
	}

	repoPath, err := repo.Path()
	if err != nil {
		return nil, err
	}

	dir := filepath.Join(repoPath, DateDir)
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}

	for _, entry := range entries {
		data, err := timeParse(entry.Name())
		if err != nil {
			continue
		}

		if data.Before(minDate) {
			os.Remove(filepath.Join(dir, entry.Name()))
		} else {
			backtime := dateToInt32(entry.Name())
			if backtime == 0 {
				continue
			}
			backtimes = append(backtimes, backtime)
		}
	}

	return backtimes, nil
}

func timeParse(s string) (time.Time, error) {
	return time.Parse("2006-01-02", s)
}

// s format 2006-01-02, return int32 20060102, 0 is error
func dateToInt32(s string) int32 {
	s = strings.ReplaceAll(s, "-", "")
	number, _ := strconv.ParseInt(strings.TrimSpace(s), 10, 32)
	return int32(number)
}
