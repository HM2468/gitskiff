package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"gitgate/internal/auth"
	"gitgate/internal/proxy"
	"gopkg.in/yaml.v2"
)

// Config is the http-gate YAML configuration.
type Config struct {
	App       *AppVars        `yaml:"app"`
	AuthCache *AuthCacheVars  `yaml:"auth_cache"`
	GRPC      *proxy.GRPCVars `yaml:"grpc"`
	Log       *proxy.LogVars  `yaml:"log"`
	LFS       *LFSVars        `yaml:"lfs"`
	Raw       *RawVars        `yaml:"raw"` // raw domain redirect config
}

type RedisMode string

const (
	ModeNull     RedisMode = ""
	ModeNormal   RedisMode = "normal"
	ModeSentinel RedisMode = "sentinel"
	ModeCluster  RedisMode = "cluster"
)

// AuthCacheVars configures the optional Redis auth-result cache.
type AuthCacheVars struct {
	Mode       RedisMode `yaml:"mode"`
	MasterName string    `yaml:"master_name"`
	ClientName string    `yaml:"client_name"`
	Address    string    `yaml:"address"`
	Addresses  []string  `yaml:"addresses"`
	DB         int       `yaml:"db"`
	Password   string    `yaml:"password"`
	PoolSize   int       `yaml:"pool_size"`
}

// AppVars is the top-level `app` config section.
type AppVars struct {
	Address         string        `yaml:"address"` // listen address
	RawIdleTimeout  int           `yaml:"idle_timeout"`
	RawReadTimeout  int           `yaml:"read_timeout"`
	RawWriteTimeout int           `yaml:"write_timeout"`
	IdleTimeout     time.Duration `yaml:"-"`
	ReadTimeout     time.Duration `yaml:"-"`
	WriteTimeout    time.Duration `yaml:"-"`
	AuthServer      string        `yaml:"auth_server"`    // auth server base URL
	InternalToken   string        `yaml:"internal_token"` // internal token for auth api
	BasicRealm      string        `yaml:"basic_realm"`    // WWW-Authenticate realm for 401 responses
}

// RawVars optionally redirects public raw requests to a dedicated
// domain.
type RawVars struct {
	Scheme string `yaml:"scheme"`
	Host   string `yaml:"host"`
}

// NotHost reports whether the request host differs from the configured
// raw domain (i.e. the request should be redirected there).
func (rv *RawVars) NotHost(host string) bool {
	return host != "" &&
		rv.Scheme != "" &&
		rv.Host != "" &&
		rv.Host != host
}

// LFSVars configures Git LFS. Server is the lfsd base URL the Batch API
// is proxied to; empty disables LFS over HTTPS. Host and Token drive the
// raw LFS pointer redirect; an empty Host disables the redirect and
// pointers are served inline.
type LFSVars struct {
	Server string `yaml:"server"`
	Host   string `yaml:"host"`
	Token  string `yaml:"token"`
}

// Init loads and validates the YAML config file. IO errors die
// immediately; validation errors are returned.
func (c *Config) Init() error {
	filePath, err := filepath.Abs(arg.ConfigPath)
	if err != nil {
		die("Get config file Abs error: " + err.Error())
	}
	yamlFile, err := os.ReadFile(filePath)
	if err != nil {
		die("Read file error: " + err.Error())
	}
	if err := yaml.Unmarshal(yamlFile, &c); err != nil {
		die("Decode config file error: " + err.Error())
	}
	if c.App == nil {
		return errors.New("missing App from config file: " + arg.ConfigPath)
	}
	if c.Log == nil {
		return errors.New("missing Log from config file: " + arg.ConfigPath)
	}
	if len(c.App.Address) == 0 {
		return errors.New("missing App.Address from config file: " + arg.ConfigPath)
	}
	if len(c.App.AuthServer) == 0 {
		return errors.New("missing App.AuthServer from config file: " + arg.ConfigPath)
	}

	c.App.AuthServer, err = auth.ParseAuthServerFromEnv(c.App.AuthServer)
	if err != nil {
		return err
	}

	if len(c.App.InternalToken) == 0 {
		return errors.New("missing App.InternalToken from config file: " + arg.ConfigPath)
	}
	if len(c.App.BasicRealm) == 0 {
		c.App.BasicRealm = `Basic realm="gitgate"`
	}

	if c.Raw == nil {
		c.Raw = &RawVars{}
	}
	if c.Raw.Scheme != "" && c.Raw.Scheme != "http" && c.Raw.Scheme != "https" {
		return fmt.Errorf("invalid config raw.scheme: %s", c.Raw.Scheme)
	}

	if c.GRPC == nil {
		c.GRPC = &proxy.GRPCVars{Port: 9999, RawTimeout: 900}
	}

	if c.AuthCache == nil {
		c.AuthCache = &AuthCacheVars{Mode: ""}
	}

	c.GRPC.Timeout = time.Duration(c.GRPC.RawTimeout) * time.Second
	c.Log.PID = os.Expand(c.Log.PID, proxy.PathFilter)
	c.Log.Access = os.Expand(c.Log.Access, proxy.PathFilter)
	c.Log.Error = os.Expand(c.Log.Error, proxy.PathFilter)

	c.App.ReadTimeout = time.Duration(c.App.RawReadTimeout) * time.Second
	c.App.IdleTimeout = time.Duration(c.App.RawIdleTimeout) * time.Second
	c.App.WriteTimeout = time.Duration(c.App.RawWriteTimeout) * time.Second

	if c.LFS == nil {
		c.LFS = &LFSVars{}
	}

	fmt.Println("Use config file:", filePath)
	return nil
}
