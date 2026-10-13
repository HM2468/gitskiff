# GitGate

GitGate 是一个 **Git 接入网关**：位于 git 客户端与 Git 存储后端（Gitaly）之间，负责协议接入、权限校验和流量转发的中间层。

```mermaid
flowchart LR
    C[git 客户端] -- "HTTP smart protocol" --> H[http-gate]
    C -- "SSH" --> S[ssh-gate]
    H -- 授权/路由 --> A[(Auth Server)]
    S -- 授权/路由 --> A
    H -- "gRPC（git 数据流）" --> G[(Gitaly<br/>git 存储服务)]
    S -- "gRPC（git 数据流）" --> G
    H -. 可选缓存 .-> R[(Redis)]
```

项目参考 gitlab-shell 实现，面向**私有化部署**：模块名 `gitgate`，纯本地模块，不依赖任何远程仓库。

## 功能

- **http-gate**：HTTP Git smart protocol 代理
  - clone / fetch（`git-upload-pack`）、push（`git-receive-pack`）
  - ref 广告（`/info/refs`）、归档下载（`/repository/archive/...`，Basic 认证）
  - 原始文件下载（`/raw/...`），支持 ETag/304、公开仓库独立域名重定向、LFS 指针签名重定向
- **ssh-gate**：SSH Git 代理
  - `git-upload-pack` / `git-receive-pack` / `git-upload-archive`
  - `git-lfs-authenticate`（LFS 令牌签发）
  - SSH 公钥认证（对接 auth server 的 authorized_keys 查询）
- **鉴权与路由**：每个请求先经 auth server 授权，返回存储节点与仓库路径，再转发到对应 Gitaly；支持可选的 Redis 鉴权结果缓存
- **安全**：对返回给客户端的错误消息做脱敏（屏蔽仓库绝对路径与后端 IP）；hidden refs 控制内部引用可见性；非快进推送可按仓库禁用

## 构建

依赖 Go 1.21+。

```bash
# 构建全部（产物在 _build/bin/ 下）
make

# 单独构建
make build-http     # → _build/bin/http-gate
make build-ssh      # → _build/bin/ssh-gate

# 运行测试
make test

# 安装到 /opt/gitgate（可用 PREFIX= 覆盖）
make install PREFIX=/usr/local
```

`CGO_ENABLED=0` 默认开启，Linux 下产出全静态二进制。

## 配置

两个服务均使用 YAML 配置，模板见 [`config/`](config/)：

- `http-gate.yml.example`
- `ssh-gate.yml.example`

默认从二进制所在目录的 `config/` 下读取，可用 `-c` 指定路径。配置中的 `$APPDIR` 会展开为二进制所在目录。

关键配置项：

| 配置 | 说明 |
|------|------|
| `app.address` | 监听地址（必填；模板示例 http-gate 为 `0.0.0.0:8806`，ssh-gate 为 `0.0.0.0:22`） |
| `app.auth_server` | 鉴权服务地址（必填） |
| `app.internal_token` | 调用鉴权服务内部 API 的令牌 |
| `grpc.port` | Gitaly gRPC port; gRPC auth signs with `app.internal_token` (= gitaly `[auth] token`) |
| `auth_cache.mode` | Redis 鉴权缓存：`""`（关闭）/ `normal` / `sentinel` / `cluster` |
| `host_keys` | ssh-gate 的主机密钥列表 |

## 运行

```bash
./http-gate -c /path/to/http-gate.yml
./ssh-gate  -c /path/to/ssh-gate.yml

# 常用参数
#   -d | --daemon   后台运行
#   -s stop         停止（经 pid 文件发 SIGTERM）
#   -s restart      平滑重启（SIGUSR1）
#   --stdlog        日志输出到 stdout（daemon 模式下无效）
```

## 上游依赖

| 依赖 | 用途 |
|------|------|
| [Gitaly](https://gitlab.com/gitlab-org/gitaly) | Git 存储后端（gRPC），git 数据的实际读写方 |
| Auth Server | 你自己的鉴权服务：授权 git 操作、解析公钥、签发 LFS 令牌（内部 API 约定见 [CLAUDE.md](CLAUDE.md)） |

`internal/gitaly/` 下的客户端代码（含 protobuf 生成文件与 praefect 用的 backchannel 多路复用）来自 Gitaly，作为 vendored 代码**不做修改**。

## 目录结构

```
gitgate/
├── server/
│   ├── http-gate/        # HTTP Git 代理（routes.go 路由层 / gitaly.go 转发层 / raw.go / archive.go）
│   └── ssh-gate/         # SSH Git 代理（session.go 会话分发 / gitaly.go 转发层）
├── internal/
│   ├── gate/             # 基础工具（字符串拼接、路径处理、会话 ID）
│   ├── proxy/            # 两服务共享代码（流拷贝、hidden-refs 配置、gRPC 地址、公共配置类型）
│   ├── auth/             # 鉴权服务客户端（HTTP/SSH 解码、授权、Redis 缓存、错误脱敏）
│   ├── logging/          # 访问/错误日志
│   ├── cli/              # 命令行参数解析
│   ├── appctl/           # 进程生命周期（PID 文件、graceful shutdown、守护化）
│   └── gitaly/           # Gitaly gRPC 客户端（vendored，勿改）
└── config/               # 配置模板
```
