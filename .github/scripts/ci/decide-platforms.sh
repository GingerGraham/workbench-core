#!/usr/bin/env bash
# .github/scripts/ci/decide-platforms.sh — decides which of ci.yml's
# platform test jobs run (docs/decisions-log.md D167 — number assigned
# at build time). Prints GITHUB_OUTPUT lines on stdout:
#   linux=true|false
#   macos=true|false
# and its reasoning on stderr.
#
# Platform testing happens once, on the feature PR. Code reaches main only
# through a PR (main's ruleset), so later runs on the same code skip it:
#   - A caller passing INPUT_PLATFORMS (release.yml passes "linux" for the
#     run on main) gets exactly that: all | linux | none.
#   - A release PR gets none, when all of these hold: the event is
#     pull_request, the head branch is release/v* in this repository, the
#     PR was opened by RELEASE_BOT_LOGIN, and
#     .github/scripts/release/check-release-pr-diff.sh confirms the diff is
#     bump-only.
#   - Everything else gets all. Any doubt, including an unknown
#     INPUT_PLATFORMS value or a failed diff check, resolves to all.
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

is_release_pr=false
if [[ "${EVENT_NAME:-}" == "pull_request" ]] \
    && [[ "${HEAD_REF:-}" == release/v* ]] \
    && [[ -n "${REPOSITORY:-}" && "${HEAD_REPO:-}" == "${REPOSITORY}" ]] \
    && [[ -n "${RELEASE_BOT_LOGIN:-}" && "${PR_AUTHOR:-}" == "${RELEASE_BOT_LOGIN}" ]]; then
    is_release_pr=true
fi

if [[ "${is_release_pr}" != "true" ]]; then
    echo "decide-platforms: not a release PR; running every platform" >&2
    print_platforms all
    exit 0
fi

if bash "${DIFF_GUARD}" "${BASE_SHA:-}" "${HEAD_SHA:-}" >&2; then
    echo "decide-platforms: bump-only release PR; platform tests already ran on the feature PRs" >&2
    print_platforms none
    exit 0
fi

echo "::warning::decide-platforms: release PR ${HEAD_REF} changes more than the release bump; running every platform" >&2
print_platforms all
exit 0
