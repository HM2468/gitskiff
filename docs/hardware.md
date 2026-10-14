# Hardware Requirements

GitSkiff trades memory for development speed: the Rails application is the
largest consumer, while the Go services (gitaly, git-gate, lfsd, mcp) stay
small. Plan memory around the number of Puma workers.

| Deployment | CPU | Memory | Rails sizing (`docker/config.yml` `sizing`) | Suits |
| ---------- | --- | ------ | ------------------------------------------- | ----- |
| Minimum | 2 cores | 4 GB | `web_concurrency: 1`, `rails_max_threads: 2`, `sidekiq_concurrency: 2` | evaluation, a few users |
| Recommended | 4 cores | 8 GB | defaults: 4 workers × 5 threads, Sidekiq 10 | teams up to ~100 active users |
| Large | 8+ cores | 16 GB+ | `web_concurrency` ≈ cores; PostgreSQL on its own host | several hundred users, CI traffic |

Memory per component, measured idle with the default sizing:

| Component | Memory | Notes |
| --------- | ------ | ----- |
| Puma (per worker) | 200–300 MB | grows with traffic; budget ~400 MB per worker |
| Sidekiq | ~220 MB | one process, `sidekiq_concurrency` threads |
| gitaly | ~50 MB | plus one short-lived `git` process per operation; large repositories and many concurrent clones need more |
| git-gate, lfsd, mcp, nginx, Redis | < 10 MB each | |
| MinIO (bundled) | ~100 MB | |
| PostgreSQL (bundled) | 200 MB+ | depends on `shared_buffers` and connections |

Disk: the repositories (`DATA_DIR/repositories`) take about their size on a
developer machine, plus room for housekeeping (repacks temporarily need up to
the size of the repository being repacked). LFS objects and attachments live
in the object storage; the PostgreSQL database is small by comparison. Use
SSD storage for the repositories and the database.

Container images (built from source): about 1.2 GB in total. See
[docker/readme.md](../docker/readme.md) for the deployment itself.
