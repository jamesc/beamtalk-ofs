---
worker: warp/core/task-worker@1.0.0
triggers:
  - provider: linear
    event: issue_created
---
Do the work.
