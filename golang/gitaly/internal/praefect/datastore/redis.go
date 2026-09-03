package datastore

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/go-redis/redis/v8"
)

const REDIS_QUEUE_KEY_FORMAT = "app:replicate-job;%s;%s"

type RedisReplicationEventQueue struct {
	redisClient *redis.Client
}

func NewRedisReplicationEventQueue(rdb *redis.Client) ReplicationEventQueue {
	return RedisReplicationEventQueue{redisClient: rdb}
}

func (r RedisReplicationEventQueue) Enqueue(ctx context.Context, event ReplicationEvent) (ReplicationEvent, error) {
	event.Attempt = 1
	event.State = JobStateReady
	event.CreatedAt = time.Now().UTC()
	// event.LockID is unnecessary with an in memory data store as it is intended to synchronize multiple praefect instances
	// but must be filled out to produce same event as it done by SQL implementation
	event.LockID = event.Job.VirtualStorage + "|" + event.Job.TargetNodeStorage + "|" + event.Job.RelativePath

	var buf bytes.Buffer
	if err := json.NewEncoder(&buf).Encode(event); err != nil {
		return ReplicationEvent{}, err
	}

	queueKey := fmt.Sprintf(REDIS_QUEUE_KEY_FORMAT, event.Job.VirtualStorage, event.Job.TargetNodeStorage)

	if err := r.redisClient.RPush(ctx, queueKey, buf.String()).Err(); err != nil {
		return ReplicationEvent{}, err
	}

	return event, nil
}

func (r RedisReplicationEventQueue) Dequeue(ctx context.Context, virtualStorage, nodeStorage string, count int) ([]ReplicationEvent, error) {
	queueKey := fmt.Sprintf(REDIS_QUEUE_KEY_FORMAT, virtualStorage, nodeStorage)

	redisResult, err := r.redisClient.LPop(ctx, queueKey).Result()
	if err != nil {
		if errors.Is(err, redis.Nil) {
			return nil, nil
		}
		return nil, err
	}

	var event ReplicationEvent
	err = json.Unmarshal([]byte(redisResult), &event)
	if err != nil {
		return nil, err
	}

	return []ReplicationEvent{event}, nil
}

func (r RedisReplicationEventQueue) Acknowledge(ctx context.Context, state JobState, ids []uint64) ([]uint64, error) {
	return ids, nil
}

func (r RedisReplicationEventQueue) StartHealthUpdate(ctx context.Context, trigger <-chan time.Time, events []ReplicationEvent) error {
	return nil
}

func (r RedisReplicationEventQueue) AcknowledgeStale(ctx context.Context, staleAfter time.Duration) (int64, error) {
	return 0, nil
}
