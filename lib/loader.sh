#!/usr/bin/env bash
# lib/loader.sh — multi-root shell configuration loader.
#
# The single entry point sourced by a stub in ~/.bashrc and ~/.zshrc
# (written by `wb install`/`wb apply` — see bin/wb's _wb_write_rc_stub).
# Rewritten from workbench-precursor's shell/config/loader.sh (which assumed
# a single SHELL_CONFIG_DIR root) to walk every registered, load-enabled
# module's state directory instead (docs/architecture.md §3) — core is "module
# zero" here and goes through the exact same mechanism as any other module;
# there is no hardcoded module name or special first pass for core anywhere
# in this file.
#
# Bash 3.2 / zsh compatible throughout, deliberately: no `shopt -s
# globstar` (the donor's get-functions used this; it is a confirmed bash-4+
# construct that is a no-op or hard error on bash 3.2 — see
# tests/check-loader-multi-root.sh, which exercises this file under an
# actual bash 3.2 binary when one is available), no declare -A,
# mapfile/readarray, ${var,,}/${var^^}, or declare -n.

# ── Defensive bash state reset ───────────────────────────────────────────────
if [[ -n "${BASH_VERSION:-}" ]]; then
    set +o posix          2>/dev/null || true
    set +o noglob         2>/dev/null || true
    unset POSIXLY_CORRECT 2>/dev/null || true
fi

# ── Snapshot pre-existing prompt ownership ────────────────────────────────
# Captured before any tier content (including a workbench module's own
# prompt-owning tier) runs, so the fallback block further down can tell
# "nothing has claimed the prompt yet" apart from "the rc file's own
# pre-stub content (oh-my-zsh, p10k, starship, anything not
# workbench-aware) already claimed it" — the same hook points
# docs/decisions-log.md D50 already treats as the prompt-ownership
# contract (bash PROMPT_COMMAND / zsh precmd_functions), just read here
# before workbench has touched either. Deliberately not keyed on raw
# PS1/PROMPT — those are frequently already non-empty from a distro's own
# /etc/bashrc (confirmed on Fedora) regardless of any user customisation,
# and keying on that would disable the fallback for the common case it
# exists to serve. Known limitation: a bare custom PS1 with no prompt
# manager behind it is not caught by this — see docs/decisions-log.md D64.
_WB_LOADER_PROMPT_PRECLAIMED=false
# shellcheck disable=SC2154  # precmd_functions is zsh's own array
if [[ -n "${BASH_VERSION:-}" && -n "${PROMPT_COMMAND:-}" ]]; then
    _WB_LOADER_PROMPT_PRECLAIMED=true
elif [[ -n "${ZSH_VERSION:-}" && ${#precmd_functions[@]} -gt 0 ]]; then
    _WB_LOADER_PROMPT_PRECLAIMED=true
fi

# ── Ensure ~/.local/bin is on PATH ────────────────────────────────────────
# Some distros only add this conditionally in their default .bashrc/.zshrc,
# gated on the directory existing at rc-parse time — not guaranteed the
# first time `wb install` creates ~/.local/bin/wb (bin/wb's
# _wb_link_cli_bin). Absent entirely on stock macOS zsh. Guaranteed here
# instead, every shell start, independent of core even being registered.
#
# Added at the END, never the front (D121): a user-writable directory ahead
# of /usr/bin lets anything dropped there shadow `ls` or `sudo`. A distro
# that already puts ~/.local/bin first keeps it first — this only adds it
# when it is missing, and never moves it.
case ":${PATH}:" in
    *":${HOME}/.local/bin:"*) ;;
    *)
        # A plain "${PATH}:${HOME}/.local/bin" would start with a colon when
        # PATH is empty/unset — an empty PATH element that many shells treat
        # as the current directory (flagged in PR review).
        if [[ -z "${PATH:-}" ]]; then
            PATH="${HOME}/.local/bin"
        else
            PATH="${PATH}:${HOME}/.local/bin"
        fi
        ;;
esac
export PATH

# ── Fallback logging (before any module's log.sh, including core's own, is
#    guaranteed sourced yet) ──────────────────────────────────────────────
if ! command -v log_info &>/dev/null; then
    log_info()  { printf '[INFO]  %s\n' "$*" >&2; }
fi
if ! command -v log_warn &>/dev/null; then
    log_warn()  { printf '[WARN]  %s\n' "$*" >&2; }
fi
if ! command -v log_error &>/dev/null; then
    log_error() { printf '[ERROR] %s\n' "$*" >&2; }
fi
if ! command -v log_debug &>/dev/null; then
    log_debug() { [[ "${WORKBENCH_DEBUG:-false}" == "true" ]] && printf '[DEBUG] %s\n' "$*" >&2; return 0; }
fi

# ── Locate our own lib/ root (this file's directory) ─────────────────────────
_wb_loader_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"

# WORKBENCH_LOADER_PATH (docs/decisions-log.md D39) — this file's own full
# path, exported so the `wb` shell-function wrapper defined near the
# bottom of this file (and its `wb reload` pseudo-command) can re-source
# it without recomputing the path `_wb_write_rc_stub`'s rc-stub line
# already embeds, from a shell where `_wb_loader_lib_dir` itself may since
# have gone out of scope (it's unset at the end of every source pass,
# below).
export WORKBENCH_LOADER_PATH="${_wb_loader_lib_dir}/loader.sh"

# shellcheck source=lib/sync/state.sh
[[ -f "${_wb_loader_lib_dir}/sync/state.sh" ]] && source "${_wb_loader_lib_dir}/sync/state.sh"

# No explicit source of core/version.sh here on purpose — that would be
# exactly the kind of hardcoded "core" special-case this file must never
# have (principle 4, tests/check-loader-multi-root.sh's own check for it).
# lib/core/version.sh is registered like any other core-tier content
# (.dotfiles-sync.yml) and reaches this process the same generic way
# functions.sh already does, via the tier-sourcing loop below — so the
# registration/debug-log lines wait until after that loop, where
# _workbench_register_script_version is available if core's own tier loaded
# at all (silently absent otherwise, e.g. a synthetic test with no core
# module registered — no different from any other module's content). See
# the actual registration/debug-log calls after the tier loop below —
# placing them here instead, before core's own tier has been sourced,
# would make _workbench_register_script_version unavailable and the
# registration a silent no-op almost every real run.

# ── OS / WSL / Distro / Shell / Arch detection ────────────────────────────────
# Duplicated minimally here (rather than sourced from core's own
# functions.sh) because core's functions.sh is itself only reachable via
# module enumeration below — this is the one piece of detection that has to
# exist before any module, core included, has been located and sourced.
# _workbench_detect_platform() (lib/core/functions.sh) is idempotent and
# re-runs safely once core's own register.list is processed, without
# re-detecting (see WORKBENCH_PLATFORM_DETECTED guard there).
_raw_os="$(uname -s)"
case "${_raw_os}" in
    Linux)  WORKBENCH_OS="Linux" ;;
    Darwin) WORKBENCH_OS="Mac"   ;;
    *)      WORKBENCH_OS="Linux" ;;
esac
export WORKBENCH_OS
unset _raw_os

if [[ -f /proc/version ]] && grep -qi microsoft /proc/version 2>/dev/null; then
    WORKBENCH_WSL="true"
else
    WORKBENCH_WSL="false"
fi
export WORKBENCH_WSL

if [[ -n "${ZSH_VERSION:-}" ]]; then
    WORKBENCH_SHELL="zsh"
elif [[ -n "${BASH_VERSION:-}" ]]; then
    WORKBENCH_SHELL="bash"
else
    WORKBENCH_SHELL="sh"
fi
export WORKBENCH_SHELL

