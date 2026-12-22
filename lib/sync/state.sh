#!/usr/bin/env bash
# lib/sync/state.sh — module state directory layout & sync.conf access
# (docs/architecture.md §9.3/§9.5).
#
# Single root, replacing dotfiles' scattered ~/.config/dotfiles,
# ~/.config/shell, ~/.config/external-sync, etc.:
#
#   ${XDG_DATA_HOME}/workbench/modules/<name>/
#   ├── sync.conf                  TRACK_MODE, TRACK_REF, RESOLVED_SHA,
#   │                               SYNC_ENABLED, REGISTERED
#   ├── snapshots/<ref-slug>-<shortsha>/   immutable, one dir per fetch
#   ├── current -> snapshots/<ref-slug>-<shortsha>
#   └── deploy.list / register.list / hooks.list / manifest-hash / last-sync
#
# Core occupies <name> = core — no special-cased directory shape (principle
# 4: core is "module zero").
#
# This file owns the *shape* (paths, sync.conf read/write, module
# enumeration) that both the loader (lib/loader.sh) and the sync engine
# (lib/sync/engine.sh) build on — kept as one shared implementation so
# "what does 'registered' mean" is answered in exactly one place.

_wb_state_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/sync/state.sh" "0.5.0" || true

workbench_modules_dir() {
    printf '%s\n' "${WORKBENCH_MODULES_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/workbench/modules}"
}

workbench_module_dir() {
    printf '%s\n' "$(workbench_modules_dir)/$1"
}

workbench_module_conf_path() {
    printf '%s\n' "$(workbench_module_dir "$1")/sync.conf"
}

workbench_module_current_dir() {
    printf '%s\n' "$(workbench_module_dir "$1")/current"
}

# workbench_module_conf_get <name> <VAR> [default]
# Reads one KEY from a module's sync.conf. Prints [default] (or nothing) if
# the module, its sync.conf, or the key is absent.
#
# Reads sync.conf as plain data (grep/cut), not via `source` — sync.conf is
# a machine-writable file on disk (workbench_module_conf_set rewrites it in
# place, and nothing stops a user from hand-editing it), so sourcing it
# would execute arbitrary shell content placed there rather than just
# reading KEY=VALUE pairs. <VAR> is validated as a plain shell-identifier
# (no `eval`, no injection surface via the variable name either) before
# it's ever used to build the grep pattern.
workbench_module_conf_get() {
    local name="$1" var="$2" default="${3:-}"
    case "${var}" in
        [A-Za-z_]*[A-Za-z0-9_]|[A-Za-z_]) ;;
        *)
            log_error "workbench_module_conf_get: invalid variable name '${var}'"
            return 1
            ;;
    esac

    local conf value
    conf="$(workbench_module_conf_path "${name}")"
    [[ -f "${conf}" ]] || { printf '%s\n' "${default}"; return 0; }

    value="$(grep -E "^${var}=" "${conf}" 2>/dev/null | tail -n 1 | cut -d= -f2-)"
    printf '%s\n' "${value:-${default}}"
}

# workbench_module_conf_set <name> <VAR> <value>
# Idempotent single-key update: rewrites sync.conf with VAR=value, leaving
# every other assignment as-is. Creates the file (and module dir) if absent.
workbench_module_conf_set() {
    local name="$1" var="$2" value="$3"
    local dir conf
    dir="$(workbench_module_dir "${name}")"
    conf="$(workbench_module_conf_path "${name}")"
    mkdir -p "${dir}"

    if [[ -f "${conf}" ]] && grep -q "^${var}=" "${conf}" 2>/dev/null; then
        local tmp
        tmp="$(mktemp "${conf}.XXXXXX")"
        awk -v var="${var}" -v val="${value}" '
            BEGIN { key = var "=" }
            index($0, key) == 1 { print var "=" val; next }
            { print }
        ' "${conf}" > "${tmp}"
        mv "${tmp}" "${conf}"
    else
        printf '%s=%s\n' "${var}" "${value}" >> "${conf}"
    fi
}

# workbench_is_registered <name>
# True iff this module has ever been registered and has not been removed.
# REGISTERED defaults to "true" the moment sync.conf exists at all — wb add
# writes it explicitly; wb remove flips it to "false" without deleting
# anything (idempotent, non-destructive deregistration — docs/architecture.md
# §10/build brief Phase 7).
workbench_is_registered() {
    local name="$1"
    local conf
    conf="$(workbench_module_conf_path "${name}")"
    [[ -f "${conf}" ]] || return 1
    [[ "$(workbench_module_conf_get "${name}" REGISTERED true)" == "true" ]]
}

