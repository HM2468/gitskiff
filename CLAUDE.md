# Gitskiff 项目文档

## 项目概述

Gitskiff 是一个基于 GitLab 早期开源版本深度定制的 Git 托管平台。提供代码仓库管理、Ticket 跟踪、Pull Request、团队管理等 DevOps 功能。

**版本**: 5.3.3
**当前分支**: rails8（主分支: main）

---

## 技术栈

| 类别 | 技术 |
|------|------|
| 语言 | Ruby **4.0.2**（RVM） |
| 框架 | Rails **8.1.3** |
| 数据库 | PostgreSQL 14 |
| 缓存/队列 | Redis + Sidekiq |
| Git 后端 | Gitaly（本地 vendor/gems/gitaly） |
| 认证 | Devise + Doorkeeper（OAuth2） |
| API 序列化 | Alba 3.x（新接口） |
| 前端 | Rails Views + Turbo + Stimulus（重写中） |

---

## 运行环境（重要）

- Ruby **4.0.2** via RVM
- Gem 路径: `~/.rvm/gems/ruby-4.0.2/gems/`

---

## 目录结构

```
app/
  contexts/     # 业务上下文对象
  controllers/  # Rails 控制器（仅 application_controller.rb，前端已删除）
  finders/      # 查询对象
  mailers/      # 邮件
  models/       # AR 模型（~212个文件，含 Project/ProjectComponent 等）
  policies/     # Pundit 权限策略
  serializers/  # 序列化器
  services/     # 服务对象（~67个）
  workers/      # Sidekiq workers（~67个）
  views/        # HTML 模板（前端实现中）
  javascript/   # Importmap JS 入口（app/javascript/application.js）
config/
  initializers/ # 初始化文件
  routes/       # 拆分路由（admin_routes.rb）
  routes.rb     # 主路由
  settings.yml    # 主配置（host、邮件、各服务地址等，敏感值通过 ENV 注入）
db/
  schema.rb              # 主 schema（187张表，版本: 2026_04_12_000000）
  migrate/               # 当前迁移文件（8个，含近期升级迁移）
scripts/
  test_v2_api.sh         # V2 API 测试脚本
  fix_entity_load_order.rb
  gen_entity_load_order.rb
docker/
  compose.yml            # Docker Compose：启动所有服务（production mode）
  Dockerfile.rails       # Rails 镜像（含 assets:precompile）
  Dockerfile.golang      # Go 工具构建镜像（gitaly/pilot/hook）
  rails/                 # Rails 容器配置覆盖文件（production.rb、puma.rb、entrypoint.sh 等）
  nginx/                 # Nginx 网关配置（反代 Rails、静态资源、SSH stream）
  golang/                # Go 二进制及配置（gitaly、pilot、hook）
  postgres/              # PostgreSQL 初始化脚本
  gitignore/             # gitignore 模板库（挂载给 Gitaly 使用）
  readme.md              # Docker 操作手册（构建、启动、assets 刷新等）
```

---

## 数据库配置

```yaml
# config/database.yml
development:
  adapter: postgresql
  database: gitskiff_dev
  username: postgres
  password: postgres
  host: 127.0.0.1
  port: 5432

production:
  adapter: postgresql
  database: gitskiff_prod
  username: postgres
  host: 127.0.0.1
  port: 5432
```

Schema 版本: `ActiveRecord::Schema[8.1].define(version: 2026_04_12_000000)`，187张表。

---

## API 结构

| 命名空间 | 说明 |
|---------|------|
| `/api/v2/*` | 当前 API（Rails controller，Alba 序列化） |
| `/internal/v1/*` | Gitaly 内部 API |

> **所有 Grape API 已废弃**：旧版 Grape API（v2/v3/v4/v5/teams，`app/api/` 目录）及 grape gem 已彻底移除。旧实现存档于 `doc/api-old/`，仅供业务逻辑参考，**不可直接运行**。

### 当前 API 实现（app/controllers/api/）
- 基类：`Api::BaseController < ActionController::API`，含 JWT/token/OAuth2 认证、Pundit、分页
- 控制器：`app/controllers/api/v2/`（如 `UsersController`、`ReposController`）
- 序列化器：`app/serializers/`，使用 Alba 3.x（`include Alba::Resource`）
- Alba 3 能自动识别 AR relation/Array 为集合，**不需要 `.to_a`**
- **块参数规则**：`attribute(:x) { |o| o.x }` 或简单属性用 `attributes :x`

