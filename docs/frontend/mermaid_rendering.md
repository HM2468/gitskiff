# Mermaid rendering

GitSkiff recognizes fenced `mermaid` blocks in repository Markdown files and
READMEs, knowledge-base pages, descriptions and Markdown comments. The
Markdown editor preview uses the same server pipeline. Source remains readable
without JavaScript and when loading, validation or rendering fails.

````markdown
```mermaid
flowchart LR
  Browser --> Rails
  Rails --> Gitaly
```
````

## Rendering contract

`Markdown::CodeBlocks` recognizes the language case-insensitively before
Rouge highlighting. It retains escaped text inside
`pre.markdown-mermaid-source > code`. Every normal pipeline still ends with
`Markdown::Sanitizer`; its only new allowance is that class. Arbitrary SVG,
controller attributes, styles and event handlers remain forbidden in user HTML.
Other code blocks continue through Rouge. `Markdown::Renderer` uses cache
namespace `markdown/v4`; `v3` invalidated earlier highlighted Mermaid blocks and
document HTML with forced source-line breaks, `v4` user links that matched a
display name outside the team. Files and documents reflow normal
Markdown soft breaks; explicit hard breaks still work. Comments retain their
typed line breaks. Fenced code and diagram source keep their original newlines.

The application and repository layouts attach the trusted
`markdown-diagrams` Stimulus controller to their body. It looks only inside
`.prose` containers. Single-line commit messages, raw code/diffs, mail and
notification summaries do not activate graph rendering.

`app/javascript/lib/mermaid_renderer.js` lazily imports the locally vendored
Mermaid/DOMPurify bundle through Importmap. A shared loader and serialized
queue avoid duplicate initialization and concurrent global configuration
changes. Each SVG receives a unique ID, followed by DOMPurify SVG cleaning
and a restricted, diagram-scoped CSS pass before insertion.

Flowchart edge labels use opaque white background rectangles with a small
rounded padding stroke. This overrides Mermaid's translucent default so the
connector underneath does not cross through label text, including multiline
labels. Graph coordinates and the zoom/pan camera are preserved.

Rendered diagrams default to the Markdown text container's width and fit the
complete SVG inside a responsive viewport (200–480px tall). A local viewBox
navigation helper adds a compact bottom-right floating toolbar with shared icon
buttons, a clickable zoom percentage and a fit-view icon. Controls use neutral
colors, a subtle border/shadow and localized tooltips; interaction instructions
appear on hover instead of taking a separate line below the diagram. It supports
pointer dragging, two-finger pinch and Ctrl/Command-wheel zoom. Ordinary wheel
scrolling still scrolls the document. Double-click or Home/0 resets the camera;
focused viewports also accept +/- and arrow keys. Navigation and resize handlers
are released with the diagram before Turbo caching or replacement.

A native keyboard-accessible View source disclosure remains available. Labels and
failure messages use the English/Chinese locale dictionary from trusted
layout attributes; error/provider text is never interpolated as HTML.

## Dynamic content

The controller observes new Markdown blocks from previews, Turbo Frames,
Turbo Streams and replaced comments. It tracks original text and invalidates
stale asynchronous results when content changes or disconnects. Hidden blocks
wait until measurable. Preview requests are aborted on replacement, switching
to Write or disconnection, preventing an older response from replacing newer
content.

Before Turbo caches a page, generated figures and status messages are removed
and source blocks restored. Disconnect stops observers and pending-result
insertion. Reconnection or `turbo:load` after cache preparation discovers the
source again without retaining generated SVG in the snapshot.

## Content policy and limits

- Mermaid initializes with `securityLevel: strict`, `htmlLabels: false`,
  `startOnLoad: false` and suppressed error diagrams. Application typography
  supplies the font family. No user callbacks are bound.
- Mermaid YAML front matter and `%%{…}%%` directives are removed before
  rendering (a front matter `title` goes with it): the diagram renders with
  the application's settings. This does not change repository Markdown
  front-matter handling.
- `classDef`, `style`, `linkStyle`, `:::` and URL-like label text render.
  Only what could make the browser fetch a resource is refused, before
  Mermaid mounts anything: CSS `url()` / `image-set()` / `@import`, HTML and
  Markdown images, image / icon node shapes, C4 sprites and sequence actor
  `properties`. Style statements additionally refuse escapes, braces, `@`,
  `<` and `//`. Ordinary `<br/>` labels remain supported.
- `prepareSource` is the one filter; `test/javascript/mermaid_source_test.rb` runs
  it under Node. A diagram that is wrongly refused gets a case there.
- The SVG stylesheet keeps `!important`, which `classDef` colors depend on.
- Generated SVG cannot retain links, images, foreignObject, scripts, event
  handlers or animation tags. CSS declarations use a presentation-property
  allowlist; stylesheet selectors must belong to the generated SVG ID.
- A source block is limited to **32 KiB**, with at most **10 blocks** considered
  per connected page and Mermaid's **300-edge** limit. Unsupported or oversized
  blocks show a localized explanation and their unchanged source.
- There is no claim of a hard parsing timeout: main-thread JavaScript cannot
  be interrupted by `Promise.race`. Graphs may still be expensive within limits.
- No CSP policy was relaxed. Mermaid-generated inline SVG styles must be
  accommodated by the deployment's existing CSP; stricter customer policies
  need their own compatibility review.

The feature adds no database tables, migrations, external rendering API,
server-side screenshots, graph editor or export.

## Dependencies and maintenance

Mermaid 12.2.0 and DOMPurify 3.4.17 are bundled with esbuild 0.28.2 into the
committed `vendor/javascript/mermaid/mermaid.bundle.js`. All runtime modules
are included. See the [asset README](../../vendor/javascript/mermaid/README.md)
for rebuilding and license details. Node is an asset-maintenance tool, not an
application startup dependency. Deployment and development serve this bundle
through Propshaft and the existing asset paths.

## Implementation record

Implemented October 25, 2026 from Joplin note
`dd7f0f87c82d4b3584b83dcf05bf9077`: server markers/filter/cache, pinned local
assets, shared safe renderer, Stimulus/Turbo/preview lifecycle, source fallback,
limits and bilingual labels. The restrictive style/resource policy above is
the first-version refinement of the note's general SVG security requirements.

Before the user requested that verification stop, the isolated server renderer
checks passed: **5 runs, 37 assertions**, covering file/document/note, escaped
source, unchanged Rouge highlighting, raw-HTML restrictions and actual diagram
source from `docs/architecture.md` and `docs/design/cicd_design.md`. They do not prove
browser rendering. No application stack or migrations were started.

Browser acceptance is intentionally left to the user, as requested. Check the
architecture flowchart, CI/CD ER diagram, sequence diagrams, preview replacement,
Turbo updates/back navigation, hidden content, multiple/invalid/oversized
diagrams, narrow screens, dependency failures and disabled JavaScript. Confirm
diagram rendering makes no external resource requests. No successful browser
verification is claimed.

The isolated server checks can be reproduced manually without Rails boot,
dotenv, database access or migrations:

```sh
bundle exec ruby test/lib/markdown/rendering_test.rb
```