if [[ "${WORKBENCH_OS}" == "Linux" && -f /etc/os-release ]]; then
    # shellcheck disable=SC1091
    _distro_id="$(. /etc/os-release 2>/dev/null && echo "${ID:-unknown}")"
    # shellcheck disable=SC1091
    _distro_id_like="$(. /etc/os-release 2>/dev/null && echo "${ID_LIKE:-}")"
    case "${_distro_id}" in
        fedora|rhel|centos|rocky|almalinux) WORKBENCH_DISTRO="rhel" ;;
        ubuntu|debian|linuxmint|pop)        WORKBENCH_DISTRO="debian" ;;
        opensuse*|sles)                     WORKBENCH_DISTRO="suse" ;;
        manjaro|arch|endeavouros|garuda)    WORKBENCH_DISTRO="arch" ;;
        *)
            case "${_distro_id_like}" in
                *rhel*|*fedora*|*centos*) WORKBENCH_DISTRO="rhel"   ;;
                *debian*|*ubuntu*)        WORKBENCH_DISTRO="debian" ;;
                *suse*)                   WORKBENCH_DISTRO="suse"   ;;
                *arch*)                   WORKBENCH_DISTRO="arch"   ;;
                *)                        WORKBENCH_DISTRO="unknown" ;;
            esac
            ;;
    esac
    # Exact os-release ID for distro-tier file selection (D126). Only the
    # os-release(5) character set is accepted; anything else is "unknown"
    # so a basename comparison can never match on a malformed value.
    # The characters are listed, not given as ranges: a range like a-z follows
    # the locale's collation and can accept uppercase or accented letters.
    case "${_distro_id}" in
        ''|*[!abcdefghijklmnopqrstuvwxyz0123456789._-]*) WORKBENCH_DISTRO_ID="unknown" ;;
        *)                 WORKBENCH_DISTRO_ID="${_distro_id}" ;;
    esac
    unset _distro_id _distro_id_like
else
    WORKBENCH_DISTRO="unknown"
    WORKBENCH_DISTRO_ID="unknown"
fi
export WORKBENCH_DISTRO
export WORKBENCH_DISTRO_ID

WORKBENCH_ARCH="$(uname -m)"
export WORKBENCH_ARCH
WORKBENCH_PLATFORM_DETECTED="true"
export WORKBENCH_PLATFORM_DETECTED

