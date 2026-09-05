# CLAUDE.md

Git 服务端钩子(Git Hook,项目名 pushguard),为 Gitskiff 代码托管平台提供推送校验与推送事件分发。

## 构建与验证

```shell
# 完整构建(会先从 github 拉取并静态编译 libgit2 v1.3.0,需要 cmake/gcc/pkg-config)
make

# debug 构建(向客户端输出大量调试信息)
make debug

# 网络受限时可用镜像:
make libgit2 LIBGIT2_REPO_URL=https://ghproxy.net/https://github.com/libgit2/libgit2.git

# 仅做编译检查(需先具备 libgit2,PKG_CONFIG_PATH 指向其 pkgconfig)
export PKG_CONFIG_PATH=$(pwd)/_build/deps/libgit2/install./op/lib/pkgconfig
GOPROXY=https://goproxy.cn,direct go build -tags "static,system_libgit2" ./...
GOPROXY=https://goproxy.cn,direct go vet -tags "static,system_libgit2" ./...
```

- 模块名为本地路径 `pushguard`(无域名),import 直接写 `pushguard/internal/...`
- git2go(v33, cgo)必须带 `-tags "static,system_libgit2"` 编译;产物在 `_build/bin/`
- macOS 兼容性已由 Makefile 自动处理:Darwin 下 libgit2 改用系统 zlib(内置 zlib 与新 clang/macOS SDK 不兼容)并跳过 GNU build-id 二次注入(Apple 链接器 `-B` 限 16 位);Linux 生产构建仍用内置 zlib 全静态链接

## 架构

```
cmd/<hook>/          # 三个 git 钩子,入口+业务逻辑同目录:pre-receive / update / post-receive
internal/
  hookbase/          # 共享骨架:-v/-h 参数、横幅、yaml 配置加载、${APPDIR} 展开、统一 run 日志包装
  hookcontext/       # 从环境变量(GL_ID/GL_PWN/APP_SESSION/存储名/隔离区路径等)和 stdin 构建 hook 上下文
  auth/              # 调用鉴权服务(/api/v3/internal/*),解析推送策略
  debug/             # build tag(DEBUG)门控的诊断输出,含 ANSI 颜色
  log/               # 统一格式 access/error 日志、AppDir()(安装目录推导与 ${APPDIR} 展开)
config/              # 各钩子的 yaml 配置示例,安装后从 .example 生成
```

## 关键约定

- **运行时环境变量**:钩子由 git 服务端(receive-pack)以 `key-<id>`/`user-<id>`(GL_ID)、GL_PWN、APP_SESSION、ENABLE_PUSH_CHECKS 等环境变量驱动,测试时需手动注入。存储名读 `APP_STORAGE_NAME`(gitaly 注入,回退旧名 `GIT_STORAGE_NAME`);隔离区定位优先 `GIT_OBJECT_DIRECTORY`(gitaly 布局,绝对路径),回退 `GIT_QUARANTINE_PATH`(git 原生 quarantine,位于 `<repo>/objects/<dir>`)
- **APPDIR 机制**:配置与日志路径通过 `${APPDIR}` 展开,`utils.AppDir()` 取可执行文件所在目录(在 bin/ 下则取其上级),容器部署时保持 `<prefix>/bin` + `<prefix>/config` 布局
- **协议字段是跨系统契约**:鉴权请求/响应 JSON 字段、sidekiq 事件 payload 字段改名会影响服务端,需与服务端同步

## 已移除的特性(不要再引入)

