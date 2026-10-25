# Mermaid assets

Mermaid **12.2.0** (MIT) and DOMPurify **3.4.17** (Apache-2.0 OR MPL-2.0)
are bundled into `mermaid.bundle.js`. Its complete dependency graph is included:
there are no external module imports or diagram chunks to deploy separately.
The application loads this local ESM bundle only when a Mermaid block is found.

`THIRD_PARTY_NOTICES.txt` contains license texts from the pinned dependency
tree. Preserve it and the bundle's embedded license comments when redistributing.

Rebuild from the repository root with Node/npm installed:

```sh
cd tools/mermaid
npm ci --ignore-scripts
npm run build
```

Versions and transitive resolutions live in `tools/mermaid/package.json` and
`package-lock.json`; esbuild **0.28.2** produces one browser ESM bundle.
This build is only needed for dependency upgrades. Rails and Docker use the
committed output without npm, Node, CDN access or an extra runtime service.

See [Mermaid rendering](../../../docs/mermaid_rendering.md) for the input
policy, lifecycle, limitations and implementation evidence.
