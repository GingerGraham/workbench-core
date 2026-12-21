#!/usr/bin/env bash
# tests/check-preferences.sh — D174: preference layers are added where the
# user has no config only once they say yes.
#
# Drives 'wb add' / 'wb update' / 'wb files' through bin/wb as a subprocess
# against two local bare-repo fixture modules:
#   pref  a vimrc layer marked preference: true (with a summary) and an
#         unmarked gitconfig layer — the baseline stays as it was
#   tmx   an unmarked tmux.conf layer, for the mixed case
# The question is answered through a pty (script(1)), so /dev/tty is real
# while stdin is not the terminal; the no-terminal cases run without a
# controlling terminal (setsid where it exists).
#
# SC2088: '~/...' is quoted on purpose — ledger keys are the literal ~/-form.
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2030/SC2031: the fixtures are built in subshells with their own HOME on
#         purpose; every test HOME is set afterwards by new_home.
# shellcheck disable=SC2088,SC2015,SC2030,SC2031
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WB="${REPO_ROOT}/bin/wb"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v script &>/dev/null; then
    echo "SKIP: script(1) not installed — can't attach a pty; skipping."
    exit 0
fi

WORK="$(mktemp -d)"
# Snapshots are read-only (D120): unseal before deleting them.
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
OUT="${WORK}/out.log"
export WORKBENCH_PAGER=cat
export GIT_CONFIG_NOSYSTEM=1
# Fixture commits and tags must not pick up the host's signing settings.
export GIT_CONFIG_GLOBAL=/dev/null

# ── Fixture modules (built with their own HOME, so the test HOMEs stay clean)
FX="${WORK}/fixture"
(
    export HOME="${WORK}/buildhome"
    mkdir -p "${HOME}"

    # pref: v1 has a baseline gitconfig layer and a preference vimrc layer.
    git init -q --bare "${FX}/pref.git"
    git clone -q "${FX}/pref.git" "${FX}/pref-src" 2>/dev/null
    cd "${FX}/pref-src" || exit 1
    git config user.email t@t.com; git config user.name Test
    mkdir -p files
    printf '[init]\n\tdefaultBranch = main\n' > files/gitconfig
    printf 'set number\nset mouse=a\n' > files/vimrc
    cat > workbench.yml <<'EOF'
version: 2
core_api: ">=1.18 <2.0"
layers:
  - tool: gitconfig
    src: files/gitconfig
  - tool: vimrc
    src: files/vimrc
    preference: true
    summary:
      - line numbers, absolute and relative
      - mouse on
EOF
    git add -A; git commit -q -m v1; git branch -M main
    git push -q origin main 2>/dev/null
    git tag v1.0.0; git push -q origin v1.0.0 2>/dev/null

    # later: v1 without the vimrc layer, then v2 adding the preference layer
    git init -q --bare "${FX}/later.git"
    git clone -q "${FX}/later.git" "${FX}/later-src" 2>/dev/null
    cd "${FX}/later-src" || exit 1
    git config user.email t@t.com; git config user.name Test
    mkdir -p files
    printf '[init]\n\tdefaultBranch = main\n' > files/gitconfig
    cat > workbench.yml <<'EOF'
version: 2
core_api: ">=1.18 <2.0"
layers:
  - tool: gitconfig
    src: files/gitconfig
EOF
    git add -A; git commit -q -m v1; git branch -M main
    git push -q origin main 2>/dev/null
    git tag v1.0.0; git push -q origin v1.0.0 2>/dev/null

    # tmx: an unmarked tmux.conf layer
    git init -q --bare "${FX}/tmx.git"
    git clone -q "${FX}/tmx.git" "${FX}/tmx-src" 2>/dev/null
    cd "${FX}/tmx-src" || exit 1
    git config user.email t@t.com; git config user.name Test
    mkdir -p files
    printf 'set -g mouse on\n' > files/tmux.conf
    cat > workbench.yml <<'EOF'
version: 2
core_api: ">=1.18 <2.0"
layers:
  - tool: tmux.conf
    src: files/tmux.conf
EOF
    git add -A; git commit -q -m v1; git branch -M main
    git push -q origin main 2>/dev/null
    git tag v1.0.0; git push -q origin v1.0.0 2>/dev/null
)
PREF="${FX}/pref.git"
LATER="${FX}/later.git"
TMX="${FX}/tmx.git"

