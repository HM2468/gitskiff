package proxy

import (
	"time"

	"gitgate/internal/gate"
)

// LogVars is the shared log section of both servers' config.
type LogVars struct {
	Access  string `yaml:"access"` // Access log path
	Error   string `yaml:"error"`  // Error log path
	PID     string `yaml:"pid"`    // pid file path
	Format  string `yaml:"format"`
	MaxSize int    `yaml:"max_size"`
	MaxAge  int    `yaml:"max_age"`
}

// GRPCVars is the shared gitaly gRPC section of both servers' config.
type GRPCVars struct {
	Port       int           `yaml:"port"`
	Token      string        `yaml:"token"`
	Timeout    time.Duration `yaml:"-"`
	RawTimeout int           `yaml:"timeout"`
	RepoPrefix string        `yaml:"repo_prefix"`
}

// PathFilter expands "$APPDIR" in config path values to the directory
// of the running binary; unknown variables expand to "".
func PathFilter(key string) string {
	if key == "APPDIR" {
		return gate.AppDir()
	}
	return ""
}
