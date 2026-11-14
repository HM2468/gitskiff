package main

import (
	"time"

	"pushguard/internal/hookbase"
)

type Config struct {
	App *AppVars            `yaml:"app"`
	Log *hookbase.LogConfig `yaml:"log"`
}

type AppVars struct {
	Logo          string        `yaml:"logo"`
	AuthServer    string        `yaml:"auth_server"`
	AuthTimeout   time.Duration `yaml:"auth_timeout"`
	InternalToken string        `yaml:"internal_token"`
}

func NewConfig() *Config {
	return &Config{}
}

func (c *Config) Init() error {
	if err := hookbase.LoadYAML(CONFIG_PATH, c); err != nil {
		return err
	}

	if c.App == nil {
		return hookbase.ErrMissingApp
	}
	if err := hookbase.ValidateAuthTimeout(c.App.AuthTimeout); err != nil {
		return err
	}

	if len(c.App.Logo) == 0 {
		c.App.Logo = "GITSKIFF"
	}

	if c.Log == nil {
		c.Log = &hookbase.LogConfig{}
	}
	hookbase.ApplyLogDefaults(c.Log)

	return nil
}
