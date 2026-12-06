#!/usr/bin/env bash
#
# Pushes Cadence to GitHub and tags a release. GitHub Actions then builds
# the app and publishes it on the Releases page.
#
#   scripts/publish.sh https://github.com/<user>/cadence.git   # first time
#   scripts/publish.sh                                          # later releases
#
# The version comes from Resources/Info.plist (CFBundleShortVersionString).
#
set -euo pipefail
cd "$(dirname "$0")/.."

remote_url="${1:-}"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
tag="v$version"

if ! git config user.name >/dev/null || ! git config user.email >/dev/null; then
    echo "error: set your git identity first:" >&2
    echo "  git config --global user.name  \"Your Name\"" >&2
    echo "  git config --global user.email \"you@example.com\"" >&2
    exit 1
fi

if [[ ! -d .git ]]; then
    git init -q -b main
fi

if ! git remote get-url origin >/dev/null 2>&1; then
    if [[ -z "$remote_url" ]]; then
        echo "error: no remote yet. Usage: scripts/publish.sh https://github.com/<user>/cadence.git" >&2
        exit 1
    fi
    git remote add origin "$remote_url"
fi

if ! grep -q "^## \[$version\]" CHANGELOG.md; then
    echo "error: CHANGELOG.md has no entry for $version" >&2
    exit 1
fi

if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    echo "error: $tag already exists. Bump CFBundleShortVersionString in Resources/Info.plist." >&2
    exit 1
fi

git add -A
if ! git diff --cached --quiet; then
    git commit -q -m "Release $tag"
fi

git tag -a "$tag" -m "Cadence $tag"
git push -u origin main
git push origin "$tag"

echo
echo "Pushed $tag. GitHub Actions is building the release:"
echo "  ${remote_url:-$(git remote get-url origin)}" | sed -e 's/\.git$//' -e 's/$/\/actions/'
