#!/usr/bin/env bash
# tests/check-preference-docs.sh — D174: the module-CI check that a module's
# docs carry the same list as its manifest's preference summaries
# (.github/scripts/module-ci/check-preference-docs.sh).
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the backticks in a grep pattern are markdown, not a command.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CHECK="${REPO_ROOT}/.github/scripts/module-ci/check-preference-docs.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# run_check <dir> <args...> — runs the check from <dir>, like module CI does
run_check() {
    local dir="$1"
    shift
    ( cd "${dir}" && bash "${CHECK}" "$@" ) > "${WORK}/out.log" 2>&1
}

write_manifest() {
    cat > "$1/workbench.yml" <<'EOF'
version: 2
core_api: ">=1.18 <2.0"
layers:
  - tool: tmux.conf
    src: files/tmux.conf
    preference: true
    summary:
      - mouse on
      - 10000 lines of scrollback
  - tool: vimrc
    src: files/vimrc
    preference: true
    summary:
      - line numbers, absolute and relative
EOF
}

# ── 1. a module with no preference layers: nothing to check ─────────────────
M="${WORK}/plain"; mkdir -p "${M}"
printf 'version: 2\nlayers:\n  - tool: gitconfig\n    src: files/gitconfig\n' > "${M}/workbench.yml"
printf '# plain\n' > "${M}/README.md"
run_check "${M}"; rc=$?
[[ "${rc}" -eq 0 ]] && grep -q 'No preference layers' "${WORK}/out.log" \
    && ok "no preference layers: exits 0" || { fail "no preference layers (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 2. preference layers, no markers: fails and says what to add ────────────
M="${WORK}/nomarkers"; mkdir -p "${M}"
write_manifest "${M}"
printf '# Module\n\nSome words.\n' > "${M}/README.md"
run_check "${M}"; rc=$?
[[ "${rc}" -ne 0 ]] && grep -q 'workbench:preferences:start' "${WORK}/out.log" \
    && ok "no markers: fails, naming the two marker lines" || { fail "no markers (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 3. a start marker with no end marker: fails ─────────────────────────────
M="${WORK}/noend"; mkdir -p "${M}"
write_manifest "${M}"
printf '# Module\n\n<!-- workbench:preferences:start -->\n' > "${M}/README.md"
run_check "${M}"; rc=$?
[[ "${rc}" -ne 0 ]] && grep -q "no '<!-- workbench:preferences:end -->'" "${WORK}/out.log" \
    && ok "start marker without an end marker: fails" || { fail "no end marker (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 4. markers present but the list has drifted: fails with a diff ──────────
M="${WORK}/drift"; mkdir -p "${M}"
write_manifest "${M}"
cat > "${M}/README.md" <<'EOF'
# Module

Text before.

<!-- workbench:preferences:start -->
- mouse on
<!-- workbench:preferences:end -->

Text after.
EOF
run_check "${M}"; rc=$?
[[ "${rc}" -ne 0 ]] && grep -q '^+.*10000 lines of scrollback' "${WORK}/out.log" && grep -q -- '--write' "${WORK}/out.log" \
    && ok "drift: fails with a diff and the command that fixes it" || { fail "drift (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 5. --write fixes it, then --check passes, and the prose is untouched ────
run_check "${M}" --write; rc=$?
[[ "${rc}" -eq 0 ]] && grep -q '^- 10000 lines of scrollback$' "${M}/README.md" \
    && grep -q '^\*\*tmux\*\* (`tmux.conf`)$' "${M}/README.md" && grep -q '^\*\*vim\*\* (`vimrc`)$' "${M}/README.md" \
    && grep -q '^Text before\.$' "${M}/README.md" && grep -q '^Text after\.$' "${M}/README.md" \
    && ok "--write: the section is generated from the manifest; text outside the markers is kept" \
    || { fail "--write (rc ${rc})"; cat "${WORK}/out.log" "${M}/README.md"; }
run_check "${M}" --check; rc=$?
[[ "${rc}" -eq 0 ]] && grep -q '^OK:' "${WORK}/out.log" \
    && ok "a second --check passes" || { fail "second --check (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 6. the markers in two files: fails ──────────────────────────────────────
mkdir -p "${M}/docs"
cp "${M}/README.md" "${M}/docs/defaults.md"
run_check "${M}"; rc=$?
[[ "${rc}" -ne 0 ]] && grep -q 'exactly one' "${WORK}/out.log" \
    && ok "markers in two files: fails" || { fail "two files (rc ${rc})"; cat "${WORK}/out.log"; }

# ── 7. a bad usage argument ─────────────────────────────────────────────────
run_check "${M}" --nope; rc=$?
[[ "${rc}" -eq 2 ]] && ok "an unknown argument is a usage error" || fail "usage (rc ${rc})"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
