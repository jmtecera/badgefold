#!/bin/sh
# Optional Git history export. Export only the reviewed main branch.
set -eu
cd "$(dirname "$0")/.."
if ! git rev-parse --verify --quiet 'refs/heads/main^{commit}' >/dev/null ||
   [ "$(git branch --show-current)" != main ] || [ -n "$(git status --porcelain)" ]; then
    echo "A Git bundle needs a clean, committed main branch. Use make archive to preview current files." >&2
    exit 1
fi
mkdir -p dist
git bundle create dist/badgefold.bundle refs/heads/main HEAD
git bundle verify dist/badgefold.bundle
