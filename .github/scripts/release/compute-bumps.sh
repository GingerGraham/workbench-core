#!/usr/bin/env bash
# .github/scripts/release/compute-bumps.sh — walks the commit range
# (<previous release tag>, HEAD] and emits a machine-readable bump plan to
# stdout: one `<path>|<old>|<new>|<severity>` line per registered file that
# changed severity this cycle, plus a final
# `OVERALL|<old>|<new>|<severity>|<reason>` line. docs/decisions-log.md D27.
#
# Exits 0 in every case, including "nothing to release" (OVERALL severity
# none) — the caller (release.yml) decides whether to proceed by reading
# the OVERALL line, not by this script's exit code.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=.github/scripts/release/lib.sh
source "${SCRIPT_DIR}/lib.sh"

cd "${REPO_ROOT}" || exit 1

PREV_TAG="$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' --exclude '*-*' HEAD 2>/dev/null || true)"
if [[ -z "${PREV_TAG}" ]]; then
    # No baseline tag yet — e.g. the very push that merges this pipeline in,
    # before v1.0.0 (§7) has actually been tagged. A clean no-op plan, not a
    # hard failure: the alternative is release.yml going red on that first
    # merge no matter how quickly the manual v1.0.0 tag follows it.
    echo "compute-bumps: no previous vX.Y.Z tag found reachable from HEAD — treating as nothing to release yet (has v1.0.0 been cut? §7)." >&2
    version="$(head -n 1 "${REPO_ROOT}/VERSION")"
    echo "OVERALL|${version}|${version}|none|no baseline tag to diff against yet"
    exit 0
fi

echo "compute-bumps: diffing (${PREV_TAG}, HEAD] against registered files" >&2

# Per-file severity, tracked as "path|severity" entries in a plain indexed
# array — not `declare -A` (bash 4+ only). This script is also exercised by
# tests/check-release-bump.sh, which the CI matrix runs on macos-latest too,
# where the default `env bash` is still 3.2 — same constraint lib/ commits
# to, and the same "path|value" indexed-array convention
# lib/core/version.sh's own _WB_SCRIPT_VERSIONS already uses.
FILE_SEV_ENTRIES=()

