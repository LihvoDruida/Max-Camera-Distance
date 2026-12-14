#!/usr/bin/env bash
# Full pre-release gate. Every probe must be wired in here; a check that only
# exists as a file is a check that does not run.
#
# Exit status is the number of failed stages. Note the pipefail/no-tail rule:
# never pipe a probe through head/tail/tee without pipefail, or the pipeline
# reports the LAST command's status and a failing probe passes silently.
set -uo pipefail

cd "$(dirname "$0")"

failures=0

stage() {
    local label="$1"; shift
    echo ""
    echo "=== ${label}"
    if "$@"; then
        echo "--- PASS: ${label}"
    else
        echo "--- FAIL: ${label}"
        failures=$((failures + 1))
    fi
}

lua_syntax() {
    if ! command -v luac5.1 >/dev/null 2>&1; then
        echo "luac5.1 is required for the Lua 5.1 syntax gate" >&2
        return 127
    fi
    local rc=0
    while IFS= read -r -d '' f; do
        luac5.1 -p "$f" || rc=1
    done < <(find . -name '*.lua' -not -path './.git/*' -not -path './.release/*' -print0)
    return $rc
}

# Anything written to _G that is not on this list is an accidental global leak.
ALLOWED_GLOBALS="SLASH_MAXCAMDIST1"

global_leaks() {
    if ! command -v luac5.1 >/dev/null 2>&1; then
        echo "luac5.1 is required for the Lua 5.1 global-leak audit" >&2
        return 127
    fi
    local rc=0
    while IFS= read -r -d '' f; do
        local leaked
        # The operand column is "A B" (two numbers separated by a space), so a
        # \S+ between SETGLOBAL and the ';' comment never matched and this audit
        # silently passed on everything. Verified against real luac5.1 output:
        #   SETGLOBAL<TAB>24 -85<TAB>; BadGlobal
        leaked=$(luac5.1 -p -l -l "$f" 2>/dev/null \
            | grep -oP 'SETGLOBAL.*?;\s+\K\S+' \
            | sort -u \
            | grep -vxF "$ALLOWED_GLOBALS" || true)
        if [[ -n "$leaked" ]]; then
            echo "global leak in $f:"
            echo "$leaked" | sed 's/^/  /'
            rc=1
        fi
    done < <(find . -name '*.lua' -not -path './libs/*' -not -path './tests/*' -not -path './.release/*' -not -path './.git/*' -print0)
    return $rc
}


lua51_probe() {
    if ! command -v lua5.1 >/dev/null 2>&1; then
        echo "lua5.1 is required for runtime regression probes" >&2
        return 127
    fi
    lua5.1 "$@"
}

xml_wellformed() {
    python3 - <<'PY'
import glob, sys, xml.etree.ElementTree as ET
rc = 0
for f in glob.glob('*.xml') + glob.glob('*/_manifest.xml'):
    try:
        ET.parse(f)
    except ET.ParseError as exc:
        print(f"malformed XML: {f}: {exc}")
        rc = 1
sys.exit(rc)
PY
}

