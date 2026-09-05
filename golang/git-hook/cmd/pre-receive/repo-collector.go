package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"syscall"

	git "github.com/libgit2/git2go/v33"
	"pushguard/internal/debug"
)

const BLOCK_SIZE int64 = 512

var (
	ERR_SINGLE_FILE_OVERFLOW = errors.New("File size exceeds quota")
	ERR_ILLEGAL_ORDER        = errors.New("Illegal object order in pack index")
)

type RepoCollector struct {
	// IncomingObjectDir is the absolute path of the quarantine objects
	// directory: <quarantine>/objects when driven by gitaly (GIT_OBJECT_DIRECTORY),
	// or <repo>/objects/<incoming> for the legacy git-native quarantine.
	IncomingObjectDir string
	Cwd               string
	HashSize          uint64

	// limit about file size
	SingleFileLimit      int64
	UserSetFileSizeLimit int64

	SingleFileWarningLimit int64
	WarningFiles           map[string]int64

	IncomingPacks []string
}

// https://git-scm.com/docs/git-config#Documentation/git-config.txt-extensionsobjectFormat
// Confirm git use sha1 or sha256
func getHashSize(gitDir string) uint64 {
	var size uint64 = 20

	repo, err := git.OpenRepository(gitDir)
	if err != nil {
		return size
	}
	defer repo.Free()

	conf, err := repo.Config()
	if err != nil {
		return size
	}
	defer conf.Free()

	repositoryFormatVersion, err := conf.LookupInt32("core.repositoryFormatVersion")
	if err != nil {
		return size
	}

	if repositoryFormatVersion != 1 {
		return size
	}

	objectFormat, err := conf.LookupString("extensions.objectFormat")
	if err != nil {
		return size
	}

	if objectFormat == "sha256" {
		size = 32
	}

	return size
}

func NewRepoCollector(incomingObjectDir, cwd string, flimit, uflimit int64) *RepoCollector {
	return &RepoCollector{
		IncomingObjectDir:      incomingObjectDir,
		Cwd:                    cwd,
		SingleFileLimit:        flimit,
		UserSetFileSizeLimit:   uflimit,
		HashSize:               getHashSize(cwd),
		SingleFileWarningLimit: flimit / 2,
		WarningFiles:           make(map[string]int64),
	}
}

// print warning message
func (rc *RepoCollector) WarningMessage() {
	if len(rc.WarningFiles) > 0 {
		printFileWarning(len(rc.WarningFiles), rc.SingleFileWarningLimit/MB)
		for k, v := range rc.WarningFiles {
			printFileWarningList(k, float64(v)/float64(MB))
		}
		printBeforeSeeFileName()
		for k, _ := range rc.WarningFiles {
			printSeeFileName(k)
		}
	}
}

// filter packed objects
func (rc *RepoCollector) FilterPackedObject() error {
	for _, v := range rc.IncomingPacks {
		p, err := NewPack(v, rc.HashSize)
		if err != nil {
			fmt.Fprintln(os.Stderr, err.Error())
			return err
		}

		err = p.FilterIndex(rc)
		if err != nil {
			return err
		}
	}
	return nil
}

// filter pushed objects
//
//	for Loose Object: filter size
//	for packed Object: filter by index later
func (rc *RepoCollector) FilterLooseObject() error {
	root := rc.IncomingObjectDir
	tmpPackPrefix := filepath.Join(root, "pack", "tmp_pack_")
	err := filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() {
			return nil
		}

		if strings.HasPrefix(path, tmpPackPrefix) {
			debug.Fprintf(os.Stderr, "skip tmp pack: %s\n", path)
			return nil
		}

		size := fastFileSize(path)

		if strings.HasSuffix(path, ".idx") {
			return nil
		}

		if strings.HasSuffix(path, ".pack") {
			rc.IncomingPacks = append(rc.IncomingPacks, path)
			return nil
		}

		oid := strings.TrimPrefix(filepath.Dir(path), root+"/") + d.Name()

		// check file limit from push config
		if rc.UserSetFileSizeLimit > 0 && size > rc.UserSetFileSizeLimit {
			printFileExceedsPushConfig(oid, float64(size)/float64(MB), rc.UserSetFileSizeLimit/MB)
			printSingleFileOverflow()
			return ERR_SINGLE_FILE_OVERFLOW
		}

		// check file limit from quota
		if size > rc.SingleFileLimit {
			printFileExceeds(oid, float64(size)/float64(MB), rc.SingleFileLimit/MB)
			printSingleFileOverflow()
			return ERR_SINGLE_FILE_OVERFLOW
		}

		if size > rc.SingleFileWarningLimit {
			rc.WarningFiles[oid] = size
		}

		return nil
	})

	return err
}

func fastFileSize(path string) int64 {
	var stat syscall.Stat_t
	if syscall.Stat(path, &stat) == nil {
		return stat.Blocks * BLOCK_SIZE
	}
	return 0
}
