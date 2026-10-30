package gitskiff

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"sync"
	"time"

	internalauth "gitskiff.dev/internalauth"
)

const (
	exchangePath = "/api/v1/internal/oauth/exchange"
	// A cached API token is renewed once less than this is left, so a call
	// never starts with a token about to expire mid-flight
	renewMargin = 30 * time.Second
	// Bounds the in-memory cache; one entry per connected agent token
	maxCachedTokens = 10000
)

// ErrTokenRejected is returned when Rails refuses to exchange the user's
// token (unknown, expired, revoked, inactive user). The agent has to
// reconnect.
var ErrTokenRejected = &APIError{Status: http.StatusUnauthorized, Code: "unauthorized",
	Message: "the access token is no longer valid; reconnect to Gitskiff"}

// tokenExchanger trades the user's MCP-audience token for a short-lived API
// v2 token (RFC 8693, POST /api/v1/internal/oauth/exchange, signed with the
// internal secret) and caches it in memory until shortly before it expires.
// API v2 never accepts MCP-audience tokens, so this is the only way the
// service calls it on the user's behalf.
type tokenExchanger struct {
	baseURL string
	secret  string
	http    *http.Client
	now     func() time.Time

	mu    sync.Mutex
	cache map[string]cachedToken // keyed by SHA-256 of the MCP token
}

type cachedToken struct {
	token   string
	expires time.Time
}

func newTokenExchanger(baseURL, secret string, httpClient *http.Client) *tokenExchanger {
	return &tokenExchanger{baseURL: baseURL, secret: secret, http: httpClient, now: time.Now, cache: map[string]cachedToken{}}
}

// apiToken returns an API v2 token for the MCP token subject.
func (e *tokenExchanger) apiToken(ctx context.Context, subject string) (string, error) {
	key := digest(subject)
	e.mu.Lock()
	cached, ok := e.cache[key]
	e.mu.Unlock()
	if ok && e.now().Add(renewMargin).Before(cached.expires) {
		return cached.token, nil
	}

	token, expiresIn, err := e.exchange(ctx, subject)
	if err != nil {
		return "", err
	}
	e.store(key, cachedToken{token: token, expires: e.now().Add(expiresIn)})
	return token, nil
}

// forget drops the cached API token of subject, e.g. after the API refused
// it because the user revoked the application.
func (e *tokenExchanger) forget(subject string) {
	e.mu.Lock()
	delete(e.cache, digest(subject))
	e.mu.Unlock()
}

func (e *tokenExchanger) store(key string, t cachedToken) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if len(e.cache) >= maxCachedTokens {
		now := e.now()
		for k, c := range e.cache {
			if !now.Before(c.expires) {
				delete(e.cache, k)
			}
		}
		if len(e.cache) >= maxCachedTokens {
			clear(e.cache)
		}
	}
	e.cache[key] = t
}

func (e *tokenExchanger) exchange(ctx context.Context, subject string) (string, time.Duration, error) {
	body, err := json.Marshal(map[string]string{"subject_token": subject})
	if err != nil {
		return "", 0, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, e.baseURL+exchangePath, bytes.NewReader(body))
	if err != nil {
		return "", 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	internalauth.SignRequest(req, e.secret, body)

	resp, err := e.http.Do(req)
	if err != nil {
		return "", 0, fmt.Errorf("exchange token: %w", err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return "", 0, fmt.Errorf("exchange token: %w", err)
	}
	if resp.StatusCode == http.StatusBadRequest {
		return "", 0, ErrTokenRejected
	}
	if resp.StatusCode != http.StatusOK {
		// 403 here means the internal signature was rejected: a config
		// problem (secret mismatch, clock skew), never the user's fault
		return "", 0, fmt.Errorf("exchange token: rails returned %d", resp.StatusCode)
	}
	var out struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int64  `json:"expires_in"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return "", 0, fmt.Errorf("exchange token: decode response: %w", err)
	}
	if out.AccessToken == "" || out.ExpiresIn <= 0 {
		return "", 0, fmt.Errorf("exchange token: incomplete response")
	}
	return out.AccessToken, time.Duration(out.ExpiresIn) * time.Second, nil
}

// digest keys the cache by SHA-256 so raw tokens are not kept as map keys.
func digest(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}
