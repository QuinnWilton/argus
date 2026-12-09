#!/usr/bin/env bash
# The argus gate, once, at the tip of a branch.
#
#   dev/gate.sh [--fast] OUT_DIR [STEP...]
#
# Every step runs in the order below, whatever the others did, and writes
# its log to OUT_DIR/<step>.log and a line
#
#   <step> exit <code> <seconds>s <short rev>
#
# to OUT_DIR/summary, which ends with `done`. The gate exits 1 when a step
# failed. With --fast only the fast check runs (format, compile, prod,
# credo, dialyzer, genrules, docs); with steps named, only those, still in
# the gate's order: a step that failed is fixed, committed and run again
# into the same OUT_DIR, whose summary gains its line.
#
# The steps: format, compile, prod, credo, dialyzer, genrules, docs, suite,
# suite_without_scenarios, scenarios_full, parity, toolchains, export,
# seeds, faults, milestone, floor.
#
# With no step named, the gate runs the fast check, the suite on the
# current toolchain, the steps only a desk runs (scenarios_full,
# toolchains, faults, milestone) and export, which faults runs in. It
# leaves out parity and floor, which CI runs on every push
# (.github/workflows/ci.yml), seeds, which CI runs nightly (seeds.yml),
# and suite_without_scenarios, the suite a second time, which is named
# after a change to how tests share state.
#
# What differs between machines is read from the environment:
#
#   ARGUS_GATE_ENV            A file sourced before anything runs, for what
#                             a machine needs set around every mix command.
#   ARGUS_GATE_SEED           The suite's seed (20261116).
#   ARGUS_GATE_SUITE_ARGS     Further arguments to the suite's `mix test`
#                             (CI's `--max-cases`).
#   ARGUS_GATE_BASE           The commit the milestone report compares the
#                             tip to (df838106).
#   ARGUS_CORPUS_JOBS         The checkouts the milestone report analyzes
#                             side by side (8).
#   ARGUS_GATE_EXPORT         Where Herbrand is exported (OUT_DIR/export/herbrand).
#   ARGUS_GATE_SEEDS          The seeds the export's suite runs at.
#   ARGUS_GATE_FLOOR_OTP      The floor's Erlang, as asdf names it (28.3).
#   ARGUS_GATE_FLOOR_ELIXIR   The floor's Elixir, as asdf names it (1.19.4-otp-28).
#   ARGUS_GATE_FLOOR_STORE    The floor suite's blob store (argus-gate-floor-store
#                             under TMPDIR: never in the store runs share).
#   ARGUS_GATE_ECHO           Set to 1, a step's log is also printed as it
#                             is written, which is what CI shows.
set -u

all_steps="format compile prod credo dialyzer genrules docs suite suite_without_scenarios scenarios_full parity toolchains export seeds faults milestone floor"
default_steps="format compile prod credo dialyzer genrules docs suite scenarios_full toolchains export faults milestone"
fast_steps="format compile prod credo dialyzer genrules docs"

usage() {
  echo "usage: dev/gate.sh [--fast] OUT_DIR [STEP...]" >&2
  echo "steps: $all_steps" >&2
  exit 64
}

# Whether the first argument is one of the words that follow it.
member() {
  local wanted=$1 word
  shift
  for word in "$@"; do
    [ "$word" = "$wanted" ] && return 0
  done
  return 1
}

fast=false
if [ "${1:-}" = "--fast" ]; then
  fast=true
  shift
fi

[ $# -ge 1 ] || usage
case $1 in
  -*) usage ;;
esac

out_arg=$1
shift

# A step misspelled is refused before anything runs: skipped in silence, it
# would read in the summary as a gate that passed.
# shellcheck disable=SC2086
for name in "$@"; do
  if ! member "$name" $all_steps; then
    echo "gate.sh: no step named $name" >&2
    usage
  fi
done

