#!/usr/bin/env bash
# .github/scripts/module-ci/shell-checks-lib.sh
#
# Shared by the clean-shell checks: module CI's check-clean-shell.sh (D94)
# and the ecosystem smoke test, .github/scripts/ecosystem/check-ecosystem.sh
# (D99). Sourced, never run. Needs core's lib/core/prereqs.sh and
# lib/core/functions.sh sourced first (for _WB_SHELL_PREREQS_REQUIRED,
# _extract_function_names and _extract_alias_names), and HOME and the XDG_*
# variables pointing at the isolated install under test.
#
# GitHub-runner-only (Bash 4+ allowed per AGENTS.md), but kept to bash 3.2
# like the scripts that source it.

# _wb_ci_make_bare_bin <dir>
# Fills <dir> with symlinks to core's required prereqs, baseline utilities
# and both shells: a PATH on which every optional tool is absent.
_wb_ci_make_bare_bin() {
    local dir="$1" bin path
    local -a baseline=(
        bash zsh uname sleep kill
        cat cp mv rm mkdir rmdir ln ls touch chmod readlink basename dirname
        head tail sort uniq wc cut tee date env mktemp id groups printf test expr
        find xargs stat hostname tput
        # macOS's /etc/zshrc runs `locale` in every interactive zsh (D95).
        locale
    )
    mkdir -p "${dir}"
    for bin in "${_WB_SHELL_PREREQS_REQUIRED[@]}" "${baseline[@]}"; do
        path="$(command -v "${bin}" 2>/dev/null)"
        [[ -n "${path}" && "${path}" == /* ]] && ln -sf "${path}" "${dir}/${bin}"
    done
}

# A handler that records the name of any command that was not found, then
# fails as bash and zsh do. Put in front of the commands a shell start runs
# (_wb_ci_shell_start), so a getter that runs a missing tool is caught. The
# loader's own guard (lib/loader.sh, D151) records the misses while modules
# load; both write to WB_CI_CNF_LOG. A log file is what catches this: a
# handler that prints, or the shell's own "command not found", is silenced by
# the 2>/dev/null the offending code usually carries.
# shellcheck disable=SC2016  # expanded by the shell under test, not here
_WB_CI_CNF_HANDLERS='command_not_found_handle() { [ -n "${WORKBENCH_CNF_LOG:-}" ] && printf "%s\n" "$1" >> "${WORKBENCH_CNF_LOG}"; return 127; }
command_not_found_handler() { [ -n "${WORKBENCH_CNF_LOG:-}" ] && printf "%s\n" "$1" >> "${WORKBENCH_CNF_LOG}"; return 127; }
'

# _wb_ci_shell_start <shell-path> <PATH> <commands> <stderr-file>
# An interactive shell, through the rc stubs, in a clean environment.
# skip_global_compinit: Ubuntu's /etc/zsh/zshrc runs compinit in every
# interactive zsh, and on a GitHub runner compinit finds an fpath directory
# it calls insecure and, with no terminal to ask on, prints "compinit:
# initialization aborted" — runner noise, not a module's.
# WB_CI_CNF_LOG, when set, is passed on as WORKBENCH_CNF_LOG: the loader
# records there any missing tool module code ran while loading, and the
# handler above records any a command run afterwards (a getter) ran.
_wb_ci_shell_start() {
    local shell="$1" path="$2" cmds="$3" err="$4"
    cmds="${_WB_CI_CNF_HANDLERS}${cmds}"
    env -i \
        WORKBENCH_CNF_LOG="${WB_CI_CNF_LOG:-}" \
        HOME="${HOME}" \
        XDG_DATA_HOME="${XDG_DATA_HOME}" \
        XDG_CONFIG_HOME="${XDG_CONFIG_HOME}" \
        XDG_CACHE_HOME="${XDG_CACHE_HOME:-${HOME}/.cache}" \
        USER="${USER:-runner}" \
        TERM=dumb \
        skip_global_compinit=1 \
        PATH="${path}" \
        "${shell}" -i -c "${cmds}" 2>"${err}" </dev/null
}

# _wb_ci_cnf_check <label>
# Fails (through the calling script's fail) when module code ran a tool that
# was not installed since the last check: WB_CI_CNF_LOG holds the names, one
# per line. Empties the file either way, so each shell start is judged
# alone. Needs the calling script's fail(), and WB_CI_CNF_LOG set to an
# existing file. Counts the starts it checked and the ones that failed in
# _WB_CI_CNF_STARTS / _WB_CI_CNF_HITS, for the script's closing summary.
_WB_CI_CNF_STARTS=0
_WB_CI_CNF_HITS=0
_wb_ci_cnf_check() {
    local label="$1" names name
    [[ -n "${WB_CI_CNF_LOG:-}" && -f "${WB_CI_CNF_LOG}" ]] || return 0
    _WB_CI_CNF_STARTS=$((_WB_CI_CNF_STARTS + 1))
    [[ -s "${WB_CI_CNF_LOG}" ]] || return 0
    names="$(sort -u "${WB_CI_CNF_LOG}")"
    : > "${WB_CI_CNF_LOG}"
    _WB_CI_CNF_HITS=$((_WB_CI_CNF_HITS + 1))
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        fail "${label}: module code ran ${name} without checking it exists — wrap it in 'if command -v ${name} &>/dev/null' (docs/guide/module-authoring.md, \"Never run a tool that may be missing\")"
    done <<< "${names}"
}

# _wb_ci_filtered_stderr <file>
# Bash prints two job-control lines when -i has no terminal. Core's own
# new-shell reminder that a file is waiting on the user ('wb files status')
# is not the module's: a module with preference layers (D174) leaves some
# waiting until someone answers, and CI never does. Nothing else on stderr
# is acceptable.
_wb_ci_filtered_stderr() {
    grep -vE "cannot set terminal process group|no job control in this shell|workbench: [0-9]+ file\(s\) need your decision" "$1"
}

# _wb_ci_loader_path_check
# Shell commands that fail, by name, when the loader's own path didn't
# survive the start (a chpwd hook or CDPATH output captured into it, D96).
# Not 'exit': an interactive bash prints "exit" to stderr when it runs.
# shellcheck disable=SC2016  # expanded by the shell under test, not here
_WB_CI_LOADER_PATH_CHECK='[[ -f "${WORKBENCH_LOADER_PATH:-}" ]] || echo "bad WORKBENCH_LOADER_PATH: [${WORKBENCH_LOADER_PATH:-}]" >&2'

# _wb_ci_module_names <module-name>
# The module's own public function and alias names, from the shell files
# it registered (its register.list): what any working getter of that
# module must show, either as usable or under "available once tooling is
# installed". Prints nothing when the module registers no shell files.
_wb_ci_module_names() {
    local list="${XDG_DATA_HOME}/workbench/modules/$1/register.list" f _tier
    local -a files=()
    [[ -f "${list}" ]] || return 0
    while IFS='|' read -r f _tier; do
        [[ -n "${f}" && -f "${f}" ]] && files+=("${f}")
    done < "${list}"
    [[ ${#files[@]} -gt 0 ]] || return 0
    { _extract_function_names "${files[@]}"; _extract_alias_names "${files[@]}"; } | sort -u
}

# _wb_ci_lists_a_module_name <getter-output-file> <names>
# True when the getter's output names at least one of <names> (one per
# line) as a whole word. With no names (a completions-only module), any
# [INFO] header is enough.
_wb_ci_lists_a_module_name() {
    local out="$1" names="$2" n
    if [[ -z "${names}" ]]; then
        grep -q '\[INFO\]' "${out}"
        return
    fi
    while IFS= read -r n; do
        [[ -z "${n}" ]] && continue
        grep -qwF -- "${n}" "${out}" && return 0
    done <<< "${names}"
    return 1
}
