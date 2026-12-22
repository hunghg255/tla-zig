#!/usr/bin/env bash
# Runs every model listed in an expected.txt and checks the exit status.
# With TLA2TOOLS_JAR set, each model runs on both engines, which must agree,
# except models marked `native` (the TLA+ translation can't handle them yet)
# or `native-release` (also built with --release: large states).
set -u
cd "$(dirname "$0")/.."
bin=./zig-out/bin/tla-zig
engine=native
if [ -n "${TLA2TOOLS_JAR:-}" ]; then engine=both; fi
fail=0
dirs="tests/models tests/tlaplus tests/realworld examples"
while read -r name want only; do
  case "$name" in ''|'#'*) continue ;; esac
  e=$engine
  flags=""
  case "${only:-}" in
    native) e=native ;;
    native-release) e=native; flags=--release ;;
  esac
  for dir in $dirs; do
    [ -f "$dir/$name.zig" ] || continue
    out=$("$bin" --engine "$e" $flags "$dir/$name.zig" 2>&1)
    got=$?
    if [ "$got" != "$want" ]; then
      echo "FAIL $dir/$name.zig: exit $got, want $want"
      echo "$out" | tail -20
      fail=1
    else
      echo "ok   $dir/$name.zig ($(echo "$out" | grep -E '^Both engines|^Model checking|^Error:' | head -1))"
    fi
  done
done < <(for d in $dirs; do cat "$d/expected.txt"; done)
exit $fail