# _wb_loader_source_sh_files_once <dir> <stamp-file> [exclude-basename]
# Sources every *.sh file directly in <dir> (nullglob-safe, no matches is a
# silent no-op), skipping [exclude-basename] if given. Each file gets a
# `bash -n` syntax smoke-test only on first sight or after it changes
# (tracked via <stamp-file>, `-nt` being a builtin test in both bash and
# zsh) — a failing file is skipped and warned about, and the stamp is
# withheld so it's re-checked (and re-warned) every start until fixed.
#
# Defined here, ahead of its first call site below (module-shipped
# overrides) rather than down by its other two call sites (the "other
# local/*.sh" pass and WORKBENCH_USER_EXT_DIR, further down this file) —
# bash requires a function to be defined before it's called, and this one
# now has to run before settings.sh's own early pass, which is sourced
# directly rather than through this helper (docs/decisions-log.md D48). One
# definition, three call sites total, never duplicated.
_wb_loader_source_sh_files_once() {
    local dir="$1" stamp="$2" exclude="${3:-}" skip_refused="${4:-}"
    local cache_dir dirty=false f base

    [[ -d "${dir}" ]] || return 0
    cache_dir="$(dirname "${stamp}")"

    if [[ -n "${ZSH_VERSION:-}" ]]; then
        setopt nullglob
    else
        shopt -s nullglob
    fi
    local files=("${dir}"/*.sh)
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        unsetopt nullglob
    else
        shopt -u nullglob
    fi

    for f in "${files[@]}"; do
        [[ -f "${f}" ]] || continue
        base="$(basename "${f}")"
        [[ -n "${exclude}" && "${base}" == "${exclude}" ]] && continue
        # A file named for a module this machine refuses (D183): the overrides
        # directory holds one <module>.sh per module, and a refused module
        # contributes nothing.
        if [[ -n "${skip_refused}" ]]; then
            case "${_wb_loader_refused}" in *" ${base%.sh} "*) continue ;; esac
        fi
        if [[ ! -f "${stamp}" ]] || [[ "${f}" -nt "${stamp}" ]]; then
            if ! bash -n "${f}" 2>/dev/null; then
                log_warn "loader: ${f} failed syntax check (bash -n) — skipping"
                dirty=true
                continue
            fi
        fi
        # shellcheck disable=SC1090
        source "${f}"
    done

    if [[ "${dirty}" == "false" ]]; then
        [[ -d "${cache_dir}" ]] || mkdir -p "${cache_dir}" 2>/dev/null
        : > "${stamp}"
    fi
}

# ── Local overrides directory (docs/decisions-log.md D22) ───────────────────────
# Machine-local, outside every module's own tree.
# ${XDG_CONFIG_HOME:-~/.config}/workbench/local/ holds `settings.sh` — the
# reserved-name direct successor to the old single-file `90-local.sh`,
# keeping exactly its two-pass semantics: sourced first (so flags it sets
# gate later tiers) and again at the very end (so it wins over anything a
# later tier also touches) — plus any number of other user-authored `*.sh`
# files, sourced once, together, filename-sorted, immediately after
# settings.sh's final pass (see below).
#
# Sourced BEFORE the "Behaviour flags" block just below, deliberately — a
# flag like WORKBENCH_PLAIN_SHELL set only in settings.sh (never exported as
# a real environment variable ahead of time) must already be a real shell
# variable by the time that block's own `${WORKBENCH_PLAIN_SHELL:-false}`
# default-and-forcing logic runs, or "settings.sh's early pass gates later
# tiers" — the documented contract this file has always claimed — would be
# true for tiers/the prompt fallback but silently false for
# WORKBENCH_SHOW_FUNCTIONS specifically (caught by
# tests/check-local-overrides.sh).
WORKBENCH_LOCAL_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local"
WORKBENCH_LOCAL_ENV="${WORKBENCH_LOCAL_DIR}/settings.sh"

# ── Modules this machine refuses (D183) ───────────────────────────────────
# With no policy file and an empty blocked.list, the usual case, this is two
# file tests. The code that reads them is only loaded when there is something
# to read, and unloaded again at the end of this file. An unusable policy file
# stops new installs and updates (the engine's job); it doesn't stop shells
# from loading what is already here. Before every pass that sources a module's
# files, the overrides included: a refused module contributes nothing.
_wb_loader_refused=" "
_wb_loader_sourced_policy="false"
if [[ -e /etc/workbench/policy.conf || -L /etc/workbench/policy.conf || -s "${_wb_loader_lib_dir}/modules/blocked.list" ]] \
    && command -v workbench_list_loadable_modules &>/dev/null; then
    if ! command -v workbench_module_refusal &>/dev/null; then
        _wb_loader_sourced_policy="true"
        # shellcheck source=lib/modules/origin.sh
        source "${_wb_loader_lib_dir}/modules/origin.sh"
        # shellcheck source=lib/modules/policy.sh
        source "${_wb_loader_lib_dir}/modules/policy.sh"
    fi
    _wb_loader_reason="$(workbench_policy_problem)"
    if [[ -n "${_wb_loader_reason}" ]]; then
        log_warn "workbench: /etc/workbench/policy.conf can't be used: ${_wb_loader_reason}"
    else
        while IFS= read -r _wb_loader_mod; do
            [[ -z "${_wb_loader_mod}" ]] && continue
            if _wb_loader_reason="$(workbench_module_refusal "${_wb_loader_mod}" \
                "$(workbench_module_conf_get "${_wb_loader_mod}" RESOLVED_SHA "")")"; then
                _wb_loader_refused="${_wb_loader_refused}${_wb_loader_mod} "
                log_warn "workbench: not loading ${_wb_loader_mod}: ${_wb_loader_reason} — see 'wb status'"
            fi
        done < <(workbench_list_loadable_modules)
    fi
    unset _wb_loader_mod _wb_loader_reason
fi

# ── Module-shipped overrides (docs/decisions-log.md D48) ────────────────────────
# ${WORKBENCH_LOCAL_DIR}/overrides/<module-name>.sh — one per module,
# deployed once by the sync engine from that module's manifest-declared
# `overrides_src`, never touched again by the engine once it exists (see
# contracts/manifest-spec.md's overrides_src section). Sourced here,
# BEFORE settings.sh's own early pass just below, so:
#   - a variable a module's opinionated default sets here is already a
#     real shell variable by the time that module's own tier content
#     runs further down this file — the same way settings.sh's early
#     pass already works for a user's own settings, ${VAR:-default}-style
#     tier code picks it up either way;
#   - a user's settings.sh, sourced immediately after this, still wins if
#     it sets the same variable — a module's shipped opinion is always
#     the lowest-precedence layer, never the last word.
# Same flat, unvalidated, filename-sorted, syntax-smoke-tested sourcing as
# the "other local/*.sh files" pass further down this file — reuses the
# identical helper just above, just a different directory and a separate
# stamp file so the two passes' change-detection never collide.
WORKBENCH_OVERRIDES_DIR="${WORKBENCH_LOCAL_DIR}/overrides"
_wb_loader_source_sh_files_once \
    "${WORKBENCH_OVERRIDES_DIR}" \
    "${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/local-overrides.stamp" \
    "" refused-modules-skipped

# shellcheck disable=SC1090
[[ -f "${WORKBENCH_LOCAL_ENV}" ]] && source "${WORKBENCH_LOCAL_ENV}"

# ── Behaviour flags ───────────────────────────────────────────────────────────
WORKBENCH_SHOW_FUNCTIONS="${WORKBENCH_SHOW_FUNCTIONS:-false}"
WORKBENCH_USER_EXT_DIR="${WORKBENCH_USER_EXT_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/user}"
WORKBENCH_USER_EXT_ENABLED="${WORKBENCH_USER_EXT_ENABLED:-true}"

WORKBENCH_PLAIN_SHELL="${WORKBENCH_PLAIN_SHELL:-false}"
if [[ "${WORKBENCH_PLAIN_SHELL}" == "true" ]]; then
    export NO_COLOR=1
    WORKBENCH_SHOW_FUNCTIONS=false
fi

# ── Homebrew on PATH (docs/decisions-log.md D134) ──────────────────────────────
# Before every tier, so env-tier files in any module see brew-installed
# commands; module-name order inside a tier can't promise that. Writes the
# variables itself rather than eval'ing `brew shellenv`: that always prepends,
# costs a subprocess per shell, and prints nothing (fpath included) when PATH
# already has the prefix.
#
# WORKBENCH_BREW_PATH: front | end | off. Default front on macOS (Homebrew's
# convention), end on Linux (distro packages win, D121). A brew directory
# already on PATH, in any position, is never moved.
#
# Inline variables, not a function: the loader leaves no helpers in the
# user's shell. Candidates are listed out because an unquoted word list isn't
# split in zsh.
_wb_brew_mode="${WORKBENCH_BREW_PATH:-}"
case "${_wb_brew_mode}" in
    front|end|off) ;;
    "")
        if [[ "${WORKBENCH_OS}" == "Mac" ]]; then _wb_brew_mode="front"; else _wb_brew_mode="end"; fi
        ;;
    *)
        log_warn "WORKBENCH_BREW_PATH='${_wb_brew_mode}' isn't front, end or off; using the default."
        if [[ "${WORKBENCH_OS}" == "Mac" ]]; then _wb_brew_mode="front"; else _wb_brew_mode="end"; fi
        ;;
esac

_wb_brew_prefix=""
if [[ "${_wb_brew_mode}" != "off" ]]; then
    if [[ -n "${HOMEBREW_PREFIX:-}" && -x "${HOMEBREW_PREFIX}/bin/brew" ]]; then
        _wb_brew_prefix="${HOMEBREW_PREFIX}"
    elif [[ "${WORKBENCH_OS}" == "Mac" ]]; then
        if [[ -x /opt/homebrew/bin/brew ]]; then
            _wb_brew_prefix="/opt/homebrew"
        elif [[ -x /usr/local/bin/brew ]]; then
            _wb_brew_prefix="/usr/local"
        fi
    else
        if [[ -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
            _wb_brew_prefix="/home/linuxbrew/.linuxbrew"
        elif [[ -x "${HOME}/.linuxbrew/bin/brew" ]]; then
            _wb_brew_prefix="${HOME}/.linuxbrew"
        fi
    fi
fi

if [[ -n "${_wb_brew_prefix}" ]]; then
    if [[ "${_wb_brew_mode}" == "front" ]]; then
        # sbin first so bin ends up ahead of it.
        for _wb_brew_dir in "${_wb_brew_prefix}/sbin" "${_wb_brew_prefix}/bin"; do
            case ":${PATH}:" in
                *":${_wb_brew_dir}:"*) ;;
                *) PATH="${_wb_brew_dir}${PATH:+:${PATH}}" ;;
            esac
        done
    else
        for _wb_brew_dir in "${_wb_brew_prefix}/bin" "${_wb_brew_prefix}/sbin"; do
            case ":${PATH}:" in
                *":${_wb_brew_dir}:"*) ;;
                *) PATH="${PATH:+${PATH}:}${_wb_brew_dir}" ;;
            esac
        done
    fi
    export PATH
    export HOMEBREW_PREFIX="${_wb_brew_prefix}"
    [[ -n "${HOMEBREW_CELLAR:-}" ]] || export HOMEBREW_CELLAR="${_wb_brew_prefix}/Cellar"
    if [[ -z "${HOMEBREW_REPOSITORY:-}" ]]; then
        if [[ -d "${_wb_brew_prefix}/Homebrew" ]]; then
            export HOMEBREW_REPOSITORY="${_wb_brew_prefix}/Homebrew"
        else
            export HOMEBREW_REPOSITORY="${_wb_brew_prefix}"
        fi
    fi
    # zsh completions: before any compinit (workbench-shell runs it in a
    # later tier). Same side of the list as PATH.
    # shellcheck disable=SC2154,SC2206  # fpath is zsh's own array
    if [[ -n "${ZSH_VERSION:-}" && -d "${_wb_brew_prefix}/share/zsh/site-functions" ]]; then
        _wb_brew_dir="${_wb_brew_prefix}/share/zsh/site-functions"
        case " ${fpath[*]} " in
            *" ${_wb_brew_dir} "*) ;;
            *)
                if [[ "${_wb_brew_mode}" == "front" ]]; then
                    fpath=("${_wb_brew_dir}" "${fpath[@]}")
                else
                    fpath=("${fpath[@]}" "${_wb_brew_dir}")
                fi
                ;;
        esac
    fi
fi
unset _wb_brew_mode _wb_brew_prefix _wb_brew_dir

# ── register.list tier resolution ─────────────────────────────────────────────
# Six tiers, sourced in this fixed order for every loadable module — the
# same order workbench-precursor's loader.sh already enforced, just no
# longer scoped to a single root. The loop below lists them literally:
# zsh does not word-split an unquoted "${var}", so iterating over a
# space-separated variable ran the loop once, with the whole string as one
# tier name, and loaded no module content at all (docs/decisions-log.md D89).
_WB_LOADER_TIERS="env core tools platform distro lazy"

# _wb_loader_should_source_by_name <tier> <basename-without-.sh>
# Shared with bin/wb's `wb functions` (lib/loader-select.sh) so both
# ask the identical question the identical way — no second, drifting copy.
# shellcheck source=lib/loader-select.sh
source "${_wb_loader_lib_dir}/loader-select.sh"

# _wb_loader_source_tier <tier>
# Sources every registered file declared for <tier>, across every loadable
# module, sorted by module name then by the file's own basename (so a
# module's own numeric-prefix convention, e.g. env/00-core.sh, env/10-x.sh,
# still governs intra-module ordering — exactly as workbench-precursor's
# env/ tier did within its single root).
_wb_loader_source_tier() {
    local tier="$1"
    local name reglist filepath filetier base

    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        case "${_wb_loader_refused}" in *" ${name} "*) continue ;; esac
        reglist="$(workbench_module_dir "${name}")/register.list"
        [[ -f "${reglist}" ]] || continue

        while IFS='|' read -r filepath filetier; do
            [[ -z "${filepath}" ]] && continue
            [[ "${filetier}" == "${tier}" ]] || continue
            [[ -f "${filepath}" ]] || continue
            base="$(basename "${filepath}")"
            base="${base%.sh}"
            _wb_loader_should_source_by_name "${tier}" "${base}" || continue
            # stdin is this loop's list. A file that read it would swallow the
            # remaining entries, and the module's later files would not load.
            # shellcheck disable=SC1090
            source "${filepath}" </dev/null
        done < <(sort -t'|' -k1,1 "${reglist}")
    done < <(workbench_list_loadable_modules)
}

# ── WORKBENCH_TRACK_<MODULE> (docs/architecture.md §9.5/D7) ────────────────────────
# Derived, read-only, exported for every registered module (core included),
# regardless of its sync-enabled state — sourced from sync.conf, never
# written back. <MODULE> is the registration name, uppercased via `tr`
# (bash 3.2 has no ${var^^}) with '-' folded to '_'.
if command -v workbench_list_registered_modules &>/dev/null; then
    while IFS= read -r _wb_track_name; do
        [[ -z "${_wb_track_name}" ]] && continue
        _wb_track_mode="$(workbench_module_conf_get "${_wb_track_name}" TRACK_MODE latest)"
        _wb_track_ref="$(workbench_module_conf_get "${_wb_track_name}" TRACK_REF "")"
        _wb_track_var="WORKBENCH_TRACK_$(printf '%s' "${_wb_track_name}" | tr '[:lower:]-' '[:upper:]_')"
        if [[ -n "${_wb_track_ref}" ]]; then
            export "${_wb_track_var}=${_wb_track_mode}:${_wb_track_ref}"
        else
            export "${_wb_track_var}=${_wb_track_mode}"
        fi
    done < <(workbench_list_registered_modules)
    unset _wb_track_name _wb_track_mode _wb_track_ref _wb_track_var
fi

# ── Prompt-engine reset, before the tier loop runs (docs/decisions-log.md
#    D50, narrowed by D110) ───────────────────────────────────────────────
# Re-sourcing this file in an already-running shell — 'source ~/.bashrc',
# or the wb() wrapper's own auto-reload after a state-changing command —
# is not a new process, so anything a previously-elected prompt engine
# hooked into the shell to render itself (bash's PROMPT_COMMAND, zsh's
# precmd_functions) is still live from the last run. A module switching which engine it elects
# (workbench-shell's WORKBENCH_OVERRIDE_PROMPT_ENGINE, D48, is the
# motivating case) correctly re-runs its own init, but nothing tears down
# the *previous* engine's hook first — well-behaved prompt tools preserve
# whatever PROMPT_COMMAND already contains rather than overwriting it, which
# is exactly wrong the moment one is meant to replace another.
#
# D50 fixed that by clearing PROMPT_COMMAND outright on every reload. That
# also deleted hooks workbench never added — a prompt tool's own, a
# terminal-title update, a directory-jumper's — and nothing re-ran the code
# that had installed them. D110: workbench changes only state it created.
#
# So each pass records the hook entries it added: whatever is in the hook
# variables at the end of the pass that was not there at the start. The
# next pass removes exactly those, first, and leaves every other entry in
# place and in order — duplicates and empty entries of the host's included.
# Nothing is ever de-duplicated and nothing is removed by name alone.
#
# The record lives in _WB_PROMPT_HOOKS_ADDED, a plain shell variable (not
# exported: it describes this shell's own hook state). Records are
# separated by RS (0x1e) and fields by US (0x1f), so a hook containing a
# newline or a tab cannot break the format.
#
#   array variable (PROMPT_COMMAND in array form, precmd_functions,
#   preexec_functions) — one record per added entry:
#       <var> US array US <position> US <entry> RS
#   scalar PROMPT_COMMAND — one record; the host's own text sits between
#   the two parts (engines prepend, append, or both, so both are kept):
#       PROMPT_COMMAND US scalar US <text before> US <text after> RS
#
# Known limits, left as they were under D50 or flagged rather than guessed:
#  - bash-preexec adds __bp_precmd_invoke_cmd to PROMPT_COMMAND and keeps
#    its import guard in a variable of its own. Its entries are recorded and
#    removed like any other, but sourcing bash-preexec a second time is a
#    no-op, so a reload does not put them back. D50's wholesale reset had
#    the same effect.
#  - PROMPT_COMMAND changing between scalar and array form inside one pass
#    is not recorded (there is nothing sensible to compare); logged at debug.
#  - An entry textually identical to one already present is told apart by
#    its position. If a foreign tool reshuffles the array between passes, a
#    record that no longer matches at its position is removed only when
#    exactly one equal entry is left; otherwise it stays, rather than risk
#    removing the host's.
_wb_loader_us=$'\037'
_wb_loader_rs=$'\036'

# _wb_loader_hook_vars — the hook variables tracked in this shell.
_wb_loader_hook_vars() {
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        printf '%s' "precmd_functions preexec_functions"
    else
        printf '%s' "PROMPT_COMMAND precmd_functions preexec_functions"
    fi
}

# _wb_loader_hook_form <var> — scalar, array or unset. Only bash's
# PROMPT_COMMAND can be either shape; every other hook variable is an array.
_wb_loader_hook_form() {
    local _declared
    if [[ "$1" != "PROMPT_COMMAND" ]]; then
        printf 'array'
        return 0
    fi
    _declared="$(declare -p PROMPT_COMMAND 2>/dev/null)"
    case "${_declared}" in
        "declare -a"*) printf 'array' ;;
        "declare -"*)  printf 'scalar' ;;
        *)             printf 'unset' ;;
    esac
}

# _wb_loader_hook_read <var> — load the entries of <var> into the array
# _wb_loader_items. A scalar reads as one entry.
_wb_loader_hook_read() {
    local _count=0
    _wb_loader_items=()
    # An unset hook variable (precmd_functions without bash-preexec,
    # PROMPT_COMMAND on a bare host) has no entries. Asking for its length
    # directly is an "unbound variable" error under set -u.
    declare -p "$1" >/dev/null 2>&1 || return 0
    eval "_count=\${#${1}[@]}"
    [[ "${_count}" -gt 0 ]] || return 0
    eval "_wb_loader_items=(\"\${${1}[@]}\")"
}

# _wb_loader_hook_snapshot <var> — print "<form> RS <entry> US <entry> US …".
_wb_loader_hook_snapshot() {
    local _form _item
    _form="$(_wb_loader_hook_form "$1")"
    _wb_loader_hook_read "$1"
    printf '%s%s' "${_form}" "${_wb_loader_rs}"
    for _item in ${_wb_loader_items[@]+"${_wb_loader_items[@]}"}; do
        printf '%s%s' "${_item}" "${_wb_loader_us}"
    done
}

# _wb_loader_hook_added <var> <start-snapshot> — print the records for what
# <var> gained since <start-snapshot> was taken.
_wb_loader_hook_added() {
    local _var="$1" _start="$2" _end _start_form _end_form _start_list _end_list
    local _remaining _entry _position=0
    _end="$(_wb_loader_hook_snapshot "${_var}")"
    _start_form="${_start%%"${_wb_loader_rs}"*}"
    _end_form="${_end%%"${_wb_loader_rs}"*}"
    _start_list="${_start#*"${_wb_loader_rs}"}"
    _end_list="${_end#*"${_wb_loader_rs}"}"
    [[ "${_start_list}" == "${_end_list}" ]] && return 0

    if [[ "${_start_form}" != "${_end_form}" && "${_start_form}" != "unset" && "${_end_form}" != "unset" ]]; then
        log_debug "loader: ${_var} changed shape during the pass; not recorded"
        return 0
    fi

    if [[ "${_start_form}" == "scalar" || "${_end_form}" == "scalar" ]]; then
        # One string each side (an unset side reads as empty). Find the
        # host's text inside the new value and keep what surrounds it.
        _start_list="${_start_list%"${_wb_loader_us}"}"
        _end_list="${_end_list%"${_wb_loader_us}"}"
        if [[ "${_end_list}" == *"${_start_list}"* ]]; then
            printf '%s' "${_var}${_wb_loader_us}scalar${_wb_loader_us}${_end_list%%"${_start_list}"*}${_wb_loader_us}${_end_list#*"${_start_list}"}${_wb_loader_rs}"
        else
            # The host's text is gone: an engine overwrote it. The whole
            # new value is workbench's, as D50 treated it.
            printf '%s' "${_var}${_wb_loader_us}scalar${_wb_loader_us}${_wb_loader_us}${_end_list}${_wb_loader_rs}"
        fi
        return 0
    fi

    # Array: walk the new entries in order, matching the start entries
    # greedily; whatever does not match is workbench's.
    _remaining="${_start_list}"
    _wb_loader_hook_read "${_var}"
    for _entry in ${_wb_loader_items[@]+"${_wb_loader_items[@]}"}; do
        if [[ "${_remaining}" == "${_entry}${_wb_loader_us}"* ]]; then
            _remaining="${_remaining#"${_entry}${_wb_loader_us}"}"
        else
            printf '%s' "${_var}${_wb_loader_us}array${_wb_loader_us}${_position}${_wb_loader_us}${_entry}${_wb_loader_rs}"
        fi
        _position=$((_position + 1))
    done
}

# _wb_loader_hook_remove <var> — remove from <var> what an earlier pass
# recorded in _WB_PROMPT_HOOKS_ADDED, and nothing else.
_wb_loader_hook_remove() {
    local _var="$1" _rest="${_WB_PROMPT_HOOKS_ADDED:-}"
    local _record _name _kind _field_a _field_b
    local _wanted="${_wb_loader_rs}" _pre="" _post="" _scalar=false
    while [[ -n "${_rest}" ]]; do
        _record="${_rest%%"${_wb_loader_rs}"*}"
        if [[ "${_rest}" == "${_record}" ]]; then _rest=""; else _rest="${_rest#"${_record}${_wb_loader_rs}"}"; fi
        _name="${_record%%"${_wb_loader_us}"*}";   _record="${_record#*"${_wb_loader_us}"}"
        [[ "${_name}" == "${_var}" ]] || continue
        _kind="${_record%%"${_wb_loader_us}"*}";   _record="${_record#*"${_wb_loader_us}"}"
        _field_a="${_record%%"${_wb_loader_us}"*}"; _field_b="${_record#*"${_wb_loader_us}"}"
        case "${_kind}" in
            # _wanted holds "RS position US entry RS position US entry … RS".
            array)  _wanted="${_wanted}${_field_a}${_wb_loader_us}${_field_b}${_wb_loader_rs}" ;;
            scalar) _pre="${_field_a}"; _post="${_field_b}"; _scalar=true ;;
        esac
    done

    if [[ "${_scalar}" == "true" ]]; then
        [[ "$(_wb_loader_hook_form "${_var}")" == "scalar" ]] || return 0
        local _current="${PROMPT_COMMAND}"
        if [[ -n "${_pre}" ]]; then
            if [[ "${_current}" == "${_pre}"* ]]; then _current="${_current#"${_pre}"}"
            elif [[ "${_current}" == *"${_pre}"* ]]; then _current="${_current/"${_pre}"/}"; fi
        fi
        if [[ -n "${_post}" ]]; then
            if [[ "${_current}" == *"${_post}" ]]; then _current="${_current%"${_post}"}"
            elif [[ "${_current}" == *"${_post}"* ]]; then _current="${_current/"${_post}"/}"; fi
        fi
        if [[ -n "${_current}" ]]; then PROMPT_COMMAND="${_current}"; else unset PROMPT_COMMAND; fi
        return 0
    fi

    [[ "${_wanted}" == "${_wb_loader_rs}" ]] && return 0
    [[ "$(_wb_loader_hook_form "${_var}")" == "scalar" ]] && return 0

    # Pass 1: drop each entry that sits at the position it was recorded at.
    local -a _kept
    local _item _position=0 _key _text _equal _spent
    _kept=()
    _wb_loader_hook_read "${_var}"
    for _item in ${_wb_loader_items[@]+"${_wb_loader_items[@]}"}; do
        _key="${_wb_loader_rs}${_position}${_wb_loader_us}${_item}${_wb_loader_rs}"
        if [[ "${_wanted}" == *"${_key}"* ]]; then
            _wanted="${_wanted/"${_key}"/${_wb_loader_rs}}"
        else
            _kept+=("${_item}")
        fi
        _position=$((_position + 1))
    done

    # Pass 2: a record that matched at no position is removed only if
    # exactly one equal entry is left; otherwise it stays.
    while [[ "${_wanted}" != "${_wb_loader_rs}" && -n "${_wanted}" ]]; do
        _wanted="${_wanted#"${_wb_loader_rs}"}"
        _key="${_wanted%%"${_wb_loader_rs}"*}"
        _wanted="${_wanted#"${_key}"}"
        _text="${_key#*"${_wb_loader_us}"}"
        _equal=0
        for _item in ${_kept[@]+"${_kept[@]}"}; do
            [[ "${_item}" == "${_text}" ]] && _equal=$((_equal + 1))
        done
        if [[ "${_equal}" -eq 1 ]]; then
            _wb_loader_items=()
            _spent=false
            for _item in "${_kept[@]}"; do
                if [[ "${_spent}" == "false" && "${_item}" == "${_text}" ]]; then _spent=true; continue; fi
                _wb_loader_items+=("${_item}")
            done
            _kept=()
            for _item in ${_wb_loader_items[@]+"${_wb_loader_items[@]}"}; do _kept+=("${_item}"); done
        else
            log_debug "loader: left a recorded ${_var} entry in place; it no longer matches exactly one entry"
        fi
    done

    if [[ ${#_kept[@]} -gt 0 ]]; then
        eval "${_var}=(\"\${_kept[@]}\")"
    elif [[ "${_var}" == "PROMPT_COMMAND" ]]; then
        unset PROMPT_COMMAND
    else
        eval "${_var}=()"
    fi
}

# Remove last pass's entries, then note what is left as this pass's start.
for _wb_hook_var in $(_wb_loader_hook_vars); do
    _wb_loader_hook_remove "${_wb_hook_var}"
    eval "_wb_loader_start_${_wb_hook_var}=\"\$(_wb_loader_hook_snapshot \"\${_wb_hook_var}\")\""
done
unset _wb_hook_var

unset WORKBENCH_PROMPT_SET WORKBENCH_PROMPT_ENGINE

# D124: the clash record is per pass, so a clash the user has since fixed
# disappears. It is emptied, not unset. WORKBENCH_ALIASES_OURS is never
# touched here: it has to survive a reload, or a reload would report
# workbench's own aliases as someone else's.
WORKBENCH_ALIAS_CLASHES=""

# ── Command-not-found guard (docs/decisions-log.md D151) ──────────────────
# Module code that runs a missing tool at shell start would otherwise hand
# control to the distro's command-not-found handler, and Fedora's
# (PackageKit) asks on the terminal whether to install the tool, on every
# shell start. While module code is sourced, both shells' handler names
# point at a quiet one; the user's own, or the distro's, is put back
# afterwards, so at the prompt it works as it always has. A miss is logged
# at debug level, and appended to WORKBENCH_CNF_LOG when that is set (CI
# only — module CI and the ecosystem test fail on any name in it).
# declare -f works the same in bash 3.2 and zsh.
# shellcheck disable=SC2329  # called from the handlers below, which the shell invokes
_wb_loader_cnf_record() {
    command -v log_debug &>/dev/null \
        && log_debug "loader: '$1' is not installed, and module code ran it while the shell was starting (D151)"
    [[ -n "${WORKBENCH_CNF_LOG:-}" ]] && printf '%s\n' "$1" >> "${WORKBENCH_CNF_LOG}"
    return 0
}

_wb_loader_cnf_quiet() {
    _wb_loader_cnf_saved_bash="$(declare -f command_not_found_handle 2>/dev/null)"
    _wb_loader_cnf_saved_zsh="$(declare -f command_not_found_handler 2>/dev/null)"
    # shellcheck disable=SC2329  # invoked by the shell itself on a missing command
    command_not_found_handle()  { _wb_loader_cnf_record "$1"; return 127; }
    # shellcheck disable=SC2329  # invoked by the shell itself on a missing command
    command_not_found_handler() { _wb_loader_cnf_record "$1"; return 127; }
}

_wb_loader_cnf_restore() {
    unset -f command_not_found_handle command_not_found_handler
    [[ -n "${_wb_loader_cnf_saved_bash:-}" ]] && eval "${_wb_loader_cnf_saved_bash}"
    [[ -n "${_wb_loader_cnf_saved_zsh:-}" ]] && eval "${_wb_loader_cnf_saved_zsh}"
    unset _wb_loader_cnf_saved_bash _wb_loader_cnf_saved_zsh
}

if command -v workbench_list_loadable_modules &>/dev/null; then
    _wb_loader_cnf_quiet
    # Keep in step with _WB_LOADER_TIERS above.
    for _wb_tier in env core tools platform distro lazy; do
        _wb_loader_source_tier "${_wb_tier}"
    done
    unset _wb_tier

    # D89: define every declared getter a module didn't define itself.
    # A hand-written getter always wins — it is already defined by now.
    _wb_loader_define_getters() {
        local _mod _gl _fn _label
        while IFS= read -r _mod; do
            [[ -z "${_mod}" ]] && continue
            case "${_wb_loader_refused}" in *" ${_mod} "*) continue ;; esac
            _gl="$(workbench_module_dir "${_mod}")/getters.list"
            [[ -f "${_gl}" ]] || continue
            while IFS='|' read -r _fn _label; do
                case "${_fn}" in
                    ''|_*|*[!A-Za-z0-9_-]*) continue ;;
                esac
                declare -f "${_fn}" >/dev/null 2>&1 && continue
                eval "${_fn}() { _wb_module_getter '${_mod}' '${_fn}'; }"
            done < "${_gl}"
        done < <(workbench_list_loadable_modules)
    }
    _wb_loader_define_getters
    unset -f _wb_loader_define_getters
    _wb_loader_cnf_restore
else
    log_warn "loader: lib/sync/state.sh not found — no modules were loaded (core itself may not be registered yet; run 'wb install')"
fi

# Script-version registration + hot-path version logging (bootstrap-fix
# brief §5.2/§5.3), debug-gated by the same WORKBENCH_DEBUG flag log_debug
# already uses above. Placed after the tier loop, not before: both
# _workbench_register_script_version and _workbench_release_version reach
# this shell the same generic way any other core-tier content does
# (lib/core/version.sh via register.list), so neither is available until
# that content has actually been sourced.
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/loader.sh" "0.15.0" || true
# Gated on WORKBENCH_DEBUG explicitly, before ever calling
# _workbench_release_version — not just left to log_debug's own internal
# gate. Bash evaluates a command's arguments (the $(...) substitution)
# before the command (log_debug) itself runs, so `log_debug
# "...$(_workbench_release_version)..."` would fork a subshell and exec
# `head` on the VERSION file on *every* shell start regardless of the flag,
# silently contradicting this being debug-gated at all.
if [[ "${WORKBENCH_DEBUG:-false}" == "true" ]] && command -v _workbench_release_version &>/dev/null; then
    log_debug "loader: workbench-core release $(_workbench_release_version), lib/loader.sh v0.1.0"
fi

# ── Prompt fallback ────────────────────────────────────────────────────────
# Core provides only a bare, functional default — no opinionated prompt-
# manager election chain (starship/oh-my-posh/oh-my-zsh live in
# workbench-shell, Wave C). Any module wanting to manage the prompt itself
# should set WORKBENCH_PROMPT_SET=true after doing so, from one of its own
# registered tier files — this fallback is skipped when that's set, rather
# than the loader hardcoding a list of known prompt tools to check for.
if [[ "${WORKBENCH_PLAIN_SHELL}" == "true" ]]; then
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        # shellcheck disable=SC2034
        PROMPT='%n@%m:%~%# '
    else
        PS1='\u@\h:\w\$ '
    fi
    export WORKBENCH_PROMPT_ENGINE="plain"
elif [[ -z "${WORKBENCH_PROMPT_SET:-}" && "${_WB_LOADER_PROMPT_PRECLAIMED}" == "false" ]]; then
    if [[ -n "${BASH_VERSION:-}" ]]; then
        if [[ -x /usr/bin/tput ]] && tput setaf 1 &>/dev/null; then
            PS1='\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
        else
            PS1='\u@\h:\w\$ '
        fi
        case "${TERM:-}" in
            xterm*|rxvt*) PS1="\[\e]0;\u@\h: \w\a\]${PS1}" ;;
        esac
    fi
    export WORKBENCH_PROMPT_ENGINE="fallback"
fi
unset _WB_LOADER_PROMPT_PRECLAIMED

# ── Local overrides, second pass (always wins) ────────────────────────────────
# shellcheck disable=SC1090
[[ -f "${WORKBENCH_LOCAL_ENV}" ]] && source "${WORKBENCH_LOCAL_ENV}"

# ── Other local/*.sh files (genuinely open, user-owned content) ───────────────
# Everything in WORKBENCH_LOCAL_DIR except settings.sh itself — functions,
# aliases, whatever — sourced once, together, filename-sorted, immediately
# after settings.sh's final pass. Deliberately flat, not trying to
# reproduce the six loader tiers for local content (docs/decisions-log.md
# D22): this is the right level of complexity for something the loader
# can't validate the shape of the way it can a module's manifest.
_wb_loader_source_sh_files_once \
    "${WORKBENCH_LOCAL_DIR}" \
    "${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/local-other.stamp" \
    "$(basename "${WORKBENCH_LOCAL_ENV}")"

# ── User extensions (always last of the content tiers) ────────────────────────
# Same shadowing/syntax-smoke-test semantics as workbench-precursor's
# DOTFILES_USER_EXT_DIR, via the shared helper above. Stays conceptually
# distinct from the local-overrides directory (hand-authored "pseudo-
# module" extensions vs. personal overrides) and sourced after it, so
# WORKBENCH_USER_EXT_DIR remains the true last word of every content tier —
# unchanged from before this directory existed.
if [[ "${WORKBENCH_USER_EXT_ENABLED}" == "true" ]]; then
    _wb_loader_source_sh_files_once \
        "${WORKBENCH_USER_EXT_DIR}" \
        "${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/user-ext.stamp"
fi

# ── Interactive `wb` wrapper: auto-reload after state-changing commands ──────
# (docs/decisions-log.md D39)
#
# A subprocess (the real `bin/wb` binary) cannot alter its parent shell's
# functions/environment — Unix process semantics, not a workbench bug (see
# the debugging session this decision is built on: register.list was
# already correctly rendered, `wb functions` already listed the content
# correctly — it just was never sourced into the *already-open* shell that
# ran the update). The only way `wb apply`/`wb update` (etc.) can make
# freshly-registered content callable in the same shell the user just ran
# them from, rather than only in the next new shell, is a shell function
# of the same name that runs the real binary via `command` and then
# re-sources this file itself in the caller's own shell — the same
# "activate" pattern tools like nvm/rbenv/direnv already use for exactly
# this constraint.
#
# `command wb` bypasses this function (and any alias), reaching
# ~/.local/bin/wb → core's real bin/wb, so there is no recursion.
#
# Every subcommand that can change what's registered/loadable reloads
# unconditionally afterwards — deliberately not conditioned on "did
# anything actually change" (same reasoning as D21's unconditional,
# idempotent register.list render: re-sourcing this file is already
# idempotent by design, so a needless reload after a genuine no-op update
# is a cheap no-op itself, not a bug worth guarding against). The handful
# of purely-informational subcommands are excluded below since reloading
# after them would be pointless, not because it would be unsafe — any
# future subcommand not in that list defaults to reloading, which is the
# safe direction to default in (a missed addition here just costs one
# harmless extra reload, not a silently-stale shell again).
#
# `wb reload` itself is a pseudo-command that only exists as this function
# — it is never forwarded to the real binary (bin/wb's own `reload)` case
# exists only to explain that, for anyone who reaches it before this
# wrapper is in scope). It covers the one case the wrapper above doesn't:
# content that changed via the background scheduled-sync timer (`wb sync
# run-if-due`), not something the user ran by hand in this shell.
wb() {
    if [[ "${1:-}" == "reload" ]]; then
        # -h/--help still needs the real binary's help text (bin/wb's own
        # central help interception), not a reload — and any other extra
        # argument is rejected rather than silently ignored.
        case "${2:-}" in
            -h|--help) command wb "$@"; return $? ;;
        esac
        if [[ $# -gt 1 ]]; then
            log_error "wb reload: unexpected argument '${2}'"
            return 1
        fi
        # shellcheck disable=SC1090
        if source "${WORKBENCH_LOADER_PATH}"; then
            log_info "wb: reloaded workbench-core in this shell"
            return 0
        else
            log_error "wb: failed to reload workbench-core in this shell"
            return 1
        fi
    fi

    local _wb_should_reload=true
    case "${1:-}" in
        # __complete is the hidden dispatcher the generated bash/zsh
        # completion scripts shell out to on every keystroke past the
        # first TAB level (D54) — a read-only introspection call, exactly
        # like the other entries here, and one that runs far too often to
        # ever pay for a full shell reload. Omitting it was a gap, not a
        # deliberate choice — see docs/decisions-log.md D65. It's also
        # the single most expensive thing this wrapper could trigger now
        # that a full reload means re-sourcing every tier of every
        # loadable module under this environment's per-file-open cost.
        status|functions|tools|version|completion|__complete|help|-h|--help|"")
            _wb_should_reload=false
            ;;
        # There's nothing left to reload, and a failed source would print an
        # error straight after the success message (D108).
        uninstall)
            _wb_should_reload=false
            ;;
        # 'wb module info'/'wb module docs' are read-only (D45/D70) — same
        # exclusion reasoning as above, one level deeper since 'module' is
        # a command group, not a single subcommand. 'wb module reset'
        # genuinely writes to disk (force-redeploys a copy-mode deploy
        # file), and any future 'wb module' subcommand nobody's excluded
        # yet defaults to reloading — same "unknown defaults to the safe
        # direction" rule as the block above.
        module)
            case "${2:-}" in
                info|docs) _wb_should_reload=false ;;
            esac
            ;;
        # 'wb files status'/'wb files diff' are read-only (D81). use,
        # resolve, policy and restore write files — restoring an
        # overrides_src file changes what the shell sources — so they reload.
        files)
            case "${2:-}" in
                status|diff) _wb_should_reload=false ;;
            esac
            ;;
        # 'wb settings list' and 'wb settings path' only read (D141). A bare
        # 'wb settings' can open an editor, and 'edit' does, so they reload;
        # when nothing changed the reload is harmless.
        settings)
            case "${2:-}" in
                list|path|-h|--help) _wb_should_reload=false ;;
            esac
            ;;
    esac

    # The real binary can't see that this function will reload the shell
    # after it returns. Tell it, so 'wb install'/'wb apply' don't ask the
    # user to do what the next few lines do anyway (docs/decisions-log.md
    # D113). A prefix assignment: it reaches only this call and its
    # children, never this shell.
    local _wb_wrapper_rc=0
    if [[ "${_wb_should_reload}" == "true" ]]; then
        _WB_WRAPPER_RELOADS=true command wb "$@" || _wb_wrapper_rc=$?
    else
        command wb "$@" || _wb_wrapper_rc=$?
    fi

    if [[ "${_wb_should_reload}" == "true" ]]; then
        # shellcheck disable=SC1090
        if source "${WORKBENCH_LOADER_PATH}"; then
            log_info "wb: reloaded workbench-core in this shell"
        else
            log_error "wb: failed to reload workbench-core in this shell"
        fi
    fi

    return "${_wb_wrapper_rc}"
}

# ── PATH deduplication ────────────────────────────────────────────────────────
command -v dedupe-path &>/dev/null && dedupe-path 2>/dev/null

# ── RC migration pending warning ──────────────────────────────────────────
# Fires while any rc-stub-tagged backup remains under the shared backup
# root (docs/decisions-log.md D53/D64) — cheap on-disk check, no
# subprocess beyond find. Clears itself once the user removes the file(s).
#
# D110 adds a second way to clear it. A rc file that legitimately stays as
# it is (one that sources a distribution's own profile, say) has nothing to
# migrate, and the only other way to silence the warning was deleting the
# safety backup. Creating "<backup>.acknowledged" next to a backup silences
# it for that backup and keeps the backup. The marker belongs to one backup:
# a later stub rewrite that creates a new backup has no marker and warns
# again. The warning prints the exact command.
#
# Gated on an interactive shell, same as the "Interactive startup" block
# just below — this PR also adds the loader stub to .zshenv, which zsh
# sources for every invocation including non-interactive ones (ssh
# host cmd, zsh -c, shebang scripts); without this gate the warning would
# leak onto stderr there too (flagged in PR review).
if [[ $- == *i* ]]; then
    _wb_migration_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/workbench/backups"
    _wb_migration_found=false
    while IFS= read -r _wb_bak; do
        [[ -z "${_wb_bak}" ]] && continue
        [[ -e "${_wb_bak}.acknowledged" ]] && continue
        if [[ "${_wb_migration_found}" == "false" ]]; then
            log_warn "Shell rc migration pending: workbench backed up pre-existing rc content before adding its loader stub."
            log_warn "  Review the backup(s) below and copy anything you want to keep into a new file under \${XDG_CONFIG_HOME:-\${HOME}/.config}/workbench/local/, then remove the backup to clear this warning."
            log_warn "  If the rc file is meant to stay as it is, run the touch line under a backup to silence it and keep the backup."
            _wb_migration_found=true
        fi
        log_warn "  ${_wb_bak}"
        log_warn "    touch '${_wb_bak}.acknowledged'"
    done < <(command find "${_wb_migration_dir}" -maxdepth 3 -name 'rc-stub-*' ! -name '*.acknowledged' -type f 2>/dev/null)
    unset _wb_migration_dir _wb_migration_found _wb_bak
fi

# ── Files waiting on a decision (docs/decisions-log.md D81) ──────────────────
# One line, interactive shells only, while any module has a files.pending:
# a linked file held because it has local changes, or an edited copy whose
# default has since changed. Reads only the files' existence and line
# counts — no lifecycle code is loaded here.
if [[ $- == *i* ]] && command -v workbench_modules_dir &>/dev/null; then
    _wb_pending_count=0
    # nullglob, as in _wb_loader_source_sh_files_once: with no files.pending
    # anywhere (the usual case) zsh's default `nomatch` printed "no matches found"
    # on every interactive start (docs/decisions-log.md D89).
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        setopt nullglob
    else
        shopt -s nullglob
    fi
    _wb_pending_files=("$(workbench_modules_dir)"/*/files.pending)
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        unsetopt nullglob
    else
        shopt -u nullglob
    fi
    for _wb_pending_file in ${_wb_pending_files[@]+"${_wb_pending_files[@]}"}; do
        [[ -s "${_wb_pending_file}" ]] || continue
        _wb_pending_count=$((_wb_pending_count + $(wc -l < "${_wb_pending_file}")))
    done
    if [[ "${_wb_pending_count}" -gt 0 ]]; then
        log_warn "workbench: ${_wb_pending_count} file(s) need your decision — run 'wb files status'"
    fi
    unset _wb_pending_count _wb_pending_file _wb_pending_files
fi

# ── Modules whose updates were paused by an upgrade (D182) ───────────────────
# Said once: the file is removed as it is read.
_wb_paused_file="${XDG_DATA_HOME:-${HOME}/.local/share}/workbench/paused.notice"
if [[ $- == *i* && -s "${_wb_paused_file}" ]]; then
    _wb_paused_names="$(tr '\n' ' ' < "${_wb_paused_file}")"
    rm -f "${_wb_paused_file}"
    log_warn "workbench: updates are now paused for: ${_wb_paused_names% }"
    log_warn "  You added these from somewhere other than workbench. They keep working as they are, and update only when you name them: 'wb update <name>'."
    log_warn "  'wb trust <name>' puts automatic updates back. 'wb status' shows each one."
    unset _wb_paused_names
fi
unset _wb_paused_file

# ── Updates waiting for a name (D182) ────────────────────────────────────────
# At most once a day, interactive shells only, and only from what the last
# 'wb update' or scheduled sync recorded: nothing here uses the network.
if [[ $- == *i* ]] && command -v workbench_modules_dir &>/dev/null; then
    _wb_update_names=""
    # nullglob, as above: zsh's default `nomatch` would otherwise print an
    # error on every start if the modules directory were empty (D89).
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        setopt nullglob
    else
        shopt -s nullglob
    fi
    for _wb_update_dir in "$(workbench_modules_dir)"/*/; do
        [[ -s "${_wb_update_dir}update.available" ]] || continue
        _wb_update_dir="${_wb_update_dir%/}"
        _wb_update_names="${_wb_update_names} ${_wb_update_dir##*/}"
    done
    if [[ -n "${ZSH_VERSION:-}" ]]; then
        unsetopt nullglob
    else
        shopt -u nullglob
    fi
    if [[ -n "${_wb_update_names}" ]]; then
        _wb_update_stamp="${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/update-notice.stamp"
        if [[ -z "$(find "${_wb_update_stamp}" -mmin -1440 2>/dev/null)" ]]; then
            log_info "workbench: updates available for${_wb_update_names} — 'wb status' has the details"
            mkdir -p "${_wb_update_stamp%/*}" 2>/dev/null && : > "${_wb_update_stamp}"
        fi
    fi
    unset _wb_update_names _wb_update_dir _wb_update_stamp
