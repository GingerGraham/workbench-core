#!/usr/bin/env bash
# tests/check-module-release-bump.sh — acceptance check for the module-repo
# release pipeline's bump arithmetic and manual workflow_dispatch floor
# (.github/scripts/module-release/). docs/decisions-log.md D40, D67.
#
# Simplified relative to check-release-bump.sh's fixture: no VERSION file
# (git-tag derived), no per-file registration, a single OVERALL severity.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MODULE_RELEASE_DIR="${REPO_ROOT}/.github/scripts/module-release"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

FIXTURE="${WORK}/fixture"
mkdir -p "${FIXTURE}"
printf '# Changelog\n\n## [Unreleased]\n' > "${FIXTURE}/CHANGELOG.md"
echo "docs" > "${FIXTURE}/README-placeholder.md"

(
    cd "${FIXTURE}" || exit 1
    git init -q
    git config user.email "t@t.com"
    git config user.name "Test"
    git add -A
    git commit -q -m "chore: initial fixture"
    git tag -a v1.0.0 -m v1.0.0
)

# 1. Manual floor with nothing pending: forcing 'major' on a docs:-only
#    cycle forces OVERALL to major with a manual-override reason.
(
    cd "${FIXTURE}" || exit 1
    echo "docs update" >> README-placeholder.md
    git add -A
    git commit -q -m "docs: unrelated documentation tweak"
)
PLAN_FORCE_NONE="$(cd "${FIXTURE}" && WB_RELEASE_FORCE_SEVERITY=major "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if grep -q "^OVERALL|1\.0\.0|2\.0\.0|major|manual override (workflow_dispatch): requested at least 'major'\$" <<< "${PLAN_FORCE_NONE}"; then
    ok "manual floor on a none-severity cycle forces OVERALL to major with a manual-override reason"
else
    fail "manual floor on a none-severity cycle produced the wrong OVERALL line: ${PLAN_FORCE_NONE}"
fi

(
    cd "${FIXTURE}" || exit 1
    git checkout -q -B main v1.0.0
)

# 2. Manual floor is a floor, not a downgrade: a pending feat: (minor)
#    commit plus a 'patch' manual dispatch still ships minor, with the
#    natural reason, not a manual-override one.
(
    cd "${FIXTURE}" || exit 1
    echo "feat update" >> README-placeholder.md
    git add -A
    git commit -q -m "feat: add a new capability"
)
# shellcheck disable=SC2209
PLAN_NO_DOWNGRADE="$(cd "${FIXTURE}" && WB_RELEASE_FORCE_SEVERITY=patch "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if grep -q '^OVERALL|1\.0\.0|1\.1\.0|minor|highest-severity qualifying commit$' <<< "${PLAN_NO_DOWNGRADE}"; then
    ok "manual 'patch' floor does not downgrade a pending minor change; reason stays natural"
else
    fail "manual floor incorrectly changed severity or reason: ${PLAN_NO_DOWNGRADE}"
fi

(
    cd "${FIXTURE}" || exit 1
    git checkout -q -B main v1.0.0
)

# 3. Invalid WB_RELEASE_FORCE_SEVERITY value: fails loudly.
(
    cd "${FIXTURE}" || exit 1
    echo "docs update" >> README-placeholder.md
    git add -A
    git commit -q -m "docs: another unrelated tweak"
)
if (cd "${FIXTURE}" && WB_RELEASE_FORCE_SEVERITY=banana "${MODULE_RELEASE_DIR}/compute-bump.sh" >/dev/null 2>"${WORK}/invalid.log"); then
    fail "compute-bump.sh did not fail on an invalid WB_RELEASE_FORCE_SEVERITY value"
else
    ok "compute-bump.sh fails loudly on an invalid WB_RELEASE_FORCE_SEVERITY value"
fi
if grep -qi "invalid WB_RELEASE_FORCE_SEVERITY" "${WORK}/invalid.log"; then
    ok "invalid WB_RELEASE_FORCE_SEVERITY value logs a clear error"
else
    fail "no clear error logged for an invalid WB_RELEASE_FORCE_SEVERITY value"
fi

(
    cd "${FIXTURE}" || exit 1
    git checkout -q -B main v1.0.0
)

