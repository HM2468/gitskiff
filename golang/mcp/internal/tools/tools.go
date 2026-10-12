// Package tools defines the MCP tools. Each tool is a thin, declarative
// mapping onto one Rails /api/v2 endpoint: the input struct's fields become
// path segments, query parameters or JSON body keys, and the API response
// is returned as JSON text. Rails stays the only place that enforces
// permissions; the scope check here only fails fast with a clear message.
package tools

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/modelcontextprotocol/go-sdk/mcp"

	"gitskiff.dev/mcp/internal/gitskiff"
)

// Deps are the dependencies shared by every tool.
type Deps struct {
	Client         *gitskiff.Client
	MaxResultBytes int
}

// Spec declares one tool and the endpoint it calls.
type Spec struct {
	Name        string
	Title       string
	Description string
	Method      string
	// Path relative to /api/v2; {name} placeholders are filled from input
	// fields tagged in:"path" whose JSON name matches
	Path string
	// Token scope the endpoint requires, e.g. "repo:read"
	Scope string
	// Destructive marks a POST that can overwrite or remove data (e.g. a
	// commit that deletes files); PATCH tools are always destructive
	Destructive bool
}

// entry pairs a Spec with the registration function of its input type.
type entry struct {
	spec Spec
	add  func(*mcp.Server, *Deps, Spec)
}

func tool[In any](spec Spec) entry {
	return entry{spec: spec, add: addTool[In]}
}

// Register adds every tool to the server.
func Register(s *mcp.Server, d *Deps) {
	for _, e := range catalog() {
		e.add(s, d, e.spec)
	}
}

// Specs lists every tool spec, in registration order.
func Specs() []Spec {
	entries := catalog()
	specs := make([]Spec, len(entries))
	for i, e := range entries {
		specs[i] = e.spec
	}
	return specs
}

// Scopes lists the distinct scopes the tools need, for scopes_supported in
// the protected resource metadata.
func Scopes() []string {
	var scopes []string
	for _, e := range catalog() {
		if !slices.Contains(scopes, e.spec.Scope) {
			scopes = append(scopes, e.spec.Scope)
		}
	}
	slices.Sort(scopes)
	return scopes
}

func addTool[In any](s *mcp.Server, d *Deps, spec Spec) {
	readOnly := spec.Method == http.MethodGet
	annotations := &mcp.ToolAnnotations{Title: spec.Title, ReadOnlyHint: readOnly, OpenWorldHint: ptr(false)}
	if !readOnly {
		// Creating is additive; updating overwrites existing values
		annotations.DestructiveHint = ptr(spec.Method != http.MethodPost || spec.Destructive)
		annotations.IdempotentHint = spec.Method == http.MethodPatch
	}
	t := &mcp.Tool{
		Name:        spec.Name,
		Title:       spec.Title,
		Description: spec.Description + " Requires the " + spec.Scope + " scope.",
		Annotations: annotations,
	}
	mcp.AddTool(s, t, func(ctx context.Context, req *mcp.CallToolRequest, in In) (*mcp.CallToolResult, any, error) {
		res, err := d.call(ctx, req, spec, in)
		// A returned error becomes an isError tool result the model can read
		return res, nil, err
	})
}

func (d *Deps) call(ctx context.Context, req *mcp.CallToolRequest, spec Spec, in any) (*mcp.CallToolResult, error) {
	var scopes []string
	var authorization string
	if req.Extra != nil {
		if req.Extra.TokenInfo != nil {
			scopes = req.Extra.TokenInfo.Scopes
		}
		authorization = req.Extra.Header.Get("Authorization")
	}
	if !allows(scopes, spec.Scope) {
		return nil, fmt.Errorf("the access token lacks the %s scope; reconnect and grant it to use %s", spec.Scope, spec.Name)
	}

	apiReq, err := buildRequest(spec, in)
	if err != nil {
		return nil, err
	}
	apiReq.Authorization = authorization
	resp, err := d.Client.Do(ctx, apiReq)
	if err != nil {
		return nil, err
	}
	return d.result(resp, apiReq.Query), nil
}

// allows mirrors ScopedToken#allows? in Rails: write implies read.
func allows(granted []string, required string) bool {
	resource, access, _ := strings.Cut(required, ":")
	for _, scope := range granted {
		res, acc, _ := strings.Cut(scope, ":")
		if res == resource && (acc == access || acc == "write") {
			return true
		}
	}
	return false
}

