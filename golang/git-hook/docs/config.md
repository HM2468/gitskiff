# 配置说明

pushguard使用yaml格式的配置文件，放在`config`目录下

# pre-receive.yml
```yaml
app:
  auth_server: "http://localhost"
  # 鉴权超时时间
  auth_timeout: 10s
  # 鉴权服务token，需同'gitlab.yml'中的'gitlab.internal_token'一致
  internal_token: "f2ac95a7-c927-432e-9250-be1b74e1e5b4"

log:
  # access日志文件地址
  access: "${APPDIR}/logs/hook-access.log"
  # error日志
  error: "${APPDIR}/logs/hook-error.log"
```

# update.yml
```yaml
app:
  auth_server: "http://localhost"
  # 鉴权超时时间
  auth_timeout: 10s
  # 鉴权服务token，需同'gitlab.yml'中的'gitlab.internal_token'一致
  internal_token: "f2ac95a7-c927-432e-9250-be1b74e1e5b4"

log:
  # access日志文件地址
  access: "${APPDIR}/logs/hook-access.log"
  # error日志文件地址
  error: "${APPDIR}/logs/hook-error.log"
```

# post-receive.yml
```yaml
app:
  # 推送事件的数量限制
  branch_limit: 100

log:
  # access日志文件地址
  access: "${APPDIR}/logs/hook-access.log"
  # error日志文件地址
  error: "${APPDIR}/logs/hook-error.log"

# sidekiq redis相关配置
sidekiq_redis:
  # redis模式，目前支持单点模式（normal）和哨兵模式（sentinel）
  mode: "normal"
  # master_name，仅在哨兵模式下生效
  master_name: "master_name"
  # redis地址，ip+:+端口，仅在单点模式下生效
  address: "127.0.0.1:6379"
  # redis地址列表，仅在哨兵模式下生效
  addresses: ["127.0.0.1:6379"]
  # redis的database，默认0
  db: 0
  # redis密码
  password: ""
```

# 补充说明
1. `pre-receive`和`update`中的`app.internal_token`需要使用Gitskiff配置文件`gitlab.yml`中的`gitlab.internal_token`

2. 所有钩子都会输出日志，由于使用了统一的日志格式，且日志中都带有钩子名称信息，所有钩子的access和error日志可以分别输入到同一个文件中
