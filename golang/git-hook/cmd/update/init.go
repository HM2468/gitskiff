package main

import (
	"path/filepath"

	"pushguard/internal/log"
)

// AGENT is the User-Agent presented to the auth server and the remote
// extend filter service. It is set by InitHook from the binary's version.
var AGENT = "update"

var CONFIG_PATH = filepath.Join(log.AppDir(), "config", "update.yml")

// InitHook loads the config file and opens the access/error logs.
// agent is the User-Agent string ("update <version>") of the binary.
func InitHook(agent string) (*Config, *log.Logger, error) {
	AGENT = agent

	config, err := ParseConfig(CONFIG_PATH)
	if err != nil {
		return nil, nil, err
	}

	logger := &log.Logger{}
	if err := logger.Init(config.Log.Access, config.Log.Error, "update"); err != nil {
		return nil, nil, err
	}

	return config, logger, nil
}