stage "Lua 5.1 syntax"            lua_syntax
stage "Global leak audit"         global_leaks
stage "XML well-formedness"       xml_wellformed
stage "TOC files current"         python3 tools/generate_tocs.py --check
stage "Manifest references (source)" python3 tools/verify_manifest.py --allow-missing-externals
stage "Manifest policy regression" python3 tests/probe_manifest.py
stage "Locale completeness"       python3 tools/verify_locales.py
stage "Official client check (offline)" python3 tests/probe_official_clients.py
stage "Probe: release package"    python3 tests/probe_package.py
stage "Probe: late Ace3"          lua51_probe tests/probe_lateace3.lua
stage "Probe: gamepad/shoulder"   lua51_probe tests/probe_gamepad.lua
stage "Probe: LibCamera ranges"    lua51_probe tests/probe_libcamera.lua
stage "Probe: native/reactive zoom" lua51_probe tests/probe_reactive_zoom.lua
native_matrix() {
    local flavor mode
    for flavor in retail ptr era tbc titan mists forever; do
        for mode in fallback embedded; do
            if [[ "$mode" == "fallback" || -n "${MCD_PACKAGED_ROOT:-}" ]]; then
                lua51_probe tests/probe_native_settings.lua "$flavor" "$mode" || return $?
                lua51_probe tests/probe_native_settings.lua "$flavor" "$mode" legacy || return $?
            fi
        done
    done
}
stage "Probe: native settings matrix" native_matrix
stage "Probe: delayed modern settings registration" lua51_probe tests/probe_native_settings.lua retail fallback modern late
stage "Probe: delayed legacy settings registration" lua51_probe tests/probe_native_settings.lua forever fallback legacy late
stage "Probe: CVar write policy"   lua51_probe tests/probe_cvar_policy.lua
stage "Probe: activity and mount capabilities" lua51_probe tests/probe_context_mounts.lua
stage "Probe: AFK zoom and restoration" lua51_probe tests/probe_afk_zoom.lua
stage "Probe: AFK lifecycle" lua51_probe tests/probe_afk_lifecycle.lua
stage "Probe: Smart Zoom cap and zoom-speed repair" lua51_probe tests/probe_smart_zoom_cap.lua
stage "Probe: Skyriding mount zoom" lua51_probe tests/probe_skyriding.lua
stage "Probe: taxi, indoor and peek zoom" lua51_probe tests/probe_situations.lua
stage "Probe: auto-zoom history, world refreshes and peeks" lua51_probe tests/probe_autozoom_audit.lua
stage "Probe: comfort mode" lua51_probe tests/probe_comfort.lua
stage "Probe: blocked AFK UI restore and form spell IDs" lua51_probe tests/probe_audit_2026_12_14b.lua
stage "Probe: profile per specialization" lua51_probe tests/probe_spec_profiles.lua
stage "Probe: graphics CVars stay with the game" lua51_probe tests/probe_graphics_cvars.lua
stage "Probe: combat transitions" lua51_probe tests/probe_combat_transitions.lua
stage "Probe: optional library compatibility" lua51_probe tests/probe_library_fallback.lua
stage "Probe: timer API variants" lua51_probe tests/probe_timers.lua
stage "Probe: cross-client API shapes" lua51_probe tests/probe_cross_client.lua
stage "Probe: official regional scope" lua51_probe tests/probe_official_regions.lua
regional_locale_ui() {
    local locale
    for locale in enUS enGB deDE frFR esES esMX ptBR itIT ruRU koKR zhCN zhTW ukUA; do
        lua51_probe tests/probe_native_settings.lua retail fallback modern ready "$locale" EU || return $?
    done
    lua51_probe tests/probe_native_settings.lua titan fallback modern ready zhCN CN
}
stage "Probe: regional locale UI" regional_locale_ui
stage "Probe: flavor matrix"       lua51_probe tests/probe_flavors.lua

# Only after the BigWigs packager has downloaded .pkgmeta externals do we
# require and test the actual bundled copies. Nothing is copied into source.
if [[ -n "${MCD_PACKAGED_ROOT:-}" ]]; then
    stage "Packaged manifest references" python3 tools/verify_manifest.py --root "$MCD_PACKAGED_ROOT"
    packaged_lua_syntax() {
        local f rc=0
        while IFS= read -r -d '' f; do
            luac5.1 -p "$f" || rc=1
        done < <(find "$MCD_PACKAGED_ROOT" -name '*.lua' -type f -print0)
        return "$rc"
    }
    stage "Packaged Lua syntax" packaged_lua_syntax
fi

echo ""
if [[ $failures -eq 0 ]]; then
    echo "ALL CHECKS PASSED"
else
    echo "${failures} STAGE(S) FAILED"
fi
exit $failures
