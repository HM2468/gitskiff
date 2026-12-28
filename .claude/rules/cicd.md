---
paths:
  - "app/**/cicd/**/*"
  - "app/**/*cicd*"
  - "app/**/*cicd*/**/*"
  - "app/**/checks/**/*"
  - "app/models/check_run*"
  - "integrations/jenkins/**/*"
---

# CI/CD

- Gitskiff only triggers, receives callbacks and gates merges; removed result tables stay removed.

Read before editing: `docs/design/cicd_design.md`
