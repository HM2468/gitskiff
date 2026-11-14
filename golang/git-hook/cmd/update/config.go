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
	AuthServer    string        `yaml:"auth_server"`
	AuthTimeout   time.Duration `yaml:"auth_timeout"`
	InternalToken string        `yaml:"internal_token"`
}

func ParseConfig(configPath string) (*Config, error) {
	c := Config{}
	if err := hookbase.LoadYAML(configPath, &c); err != nil {
		return nil, err
	}

	if c.App == nil {
		return nil, hookbase.ErrMissingApp
	}
	if err := hookbase.ValidateAuthTimeout(c.App.AuthTimeout); err != nil {
		return nil, err
	}

	if c.Log == nil {
		c.Log = &hookbase.LogConfig{}
	}
	hookbase.ApplyLogDefaults(c.Log)

	return &c, nil
}
