// Package gitskiff is the client of the Rails /api/v2 REST API. API v2 never
// accepts the user's MCP-audience token: every call first exchanges it for a
// short-lived API token (POST /api/v1/internal/oauth/exchange, signed with
// the internal secret; see exchange.go) and calls the API with that, like
// any OAuth client. A leaked MCP token is therefore useless against the API
// without the internal secret.
package gitskiff

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

// APIPrefix is prepended to every request path.
const APIPrefix = "/api/v2"

// Response bodies above this size are refused; tool results are truncated
// far below it anyway.
const maxResponseBytes = 16 << 20

// Path segments are restricted to RFC 3986 unreserved characters, so tool
// input never needs escaping and routing never depends on decoded segments.
var segmentPattern = regexp.MustCompile(`^[A-Za-z0-9._~-]+$`)

// ValidSegment reports whether s may be used as a path segment.
func ValidSegment(s string) bool {
	return segmentPattern.MatchString(s) && s != "." && s != ".."
}

// Client calls the Rails API.
type Client struct {
	baseURL string
	http    *http.Client
	tokens  *tokenExchanger
}

// New builds a Client for the Rails base URL. internalToken signs the token
// exchange requests.
func New(baseURL, internalToken string, httpClient *http.Client) *Client {
	if httpClient == nil {
		httpClient = http.DefaultClient
	}
	baseURL = strings.TrimRight(baseURL, "/")
	return &Client{baseURL: baseURL, http: httpClient, tokens: newTokenExchanger(baseURL, internalToken, httpClient)}
}

// Request is one API call. Path is relative to APIPrefix, already built
// from validated segments.
type Request struct {
	Method        string
	Path          string
	Query         url.Values
	Body          any    // JSON-encoded when non-nil
	Authorization string // the user's "Bearer <MCP token>" header
}

// Response is a successful (2xx) API response.
type Response struct {
	Status     int
	Body       json.RawMessage
	Pagination *Pagination // nil for non-paginated endpoints
}

// Pagination is read from the X-Total-Count / X-Total-Pages / Link headers.
type Pagination struct {
	TotalCount int  `json:"total_count"`
	TotalPages int  `json:"total_pages"`
	HasNext    bool `json:"has_next"`
}

// APIError is a non-2xx response, decoded from the shared error body
// { "error": { "code", "message", "details" } }.
type APIError struct {
	Status  int
	Code    string
	Message string
	Details json.RawMessage
}

func (e *APIError) Error() string {
	msg := fmt.Sprintf("gitskiff API returned %d %s: %s", e.Status, e.Code, e.Message)
	if len(e.Details) > 0 && string(e.Details) != "{}" && string(e.Details) != "null" {
		msg += " (details: " + string(e.Details) + ")"
	}
	return msg
}

// Do performs the request.
func (c *Client) Do(ctx context.Context, r Request) (*Response, error) {
	var body []byte
	if r.Body != nil {
		var err error
		if body, err = json.Marshal(r.Body); err != nil {
			return nil, fmt.Errorf("encode request body: %w", err)
		}
	}
	target := c.baseURL + APIPrefix + r.Path
	if len(r.Query) > 0 {
		target += "?" + r.Query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, r.Method, target, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	if req.URL.RawPath != "" {
		return nil, errors.New("request path must not need escaping")
	}
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	subject, err := bearerToken(r.Authorization)
	if err != nil {
		return nil, err
	}
	apiToken, err := c.tokens.apiToken(ctx, subject)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+apiToken)

	resp, err := c.http.Do(req)
	if err != nil {
		return nil, fmt.Errorf("call gitskiff API: %w", err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes+1))
	if err != nil {
		return nil, fmt.Errorf("read gitskiff API response: %w", err)
	}
	if len(raw) > maxResponseBytes {
		return nil, errors.New("gitskiff API response is too large")
	}
	if resp.StatusCode == http.StatusUnauthorized {
		// The exchanged token was revoked, e.g. with the application
		c.tokens.forget(subject)
	}
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return nil, decodeError(resp.StatusCode, raw)
	}
	return &Response{Status: resp.StatusCode, Body: raw, Pagination: pagination(resp.Header)}, nil
}

// bearerToken extracts the token of a "Bearer <token>" header.
func bearerToken(authorization string) (string, error) {
	scheme, token, ok := strings.Cut(authorization, " ")
	if !ok || !strings.EqualFold(scheme, "Bearer") || token == "" {
		return "", ErrTokenRejected
	}
	return token, nil
}

func decodeError(status int, raw []byte) *APIError {
	var envelope struct {
		Error struct {
			Code    string          `json:"code"`
			Message string          `json:"message"`
			Details json.RawMessage `json:"details"`
		} `json:"error"`
	}
	e := &APIError{Status: status, Code: "error", Message: http.StatusText(status)}
	if json.Unmarshal(raw, &envelope) == nil && envelope.Error.Code != "" {
		e.Code, e.Message, e.Details = envelope.Error.Code, envelope.Error.Message, envelope.Error.Details
	}
	return e
}

func pagination(h http.Header) *Pagination {
	total, err := strconv.Atoi(h.Get("X-Total-Count"))
	if err != nil {
		return nil
	}
	pages, _ := strconv.Atoi(h.Get("X-Total-Pages"))
	return &Pagination{TotalCount: total, TotalPages: pages, HasNext: strings.Contains(h.Get("Link"), `rel="next"`)}
}
