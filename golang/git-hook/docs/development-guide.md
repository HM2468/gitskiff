# 构建说明

pushguard使用go开发，通过静态编译的形式引入libgit2

通过--tags标识，支持两种编译模式`生产`和`debug`。`debug`模式会将大量debug信息输出到客户端，除此之外没有其他差别

# 基础依赖
|序号|名称|版本|
|:-:|:-|:-|
|1|go|1.18及以上|
|2|gcc|9及以上|
|3|make|~|
|4|cmake|~|
|5|pkg-config|~|

# 编译（生产模式）
```shell
# clone
git clone <REPO_URL>

# 切换目录
cd git-hook

# 编译
make
```
# 编译（debug模式）
```shell
# clone
git clone <REPO_URL>

# 切换目录
cd git-hook

# 编译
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
