package updateref

import (
	"context"
	"fmt"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/gitcmd"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/git/localrepo"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestMain(m *testing.M) {
	testhelper.Run(m)
}

func setupUpdater(t *testing.T, ctx context.Context) (config.Cfg, *localrepo.Repo, *Updater) {
	t.Helper()

	cfg, protoRepo, _ := testcfg.BuildWithRepo(t)

	repo := localrepo.NewTestRepo(t, cfg, protoRepo, gitcmd.WithSkipHooks())

	updater, err := New(ctx, repo)
	require.NoError(t, err)
	t.Cleanup(func() {
		// This is just to clean up so we ignore the error here. Cancel may or may not
		// return an error depending on the test.
		_ = updater.Close()
	})

	return cfg, repo, updater
}

func TestCreate(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	defer testhelper.MustClose(t, updater)

	headCommit, err := repo.ReadCommit(ctx, "HEAD")
	require.NoError(t, err)

	ref := git.ReferenceName("refs/heads/_create")
	sha := git.ObjectID(headCommit.GetId())

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Create(ref, sha))
	require.NoError(t, updater.Commit())

	// check the ref was created
	commit, logErr := repo.ReadCommit(ctx, ref.Revision())
	require.NoError(t, logErr)
	require.Equal(t, git.ObjectID(commit.GetId()), sha, "reference was created with the wrong SHA")
}

func TestUpdate(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	defer testhelper.MustClose(t, updater)

	headCommit, err := repo.ReadCommit(ctx, "HEAD")
	require.NoError(t, err)

	ref := git.ReferenceName("refs/heads/feature")
	sha := git.ObjectID(headCommit.GetId())

	// Sanity check: ensure the ref exists before we start
	commit, logErr := repo.ReadCommit(ctx, ref.Revision())
	require.NoError(t, logErr)
	require.NotEqual(t, commit.GetId(), sha, "%s points to HEAD: %s in the test repository", ref.String(), sha)

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Update(ref, sha, ""))
	require.NoError(t, updater.Prepare())
	require.NoError(t, updater.Commit())

	// check the ref was updated
	commit, logErr = repo.ReadCommit(ctx, ref.Revision())
	require.NoError(t, logErr)
	require.Equal(t, git.ObjectID(commit.GetId()), sha, "reference was not updated")

	secondUpdater, err := New(ctx, repo)
	require.NoError(t, err)
	// since ref has been updated to HEAD, we know that it does not point to HEAD^. So, HEAD^ is an invalid "old value" for updating ref
	parentCommit, err := repo.ReadCommit(ctx, "HEAD^")
	require.NoError(t, err)
	expectedErr := MismatchingStateError{ReferenceName: ref.String(), ExpectedObjectID: parentCommit.GetId(), ActualObjectID: commit.GetId()}
	defer func() { require.Equal(t, expectedErr, secondUpdater.Close()) }()
	require.NoError(t, secondUpdater.Start())
	require.NoError(t, secondUpdater.Update(ref, git.ObjectID(parentCommit.GetId()), git.ObjectID(parentCommit.GetId())))
	require.Equal(t, expectedErr, secondUpdater.Commit())

	// check the ref was not updated
	commit, logErr = repo.ReadCommit(ctx, ref.Revision())
	require.NoError(t, logErr)
	require.NotEqual(t, commit.GetId(), parentCommit.GetId(), "reference was updated when it shouldn't have been")
}

func TestDelete(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	defer testhelper.MustClose(t, updater)

	ref := git.ReferenceName("refs/heads/feature")

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Delete(ref))
	require.NoError(t, updater.Commit())

	// check the ref was removed
	_, err := repo.ReadCommit(ctx, ref.Revision())
	require.Equal(t, localrepo.ErrObjectNotFound, err, "expected 'not found' error got %v", err)
}

func TestUpdater_prepareLocksTransaction(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	expectedErr := invalidStateTransitionError{expected: stateStarted, actual: statePrepared}
	defer func() { require.Equal(t, expectedErr, updater.Close()) }()

	commit, logErr := repo.ReadCommit(ctx, "refs/heads/master")
	require.NoError(t, logErr)

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Update("refs/heads/feature", git.ObjectID(commit.GetId()), ""))
	require.NoError(t, updater.Prepare())

	require.Equal(t, invalidStateTransitionError{expected: stateStarted, actual: statePrepared}, updater.Update("refs/heads/feature", git.ObjectID(commit.GetId()), ""))
	require.Equal(t, invalidStateTransitionError{expected: stateStarted, actual: statePrepared}, updater.Commit())
}

func TestUpdater_concurrentLocking(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)

	cfg, protoRepo, _ := testcfg.BuildWithRepo(t)
	repo := localrepo.NewTestRepo(t, cfg, protoRepo, gitcmd.WithSkipHooks())

	ref := git.ReferenceName("refs/heads/master")
	commit, logErr := repo.ReadCommit(ctx, ref.Revision())
	require.NoError(t, logErr)

	firstUpdater, err := New(ctx, repo)
	require.NoError(t, err)
	defer testhelper.MustClose(t, firstUpdater)
	require.NoError(t, firstUpdater.Start())
	require.NoError(t, firstUpdater.Update(ref, git.ObjectID(commit.GetId()), ""))
	require.NoError(t, firstUpdater.Prepare())

	secondUpdater, err := New(ctx, repo)
	require.NoError(t, err)
	defer func() { require.Equal(t, AlreadyLockedError{ReferenceName: ref.String()}, secondUpdater.Close()) }()
	require.NoError(t, secondUpdater.Start())
	require.NoError(t, secondUpdater.Update(ref, git.ObjectID(commit.GetId()), ""))

	err = secondUpdater.Prepare()
	require.Equal(t, AlreadyLockedError{ReferenceName: ref.String()}, err)

	require.NoError(t, firstUpdater.Commit())
}

