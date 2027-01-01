#!/bin/bash
# Run one Go package's tests in N parallel processes: test-go.sh <dir> <N>
# The suites mostly wait on timers, so this is several times faster than
# `go test` and every test still runs exactly once.
set -uo pipefail
cd "$1" && n=$2
tmp=$(mktemp -d) && trap 'rm -rf "$tmp"' EXIT
go test -c -o "$tmp/t" . && "$tmp/t" -test.list '.*' | grep -E '^(Test|Example|Fuzz)' > "$tmp/all" || exit 1
pids=()
for ((i = 0; i < n; i++)); do
  names=$(awk -v n="$n" -v i="$i" 'NR % n == i' "$tmp/all" | paste -sd'|' -)
  [ -z "$names" ] && continue
  "$tmp/t" -test.timeout 9m -test.v -test.run "^($names)\$" > "$tmp/$i.log" 2>&1 & pids+=($!)
done
failed=0
for p in "${pids[@]}"; do wait "$p" || failed=1; done
cat "$tmp"/*.log > "$tmp/log"
c() { grep -c "^--- $1" "$tmp/log"; }
echo "$(basename "$PWD"): $(wc -l < "$tmp/all" | tr -d ' ') tests, $(c PASS) passed, $(c FAIL) failed, $(c SKIP) skipped"
[ $failed = 0 ] || { grep -B15 -E '^--- FAIL|^panic:' "$tmp/log"; exit 1; }
