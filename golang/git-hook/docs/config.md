# Configuration Guide

pushguard uses yaml-format configuration files, located under the `config` directory

# pre-receive.yml
```yaml
app:
  auth_server: "http://localhost"
  # Authorization timeout
  auth_timeout: 10s
  # Authorization service token, must match GITSKIFF_INTERNAL_TOKEN ('gitskiff.internal_token' in Rails config/settings.yml)
  internal_token: "CHANGE_ME_GENERATE_A_RANDOM_SECRET"

log:
  # Access log file path
  access: "${APPDIR}/logs/hook-access.log"
  # Error log
  error: "${APPDIR}/logs/hook-error.log"
```

# update.yml
```yaml
app:
  auth_server: "http://localhost"
  # Authorization timeout
  auth_timeout: 10s
  # Authorization service token, must match GITSKIFF_INTERNAL_TOKEN ('gitskiff.internal_token' in Rails config/settings.yml)
  internal_token: "CHANGE_ME_GENERATE_A_RANDOM_SECRET"

log:
  # Access log file path
  access: "${APPDIR}/logs/hook-access.log"
  # Error log file path
  error: "${APPDIR}/logs/hook-error.log"
```

# post-receive.yml
```yaml
app:
  # Limit on the number of push events
  branch_limit: 100

log:
  # Access log file path
  access: "${APPDIR}/logs/hook-access.log"
  # Error log file path
  error: "${APPDIR}/logs/hook-error.log"

# sidekiq redis related config
sidekiq_redis:
  # Redis mode, currently supports single-node mode (normal) and sentinel mode (sentinel)
  mode: "normal"
  # master_name, only effective in sentinel mode
  master_name: "master_name"
  # Redis address, ip + : + port, only effective in single-node mode
  address: "127.0.0.1:6379"
  # List of redis addresses, only effective in sentinel mode
  addresses: ["127.0.0.1:6379"]
  # Redis database, defaults to 0
  db: 0
  # Redis password
  password: ""
```

# Additional notes
1. The `app.internal_token` used in `pre-receive` and `update` must match `GITSKIFF_INTERNAL_TOKEN` (`gitskiff.internal_token` in Rails `config/settings.yml`)

2. All hooks emit logs; since a unified log format is used and each log entry includes the hook name, the access and error logs of all hooks can each be written to the same shared file
