#!/usr/bin/env bash
# Guard the Zygisk module's update channel.
#
# The channel is owned by the framework release: this repo builds the zips and
# the framework attaches mipush-zygisk-update.json next to them. A separate
# release here would publish a second, competing artifact set, so the only thing
# this repo has to keep intact is the updateJson line that gets baked into every
# shipped module.prop.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"
MODULE_PROP="$PROJECT_ROOT/magisk/module.prop"

EXPECTED="https://gitlab.com/magisk3171/MiPushFramework/-/releases/permalink/latest/downloads/mipush/mipush-zygisk-update.json"

fail=0
declared="$(sed -nE 's/^updateJson=(.*)/\1/p' "$MODULE_PROP")"

if [[ -z "$declared" ]]; then
    echo "FAIL: magisk/module.prop has no updateJson line; installed modules would never see a release" >&2
    fail=1
elif [[ "$(printf '%s\n' "$declared" | wc -l)" -ne 1 ]]; then
    echo "FAIL: magisk/module.prop declares updateJson more than once" >&2
    fail=1
elif [[ "$declared" != "$EXPECTED" ]]; then
    echo "FAIL: updateJson is '$declared', expected the framework release permalink '$EXPECTED'" >&2
    fail=1
fi

if (( fail != 0 )); then
    echo "Zygisk update channel check failed." >&2
    exit 1
fi

echo "PASS: Zygisk update channel points at the framework release manifest"
