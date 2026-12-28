---
paths:
  - "app/models/**/*ticket*"
  - "app/models/ticket*/**/*"
  - "app/services/tickets/**/*"
  - "app/controllers/**/*ticket*"
  - "db/seeds/002_ticket_data.rb"
---

# Tickets

- Fields are dynamic (`ticket_fields` / `ticket_field_values`); preload them in lists.
- A ticket's kind comes from `team_id`, never `repo_id`.

Read before editing: `docs/design/ticket_system.md`
