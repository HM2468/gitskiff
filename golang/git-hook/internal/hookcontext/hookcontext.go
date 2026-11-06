package hookcontext

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const (
	ZERO_OID      = "0000000000000000000000000000000000000000"
	BRANCH_PREFIX = "refs/heads/"
	TAG_PREFIX    = "refs/tags/"
)

type Rev struct {
	Old string
	New string
}

func (r *Rev) IsDelete() bool {
	return r.New == ZERO_OID
}

func (r *Rev) IsCreate() bool {
	return r.Old == ZERO_OID
}

type HookContext struct {
	RefMap        map[string]*Rev
	totalRefCount int
	Cwd           string

	// from envs
	GLID              string
	AppSession        string
	PathWithNamespace string
	PushChecks        bool
	// IncomingObjectDir is the absolute path of the quarantine objects
	// directory holding the newly pushed objects.
	IncomingObjectDir string
	StorageName       string
	// Protocol is the transport of the push: "ssh", "http" or "web"
	// (GL_PROTOCOL, injected by gitaly's hook manager).
	Protocol string

	// from GLID
	UserId int
	KeyId  int
}

func NewHookContext() *HookContext {
	return &HookContext{
		RefMap: make(map[string]*Rev),
	}
}

// refsBy returns the short names of all refs under prefix, optionally
// filtered by the push kind of the rev.
func (hc *HookContext) refsBy(prefix string, keep func(*Rev) bool) []string {
	names := make([]string, 0)
	for k, v := range hc.RefMap {
		if strings.HasPrefix(k, prefix) && keep(v) {
			names = append(names, strings.TrimPrefix(k, prefix))
		}
	}

	return names
}

func allRev(*Rev) bool { return true }

func (hc *HookContext) Branches() []string {
	return hc.refsBy(BRANCH_PREFIX, allRev)
}

func (hc *HookContext) DeleteBranches() []string {
	return hc.refsBy(BRANCH_PREFIX, (*Rev).IsDelete)
}

func (hc *HookContext) CreateBranches() []string {
	return hc.refsBy(BRANCH_PREFIX, (*Rev).IsCreate)
}

func (hc *HookContext) Tags() []string {
	return hc.refsBy(TAG_PREFIX, allRev)
}

func (hc *HookContext) CreateTags() []string {
	return hc.refsBy(TAG_PREFIX, (*Rev).IsCreate)
}

func (hc *HookContext) DeleteTags() []string {
	return hc.refsBy(TAG_PREFIX, (*Rev).IsDelete)
}

