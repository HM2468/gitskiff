# Build Instructions

pushguard is developed in go, and brings in libgit2 via static compilation

Via the `--tags` flag, two build modes are supported: `production` and `debug`. The `debug` mode outputs a large amount of debug information to the client; otherwise there is no difference.

# Base dependencies
|No.|Name|Version|
|:-:|:-|:-|
|1|go|1.18 or above|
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

2. Point gitaly.toml at that directory:

```toml
[hooks]
custom_hooks_dir = "/opt/gitskiff/git-hook"
```

Gitaly's hook manager executes the executables under
`<custom_hooks_dir>/<hook>.d/` at the pre-receive / update / post-receive
stages. Both paths go through them: pushes (SSH/HTTP) and web operations
(merge / online edit). The legacy `git config --global core.hookspath`
approach is deprecated; remove that global config manually when upgrading.
