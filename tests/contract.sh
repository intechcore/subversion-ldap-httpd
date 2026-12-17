#!/usr/bin/env bash
# Contract coverage: every feature and every configuration path that the
# README promises must be exercised by a test.
#
#   - each bullet under "## Features" appears in a "# Contract: <bullet>"
#     comment next to the test that exercises it
#   - each path in the "## Configuration" table is used by the integration
#     setup in tests/integration/docker-compose.yml
#
# Prints every item and exits non-zero if one is not covered.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
README="$ROOT/README.md"
COMPOSE="$ROOT/tests/integration/docker-compose.yml"
total=0
missing=0

# section <heading>: the lines between "## <heading>" and the next "## ".
section() {
    awk -v heading="## $1" '$0 == heading { found = 1; next } found && /^## / { exit } found' "$README"
}

check() {
    total=$((total + 1))
    if "$@"; then
        echo "  covered  $item"
    else
        echo "  MISSING  $item"
        missing=$((missing + 1))
    fi
}

[[ -r $README ]] || { echo "Cannot read $README" >&2; exit 1; }

# The text after "# Contract: " of every contract comment, one per line.
contracts=$( (grep -rhoE -- '# Contract: .*' "$ROOT/tests/integration" || true) | sed 's/^# Contract: //; s/[[:space:]]*$//')

feature_tested() { grep -qxF -- "$feature" <<< "$contracts"; }
path_used() { [[ -n $prefix ]] && grep -qF -- "$prefix" "$COMPOSE"; }

features=$(section Features | sed -n 's/^- //p')
# shellcheck disable=SC2016  # backticks are literal in the sed pattern
paths=$(section Configuration | sed -n 's/^| `\([^`]*\)` |.*/\1/p')
if [[ -z $features || -z $paths ]]; then
    echo "README has no items under ## Features or ## Configuration" >&2
    exit 1
fi

while IFS= read -r feature; do
    item="feature: $feature"
    check feature_tested
done <<< "$features"

while IFS= read -r path; do
    prefix=${path%%\**}
    item="path: $path"
    check path_used
done <<< "$paths"

echo "$((total - missing)) of $total contract items covered"
[[ $missing -eq 0 ]]
