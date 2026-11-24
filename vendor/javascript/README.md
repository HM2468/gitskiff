# Vendored frontend dependencies

Every third-party file the browser loads is committed here or in
`vendor/assets/`. Rails, Docker and the browser never fetch a package from a
CDN, so GitSkiff runs in private networks without internet access. The
Rails image build (`docker/Dockerfile.rails`) fails if `config/importmap.rb`
pins a remote URL or a layout links one.

| Package | Version | Files | Vendored with |
|---|---|---|---|
| Remix Icon (font + CSS) | 4.9.1 | `vendor/assets/remixicon/` | `bin/vendor-frontend` |
| flatpickr CSS | 4.6.13 | `vendor/assets/flatpickr/` | `bin/vendor-frontend` |
| flatpickr | 4.6.13 | `flatpickr.js` | `bin/importmap pin` |
| SortableJS | 1.15.6 | `sortablejs.js` | `bin/importmap pin` |
| Chart.js (`chart.js/auto`) | 4.5.0 | `chart.js--auto.js` | `bin/vendor-frontend` |
| CodeMirror 6 and its dependency graph | see `config/importmap.rb` | `codemirror.js`, `@codemirror--*.js`, `@lezer--*.js`, `crelt.js`, `style-mod.js`, `w3c-keyname.js`, `@marijn--find-cluster-break.js` | `bin/importmap pin` |
| CodeMirror legacy modes | 6.5.5 | `codemirror-legacy-modes/` | `bin/vendor-frontend` |
| Mermaid + DOMPurify | see `mermaid/README.md` | `mermaid/` | `tools/mermaid` build |
| Swagger UI | see `swagger-ui/README.md` | `swagger-ui/` | copied release files |

Turbo and Stimulus come from the `turbo-rails` / `stimulus-rails` gems.

## Upgrading

Plain ESM packages (single-file jspm builds without relative imports):

```sh
bin/importmap pin codemirror@6.0.2 @codemirror/state @codemirror/view \
  @codemirror/lang-markdown @codemirror/language @lezer/highlight
bin/importmap pin flatpickr@<version> sortablejs@<version>
```

`pin` downloads the package and every dependency it imports and appends the
pins; keep them in the grouped, single-quoted form `config/importmap.rb`
uses. Check that no downloaded file imports a relative path
(`from "../…"`): digested asset names break those, which is why Chart.js is
not vendored this way.

Everything else: change the version at the top of `bin/vendor-frontend` and
run it. It downloads the npm tarballs (and the esm.sh Chart.js bundle),
rewrites the Remix Icon `@font-face` to the kept woff2 / woff / ttf files and
the legacy modes' relative imports to their pinned names.

Commit the result together with the version changes here.
