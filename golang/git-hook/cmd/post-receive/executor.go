package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"
	git "github.com/libgit2/git2go/v33"
	"github.com/redis/go-redis/v9"
	"pushguard/internal/debug"
	"pushguard/internal/hookcontext"
)

const (
	// Sidekiq 8 without a redis namespace reads "queue:<name>"; the queue
	// name must be listed in Rails' config/sidekiq.yml.
	SidekiqPushEventQueueName = "queue:post_receive"
	// Rails consumes jobs through the ActiveJob adapter, so the message
	// must be an ActiveJob-wrapped Sidekiq payload targeting this class.
	SidekiqPushEventJobClass      = "Git::PostReceiveJob"
	SidekiqActiveJobWrapper       = "Sidekiq::ActiveJob::Wrapper"
	SidekiqPushEventQueueBareName = "post_receive"
)

// PushEventVars is an ActiveJob-compatible Sidekiq message, mirroring what
// Rails produces when enqueuing Git::PostReceiveJob (see the JSON written
// by Sidekiq::ActiveJob::Wrapper).
type PushEventVars struct {
	JobID     string        `json:"jid"`
	Class     string        `json:"class"`
	Wrapped   string        `json:"wrapped"`
	Queue     string        `json:"queue"`
	Retry     int           `json:"retry"`
	CreatedAt float64       `json:"created_at"`
	Args      []ActiveJobArg `json:"args"`
}

// ActiveJobArg is the single ActiveJob envelope inside "args".
type ActiveJobArg struct {
	JobClass  string `json:"job_class"`
	JobID     string `json:"job_id"`
	QueueName string `json:"queue_name"`
	Arguments []any  `json:"arguments"`
	Locale    string `json:"locale"`
}

type Executor struct {
	hc     *hookcontext.HookContext
	config *ConfigVars
}

func NewExecutor(hc *hookcontext.HookContext, config *ConfigVars) *Executor {
	return &Executor{hc: hc, config: config}
}

func (e *Executor) Exec() error {
	if err := e.createPushEvent(); err != nil {
		return err
	}

	return nil
}

func (e *Executor) createPushEvent() error {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	rdx, err := e.createRedisClient(ctx)
	if err != nil {
		fmt.Fprintln(os.Stderr, "Please report admin, queue redis connect initialize failed")
		return err
	}
	defer rdx.Close()

	pip := rdx.Pipeline()

	index := 0
	// TODO: send push event to sidekiq
	for refName, rev := range e.hc.RefMap {
		if !BranchOrTag(refName) {
			continue
		}

		if SkipOid(rev.Old, rev.New) {
			continue
		}

		index += 1

		debug.Fprintf(os.Stderr, "[EXEC] create push event, %s: %s -> %s\n", refName, rev.Old, rev.New)

		// Positional arguments of Git::PostReceiveJob#perform:
		// repo_path, oldrev, newrev, ref, identifier, ip, access_type, batch_refs, options
		arguments := []any{
			e.hc.PathWithNamespace,
			rev.Old,
			rev.New,
			refName,
			e.hc.GLID,
			"",
			AccessType(e.hc.Protocol),
			"",
			map[string]any{
				// Key name must match what Rails' Git::PostReceiveJob reads
				// (options['app_session']) — it feeds the push-event dedup
				// lock, so a mismatch silently disables idempotency.
				"app_session":  e.hc.AppSession,
				"force_push":   e.IsForcePush(rev.Old, rev.New),
				"storage_name": e.hc.StorageName,
			},
		}

		pushEventMessage := &PushEventVars{
			JobID:     strings.ReplaceAll(uuid.NewString(), "-", "")[:24],
			Class:     SidekiqActiveJobWrapper,
			Wrapped:   SidekiqPushEventJobClass,
			Queue:     SidekiqPushEventQueueBareName,
			Retry:     5,
			CreatedAt: float64(nowUnixMilli()),
			Args: []ActiveJobArg{{
				JobClass:  SidekiqPushEventJobClass,
				JobID:     uuid.NewString(),
				QueueName: SidekiqPushEventQueueBareName,
				Arguments: arguments,
				Locale:    "en",
			}},
		}

		var buf bytes.Buffer
		if err := json.NewEncoder(&buf).Encode(pushEventMessage); err != nil {
			fmt.Fprintln(os.Stderr, "Create push event message error")
			return err
		}

		pip.RPush(ctx, SidekiqPushEventQueueName, buf.String())

		// Avoid caching too many cmds
		if index%256 == 0 {
			pip.Exec(ctx)
		}
	}

	pip.Exec(ctx)

	return nil
}

func nowUnixMilli() int64 {
	return time.Now().UnixMilli()
}

type silentRedisLogger struct {
}

func (s *silentRedisLogger) Printf(ctx context.Context, format string, v ...any) {}

func (e *Executor) createRedisClient(ctx context.Context) (*redis.Client, error) {
	var rdb *redis.Client

	debug.Fprintf(os.Stderr, "[EXEC] conn sidekiq_redis use [%s] mode\n", e.config.SidekiqRedis.Mode)

	redis.SetLogger(&silentRedisLogger{})

	switch e.config.SidekiqRedis.Mode {
	case ModeNormal:
		rdb = redis.NewClient(&redis.Options{
			Addr:     e.config.SidekiqRedis.Address,
			Password: e.config.SidekiqRedis.Password,
			DB:       e.config.SidekiqRedis.DB,
		})

	case ModeSentinel:
		rdb = redis.NewFailoverClient(&redis.FailoverOptions{
			MasterName:    e.config.SidekiqRedis.MasterName,
			SentinelAddrs: e.config.SidekiqRedis.Addresses,
			Password:      e.config.SidekiqRedis.Password,
			DB:            e.config.SidekiqRedis.DB,
		})
	}

	if rdb == nil {
		return nil, errors.New("Unable to connect to sidekiq_redis")
	}

	if err := rdb.Ping(ctx).Err(); err != nil {
		return nil, err
	}

	return rdb, nil
}

// TODO: Is it a forced push
func (e *Executor) IsForcePush(oldrev, newrev string) bool {
	repo, err := git.OpenRepository(e.hc.Cwd)
	if err != nil {
		return false
	}
	defer repo.Free()

	oldrevOid, err := git.NewOid(oldrev)
	if err != nil {
		return false
	}

	newrevOid, err := git.NewOid(newrev)
	if err != nil {
		return false
	}

	result, err := repo.DescendantOf(newrevOid, oldrevOid)
	if err != nil {
		return false
	}

	return !result
}

// AccessType maps GL_PROTOCOL to the AccessLog access_type enum expected by
// Rails (AccessLog::PUSH_TYPES). "web" covers browser-side repo writes
// (online edit / upload / merge / conflict resolution) driven by gitaly's
// UpdaterWithHooks.
func AccessType(protocol string) string {
	switch protocol {
	case "ssh":
		return "ssh_push"
	case "http":
		return "http_push"
	case "web":
		return "web_push"
	default:
		return ""
	}
}

func BranchOrTag(ref string) bool {
	if strings.HasPrefix(ref, hookcontext.BRANCH_PREFIX) {
		return true
	}

	if strings.HasPrefix(ref, hookcontext.TAG_PREFIX) {
		return true
	}

	return false
}

func SkipOid(oldrev, newrev string) bool {
	return oldrev == newrev
}
