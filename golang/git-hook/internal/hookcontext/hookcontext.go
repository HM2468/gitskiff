package hookcontext

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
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
	// Protocol is how the change arrived: "ssh", "http", or "web" for a write
	// made through Gitaly's operation service (merges, web edits).
	Protocol      string
	RefMap        map[string]*Rev
	totalRefCount int
	Cwd           string

	// from envs
	GLID              string
	AppSession        string
	PathWithNamespace string
	PushChecks        bool
	StorageName       string

	// from GLID
	UserId int
	KeyId  int
}

func NewHookContext() *HookContext {
	return &HookContext{
		RefMap:     make(map[string]*Rev),
		PushChecks: true,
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
	ENV_APP_STORAGE_NAME := "APP_STORAGE_NAME"
	ENV_GIT_STORAGE_NAME := "GIT_STORAGE_NAME"

	GL_ID_USER_PREFIX := "user-"
	GL_ID_KEY_PREFIX := "key-"

	var err error
	hc.Cwd, err = os.Getwd()
	if err != nil {
		return errors.New("failed to resolve the current working directory")
	}

	hc.Protocol = os.Getenv("GL_PROTOCOL")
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

	hc.AppSession = os.Getenv(ENV_APP_SESSION)
	// APP_STORAGE_NAME is injected by gitaly; GIT_STORAGE_NAME is the legacy name.
	if storageName := os.Getenv(ENV_APP_STORAGE_NAME); len(storageName) != 0 {
		hc.StorageName = storageName
	} else {
		hc.StorageName = os.Getenv(ENV_GIT_STORAGE_NAME)
	}

	hc.PushChecks = true
	if enabled, ok := os.LookupEnv(ENV_ENABLE_PUSH_CHECKS); ok {
		switch strings.ToLower(enabled) {
		case "1", "true", "yes":
			hc.PushChecks = true
		case "0", "false", "no":
			hc.PushChecks = false
		default:
			return errors.New("invalid ENABLE_PUSH_CHECKS: expected true/false, 1/0 or yes/no")
		}
	}

	return nil
}

func (hc *HookContext) formatRefsFromStdin() error {
	return hc.formatRefs(os.Stdin)
}

func (hc *HookContext) formatRefs(input io.Reader) error {
	// get all ref, oldrev, newrev from stdin
	scanner := bufio.NewScanner(input)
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
		if _, exists := hc.RefMap[refName]; exists {
			return errors.New("duplicate reference change")
		}

		hc.filterRef(refName, refOldrev, refNewrev)
	}

	return scanner.Err()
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
	if err := c.formatRefsFromStdin(); err != nil {
		fmt.Fprintln(os.Stderr, err.Error())
		return nil, err
	}
	return c, nil
}
