#!/usr/bin/env bash
# Checks what the command says and its exit status, for models that a plain
# pass or fail doesn't describe. With TLA2TOOLS_JAR set, also on TLC.
set -u
cd "$(dirname "$0")"
bin=../../zig-out/bin/tla-zig
jobs=()

# expect <status> <arguments> -- <text that must appear>...
expect() {
  local want=$1 args=() out got
  shift
  while [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  out=$("$bin" "${args[@]}" 2>&1)
  got=$?
  local ok=1 text
  [ "$got" = "$want" ] || { echo "FAIL ${args[*]}: exit $got, want $want"; ok=0; }
  for text in "$@"; do
    grep -qF -- "$text" <<<"$out" || { echo "FAIL ${args[*]}: doesn't say: $text"; ok=0; }
  done
  if [ $ok = 1 ]; then echo "ok   ${args[*]}"; else echo "$out" | head -40; return 1; fi
}

# Groups run at the same time. Runs of one model share its build folder, so
# they stay in one group.
group() {
  local commands
  commands=$(cat) # read now: a background job has no stdin
  (
    bad=0
    while read -r line; do eval "$line" </dev/null || bad=1; done <<<"$commands"
    exit $bad
  ) &
  jobs+=($!)
}

group <<'END'
expect 0 skipped.zig -- "4 actions (6 with arguments), 1 rule" "never calls set: it is generic" "never calls count: a parameter has no finite list" "never calls sum: it has more than 1000000" "Note: is_free only reads" "Note: no_one only reads" "Note: release never changed the state"
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 0 --engine tlc skipped.zig -- "never calls set: it is generic" "never calls count: a parameter has no finite list" "never calls sum: it has more than 1000000" "Note: is_free only reads" "Note: no_one only reads"
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 0 --engine both skipped.zig -- "Both engines agree"
expect 1 skipped.zig ../models/lost_update.zig rule_changes_state.zig -- "== ../models/lost_update.zig" "1 of 3 models passed." "failed: ../models/lost_update.zig"
END
group <<'END'
expect 1 ../models/value_actions.zig -- "State 3: <tryAcquire(1) returned false>"
expect 0 --explain skipped.zig -- "is_free(w: u1) - 2 argument lists" "Never called (3)" "TLA+ translation: ok"
expect 3 union_untagged.zig -- "has no tag, so its active field is unknown"
expect 3 --engine tlc union_untagged.zig -- "handle state of type"
expect 0 error_union_local.zig -- "4 distinct states"
expect 3 --engine tlc error_union_local.zig -- "handle the error of"
expect 0 pointer_kept.zig -- "3 distinct states"
expect 3 --engine tlc pointer_kept.zig -- "only its elements"
expect 0 many_paths.zig -- "4 distinct states" "No error has been found."
expect 3 --engine tlc many_paths.zig -- "too many paths"
expect 3 property_changes_state.zig -- "Error: Rule done changes the state."
expect 1 endless_recursion.zig -- "Error: go() panicked: segmentation fault" "State 2: <go()>" "State 3: <go()> panics" "Where it panicked:"
expect 0 deep_recursion.zig -- "No error has been found."
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 2 --engine tlc deep_recursion.zig -- "this recursion goes deeper than the TLA+ translation follows"
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 2 --engine both deep_recursion.zig -- "so the answers are not compared"
END
group <<'END'
expect 1 --call-timeout 1 endless_loop.zig -- "Error: go() did not return after 1 s" "State 1: <Initial predicate>" "State 2: <go()>" "State 3: <go()> does not return"
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 1 --engine both --call-timeout 1 endless_loop.zig -- "Both engines agree: the code panics, after 2 states."
END
group <<'END'
expect 0 deadlock.zig -- "No error has been found."
expect 1 --deadlock deadlock.zig -- "Error: Deadlock reached" "State 3: <step("
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 0 --engine both deadlock.zig -- "Both engines agree: no error"
[ -z "${TLA2TOOLS_JAR:-}" ] || expect 1 --engine both --deadlock deadlock.zig -- "Both engines agree: a deadlock, after 3 states."
END
fail=0
[ ${#jobs[@]} = 4 ] || fail=1
for j in "${jobs[@]}"; do wait "$j" || fail=1; done
exit $fail
