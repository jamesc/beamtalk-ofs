#!/usr/bin/env python3
# Copyright 2026 ofs authors
# SPDX-License-Identifier: Apache-2.0
"""Check the recorded verdicts of `ofs` against the spec's own JSON Schemas.

test/fixtures/spec holds three tables of the errors `ofs` reports, and
`beamtalk test` holds `ofs` to all of them:

- verdicts.tsv has every file of the sample trees.
- rules.tsv has small files that each break one rule, so that one error cannot
  hide another that is false or missing.
- trees.tsv has small trees that each break one rule across files.

This script runs the same files through check-jsonschema. A schema must reject a
file exactly when `ofs` has an error for it, leaving aside the :unsupported
errors (the spec allows those features) and the errors in EXCEPTIONS. The files
in trees.tsv must each be valid on their own, except those listed there: that
shows that the rules in it are not ones the schemas check.

Needs `check-jsonschema` on the PATH. No other dependencies.
"""

import json
import pathlib
import re
import subprocess
import sys
import tempfile

SPEC = pathlib.Path(__file__).resolve().parent.parent / "test" / "fixtures" / "spec"
SAMPLES = SPEC / "samples"

# Path within a tree -> schema.
KINDS = [
    (r"factory\.yaml", "factory"),
    (r"workers/[^/]+/worker\.md", "worker"),
    (r"automations/[^/]+/automation\.md", "automation"),
    (r"runners/[^/]+\.yaml", "runner"),
    (r"webhooks/[^/]+\.yaml", "webhook"),
    (r"scorers/[^/]+/scorer\.md", "scorer"),
    (r"imports/[^/]+\.ya?ml", "import"),
    (r"benchmarks/[^/]+/suite\.yaml", "benchmark-suite"),
    (r"benchmarks/[^/]+/tasks/[^/]+\.yaml", "benchmark-task"),
]

# Files in the trees that are not resources, so no schema covers them.
NOT_RESOURCES = r"stages/[^/]+\.md"

# Errors of ofs that a schema cannot report, by file. JSON has only string keys,
# so check-jsonschema turns every other key into a string.
EXCEPTIONS = {
    "non-string-keys/factory.yaml": {
        "workerDefaults.mcpServers.site.headers[1.5]:type",
        "workerDefaults.mcpServers.site.headers[false]:type",
        "workerDefaults.mcpServers.tool.env[8080]:type",
        "workerDefaults.mcpServers.tool.env[null]:type",
        "workerDefaults.mcpServers.tool.env[true]:type",
        "workerDefaults.mcpServers[7]:type",
        "blueprint.stages.build.gates[2]:type",
        "blueprint.stages[3]:type",
    },
}


def kind_of(name):
    _tree, _, inner = name.partition("/")
    return next((kind for pattern, kind in KINDS if re.fullmatch(pattern, inner)), None)


def yaml_text(path):
    text = path.read_text(encoding="utf-8")
    if path.suffix != ".md":
        return text
    match = re.match(r"---\n(.*?)^---$", text, re.S | re.M)
    return match.group(1) or "{}\n"


def rows(table):
    lines = (SPEC / table).read_text(encoding="utf-8").splitlines()
    return [line.split("\t") for line in lines if line and not line.startswith("#")]


def invalid_files(kind, texts, tmp):
    """The names in `texts` (name -> YAML) that the schema for `kind` rejects."""
    copies = {}
    for i, (name, text) in enumerate(texts.items()):
        copy = tmp / f"{kind}-{i}.yaml"
        copy.write_text(text, encoding="utf-8")
        copies[str(copy)] = name
    schema = SPEC / "schemas" / f"{kind}.schema.json"
    run = subprocess.run(
        ["check-jsonschema", "-o", "json", "--schemafile", str(schema), *copies],
        capture_output=True,
        text=True,
    )
    if run.returncode not in (0, 1) or not run.stdout.strip():
        sys.exit(f"check-jsonschema failed for {kind}:\n{run.stdout}{run.stderr}")
    report = json.loads(run.stdout)
    if report.get("parse_errors"):
        sys.exit(f"check-jsonschema could not parse a file: {report['parse_errors']}")
    return {copies[error["filename"]] for error in report.get("errors", [])}


