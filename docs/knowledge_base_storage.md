# Team knowledge base storage

Team KB documents live in PostgreSQL. Repository wikis continue to use
`WikiSpace`, `WikiNode`, Gitaly and the `Repos::Wikis` services.

## Content and navigation

`kb_documents` stores Markdown, title, author/editor, first-save timestamp,
and an optimistic locking version. `wiki_entries` owns the tree, ACLs,
recycle bin, pinning, names and attachments. A document entry has
`entry_type = 'Document'` and `target_id = kb_documents.id`; the explicit
polymorphic mapping resolves it to `KbDocument`.

Creation, renaming, saves and permanent deletion use database transactions.
Entry names are authoritative; a rename updates the document's indexed title
in the same transaction. Content is limited to 1 MiB measured in UTF-8 bytes.
Drafts remain in Redis for one week and are offered only before the first
successful save, including when the first saved body is empty.

No hidden Git repository is initialized for a team KB. Team documents have
no Git history, Git clone/push, import or export interface. Attachments keep
their existing storage and entry associations.

## Concurrency

The Web editor must send the version it loaded. A stale save returns 409
and leaves the editor content intact. API document responses include
`lock_version`; PATCH accepts it optionally. A supplied version is checked
before renaming, moving or saving, so a conflict rolls all changes back.
Without a version, API saves preserve last-write-wins behavior.

Document saves and renames lock the content row before modifying the entry,
using a consistent lock order. Draft deletion waits until all enclosing
database transactions have committed.

## Recycle bin

Deleting on the Web recycles (`deleted_at`) instead of destroying: a document
alone, a folder together with every live descendant — folders, documents and
attachment entries — in one transaction, all stamped with the same time.
Each recycled row records `deleted_path`, the full path it was deleted from
(`A / B / Name`), in the same write. Attachments recycled with a folder keep
their files; deleting a single attachment stays permanent.

Restoring (`EntryService#restore_entry`) brings an entry back to its recorded
path, whatever the order entries are restored in:

- A folder returns with the descendants recycled together with it — the
  rows sharing its `deleted_at` — so the tree is whole again; an item that
  was recycled on its own earlier stays in the bin and is listed once its
  parent is live again.
- The entry's own folder wins while it exists — live, or recycled and the
  user may restore it, in which case it comes back first as a container
  (renamed on a clash with a live namesake; its other content stays in the
  bin and is listed at the top level once the folder is live). Only when
  that folder is gone, or recycled by someone the user cannot restore for,
  is the ancestor path rebuilt level by level from `deleted_path`: a live
  folder of that name is reused, a recycled one the user may restore comes
  back on its own, a missing one is created. A row without a recorded path
  (recycled before the column existed) goes to the root.
- A live sibling of the same type and name at the destination renames the
  restored entry — a folder included — to `name_restore_<unix time>` (then
  `_2`, `_3`…). Recycled rows hold no place: the name uniqueness check
  ignores them, so a new entry may take a recycled name.

The recycle bin lists a recycled folder as one row — the children of a listed
folder are hidden — with its original location and the number of recycled
items in it. The row expands to its recycled children (`children?deleted=1`,
one level at a time, whatever batch they belong to; the rows are the bin's
own partial, appended in place by `kb-tree`), so a single item inside can be
restored: the folder row restores the batch, an item inside brings the
folders on its path back as containers. The row menu also deletes an entry
for good (`purge!`, behind a confirm): the entry with its content — a
document its attachments too — and a folder with everything recycled under
it, whatever batch. It needs the same permission as the Web delete and
restore, and only takes recycled entries. A user sees their own recycled
entries unless they hold the team-wide wiki read permission; the counts and
the expand follow the same rule. API v2 never recycles: `hard_destroy!`
refuses a folder with live children and otherwise destroys the folder with
everything recycled under it (entries, document content, attachment files).

## Full-text search

PostgreSQL maintains a stored `search_document` tsvector automatically.
The title has weight A; the first 262,144 body characters have weight B,
using the English configuration and a GIN index. The rest of the body is
still readable. There is no KB search mirror, write-through operation,
Gitaly reconciliation, backfill or pruning job.

Web, API v2 and MCP search use `Search::KnowledgeBases::FullTextService`.
English queries use an exact-phrase tsquery (lexemes in the query's order
with the original word gaps, stop words skipped but their positions counted,
stemming applied), ranked with title weight A and
body weight B. CJK, mixed-language, stop-word-only and punctuation-only
queries use literal ILIKE substrings over the title and indexed body prefix.
Queries are limited to 200 characters. The existing team entry ACL scope
is applied before ranking and pagination; recycled documents are excluded.
Hit marking uses one rule everywhere: `Search::Highlight::Phrase`, the
query phrase as a whole-word pattern. Each query word matches the words PG
stems to the same lexeme (one `to_tsvector` query), stop words match their
literal form, and the query's joiners are kept — a hyphen must be a hyphen,
a space matches any run of spaces or punctuation — so `git-hook` marks
`git-hook` / `git-hooks` as one span and never a lone `git` or `hook`. For
the current page, `ts_headline` only picks a short body fragment; the
result shows the fragment line with the most phrase hits as plain text
(Markdown markers stripped) under the document name, and title hits are
marked in the name. Opening a doc from a search hit sends the same phrase
(per-word candidates and joiners) to the `search_highlight` controller
(shared with ticket descriptions), which marks it in the body, code
included, and scrolls the first hit into view; a phrase split across
inline elements is not marked. Substring queries (CJK, stop words) mark
the literal text in every layer.
Readable folders and attachments matching the name are
appended on the first page (at most `PAGE_SIZE_SM`). Document pages default
to `PAGE_SIZE_LG`, with `X-Has-More` and API Link navigation. No total count
is computed. This change does not enable ticket search.

## Local rollout

Migration `20261119000001_create_kb_documents.rb` only creates the new
table, generated column, indexes and team foreign key. It does not convert
old KB entries, old spaces, or files in the former hidden Git repository.
Only local development data exists; rebuilding that data is a manual step.
Do not run a reset on a database whose data must be retained.

Run the migration manually, then rebuild or explicitly clear obsolete local
KB data and rerun the demo seeds. The schema dump is regenerated by Rails
after migration, rather than edited by hand.

Regression coverage lives in `test/models/kb_document_test.rb`, the KB Web
and API integration suites, and repository-wiki integration tests.
Run them through `bin/test` when the test stack and database rebuild are
explicitly authorized; that runner recreates its test database.
