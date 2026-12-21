# ofs

Open Factory Specification.

A Beamtalk library that loads, validates and resolves an Open Factory Spec
tree (target: open-factory-spec v0.2.0). So far it loads.

## Loading a factory tree

```beamtalk
(FactoryLoader load: "path/to/factory") match: [
  Result ok: tree -> tree ofKind: #worker;
  Result error: errors -> errors collect: [:e | e describe]
]
```

`FactoryLoader load:` walks a directory rooted at `factory.yaml` and returns a
raw `FactoryTree` of `Resource` values (kind, name, relative path, parsed data
and, for Markdown, the body). Nothing is validated beyond "parses".

- Resources are found by path: `workers/<name>/worker.md`,
  `automations/<name>/automation.md`, `runners/<name>.yaml`,
  `webhooks/<name>.yaml`, `scorers/<slug>/scorer.md`, `imports/<alias>.yaml`,
  and `.yaml`/`.yml`/`.md` files under `benchmarks/<suite>/`. Other files are
  ignored.
- Symlinks (to files or directories) are never followed; each is reported as a
  `#symlink` error.
- Markdown files need both `---` fences (Symphony's loader tolerates a missing
  one; the spec does not).
- Errors are `LoadError` values with the file, the line where known and a
  kind. All of them are returned, not only the first.

### Duplicate mapping keys

yamerl (via the `yaml` package 0.2.1) does **not** reject duplicate keys: it
silently keeps the last value (`a: 1` then `a: 2` parses to `a => 2`), in both
simple and detailed construction. `ofs` therefore finds them itself, in
`native/ofs_native.erl`, by scanning yamerl's token stream per mapping. Each
repeated key is a `#duplicate_key` error with its file line (frontmatter
lines are file lines).

## Building

```bash
just build
```

## Testing

```bash
just test
```

## License

Apache-2.0 -- Copyright 2026 James Casey