def verdicts(by_kind):
    """The names in `by_kind` (kind -> name -> YAML) that the schemas reject."""
    with tempfile.TemporaryDirectory() as tmp:
        found = [invalid_files(k, texts, pathlib.Path(tmp)) for k, texts in by_kind.items()]
    return set().union(*found)


def comparable(name, ofs):
    """The errors in the `ofs` column that the schema should report too."""
    errors = set() if ofs == "ok" else set(ofs.split("; "))
    return {e for e in errors - EXCEPTIONS.get(name, set()) if not e.endswith(":unsupported")}


def disagreement(name, ofs, invalid):
    errors = comparable(name, ofs)
    if errors and not invalid:
        return f"{name}: the schema accepts it, but ofs reports {'; '.join(sorted(errors))}"
    if invalid and not errors:
        return f"{name}: the schema rejects it, but ofs reports {ofs}"
    return None


def check_samples():
    problems, by_kind = [], {}
    for path in sorted(p for p in SAMPLES.rglob("*") if p.is_file()):
        name = path.relative_to(SAMPLES).as_posix()
        kind = kind_of(name)
        if kind:
            by_kind.setdefault(kind, {})[name] = yaml_text(path)
        elif not re.fullmatch(NOT_RESOURCES, name.partition("/")[2]):
            problems.append(f"{name}: no schema covers this path")
    samples = {name for texts in by_kind.values() for name in texts}
    rejected = verdicts(by_kind)

    listed = {}
    for name, schema, ofs, reason in rows("verdicts.tsv"):
        listed[name] = ofs
        if name not in samples:
            problems.append(f"{name}: listed, but there is no such sample")
            continue
        invalid = name in rejected
        if invalid != (schema == "invalid"):
            problems.append(f"{name}: recorded as {schema}, but the schema says otherwise")
        problems.append(disagreement(name, ofs, invalid))
        differs = (ofs == "ok") == invalid
        if differs != (reason != "-"):
            problems.append(f"{name}: give a reason when ofs and the schema disagree, and only then")
    problems += [f"{name}: not listed in verdicts.tsv" for name in sorted(samples - set(listed))]
    for name, errors in EXCEPTIONS.items():
        unused = errors - set(listed.get(name, "").split("; "))
        problems += [f"{name}: exception not reported by ofs: {e}" for e in sorted(unused)]
    return f"{len(samples)} samples, {len(rejected)} rejected", problems


def check_rules():
    by_kind, expected = {}, {}
    for kind, ofs, text in rows("rules.tsv"):
        name = f"rules.tsv: {kind} {text}"
        expected[name] = ofs
        by_kind.setdefault(kind, {})[name] = text + "\n"
    rejected = verdicts(by_kind)
    problems = [disagreement(name, ofs, name in rejected) for name, ofs in expected.items()]
    return f"{len(expected)} rule cases, {len(rejected)} rejected", problems


def tree_files(base, changes):
    """The files (path -> YAML) of one line of trees.tsv that a schema covers."""
    files = {}
    for path, content in {**base, **changes}.items():
        kind = kind_of(f"/{path}")
        if kind is None or content is None or isinstance(content, str):
            continue
        old = base.get(path)
        if isinstance(content, list):
            content = content[0]
        elif old:
            content = {**old, **content}
        files[path] = (kind, json.dumps(content) + "\n")
    return files


def check_trees():
    lines = rows("trees.tsv")
    base = json.loads(lines[0][2])
    by_kind, expected = {}, {}
    for i, (errors, invalid, changes) in enumerate(lines[1:], 1):
        listed = set() if invalid == "-" else set(invalid.split("; "))
        for path, (kind, text) in tree_files(base, json.loads(changes)).items():
            name = f"trees.tsv: case {i} ({errors}): {path}"
            by_kind.setdefault(kind, {})[name] = text
            expected[name] = path in listed
    rejected = verdicts(by_kind)
    problems = [
        f"{name}: {'listed as rejected' if listed else 'not listed'}, but the schema disagrees"
        for name, listed in expected.items()
        if listed != (name in rejected)
    ]
    return f"{len(lines) - 1} trees, {len(rejected)} files rejected", problems


def main():
    failed = False
    for check in (check_samples, check_rules, check_trees):
        summary, found = check()
        problems = [p for p in found if p]
        failed = failed or bool(problems)
        for problem in problems:
            print(problem, file=sys.stderr)
        print(f"{summary} by the schemas, {len(problems)} problems")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
