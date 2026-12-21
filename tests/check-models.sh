#!/usr/bin/env bash
# Runs every model in tests/models and examples/ and checks the exit status.
# With TLA2TOOLS_JAR set, each model runs on both engines, which must agree.
set -u
cd "$(dirname "$0")/.."
bin=./zig-out/bin/tla-zig
engine=native
if [ -n "${TLA2TOOLS_JAR:-}" ]; then engine=both; fi
fail=0
while read -r name want; do
  case "$name" in ''|'#'*) continue ;; esac
  for dir in tests/models examples; do
    [ -f "$dir/$name.zig" ] || continue
    out=$("$bin" --engine "$engine" "$dir/$name.zig" 2>&1)
    got=$?
    if [ "$got" != "$want" ]; then
      echo "FAIL $dir/$name.zig: exit $got, want $want"
      echo "$out" | tail -20
      fail=1
    else
      echo "ok   $dir/$name.zig ($(echo "$out" | grep -E '^Both engines|^Model checking|^Error:' | head -1))"
    fi
  done
done < <(cat tests/models/expected.txt examples/expected.txt)
exit $fail
