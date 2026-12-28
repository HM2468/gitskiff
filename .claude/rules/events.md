---
paths:
  - "app/services/event_bus/**/*"
  - "app/services/dispatcher/**/*"
  - "app/models/notify_*"
  - "app/serializers/webhooks/**/*"
---

# Notifications

- Publish through `EventBus.publish`; never call mailers, hooks or IM clients directly.

Read before editing: `docs/design/event_bus_design.md`
