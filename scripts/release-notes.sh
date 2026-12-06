#!/usr/bin/env bash
#
# Prints release notes for a version: its CHANGELOG section plus install steps.
#
#   scripts/release-notes.sh v0.8.0
#
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:?usage: release-notes.sh <version>}"
version="${version#v}"

awk -v v="$version" '
  /^## \[/ { if (found) exit; if (index($0, "[" v "]")) { found = 1; next } }
  found { print }
' CHANGELOG.md

cat <<'NOTES'

### Install

Unzip and move **Cadence.app** to Applications. Cadence is not notarized; on first launch right-click the app and choose **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Cadence.app
```

Requires macOS 14 or later. Universal: Apple silicon and Intel.
NOTES
