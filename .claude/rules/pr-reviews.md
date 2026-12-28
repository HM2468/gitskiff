---
paths:
  - "app/**/*pr_review*"
  - "app/**/*pr_reviewer*"
---

# Pull request reviews

- Verdicts are computed from append-only `pr_reviews` rows; never store one or rewrite a review.

Read before editing: `docs/design/pull_request_reviews.md`
