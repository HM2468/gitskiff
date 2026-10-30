// Package oauth verifies MCP bearer tokens by introspecting them against
// Rails (POST /api/v1/internal/oauth/introspect, RFC 7662), with an optional
// Redis cache in front.
package oauth

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/auth"
	"github.com/redis/go-redis/v9"
	commonredis "gitskiff.dev/common/redis"
	internalauth "gitskiff.dev/internalauth"
)

const (
	introspectPath = "/api/v1/internal/oauth/introspect"
	cachePrefix    = "mcp:introspect:"
	// Upper bound on token length, mirroring PersonalAccessToken::MAX_TOKEN_LENGTH
	// closely enough to refuse obvious garbage before calling Rails
	maxTokenLength = 512
)

// Introspection is the subset of the RFC 7662 response the service uses.
type Introspection struct {
	Active   bool   `json:"active"`
	Sub      string `json:"sub,omitempty"`
	Username string `json:"username,omitempty"`
	Scope    string `json:"scope,omitempty"`
	ClientID string `json:"client_id,omitempty"`
	Aud      string `json:"aud,omitempty"`
	Exp      *int64 `json:"exp,omitempty"` // nil for tokens that never expire
}

// Options configures a Verifier.
type Options struct {
	RailsURL      string
	InternalToken string
	// Resource is the MCP public URL; tokens must be bound to it
	Resource         string
	HTTPClient       *http.Client
	Cache            commonredis.Client // nil disables caching
	CacheTTL         time.Duration
	InactiveCacheTTL time.Duration
	Logger           *slog.Logger
}

// Verifier implements auth.TokenVerifier.
type Verifier struct {
	opts Options
	now  func() time.Time
}

// NewVerifier builds a Verifier.
func NewVerifier(opts Options) *Verifier {
	if opts.HTTPClient == nil {
		opts.HTTPClient = http.DefaultClient
	}
	if opts.Logger == nil {
		opts.Logger = slog.New(slog.DiscardHandler)
	}
	return &Verifier{opts: opts, now: time.Now}
}

// Verify is the auth.TokenVerifier used by auth.RequireBearerToken. Unknown,
// expired, revoked and foreign-audience tokens yield auth.ErrInvalidToken
// (401 with the resource_metadata challenge); Rails being unreachable is a
// plain error (500), so clients do not restart the OAuth flow over an outage.
func (v *Verifier) Verify(ctx context.Context, token string, _ *http.Request) (*auth.TokenInfo, error) {
	if token == "" || len(token) > maxTokenLength {
		return nil, auth.ErrInvalidToken
	}
	key := cachePrefix + digest(token)

	in, ok := v.cached(ctx, key)
	if !ok {
		var err error
		if in, err = v.introspect(ctx, token); err != nil {
			return nil, err
		}
		v.store(ctx, key, in)
	}
	if !v.valid(in) {
		return nil, auth.ErrInvalidToken
	}

	info := &auth.TokenInfo{
		Scopes: strings.Fields(in.Scope),
		UserID: in.Sub,
		Extra:  map[string]any{"username": in.Username, "client_id": in.ClientID},
	}
	if in.Exp != nil {
		info.Expiration = time.Unix(*in.Exp, 0)
	}
	return info, nil
}

// valid re-checks a (possibly cached) result: active, bound to this
// resource and not past its expiry.
func (v *Verifier) valid(in *Introspection) bool {
	if !in.Active || in.Sub == "" || in.Aud != v.opts.Resource {
		return false
	}
	return in.Exp == nil || v.now().Before(time.Unix(*in.Exp, 0))
}

func (v *Verifier) introspect(ctx context.Context, token string) (*Introspection, error) {
	body, err := json.Marshal(map[string]string{"token": token, "resource": v.opts.Resource})
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, v.opts.RailsURL+introspectPath, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	internalauth.SignRequest(req, v.opts.InternalToken, body)

	resp, err := v.opts.HTTPClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("introspect token: %w", err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return nil, fmt.Errorf("introspect token: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		// 403 here means the internal signature was rejected: a config
		// problem (secret mismatch, clock skew), never the user's fault
		return nil, fmt.Errorf("introspect token: rails returned %d: %s", resp.StatusCode, truncate(raw, 200))
	}
	var in Introspection
	if err := json.Unmarshal(raw, &in); err != nil {
		return nil, fmt.Errorf("introspect token: decode response: %w", err)
	}
	return &in, nil
}

// cached returns a cached result; Redis errors count as a miss so a cache
// outage degrades to introspecting every request.
func (v *Verifier) cached(ctx context.Context, key string) (*Introspection, bool) {
	if v.opts.Cache == nil {
		return nil, false
	}
	raw, err := v.opts.Cache.Get(ctx, key).Bytes()
	if err != nil {
		if !errors.Is(err, redis.Nil) {
			v.opts.Logger.WarnContext(ctx, "introspection cache read failed", "error", err)
		}
		return nil, false
	}
	var in Introspection
	if err := json.Unmarshal(raw, &in); err != nil {
		return nil, false
	}
	return &in, true
}

func (v *Verifier) store(ctx context.Context, key string, in *Introspection) {
	if v.opts.Cache == nil {
		return
	}
	ttl := v.opts.InactiveCacheTTL
	if in.Active {
		ttl = v.opts.CacheTTL
		// Never cache a token past its own expiry
		if in.Exp != nil {
			if left := time.Unix(*in.Exp, 0).Sub(v.now()); left < ttl {
				ttl = left
			}
		}
	}
	if ttl <= 0 {
		return
	}
	raw, err := json.Marshal(in)
	if err != nil {
		return
	}
	if err := v.opts.Cache.Set(ctx, key, raw, ttl).Err(); err != nil {
		v.opts.Logger.WarnContext(ctx, "introspection cache write failed", "error", err)
	}
}

// digest keys the cache by SHA-256 so raw tokens never reach Redis.
func digest(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func truncate(b []byte, n int) string {
	if len(b) > n {
		return string(b[:n]) + "..."
	}
	return string(b)
}