# new_home — a fresh scratch HOME, XDG under it like a real host
new_home() {
    export HOME="${WORK}/home-$1"
    export XDG_DATA_HOME="${HOME}/.local/share"
    export XDG_CONFIG_HOME="${HOME}/.config"
    rm -rf "${HOME}"; mkdir -p "${HOME}"
}

# run_notty <wb args...> — no controlling terminal: nobody can be asked
run_notty() {
    rc=0
    if command -v setsid &>/dev/null; then
        setsid -w bash "${WB}" "$@" </dev/null >"${OUT}" 2>&1 || rc=$?
    else
        bash "${WB}" "$@" </dev/null >"${OUT}" 2>&1 || rc=$?
    fi
}

# pty_run <answers> <command-string> — runs the command in a pty and types
# <answers> (printf escapes) at it. Input stays open until the command has
# finished: BSD script(1) (macOS) sends ^D the moment its stdin ends, which
# the command would read as end-of-input before the answers. Sets rc.
pty_run() {
    local answers="$1" cmd="$2" done_flag="${WORK}/pty.done" n=0
    rm -f "${done_flag}"
    cmd="${cmd}; rc=\$?; touch $(printf '%q' "${done_flag}"); exit \${rc}"
    rc=0
    {
        printf '%b' "${answers}"
        while [[ ! -e "${done_flag}" && "${n}" -lt 1200 ]]; do sleep 0.1; n=$((n + 1)); done
    } | if script --version 2>/dev/null | grep -q util-linux; then
        script -qec "${cmd}" /dev/null
    else
        script -q /dev/null bash -c "${cmd}"
    fi >"${OUT}" 2>&1 || rc=$?
}

# run_tty <answers> <wb args...> — a pty attached, stdin a pipe
run_tty() {
    local answers="$1"
    shift
    pty_run "${answers}" "echo | $(printf '%q ' bash "${WB}" "$@")"
}

mod_dir()  { printf '%s/workbench/modules/%s\n' "${XDG_DATA_HOME}" "$1"; }
pending()  { cat "$(mod_dir "$1")/files.pending" 2>/dev/null; }
policy()   { grep "^$2|" "$(mod_dir "$1")/files.policy" 2>/dev/null; }
asked()    { grep -q "These modules would touch config you already have\|You have no config for these" "${OUT}"; }
times_asked() { grep -c "You have no config for these" "${OUT}"; }
blocks_stripped() { awk '/^[#"] >>> workbench /{i=1} !i{print} /^[#"] <<< workbench /{i=0}' "$1"; }

# ── 1. fresh HOME, a terminal, Enter: the tool's own defaults ───────────────
new_home enter
run_tty '\n' add pref "${PREF}" --private --accept-third-party
[[ ! -e "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|skip" && -z "$(pending pref)" ]] \
    && ok "Enter: no ~/.vimrc, policy vimrc|skip, nothing pending" || { fail "Enter keeps the tool's defaults (rc ${rc})"; cat "${OUT}"; }
grep -q '>>> workbench pref/gitconfig under >>>' "${HOME}/.gitconfig" 2>/dev/null \
    && ok "Enter: the baseline gitconfig layer is created as before" || { fail "baseline gitconfig"; cat "${OUT}"; }

# ── 2. u: the file is created with the block, no confirmation ───────────────
new_home use
run_tty 'u\n' add pref "${PREF}" --private --accept-third-party
[[ -f "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|managed" ]] \
    && grep -q '>>> workbench pref/vimrc under >>>' "${HOME}/.vimrc" && grep -q 'defaults.vim' "${HOME}/.vimrc" \
    && ok "u: ~/.vimrc holds the block and the defaults.vim lines; policy vimrc|managed" || { fail "u creates the file (rc ${rc})"; cat "${OUT}"; cat "${HOME}/.vimrc" 2>/dev/null; }
! grep -q '\[y/N\]\|backed up first' "${OUT}" \
    && ok "u: no confirmation — nothing was replaced" || { fail "u asked to confirm"; cat "${OUT}"; }

# ── 3. the question shows every summary line ────────────────────────────────
new_home summary
run_tty 'q\n' add pref "${PREF}" --private --accept-third-party
grep -q 'line numbers, absolute and relative' "${OUT}" && grep -q 'mouse on' "${OUT}" && asked \
    && ok "the question lists the layer's summary" || { fail "summary in the question"; cat "${OUT}"; }
[[ ! -e "${HOME}/.vimrc" ]] && ok "q: nothing created" || fail "q created ~/.vimrc"

