# Configuration files

The files an instance is configured through.

## Key config files

| File | Purpose |
|------|---------|
| `config/settings.yml` | Main app config under `gitskiff:` key; sensitive values from ENV |
| `system_settings` table | Runtime settings edited at `/admin/system_settings`, applied without restart (mail / SMTP, sign-up, site name, retention, limits). One row per section, seeded with `value = {}` by `db/seeds/004_system_settings.rb` (empty value / missing key = settings.yml / .env default): `key` + `value` jsonb (switch under `enabled`, config keys validated against `SystemSetting::Registry` (`app/models/system_setting/registry.rb`), which declares typed fields with settings.yml defaults). Keys ending in `_secret` are stored encrypted and only re-encrypted when changed; never add columns for a new setting; read via `SystemSetting.enabled?(:key)` / `SystemSetting.get(:key, :field)`, never `Settings.*` for those values. Boot-time config (host, secrets, infrastructure) stays in settings.yml / ENV |
| `.env.example.dev` | Native local-dev ENV template — copy to the root `.env` (never read in production). Production uses `docker/.env.example.prod` → `docker/.env` + `docker/config.yml` |
| `config/sidekiq.yml` | Sidekiq queues and weights (`post_receive` 10, `notification` 8, `common` 3, `default` 1 …) — every queue a job's `queue_as` names, and only those: a queue no job names is not listed, and a job whose `queue_as` names a queue missing here never runs |
| `config/sidekiq_cron.yml` | The recurring jobs (every entry an ActiveJob with `active_job: true`); loaded on Sidekiq startup by `config/initializers/sidekiq.rb`, which also takes the Redis URL from `REDIS_URL` |