_file_sev_get() {
    local path="$1" entry i
    for ((i = 0; i < ${#FILE_SEV_ENTRIES[@]}; i++)); do
        entry="${FILE_SEV_ENTRIES[i]}"
        [[ "${entry%%|*}" == "${path}" ]] && { echo "${entry#*|}"; return 0; }
    done
    echo "none"
}

_file_sev_set() {
    local path="$1" sev="$2" i
    for ((i = 0; i < ${#FILE_SEV_ENTRIES[@]}; i++)); do
        if [[ "${FILE_SEV_ENTRIES[i]%%|*}" == "${path}" ]]; then
            FILE_SEV_ENTRIES[i]="${path}|${sev}"
            return 0
        fi
    done
    FILE_SEV_ENTRIES+=("${path}|${sev}")
}

CORE_SEV="none"

while IFS= read -r sha; do
    [[ -z "${sha}" ]] && continue
    message="$(git log -1 --format=%B "${sha}")"
    header="$(head -1 <<< "${message}")"
    severity="$(_rel_commit_severity "${message}")"

    files_touched="$(git diff-tree --no-commit-id --name-only -r "${sha}")"

    if [[ "${severity}" == "unparseable" ]]; then
        touches_registered="false"
        while IFS= read -r f; do
            [[ -z "${f}" ]] && continue
            _rel_is_registered "${f}" && touches_registered="true"
        done <<< "${files_touched}"
        if [[ "${touches_registered}" == "true" ]]; then
            echo "WARNING: commit ${sha} ('${header}') touches a registered file but its message type doesn't parse — not contributing to any bump. pr-check.yml should have caught this at PR time." >&2
        fi
        continue
    fi

    [[ "${severity}" == "none" ]] && continue

    scope="$(_rel_commit_scope "${header}")"

    if [[ "${scope}" == "core" ]]; then
        core_touches_registered="false"
        while IFS= read -r f; do
            [[ -z "${f}" ]] && continue
            _rel_is_registered "${f}" && core_touches_registered="true"
        done <<< "${files_touched}"
        if [[ "${core_touches_registered}" == "true" ]]; then
            echo "WARNING: commit ${sha} ('${header}') is scoped 'core' but also touches a registered file — that file's own bump was dropped. pr-check.yml (D55) should have caught this at PR time." >&2
        fi
        CORE_SEV="$(_rel_max_sev "${CORE_SEV}" "${severity}")"
    elif [[ -n "${scope}" ]]; then
        if _rel_is_registered "${scope}"; then
            _file_sev_set "${scope}" "$(_rel_max_sev "$(_file_sev_get "${scope}")" "${severity}")"
        else
            echo "WARNING: commit ${sha} ('${header}') names scope '${scope}', which is not a registered file or 'core' — ignored." >&2
        fi
    else
        while IFS= read -r f; do
            [[ -z "${f}" ]] && continue
            _rel_is_registered "${f}" || continue
            _file_sev_set "${f}" "$(_rel_max_sev "$(_file_sev_get "${f}")" "${severity}")"
        done <<< "${files_touched}"
    fi
done < <(git log --format=%H "${PREV_TAG}..HEAD")

ROLLUP_SEV="none"
BUMP_PLAN=()
for ((_i = 0; _i < ${#FILE_SEV_ENTRIES[@]}; _i++)); do
    entry="${FILE_SEV_ENTRIES[_i]}"
    path="${entry%%|*}"
    sev="${entry#*|}"
    [[ "${sev}" == "none" ]] && continue
    ROLLUP_SEV="$(_rel_max_sev "${ROLLUP_SEV}" "${sev}")"
    old="$(_rel_current_version "${path}")"
    new="$(_rel_bump_semver "${old}" "${sev}")"
    BUMP_PLAN+=("${path}|${old}|${new}|${sev}")
done

OVERALL_SEV="$(_rel_max_sev "${ROLLUP_SEV}" "${CORE_SEV}")"

REASON="none"
if [[ "${OVERALL_SEV}" != "none" ]]; then
    rollup_is_max="false"; core_is_max="false"
    [[ "${ROLLUP_SEV}" == "${OVERALL_SEV}" ]] && rollup_is_max="true"
    [[ "${CORE_SEV}" == "${OVERALL_SEV}" ]] && core_is_max="true"
    if [[ "${rollup_is_max}" == "true" && "${core_is_max}" == "true" ]]; then
        REASON="component rollup and core-scoped commit (tied)"
    elif [[ "${core_is_max}" == "true" ]]; then
        REASON="core-scoped commit"
    else
        REASON="component rollup"
    fi
fi

# Manual workflow_dispatch floor (docs/decisions-log.md D67): raises
# OVERALL_SEV to at least WB_RELEASE_FORCE_SEVERITY, never downgrades a
# higher severity already implied by pending commits — a real
# commit-driven reason is always the more accurate signal when it already
# meets or exceeds what was requested.
FORCE_SEV="${WB_RELEASE_FORCE_SEVERITY:-}"
if [[ -n "${FORCE_SEV}" ]]; then
    case "${FORCE_SEV}" in
        patch|minor|major) ;;
        *)
            echo "compute-bumps: invalid WB_RELEASE_FORCE_SEVERITY '${FORCE_SEV}' — must be patch, minor, or major." >&2
            exit 1
            ;;
    esac
    FORCED_OVERALL="$(_rel_max_sev "${OVERALL_SEV}" "${FORCE_SEV}")"
    if [[ "${FORCED_OVERALL}" != "${OVERALL_SEV}" ]]; then
        REASON="manual override (workflow_dispatch): requested at least '${FORCE_SEV}'"
    fi
    OVERALL_SEV="${FORCED_OVERALL}"
fi

for line in "${BUMP_PLAN[@]+"${BUMP_PLAN[@]}"}"; do
    echo "${line}"
done

OLD_VERSION="$(head -n 1 "${REPO_ROOT}/VERSION")"
if [[ "${OVERALL_SEV}" == "none" ]]; then
    echo "OVERALL|${OLD_VERSION}|${OLD_VERSION}|none|no registered-file or core-scoped bump this cycle"
else
    NEW_VERSION="$(_rel_bump_semver "${OLD_VERSION}" "${OVERALL_SEV}")"
    echo "OVERALL|${OLD_VERSION}|${NEW_VERSION}|${OVERALL_SEV}|${REASON}"
fi
