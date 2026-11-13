# Demo recording data

With the normal local application configuration loaded and Rails/Gitaly running:

```sh
bin/rails demo:import_docs
```

This explicit task supplements the quiet install seeds. It imports every file
under `docs/` into `demo-team` → Knowledge base → `gitskiff-docs`, preserving
subdirectories. Alice creates all documents. Non-Markdown text is shown in a
code block; repeated basenames gain a source-directory suffix because the KB
shares a Git repository. Existing saved documents are not overwritten.

Bob, Carol and Dave each review some documents and mention `@demo-alice`.
The comments use the application's KB notification events, which deliver only
to the in-app inbox and check document read access. No email, repo webhook or
IM delivery is enabled for these KB events. Password-protected/deleted docs
are excluded from mention delivery. Six documentation-review tickets are also
created, assigned to Alice, without sending ticket notifications.

The task runs notification fanout and database delivery synchronously. Re-running
it reuses existing folders, documents, seeded comments and tickets; it neither
resets the database nor changes existing read/unread status. Interrupted event
delivery can be resumed without duplicating comments.

If the recording process has an Alice session but not the running server's
Gitaly configuration, it can use the existing local web server for Git writes:

```sh
DEMO_BROWSER_STATE=../demo-video-gen/output/state/getting-started/browser.json \
  DEMO_IMPORT_URL=http://gitskiff.test bin/rails demo:import_docs
```

The task still needs a connection to that same local database. It only accepts
local HTTP hosts for the web backend. Keep browser state private; no credentials
are written into task output. The seeded team KB repository must already exist.

For the current restricted agent session, `.env` is deliberately not loaded.
The task was run against the confirmed local `gitskiff_rails` database with
public development settings and the existing Alice recording session. Its SQL
session disabled index/bitmap scans because existing username text-index lookups
on this machine miss rows that sequential scans return. No indexes or service
configuration were modified.
