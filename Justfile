# Copyright 2026 ofs authors
# SPDX-License-Identifier: Apache-2.0

# Standard Beamtalk project targets.
# See: https://beamtalk.dev/docs/tooling

# Build the project
build:
    beamtalk build

# Run the test suite
test:
    beamtalk test

# Check a factory directory (give an absolute path)
check dir:
    beamtalk run FactoryCheck main: "{{dir}}"

# The exit status of `check`: 0 for a valid factory, 1 for one with failures
check-exit:
    beamtalk run FactoryCheck main: test/fixtures/spec/samples/blueprint
    beamtalk run FactoryCheck main: test/fixtures/spec/samples/broken >/dev/null; test $? -eq 1

# Compare the recorded sample verdicts with the spec's own JSON Schemas
# (needs check-jsonschema: pipx install check-jsonschema)
cross-check:
    python3 scripts/cross_check.py

# Check formatting
fmt:
    beamtalk fmt-check

# Format in place
fmt-fix:
    beamtalk fmt

# Lint source files
lint:
    beamtalk lint

# Remove build artifacts
clean:
    rm -rf _build

# Full CI check (fmt + lint + build + test)
ci: fmt lint build test

# Tag a release from beamtalk.toml version
release:
    #!/usr/bin/env bash
    set -euo pipefail
    version=$(grep '^version' beamtalk.toml | head -1 | sed 's/.*= *"\(.*\)"/\1/')
    git tag "v${version}"
    echo "Tagged v${version}"

# Push release tags to origin
publish:
    git push origin --tags