fi

# ── Alias clashes (docs/decisions-log.md D124) ───────────────────────────────
# A module's alias is not defined when the name is already an alias or a
# function (workbench_alias_define, lib/core/functions.sh). Every tier,
# lazy included, has loaded by now, so the record is complete. This block
# persists it and tells the user once.
#
#   alias-clashes.list   what is clashed now (name|module|kind). Written
#                        only when it changes; removed when it is empty.
#                        `wb status` reads it.
#   alias-clashes.seen   what the user has already been told. Entries that
#                        are no longer clashed are dropped, so a clash that
#                        returns warns again.
#
# Interactive shells only. The loader stub also reaches non-interactive
# shells (zsh reads .zshenv for every invocation), and those have not read
# the host's interactive profile: they see a different set of aliases and
# would rewrite the list wrongly. The plain-host path (nothing recorded, nothing
# on disk) is two string tests and no fork. A state file that cannot be
# read or written is skipped without a word; the warning then simply
# repeats for that shell. Never fails or delays the shell start.
_wb_loader_alias_clash_report() {
    [[ $- == *i* ]] || return 0

    local data_dir list_file seen_file
    data_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/workbench"
    list_file="${data_dir}/alias-clashes.list"
    seen_file="${data_dir}/alias-clashes.seen"

    if [[ -z "${WORKBENCH_ALIAS_CLASHES:-}" && ! -e "${list_file}" && ! -e "${seen_file}" ]]; then
        return 0
    fi

    local nl=$'\n' line name module kind value
    local current="" previous="" seen="" new_keys="" new_count=0

    # name|module|kind for each record; the value stays out of the files.
    while IFS='|' read -r name module kind value; do
        [[ -n "${name}" ]] || continue
        current="${current}${name}|${module}|${kind}${nl}"
    done <<< "${WORKBENCH_ALIAS_CLASHES:-}"

    if [[ -r "${list_file}" ]]; then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            [[ -n "${line}" ]] && previous="${previous}${line}${nl}"
        done < "${list_file}"
    fi
    if [[ -r "${seen_file}" ]]; then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            [[ -n "${line}" ]] && seen="${seen}${line}${nl}"
        done < "${seen_file}"
    fi

    # What is clashed and not yet told.
    while IFS= read -r line; do
        [[ -n "${line}" ]] || continue
        case "${nl}${seen}" in
            *"${nl}${line}${nl}"*) ;;
            *) new_keys="${new_keys}${line}${nl}"; new_count=$((new_count + 1)) ;;
        esac
    done <<< "${current}"

    if [[ "${new_count}" -gt 0 ]]; then
        local noun="aliases were" shown existing
        [[ "${new_count}" -eq 1 ]] && noun="alias was"
        log_warn "workbench: ${new_count} ${noun} not set because the name is already in use."
        while IFS='|' read -r name module kind value; do
            [[ -n "${name}" ]] || continue
            case "${nl}${new_keys}" in
                *"${nl}${name}|${module}|${kind}${nl}"*) ;;
                *) continue ;;
            esac
            if [[ "${kind}" == "alias" ]]; then
                shown="$(builtin alias "${name}" 2>/dev/null)"
                existing="existing ${shown#alias }"
            else
                existing="existing function"
            fi
            printf '        %-18s %s; module %s would set: %s\n' "${name}" "${existing}" "${module}" "${value}" >&2
        done <<< "${WORKBENCH_ALIAS_CLASHES:-}"
        printf '%s\n' "        Your definitions were left as they are. 'wb status' lists these again." >&2
    fi

    # Persist: the list when it changed, then seen. Seen ends up equal to the
    # current list: the entries already told that are still clashed, plus
    # the ones just told. Nothing is rewritten when nothing changed.
    if [[ "${current}" != "${previous}" ]]; then
        _wb_loader_alias_clash_write "${data_dir}" "${list_file}" "${current}"
    fi
    if [[ "${current}" != "${seen}" ]]; then
        _wb_loader_alias_clash_write "${data_dir}" "${seen_file}" "${current}"
    fi
    return 0
}

