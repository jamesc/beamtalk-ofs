---
enabled: "no"
stage: build
worker: a
model: null
triggers:
  - {provider: schedule, event: cron_fired}
  - {provider: schedule, event: cron_fired, schedule: {cron: daily}}
  - {provider: linear, schedule: {cron: "@daily"}}
---
Do the work.
