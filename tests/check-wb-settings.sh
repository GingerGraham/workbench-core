#!/usr/bin/env bash
# tests/check-wb-settings.sh — D141 acceptance check.
#
# 'wb settings' finds and opens the user's settings.sh (D22) and the module
# override files in local/overrides/ (D48). Covers: 'path' (missing, present,
# a module's, a module with no file, bad names); 'list' (numbering, the
# "not there yet" and "none" texts, the bash -n suffixes, no arguments);
# bare 'wb settings' without and with a terminal (a number, a zero-padded
# number, Enter, an out-of-range number, a non-number); 'edit' creating
# settings.sh, the editor words (EDITOR="cmd --flag", VISUAL before EDITOR),
# the "no changes" path, the bash -n offer to edit again, a module with no
# overrides file, no terminal, and bad arguments; the completion helper; and
# the 'wb' shell-function wrapper, which doesn't reload after 'list' or
# 'path' but does after 'edit'.
#
# CI has no /dev/tty, so _wb_have_tty, _wb_settings_pick_read and
# _wb_settings_again are replaced per case, and the editors are stub scripts.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
# If the suite dies while sourcing lib/loader.sh (whose errors go to a log),
# show that log so the cause isn't lost.
# shellcheck disable=SC2317,SC2329  # run by the EXIT trap (SC2317 on shellcheck < 0.11)
cleanup() {
    local rc=$?
    if [[ "${rc}" -ne 0 && -s "${WORK}/loader-source.log" ]]; then
        echo "--- lib/loader.sh source log ---"
        cat "${WORK}/loader-source.log"
    fi
    rm -rf "${WORK}"
}
trap cleanup EXIT

export HOME="${WORK}/home"
export XDG_CONFIG_HOME="${WORK}/config"
export XDG_DATA_HOME="${WORK}/data"
export XDG_CACHE_HOME="${WORK}/cache"
mkdir -p "${HOME}"
unset VISUAL
unset EDITOR

# shellcheck source=bin/wb
source "${REPO_ROOT}/bin/wb" >"${WORK}/source.log" 2>&1

LOCAL_DIR="${XDG_CONFIG_HOME}/workbench/local"
SETTINGS="${LOCAL_DIR}/settings.sh"
OVERRIDES="${LOCAL_DIR}/overrides"
SHELL_OVERRIDE="${OVERRIDES}/shell.sh"
MARKER="${WORK}/editor-ran"

# ── Stub editors ────────────────────────────────────────────────────────────
STUBS="${WORK}/stubs"
mkdir -p "${STUBS}"

# Appends a line.
cat > "${STUBS}/append" <<'EOF'
#!/usr/bin/env bash
echo "# appended by stub" >> "$1"
EOF

# Changes nothing, and leaves a marker so a test can tell it ran.
cat > "${STUBS}/noop" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${MARKER}"
EOF

# Writes a syntax error.
cat > "${STUBS}/break" <<'EOF'
#!/usr/bin/env bash
echo "if then fi (" >> "$1"
EOF

# Appends a line only when its first argument is --flag, and edits the
# file named by the second.
cat > "${STUBS}/flagged" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--flag" ]]; then
    echo "# appended with flag" >> "$2"
fi
EOF

# Breaks the file the first time it runs, fixes it the second time.
cat > "${STUBS}/break-then-fix" <<EOF
#!/usr/bin/env bash
count_file="${WORK}/break-then-fix.count"
count=0
[[ -f "\${count_file}" ]] && count="\$(cat "\${count_file}")"
count=\$((count + 1))
echo "\${count}" > "\${count_file}"
if [[ "\${count}" -eq 1 ]]; then
    echo "if then fi (" >> "\$1"
else
    echo "# fixed" > "\$1"
