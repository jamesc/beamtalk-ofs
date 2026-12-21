#!/usr/bin/env python3
# Copyright 2026 ofs authors
# SPDX-License-Identifier: Apache-2.0
"""Check the recorded sample verdicts against the spec's own JSON Schemas.

test/fixtures/spec/verdicts.tsv records, for every sample file, whether the
official schema accepts it and which errors `ofs` reports. `beamtalk test`
holds `ofs` to that file. This script holds check-jsonschema to it, so the two
are compared on every sample. Where they disagree, the file must give a reason.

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
    (r"imports/[^/]+\.yaml", "import"),
    (r"benchmarks/[^/]+/suite\.yaml", "benchmark-suite"),
    (r"benchmarks/[^/]+/tasks/[^/]+\.yaml", "benchmark-task"),
]


def kind_of(name):
    _tree, _, inner = name.partition("/")
    return next((kind for pattern, kind in KINDS if re.fullmatch(pattern, inner)), None)


def yaml_text(path):
    text = path.read_text(encoding="utf-8")
    if path.suffix != ".md":
        return text
    match = re.match(r"---\n(.*?)^---$", text, re.S | re.M)
    return match.group(1) or "{}\n"


def invalid_files(kind, names, tmp):
    """The files among `names` that the schema for `kind` rejects."""
    copies = {}
    for i, name in enumerate(names):
        copy = tmp / f"{kind}-{i}.yaml"
        copy.write_text(yaml_text(SAMPLES / name), encoding="utf-8")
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
        sys.exit(f"check-jsonschema could not parse a sample: {report['parse_errors']}")
    return {copies[error["filename"]] for error in report.get("errors", [])}


def main():
    by_kind = {}
    for path in sorted(p for p in SAMPLES.rglob("*") if p.is_file()):
        name = path.relative_to(SAMPLES).as_posix()
        if kind_of(name):
            by_kind.setdefault(kind_of(name), []).append(name)
    samples = {name for names in by_kind.values() for name in names}

    with tempfile.TemporaryDirectory() as tmp:
        invalid = set()
        for kind, names in by_kind.items():
            invalid |= invalid_files(kind, names, pathlib.Path(tmp))

    problems, listed = [], set()
    for line in (SPEC / "verdicts.tsv").read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        name, schema, ofs, reason = line.split("\t")
        listed.add(name)
        if name not in samples:
            problems.append(f"{name}: listed, but there is no such sample")
            continue
        actual = "invalid" if name in invalid else "valid"
        if actual != schema:
            problems.append(f"{name}: recorded as {schema}, but the schema says {actual}")
        agree = (ofs == "ok") == (actual == "valid")
        if agree and reason != "-":
            problems.append(f"{name}: has a reason, but ofs and the schema agree")
        if not agree and reason == "-":
            problems.append(f"{name}: ofs and the schema disagree, with no reason given")
    problems += [f"{name}: not listed in verdicts.tsv" for name in sorted(samples - listed)]

    for problem in problems:
        print(problem, file=sys.stderr)
    print(f"{len(samples)} samples, {len(invalid)} rejected by the schemas, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
