# swagger-ui-dist 5.33.0

Vendored from https://cdn.jsdelivr.net/npm/swagger-ui-dist@5.33.0/ (files:
`swagger-ui-bundle.js`, `swagger-ui.css`, `LICENSE`, `NOTICE`,
`swagger-ui-bundle.js.LICENSE.txt`). Served by Propshaft and
loaded by `app/javascript/controllers/api_docs_controller.js` on the API docs
page. The only local edit is the removed `sourceMappingURL` comment at the end
of `swagger-ui.css` (the map file is not vendored).

To upgrade: download the same files for the new version, drop the CSS
source-map comment again, update the version here, and re-check the style
overrides in `app/assets/tailwind/api_doc.css` against the new markup.

Licensing: Swagger UI is Apache-2.0 (`LICENSE`, `NOTICE`); the libraries bundled
into `swagger-ui-bundle.js` are MIT / BSD-3-Clause, plus DOMPurify under
Apache-2.0 or MPL-2.0 (`swagger-ui-bundle.js.LICENSE.txt`). Keep all three
license files next to the bundle when redistributing.
