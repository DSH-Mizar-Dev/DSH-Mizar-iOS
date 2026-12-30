#!/usr/bin/env bash
# Confirm the vendored Apple framework matches Mizar-Core when that checkout
# is present, and that a lone iOS checkout still has the committed artifacts.
# Live Activity must not link the Rust runtime. The app target must.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$root/Vendor/MizarCore"
core="$(cd "$root/../Mizar-Core" 2>/dev/null && pwd || true)"
project="$root/DSH-Mizar.xcodeproj/project.pbxproj"

fail() {
    echo "check-mizar-core: $*" >&2
    exit 1
}

[ -d "$vendor/MizarCore.xcframework" ] || fail "MizarCore.xcframework is missing"
[ -f "$vendor/mizar_ffi.swift" ] || fail "mizar_ffi.swift is missing"
[ -f "$vendor/stamp.txt" ] || fail "stamp.txt is missing"

if [ -n "$core" ] && [ -x "$core/scripts/build-apple.sh" ]; then
    expected="$("$core/scripts/build-apple.sh" --stamp)"
    actual="$(awk '/^source / { print $2; exit }' "$vendor/stamp.txt")"
    [ -n "$actual" ] || fail "stamp.txt has no source line"
    [ "$expected" = "$actual" ] || fail "vendored framework does not match Mizar-Core ($actual != $expected). Re-run scripts/build-apple.sh and copy the artifacts."
fi

live="$root/DSH-Mizar-LiveActivity"
if [ -d "$live" ]; then
    if grep -R -n -E 'mizar_ffi|MizarCore' "$live" >/dev/null 2>&1; then
        fail "Live Activity names the Rust framework"
    fi
fi

phase_body() {
    awk -v id="$1" -v kind="$2" '
        $0 ~ id " /\\* " kind " \\*/ = \\{" { capture = 1 }
        capture { print }
        capture && /runOnlyForDeploymentPostprocessing/ { exit }
    ' "$project"
}

live_frameworks="$(phase_body BB0000000000000000000012 Frameworks)"
if printf '%s\n' "$live_frameworks" | grep -E 'mizar_ffi|MizarCore' >/dev/null 2>&1; then
    fail "Live Activity links the Rust framework"
fi

app_frameworks="$(phase_body AA0000000000000000000007 Frameworks)"
printf '%s\n' "$app_frameworks" | grep -E 'MizarCore\.xcframework' >/dev/null 2>&1 \
    || fail "the app target does not link MizarCore.xcframework"

app_sources="$(phase_body AA0000000000000000000006 Sources)"
printf '%s\n' "$app_sources" | grep -E 'mizar_ffi\.swift' >/dev/null 2>&1 \
    || fail "the app target does not compile mizar_ffi.swift"

echo "check-mizar-core: ok"
