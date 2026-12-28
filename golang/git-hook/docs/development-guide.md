# Build Instructions

pushguard is developed in go, and brings in libgit2 via static compilation

`make` builds with `static,system_libgit2`. `make debug` adds the case-sensitive
`DEBUG` tag for verbose client output. There are no `production` or `debug` Go tags.

# Base dependencies
|No.|Name|Version|
|:-:|:-|:-|
|1|go|1.26.11 or above (the `go` directive of go.mod)|
|2|gcc|9 or above|
|3|make|~|
|4|cmake|~|
|5|pkg-config|~|

# Build (production mode)
```shell
# clone
git clone <REPO_URL>

# switch directory
cd git-hook

# build
make
```
# Build (debug mode)
```shell
# clone
git clone <REPO_URL>

# switch directory
cd git-hook

# build
make debug
```

# Enabling the hooks

The hooks are wired in through gitaly's custom hooks mechanism (the global
gitconfig `core.hooksPath` approach is no longer used).

1. Install and generate the `<hook>.d/` directory layout:

```shell
make install PREFIX=/opt/gitskiff/git-hook
# Layout:
# /opt/gitskiff/git-hook/
#   pre-receive.d/pre-receive   -> ../bin/pre-receive
#   update.d/update             -> ../bin/update
#   post-receive.d/post-receive -> ../bin/post-receive
#   bin/  config/  logs/
```

2. Generate the required runtime configuration. `make install` installs binaries,
symlinks and example files only; it deliberately does not activate placeholder
credentials or overwrite an existing deployment's configuration:

```shell
cd /opt/gitskiff/git-hook
cp -n config/pre-receive.yml.example config/pre-receive.yml
cp -n config/update.yml.example config/update.yml
${EDITOR:-vi} config/pre-receive.yml config/update.yml
```

Set `app.auth_server` to the reachable Rails base URL, and `app.internal_token`
to the same secret used by Rails and Gitaly's signed internal API. Keep
`app.auth_timeout: 10s` (at least `1s`), and make `logs/` writable by the Gitaly
user. Store the generated files with permissions appropriate for secrets.
No post-receive YAML is needed. The custom hooks call
`/api/v1/internal/authorize/hook` and `/api/v1/internal/authorize/hkupdate`;
Gitaly itself calls `/allowed`, `/pre_receive` and `/post_receive` under
`/api/v1/internal`.

For the repository's isolated integration stack, build all hooks first, then
run from the gitskiff repository root with the test token already exported:

```shell
bin/render-integration-hooks tmp/integration-hooks http://127.0.0.1:9999
```

That renderer generates actual YAML for the test callback endpoint; it is not
a production installer. For a natively built hook tree `bin/render-dev-configs`
renders the development configuration; `bin/dev` runs the hooks from the gitaly
image, whose entrypoint renders `docker/gitaly/hooks/*.yml.tmpl` (a hook change
therefore needs `bin/dev-go build gitaly`).

3. Point gitaly.toml at that directory:

```toml
[hooks]
custom_hooks_dir = "/opt/gitskiff/git-hook"
```

Gitaly's hook manager executes the executables under
`<custom_hooks_dir>/<hook>.d/` at the pre-receive / update / post-receive
stages. Both paths go through them: pushes (SSH/HTTP) and web operations
(merge / online edit). The legacy `git config --global core.hookspath`
approach is deprecated; remove that global config manually when upgrading.

Deploy Rails/schema/workers and matching Gitaly/gitaly-hooks together with the
custom hooks. Follow [push event delivery](../../../docs/git/post_receive.md) for
queue transition and recovery. Restart Gitaly and workers after deployment.