# ── 4. c, d, then k ─────────────────────────────────────────────────────────
new_home choose
run_tty 'c\nd\nk\n' add pref "${PREF}" --private --accept-third-party
grep -q 'You have none' "${OUT}" && grep -q 'set mouse=a' "${OUT}" && [[ "$(grep -c 'add workbench.s defaults' "${OUT}")" -ge 2 ]] \
    && ok "c, d: the summary and the module's file, then the same question again" || { fail "d on a stock row"; cat "${OUT}"; }
[[ ! -e "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|skip" ]] \
    && ok "c, k: no file, policy skip" || fail "c, k left $(policy pref vimrc)"

# ── 5. no terminal, no flag: undecided, then resolve ────────────────────────
new_home notty
run_notty add pref "${PREF}" --private --accept-third-party
[[ ! -e "${HOME}/.vimrc" && -z "$(policy pref vimrc)" && "$(pending pref)" == "~/.vimrc#under|undecided" ]] \
    && ok "no terminal: no file, no policy row, files.pending lists ~/.vimrc#under|undecided" || { fail "no terminal (rc ${rc}): pending '$(pending pref)'"; cat "${OUT}"; }
run_notty files status
grep -q 'Waiting on you' "${OUT}" && grep -q 'no config of yours; defaults not added' "${OUT}" \
    && ok "wb files status: under 'Waiting on you'" || { fail "status"; cat "${OUT}"; }
run_notty files resolve pref vimrc use --yes
[[ -f "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|managed" && -z "$(pending pref)" ]] \
    && ok "resolve use --yes: file created, policy managed, pending cleared" || { fail "resolve use (rc ${rc})"; cat "${OUT}"; }

# ── 6. --keep-files and --use-files --yes ───────────────────────────────────
new_home keepflag
run_notty add pref "${PREF}" --private --accept-third-party --keep-files
[[ ! -e "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|skip" ]] \
    && ok "--keep-files: policy skip, no file" || { fail "--keep-files (rc ${rc})"; cat "${OUT}"; }
new_home useflag
run_notty add pref "${PREF}" --private --accept-third-party --use-files --yes
[[ -f "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|managed" ]] \
    && ! grep -q 'backed up first\|Use workbench.s version' "${OUT}" \
    && ok "--use-files --yes: the file is created, no confirmation output for it" || { fail "--use-files (rc ${rc})"; cat "${OUT}"; }

# ── 7. mixed: your tmux.conf plus no vimrc — one question ───────────────────
new_home mixed
printf 'set -g mouse off\n' > "${HOME}/.tmux.conf"
cp "${HOME}/.tmux.conf" "${WORK}/t0"
# Quitting leaves a module registered but staged; the next 'wb update' asks
# once for every staged module together.
run_tty 'q\n' add pref "${PREF}" --private --accept-third-party
run_tty 'q\n' add tmx "${TMX}" --private --accept-third-party
# A bare 'wb update' only visits modules that update themselves.
run_notty trust pref --yes
run_notty trust tmx --yes
run_tty 'k\n' update
[[ "$(times_asked)" -eq 1 ]] && grep -q 'These modules would touch config you already have' "${OUT}" && grep -q 'mouse on' "${OUT}" \
    && ok "mixed: your tmux.conf and a missing vimrc share one question" || { fail "mixed question (asked $(times_asked)x, rc ${rc})"; cat "${OUT}"; }
blocks_stripped "${HOME}/.tmux.conf" | cmp -s - "${WORK}/t0" && grep -q 'workbench tmx/tmux.conf' "${HOME}/.tmux.conf" \
    && [[ ! -e "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|skip" ]] \
    && ok "mixed, k: tmux layered as D84 says, no vimrc" || { fail "mixed keep"; cat "${HOME}/.tmux.conf"; }

# ── 8. timer path: a later release adds a preference layer ──────────────────
new_home later
run_notty add later "${LATER}" --private --accept-third-party
run_notty trust later --yes
(
    export HOME="${WORK}/buildhome"
    cd "${FX}/later-src" || exit 1
    printf 'set number\n' > files/vimrc
    cat > workbench.yml <<'EOF'
version: 2
core_api: ">=1.18 <2.0"
layers:
  - tool: gitconfig
    src: files/gitconfig
  - tool: vimrc
    src: files/vimrc
    preference: true
    summary:
      - line numbers
EOF
    git add -A; git commit -q -m v2
    git push -q origin main 2>/dev/null
    git tag v2.0.0; git push -q origin v2.0.0 2>/dev/null
)
run_notty update later
[[ ! -e "${HOME}/.vimrc" && "$(pending later)" == "~/.vimrc#under|undecided" ]] \
    && ok "unattended update adding a preference layer: nothing written, listed undecided" || { fail "timer path (rc ${rc}): pending '$(pending later)'"; cat "${OUT}"; }