# _wb_loader_alias_clash_write <dir> <file> <content>
# Temp file and rename, so a reader never sees half a file. Empty content
# removes the file. Every failure is silent.
_wb_loader_alias_clash_write() {
    local dir="$1" file="$2" content="$3" tmp
    if [[ -z "${content}" ]]; then
        command rm -f "${file}" 2>/dev/null
        return 0
    fi
    [[ -d "${dir}" ]] || command mkdir -p "${dir}" 2>/dev/null
    tmp="${file}.$$"
    if { printf '%s' "${content}" > "${tmp}"; } 2>/dev/null; then
        command mv -f "${tmp}" "${file}" 2>/dev/null || command rm -f "${tmp}" 2>/dev/null
    else
        command rm -f "${tmp}" 2>/dev/null
    fi
    return 0
}

_wb_loader_alias_clash_report

# ── Interactive startup ───────────────────────────────────────────────────────
# --no-pager --no-aliases (docs/decisions-log.md D73): this fires on every
# new interactive shell, so it must never itself drop into an interactive
# pager session (surprising and confusing on plain shell launch/reload —
# real report) and stays trimmed to functions + getters, skipping the
# aliases section, to keep it a quick summary rather than the full listing
# `wb functions` by hand still gives you. --compact (D86) likewise folds
# the "available once tooling is installed" block into one line.
if [[ $- == *i* ]] && [[ "${WORKBENCH_SHOW_FUNCTIONS}" == "true" ]] && command -v get-functions &>/dev/null; then
    _wb_loader_cnf_quiet
    get-functions --no-pager --no-aliases --compact
    _wb_loader_cnf_restore