# 4. A fully manual, zero-qualifying-commit release auto-inserts a
#    synthetic CHANGELOG entry instead of failing (docs/decisions-log.md
#    D69, workbench-core).
(
    cd "${FIXTURE}" || exit 1
    # Realistic shape -- a previous release still sits below [Unreleased].
    # Copilot review finding on PR #94: a fixture that always puts
    # [Unreleased] at end-of-file hides a blank-line-eating bug in the
    # insertion helper.
    printf '# Changelog\n\n## [Unreleased]\n\n## [1.0.0] - 2026-01-01\n\n### Fixed\n\n- something\n' > CHANGELOG.md
    echo "docs update" >> README-placeholder.md
    git add -A
    git commit -q -m "docs: yet another unrelated tweak"
)
# shellcheck disable=SC2209
PLAN_GATE="$(cd "${FIXTURE}" && WB_RELEASE_FORCE_SEVERITY=patch "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if (cd "${FIXTURE}" && WB_RELEASE_MANUAL_REASON="test reason" "${MODULE_RELEASE_DIR}/apply-bump.sh" "${PLAN_GATE}" 2>"${WORK}/manual-gate.log"); then
    ok "apply-bump.sh auto-inserts a synthetic CHANGELOG entry for a manual, zero-qualifying-commit release instead of failing"
else
    fail "apply-bump.sh failed on a manual, zero-qualifying-commit release: $(cat "${WORK}/manual-gate.log")"
fi
if grep -qF -- '- test reason' "${FIXTURE}/CHANGELOG.md"; then
    ok "the synthetic CHANGELOG entry uses the dispatch's reason text"
else
    fail "the synthetic CHANGELOG entry did not contain the dispatch's reason text"
fi
SPACING_CHECK="$(awk '/^- test reason$/ { getline a; getline b; print (a == "" && b == "## [1.0.0] - 2026-01-01") ? "ok" : "bad: [" a "] [" b "]" }' "${FIXTURE}/CHANGELOG.md")"
if [[ "${SPACING_CHECK}" == "ok" ]]; then
    ok "a blank line separates the synthetic entry from the next release heading (no eaten blank line)"
else
    fail "the synthetic entry's spacing before the next release heading is wrong: ${SPACING_CHECK}"
fi

(
    cd "${FIXTURE}" || exit 1
    git checkout -q -f -B main v1.0.0
)

# 5. The gate still blocks when REAL qualifying commits exist and the
#    CHANGELOG was simply left undocumented.
(
    cd "${FIXTURE}" || exit 1
    printf '# Changelog\n\n## [Unreleased]\n' > CHANGELOG.md
    echo "feat update" >> README-placeholder.md
    git add -A
    git commit -q -m "feat: a real bump with no changelog entry, dispatched manually too"
)
# shellcheck disable=SC2209
PLAN_REAL_WORK="$(cd "${FIXTURE}" && WB_RELEASE_FORCE_SEVERITY=patch "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if (cd "${FIXTURE}" && "${MODULE_RELEASE_DIR}/apply-bump.sh" "${PLAN_REAL_WORK}" 2>"${WORK}/manual-real-work.log"); then
    fail "apply-bump.sh did not fail with an empty [Unreleased] section when real qualifying commits exist under manual dispatch"
else
    ok "CHANGELOG gate still blocks a manual dispatch when real qualifying commits exist and weren't documented"
fi

# 6. A recalled release: v1.1.0 is in CHANGELOG.md, but its tag was deleted.
#    GitHub won't accept v1.1.0 again, so the fix has to be numbered after it.
(
    cd "${FIXTURE}" || exit 1
    git checkout -q -f -B main v1.0.0
    printf '# Changelog\n\n## [Unreleased]\n\n## [1.1.0] - 2026-01-02\n\n## [1.0.0] - 2026-01-01\n' > CHANGELOG.md
    git add -A
    git commit -q -m "chore(release): v1.1.0"
    echo "the fix" >> README-placeholder.md
    git add -A
    git commit -q -m "fix: what was wrong with v1.1.0"
)
PLAN_RECALLED="$(cd "${FIXTURE}" && "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if [[ "${PLAN_RECALLED}" == "OVERALL|1.1.0|1.1.1|patch|"* ]]; then
    ok "the release after a recalled v1.1.0 is v1.1.1"
else
    fail "wrong version after a recalled release: ${PLAN_RECALLED}"
fi

# 7. CHANGELOG.md behind the tag: the tag decides.
(
    cd "${FIXTURE}" || exit 1
    git tag -a v1.10.0 -m v1.10.0
    echo "another fix" >> README-placeholder.md
    git add -A
    git commit -q -m "fix: another"
)
PLAN_TAG_AHEAD="$(cd "${FIXTURE}" && "${MODULE_RELEASE_DIR}/compute-bump.sh" 2>/dev/null)"
if [[ "${PLAN_TAG_AHEAD}" == "OVERALL|1.10.0|1.10.1|patch|"* ]]; then
    ok "a tag newer than CHANGELOG.md still sets the version"
else
    fail "wrong version when the tag is ahead: ${PLAN_TAG_AHEAD}"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
