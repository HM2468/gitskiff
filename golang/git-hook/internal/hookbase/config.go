package hookbase

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"

	"gopkg.in/yaml.v2"
	"pushguard/internal/log"
)

// Default log file paths, ${APPDIR} is expanded by ApplyLogDefaults.
const (
	DefaultAccessLog = "${APPDIR}/logs/hook-access.log"
	DefaultErrorLog  = "${APPDIR}/logs/hook-error.log"
)

// ErrMissingApp is returned when a hook config has no `app` section.
var ErrMissingApp = errors.New("missing required 'app' section in config file")

// Authorization must never inherit http.Client's zero (unlimited) timeout.
const MinAuthTimeout = time.Second

func ValidateAuthTimeout(timeout time.Duration) error {
	if timeout < MinAuthTimeout {
		return fmt.Errorf("app.auth_timeout must be at least %s; missing, zero and negative values are invalid", MinAuthTimeout)
	}
	return nil
}

// LogConfig is the shared `log` section of a hook config file.
type LogConfig struct {
	Access string `yaml:"access"`
	Error  string `yaml:"error"`
}

// ApplyLogDefaults fills empty access/error paths with the defaults and
// expands ${APPDIR}. A nil lc is tolerated.
func ApplyLogDefaults(lc *LogConfig) {
	if lc == nil {
		return
	}

	if len(lc.Access) == 0 {
		lc.Access = DefaultAccessLog
	}

	if len(lc.Error) == 0 {
		lc.Error = DefaultErrorLog
	}

	lc.Access = os.Expand(lc.Access, log.PathFilter)
	lc.Error = os.Expand(lc.Error, log.PathFilter)
}

// LoadYAML resolves configPath, reads the file and unmarshals it into out.
func LoadYAML(configPath string, out any) error {
	filePath, err := filepath.Abs(configPath)
	if err != nil {
		return fmt.Errorf("failed to resolve config file path: %s", err)
	}

	yamlFile, err := os.ReadFile(filePath)
	if err != nil {
		return fmt.Errorf("failed to read config file: %s", err)
	}

	if err := yaml.Unmarshal(yamlFile, out); err != nil {
		return fmt.Errorf("failed to parse config file: %s", err)
	}

	return nil
}
