# Gitaly documentation

The historical reasons for the inception of Gitaly and our design decisions are
written in [the design doc](DESIGN.md).

## Configuring Gitaly

Running Gitaly requires it to be configured correctly, options are described in
GitLab's  [configuration documentation](https://docs.gitlab.com/ee/administration/gitaly/index.html).

The reference guide is documented in <https://docs.gitlab.com/ee/administration/gitaly/reference.html>.

## Developing Gitaly

- For Gitaly hooks documentation, see [Gitaly hooks documentation](hooks.md)
- To configure an environment for developing Gitaly on Kubernetes, see the
  [Gitaly on GKE Template](https://gitlab.com/gitlab-com/infra-standards/project-templates/gitaly-on-gke-template) repository.
- For the upstream synchronization ledger (ported upstream changes and their
  verification), see [upstream_sync.md](upstream_sync.md).

## Gitaly Cluster

Gitaly does not replicate any data. If a Gitaly server goes down, any of its
clients can't read or write to the repositories stored on that server. This fork
has no Praefect (Gitaly Cluster); see
[Scaling gitaly](../../../docs/deployment.md#scaling-gitaly) for how a node is
protected and scaled.

## Technical explanations

- [`gitaly-ssh`](../cmd/gitaly-ssh/README.md)
- [Git object quarantine during Git push](object_quarantine.md)
- [Object Pools](object_pools.md)
- [Sidechannel protocol](sidechannel.md)
