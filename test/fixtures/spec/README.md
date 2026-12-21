# Open Factory Spec fixtures

- `schemas/` and `LICENSE` are unmodified copies from
  [warpdotdev/open-factory-spec](https://github.com/warpdotdev/open-factory-spec)
  v0.2.0, commit `131a6e04ef01c287967a0470a55a9cf48b05b907`. MIT License,
  Copyright (c) 2026 Warp.
- `samples/docs*/` are the examples in that repository's `docs/` and
  `README.md`, under the same licence. Each YAML or Markdown block is copied as
  it stands, with two exceptions in the `factory.yaml` files: a `blueprint`
  example is appended to the factory example, and `hooks` is left out, except in
  `docs-hooks/`, which keeps it.
- The other `samples/` are written for `ofs`: `cleared/` is valid,
  `unsupported*/` is valid in the spec but rejected by `ofs` for now, and
  `broken*/` is invalid.
- `verdicts.tsv` is the expected verdict on every sample.
