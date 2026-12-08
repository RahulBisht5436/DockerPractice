#!/bin/sh
# Small-file I/O benchmark for exercise 3.
# Usage (inside a container): sh /bench/io-bench.sh /path/to/target/dir [file-count]
# It writes N small files, reads them all back, then deletes them, and prints the time for each phase.
set -eu

TARGET="${1:?usage: io-bench.sh TARGET_DIR [FILE_COUNT]}"
COUNT="${2:-3000}"

# BusyBox `date` has no %N, so read the kernel uptime clock (10 ms resolution) instead.
now_ms() { awk '{ printf "%d", $1 * 1000 }' /proc/uptime; }

mkdir -p "$TARGET/bench"
rm -rf "${TARGET:?}/bench/"*

t0=$(now_ms)
i=0
while [ "$i" -lt "$COUNT" ]; do
  echo "line $i" > "$TARGET/bench/f$i.txt"
  i=$((i + 1))
done
t1=$(now_ms)
cat "$TARGET"/bench/*.txt > /dev/null
t2=$(now_ms)
rm -rf "${TARGET:?}/bench"
t3=$(now_ms)

printf 'target=%-12s files=%s write=%sms read=%sms delete=%sms\n' \
  "$TARGET" "$COUNT" "$((t1 - t0))" "$((t2 - t1))" "$((t3 - t2))"
