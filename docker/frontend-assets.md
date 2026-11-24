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
              ├─ ^~ /api/ → rails:3000 (responses always passed through)
              └─ everything else → rails:3000 (Puma: HTML / JSON)
                     5xx → static error page (prod, see section 6)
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

## 6. Error pages

4xx are application responses; 5xx are failures. They are handled in
different places:

| Response | Rendered by | Notes |
|---|---|---|
| 404 / 403 raised in a controller (`render_404` / `render_403`) | Rails, `application` layout | In-app pages with the workspace shell |
| 400 / 401 / 403 / 404 / 406 / 422 escaping a controller | Rails, `ErrorsController` (`config.exceptions_app`), `error` layout | Any request method; JSON requests get `{ "error": … }`; 406 and 422 (e.g. a rejected CSRF token) use the 400 page |
| 500 | Rails answers with the bare status; nginx replaces the body | `docker/nginx/errors/500.<lang>.html` |
| 502 / 503 / 504 (Rails down, timing out) | nginx | `docker/nginx/errors/50x.<lang>.html` |
| Anything under `/api/` | Rails, passed through untouched | JSON error bodies are part of the API contract |

- The static pages are self-contained HTML (inline CSS and SVG, no app
  assets, no scripts) and ship in the gateway image at
  `/var/www/gitskiff/errors`, reachable only through `error_page` (the
  `internal` `/_errors/` location). They need nothing from Rails, the
  database or Redis.
- `nginx/prod/error_pages.conf` turns this on: `proxy_intercept_errors` with
  `error_page` for 500 and 502 / 503 / 504 only, so every 4xx body (Turbo
  form errors with 422, JSON errors, Rails' own 404 / 403 pages) passes
  through. The `/` location includes it from the env directory; the Docker
  dev stack mounts it too, because Rails runs in production mode there.
- Language: `en` or `zh-CN`. nginx cannot read the user's locale (Redis), so
  Rails mirrors it into the `locale` cookie on every signed-in request and on
  a locale switch (`ApplicationController#remember_locale`); nginx maps that
  cookie, whitelisted to the two known values, and falls back to the
  browser's `Accept-Language` without it. The cookie was set by earlier
  requests, so it works even when Rails does not answer at all. The texts are
  maintained in the HTML files, not in `config/locales/`.
- Native development (`bin/dev`) and integration runs have no
  `error_pages.conf`, and Rails runs with `consider_all_requests_local`, so
  the developer sees the Rails debug page with the backtrace.
- Tests: `test/integration/error_pages_test.rb` covers the Rails side; the
  test environment otherwise raises (`show_exceptions = false`).

## Summary

Assets are compiled once while the rails image is built and copied into
both the rails and the gateway image. Rails writes digested URLs into the
HTML from the manifest; the browser fetches those files straight from
nginx, and only a miss falls through to Rails. No Node and no internet
access are involved, and `gitskiff/rails` and `gitskiff/gateway` of the same
version must always be deployed as a pair.