// result renders the API response as JSON text. Paginated lists are
// wrapped as {"items": [...], "pagination": {...}} so the model knows
// whether to ask for the next page.
func (d *Deps) result(resp *gitskiff.Response, query url.Values) *mcp.CallToolResult {
	body := resp.Body
	if len(bytes.TrimSpace(body)) == 0 {
		body = json.RawMessage(`{"ok":true}`)
	}
	if p := resp.Pagination; p != nil {
		page, _ := strconv.Atoi(query.Get("page"))
		wrapped, err := json.Marshal(map[string]any{
			"items": body,
			"pagination": map[string]any{
				"page": max(page, 1), "total_count": p.TotalCount, "total_pages": p.TotalPages, "has_next": p.HasNext,
			},
		})
		if err == nil {
			body = wrapped
		}
	}
	text := string(body)
	if len(text) > d.MaxResultBytes {
		cut := d.MaxResultBytes
		for cut > 0 && !utf8.RuneStart(text[cut]) {
			cut-- // never split a multi-byte character
		}
		text = text[:cut] +
			"\n... [truncated: the result exceeds the size limit; narrow the request, e.g. with per_page, path or a search filter]"
	}
	return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: text}}}
}

// buildRequest maps the input struct onto the API request. Field
// placement comes from the in:"path|query|body" tag; untagged fields go to
// the query for GET and to the body otherwise. Zero values are omitted
// (pointer fields are sent whenever set, so 0 / false / "" can be sent
// explicitly).
func buildRequest(spec Spec, in any) (gitskiff.Request, error) {
	r := gitskiff.Request{Method: spec.Method, Query: url.Values{}}
	pathValues := map[string]string{}
	body := map[string]any{}

	err := eachField(reflect.ValueOf(in), func(name, place string, v reflect.Value) error {
		if place == "" {
			place = "body"
			if spec.Method == http.MethodGet {
				place = "query"
			}
		}
		switch place {
		case "path":
			s := scalarString(v)
			if !gitskiff.ValidSegment(s) {
				return fmt.Errorf("invalid %s %q: only letters, digits, '.', '_', '-' and '~' are allowed", name, s)
			}
			pathValues[name] = s
		case "query":
			addQuery(r.Query, name, v)
		case "body":
			if v.Kind() == reflect.Pointer || !v.IsZero() {
				body[name] = v.Interface()
			}
		default:
			return fmt.Errorf("tool %s: unknown placement %q on %s", spec.Name, place, name)
		}
		return nil
	})
	if err != nil {
		return r, err
	}

	path := spec.Path
	for name, value := range pathValues {
		path = strings.ReplaceAll(path, "{"+name+"}", value)
	}
	if strings.ContainsAny(path, "{}") {
		return r, fmt.Errorf("tool %s: unfilled path placeholder in %s", spec.Name, path)
	}
	r.Path = path
	if spec.Method != http.MethodGet {
		r.Body = body
	}
	return r, nil
}

// eachField walks the exported fields of a struct (promoting embedded
// structs like encoding/json does) and calls fn with each field's JSON name
// and placement. Unset pointer fields are skipped.
func eachField(v reflect.Value, fn func(name, place string, v reflect.Value) error) error {
	if v.Kind() == reflect.Pointer {
		if v.IsNil() {
			return nil
		}
		v = v.Elem()
	}
	if v.Kind() != reflect.Struct {
		return nil
	}
	t := v.Type()
	for i := range t.NumField() {
		f := t.Field(i)
		if f.Anonymous && f.Type.Kind() == reflect.Struct && f.Tag.Get("json") == "" {
			if err := eachField(v.Field(i), fn); err != nil {
				return err
			}
			continue
		}
		if !f.IsExported() {
			continue
		}
		name, _, _ := strings.Cut(f.Tag.Get("json"), ",")
		if name == "-" {
			continue
		}
		if name == "" {
			name = f.Name
		}
		fv := v.Field(i)
		if fv.Kind() == reflect.Pointer && fv.IsNil() {
			continue
		}
		if err := fn(name, f.Tag.Get("in"), fv); err != nil {
			return err
		}
	}
	return nil
}

func addQuery(q url.Values, name string, v reflect.Value) {
	explicit := v.Kind() == reflect.Pointer
	if explicit {
		v = v.Elem()
	}
	switch v.Kind() {
	case reflect.Slice:
		for i := range v.Len() {
			q.Add(name+"[]", scalarString(v.Index(i)))
		}
	default:
		if explicit || !v.IsZero() {
			q.Set(name, scalarString(v))
		}
	}
}

func scalarString(v reflect.Value) string {
	if v.Kind() == reflect.Pointer {
		v = v.Elem()
	}
	switch v.Kind() {
	case reflect.String:
		return v.String()
	case reflect.Bool:
		return strconv.FormatBool(v.Bool())
	case reflect.Int, reflect.Int8, reflect.Int16, reflect.Int32, reflect.Int64:
		return strconv.FormatInt(v.Int(), 10)
	default:
		return fmt.Sprint(v.Interface())
	}
}

func ptr[T any](v T) *T { return &v }