fi
EOF
chmod +x "${STUBS}"/*

# ── Helpers ─────────────────────────────────────────────────────────────────
reset_fixture() {
    rm -rf "${LOCAL_DIR}" "${MARKER}" "${WORK}/break-then-fix.count" "${WORK}/again.count"
    mkdir -p "${OVERRIDES}"
    echo "export WORKBENCH_FIXTURE_VALUE=1" > "${SHELL_OVERRIDE}"
    unset VISUAL
    EDITOR="${STUBS}/noop"
    export EDITOR
    ANSWER=""
    AGAIN_RC=1
}

have_tty()    { _wb_have_tty() { return 0; }; }
have_no_tty() { _wb_have_tty() { return 1; }; }

# The picker returns whatever ANSWER holds; the again-question returns
# AGAIN_RC and counts how often it was asked.
_wb_settings_pick_read() { printf '%s\n' "${ANSWER}"; }
_wb_settings_again() {
    local count=0
    [[ -f "${WORK}/again.count" ]] && count="$(cat "${WORK}/again.count")"
    echo $((count + 1)) > "${WORK}/again.count"
    return "${AGAIN_RC}"
}

editor_ran() { [[ -f "${MARKER}" ]]; }
again_count() { [[ -f "${WORK}/again.count" ]] && cat "${WORK}/again.count" || echo 0; }

# ── 1. path ─────────────────────────────────────────────────────────────────
reset_fixture
have_tty
out="$(_wb_cmd_settings path 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"doesn't exist yet"* && "${out}" == *"wb settings edit"* ]]; then
    ok "path with no settings.sh: exits 1 and points to 'wb settings edit'"
else
    fail "path with no settings.sh: rc=${rc}, out=${out}"
fi

_wb_scaffold_local_overrides >/dev/null 2>&1
out="$(_wb_cmd_settings path 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == "${SETTINGS}" ]]; then
    ok "path after scaffolding: prints the absolute settings.sh path"
else
    fail "path after scaffolding: rc=${rc}, out=${out}"
fi

out="$(_wb_cmd_settings path shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == "${SHELL_OVERRIDE}" ]]; then
    ok "path shell: prints the overrides path"
else
    fail "path shell: rc=${rc}, out=${out}"
fi

out="$(_wb_cmd_settings path shell.sh 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == "${SHELL_OVERRIDE}" ]]; then
    ok "path shell.sh: a trailing .sh is accepted"
else
    fail "path shell.sh: rc=${rc}, out=${out}"
fi

out="$(_wb_cmd_settings path git 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"no overrides file for 'git'"* ]]; then
    ok "path git (no file): exits 1"
else
    fail "path git: rc=${rc}, out=${out}"
fi

_wb_cmd_settings path a/b >/dev/null 2>&1; rc_slash=$?
_wb_cmd_settings path .x >/dev/null 2>&1; rc_dot=$?
if [[ "${rc_slash}" -eq 2 && "${rc_dot}" -eq 2 ]]; then
    ok "path a/b and path .x exit 2"
else
    fail "path a/b exited ${rc_slash}, path .x exited ${rc_dot}; expected 2 and 2"
fi

_wb_cmd_settings path shell extra >/dev/null 2>&1; rc_extra=$?
_wb_cmd_settings path --x >/dev/null 2>&1; rc_opt=$?
if [[ "${rc_extra}" -eq 2 && "${rc_opt}" -eq 2 ]]; then
    ok "path with two names, and path --x, exit 2"
else
    fail "path shell extra exited ${rc_extra}, path --x exited ${rc_opt}; expected 2 and 2"
fi

# ── 2. list ─────────────────────────────────────────────────────────────────
reset_fixture
out="$(_wb_cmd_settings list 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == *"  1) ${SETTINGS}  (not there yet — editing it creates it)"* ]]; then
    ok "list: settings.sh is 1), with the 'not there yet' text while it's missing"
else
    fail "list with no settings.sh: rc=${rc}, out=${out}"
fi
if [[ "${out}" == *"  2) shell "*"${SHELL_OVERRIDE}"* ]]; then
    ok "list: the shell override is 2)"
else
    fail "list: expected '2) shell <path>', got: ${out}"
fi

_wb_scaffold_local_overrides >/dev/null 2>&1
out="$(_wb_cmd_settings list 2>&1)"
if [[ "${out}" == *"  1) ${SETTINGS}"$'\n'* && "${out}" != *"not there yet"* ]]; then
    ok "list: no 'not there yet' text once settings.sh exists"
else
    fail "list with settings.sh present: ${out}"
fi

rm -f "${SHELL_OVERRIDE}"
out="$(_wb_cmd_settings list 2>&1)"
if [[ "${out}" == *"  none — none of your modules ships an overrides file"* ]]; then
    ok "list: the 'none' line shows when overrides/ is empty"
else
    fail "list with empty overrides/: ${out}"
fi

rm -rf "${OVERRIDES}"
out="$(_wb_cmd_settings list 2>&1)"
if [[ "${out}" == *"  none — none of your modules ships an overrides file"* ]]; then
    ok "list: the 'none' line shows when overrides/ is absent"
else
    fail "list with no overrides/: ${out}"
fi

mkdir -p "${OVERRIDES}"
echo "if then fi (" > "${SHELL_OVERRIDE}"
echo "if then fi (" >> "${SETTINGS}"
out="$(_wb_cmd_settings list 2>&1)"
if [[ "${out}" == *"${SETTINGS}  — syntax error, reported in every new shell"* ]]; then
    ok "list: a broken settings.sh gets the 'reported in every new shell' suffix"
else
    fail "list with broken settings.sh: ${out}"
fi
if [[ "${out}" == *"${SHELL_OVERRIDE}  — syntax error, workbench skips it"* ]]; then
    ok "list: a broken overrides file gets the 'workbench skips it' suffix"
else
    fail "list with broken overrides file: ${out}"
fi

_wb_cmd_settings list extra >/dev/null 2>&1; rc=$?
if [[ "${rc}" -eq 2 ]]; then
    ok "list extra exits 2"
else
    fail "list extra exited ${rc}, expected 2"
fi

_wb_cmd_settings bogus >/dev/null 2>&1; rc=$?
if [[ "${rc}" -eq 2 ]]; then
    ok "an unknown subcommand exits 2"
else
    fail "settings bogus exited ${rc}, expected 2"
fi

# ── 3. Bare, no terminal ────────────────────────────────────────────────────
reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
have_no_tty
out="$(_wb_cmd_settings 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == *"  1) ${SETTINGS}"* && "${out}" == *"  2) shell "* && "${out}" != *"Edit which?"* ]]; then
    ok "bare, no terminal: prints the list, doesn't ask, exits 0"
else
    fail "bare, no terminal: rc=${rc}, out=${out}"
fi
if ! editor_ran; then
    ok "bare, no terminal: the editor never ran"
else
    fail "bare, no terminal: the editor ran"
fi

# ── 4. Bare, terminal ───────────────────────────────────────────────────────
reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
have_tty
EDITOR="${STUBS}/append"
ANSWER="2"
out="$(_wb_cmd_settings 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${SHELL_OVERRIDE}" && ! grep -q 'appended by stub' "${SETTINGS}"; then
    ok "bare, answer 2: opens overrides/shell.sh and exits 0"
else
    fail "bare, answer 2: rc=${rc}, out=${out}"
fi

reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
EDITOR="${STUBS}/append"
ANSWER="02"
out="$(_wb_cmd_settings 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${SHELL_OVERRIDE}"; then
    ok "bare, answer 02: behaves the same as 2"
else
    fail "bare, answer 02: rc=${rc}, out=${out}"
fi

reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
ANSWER="1"
EDITOR="${STUBS}/append"
out="$(_wb_cmd_settings 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${SETTINGS}"; then
    ok "bare, answer 1: opens settings.sh"
else
    fail "bare, answer 1: rc=${rc}, out=${out}"
fi

reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
ANSWER=""
out="$(_wb_cmd_settings 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && ! editor_ran; then
    ok "bare, empty answer: exits 0, editor doesn't run"
else
    fail "bare, empty answer: rc=${rc}, ran=$(editor_ran && echo yes || echo no)"
fi

for bad in 9 x 0 2x; do
    reset_fixture
    _wb_scaffold_local_overrides >/dev/null 2>&1
    ANSWER="${bad}"
    out="$(_wb_cmd_settings 2>&1)"; rc=$?
    if [[ "${rc}" -eq 2 ]] && ! editor_ran; then
        ok "bare, answer '${bad}': exits 2, editor doesn't run"
    else
        fail "bare, answer '${bad}': rc=${rc}, ran=$(editor_ran && echo yes || echo no), out=${out}"
    fi
done

# ── 5. edit with no settings.sh ─────────────────────────────────────────────
reset_fixture
have_tty
out="$(_wb_cmd_settings edit 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && -s "${SETTINGS}" && "${out}" == *"created"* ]] && editor_ran; then
    ok "edit with no settings.sh: creates it, logs 'created', then opens it"
else
    fail "edit with no settings.sh: rc=${rc}, out=${out}"
fi
if grep -q '^# WORKBENCH_PLAIN_SHELL=true$' "${SETTINGS}" && grep -q "wb settings edit" "${SETTINGS}"; then
    ok "the created settings.sh is the default template, with the 'wb settings' header lines"
else
    fail "the created settings.sh is missing the template content or header"
fi

# ── 6. edit shell, with an editor that changes the file ─────────────────────
reset_fixture
have_tty
EDITOR="${STUBS}/append"
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${SHELL_OVERRIDE}" && [[ "${out}" == *"saved"* ]]; then
    ok "edit shell: exits 0, the change is there, 'saved' is logged"
else
    fail "edit shell: rc=${rc}, out=${out}"
fi

reset_fixture
EDITOR="${STUBS}/flagged --flag"
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended with flag' "${SHELL_OVERRIDE}"; then
    ok "EDITOR=\"<stub> --flag\" is split into words, and the file is the last argument"
else
    fail "EDITOR with a flag: rc=${rc}, out=${out}"
fi

reset_fixture
VISUAL="${STUBS}/append"
EDITOR="${STUBS}/noop"
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${SHELL_OVERRIDE}" && ! editor_ran; then
    ok "VISUAL takes precedence over EDITOR"
else
    fail "VISUAL precedence: rc=${rc}, out=${out}"
fi
unset VISUAL

# A file name with a quote in it must reach the editor as one argument.
reset_fixture
echo "export WORKBENCH_FIXTURE_VALUE=1" > "${OVERRIDES}/it's here.sh"
EDITOR="${STUBS}/append"
out="$(_wb_cmd_settings edit "it's here" 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 ]] && grep -q 'appended by stub' "${OVERRIDES}/it's here.sh"; then
    ok "a file name with a quote reaches the editor intact"
else
    fail "file name with a quote: rc=${rc}, out=${out}"
fi

# ── 7. edit shell, with an editor that changes nothing ──────────────────────
reset_fixture
EDITOR="${STUBS}/noop"
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == *"no changes"* ]] && editor_ran; then
    ok "edit shell, nothing changed: exits 0 and logs 'no changes'"
else
    fail "edit shell, nothing changed: rc=${rc}, out=${out}"
fi

# ── 8. edit shell, with an editor that breaks the syntax ────────────────────
reset_fixture
EDITOR="${STUBS}/break"
AGAIN_RC=1
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"workbench skips it"* ]]; then
    ok "edit shell, broken, declined: exits 1 with the 'skips it' warning"
else
    fail "edit shell, broken, declined: rc=${rc}, out=${out}"
fi

reset_fixture
_wb_scaffold_local_overrides >/dev/null 2>&1
EDITOR="${STUBS}/break"
AGAIN_RC=1
out="$(_wb_cmd_settings edit 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"every new shell will report it"* ]]; then
    ok "edit settings.sh, broken, declined: exits 1 with the 'every new shell' warning"
else
    fail "edit settings.sh, broken, declined: rc=${rc}, out=${out}"
fi

reset_fixture
EDITOR="${STUBS}/break-then-fix"
AGAIN_RC=0
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "$(cat "${WORK}/break-then-fix.count")" == "2" ]] && bash -n "${SHELL_OVERRIDE}"; then
    ok "edit shell, broken then fixed on the second edit: exits 0, file passes bash -n"
else
    fail "edit shell, broken then fixed: rc=${rc}, out=${out}"
fi
# The again-question runs in the same shell as the edit loop, so its count
# file shows it was asked exactly once.
if [[ "$(again_count)" == "1" ]]; then
    ok "the edit-again question was asked once"
else
    fail "the edit-again question was asked $(again_count) times, expected 1"
fi

# ── 9. edit for a module with no overrides file ─────────────────────────────
reset_fixture
out="$(_wb_cmd_settings edit git 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"wb settings edit"* && ! -e "${OVERRIDES}/git.sh" ]] && ! editor_ran; then
    ok "edit git (no overrides file): exits 1, points to 'wb settings edit', creates nothing"
else
    fail "edit git: rc=${rc}, out=${out}, exists=$([[ -e ${OVERRIDES}/git.sh ]] && echo yes || echo no)"
fi

# ── 10. edit with no terminal ───────────────────────────────────────────────
reset_fixture
have_no_tty
out="$(_wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"${SHELL_OVERRIDE}"* ]] && ! editor_ran; then
    ok "edit with no terminal: exits 1, the error names the file, editor doesn't run"
else
    fail "edit with no terminal: rc=${rc}, out=${out}"
fi
have_tty

# No editor at all: an empty PATH has no nano, vim or vi.
reset_fixture
unset EDITOR
out="$(PATH="${WORK}/no-such-dir" _wb_cmd_settings edit shell 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"no editor found"* ]]; then
    ok "edit with no editor anywhere: exits 1 and says to set EDITOR"
else
    fail "edit with no editor: rc=${rc}, out=${out}"
fi

# ── 11. edit with bad arguments ─────────────────────────────────────────────
reset_fixture
_wb_cmd_settings edit shell extra >/dev/null 2>&1; rc_extra=$?
_wb_cmd_settings edit --x >/dev/null 2>&1; rc_opt=$?
if [[ "${rc_extra}" -eq 2 && "${rc_opt}" -eq 2 ]] && ! editor_ran; then
    ok "edit shell extra, and edit --x, exit 2 without opening an editor"
else
    fail "edit shell extra exited ${rc_extra}, edit --x exited ${rc_opt}; expected 2 and 2"
fi

# ── 12. Completion ──────────────────────────────────────────────────────────
reset_fixture
out="$(_wb_cmd_complete settings-files 2>&1)"
if [[ "${out}" == "shell" ]]; then
    ok "__complete settings-files prints 'shell' and nothing else"
else
    fail "__complete settings-files printed: ${out}"
fi
bash_script="$(_wb_cmd_completion bash 2>&1)"
zsh_script="$(_wb_cmd_completion zsh 2>&1)"
if [[ "${bash_script}" == *'compgen -W "list edit path"'* && "${zsh_script}" == *"settings_subs=(list edit path)"* ]]; then
    ok "the bash and zsh scripts offer list, edit and path under 'wb settings'"
else
    fail "completion scripts don't list the settings subcommands"
fi

# ── 13. The 'wb' wrapper reloads after 'edit', not after 'list' or 'path' ───
# Same stub shape as tests/check-wb-module-info-no-reload.sh: a stub bin/wb
# that records each call.
CORE_DIR="${XDG_DATA_HOME}/workbench/modules/core"
mkdir -p "${CORE_DIR}/snapshots/fixture-0000000/bin"
INVOKE_LOG="${WORK}/wb-stub-invocations.log"
cat > "${CORE_DIR}/snapshots/fixture-0000000/bin/wb" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${INVOKE_LOG}"
exit 0
EOF
chmod +x "${CORE_DIR}/snapshots/fixture-0000000/bin/wb"
ln -s "${CORE_DIR}/snapshots/fixture-0000000" "${CORE_DIR}/current"
cat > "${CORE_DIR}/sync.conf" <<'EOF'
TRACK_MODE=latest
REGISTERED=true
SYNC_ENABLED=true
EOF
_wb_link_cli_bin >/dev/null 2>&1

# Start the loader from a host with no local/ directory, as
# tests/check-wb-module-info-no-reload.sh does. This suite runs under
# 'set -u', and the loader's local/*.sh pass expands an empty file list with
# "${files[@]}"; bash 3.2 (macOS) treats that as an unbound variable and ends
# the whole script. Shells that load workbench don't run with -u.
rm -rf "${LOCAL_DIR}"

# shellcheck disable=SC1090
source "${REPO_ROOT}/lib/loader.sh" >"${WORK}/loader-source.log" 2>&1

if declare -f wb >/dev/null 2>&1; then
    ok "lib/loader.sh defines 'wb' as a shell function"
else
    fail "'wb' is not a shell function after sourcing lib/loader.sh"
    cat "${WORK}/loader-source.log"
fi

for sub in "list" "path" "path shell" "--help"; do
    : > "${INVOKE_LOG}"
    unset WORKBENCH_OS
    # shellcheck disable=SC2086  # $sub is deliberately split into words
    wb settings ${sub} >/dev/null 2>&1
    if [[ -z "${WORKBENCH_OS:-}" && "$(cat "${INVOKE_LOG}")" == "settings ${sub}" ]]; then
        ok "'wb settings ${sub}' reached the real binary and did not reload"
    else
        fail "'wb settings ${sub}' reloaded, or never reached the binary (log: $(cat "${INVOKE_LOG}"))"
    fi
done

for sub in "edit shell" "edit" ""; do
    : > "${INVOKE_LOG}"
    unset WORKBENCH_OS
    # shellcheck disable=SC2086  # $sub is deliberately split into words
    wb settings ${sub} >/dev/null 2>&1
    if [[ -n "${WORKBENCH_OS:-}" ]]; then
        ok "'wb settings ${sub}' still reloads the shell"
    else
        fail "'wb settings ${sub}' did not reload the shell"
    fi
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
