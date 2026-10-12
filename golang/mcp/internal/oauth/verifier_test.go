package oauth

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/auth"
	"github.com/redis/go-redis/v9"
)

const resource = "http://mcp.example/mcp"

// fakeCache implements commonredis.Client in memory, recording TTLs.
type fakeCache struct {
	values map[string]string
	ttls   map[string]time.Duration
	fail   bool
}

func newFakeCache() *fakeCache {
	return &fakeCache{values: map[string]string{}, ttls: map[string]time.Duration{}}
}

func (c *fakeCache) Ping(context.Context) *redis.StatusCmd { return redis.NewStatusResult("PONG", nil) }

func (c *fakeCache) Get(_ context.Context, key string) *redis.StringCmd {
	if c.fail {
		return redis.NewStringResult("", errors.New("connection refused"))
	}
	v, ok := c.values[key]
	if !ok {
		return redis.NewStringResult("", redis.Nil)
	}
	return redis.NewStringResult(v, nil)
}

func (c *fakeCache) Set(_ context.Context, key string, value any, ttl time.Duration) *redis.StatusCmd {
	if c.fail {
		return redis.NewStatusResult("", errors.New("connection refused"))
	}
	c.values[key] = string(value.([]byte))
	c.ttls[key] = ttl
	return redis.NewStatusResult("OK", nil)
}

func (c *fakeCache) SetNX(context.Context, string, any, time.Duration) *redis.BoolCmd {
	return redis.NewBoolResult(false, nil)
}

func (c *fakeCache) HGet(context.Context, string, string) *redis.StringCmd {
	return redis.NewStringResult("", redis.Nil)
}

// rails answers introspection with body, counting calls.
func rails(t *testing.T, status int, body string) (*httptest.Server, *atomic.Int32) {
	t.Helper()
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		raw, _ := io.ReadAll(r.Body)
		if r.Header.Get("X-Internal-Signature") == "" || !strings.Contains(string(raw), `"resource":"`+resource+`"`) {
			t.Errorf("unsigned request or missing resource: %s", raw)
		}
		w.WriteHeader(status)
		_, _ = io.WriteString(w, body)
	}))
	t.Cleanup(srv.Close)
	return srv, &calls
}

func verifier(url string, cache *fakeCache) *Verifier {
	opts := Options{RailsURL: url, InternalToken: "s", Resource: resource, CacheTTL: time.Minute, InactiveCacheTTL: 10 * time.Second}
	if cache != nil {
		opts.Cache = cache
	}
	return NewVerifier(opts)
}

func TestVerifyActiveTokenIsCached(t *testing.T) {
	exp := time.Now().Add(20 * time.Second).Unix()
	srv, calls := rails(t, 200, `{"active":true,"sub":"7","scope":"repo:read ticket:write","aud":"`+resource+`","exp":`+strconv.FormatInt(exp, 10)+`}`)
	cache := newFakeCache()
	v := verifier(srv.URL, cache)

	for range 2 {
		info, err := v.Verify(t.Context(), "gso_abc", nil)
		if err != nil {
			t.Fatal(err)
		}
		if info.UserID != "7" || len(info.Scopes) != 2 || info.Expiration.Unix() != exp {
			t.Errorf("unexpected token info %+v", info)
		}
	}
	if calls.Load() != 1 {
		t.Errorf("rails called %d times, want 1", calls.Load())
	}
	for key, ttl := range cache.ttls {
		if strings.Contains(key, "gso_abc") {
			t.Error("raw token used as cache key")
		}
		if ttl > 20*time.Second {
			t.Errorf("ttl %v outlives the token", ttl)
		}
	}
}

func TestVerifyRejectsInactiveAndForeignTokens(t *testing.T) {
	for name, body := range map[string]string{
		"inactive":        `{"active":false}`,
		"other audience":  `{"active":true,"sub":"7","aud":"http://gitskiff.example/api/v2"}`,
		"expired":         `{"active":true,"sub":"7","aud":"` + resource + `","exp":1}`,
		"missing subject": `{"active":true,"aud":"` + resource + `"}`,
	} {
		srv, _ := rails(t, 200, body)
		if _, err := verifier(srv.URL, nil).Verify(t.Context(), "tok", nil); !errors.Is(err, auth.ErrInvalidToken) {
			t.Errorf("%s: err = %v, want ErrInvalidToken", name, err)
		}
	}
}

func TestVerifyCachesInactiveResultsBriefly(t *testing.T) {
	srv, calls := rails(t, 200, `{"active":false}`)
	cache := newFakeCache()
	v := verifier(srv.URL, cache)
	for range 2 {
		_, _ = v.Verify(t.Context(), "tok", nil)
	}
	if calls.Load() != 1 {
		t.Errorf("rails called %d times, want 1", calls.Load())
	}
	for _, ttl := range cache.ttls {
		if ttl != 10*time.Second {
			t.Errorf("inactive ttl %v, want 10s", ttl)
		}
	}
}

func TestVerifyRailsFailureIsNotAnInvalidToken(t *testing.T) {
	srv, _ := rails(t, 403, `{"message":"Bad signature"}`)
	_, err := verifier(srv.URL, nil).Verify(t.Context(), "tok", nil)
	if err == nil || errors.Is(err, auth.ErrInvalidToken) {
		t.Errorf("err = %v, want a server error", err)
	}
}

func TestVerifyFallsBackWhenRedisFails(t *testing.T) {
	srv, calls := rails(t, 200, `{"active":true,"sub":"7","aud":"`+resource+`"}`)
	cache := newFakeCache()
	cache.fail = true
	if _, err := verifier(srv.URL, cache).Verify(t.Context(), "tok", nil); err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 1 {
		t.Errorf("rails called %d times, want 1", calls.Load())
	}
}

func TestVerifyRefusesOversizedTokensLocally(t *testing.T) {
	srv, calls := rails(t, 200, `{"active":false}`)
	if _, err := verifier(srv.URL, nil).Verify(t.Context(), strings.Repeat("x", maxTokenLength+1), nil); !errors.Is(err, auth.ErrInvalidToken) {
		t.Errorf("err = %v, want ErrInvalidToken", err)
	}
	if calls.Load() != 0 {
		t.Error("oversized token reached rails")
	}
}
