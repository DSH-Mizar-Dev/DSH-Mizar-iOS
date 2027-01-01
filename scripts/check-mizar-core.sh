#!/usr/bin/env bash
# Confirm the vendored Apple framework matches Mizar-Core when that checkout
# is present, and that a lone iOS checkout still has the committed artifacts.
# Live Activity must not link the Rust runtime. The app target must.
#
# Live Activity isolation is a linker/dead-strip property, not only a project
# setting: MizarKit links MizarCore and the extension links MizarKit. The
# source/phase checks below catch an accidental framework reference, and the
# nm pass at the bottom verifies the final built .appex (Debug and Release
# outputs under the repo's canonical .devcache DerivedData folders) really
# contains zero mizar_ffi / uniffi_mizar / CoreHandle symbols. The Release
# configuration relies on SWIFT_COMPILATION_MODE=singlefile plus dead stripping
# to remove the Rust-backed MizarKit code; Debug builds also ship a
# *.debug.dylib, so every Mach-O in the appex is checked. If no appex has been
# built yet the binary pass reports that it was skipped.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$root/MizarKit/Vendor/MizarCore"
binding="$root/MizarKit/Sources/MizarKit/MizarCore/mizar_ffi.swift"
core="$(cd "$root/../Mizar-Core" 2>/dev/null && pwd || true)"
project="$root/DSH-Mizar.xcodeproj/project.pbxproj"

fail() {
    echo "check-mizar-core: $*" >&2
    exit 1
}

[ -d "$vendor/MizarCore.xcframework" ] || fail "MizarCore.xcframework is missing"
[ -f "$binding" ] || fail "mizar_ffi.swift is missing"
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

kit_frameworks="$(phase_body AA0000000000000000000023 Frameworks)"
printf '%s\n' "$kit_frameworks" | grep -E 'MizarCore\.xcframework' >/dev/null 2>&1 \
    || fail "MizarKit does not link MizarCore.xcframework"
grep -q 'binaryTarget(.*name: "MizarCore"' "$root/MizarKit/Package.swift" \
    || grep -q 'name: "MizarCore"' "$root/MizarKit/Package.swift" \
    || fail "MizarKit package does not declare the MizarCore binary target"

checked_files=0
check_appex() {
    local appex="$1"
    local file found=0
    for file in \
        "$appex/DSH-Mizar-LiveActivity" \
        "$appex"/DSH-Mizar-LiveActivity.debug.dylib \
        "$appex"/__preview.dylib; do
        [ -f "$file" ] || continue
        found=1
        checked_files=$((checked_files + 1))
        if nm -g "$file" 2>/dev/null | grep -E 'mizar_ffi|uniffi_mizar|CoreHandle' >/dev/null 2>&1; then
            fail "Live Activity binary links the Rust runtime: $file"
        fi
    done
    [ "$found" -gt 0 ] || fail "Live Activity appex has no Mach-O to inspect: $appex"
}

check_derived() {
    local derived="$1"
    [ -d "$derived/Build/Products" ] || return 0
    while IFS= read -r appex; do
        if [ -d "$appex" ]; then
            check_appex "$appex"
        fi
    done < <(find "$derived/Build/Products" -type d -name 'DSH-Mizar-LiveActivity.appex' 2>/dev/null)
}

for derived in \
    "$root/.devcache/DerivedData" \
    "$root/.devcache/DerivedData-snap" \
    "$root/.devcache/DerivedData-snapshots" \
    "$root/.devcache/DerivedData-device" \
    "$root/.devcache/DerivedData-device-debug"; do
    check_derived "$derived"
done

if [ -n "${MIZAR_LIVE_ACTIVITY_APPEX:-}" ]; then
    [ -d "$MIZAR_LIVE_ACTIVITY_APPEX" ] \
        || fail "MIZAR_LIVE_ACTIVITY_APPEX is not a directory: $MIZAR_LIVE_ACTIVITY_APPEX"
    check_appex "$MIZAR_LIVE_ACTIVITY_APPEX"
fi

if [ "$checked_files" -eq 0 ]; then
    echo "check-mizar-core: no built Live Activity appex found; binary symbol check skipped (build to verify)"
else
    echo "check-mizar-core: verified $checked_files Live Activity binary file(s) contain no Rust runtime symbols"
fi

echo "check-mizar-core: ok"
