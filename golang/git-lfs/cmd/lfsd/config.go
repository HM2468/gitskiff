package main

import (
	"os"
	"strings"

	"github.com/cockroachdb/errors"
	goredis "github.com/redis/go-redis/v9"
	"gopkg.in/ini.v1"

	commonredis "gitskiff.dev/common/redis"
	"gitskiff.dev/lfsd/internal/database"
	"gitskiff.dev/lfsd/internal/embed"
	"gitskiff.dev/lfsd/internal/forge"
	"gitskiff.dev/lfsd/internal/storage"
)

type Config struct {
	Server   ServerConfig
	Database database.Config
	Auth     AuthConfig
	Redis    commonredis.Config
	Storage  storage.Backend
	Log      LogConfig
}

type ServerConfig struct {
	ListenAddress string `ini:"LISTEN_ADDRESS"`
	ExternalURL   string `ini:"EXTERNAL_URL"`
	MaxObjectSize int64  `ini:"MAX_OBJECT_SIZE"`
}

type AuthConfig struct {
	Provider      forge.Provider
	InternalToken string
}

type LogConfig struct {
	Level string `ini:"LEVEL"`
}

func loadConfig(customPath string) (*Config, error) {
	f, err := ini.Load(embed.Config)
	if err != nil {
		return nil, errors.Wrap(err, "load embedded config")
	}
	if customPath != "" {
		if err := f.Append(customPath); err != nil {
			return nil, errors.Wrapf(err, "load custom config %q", customPath)
		}
	}
	f.ValueMapper = os.ExpandEnv

	var c Config

	if err := f.Section("server").MapTo(&c.Server); err != nil {
		return nil, errors.Wrap(err, `map [server] config`)
	}
	if err := f.Section("database").MapTo(&c.Database); err != nil {
		return nil, errors.Wrap(err, `map [database] config`)
	}
	if err := f.Section("log").MapTo(&c.Log); err != nil {
		return nil, errors.Wrap(err, `map [log] config`)
	}

	var fc forge.Config
	if err := f.Section("auth").MapTo(&fc); err != nil {
		return nil, errors.Wrap(err, `map [auth] config`)
	}
	if fc.AuthServer == "" {
		return nil, errors.New(`[auth] is missing required key "AUTH_SERVER"`)
	}
	if fc.InternalToken == "" {
		return nil, errors.New(`[auth] is missing required key "INTERNAL_TOKEN"`)
	}
	allowlist, err := forge.NewRepoAllowlist(fc.RepoAllowlist)
	if err != nil {
		return nil, errors.Wrap(err, "[auth] REPO_ALLOWLIST")
	}
	c.Auth.Provider = forge.NewGitskiffProvider(fc.AuthServer, fc.InternalToken, allowlist)
	c.Auth.InternalToken = fc.InternalToken

	redisURL := f.Section("redis").Key("URL").String()
	if redisURL == "" {
		return nil, errors.New(`[redis] is missing required key "URL"`)
	}
	redisOpts, err := goredis.ParseURL(redisURL)
	if err != nil {
		return nil, errors.Wrap(err, "[redis] URL")
	}
	c.Redis = commonredis.Config{
		Mode:    commonredis.ModeNormal,
		Address: redisOpts.Addr,
		DB:      redisOpts.DB,
		Password: redisOpts.Password,
	}

	s := f.Section("storage")
	scheme := s.Key("SCHEME").String()
	if err := validateStorageScheme(scheme); err != nil {
		return nil, errors.Wrap(err, "[storage]")
	}
	switch t := storage.Type(s.Key("TYPE").String()); t {
	case storage.TypeFilesystem:
		b, err := storage.NewFilesystemBackend(s.Key("ROOT").String(), scheme, s.Key("TEMP_DIR").String())
		if err != nil {
			return nil, errors.Wrap(err, "init storage")
		}
		c.Storage = b
	case storage.TypeS3Presign:
		b, err := storage.NewS3PresignBackend(
			scheme,
			s.Key("BUCKET").String(),
			s.Key("ACCESS_KEY_ID").String(),
			s.Key("SECRET_ACCESS_KEY").String(),
			s.Key("ENDPOINT").String(),
			s.Key("REGION").String(),
			s.Key("PATH_STYLE").MustBool(true),
		)
		if err != nil {
			return nil, errors.Wrap(err, "init storage")
		}
		c.Storage = b
	case "":
		return nil, errors.New(`[storage] is missing required key "TYPE"`)
	default:
		return nil, errors.Newf(`[storage] has unknown TYPE %q`, t)
	}

	return &c, nil
}

func validateStorageScheme(scheme string) error {
	if scheme == "" {
		return errors.New("SCHEME is required")
	}
	if !strings.HasSuffix(scheme, "://") {
		return errors.Newf("SCHEME %q must end with %q", scheme, "://")
	}
	return nil
}
