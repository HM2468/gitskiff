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

# post-receive

No configuration is required. The compatibility executable drains stdin;
Gitaly delivers push events to Rails over the signed internal HTTP API.
The old branch_limit and sidekiq_redis settings are no longer used.

# Additional notes
1. The `app.internal_token` used in `pre-receive` and `update` must match `GITSKIFF_INTERNAL_TOKEN` (`gitskiff.internal_token` in Rails `config/settings.yml`)

2. The validation hooks emit logs; since a unified log format is used and each log entry includes the hook name, the access and error logs of all hooks can each be written to the same shared file
