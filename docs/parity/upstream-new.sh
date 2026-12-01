#!/usr/bin/env bash
# Lists upstream getpaseo/paseo commits after the triage watermark in UPSTREAM.md
# that touch client code. Run from the repo root. --files also lists changed paths.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

DOC=docs/parity/UPSTREAM.md
PATHS=(packages/app packages/protocol packages/client packages/expo-two-way-audio packages/highlight packages/react-native-enriched-markdown)

LINE=$(grep -m1 '^Triaged through:' "$DOC" || true)
[ -n "$LINE" ] || { echo "no 'Triaged through:' line in $DOC" >&2; exit 1; }
read -r _ _ WM WM_DATE <<<"$(tr -d '()' <<<"$LINE")"

# A full clone must not use --shallow-since: it would turn the clone shallow and hide its history.
if [ "$(git rev-parse --is-shallow-repository)" = true ]; then
  SINCE=$(date -d "$WM_DATE - 2 days" +%F 2>/dev/null || date -j -v-2d -f %F "$WM_DATE" +%F)
  git fetch --shallow-since="$SINCE" paseo main
else
  git fetch paseo main
fi

TIP=$(git rev-parse paseo/main)
git merge-base --is-ancestor "$WM" "$TIP" || { echo "watermark $WM is not on paseo/main" >&2; exit 1; }

git log --reverse --format='%h %as %s' "$WM..$TIP" -- "${PATHS[@]}" | while read -r SHA REST; do
  echo "$SHA $REST"
  if [ "${1:-}" = --files ]; then
    git diff-tree --no-commit-id --name-only -r "$SHA" -- "${PATHS[@]}" | sed 's/^/    /'
  fi
done
echo "$(git rev-list --count "$WM..$TIP" -- "${PATHS[@]}") client commits since $WM"
echo "Candidate watermark: $(git log -1 --format='%h (%as)' "$TIP")"
