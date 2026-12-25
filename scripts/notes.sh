#!/bin/sh
# Prints what CHANGELOG.md says about a version; fails if it says nothing.
#   scripts/notes.sh 1.12.0
set -eu
notes="$(awk -v v="## $1" '$0 == v { on = 1; next } /^## / { on = 0 } on' "$(dirname "$0")/../CHANGELOG.md")"
[ -n "$notes" ] || { echo "CHANGELOG.md has no section for $1." >&2; exit 1; }
printf '%s\n' "$notes" | sed '/./,$!d'
