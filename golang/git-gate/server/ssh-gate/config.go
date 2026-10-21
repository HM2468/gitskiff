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

// Config is the ssh-gate YAML configuration.
type Config struct {
	App      *AppVars        `yaml:"app"`
	HostKeys []string        `yaml:"host_keys"`
	Log      *proxy.LogVars  `yaml:"log"`
	GRPC     *proxy.GRPCVars `yaml:"grpc"`
	LFS      *LFSVars        `yaml:"lfs"`
}

// AppVars is the top-level `app` config section.
type AppVars struct {
	Logo           string        `yaml:"logo"` // brand name shown in the SSH banner
	Address        string        `yaml:"address"`
	User           string        `yaml:"user"` // the only SSH user allowed to run git commands
	AuthServer     string        `yaml:"auth_server"`
	InternalToken  string        `yaml:"internal_token"` // internal token for auth api
	StatusToken    string        `yaml:"status_token"`   // token for the `status` SSH command
	CheckIPEnabled bool          `yaml:"check_ip_enabled"`
	RawIdleTimeout int           `yaml:"idle_timeout"`
	RawMaxTimeout  int           `yaml:"deadline"`
	MaxTimeout     time.Duration `yaml:"-"`
	IdleTimeout    time.Duration `yaml:"-"`
}

// LFSVars configures Git LFS over SSH (git-lfs-transfer).
type LFSVars struct {
	// Internal base URL of lfsd; sessions are bridged to it over signed
	// HTTP Upgrade requests. Empty disables LFS over SSH.
	Server string `yaml:"server"`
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
	if len(c.App.InternalToken) == 0 {
		return errors.New("missing App.InternalToken from config file: " + arg.ConfigPath)
	}
	c.App.AuthServer, err = auth.ParseAuthServerFromEnv(c.App.AuthServer)
	if err != nil {
		return err
	}

	if c.LFS == nil {
		c.LFS = &LFSVars{}
	}
	if c.GRPC == nil {
		c.GRPC = &proxy.GRPCVars{Port: 9999, RawTimeout: 900}
	}

	c.GRPC.Timeout = time.Duration(c.GRPC.RawTimeout) * time.Second
	c.Log.PID = os.Expand(c.Log.PID, proxy.PathFilter)
	c.Log.Access = os.Expand(c.Log.Access, proxy.PathFilter)
	c.Log.Error = os.Expand(c.Log.Error, proxy.PathFilter)

	c.App.MaxTimeout = time.Duration(c.App.RawMaxTimeout) * time.Second
	c.App.IdleTimeout = time.Duration(c.App.RawIdleTimeout) * time.Second

	fmt.Println("Use config file:", filePath)
	return nil
}
