#!/usr/bin/env bash
# tests/check-ci-platform-scope.sh — acceptance check for
# .github/scripts/ci/decide-platforms.sh (docs/decisions-log.md D167, D178).
# Platform tests may be reduced in three cases only: an explicit caller
# request, a genuine bump-only release PR (none), and a pull request whose
# diff changes only documentation (Linux only). Every other case, and every
# doubtful one, must run every platform.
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

# --- Documentation-only pull requests (D178) --------------------------------
# Each case is a branch off BASE. A feature PR here has no RELEASE_BOT_LOGIN,
# the way module callers have none.

# docs_case <label> <expected> <file>... — commits the given files on a new
# branch off BASE and runs the script as a pull request from it.
docs_case() {
    local label="$1" want="$2" file head
    shift 2
    git checkout -q -b "case-$((check_no + 1))" "${BASE}"
    for file in "$@"; do
        mkdir -p "$(dirname "${file}")"
        printf 'edit %s\n' "${RANDOM}" >> "${file}"
    done
    git add -A && git commit -q -m "case: ${label}"
    head="$(git rev-parse HEAD)"
    expect "${label}" "${want}" "$(decide EVENT_NAME=pull_request BASE_SHA="${BASE}" HEAD_SHA="${head}")"
}

docs_case "docs-only PR: root README.md runs Linux only" "${LINUX}" README.md
docs_case "docs-only PR: a new docs/ file runs Linux only" "${LINUX}" docs/guide/x.md
docs_case "docs-only PR: several documentation paths run Linux only" "${LINUX}" CHANGELOG.md docs/a.md LICENSE .github/ISSUE_TEMPLATE/bug.yml
docs_case "docs-only PR: module release PR shape (CHANGELOG.md only) runs Linux only" "${LINUX}" CHANGELOG.md
docs_case "docs-only PR: repo-host text files run Linux only" "${LINUX}" .github/PULL_REQUEST_TEMPLATE.md .github/copilot-instructions.md assets/images/logo.svg
docs_case ".md below the root is code: every platform" "${ALL}" contracts/spec.md
docs_case "a deployed-looking .md is code: every platform" "${ALL}" files/notes.md
docs_case "docs plus code: every platform" "${ALL}" README.md code.sh
docs_case "a workflow file next to docs: every platform" "${ALL}" docs/a.md .github/workflows/ci.yml

# Rename code -> docs: --no-renames lists both paths, so it counts as code.
git checkout -q -b case-rename "${BASE}"
mkdir -p docs
git mv code.sh docs/code.md
git commit -q -m "case: rename code into docs"
RENAME_HEAD="$(git rev-parse HEAD)"
expect "code renamed into docs/: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request BASE_SHA="${BASE}" HEAD_SHA="${RENAME_HEAD}")"

# main moved on after the branch point: three dots diffs from the merge base,
# so main's later code commit is not charged to the PR.
git checkout -q -b case-branch "${BASE}"
printf 'edit\n' >> README.md
git add -A && git commit -q -m "case: branch edits README"
BRANCH_HEAD="$(git rev-parse HEAD)"
git checkout -q -b case-main-moved "${BASE}"
printf 'echo main moved\n' >> code.sh
git add -A && git commit -q -m "case: main gains code"
MAIN_TIP="$(git rev-parse HEAD)"
expect "main moved on after the branch point: three-dot diff, Linux only" "${LINUX}" "$(decide EVENT_NAME=pull_request BASE_SHA="${MAIN_TIP}" HEAD_SHA="${BRANCH_HEAD}")"

# Doubtful input always runs every platform.
expect "documentation-only diff on a push event: every platform" "${ALL}" "$(decide EVENT_NAME=push BASE_SHA="${BASE}" HEAD_SHA="${BRANCH_HEAD}")"
expect "pull request with no BASE_SHA: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request HEAD_SHA="${BRANCH_HEAD}")"
expect "pull request with no HEAD_SHA: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request BASE_SHA="${BASE}")"
expect "pull request with an unknown BASE_SHA: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request BASE_SHA=deadbeef HEAD_SHA="${BRANCH_HEAD}")"
expect "pull request with an empty diff: every platform" "${ALL}" "$(decide EVENT_NAME=pull_request BASE_SHA="${BASE}" HEAD_SHA="${BASE}")"
expect "caller value wins over the documentation rule" "${ALL}" "$(decide EVENT_NAME=pull_request BASE_SHA="${BASE}" HEAD_SHA="${BRANCH_HEAD}" INPUT_PLATFORMS=all)"
# shellcheck disable=SC2046
expect "release PR rules still win: bump-only is none, not linux" "${NONE}" "$(decide $(release_pr_env "${BUMP_ONLY}"))"

echo
echo "check-ci-platform-scope: ${check_no} checks, ${FAILED} failed"
[[ "${FAILED}" -eq 0 ]]
