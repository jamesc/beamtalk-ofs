# Definitions that use `x-willow`

`test/way_results_test.bt` and `test/approvals_test.bt` read these. `test/fixtures/willow_factory.bt` makes the workers
that they name.

- These are copies from the design in beamtalk-willow, `docs/readable-definition/`: `beamtalk.yaml` is
  `after/factory.yaml`, `beamtalk-older.yaml` is `before/factory.yaml`, and `smallest.yaml`,
  `gitlab-flow.yaml` and `handbook.yaml` are in `other/`.
- `verify-parts.yaml` is read by `test/verify_parts_test.bt`.
- `five-stages.yaml` is read by `test/way_out_test.bt`.
- `pair-older.yaml` and `pair-newer.yaml` are the same factory in the two forms that a stage can
  have. They are written for `ofs`.
