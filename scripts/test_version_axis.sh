#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
GUARD="$ROOT_DIR/scripts/check_version_axis.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

make_fixture() {
    local lock_version="$1"
    local fixture="$TMP_DIR/$lock_version"
    mkdir -p "$fixture/module" "$fixture/magisk"
    cat > "$fixture/module/Cargo.toml" <<'EOF'
[package]
name = "mipush_zygisk"
version = "1.1.6"
edition = "2021"
EOF
    cat > "$fixture/module/Cargo.lock" <<EOF
version = 4

[[package]]
name = "mipush_zygisk"
version = "$lock_version"
EOF
    cat > "$fixture/magisk/module.prop" <<'EOF'
version=v1.1.6
versionCode=25
EOF
    printf '%s\n' "$fixture"
}

consistent="$(make_fixture 1.1.6)"
bash "$GUARD" "$consistent" >/dev/null

stale="$(make_fixture 1.1.5)"
if bash "$GUARD" "$stale" >"$TMP_DIR/stale.out" 2>&1; then
    echo "FAIL: stale Cargo.lock fixture unexpectedly passed" >&2
    exit 1
fi
grep -F "Cargo.lock mipush_zygisk version '1.1.5' does not match Cargo.toml '1.1.6'" "$TMP_DIR/stale.out" >/dev/null

echo "PASS: version-axis guard catches Cargo.lock drift"
