#!/usr/bin/env bash
# Resolve every relative markdown link in the repo and report the ones that do not exist.
cd /mnt/c/Users/rahul/OneDrive/Documents/GitHub/DockerPractice || exit 1
bad=0
while IFS= read -r f; do
  d=$(dirname "$f")
  grep -oE '\]\([^)#]+\)' "$f" | sed 's/^](//; s/)$//' | while IFS= read -r link; do
    case "$link" in http*|mailto:*) continue ;; esac
    target="$d/${link%%#*}"
    [ -e "$target" ] || echo "MISSING  $f -> $link"
  done
done < <(find . -name '*.md' -not -path './node_modules/*')
echo "done"