if $fast && [ $# -gt 0 ]; then
  echo "gate.sh: --fast names its own steps; give it or steps, not both" >&2
  usage
fi

if $fast; then
  selected=$fast_steps
elif [ $# -gt 0 ]; then
  selected=$*
else
  selected=$default_steps
fi

# The repository is the one this script is in, wherever it is run from.
root=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1

if [ "$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" != "$root" ]; then
  echo "gate.sh: $root is not the top of a git checkout" >&2
  exit 1
fi

# The tree's state is read before OUT_DIR is made, so that the gate's own
# directory is never what makes a tree dirty.
tip=$(git -C "$root" rev-parse HEAD) || exit 1
status=$(git -C "$root" status --porcelain) || exit 1

# Logs inside the checkout would make the next run's tree dirty, and the
# export would put a second Mix project under the formatter and credo.
# Asked of the path as given before the directory is made, so that a refusal
# leaves nothing behind, and of where it really is once it exists.
outside() {
  case $1/ in
    "$root"/*)
      if ! git -C "$root" check-ignore -q "$1" 2>/dev/null; then
        echo "gate.sh: OUT_DIR ($1) is inside the checkout and not ignored by it; name a directory outside" >&2
        return 1
      fi
      ;;
  esac
}

case $out_arg in
  /*) outside "$out_arg" || exit 64 ;;
  *) outside "$(pwd -P)/$out_arg" || exit 64 ;;
esac

mkdir -p "$out_arg" || exit 1
out=$(cd "$out_arg" && pwd -P) || exit 1
outside "$out" || exit 64

echo "$tip" > "$out/tip"
printf '%s' "${status:+$status
}" > "$out/status"

if [ -n "$status" ]; then
  echo dirty > "$out/tree"
  echo "gate.sh: the tree differs from its tip $(git -C "$root" rev-parse --short HEAD), and the gate is of a commit; commit or remove:" >&2
  echo "$status" >&2
  exit 2
fi

echo clean > "$out/tree"

if [ -n "${ARGUS_GATE_ENV:-}" ]; then
  if [ ! -f "$ARGUS_GATE_ENV" ]; then
    echo "gate.sh: ARGUS_GATE_ENV names $ARGUS_GATE_ENV, which is not a file" >&2
    exit 1
  fi
  # shellcheck disable=SC1090
  . "$ARGUS_GATE_ENV"
fi

seed=${ARGUS_GATE_SEED:-20261116}
suite_args=${ARGUS_GATE_SUITE_ARGS:-}
base=${ARGUS_GATE_BASE:-df838106}
corpus_jobs=${ARGUS_CORPUS_JOBS:-8}
package=${ARGUS_GATE_EXPORT:-$out/export/herbrand}
seeds=${ARGUS_GATE_SEEDS:-707060 833996 959605 22 $(seq 1 40)}
floor_otp=${ARGUS_GATE_FLOOR_OTP:-28.3}
floor_elixir=${ARGUS_GATE_FLOOR_ELIXIR:-1.19.4-otp-28}
floor_store=${ARGUS_GATE_FLOOR_STORE:-${TMPDIR:-/tmp}/argus-gate-floor-store}

# Every step names its Mix environment: CI sets MIX_ENV for a whole
# workflow, and a step must mean the same there as on a desk.

step_format() {
  MIX_ENV=dev mix format --check-formatted
}

step_compile() {
  MIX_ENV=dev mix compile --warnings-as-errors --force
}

# What a project that depends on argus builds: lib alone, naming nothing
# under dev.
step_prod() {
  MIX_ENV=prod mix compile --warnings-as-errors --force
}

step_credo() {
  MIX_ENV=dev mix credo --strict
}

step_dialyzer() {
  MIX_ENV=dev mix dialyzer
}

step_genrules() {
  MIX_ENV=dev mix argus.gen.rules --check
}

# A warning of the documentation's build fails the step: ExDoc prints one
# and exits 0.
step_docs() {
  local text code
  text=$(MIX_ENV=dev mix docs 2>&1)
  code=$?
  echo "$text"
  [ $code = 0 ] && ! echo "$text" | grep -q "warning"
}

# The machine's load before and after, for reading a slow run's log.
suite() {
  local code
  uptime
  # shellcheck disable=SC2086
  MIX_ENV=test mix test --include identity_verify --seed "$seed" $suite_args "$@"
  code=$?
  uptime
  return $code
}

step_suite() {
  suite
}

# The hand-written tests alone must hold too: a test that passes only
# because a scenario ran before it is not independent.
step_suite_without_scenarios() {
  suite --exclude scenarios
}

step_scenarios_full() {
  MIX_ENV=test mix test test/kinds/scenarios_test.exs --include scenarios_full
}

step_parity() {
  MIX_ENV=test mix test --only parity
}

# The fixtures and the scenarios compiled by the other toolchain, through
# asdf: both toolchains are installed where this runs.
step_toolchains() {
  MIX_ENV=test mix test --only toolchains
}

# Herbrand exported from the tip as a package of its own, into a directory
# made anew so that nothing of an earlier export's build answers for this
# one, and its suite there.
step_export() {
  rm -rf "$package" &&
    mkdir -p "$package" &&
    "$root/pkg/herbrand/export.sh" "$package" "$root" &&
    cd "$package" &&
    mix deps.get &&
    MIX_ENV=test mix compile --warnings-as-errors &&
    MIX_ENV=test mix test
}

# The steps that run in the export need it made by this gate, at this tip.
in_export() {
  if [ ! -f "$package/mix.exs" ]; then
    echo "gate.sh: no export at $package; run the export step first (same OUT_DIR)"
    return 1
  fi
  cd "$package" || return 1
}

# The export's suite once at each seed: a failing seed keeps its log
# (OUT_DIR/seed-<seed>.log).
step_seeds() {
  local failed=0 seed_log code
  in_export || return 1
  # shellcheck disable=SC2086
  for one in $seeds; do
    seed_log=$out/seed-$one.log
    MIX_ENV=test mix test --seed "$one" > "$seed_log" 2>&1
    code=$?
    echo "seed $one exit $code $(grep '^Result' "$seed_log")"
    if [ $code = 0 ]; then rm "$seed_log"; else failed=1; fi
  done
  return $failed
}

# The faults script edits lib/, which is why it runs in the export and
# never here.
step_faults() {
  in_export || return 1
  elixir test/herbrand/support/faults.exs
}

# A report for a person to judge: it fails when it cannot be made, never
# because something moved.
step_milestone() {
  ARGUS_CORPUS_JOBS=$corpus_jobs MIX_ENV=test mix argus.corpus milestone --base "$base"
}

# The floor toolchain's suite, in the default build: a build path of its
# own breaks the tests that compile projects. It leaves the build compiled
# by the floor's Elixir, so it is the last step. Its store is its own: the
# suite's default store is named by the build path, which the floor shares
# with the current toolchain.
step_floor() {
  mkdir -p "$floor_store" || return 1
  # shellcheck disable=SC2086
  ASDF_ERLANG_VERSION=$floor_otp ASDF_ELIXIR_VERSION=$floor_elixir \
    ARGUS_TEST_STORE=$floor_store MIX_ENV=test mix test $suite_args
}

failed=0

# A step runs in a subshell, at the repository's top: what it sets or where
# it goes is not the next step's.
run() {
  local name=$1 start code
  start=$(date +%s)

  if [ "${ARGUS_GATE_ECHO:-}" = 1 ]; then
    (cd "$root" && "step_$name") 2>&1 | tee "$out/$name.log"
    code=${PIPESTATUS[0]}
  else
    (cd "$root" && "step_$name") > "$out/$name.log" 2>&1
    code=$?
  fi

  echo "$name exit $code $(($(date +%s) - start))s $(git -C "$root" rev-parse --short HEAD)" |
    tee -a "$out/summary"

  [ "$code" = 0 ] || failed=1
}

# In the gate's order, whatever order the steps were named in: floor stays
# last.
# shellcheck disable=SC2086
for name in $all_steps; do
  if member "$name" $selected; then run "$name"; fi
done

echo done >> "$out/summary"
exit $failed