func (hc *HookContext) formatFromEnv() error {
	ENV_GL_ID := "GL_ID"
	ENV_GL_PWN := "GL_PWN"
	// gitaly's custom-hooks executor injects the project path as
	// GL_PROJECT_PATH (hook/custom.go customHooksEnv); receive-pack pushes
	// keep using GL_PWN.
	ENV_GL_PROJECT_PATH := "GL_PROJECT_PATH"
	ENV_ENABLE_PUSH_CHECKS := "ENABLE_PUSH_CHECKS"
	ENV_APP_SESSION := "APP_SESSION"
	ENV_GL_PROTOCOL := "GL_PROTOCOL"
	ENV_QUARANTINE_PATH := "GIT_QUARANTINE_PATH"
	ENV_OBJECT_DIRECTORY := "GIT_OBJECT_DIRECTORY"
	ENV_APP_STORAGE_NAME := "APP_STORAGE_NAME"
	ENV_GIT_STORAGE_NAME := "GIT_STORAGE_NAME"

	GL_ID_USER_PREFIX := "user-"
	GL_ID_KEY_PREFIX := "key-"

	var err error
	hc.Cwd, err = os.Getwd()
	if err != nil {
		return errors.New("failed to resolve the current working directory")
	}

	hc.GLID = os.Getenv(ENV_GL_ID)
	if len(hc.GLID) == 0 {
		return errors.New("environment variable GL_ID is not set")
	}

	if strings.HasPrefix(hc.GLID, GL_ID_USER_PREFIX) {
		u := strings.TrimPrefix(hc.GLID, GL_ID_USER_PREFIX)
		UserId, err := strconv.Atoi(u)
		if err != nil {
			return errors.New("invalid GL_ID, it must start with user- or key-")
		}
		hc.UserId = UserId
	} else if strings.HasPrefix(hc.GLID, GL_ID_KEY_PREFIX) {
		k := strings.TrimPrefix(hc.GLID, GL_ID_KEY_PREFIX)
		KeyId, err := strconv.Atoi(k)
		if err != nil {
			return errors.New("invalid GL_ID, it must start with user- or key-")
		}
		hc.KeyId = KeyId
	} else {
		return errors.New("invalid GL_ID, it must start with user- or key-")
	}

	hc.PathWithNamespace = os.Getenv(ENV_GL_PWN)
	if len(hc.PathWithNamespace) == 0 {
		hc.PathWithNamespace = os.Getenv(ENV_GL_PROJECT_PATH)
	}
	if len(hc.PathWithNamespace) == 0 {
		return errors.New("environment variable GL_PWN is not set")
	}

	// Quarantine detection, two layouts:
	// - Gitaly: GIT_OBJECT_DIRECTORY holds the absolute path of the quarantine
	//   "objects" directory (storage-level temp dir outside the repository).
	// - Legacy git-native quarantine: GIT_QUARANTINE_PATH points at
	//   <repo>/objects/<dir>, i.e. directly below the repository's objects dir.
	if objectDir := os.Getenv(ENV_OBJECT_DIRECTORY); len(objectDir) != 0 {
		hc.IncomingObjectDir = objectDir
	} else if quarantine := os.Getenv(ENV_QUARANTINE_PATH); len(quarantine) != 0 {
		hc.IncomingObjectDir = filepath.Join(hc.Cwd, "objects", filepath.Base(quarantine))
	}

	hc.AppSession = os.Getenv(ENV_APP_SESSION)
	hc.Protocol = os.Getenv(ENV_GL_PROTOCOL)
	// APP_STORAGE_NAME is injected by gitaly; GIT_STORAGE_NAME is the legacy name.
	if storageName := os.Getenv(ENV_APP_STORAGE_NAME); len(storageName) != 0 {
		hc.StorageName = storageName
	} else {
		hc.StorageName = os.Getenv(ENV_GIT_STORAGE_NAME)
	}

	if enabled, ok := os.LookupEnv(ENV_ENABLE_PUSH_CHECKS); ok {
		hc.PushChecks = enabled == "1" || enabled == "true" || enabled == "Yes"
	}

	return nil
}

func (hc *HookContext) formatRefsFromStdin(limit int) error {
	// get all ref, oldrev, newrev from stdin
	scanner := bufio.NewScanner(os.Stdin)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		arr := strings.Split(line, " ")
		if len(arr) != 3 {
			return errors.New("invalid input format")
		}

		hc.totalRefCount += 1
		refOldrev := arr[0]
		refNewrev := arr[1]
		refName := arr[2]

		hc.filterRef(refName, refOldrev, refNewrev)
		if limit > 0 && hc.totalRefCount >= limit {
			return nil
		}
	}

	return nil
}

// for update hook
func (hc *HookContext) formatRefFromArgs() error {
	args := os.Args
	if len(args) != 4 {
		return errors.New("invalid input format")
	}

	refName := args[1]
	oldrev := args[2]
	newrev := args[3]
	hc.totalRefCount = 1
	hc.filterRef(refName, oldrev, newrev)

	return nil
}

func (hc *HookContext) filterRef(refName, refOldrev, refNewrev string) {
	hc.RefMap[refName] = &Rev{Old: refOldrev, New: refNewrev}
}

func BuildForUpdate() (*HookContext, error) {
	c := NewHookContext()
	if err := c.formatFromEnv(); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}

	if err := c.formatRefFromArgs(); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}

	return c, nil
}

// build Collector for pre-receive
func BuildForPreReceive() (*HookContext, error) {
	c := NewHookContext()
	if err := c.formatFromEnv(); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}
	if err := c.formatRefsFromStdin(0); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}
	return c, nil
}

// build Collector for post-receive
func BuildForPostReceive(limit int) (*HookContext, error) {
	c := NewHookContext()
	if err := c.formatFromEnv(); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}

	if err := c.formatRefsFromStdin(limit); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}
	return c, nil
}
