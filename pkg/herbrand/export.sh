#!/bin/sh
# Exports Herbrand from argus's tree as a package of its own.
#
#   pkg/herbrand/export.sh PACKAGE_DIR [ARGUS_DIR]
#
# What leaves argus is what its tip commit holds (never the working tree):
# lib/herbrand, the `:herbrand` Mix compiler and `mix herbrand.nominal`, the
# tests that need no engine (test/herbrand), docs/herbrand and the licence.
# What is the package's own (mix.exs, the formatter, README, changelog, CI)
# is under template/ beside this script, taken from the same commit and laid
# over it. ARGUS_DIR is the checkout this script is in unless another is
# named.
#
# The first run makes PACKAGE_DIR a git repository whose first commit names
# the argus commit it was taken from. A later run replaces the tree with the
# export of argus's tip then, and commits what changed, naming that commit.
# Nothing is pushed or published.
set -eu

if [ $# -lt 1 ]; then
  echo "usage: export.sh PACKAGE_DIR [ARGUS_DIR]" >&2
  exit 64
fi

here=$(cd "$(dirname "$0")" && pwd)
package=$1
argus=${2:-$(git -C "$here" rev-parse --show-toplevel)}
template=pkg/herbrand/template

rev=$(git -C "$argus" rev-parse HEAD)
short=$(git -C "$argus" rev-parse --short HEAD)

if [ -n "$(git -C "$argus" status --porcelain)" ]; then
  echo "export.sh: $argus has uncommitted changes; the export is of its tip commit $short, without them" >&2
fi

staging=$(mktemp -d "${TMPDIR:-/tmp}/herbrand-export.XXXXXX")
own=$(mktemp -d "${TMPDIR:-/tmp}/herbrand-template.XXXXXX")
trap 'rm -rf "$staging" "$own"' EXIT

git -C "$argus" archive "$rev" \
  lib/herbrand.ex lib/herbrand \
  lib/mix/tasks/compile.herbrand.ex lib/mix/tasks/herbrand.nominal.ex \
  test/herbrand docs/herbrand LICENSE |
  tar -x -C "$staging"

# The package's own files, the lock among them once there is one.
if ! git -C "$argus" cat-file -e "$rev:$template"; then
  echo "export.sh: argus $short holds no $template" >&2
  exit 1
fi

git -C "$argus" archive "$rev" "$template" | tar -x -C "$own"
(cd "$own/$template" && tar -c .) | tar -x -C "$staging"

# The exported tests need nothing of argus. argus's boundary test holds the
# same of them, and of the library's compiled modules.
if grep -rlE '\bArgus\b' "$staging/test"; then
  echo "export.sh: an exported test names Argus" >&2
  exit 1
fi

mkdir -p "$package"

if [ -d "$package/.git" ]; then
  first=false
else
  git -C "$package" init -q -b main
  first=true
fi

# Replace the tracked tree: what the export no longer holds is removed, and
# what a build left behind (_build, deps, the PLTs, doc) is not touched.
git -C "$package" ls-files -z | (cd "$package" && xargs -0 rm -f)
(cd "$staging" && tar -c .) | tar -x -C "$package"

git -C "$package" add -A

if git -C "$package" diff --cached --quiet; then
  echo "export.sh: $package already holds argus $short"
  exit 0
fi

if $first; then
  subject="[herbrand] import Herbrand from argus $short"
  body="Herbrand was built inside argus (https://github.com/QuinnWilton/argus), which
keeps the history of every change before this one. This is its tree at argus
commit

    $rev

lib/herbrand, the \`:herbrand\` Mix compiler and \`mix herbrand.nominal\`, the
tests that need no engine, and docs/herbrand, exported unchanged by
export.sh, with the package's own files (mix.exs, the formatter, README,
changelog, CI) beside them."
else
  subject="[herbrand] export from argus $short"
  body="The tree at argus commit

    $rev

exported by export.sh."
fi

# The commit is the script's: it says the argus commit it is of, and
# names no author or session of its own, which would be whoever last
# edited this file and not whoever ran it.
git -C "$package" commit -q -F - <<MESSAGE
$subject

$body
MESSAGE

git -C "$package" log --oneline -1
