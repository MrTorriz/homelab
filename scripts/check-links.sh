#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# check-links.sh — verify relative links in tracked Markdown files
#
#   1. Every `](path)` and `<img src="path">` outside fenced code blocks
#      must resolve to an existing file, relative to the .md file.
#      http(s):, mailto: and pure #anchors are skipped; #fragments are
#      stripped before the existence test.
#   2. Every file under docs/img/ must be referenced from some .md file.
#      social-preview.* is exempt: it is uploaded in the repository settings
#      as GitHub's link preview, so no page shows it.
# Exit 1 with a list of failures. Run from the repo root (CI does).
# Works with both GNU and BSD userland.
# ─────────────────────────────────────────────────────────────
set -uo pipefail

fail=0
root=$(pwd -P)
referenced=$'\n'

# absolute <existing path>: resolves .. without GNU realpath
absolute() {
  if [[ -d "$1" ]]; then
    (cd "$1" && pwd -P)
  else
    printf '%s/%s\n' "$(cd "$(dirname "$1")" && pwd -P)" "$(basename "$1")"
  fi
}

while IFS= read -r md; do
  dir=$(dirname "$md")
  # strip fenced blocks, then pull link/img targets one per line
  while IFS= read -r target; do
    case "$target" in
      ''|http://*|https://*|mailto:*|\#*) continue ;;
    esac
    target="${target%%#*}"
    if [[ ! -e "$dir/$target" ]]; then
      echo "BROKEN  $md -> $target"
      fail=1
    else
      path=$(absolute "$dir/$target")
      referenced+="${path#"$root"/}"$'\n'
    fi
  done < <(awk '/^```/{f=!f; next} !f' "$md" \
           | grep -oE '\]\([^) ]+\)|<img[^>]+src="[^"]+"' \
           | sed -E 's/^\]\(([^)]+)\)$/\1/; s/^<img.*src="([^"]+)".*$/\1/')
done < <(git ls-files '*.md')

while IFS= read -r img; do
  [[ "$img" == docs/img/social-preview.* ]] && continue
  if [[ "$referenced" != *$'\n'"$img"$'\n'* ]]; then
    echo "ORPHAN  $img (not referenced from any .md)"
    fail=1
  fi
done < <(git ls-files 'docs/img/*')

(( fail == 0 )) && echo "check-links: OK"
exit "$fail"
