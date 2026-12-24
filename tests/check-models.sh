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
dirs="tests/models tests/tlaplus tests/realworld examples"

# check <dir> <name> <exit status> [engine]
check() {
  local file="$1/$2.zig" want=$3 e=$engine flags="" out got
  case "${4:-}" in
    native) e=native ;;
    native-release) e=native; flags=--release ;;
  esac
  out=$("$bin" --engine "$e" $flags "$file" 2>&1)
  got=$?
  if [ "$got" != "$want" ]; then
    echo "FAIL $file: exit $got, want $want"
    echo "$out" | tail -20
    return 1
  fi
  echo "ok   $file ($(echo "$out" | grep -E '^Both engines|^Model checking|^Error:' | head -1))"
}
export bin engine
export -f check

# One model per core at a time.
jobs=()
for d in $dirs; do
  while read -r name want only; do
    case "$name" in ''|'#'*) continue ;; esac
    jobs+=("$d" "$name" "$want" "${only:--}")
  done < "$d/expected.txt"
done
out=$(printf '%s\0' "${jobs[@]}" | xargs -0 -n 4 -P "$(getconf _NPROCESSORS_ONLN)" bash -c 'check "$@" || exit 1' check)
status=$?
echo "$out"
want=$((${#jobs[@]} / 4))
got=$(grep -c '^ok ' <<<"$out")
echo "$got of $want models as expected."
[ "$status" = 0 ] && [ "$got" = "$want" ]
