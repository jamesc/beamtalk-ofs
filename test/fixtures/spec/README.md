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
- `samples/blueprint/` is the same `factory.yaml` with the workers and the stage
  file it needs, written for `ofs`, so that the whole tree is valid.
- The other `samples/` are written for `ofs`: `cleared/` is valid,
  `unsupported*/` is valid in the spec but rejected by `ofs` for now,
  `non-string-keys/` has mapping keys that JSON cannot express, and `broken*/`
  is invalid.
- `docs-source/` holds unmodified copies of `README.md`, `SPEC.md` and `docs/`
  (not the images), under the same licence. `test/verdict_suite_test.bt` checks
  that every `yaml` and `markdown` example in them is in one of its cases.
- `verdicts.tsv` is the expected verdict on every sample.
- `rules.tsv` has small files, one per line, that each break one rule or sit
  just inside it, with the errors `ofs` reports. When you add a rule, add a line.
- `trees.tsv` has small trees, one per line, that each break one rule across
  files or sit just inside it: the rules in the prose of `SPEC.md` that no schema
  checks. When you add such a rule, add a line.
