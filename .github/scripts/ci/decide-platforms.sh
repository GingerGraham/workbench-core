#!/usr/bin/env bash
# .github/scripts/ci/decide-platforms.sh — decides which platform test jobs
# run, for core's ci.yml and for module-ci.yml (docs/decisions-log.md D167
# and D178). Prints GITHUB_OUTPUT lines on stdout:
#   linux=true|false
#   macos=true|false
# and its reasoning on stderr.
#
# Platform testing happens once, on the feature PR. Code reaches main only
# through a PR (main's ruleset), so later runs on the same code skip it:
#   - A caller passing INPUT_PLATFORMS (release.yml passes "linux" for the
#     run on main, in core and in every module) gets exactly that:
#     all | linux | none.
#   - A release PR gets none, when all of these hold: the event is
#     pull_request, the head branch is release/v* in this repository, the
#     PR was opened by RELEASE_BOT_LOGIN, and
#     .github/scripts/release/check-release-pr-diff.sh confirms the diff is
#     bump-only. Core only: module-ci.yml never sets RELEASE_BOT_LOGIN. A
#     module release PR changes only CHANGELOG.md, so the next rule covers it.
#   - A pull request whose diff (BASE_SHA...HEAD_SHA) changes only
#     documentation (is_docs_path) gets linux: core and module suites check
#     docs against code (check-bundles-catalog.sh, workbench-containers'
#     check-stacks-docs.sh), and the Linux jobs are the cheap ones.
#   - Everything else gets all. Any doubt, including an unknown
#     INPUT_PLATFORMS value, a failed diff check, missing SHAs or an empty
#     diff, resolves to all.
#
# module-ci.yml runs this from its _core checkout with the module's checkout
# as the current directory, so detect-module-ci-changes.sh lists this file
# (D80): a change here must reach modules through a core release.
#
# Environment (all optional; empty means "not given"):
#   INPUT_PLATFORMS, EVENT_NAME, HEAD_REF, HEAD_REPO, REPOSITORY, PR_AUTHOR,
#   RELEASE_BOT_LOGIN, BASE_SHA, HEAD_SHA
#
# stdout carries only the two output lines; everything else, the diff
# check's own output included, goes to stderr.
#
# Runs git in the current directory (the checkout). Bash 3.2 compatible:
# tests/check-ci-platform-scope.sh runs it under macOS /bin/bash.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
DIFF_GUARD="${CORE_ROOT}/.github/scripts/release/check-release-pr-diff.sh"

print_platforms() {
    case "$1" in
        all)
            echo "linux=true"
            echo "macos=true"
            ;;
        linux)
            echo "linux=true"
            echo "macos=false"
            ;;
        none)
            echo "linux=false"
            echo "macos=false"
            ;;
    esac
}

requested="${INPUT_PLATFORMS:-}"
case "${requested}" in
    all|linux|none)
        echo "decide-platforms: the caller asked for '${requested}'" >&2
        print_platforms "${requested}"
        exit 0
        ;;
    "")
        ;;
    *)
        echo "::warning::decide-platforms: unknown platforms value '${requested}'; running every platform" >&2
        print_platforms all
        exit 0
        ;;
esac

# Paths that change what people read, never what runs. A path this list
# does not name is code, including any .md below the repo root: core's
# contracts/manifest-spec.md is tested, and a manifest may deploy a .md.
is_docs_path() {
    case "$1" in
        docs/*|.github/ISSUE_TEMPLATE/*|assets/images/*)
            return 0
            ;;
        LICENSE|.github/PULL_REQUEST_TEMPLATE.md|.github/copilot-instructions.md)
            return 0
            ;;
        */*)
            return 1
            ;;
        *.md)
            return 0
            ;;
    esac
    return 1
}

# True when BASE_SHA...HEAD_SHA changes at least one file and every changed
# file is documentation. Three dots: the merge-base diff GitHub shows, so
# commits main gained after the branch point don't count. --no-renames: a
# rename lists both paths, so moving code into docs/ still counts as code.
# Any git failure is "no".
is_docs_only_diff() {
    local changed
    local path
    if [[ -z "${BASE_SHA:-}" || -z "${HEAD_SHA:-}" ]]; then
        return 1
    fi
    changed="$(git diff --name-only --no-renames "${BASE_SHA}...${HEAD_SHA}" 2>/dev/null)" || return 1
    if [[ -z "${changed}" ]]; then
        return 1
    fi
    while IFS= read -r path; do
        if [[ -z "${path}" ]]; then
            continue
        fi
        if ! is_docs_path "${path}"; then
            echo "decide-platforms: ${path} is not documentation" >&2
            return 1
        fi
    done <<< "${changed}"
    return 0
}

is_release_pr=false
if [[ "${EVENT_NAME:-}" == "pull_request" ]] \
    && [[ "${HEAD_REF:-}" == release/v* ]] \
    && [[ -n "${REPOSITORY:-}" && "${HEAD_REPO:-}" == "${REPOSITORY}" ]] \
    && [[ -n "${RELEASE_BOT_LOGIN:-}" && "${PR_AUTHOR:-}" == "${RELEASE_BOT_LOGIN}" ]]; then
    is_release_pr=true
fi

if [[ "${is_release_pr}" == "true" ]]; then
    if bash "${DIFF_GUARD}" "${BASE_SHA:-}" "${HEAD_SHA:-}" >&2; then
        echo "decide-platforms: bump-only release PR; platform tests already ran on the feature PRs" >&2
        print_platforms none
        exit 0
    fi
    echo "::warning::decide-platforms: release PR ${HEAD_REF} changes more than the release bump; running every platform" >&2
    print_platforms all
    exit 0
fi

if [[ "${EVENT_NAME:-}" == "pull_request" ]] && is_docs_only_diff; then
    echo "decide-platforms: documentation-only pull request; Linux only (its suites check docs against code)" >&2
    print_platforms linux
    exit 0
fi

echo "decide-platforms: not a release PR or a documentation-only PR; running every platform" >&2
print_platforms all
exit 0
