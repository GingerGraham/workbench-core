#!/usr/bin/env bash
# .github/scripts/release/check-release-pr-diff.sh — decides whether a
# release/v* PR changes only what release.yml's propose job writes, so
# ci.yml can skip the platform test jobs on it (docs/decisions-log.md
# D167 — number assigned at build time).
#
# Usage: check-release-pr-diff.sh <base_sha> <head_sha>
#
# Compares the merge base of <base_sha> and <head_sha> with <head_sha>
# (three-dot), so commits that reached main after the release branch was
# cut are not counted against it.
#
# Exit 0 when VERSION is among the changed files and every changed file is
# one of:
#   VERSION       one line, a clean X.Y.Z, greater than the old one.
#   CHANGELOG.md  any change (the heading rename and fresh [Unreleased];
#                 never executed, so not inspected line by line).
#   any other file: exactly one removed and one added line, both that
#                 file's own version line, identical apart from the
#                 version, and the new version greater than the old.
#                 bootstrap.sh's version line is _WB_BOOTSTRAP_VERSION="X.Y.Z";
#                 every other file's is
#                 _workbench_register_script_version "<its own path>" "X.Y.Z".
# Exit 1 otherwise, with one line per reason on stderr.
#
# Runs on GitHub-hosted runners, but tests/check-release-pr-diff.sh runs it
# under macOS /bin/bash 3.2, so it stays Bash 3.2 compatible.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# shellcheck source=lib/core/semver.sh
source "${CORE_ROOT}/lib/core/semver.sh"

if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
    echo "usage: check-release-pr-diff.sh <base_sha> <head_sha>" >&2
    exit 2
fi

BASE_SHA="$1"
HEAD_SHA="$2"
SEMVER_PATTERN='[0-9]+\.[0-9]+\.[0-9]+'
problems=0

reject() {
    echo "check-release-pr-diff: $*" >&2
    problems=$((problems + 1))
}

# check_version_line_pair <path> <removed line> <added line>
check_version_line_pair() {
    local path="$1" removed="$2" added="$3"
    local prefix old_version new_version

    if [[ "${path}" == "bootstrap.sh" ]]; then
        prefix='_WB_BOOTSTRAP_VERSION="'
    else
        prefix="_workbench_register_script_version \"${path}\" \""
    fi

    old_version="$(grep -oE "${SEMVER_PATTERN}" <<< "${removed}" | tail -n 1)"
    new_version="$(grep -oE "${SEMVER_PATTERN}" <<< "${added}" | tail -n 1)"

    if [[ "${removed}" != *"${prefix}${old_version}\""* ]]; then
        reject "${path}: the removed line is not its version line: ${removed}"
        return
    fi
    if [[ "${added}" != *"${prefix}${new_version}\""* ]]; then
        reject "${path}: the added line is not its version line: ${added}"
        return
    fi
    if [[ "${removed//${old_version}/X.Y.Z}" != "${added//${new_version}/X.Y.Z}" ]]; then
        reject "${path}: the version line changed beyond its version"
        return
    fi
    if [[ "$(_wb_semver_cmp "${new_version}" "${old_version}")" != "1" ]]; then
        reject "${path}: version ${old_version} -> ${new_version} is not an increase"
    fi
}

MERGE_BASE="$(git merge-base "${BASE_SHA}" "${HEAD_SHA}")" || {
    echo "check-release-pr-diff: no merge base for ${BASE_SHA} and ${HEAD_SHA}" >&2
    exit 1
}

changed_files="$(git diff --name-only "${MERGE_BASE}" "${HEAD_SHA}")" || {
    echo "check-release-pr-diff: git diff ${MERGE_BASE} ${HEAD_SHA} failed" >&2
    exit 1
}

if [[ -z "${changed_files}" ]]; then
    echo "check-release-pr-diff: the PR changes no files" >&2
    exit 1
fi

if ! grep -qxF "VERSION" <<< "${changed_files}"; then
    reject "VERSION is unchanged; every release PR bumps it"
fi

while IFS= read -r path; do
    [[ -z "${path}" ]] && continue
    case "${path}" in
        CHANGELOG.md)
            continue
            ;;
        VERSION)
            old_version="$(git show "${MERGE_BASE}:VERSION" 2>/dev/null | head -n 1)"
            new_version="$(git show "${HEAD_SHA}:VERSION" 2>/dev/null)"
            if [[ ! "${new_version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                reject "VERSION is not a single X.Y.Z line"
            elif [[ "$(_wb_semver_cmp "${new_version}" "${old_version}")" != "1" ]]; then
                reject "VERSION ${old_version} -> ${new_version} is not an increase"
            fi
            continue
            ;;
    esac

    diff_text="$(git diff -U0 "${MERGE_BASE}" "${HEAD_SHA}" -- "${path}")"
    hunk="$(grep -E '^[-+]' <<< "${diff_text}" | grep -vE '^(---|\+\+\+) ')"
    removed_count="$(grep -c '^-' <<< "${hunk}")"
    added_count="$(grep -c '^+' <<< "${hunk}")"
    if [[ "${removed_count}" -ne 1 || "${added_count}" -ne 1 ]]; then
        reject "${path}: expected one removed and one added line, got ${removed_count} and ${added_count}"
        continue
    fi
    removed_line="$(grep '^-' <<< "${hunk}")"
    added_line="$(grep '^+' <<< "${hunk}")"
    check_version_line_pair "${path}" "${removed_line#-}" "${added_line#+}"
done <<< "${changed_files}"

if [[ "${problems}" -gt 0 ]]; then
    echo "check-release-pr-diff: not a bump-only release PR (${problems} problem(s))" >&2
    exit 1
fi

echo "check-release-pr-diff: bump-only release PR"
exit 0
