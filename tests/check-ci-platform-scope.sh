#!/usr/bin/env bash
# tests/check-ci-platform-scope.sh — acceptance check for
# .github/scripts/ci/decide-platforms.sh (docs/decisions-log.md D167 —
# number assigned at build time). Platform tests may be skipped only for an
# explicit caller request or a genuine, bump-only release PR; every other
# case, and every doubtful one, must run every platform.
#
# Bash 3.2 compatible: runs under macOS /bin/bash in CI.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DECIDE="${REPO_ROOT}/.github/scripts/ci/decide-platforms.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

ALL=$'linux=true\nmacos=true'
LINUX=$'linux=true\nmacos=false'
NONE=$'linux=false\nmacos=false'
BOT="workbench-core-release-bot[bot]"

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
cd "${WORK}" || exit 1
git init -q
git config user.email t@t.com
git config user.name Test
git config commit.gpgsign false

printf '1.4.0\n' > VERSION
printf '# Changelog\n\n## [Unreleased]\n\n- fix: something\n' > CHANGELOG.md
printf 'echo code\n' > code.sh
git add -A && git commit -q -m init
BASE="$(git rev-parse HEAD)"

git checkout -q -b release/v1.4.1
printf '1.4.1\n' > VERSION
printf '# Changelog\n\n## [Unreleased]\n\n## [1.4.1] - 2026-12-16\n\n- fix: something\n' > CHANGELOG.md
git add -A && git commit -q -m "chore(release): v1.4.1"
BUMP_ONLY="$(git rev-parse HEAD)"

printf 'echo more code\n' >> code.sh
git add -A && git commit -q -m "chore(release): v1.4.1"
WITH_CODE="$(git rev-parse HEAD)"

# decide [VAR=value ...] — runs the script with only the given variables set.
decide() { env -i PATH="${PATH}" HOME="${HOME}" "$@" bash "${DECIDE}" 2>/dev/null; }

# release_pr_env <head_sha> — the variables a genuine release PR event carries.
release_pr_env() {
    echo "EVENT_NAME=pull_request"
    echo "HEAD_REF=release/v1.4.1"
    echo "HEAD_REPO=GingerGraham/workbench-core"
    echo "REPOSITORY=GingerGraham/workbench-core"
    echo "PR_AUTHOR=${BOT}"
    echo "RELEASE_BOT_LOGIN=${BOT}"
    echo "BASE_SHA=${BASE}"
    echo "HEAD_SHA=$1"
}

expect() {
    local label="$1" want="$2" got="$3"
    if [[ "${got}" == "${want}" ]]; then ok "${label}"; else fail "${label}: got [${got//$'\n'/ }]"; fi
}

expect "no variables: every platform" "${ALL}" "$(decide)"
expect "caller asks for linux" "${LINUX}" "$(decide INPUT_PLATFORMS=linux)"
expect "caller asks for none" "${NONE}" "$(decide INPUT_PLATFORMS=none)"
expect "caller asks for all" "${ALL}" "$(decide INPUT_PLATFORMS=all)"
expect "unknown caller value: every platform" "${ALL}" "$(decide INPUT_PLATFORMS=macos-only)"
expect "feature PR: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request HEAD_REF=fix/thing HEAD_REPO=GingerGraham/workbench-core REPOSITORY=GingerGraham/workbench-core PR_AUTHOR=GingerGraham RELEASE_BOT_LOGIN="${BOT}" BASE_SHA="${BASE}" HEAD_SHA="${BUMP_ONLY}")"

# shellcheck disable=SC2046 # word splitting of release_pr_env's lines is the point
expect "bump-only release PR: no platform tests" "${NONE}" "$(decide $(release_pr_env "${BUMP_ONLY}"))"
# shellcheck disable=SC2046
expect "release PR carrying code: every platform" "${ALL}" "$(decide $(release_pr_env "${WITH_CODE}"))"
# shellcheck disable=SC2046
expect "release branch opened by someone else: every platform" "${ALL}" "$(decide $(release_pr_env "${BUMP_ONLY}") PR_AUTHOR=GingerGraham)"
# shellcheck disable=SC2046
expect "release branch from a fork: every platform" "${ALL}" "$(decide $(release_pr_env "${BUMP_ONLY}") HEAD_REPO=someone/workbench-core)"
# shellcheck disable=SC2046
expect "release-looking PR on a push event: every platform" "${ALL}" "$(decide $(release_pr_env "${BUMP_ONLY}") EVENT_NAME=push)"
expect "empty bot login and author do not match each other" "${ALL}" "$(decide EVENT_NAME=pull_request HEAD_REF=release/v1.4.1 HEAD_REPO=GingerGraham/workbench-core REPOSITORY=GingerGraham/workbench-core BASE_SHA="${BASE}" HEAD_SHA="${BUMP_ONLY}")"
# shellcheck disable=SC2046
expect "caller value wins over release PR detection" "${LINUX}" "$(decide $(release_pr_env "${BUMP_ONLY}") INPUT_PLATFORMS=linux)"

echo
echo "check-ci-platform-scope: ${check_no} checks, ${FAILED} failed"
[[ "${FAILED}" -eq 0 ]]
