#!/bin/bash
# Prints the version to build: the one saved in project.yml, or the git tag's when they differ.
# "git describe" tells a build past a release apart from the release itself:
# 1.3.2 on the tagged commit, 1.3.2-2-g1a2b3c4 two commits later, 1.3.2-dirty with uncommitted changes.
set -euo pipefail
cd "$(dirname "$0")/.."

saved=$(sed -nE 's/^ *MARKETING_VERSION: "(.*)"/\1/p' project.yml)
described=$(git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null || true)
described=${described#v}

if [[ -n "$described" && "$described" != "$saved" ]]; then
    echo "$described"
else
    echo "$saved"
fi
