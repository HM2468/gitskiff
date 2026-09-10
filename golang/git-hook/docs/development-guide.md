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

# 启用钩子

钩子通过 gitaly 的 custom hooks 机制接入(不再使用全局 gitconfig 的 `core.hooksPath`)。

1. 安装并生成 `<hook>.d/` 目录布局:

```shell
make install PREFIX=/opt/gitskiff/git-hook
# 布局:
# /opt/gitskiff/git-hook/
#   pre-receive.d/pre-receive   -> ../bin/pre-receive
#   update.d/update             -> ../bin/update
#   post-receive.d/post-receive -> ../bin/post-receive
#   bin/  config/  logs/
```

2. 在 gitaly.toml 中指向该目录:

```toml
[hooks]
custom_hooks_dir = "/opt/gitskiff/git-hook"
```

gitaly 的 hook manager 会在 pre-receive / update / post-receive 阶段执行
`<custom_hooks_dir>/<hook>.d/` 下的可执行文件,推送(SSH/HTTP)与 web 操作
(merge / 在线编辑)两条链路都会经过。历史的
`git config --global core.hookspath` 方式已废弃,升级时需手动移除该全局配置。