# workbench_is_sync_enabled <name>
# Independent of TRACK_MODE/TRACK_REF (docs/architecture.md §9.7) — defaults to
# true.
workbench_is_sync_enabled() {
    local name="$1"
    [[ "$(workbench_module_conf_get "${name}" SYNC_ENABLED true)" == "true" ]]
}

# workbench_list_all_modules
# Every module directory under the modules root that has a sync.conf, i.e.
# has been added at least once — registered or not, sync-enabled or not.
# One name per line, sorted for determinism.
workbench_list_all_modules() {
    local root d name
    root="$(workbench_modules_dir)"
    [[ -d "${root}" ]] || return 0
    for d in "${root}"/*/; do
        [[ -d "${d}" ]] || continue
        name="$(basename "${d}")"
        [[ -f "${d}sync.conf" ]] && printf '%s\n' "${name}"
    done | sort
}

# workbench_list_registered_modules
# Subset of workbench_list_all_modules that is currently REGISTERED=true.
workbench_list_registered_modules() {
    local name
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        workbench_is_registered "${name}" && printf '%s\n' "${name}"
    done < <(workbench_list_all_modules)
}

# workbench_is_load_enabled <name>
# Whether new shells source this module's shell content. Defaults to true,
# and toggled by `wb load enable|disable <name>` (docs/decisions-log.md D108).
workbench_is_load_enabled() {
    [[ "$(workbench_module_conf_get "$1" LOAD_ENABLED true)" == "true" ]]
}

# workbench_list_loadable_modules
# The set the loader sources from: registered AND load-enabled. Sync doesn't
# affect this. A module with sync paused via `wb sync disable <name>` stays
# on its last-deployed snapshot and keeps loading (docs/decisions-log.md D108).
workbench_list_loadable_modules() {
    local name
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        workbench_is_load_enabled "${name}" && printf '%s\n' "${name}"
    done < <(workbench_list_registered_modules)
}

# workbench_list_syncable_modules
# The set the timer and a bulk `wb update` touch: registered, sync-enabled
# (docs/architecture.md §9.7), and official or trusted (D182). A
# third-party module updates only when it is named.
workbench_list_syncable_modules() {
    local name
    # shellcheck source=lib/modules/origin.sh
    command -v workbench_module_updates_itself &>/dev/null || source "${_wb_state_lib_dir}/../modules/origin.sh"
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        # A consumer that stops reading early (grep -q, head) closes the pipe;
        # stop quietly instead of printing a write error for every module left.
        if workbench_module_updates_itself "${name}"; then
            printf '%s\n' "${name}" 2>/dev/null || return 0
        fi
    done < <(workbench_list_registered_modules)
}

# workbench_policy_in_play
# True when there is anything to apply: an administrator's policy file (even a
# broken one), or a withdrawn row. Three file tests, so code that runs on
# every shell start or command can ask before loading any policy code.
workbench_policy_in_play() {
    [[ -e /etc/workbench/policy.conf || -L /etc/workbench/policy.conf \
        || -s "${_wb_state_lib_dir}/../modules/blocked.list" ]]
}

# workbench_module_is_refused <name>
# True when this machine refuses <name> (an administrator's rule, or a version
# the workbench project withdrew: D183). For code that reads a module's files
# without going through the loader: 'wb functions', 'wb tools', getters. With
# no policy file and an empty blocked.list, the usual case, this is three file
# tests. An unusable policy file refuses nothing here, as in the loader: it
# stops changes, not shells. Report mode refuses nothing but withdrawn versions.
workbench_module_is_refused() {
    local name="$1"
    [[ "${name}" == "core" ]] && return 1
    workbench_policy_in_play || return 1
    if ! command -v workbench_module_refusal &>/dev/null || ! command -v workbench_module_origin &>/dev/null; then
        # shellcheck source=lib/modules/origin.sh
        source "${_wb_state_lib_dir}/../modules/origin.sh"
    fi
    [[ -z "$(workbench_policy_problem)" ]] || return 1
    workbench_module_refusal "${name}" "$(workbench_module_conf_get "${name}" RESOLVED_SHA "")" >/dev/null
}

# ── Input validation (security review L3) ─────────────────────────────────────
# workbench_valid_module_name <name>
# Lowercase letters, digits and '-'; must start with a letter or digit; at most
# 64 characters. The name becomes a directory name, an ssh_config Host alias
# and an environment-variable suffix, so nothing else is safe (security
# review L3).
workbench_valid_module_name() {
    local n="$1"
    [[ -n "${n}" ]] || return 1
    [[ ${#n} -le 64 ]] || return 1
    # LC_ALL=C pins the bracket range to plain ASCII: under a UTF-8 locale,
    # bash's [a-z] follows locale collation order rather than a strict
    # codepoint range, and on some platforms (observed on macOS runners)
    # that lets 'G' and other uppercase letters slip through [!a-z0-9-].
    # `local LC_ALL=C` is bash's own idiomatic fix — bash re-runs setlocale()
    # on assignment to this variable regardless of export status.
    local LC_ALL=C
    case "${n}" in
        -*|*[!a-z0-9-]*) return 1 ;;
    esac
    return 0
}

# workbench_valid_repo_url <url>
# Allowlist of URL shapes the fetch paths understand. Anything starting with
# '-' is excluded by construction, so git can never parse it as an option.
# Absolute filesystem paths and file:// are allowed for local bare repos
# (tests, and private repos mirrored locally).
workbench_valid_repo_url() {
    local u="$1"
    case "${u}" in
        *[[:space:]]*|*[[:cntrl:]]*) return 1 ;;
        https://?*|ssh://?*|git@?*:?*|file:///?*|/?*) return 0 ;;
    esac
    return 1
}

# workbench_canonical_repo <url>
# Prints one comparable form of a repository url: "<host>/<path>", with no
# scheme, user, trailing slash or ".git", and the host in lowercase. GitHub
# paths are lowercased too, because GitHub ignores case in them. A local
# repository prints "file:<absolute path>".
#
# Exit 1, printing nothing, for anything that has no unambiguous form: a
# path with '..', '//', '?', '#' or '%', or a GitHub path that isn't exactly
# <owner>/<repo>. Callers treat that as "not a known repository".
workbench_canonical_repo() {
    local url="$1" rest authority repo_path host
    url="${url%/}"
    case "${url}" in
        file://*)          printf 'file:%s\n' "${url#file://}"; return 0 ;;
        /*)                printf 'file:%s\n' "${url}"; return 0 ;;
        https://*|ssh://*) rest="${url#*://}"; authority="${rest%%/*}"; repo_path="${rest#*/}" ;;
        git@*:*)           authority="${url%%:*}"; repo_path="${url#*:}"; repo_path="${repo_path#/}" ;;
        *)                 return 1 ;;
    esac
    # Everything up to the last '@' is a user name or a credential. The host
    # is what follows: https://github.com@example.org/ is example.org.
    host="$(printf '%s' "${authority##*@}" | tr '[:upper:]' '[:lower:]')"
    repo_path="${repo_path%.git}"
    [[ -n "${host}" && -n "${repo_path}" && "${repo_path}" != "${rest:-}" ]] || return 1
    case "/${repo_path}/" in
        *//*|*/../*|*/./*|*[?#%\\]*) return 1 ;;
    esac
    if [[ "${host}" == "github.com" ]]; then
        case "${repo_path}" in
            */*/*) return 1 ;;
            */*)   ;;
            *)     return 1 ;;
        esac
        repo_path="$(printf '%s' "${repo_path}" | tr '[:upper:]' '[:lower:]')"
    fi
    printf '%s/%s\n' "${host}" "${repo_path}"
}

# workbench_module_repo <name>
# The canonical form (workbench_canonical_repo) of the repository a module
# comes from, or nothing (exit 1). lib/ssh/bootstrap.sh rewrites a private
# module's REPO_URL to git@workbench-<name>:<path>, which hides the host, so
# that alias is looked up in the ssh config file core writes.
workbench_module_repo() {
    local name="$1" url alias conf host
    url="$(workbench_module_conf_get "${name}" REPO_URL "")"
    [[ -n "${url}" ]] || return 1
    alias="workbench-${name}"
    if [[ "${url}" == "git@${alias}:"* ]]; then
        conf="${HOME}/.ssh/config.d/10-workbench.conf"
        [[ -f "${conf}" ]] || return 1
        host="$(awk -v want="${alias}" '
            $1 == "Host" { found = ($2 == want) }
            found && $1 == "HostName" { print $2; exit }' "${conf}")"
        [[ -n "${host}" ]] || return 1
        url="git@${host}:${url#*:}"
    fi
    workbench_canonical_repo "${url}"
}
