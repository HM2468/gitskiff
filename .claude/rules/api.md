---
paths:
  - "app/controllers/api/**/*"
  - "app/serializers/**/*"
  - "config/routes/api_v1.rb"
  - "config/routes/api_v2.rb"
  - "docs/api/v2/**/*"
---

# API

- v2 is the public API (user tokens only); machine and callback endpoints are v1.
- A v2 change updates the OpenAPI spec, its integration tests and the token scopes in the same change.

Read before editing: `docs/api/api_design.md`
