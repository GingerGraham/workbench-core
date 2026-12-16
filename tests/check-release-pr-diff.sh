#!/usr/bin/env bash
# tests/check-release-pr-diff.sh — acceptance check for
# .github/scripts/release/check-release-pr-diff.sh (docs/decisions-log.md
# D167 — number assigned at build time). ci.yml skips the platform test
# jobs on a release PR only when this script passes, so it must pass the
# exact shape release.yml's propose job writes and refuse everything else.
#
# Bash 3.2 compatible: runs under macOS /bin/bash in CI.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GUARD="${REPO_ROOT}/.github/scripts/release/check-release-pr-diff.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
cd "${WORK}" || exit 1
git init -q
git config user.email t@t.com
git config user.name Test
git config commit.gpgsign false

mkdir -p lib/core bin
printf '1.4.0\n' > VERSION
printf '# Changelog\n\n## [Unreleased]\n\n- fix: something\n' > CHANGELOG.md
printf '#!/usr/bin/env bash\n_WB_BOOTSTRAP_VERSION="0.3.0"\necho boot\n' > bootstrap.sh
printf '#!/usr/bin/env bash\nfoo() { :; }\ncommand -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/core/foo.sh" "0.2.0" || true\n' > lib/core/foo.sh
printf '#!/usr/bin/env bash\nbar() { :; }\n' > lib/core/bar.sh
git add -A && git commit -q -m init
git branch -M main
BASE="$(git rev-parse HEAD)"

run_guard() { bash "${GUARD}" "$1" "$2" >/dev/null 2>&1; }

# new_release_branch <name> — a branch off BASE, checked out.
new_release_branch() { git checkout -q -b "$1" "${BASE}"; }

# bump_like_release — the edits release.yml's apply-bumps.sh makes.
bump_like_release() {
    printf '1.4.1\n' > VERSION
    printf '# Changelog\n\n## [Unreleased]\n\n## [1.4.1] - 2026-12-16\n\n- fix: something\n' > CHANGELOG.md
    sed -i.bak -E 's#_WB_BOOTSTRAP_VERSION="0.3.0"#_WB_BOOTSTRAP_VERSION="0.3.1"#' bootstrap.sh
    sed -i.bak -E 's#(_workbench_register_script_version "lib/core/foo.sh" )"0.2.0"#\1"0.2.1"#' lib/core/foo.sh
    rm -f bootstrap.sh.bak lib/core/foo.sh.bak
}

commit_all() { git add -A && git commit -q -m "$1"; }

# 1. The shape a real release PR has.
new_release_branch release/v1.4.1
bump_like_release
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then ok "bump-only release PR passes"; else fail "bump-only release PR was refused"; fi

# 2. main moved on after the release branch was cut: the merge base is used,
#    so main's own new commits are not counted against the release PR.
git checkout -q main
printf 'bar() { echo changed; }\n' >> lib/core/bar.sh
commit_all "fix: change bar"
MAIN_TIP="$(git rev-parse HEAD)"
if run_guard "${MAIN_TIP}" release/v1.4.1; then ok "main moving after the cut does not count against the release PR"; else fail "main moving after the cut was counted against the release PR"; fi

# 3. A code change beside the version line in a versioned file.
new_release_branch extra-code
bump_like_release
printf 'baz() { :; }\n' >> lib/core/foo.sh
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "extra code in a versioned file passed"; else ok "extra code in a versioned file is refused"; fi

# 4. A file with no version line changed.
new_release_branch extra-file
bump_like_release
printf 'bar() { echo sneaky; }\n' >> lib/core/bar.sh
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "an unversioned file change passed"; else ok "an unversioned file change is refused"; fi

# 5. A version line moved backwards.
new_release_branch backwards
bump_like_release
sed -i.bak -E 's#"0.2.1"#"0.1.9"#' lib/core/foo.sh && rm -f lib/core/foo.sh.bak
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a version decrease passed"; else ok "a version decrease is refused"; fi

# 6. A version line naming another file's path.
new_release_branch wrong-path
bump_like_release
sed -i.bak -E 's#"lib/core/foo.sh" "0.2.1"#"lib/core/other.sh" "0.2.1"#' lib/core/foo.sh && rm -f lib/core/foo.sh.bak
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a version line for another path passed"; else ok "a version line for another path is refused"; fi

# 7. The version line changed beyond its version.
new_release_branch line-rewrite
bump_like_release
sed -i.bak -E 's#\|\| true#|| curl example.invalid#' lib/core/foo.sh && rm -f lib/core/foo.sh.bak
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a rewritten version line passed"; else ok "a version line changed beyond its version is refused"; fi

# 8. VERSION not a clean X.Y.Z.
new_release_branch bad-version
bump_like_release
printf '1.4.1\necho extra\n' > VERSION
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a malformed VERSION passed"; else ok "a malformed VERSION is refused"; fi

# 9. VERSION unchanged.
new_release_branch no-version
bump_like_release
printf '1.4.0\n' > VERSION
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a release PR without a VERSION bump passed"; else ok "a release PR without a VERSION bump is refused"; fi

# 10. No changes at all.
new_release_branch empty
if run_guard "${BASE}" HEAD; then fail "an empty release PR passed"; else ok "an empty release PR is refused"; fi

# 11. A file deleted.
new_release_branch deletion
bump_like_release
git rm -q lib/core/bar.sh
commit_all "chore(release): v1.4.1"
if run_guard "${BASE}" HEAD; then fail "a deleted file passed"; else ok "a deleted file is refused"; fi

# 12. Usage error.
if bash "${GUARD}" "${BASE}" >/dev/null 2>&1; then fail "a missing argument passed"; else ok "a missing argument is refused"; fi

echo
echo "check-release-pr-diff: ${check_no} checks, ${FAILED} failed"
[[ "${FAILED}" -eq 0 ]]
