# ![Gitaly](https://gitlab.com/gitlab-org/gitaly/uploads/509123ed56bd51247996038c858db006/gitaly-wordmark-small.png)

**Quick Links**:
  [**Roadmap**][roadmap] |
  [Want to Contribute?](#contributing) |

## GitSkiff fork

**Gitaly is a GitLab project.** It is developed and owned by GitLab B.V.
([gitlab.com/gitlab-org/gitaly](https://gitlab.com/gitlab-org/gitaly)) and
licensed under the MIT License; the original copyright notice is kept in
[LICENSE](LICENSE). GitSkiff does not claim ownership of Gitaly; the name,
design and the vast majority of the code belong to GitLab and its contributors.

This directory is a direct fork of that repository, imported into GitSkiff on
2026-09-03, with GitSkiff-specific customizations made on top of the version
below. These changes are maintained by GitSkiff only — they are not part of
upstream Gitaly, and GitLab does not support them. Report problems with this
fork to GitSkiff, not to the upstream project.

| | Version |
|---|---|
| Upstream base | GitLab Gitaly **15.x** (module `gitlab.com/gitlab-org/gitaly/v15`) |
| This fork | **15.202504.1** (see `VERSION`), module `gitskiff.dev/gitaly/v15` |

GitSkiff customizations on top of the upstream base:

- gitaly-ruby removed entirely; all git work goes through the git CLI
- Install path `/opt/gitskiff/gitaly`; archive cache enabled by default
- Bundled Git upgraded to 2.47 / 2.50; minimum supported git raised from
  2.38.0 to 2.47.0

Internal code style stays close to upstream so upstream fixes can still be
merged. See [CLAUDE.md](CLAUDE.md) for the full list of GitSkiff-specific
changes. The rest of this README is the upstream text, except the version
requirements under [Installation](#installation) and the link under
[Contributing](#contributing).

### Running in GitSkiff

- **`bin/dev`** runs this fork as the `gitskiff/gitaly:dev` image (`docker/Dockerfile.gitaly`, built by `bin/dev-go build gitaly`), which builds gitaly and [git-hook](../git-hook/README.md) together — both need the git CLI — with the executables `gitaly`, `praefect`, `gitaly-hooks`, `gitaly-ssh`, `gitaly-gpg` and `gitaly-lfs-smudge`, installed under `/opt/gitskiff/gitaly`; the image takes git from Debian trixie (2.47) instead of building the bundled one. `docker/gitaly/entrypoint.sh` renders `gitaly.toml` from [`gitaly.toml.tmpl`](gitaly.toml.tmpl) on every start, so a Go change needs `bin/dev-go build gitaly` and a restart of `bin/dev`. See [docs/development.md](../../docs/development.md#5-go-services).
- **`bin/test`** builds the binaries natively (`golang/build-all.sh gitaly`) and starts gitaly from `Procfile.test` with the same template. See [docs/testing.md](../../docs/testing.md).
- **A deployment** runs the same image as the `gitaly` service of `docker/compose.yml`; the `praefect` binary in it is for the multi-host HA topology, which the single-host compose stack does not set up ([Gitaly HA](../../docs/gitaly_ha.md)). See [docs/deployment.md](../../docs/deployment.md).

Why Gitaly shells out to the git CLI instead of libgit2 (the gitaly-ruby removal above): [Gitaly and the git CLI](../../docs/gitaly_git_cli.md); the ported upstream changes are listed in [doc/upstream_sync.md](doc/upstream_sync.md).

Gitaly is a Git [RPC](https://en.wikipedia.org/wiki/Remote_procedure_call)
service for handling all the Git calls made by GitLab.

For documentation generated from the protobuf definitions (in `proto/` directory),
see [Gitaly RPC documentation](https://gitlab-org.gitlab.io/gitaly/).

To see where it fits in please look at [GitLab's architecture](https://docs.gitlab.com/ce/development/architecture.html#system-layout).

## Project Goals

Fault-tolerant horizontal scaling of Git storage in GitLab, and particularly, on [GitLab.com](https://gitlab.com).

## Current Status

All application code accesses Git repositories via Gitaly.

Besides "Git over RPC" functionality, Gitaly also offers an optional [high-availability solution](#high-availability).

We are building features according to our [roadmap][roadmap].

## Installation

Most users won't install Gitaly on its own. It is already included in [your GitLab installation](https://about.gitlab.com/install/).

Gitaly requires Go 1.26.11 (the `go` directive of `go.mod`, the minimum for all GitSkiff `golang/` projects).
Run `make` to compile the executables required by Gitaly.

Gitaly uses `git`. The bundled Git built by the Makefile is `v2.50.0` by default
(`GIT_VERSION_2_50`; `v2.47.2` is also available as `GIT_VERSION_2_47`).
Versions `2.47.0` and newer are supported; Gitaly refuses to start with an
older git (`minimumVersion` in `internal/git/version.go`).

## Configuration

The administration and reference guide is [documented in the GitLab project](https://docs.gitlab.com/ee/administration/gitaly/).

## Contributing

See upstream's [CONTRIBUTING.md](https://gitlab.com/gitlab-org/gitaly/-/blob/master/CONTRIBUTING.md) (the fork does not ship it; GitSkiff changes follow the repository's [CLAUDE.md](../../CLAUDE.md)) and a [list of quick win issues](https://gitlab.com/gitlab-org/gitaly/-/issues/?sort=due_date&state=opened&label_name%5B%5D=quick%20win&first_page_size=20).

## Name

Gitaly is a tribute to Git and the town of [Aly](https://en.wikipedia.org/wiki/Aly). Where the town of
Aly has zero inhabitants most of the year we would like to reduce the number of
disk operations to zero for most actions. It doesn't hurt that it sounds like
Italy, the capital of which is [the destination of all roads](https://en.wikipedia.org/wiki/All_roads_lead_to_Rome). All Git actions in
GitLab end up in Gitaly.

## Design

The [Gitaly and Gitaly cluster](https://docs.gitlab.com/ee/administration/gitaly/) documentation details the architecture
and design of Gitaly, including a list of known Gitaly consumers.

## High Availability

Gitaly offers a High Availability solution known as Gitaly Cluster ([product documentation](https://docs.gitlab.com/ee/administration/gitaly/)).

- In its current iteration, client traffic goes through [Praefect](https://docs.gitlab.com/ee/administration/gitaly/praefect.html), which then replicates data to multiple Gitaly servers, and stores state in a PostgreSQL database (see [Design](#design) above).
- We are working on a new distributed replication solution referred to as Raft, notably removing the need for Praefect and its database, and offering stricter consistency guarantees. See this [epic](https://gitlab.com/groups/gitlab-org/-/epics/8903) for details on the new design and its progress.

## Further reading

More about the project and its processes is [detailed in the docs](doc/README.md).

## Distributed Tracing

Gitaly supports distributed tracing through [LabKit](https://gitlab.com/gitlab-org/labkit/) using [OpenTracing APIs](https://opentracing.io).

By default, no tracing implementation is linked into the binary, but different OpenTracing providers can be linked in using [build tags](https://golang.org/pkg/go/build/#hdr-Build_Constraints)/[build constraints](https://golang.org/pkg/go/build/#hdr-Build_Constraints). This can be done by setting the `BUILD_TAGS` make variable.

For more details of the supported providers, see LabKit, but as an example, for Jaeger tracing support, include the tags: `BUILD_TAGS="tracer_static tracer_static_jaeger"`.

```shell
make BUILD_TAGS="tracer_static tracer_static_jaeger"
```

Once Gitaly is compiled with an opentracing provider, the tracing configuration is configured via the `GITLAB_TRACING` environment variable.

For example, to configure Jaeger, you could use the following command:

```shell
GITLAB_TRACING=opentracing://jaeger ./gitaly config.toml
```

## Continuous Profiling

Gitaly supports Continuous Profiling through [LabKit][] using [Stackdriver Profiler](https://cloud.google.com/profiler).

For more information on how to set it up, see the [LabKit monitoring docs](https://gitlab.com/gitlab-org/labkit/-/blob/master/monitoring/doc.go).

## Training Videos

The [Gitaly Training and Resources Playlist](https://www.youtube.com/playlist?list=PL05JrBw4t0KqPMCB7xW1ExIRp6YuD_7_N)
contains videos that give an overview into how Gitaly works, as well as dive
deep into different parts of Gitaly and even Git.

## Presentations

- [TheConf talk on Scaling GitLab Git storage with Gitaly, 2019-08-16](https://speakerdeck.com/olsfer/how-gitlab-scaled-git-access-with-a-go-service)
- [Infrastructure Team Update 2017-05-11](https://about.gitlab.com/2017/05/11/functional-group-updates/#infrastructure-team)
- [Gitaly Basics, 2017-05-01](https://docs.google.com/presentation/d/1cLslUbXVkniOaeJ-r3s5AYF0kQep8VeNfvs0XSGrpA0/edit#slide=id.g1c73db867d_0_0)
- [Git Paris meetup, 2017-02-22](https://docs.google.com/presentation/d/19OZUalFMIDM8WujXrrIyCuVb_oVeaUzpb-UdGThOvAo/edit?usp=sharing) a high-level overview of what our plans are and where we are.

[roadmap]: https://about.gitlab.com/handbook/engineering/development/enablement/systems/gitaly/#roadmap
[LabKit]: https://gitlab.com/gitlab-org/labkit/
