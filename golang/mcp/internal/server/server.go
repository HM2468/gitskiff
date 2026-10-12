// Package server wires the MCP server, the bearer-token middleware and the
// RFC 9728 protected resource metadata into one http.Handler.
package server

import (
	"log/slog"
	"net/http"
	"net/url"
	"time"

	"github.com/modelcontextprotocol/go-sdk/auth"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/modelcontextprotocol/go-sdk/oauthex"

	"gitskiff.dev/mcp/internal/tools"
)

const instructions = `Tools for Gitskiff, a Git hosting platform: repositories, pull requests, ` +
	`team tickets, repository issues and team knowledge bases. Repositories are addressed by ` +
	`namespace (a user or team path) plus repository path; call list_namespaces or get_me ` +
	`when unsure. Ticket types, states and priorities differ per team; look them up before ` +
	`creating or filtering tickets. Lists are paginated: check pagination.has_next.`

// Options configures the handler.
type Options struct {
	Name    string
	Version string
	// Public MCP endpoint URL (the OAuth resource)
	PublicURL           string
	AuthorizationServer string
	Verifier            auth.TokenVerifier
	Tools               *tools.Deps
	SessionTimeout      time.Duration // zero keeps idle sessions forever
	// Allow non-localhost Host headers on loopback connections
	DisableLocalhostProtection bool
	Logger                     *slog.Logger
}

// New builds the HTTP handler: the MCP endpoint at the path of PublicURL,
// its protected resource metadata at /.well-known/oauth-protected-resource
// plus that path (RFC 9728 path form), and /healthz.
func New(opts Options) (http.Handler, error) {
	public, err := url.Parse(opts.PublicURL)
	if err != nil {
		return nil, err
	}
	endpoint := public.Path
	if endpoint == "" {
		endpoint = "/"
	}
	metadataPath := "/.well-known/oauth-protected-resource" + public.Path
	metadataURL := public.Scheme + "://" + public.Host + metadataPath

	s := mcp.NewServer(&mcp.Implementation{Name: opts.Name, Title: "Gitskiff", Version: opts.Version},
		&mcp.ServerOptions{Instructions: instructions, Logger: opts.Logger})
	tools.Register(s, opts.Tools)

	mcpHandler := mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return s },
		&mcp.StreamableHTTPOptions{
			Logger:                     opts.Logger,
			SessionTimeout:             opts.SessionTimeout,
			DisableLocalhostProtection: opts.DisableLocalhostProtection,
		})
	requireToken := auth.RequireBearerToken(opts.Verifier, &auth.RequireBearerTokenOptions{
		ResourceMetadataURL: metadataURL,
		// Non-expiring tokens report no exp; Rails remains the authority
		AllowMissingExpiration: true,
	})

	mux := http.NewServeMux()
	mux.Handle(endpoint, requireToken(mcpHandler))
	mux.Handle(metadataPath, auth.ProtectedResourceMetadataHandler(&oauthex.ProtectedResourceMetadata{
		Resource:               opts.PublicURL,
		AuthorizationServers:   []string{opts.AuthorizationServer},
		ScopesSupported:        tools.Scopes(),
		BearerMethodsSupported: []string{"header"},
		ResourceName:           "Gitskiff MCP",
	}))
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		_, _ = w.Write([]byte("ok"))
	})
	return mux, nil
}
