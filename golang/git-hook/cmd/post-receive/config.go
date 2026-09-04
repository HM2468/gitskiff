package main

import (
	"errors"

	"path/filepath"
	"pushguard/internal/hookbase"

	"pushguard/internal/log"
)

var CONFIG_PATH = filepath.Join(log.AppDir(), "config", "post-receive.yml")

type ConfigVars struct {
	App          *AppVars            `yaml:"app"`
	Log          *hookbase.LogConfig `yaml:"log"`
	SidekiqRedis *SidekiqRedisVars   `yaml:"sidekiq_redis"`
}

type AppVars struct {
	BranchLimit int `yaml:"branch_limit"`
}

type RedisMode string

const (
	ModeNormal   RedisMode = "normal"
	ModeSentinel RedisMode = "sentinel"
)

// mode: normal, sentinel, cluster
type SidekiqRedisVars struct {
	Mode       RedisMode `yaml:"mode"`
	MasterName string    `yaml:"master_name"`
	Address    string    `yaml:"address"`
	Addresses  []string  `yaml:"addresses"`
	DB         int       `yaml:"db"`
	Password   string    `yaml:"password"`
}

func NewConfig() *ConfigVars {
	return &ConfigVars{}
}

func (c *ConfigVars) Init() error {
	if err := hookbase.LoadYAML(CONFIG_PATH, c); err != nil {
		return err
	}

	if c.App == nil {
		return hookbase.ErrMissingApp
	}

	if c.SidekiqRedis == nil {
		return errors.New("missing required sidekiq_redis section in config file")
	}

	if len(c.SidekiqRedis.Mode) == 0 {
		c.SidekiqRedis.Mode = ModeNormal
	}

	switch c.SidekiqRedis.Mode {
	case ModeNormal:
		if len(c.SidekiqRedis.Address) == 0 {
			return errors.New("sidekiq_redis.address is required in normal mode")
		}
	case ModeSentinel:
		if len(c.SidekiqRedis.Addresses) == 0 {
			return errors.New("sidekiq_redis.addresses is required in sentinel mode")
		}
		if len(c.SidekiqRedis.MasterName) == 0 {
			return errors.New("sidekiq_redis.master_name is required in sentinel mode")
		}
	default:
		return errors.New("unsupported sidekiq_redis.mode, only normal and sentinel are allowed")
	}

	if c.Log == nil {
		c.Log = &hookbase.LogConfig{}
	}
	hookbase.ApplyLogDefaults(c.Log)

	return nil
}
