---
triggers:
  - provider: gitlab
    event: merge_request_opened
  - provider: schedule
    event: cron_fired
    schedule:
      cron: "@every 1h"
---
Do the work.
