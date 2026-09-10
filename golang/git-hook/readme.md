# Git Hook (pushguard)

Git 服务端钩子,为 Gitskiff 代码托管平台提供推送校验与推送事件分发能力。

**构建要求**: Go 1.26+(与 `golang/` 下其他项目统一);首次 `make build` 会从源码静态编译 libgit2(需要 cmake/gcc/pkg-config)。

三个钩子由 git 服务端(receive-pack/update)在推送过程中调用,通过环境变量(`GL_ID`/`GL_PWN`/`APP_SESSION`/`GIT_QUARANTINE_PATH`/`ENABLE_PUSH_CHECKS`)获取推送上下文,通过 HTTP 调用鉴权服务获取仓库策略。

## pre-receive

推送总入口,refs 级权限校验 + 推送内容大文件检测。

### 客户端输出
- 打印欢迎信息(品牌 Logo 来自配置 `app.logo`,默认 `GITSKIFF`)
> `Powered by GITSKIFF [#{VERSION}]`
- 打印推送追踪标识
> `Push trace ID #{APP_SESSION}`

### 权限校验
- 调用鉴权服务 `POST /api/v3/internal/authorize/hook`,请求携带:推送的全部分支/标签、新建/删除分类、用户 ID/key ID、app_session
- **保护分支**:仅允许管理员推送
- **只读分支**:不允许任何人推送
- 鉴权失败 → 整个推送拒绝

### 大文件检测
仅当存在隔离目录(`GIT_QUARANTINE_PATH`,非隔离推送无新对象,直接跳过)时执行,配额来自鉴权响应:
> 1. `file_limitsize`:namespace 配额中的单文件限制
> 2. `uflimit`:仓库推送规则设置中的"限制单文件大小"(优先级更高)

检测方式:
- **松散对象**:遍历 `objects/` 隔离目录,逐文件比对大小(按磁盘块计算,512B 对齐)
- **打包对象**:解析推送 pack 的 `.idx` 索引(v1/v2 均支持,自动识别 sha1/sha256 对象格式),通过对象偏移量差值计算每个对象大小;大偏移走 64 位扩展表
- 任一对象超限 → 拒绝推送,输出对象 sha 与实际/限额大小
- **预警**(不拒绝):超过单文件限制 50% 的对象,推送结束后汇总输出文件列表及 `git rev-list --objects --all | grep <oid>` 定位命令

## update

逐 ref 二次校验(refs 内容级检查),在 pre-receive 通过后由每个 ref 触发。

### 总开关
- 环境变量 `ENABLE_PUSH_CHECKS` 未启用时,跳过 update 钩子的全部检查(兼容旧版 git 服务端流程)

### 鉴权
- 调用 `POST /api/v3/internal/authorize/hkupdate` 获取该仓库的推送策略(只读目录、提交信息正则、邮箱规则、作者名)

### 提交级检查(`filterEmailAndMessage`)
对新推送范围内的每个 commit 依次校验(新分支以 HEAD 的 merge-base 为起点;失败任一项即拒绝):
> 1. **提交信息正则**:提交信息必须匹配推送规则配置的正则(`cmrule`)
> 2. **邮箱一致性**:开启 `accheck` 后,commit 的 author 与 committer 邮箱必须相同
> 3. **作者名匹配**:配置 `expect_author_name` 后,commit 的 author 名必须与其一致(合规场景,防止匿名署名)

### 只读路径检查(`filterReadonlyDirs`)
- 仅企业可用,只检查分支 refs
- 遍历 commit 文件树,命中只读目录/文件(`dirs`)即拒绝
- 分支更新走新旧树 diff(仅检查变更文件);分支新建/删除走单 commit 全量文件树

## post-receive

推送成功后的事件分发,不做拒绝判断。

### 推送事件投递
- 连接 sidekiq redis(单点 normal / 哨兵 sentinel 模式,来自 `sidekiq_redis` 配置)
- 遍历推送 refs(仅分支/标签,oldrev == newrev 的跳过),为每个 ref 生成 ActiveJob 包装的 `Git::PostReceiveJob` 任务消息,`RPUSH` 到 `queue:post_receive` 队列(Sidekiq 8,无 redis namespace),供主站 sidekiq 消费
- 事件 payload:仓库路径、oldrev/newrev、refname、用户标识(GL_ID),附加 `app_session`(键名须与 Rails PostReceiveJob 的去重锁读取一致)、`force_push`、`storage_name`
- **强推检测**:`newrev` 不是 `oldrev` 的后代(git DescendantOf)即判定为强制推送,事件中带 `force_push` 标志
- 主站消费事件后:生成推送动态、更新贡献度、更新/关闭关联 PR

### 推送数量限制
- `app.branch_limit`:单次推送最多处理的 ref 数量(默认配置 50),超出截断,防止事件风暴

## 横切机制(所有钩子共享)

- **统一骨架**(`internal/hookbase`):`-v/--version`、`-h/--help` 参数处理,启动横幅,统一配置加载(yaml + `${APPDIR}` 路径展开),统一 run 包装(defer 写 access/error 日志,记录 GLID、仓库路径、app_session、退出码、耗时)
- **日志**:access/error 双日志,统一格式带钩子名,可共用同一文件;路径默认 `${APPDIR}/logs/hook-access.log`、`hook-error.log`
- **版本注入**:make 构建时通过 ldflags 注入 VERSION/BUILDTIME/BUILDCOMMIT/GOVERSION,`-v` 可查;`AGENT`(如 `update 1.1.23`)用作对鉴权服务的 User-Agent
- **目录布局**:二进制位于 `<prefix>/bin`,配置位于 `<prefix>/config/<hook>.yml`(从 `.example` 生成),APPDIR 由可执行文件位置推导

## 开发&部署
- [构建说明](./docs/development-guide.md)
- [配置说明](./docs/config.md)

## 技术细节
- **[超时处理的陷阱](./docs/timeout.md)**
- 解析 pack idx 以检测推送中的大文件

## 技术栈
- Go + [git2go](https://github.com/libgit2/git2go)(libgit2 v1.3.0 静态编译)
- 依赖鉴权服务(`/api/v3/internal/*`)与 sidekiq redis

## 参考链接
- [Customizing Git - Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks)
- [如何退出协程 goroutine (超时场景)](https://geektutu.com/post/hpg-timeout-goroutine.html)
