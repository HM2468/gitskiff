// Package config loads the gitskiff-mcp YAML configuration.
package config

import (
	"bytes"
	"errors"
	"fmt"
	"net/url"
	"os"
	"strings"
	"time"

	commonredis "gitskiff.dev/common/redis"
	"gopkg.in/yaml.v3"
)

// Config is the gitskiff-mcp YAML configuration.
type Config struct {
	App           AppVars           `yaml:"app"`
	Introspection IntrospectionVars `yaml:"introspection"`
	Cache         CacheVars         `yaml:"cache"`
	Log           LogVars           `yaml:"log"`
}

// AppVars is the top-level `app` section.
type AppVars struct {
	Address string `yaml:"address"` // listen address
	// Public MCP endpoint URL; must equal gitskiff.oauth.mcp_url in Rails,
	// since tokens are bound to it (RFC 8707) and it is advertised as the
	// protected resource (RFC 9728)
	PublicURL string `yaml:"public_url"`
	// OAuth authorization server issuer (the Gitskiff base URL)
	AuthorizationServer string `yaml:"authorization_server"`
	// Rails base URL the service calls (introspection and /api/v2)
	RailsURL string `yaml:"rails_url"`
	// Shared internal-API secret (GITSKIFF_INTERNAL_TOKEN)
	InternalToken string `yaml:"internal_token"`
	// Seconds; idle MCP sessions are closed after this long
	SessionTimeout int `yaml:"session_timeout"`
	// Seconds; timeout of a single call to Rails
	RequestTimeout int `yaml:"request_timeout"`
	// Allow a non-localhost Host header on loopback connections; needed
	// when a local reverse proxy forwards the public host name
	DisableLocalhostProtection bool `yaml:"disable_localhost_protection"`
	// Tool results larger than this are truncated
	MaxResultBytes int `yaml:"max_result_bytes"`
}

// IntrospectionVars configures the token introspection cache.
type IntrospectionVars struct {
	// Seconds an active introspection result is cached (never past exp)
	CacheTTL int `yaml:"cache_ttl"`
	// Seconds an inactive result is cached, shielding Rails from retries
	// with a bad token
	InactiveCacheTTL int `yaml:"inactive_cache_ttl"`
}

// CacheVars configures the optional Redis introspection cache; an empty
// mode disables it.
type CacheVars struct {
	Mode       commonredis.Mode `yaml:"mode"`
	Address    string           `yaml:"address"`
	Addresses  []string         `yaml:"addresses"`
	MasterName string           `yaml:"master_name"`
	ClientName string           `yaml:"client_name"`
	DB         int              `yaml:"db"`
	Password   string           `yaml:"password"`
	PoolSize   int              `yaml:"pool_size"`
}

// LogVars configures the stdout logger.
type LogVars struct {
	Level  string `yaml:"level"`  // debug, info, warn, error
	Format string `yaml:"format"` // text or json
}

// Load reads and validates the config file at path.
func Load(path string) (*Config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read config: %w", err)
	}
	return Parse(raw)
}

// Parse decodes YAML, applies defaults and validates the result. Unknown
// keys are rejected so a typo does not silently fall back to a default.
func Parse(raw []byte) (*Config, error) {
	c := defaults()
	dec := yaml.NewDecoder(bytes.NewReader(raw))
	dec.KnownFields(true)
	if err := dec.Decode(c); err != nil {
		return nil, fmt.Errorf("parse config: %w", err)
	}
	c.App.PublicURL = strings.TrimRight(c.App.PublicURL, "/")
	c.App.AuthorizationServer = strings.TrimRight(c.App.AuthorizationServer, "/")
	c.App.RailsURL = strings.TrimRight(c.App.RailsURL, "/")
	if err := c.validate(); err != nil {
		return nil, err
	}
	return c, nil
}

func defaults() *Config {
	return &Config{
		App: AppVars{
			Address:        "0.0.0.0:3005",
			SessionTimeout: 1800,
			RequestTimeout: 30,
			MaxResultBytes: 1 << 20,
		},
		Introspection: IntrospectionVars{CacheTTL: 60, InactiveCacheTTL: 10},
		Log:           LogVars{Level: "info", Format: "text"},
	}
}

func (c *Config) validate() error {
	var errs []error
	for name, value := range map[string]string{
		"app.public_url":           c.App.PublicURL,
		"app.authorization_server": c.App.AuthorizationServer,
		"app.rails_url":            c.App.RailsURL,
	} {
		u, err := url.Parse(value)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			errs = append(errs, fmt.Errorf("%s must be an absolute http(s) URL, got %q", name, value))
		}
	}
	if c.App.InternalToken == "" {
		errs = append(errs, errors.New("app.internal_token is required"))
	}
	if c.App.RequestTimeout <= 0 {
		errs = append(errs, errors.New("app.request_timeout must be positive"))
	}
	if c.App.SessionTimeout < 0 {
		errs = append(errs, errors.New("app.session_timeout must not be negative"))
	}
	if c.App.MaxResultBytes <= 0 {
		errs = append(errs, errors.New("app.max_result_bytes must be positive"))
	}
	if c.Introspection.CacheTTL < 0 || c.Introspection.InactiveCacheTTL < 0 {
		errs = append(errs, errors.New("introspection cache TTLs must not be negative"))
	}
	if c.Log.Format != "text" && c.Log.Format != "json" {
		errs = append(errs, fmt.Errorf("log.format must be text or json, got %q", c.Log.Format))
	}
	return errors.Join(errs...)
}

// CacheEnabled reports whether the Redis introspection cache is configured.
func (c *Config) CacheEnabled() bool { return c.Cache.Mode != "" }

// RedisConfig converts the cache section for gitskiff.dev/common/redis.
func (c *Config) RedisConfig() commonredis.Config {
	return commonredis.Config{
		Mode:       c.Cache.Mode,
		Address:    c.Cache.Address,
		Addresses:  c.Cache.Addresses,
		MasterName: c.Cache.MasterName,
		ClientName: c.Cache.ClientName,
		DB:         c.Cache.DB,
		Password:   c.Cache.Password,
		PoolSize:   c.Cache.PoolSize,
	}
}

// Seconds converts a config value in seconds into a duration.
func Seconds(n int) time.Duration { return time.Duration(n) * time.Second }