# ── 9. review: a block core added without asking, on an older host ──────────
new_home review
run_notty add pref "${PREF}" --private --accept-third-party --use-files --yes
run_notty files policy pref vimrc default
cp "${HOME}/.vimrc" "${WORK}/v0"
[[ "$(pending pref)" == "~/.vimrc#under|review" ]] \
    && ok "review: a created, block-only file with no policy row is listed once" || { fail "review pending '$(pending pref)'"; cat "${OUT}"; }
run_notty files resolve pref vimrc use --yes
[[ "$(policy pref vimrc)" == "vimrc|managed" ]] && cmp -s "${HOME}/.vimrc" "${WORK}/v0" && [[ -z "$(pending pref)" ]] \
    && ok "review, use: policy managed, the file byte-identical, pending clears" || { fail "review use (rc ${rc})"; cat "${OUT}"; }
run_notty files policy pref vimrc default
run_notty files resolve pref vimrc keep --yes
[[ ! -e "${HOME}/.vimrc" && "$(policy pref vimrc)" == "vimrc|skip" && -z "$(pending pref)" ]] \
    && ok "review, keep: the file goes, ledger restored, policy skip" || { fail "review keep (rc ${rc}): $(policy pref vimrc)"; cat "${OUT}"; }
grep -q '^~/.vimrc#under|layer|restored|' "$(mod_dir pref)/files.list" 2>/dev/null \
    && ok "review, keep: the ledger row is restored" || { fail "ledger after keep"; cat "$(mod_dir pref)/files.list"; }
run_notty update pref
[[ ! -e "${HOME}/.vimrc" ]] && ok "review, keep: the next update doesn't recreate it" || fail "update recreated ~/.vimrc"

# ── 10. no review once the user has added lines ─────────────────────────────
new_home edited
run_notty add pref "${PREF}" --private --accept-third-party --use-files --yes
run_notty files policy pref vimrc default
printf 'set nonumber\n' >> "${HOME}/.vimrc"
run_notty files status
[[ -z "$(pending pref)" ]] \
    && ok "no review when you have added lines to the file" || { fail "review with user lines: $(pending pref)"; }

# ── 11. policy default after skip with no file: undecided again ─────────────
new_home again
run_notty add pref "${PREF}" --private --accept-third-party --keep-files
run_notty files policy pref vimrc default
[[ ! -e "${HOME}/.vimrc" && "$(pending pref)" == "~/.vimrc#under|undecided" ]] \
    && ok "policy default after skip: undecided again" || { fail "policy default (rc ${rc}): pending '$(pending pref)'"; cat "${OUT}"; }

# ── 12. a symlinked ~/.vimrc stays 'linked' ─────────────────────────────────
new_home linked
mkdir -p "${HOME}/dotfiles"; printf 'set nu\n' > "${HOME}/dotfiles/vimrc"; ln -s "${HOME}/dotfiles/vimrc" "${HOME}/.vimrc"
run_notty add pref "${PREF}" --private --accept-third-party
[[ "$(pending pref)" == "~/.vimrc#under|linked" ]] \
    && ok "symlinked ~/.vimrc: listed once, as linked" || { fail "symlink (rc ${rc}): pending '$(pending pref)'"; cat "${OUT}"; }

# ── 13. an interactive 'wb update' offers the choice ────────────────────────
new_home update
run_notty add pref "${PREF}" --private --accept-third-party
run_tty 'l\n' update pref
grep -q 'line numbers, absolute and relative' "${OUT}" && grep -q "You have no config of your own here" "${OUT}" \
    && [[ "$(pending pref)" == "~/.vimrc#under|undecided" && ! -e "${HOME}/.vimrc" ]] \
    && ok "wb update on a terminal: the prompt shows the summary; l leaves it pending" || { fail "update prompt (rc ${rc})"; cat "${OUT}"; }
run_tty 'u\n' update pref
[[ -f "${HOME}/.vimrc" && -z "$(pending pref)" ]] \
    && ok "wb update on a terminal: u adds the defaults" || { fail "update u (rc ${rc})"; cat "${OUT}"; }

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
