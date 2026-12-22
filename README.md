# ofs

Open Factory Specification.

A Beamtalk library that loads, validates and resolves an Open Factory Spec
tree (target: open-factory-spec v0.2.0).

```beamtalk
(FactoryResolver load: "path/to/factory") match: [
  Result ok: factory -> (factory worker: "implementer") settings;
  Result error: errors -> errors collect: [:e | e describe]
]
```

`FactoryResolver load:` does all of it in one call. The steps are also there on
their own.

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
  `webhooks/<name>.yaml`, `scorers/<slug>/scorer.md`, `imports/<alias>.yaml`
  (or `.yml`), overrides of imported components (`workers/@<alias>/<name>/...`),
  and `.yaml`/`.yml`/`.md` files under `benchmarks/<suite>/`. Other files are
  ignored.
- Only `workers/<name>/worker.md`, `automations/<name>/automation.md` and
  `scorers/<slug>/scorer.md` are resources; deeper files are ignored. Only
  `benchmarks/` may nest.
- Symlinks are never followed. One at or above a resource path (`workers`,
  `workers/a/worker.md`, `factory.yaml`, ...) is a `#symlink` error; links
  elsewhere (`.git`, `node_modules`) are ignored. A directory that cannot be
  listed, a name that is not valid UTF-8 and a FIFO or device at a resource
  path are `#unreadable` errors, and the walk carries on.
- A YAML file or frontmatter holds exactly one mapping document; a second
  document is a `#multiple_documents` error.
- Markdown files need both `---` fences (a fence is a line of exactly `---`;
  a BOM is accepted) (Symphony's loader tolerates a missing
  one; the spec does not). Comment-only frontmatter counts as empty.
- Errors are `LoadError` values with the file, the line where known and a
  kind. All of them are returned, not only the first.

### Duplicate mapping keys

yamerl (via the `yaml` package 0.2.1) does **not** reject duplicate keys: it
silently keeps the last value (`a: 1` then `a: 2` parses to `a => 2`), in both
simple and detailed construction. `ofs` therefore finds them itself, in
`native/ofs_native.erl`, by scanning yamerl's token stream per mapping. Each
repeated key is a `#duplicate_key` error with its file line (frontmatter
lines are file lines).

## Validating the files

```beamtalk
(FactoryLoader load: "path/to/factory") match: [
  Result error: errors -> errors collect: [:e | e describe];
  Result ok: tree -> (FactoryValidator validate: tree) match: [
    Result ok: definition -> definition workers;
    Result error: errors -> errors collect: [:e | e describe]
  ]
]
```

`FactoryValidator validate:` checks every file against the field rules of the
spec's JSON Schemas and returns a `FactoryDefinition` of typed values
(`FactorySpec`, `WorkerSpec`, `RunnerSpec`, ...). The decoding is written by
hand; `ofs` has no JSON Schema engine.

- Errors are `ValidationError` values: the file, the field within it (e.g.
  `triggers[0].schedule.cron`), the rule broken and a message. All of them are
  returned. Messages never repeat the value, which may be a secret. The field
  path shows mapping keys, but a key is cut at its first `=` or `:` and a list
  or mapping used as a key shows as `[<list>]` or `[<mapping>]`, because a slip
  such as `env: {TOKEN=abc}` puts the value in the key.
- `harness.type` and a trigger's `provider` and `event` may be any non-empty
  string. Whether one is supported is for the runtime to say.
- `x-` extension fields are allowed. They are not in the typed values; read them
  from the `Resource`.
- Under `benchmarks/<suite>/`, only `suite.yaml` and `tasks/<task>.yaml` are
  valid. Any other file the loader finds there is an `#unknown_file` error.
- Rules in the prose of the spec but not in its schemas are checked by
  `FactoryResolver`, below.
- Stages and gates come out ordered by name. The YAML parser returns mappings as
  maps, so their order in the file is lost.

### Rejected for now

These are valid in the spec but are `#unsupported` errors here:

| Feature | Accepted |
|---|---|
| `networkPolicy` | null |
| `hooks` | an empty list |
| macOS and Windows runners | |
| `extends`, anywhere | |
| `imports/<alias>.yaml` or `.yml` | |
| overrides of imported components, `<dir>/@<alias>/<name>` | |
| `<alias>/<name>` and `warp/...` references to workers and runners | |
| model routers, `model: router:<alias>/<name>` | |

