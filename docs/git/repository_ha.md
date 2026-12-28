# Repository storage availability: why no Gitaly cluster

Gitskiff targets small and medium self-hosted teams, often run by people who
are not full-time operators. For the Git repositories, it therefore protects
**one Gitaly node with its disks and its backups** instead of replicating
repositories across nodes. The goal is the lowest operating cost that still
makes data loss recoverable. Rails, Sidekiq and the Go gates stay stateless and
scale out as before; this note is about the stateful part, the repositories.

How to run it — RAID, snapshots, warm standby, shards — is in
[deployment.md "Scaling gitaly"](../operations/deployment.md#scaling-gitaly). This note
records the decision and the alternatives it was weighed against.

## The decision

| Concern | Gitskiff's answer | Not used |
|---|---|---|
| A disk fails | RAID 1/10 or a mirrored ZFS pool under `${DATA_DIR}/repositories`; invisible to the application | Replicas on other nodes |
| The server is lost | Restore the last backup onto a warm standby host and start the stack there | Automatic failover |
| Deletion, force-push, corruption | Backups: filesystem snapshots copied off the host, and Gitaly's per-repository server-side backups to off-site object storage: a nightly window, increments of the repositories pushed to, a weekly full backup that becomes the only kept chain ([deployment.md](../operations/deployment.md#scaling-gitaly)) | Replication, which copies the damage to every replica |
| More repositories or load | Add independent shards (`gitaly-2`, …); new namespaces are placed on them | Read replicas |

The cost is a **recovery point equal to the last backup** and a **manual
switch-over** when a host is lost. For a team that is acceptable; a cluster's
recurring cost is not.

## Why: operating cost

A repository cluster removes the manual switch-over, but the team pays for it
on every day the cluster runs, not only on the day a server dies:

- **More machines.** Replication only protects against server loss when the
  nodes are on separate servers. The usual setup is three Gitaly nodes, plus a
  proxy tier and its database.
- **More moving parts to keep healthy.** Upgrades, replication lag, failed
  votes and data-loss checks all need an operator who understands the cluster.
- **Slower writes.** Every push waits for a quorum vote across nodes.
- **Little gain on one host.** The Docker Compose stack runs on one host. Replicas
  on one machine fail together with it, and a deletion or force-push is
  replicated to all of them. RAID and backups cover the same failures more
  cheaply.

For that reason Gitskiff **removed Praefect** (GitLab's Gitaly Cluster proxy)
from its Gitaly fork, together with its PostgreSQL database and tooling; see
[golang/gitaly/CLAUDE.md](../../golang/gitaly/CLAUDE.md) "No Praefect". It had
never been deployed.

## How other products do it

Three approaches are common. The sources and their dates are listed at the end.

### 1. Replication with write voting

Each repository lives on several nodes, and a write commits once a quorum of
them agrees.

- **GitLab Gitaly Cluster (Praefect).** A proxy routes every RPC to a group of
  Gitaly nodes and votes on reference updates; replica state lives in
  PostgreSQL. GitLab's documentation now says it has "de-prioritized this
  configuration in favor of a new Gitaly storage backend". Its Raft epic aims to
  remove Praefect and PostgreSQL and make every Gitaly node "a cluster of one".
  As of the epic's 2024-06 update, that work was at an early stage.
- **GitHub DGit / Spokes.** Three replicas of every repository on three
  servers, kept in sync with Git protocols. A write commits once at least two
  replicas confirm it. Lost replicas are rebuilt automatically.
- **Gerrit multi-site.** Several Gerrit primaries on separate sites, without
  shared storage. A replication plugin and a global ref-database keep them in
  sync and prevent split-brain.

These give automatic failover and zero-downtime upgrades. They are built and
run by teams whose job is operating the forge.

### 2. Stateless application on shared storage

The application nodes keep no repository state; all of them mount one shared
filesystem.

- **Gitea.** The official Helm chart supports HA from version 9.0. It requires
  an RWX volume, an HA database and Valkey, and warns that "not all
  implementation details of Gitea core are officially HA-ready yet". Gitea does
  not replicate repositories itself.
- **Bitbucket Data Center.** Repositories live in a shared home that every node
  mounts over NFS (NFSv3 only). Its mirrors serve clones and fetches near remote
  teams and take CI load off the primary. They are a performance feature, not
  a failover.

This moves availability into the storage layer, and the storage stays a single
point of failure unless it is itself highly available. Gitaly does not support
sharing one repositories volume between nodes, so this approach does not apply
to Gitskiff.

### 3. One node, backups and a warm standby

RAID or ZFS, snapshots, and asynchronous copies to another host or to object
storage. When the host is lost, an operator restores the copy and switches
over. This is the approach Gitskiff takes, with shards for capacity.

## When to revisit

Reconsider repository replication only when all of these hold:

- Gitaly already runs on several servers in one data center.
- The team has someone whose job includes operating it.
- A manual restore from the last backup is no longer an acceptable outage.

At that point, evaluate Gitaly's new storage backend before Praefect: GitLab is
moving away from Praefect itself. Do not stretch synchronous replication across
data centers. Every push would wait for the cross-site round trip, so disaster
recovery across sites stays asynchronous (backups or mirrors).

## Sources

Checked 2026-12-24.

- GitLab, Gitaly Cluster (Praefect):
  <https://docs.gitlab.com/administration/gitaly/praefect/>
- GitLab epic 8903, Raft-based decentralized architecture for Gitaly Cluster:
  <https://gitlab.com/groups/gitlab-org/-/epics/8903>
- GitHub Engineering, "Introducing DGit" (2016):
  <https://github.blog/engineering/infrastructure/introducing-dgit/>
- Gerrit multi-site plugin README:
  <https://gerrit.googlesource.com/plugins/multi-site/+/refs/heads/master/README.md>
- Gitea Helm chart README: <https://gitea.com/gitea/helm-gitea>
- Atlassian, Clustering with Bitbucket Data Center:
  <https://confluence.atlassian.com/bitbucketserver/clustering-with-bitbucket-data-center-776640164.html>
- Atlassian, Bitbucket mirrors:
  <https://confluence.atlassian.com/bitbucketserver/smart-mirroring-776640046.html>
