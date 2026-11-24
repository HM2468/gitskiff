# Frontend assets in the Docker runtime

How GitSkiff's CSS, fonts and JavaScript are compiled and served when it
runs from the Docker images. There is no separate frontend service and no
internet access at any point: the assets are compiled once while the rails
image is built and baked into two images, `gitskiff/rails` (renders the HTML
that references them) and `gitskiff/gateway` (nginx, serves the files).

## 1. Sources

| Kind | Location | Notes |
|---|---|---|
| Styles | `app/assets/tailwind/` | Tailwind sources; `application.css` is the import manifest, `modules/*.css` the design system |
| Images | `app/assets/images/` | |
| Application JS | `app/javascript/` | `application.js`, Stimulus controllers, `lib/*` |
| Third-party CSS / fonts | `vendor/assets/` | Remix Icon (font + CSS), Flatpickr CSS — `bin/vendor-frontend` |
| Third-party JS | `vendor/javascript/` | flatpickr, sortablejs, CodeMirror and its dependency graph (`bin/importmap pin --download`); Chart.js single-file bundle and 86 CodeMirror legacy modes (`bin/vendor-frontend`); Mermaid, Swagger UI |
| Turbo / Stimulus | gems | `turbo-rails`, `stimulus-rails` |

All third-party files are committed, so neither the image build nor the
browser fetches a frontend package from a CDN. Versions and the upgrade
procedure: [vendor/javascript/README.md](../vendor/javascript/README.md).

There is no Node toolchain and no bundler: JavaScript is not merged; every
module stays its own file and the browser loads it by name through the
import map.

## 2. Build (`docker/Dockerfile.rails`)

```
gembuilder ─┬─ gems ─────────────────────────────────┐
            └─ app: COPY source                       │
                 ├─ guard: no remote URL in a layout or an import map pin
                 ├─ rails assets:precompile
                 │    ├─ tailwindcss:build → app/assets/builds/tailwind.css
                 │    └─ Propshaft fingerprints every file on the load paths
                 │         → public/assets/<name>-<digest>.<ext>
                 │         → public/assets/.manifest.json (logical → digested)
                 │         CSS url() references (fonts) rewritten to digests
                 └─ Tailwind sources and compiler removed
                       │
       ┌───────────────┴──────────────────┐
  gateway stage                       rails stage
  nginx:alpine                        Ruby runtime + gems + app
  + public/assets                     + public/assets (with the manifest)
  + a precompressed .gz per file
```

- The bake group `web` builds the `rails` and `gateway` targets together.
  They share the `app` stage — one `assets:precompile` — so their
  fingerprinted file names always match, and both carry the same tag
  (`gitskiff/rails:<rev>`, `gitskiff/gateway:<rev>`).
- The rails image keeps `public/assets` because Propshaft resolves asset
  URLs from `.manifest.json` in production, and a request nginx cannot serve
  falls through to Rails.

## 3. Runtime: how pages reference assets

When Rails (Puma) renders a page:

- `stylesheet_link_tag 'tailwind' / 'remixicon' / 'flatpickr.min'` looks up
  the manifest and emits digested URLs such as `/assets/tailwind-0c31216a.css`,
  with `data-turbo-track="reload"`.
- `javascript_importmap_tags` emits the `<script type="importmap">` (module
  name → `/assets/…-<digest>.js`, about 240 entries), `<link rel="modulepreload">`
  for the preloaded pins, and the `application` entry module.

In the browser:

- `application.js` starts Turbo, and `eagerLoadControllersFrom` loads every
  Stimulus controller; their static imports (CodeMirror, Chart.js,
  flatpickr, …) resolve through the import map.
- Pins marked `preload: false` load on demand with `import()`: a CodeMirror
  legacy mode when a file of that language is opened, `mermaid-local` when a
  page contains a Mermaid diagram.
- After a deploy the fingerprints change; Turbo sees a different
  `data-turbo-track` asset and does a full page reload onto the new assets.

## 4. Runtime: request routing (`docker/nginx/conf.d/gitskiff.conf`)

```
browser ──> gateway (gitskiff/gateway, nginx :80 / :443)
              ├─ ^~ /assets/  → files baked into the image at
              │                 /var/www/gitskiff/public/assets
              │      gzip_static on: the .gz sibling is sent when accepted
              │      expires max + Cache-Control: public, immutable
              │      try_files $uri @rails: missing file → Rails
              ├─ …/info/lfs/, Git smart HTTP → git-gate (http-gate)
              ├─ /mcp → mcp
              ├─ /cable → rails (WebSocket)
              └─ everything else → rails:3000 (Puma: HTML / JSON)
            :22 (stream) → git-gate (ssh-gate)
```

- Static files are served by nginx only, never by Puma; fingerprinted names
  allow a permanent browser cache.
- Fallback: Rails runs with `public_file_server` enabled, so its own
  `public/assets` answers a same-version file the gateway is missing.
  Fingerprints of a previous version exist in neither image and return 404;
  the next navigation's Turbo full reload moves the page to the new version.
- The nginx config is not in the image: compose mounts it from
  `docker/nginx/`, with `nginx/prod/` or `nginx/dev/` providing the
  environment's upstreams and TLS, so customers adjust domains and
  certificates without rebuilding. The image only adds the asset files.

## 5. Other ways of running

| Setup | Where assets come from |
|---|---|
| Docker prod / dev (`compose.sh prod` / `dev`) | As above; dev uses the `:dev` tags |
| Native development (`bin/dev`) | Not precompiled: Propshaft serves `/assets/*` dynamically in development and a watch process recompiles Tailwind. The dev nginx is stock `nginx:alpine`; `/assets` falls through to Rails |
| Integration runs (`bin/integration-nginx`) | Same as native development: stock nginx, assets fall through to Rails |

## Summary

Assets are compiled once while the rails image is built and copied into
both the rails and the gateway image. Rails writes digested URLs into the
HTML from the manifest; the browser fetches those files straight from
nginx, and only a miss falls through to Rails. No Node and no internet
access are involved, and `gitskiff/rails` and `gitskiff/gateway` of the same
version must always be deployed as a pair.