### V2 API 端点（app/controllers/api/v2/）
- `GET /api/v2/user` — 当前用户信息
- `GET /api/v2/user/teams` — 用户所属企业列表（分页）
- `GET /api/v2/user/repos` — 用户仓库列表（支持 type/visibility/affiliation 过滤）
- `GET /api/v2/user/tickets` — 用户 Ticket 列表（含状态计数）
- `GET /api/v2/user/pull_requests` — 用户 PR 列表（含状态计数）
- `GET /api/v2/user/events` — 用户活动事件

---

## 已完成的升级工作

1. **Ruby 2.7.8 → 4.0.2，Rails 5.2 → 8.1.3**
3. **GraphQL 删除**
4. **表数量精简**：307张 → 187张（删除了大量废弃表）
5. **Observer 模式移除**：22个 Observer 已迁移到 model 内联 callbacks，rails-observers gem 已删除
6. **ar-octopus 读写分离移除**：无 `.using(:slave)` 调用
7. **second_level_cache 移除**
8. **MySQL 语法迁移**：已从 MySQL 5.7 完全切换到 PostgreSQL 14
9. **Locale/Timezone**：`zh-CN`，时区 `Beijing`（原为 `ru`/`Moscow`）
10. **全局概念重命名**（均通过 `scripts/rename_*.py` 全量替换，含文件名/目录名/代码内容）：
    - `enterprise` → `team`（企业 → 团队）：`Enterprise`/`enterprises` 表、模型、路由全部重命名
    - `project` → `repo`（项目 → 仓库）：原 GitLab `project` 概念统一改为 `repo`，`repository`/`Repository` **不受影响**（Gitaly 层对象）
    - `issue` → `ticket`（议题 → 工单）：`issues`/`label_issues` 等表重命名

---

## 本地开发启动

```bash
# 安装依赖
bundle install

# 数据库
rails db:create
rails db:schema:load

# 启动服务
rails s

# 后台队列（另开终端）
RAILS_ENV=development rake sidekiq:start
```

---

## 关键配置文件

| 文件 | 用途 |
|------|------|
| `config/settings.yml` | 主业务配置（host、邮件、Gitaly 等，敏感值读自 `.env`） |
| `.env.example` | 环境变量模板，复制为 `.env` 后填写本地值 |
| `config/access_secret_key.yml` | API 鉴权密钥 |
| `config/redis.sidekiq.yml` | Redis 连接 |
| `config/secrets.yml` | Rails secret_key_base |

---

## 编码规范

1. **代码注释必须用英文**：所有代码注释（Ruby `#`、JS `//`、ERB `<%#` 等）一律写英文，不得出现中文注释。
2. **前端视图必须使用 i18n**：所有面向用户的文字（按钮、标签、提示、错误信息等）不得硬编码，必须通过 `t('...')` / `I18n.t('...')` 引用 locale key，并在 `config/locales/en.yml` 和 `config/locales/zh.yml` 中同步维护对应翻译。
3. **Icon 统一使用 `remix_icon` helper**：所有视图中的图标**禁止**直接硬编码 `<i class="ri-*">` 标签，必须：
   - 在 `app/helpers/ui_icons_helper.rb` 的 `REMIX_ICONS` hash 中注册语义化 key（如 `:repo`、`:branch`、`:close`）
   - 在视图中通过 `<%= remix_icon(:key) %>` 或 `<%= remix_icon(:key, extra_class: '...') %>` 引用
   - 需要 `data-*` / `style` 等额外 HTML 属性时，通过 `**html_attrs` 传入：`remix_icon(:key, extra_class: '...', data: { foo: 'bar' })`
   - 新增 icon 时先查 `REMIX_ICONS` 是否已有语义相近的 key，避免重复注册

---

## 重要架构特点

2. **Grape API 已彻底废弃**：grape gem 已移除，所有旧 API 实现（app/api/ 下的 Grape DSL）存档于 `doc/api-old/`，仅供业务逻辑参考；新 API 在 `app/controllers/api/` 以标准 Rails controller 实现
3. **Alba 序列化**：V2 API 统一使用 Alba 3.x，传集合时需 `.to_a`
4. **Sidekiq 队列**：post_receive, mailer, system_hook, repo_web_hook, common, default
5. **Pundit 权限**：控制器/API 使用 Pundit 策略

---

## Ticket 动态表设计（重要）

Ticket 是系统核心的**动态表**，字段因 Category 而异，通过自定义字段系统动态扩展。

### 核心表关系