func TestBulkOperation(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	defer testhelper.MustClose(t, updater)

	headCommit, err := repo.ReadCommit(ctx, "HEAD")
	require.NoError(t, err)

	require.NoError(t, updater.Start())
	for i := 0; i < 1000; i++ {
		ref := fmt.Sprintf("refs/head/_test_%d", i)
		require.NoError(t, updater.Create(git.ReferenceName(ref), git.ObjectID(headCommit.GetId())), "Failed to create ref %d", i)
	}

	require.NoError(t, updater.Commit())

	refs, err := repo.GetReferences(ctx, "refs/")
	require.NoError(t, err)
	require.Greater(t, len(refs), 1000, "At least 1000 refs should be present")
}

func TestContextCancelAbortsRefChanges(t *testing.T) {
	ctx := testhelper.Context(t)

	cfg, repo, _ := setupUpdater(t, ctx)

	headCommit, err := repo.ReadCommit(ctx, "HEAD")
	require.NoError(t, err)

	childCtx, childCancel := context.WithCancel(ctx)
	localRepo := localrepo.NewTestRepo(t, cfg, repo)
	updater, err := New(childCtx, localRepo)
	require.NoError(t, err)
	defer func() { require.Error(t, updater.Close()) }()

	ref := git.ReferenceName("refs/heads/_shouldnotexist")

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Create(ref, git.ObjectID(headCommit.GetId())))

	// Force the update-ref process to terminate early
	childCancel()
	require.Error(t, updater.Commit())

	// check the ref doesn't exist
	_, err = repo.ReadCommit(ctx, ref.Revision())
	require.Equal(t, localrepo.ErrObjectNotFound, err, "expected 'not found' error got %v", err)
}

func TestUpdater_cancel(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Delete(git.ReferenceName("refs/heads/master")))
	require.NoError(t, updater.Prepare())

	// A concurrent update shouldn't be allowed.
	concurrentUpdater, err := New(ctx, repo)
	require.NoError(t, err)
	require.NoError(t, concurrentUpdater.Start())
	require.NoError(t, concurrentUpdater.Delete(git.ReferenceName("refs/heads/master")))
	err = concurrentUpdater.Commit()
	require.NotNil(t, err)
	require.Contains(t, err.Error(), "reference is already locked")

	// We now cancel the initial updater. Afterwards, it should be possible again to update the
	// ref because locks should have been released.
	require.NoError(t, updater.Close())

	concurrentUpdater, err = New(ctx, repo)
	defer testhelper.MustClose(t, concurrentUpdater)
	require.NoError(t, err)
	require.NoError(t, concurrentUpdater.Start())
	require.NoError(t, concurrentUpdater.Delete(git.ReferenceName("refs/heads/master")))
	require.NoError(t, concurrentUpdater.Commit())
}

func TestUpdater_closingStdinAbortsChanges(t *testing.T) {
	ctx := testhelper.Context(t)

	_, repo, updater := setupUpdater(t, ctx)
	defer testhelper.MustClose(t, updater)

	headCommit, err := repo.ReadCommit(ctx, "HEAD")
	require.NoError(t, err)

	ref := git.ReferenceName("refs/heads/shouldnotexist")

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Create(ref, git.ObjectID(headCommit.GetId())))

	// Note that we call `Wait()` on the command, not on the updater. This
	// circumvents our usual semantics of sending "commit" and thus
	// emulates that the command somehow terminates correctly without us
	// terminating it intentionally. Previous to our use of the "start"
	// verb, this would've caused the reference to be created...
	require.NoError(t, updater.cmd.Wait())

	// ... but as we now use explicit transactional behaviour, this is no
	// longer the case.
	_, err = repo.ReadCommit(ctx, ref.Revision())
	require.Equal(t, localrepo.ErrObjectNotFound, err, "expected 'not found' error got %v", err)
}

func TestUpdater_capturesStderr(t *testing.T) {
	t.Parallel()
	ctx := testhelper.Context(t)

	_, _, updater := setupUpdater(t, ctx)

	ref := "refs/heads/a"
	newValue := git.ObjectID(strings.Repeat("1", 40))
	oldValue := gittest.DefaultObjectHash.ZeroOID

	require.NoError(t, updater.Start())
	require.NoError(t, updater.Update(git.ReferenceName(ref), newValue, oldValue))

	expectedErr := NonExistentObjectError{ReferenceName: ref, ObjectID: newValue.String()}
	defer func() { require.Equal(t, expectedErr, updater.Close()) }()

	err := updater.Commit()
	require.NotNil(t, err)
	require.Equal(t, expectedErr, err)
}
