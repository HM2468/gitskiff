# Migrating repositories from another host

Gitskiff has no server-side import. `script/migrate-repos` moves repositories
from GitHub, GitLab, Gitea or any other Git host from the user's own machine:
it clones with that machine's credentials and pushes to Gitskiff, so the
server never holds a token of the source host. Copy the one file anywhere; it
needs Ruby (standard library only), git and git-lfs.

## Usage

```sh
export GITSKIFF_URL=https://git.example.com
export GITSKIFF_TOKEN=gsk_...          # repository read and write
script/migrate-repos --namespace my-team repos.txt
```

`repos.txt`, one repository per line:

```
https://github.com/acme/api.git
https://gitlab.com/acme/web-app.git    web
git@github.com:acme/tools.git
```

The second column is the path on Gitskiff; without it the source name is used.
`--visibility public` changes the default (`private`) for new repositories.
Set `GITSKIFF_GIT_URL` (for instance `ssh://git@git.example.com`) to push over
SSH instead of HTTP.

The source host is reached with the machine's usual git credentials (credential
helper or SSH key); set them up first, a PAT for HTTPS URLs.

## What moves

- Branches, tags and the LFS objects they reference. Nothing else: no issues,
  pull requests, wiki, releases, members or settings, and no pull request refs.
- The default branch is not set. The script prints the source's; change it in
  the repository settings if Gitskiff picked another.

## Rerunning

Rerunning is safe. An existing repository is reused, refs already up to date
are skipped, and no push is forced: a branch or tag that differs on Gitskiff is
reported and left as it is. Refs are pushed 25 at a time; a push of 10 or more
refs follows the [bulk push rules](../git/bulk_push_rules.md).