fi

# ── Prompt-hook record, for the next reload (D110) ────────────────────────
# Everything added to the hook variables since the reset above is
# workbench's (or a module's, or the user's own settings.sh) and re-runs on
# every pass, so the next pass removes exactly these entries first.
_WB_PROMPT_HOOKS_ADDED_NEW=""
for _wb_hook_var in $(_wb_loader_hook_vars); do
    eval "_wb_hook_start=\"\${_wb_loader_start_${_wb_hook_var}}\""
    # shellcheck disable=SC2154  # assigned by the eval above
    _WB_PROMPT_HOOKS_ADDED_NEW="${_WB_PROMPT_HOOKS_ADDED_NEW}$(_wb_loader_hook_added "${_wb_hook_var}" "${_wb_hook_start}")"
    unset "_wb_loader_start_${_wb_hook_var}"
done
if [[ -n "${_WB_PROMPT_HOOKS_ADDED_NEW}" ]]; then
    _WB_PROMPT_HOOKS_ADDED="${_WB_PROMPT_HOOKS_ADDED_NEW}"
else
    unset _WB_PROMPT_HOOKS_ADDED
fi
unset _WB_PROMPT_HOOKS_ADDED_NEW _wb_hook_var _wb_hook_start _wb_loader_items _wb_loader_us _wb_loader_rs
unset -f _wb_loader_hook_vars _wb_loader_hook_form _wb_loader_hook_read _wb_loader_hook_snapshot \
    _wb_loader_hook_added _wb_loader_hook_remove \
    _wb_loader_alias_clash_report _wb_loader_alias_clash_write \
    _wb_loader_cnf_record _wb_loader_cnf_quiet _wb_loader_cnf_restore

# What the refusal block loaded, so a shell that had a policy file leaves the
# same names behind as one without (tests/fixtures/plain-host-state.golden).
if [[ "${_wb_loader_sourced_policy}" == "true" ]]; then
    unset -f workbench_repo_is_official workbench_module_origin workbench_module_updates_itself \
        workbench_module_declares workbench_module_declares_new workbench_module_print_declares \
        workbench_policy_file workbench_blocked_file _wb_policy_root_owned workbench_policy_problem \
        workbench_policy_report_only _wb_policy_match_awk workbench_policy_refuses \
        workbench_policy_trust_rule workbench_policy_trusts_repo workbench_module_policy_verdict \
        workbench_module_report_refusal workbench_blocked_reason workbench_module_refusal \
        workbench_module_block_line 2>/dev/null
    unset _wb_policy_lib_dir _wb_origin_lib_dir
fi
unset _wb_loader_refused _wb_loader_sourced_policy
# state.sh's two policy questions are for bin/wb's own process, not this shell.
unset -f workbench_module_is_refused workbench_policy_in_play 2>/dev/null
unset _wb_loader_lib_dir