```
tickets  ──────────────────────────────────────────────────┐
  │ category_id → ticket_categories                        │
  │ state_id    → ticket_states                            │
  │ priority_id → ticket_priorities                        │
  └── (动态字段值) ──→ field_values (ticket_id + field_id) │
                                                           │
ticket_categories ──→ category_state_refs ──→ ticket_states│
ticket_categories ──→ field_category_refs ──→ fields       │
                                                           │
fields (系统+自定义字段定义)                               │
field_values (字段值存储，每行一个字段一个 ticket)          ─┘
```

### 表说明

| 表名 | Model | 作用 |
|------|-------|------|
| `tickets` | `Ticket` | 极简核心表，仅存所有 Category 共有字段（title/state/category/priority/assignee 等约22列） |
| `fields` | `Field` | 字段定义表（原 `custom_fields` 重命名）；`is_system=true` 的系统字段不可删改，通过 `name_i18n_key` 做 i18n |
| `field_values` | `FieldValue` | 字段值存储；多列分型（`value_text/value_num/value_dt/value_int/value_bool`），每型有独立索引 |
| `ticket_categories` | `TicketCategory` | 5种系统分类：task/bug/feature/question/chore |
| `field_category_refs` | `FieldCategoryRef` | 字段 × Category 的绑定关系；`is_system=true` 的系统绑定不可删除 |
| `category_state_refs` | `CategoryStateRef` | Category × State 的可用状态配置（不同 Category 可用状态集不同） |
| `ticket_states` | `TicketState` | 状态定义，3种 preset（Kanban/Scrum/Linear） |
| `ticket_priorities` | `TicketPriority` | 优先级定义，3种 preset（Severity/P-Level/Urgency） |

### 关键设计约定

- **tickets 表不存业务字段**：deadline、branch、sprint 等全部存 `field_values`，按需通过 LEFT JOIN 加载
- **field_values 写入规则**：根据 `fields.value_type` 决定写哪一列（datetime→`value_dt`，number→`value_num`，boolean→`value_bool`，user/enum/relation→`value_int`，其余→`value_text`）
- **排序/过滤走索引**：按动态字段排序时用 `LEFT JOIN field_values ON field_id=X`，走 `idx_fv_dt/num/int` 索引
- **批量加载防 N+1**：列表页用 `FieldValue.where(ticket_id: ids).group_by(&:ticket_id)` 一次批量，不在循环里查
- **系统字段保护**：`Field#before_update` 阻止修改 `field_key/value_type/name_i18n_key`；`Field#before_destroy` 阻止删除 `is_system=true` 的记录
- **description_json 已删除**：使用 Rails markdown editor，不需要富文本 JSON 结构

### 14个系统默认 fields（field_key → value_type）

| id | field_key | value_type | 适用 Category |
|----|-----------|-----------|--------------|
| 1 | `cf_deadline` | datetime | task/bug/feature/chore |
| 2 | `cf_started_at` | datetime | task/bug/feature/chore |
| 3 | `cf_finished_at` | datetime | task/bug/feature/chore |
| 4 | `cf_plan_started_at` | datetime | task/feature |
| 5 | `cf_effort_point` | number | task/feature |
| 6 | `cf_weights` | number | task |
| 7 | `cf_branch` | text | bug/feature |
| 8 | `cf_security_hole` | boolean | bug |
| 9 | `cf_milestone` | relation | task/feature |
| 10 | `cf_sprint` | relation | task/feature |
| 11 | `cf_version` | relation | task/bug/feature |
| 12 | `cf_top_level` | boolean | task |
| 13 | `cf_environment` | text | bug |
| 14 | `cf_steps_to_repro` | textarea | bug |

### 种子数据入口

`db/seeds/ticket_data.rb` — 幂等脚本，含 TicketPriority / TicketState / TicketCategory / Field / FieldCategoryRef / CategoryStateRef 全量初始化数据。

---

## MySQL → PostgreSQL 剩余待处理

以下文件仍有 MySQL 特有语法，遇到报错时处理：

| 文件 | 问题 |
|------|------|
| `app/services/csv/team_service.rb:171` | `GROUP_CONCAT` → `STRING_AGG` |
| `app/models/topic.rb` | `IF()` → `CASE WHEN` |
| `app/controllers/admin/operation/complaint/` | `count(IF(...))` → `FILTER (WHERE ...)` |
| `app/services/teams/stats_metric/workload_service.rb` | `IFNULL` → `COALESCE` |
| `app/services/repo_topic_service.rb` | `IF()` → `CASE WHEN` |
| `app/models/team_log.rb` | `REGEXP` → `~` |
| `app/services/doc_nodes/create_service.rb` | `REGEXP` → `~` |