What sits inside a rejected `hooks`, `networkPolicy` or `extends`, and the fields
that customise an extended blueprint or worker (`params`, `staffing`, ...), is
not checked further.

## Resolving the factory

`FactoryResolver resolve:` takes a loaded tree. `FactoryResolver load:` takes a
directory. Both check every file as above, then the rules across files, and
return one `Factory`: typed, immutable data with no blocks in it.

- Every problem in the tree comes back in one list: `LoadError` for a file that
  does not parse, `ValidationError` for a broken rule. Both have `path`, `field`,
  `rule` and `describe`.
- A file that fails on its own does not hide errors in other files, and causes
  none there. If `runners/linux.yaml` does not parse, the workers that use
  `linux` are not told that it does not exist.
- Every worker, automation and scorer has its effective `settings`. An automation
  also has the `worker` that runs it, and that worker's `requiredRepos` before its
  own.
- `factory.yaml` lists a repository once. Where `codeForges` has exactly one entry,
  a repository without `codeForge` is on that one. A `requiredRepos` entry without
  `codeForge` is an error when several repositories have its owner and name.
- Every blueprint stage has `run`: `#inline` when its worker is the worker of its
  scope, else `#child`. `prompt` is the text, also when the blueprint names a file.
  `Factory scopeOf:` gives the scope that directly holds a stage.
- `Factory secrets` and `Factory mcpServers` are those at the top of
  `factory.yaml`. The spec does not say that workers inherit them, so they are not
  merged into any worker's settings.
- The order of a stage's `gates` matters in the spec but is not known yet (see
  above). Do not rely on it.

### The settings cascade

`workerDefaults` → worker → automation, and `scorerDefaults` → scorer. Scorers
inherit nothing from `workerDefaults`. An automation that targets a `stage` runs
with the settings of the stage's worker.

| Field | Omitted | `null` | Set |
|---|---|---|---|
| `model` | inherits | inherits | replaces the inherited `model` or `harness` |
| `harness` | inherits | not allowed | replaces an inherited `model`; merges with an inherited `harness` by field |
| `harness.type` | inherits | inherits | replaces; a different type drops the rest of the inherited harness |
| `harness.model` | inherits | inherits | replaces; `""` means the harness's own default |
| `harness.reasoningLevel` | inherits | clears | replaces; `""` clears |
| `harness.auth` | inherits | clears | replaces |
| `runner` | inherits | inherits | replaces |
| `secrets` | inherits | not allowed | replaces; `[]` clears |
| `mcpServers` | inherits | not allowed | replaces; `{}` clears |
| `requiredRepos` | the worker's | not allowed | an automation's are added to its worker's |

`null` is not allowed for `model` in a scorer, in `scorerDefaults` or in
`workerDefaults`. Outside the cascade, a null `workerRole` means `custom`, and a
null `networkPolicy`, `description` or `displayName` means the same as leaving it
out.

A worker needs a `model` or a `harness` from some level. A `harness` with no
`type` needs one to inherit: over an inherited `model` it is a `#required` error,
because it would replace the model without saying what to run. The spec has no
such rule; this is a restriction of `ofs`.

### Checked against the spec's schemas

`test/fixtures/spec` holds the spec's official schemas and three tables of the
errors `ofs` should report: `verdicts.tsv` for the files of some sample trees,
`rules.tsv` for small files that each break one rule, and `trees.tsv` for small
trees that each break one rule across files. `just test` holds `ofs` to all of
them, and `just cross-check` holds
[`check-jsonschema`](https://check-jsonschema.readthedocs.io) to them. CI runs
both. Each file in `trees.tsv` is valid by its schema, apart from those marked.
Elsewhere the schemas must reject a file exactly when `ofs` reports an error, with
two exceptions: a feature rejected for now, and a mapping key that is not a
string (`env: {8080: x}`), which JSON cannot express and `ofs` wants in quotes.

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

The schemas and examples from the Open Factory Spec in `test/fixtures/spec` are
under its MIT License; see `test/fixtures/spec/README.md`.

Known yamerl bug, not handled here: an alias to an anchored flow collection
resolves wrongly (`a: &x [1, 2]` then `b: *x` gives `b => 1`).
