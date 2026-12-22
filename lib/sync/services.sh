#!/usr/bin/env bash
# lib/sync/services.sh — module-owned user services (docs/decisions-log.md
# D137): per-user systemd units on Linux, launchd agents on macOS.
#
# A module declares what runs and when in a `services:` manifest key. Core
# decides every path and name, writes the units, and removes them again. The
# user opts in per machine, and what they approve is the *definition*
# (name, command, triggers), not the commit: new code behind an approved
# service needs no new consent, a change to what runs or when does. The
# same trust model as `register:` and `layers:`; modelled on
# lib/sync/scheduler.sh, which does the same job for core's own timer.
#
# sync.conf keys, per module (contracts/state-schema.md):
#   ALLOW_SERVICES            true/false — this machine allows this module's services
#   SERVICES_APPROVED_DIGEST  sha256 of the parsed service lines last approved
#   SERVICES_PENDING          true/false — the definition changed, awaiting approval
#   SERVICES_INSTALLED        space-separated unit/label base names core wrote and owns
#
# Ownership: core writes or removes a unit or plist only if it is absent or
# carries core's marker for the same module and service. Anything else at
# that path is left alone and reported.
#
# Best-effort: nothing here ever fails a module's sync.

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/sync/services.sh" "0.3.0" || true

# Loaded on first use (bin/wb's _wb_require, or _wb_engine_require_services in
# lib/sync/engine.sh). _wb_sha256 is in core/installers-common.sh.
if command -v _wb_require &>/dev/null; then
    _wb_require core/installers-common.sh
fi

# Unit paths core refused to touch, and units it couldn't remove, from the
# last teardown: one path per line. Read by wb uninstall for its notes.
WB_SERVICES_LEFT=""

# ── names and paths ──────────────────────────────────────────────────────────

# _wb_services_platform
# linux or macos, from WORKBENCH_OS; empty for anything else.
_wb_services_platform() {
    case "${WORKBENCH_OS:-}" in
        Linux) printf 'linux\n' ;;
        Mac)   printf 'macos\n' ;;
    esac
}

_wb_services_unit_dir() {
    printf '%s\n' "${XDG_CONFIG_HOME:-${HOME}/.config}/systemd/user"
}

_wb_services_agents_dir() {
    printf '%s\n' "${HOME}/Library/LaunchAgents"
}

# _wb_services_base <module> <service>
# The unit base name (systemd) or label (launchd). Computed here, never taken
# from the manifest.
_wb_services_base() {
    case "$(_wb_services_platform)" in
        linux) printf 'workbench--%s--%s\n' "$1" "$2" ;;
        macos) printf 'com.workbench.%s.%s\n' "$1" "$2" ;;
    esac
}

# _wb_services_base_service <module> <base>
# The service a base name belongs to, or nothing when it isn't one of
# this module's.
_wb_services_base_service() {
    local module="$1" base="$2" prefix
    case "$(_wb_services_platform)" in
        linux) prefix="workbench--${module}--" ;;
        macos) prefix="com.workbench.${module}." ;;
        *)     return 1 ;;
    esac
    [[ "${base}" == "${prefix}"?* ]] || return 1
    printf '%s\n' "${base#"${prefix}"}"
}

# _wb_services_files <base>
# The file(s) a base name owns on this platform, one per line.
_wb_services_files() {
    case "$(_wb_services_platform)" in
        linux)
            printf '%s\n' "$(_wb_services_unit_dir)/$1.service"
            printf '%s\n' "$(_wb_services_unit_dir)/$1.path"
            ;;
        macos)
            printf '%s\n' "$(_wb_services_agents_dir)/$1.plist"
            ;;
    esac
}

_wb_services_marker() {
    printf 'Managed by workbench-core: module %s, service %s.' "$1" "$2"
}

# _wb_services_file_state <file> <module> <service>
# absent, ours or foreign.
_wb_services_file_state() {
    local file="$1" module="$2" service="$3" marker line
    if [[ ! -e "${file}" && ! -L "${file}" ]]; then
        echo absent
        return 0
    fi
    marker="$(_wb_services_marker "${module}" "${service}")"
    if [[ -f "${file}" && ! -L "${file}" ]]; then
        case "${file}" in
            *.plist)
                # The marker is an XML comment directly after the declaration.
                line="$(sed -n '2p' "${file}" 2>/dev/null)"
                [[ "${line}" == "<!-- ${marker} -->" ]] && { echo ours; return 0; }
                ;;
            *)
                line="$(sed -n '1p' "${file}" 2>/dev/null)"
                [[ "${line}" == "# ${marker}" ]] && { echo ours; return 0; }
                ;;
        esac
    fi
    echo foreign
}

# ── declared services ────────────────────────────────────────────────────────

# _wb_services_all_declared <module>
# Every services[] entry in the module's current manifest, whatever the
# platform. Nothing for a module that declares no core_api: like register:,
# services: is ignored without one. Return 2 when the declared core_api isn't
# met by this host, so the caller leaves things as they are.
_wb_services_all_declared() {
    local module="$1" manifest core_api running
    manifest="$(workbench_resolve_manifest_path "$(workbench_module_current_dir "${module}")" 2>/dev/null)" || return 0
    [[ -n "${manifest}" && -f "${manifest}" ]] || return 0
    core_api="$(workbench_manifest_scalar core_api "${manifest}")"
    [[ -n "${core_api}" ]] || return 0
    if command -v _workbench_core_api_version &>/dev/null; then
        running="$(_workbench_core_api_version)"
        if [[ -n "${running}" ]] && ! _wb_version_satisfies "${running}" "${core_api}"; then
            return 2
        fi
    fi
    workbench_manifest_service_entries "${manifest}"
}

# _wb_services_on_platform <platforms-csv>
_wb_services_on_platform() {
    local csv="$1" here
    here="$(_wb_services_platform)"
    [[ -n "${here}" ]] || return 1
    [[ -z "${csv}" ]] && return 0
    case ",${csv}," in *",${here},"*) return 0 ;; esac
    return 1
}

# _wb_services_filter_platform
# stdin → stdout: the entry lines for this platform.
_wb_services_filter_platform() {
    local line platforms
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        platforms="$(printf '%s' "${line}" | cut -d'|' -f3)"
        _wb_services_on_platform "${platforms}" && printf '%s\n' "${line}"
    done
}

# _wb_services_digest <entry-lines>
# sha256 over the lines, sorted, in a temp file.
_wb_services_digest() {
    local lines="$1" tmp digest
    tmp="$(mktemp)" || return 1
    printf '%s\n' "${lines}" | LC_ALL=C sort > "${tmp}"
    digest="$(_wb_sha256 "${tmp}")"
    rm -f "${tmp}"
    printf '%s\n' "${digest}"
}

# _wb_services_triggers <at_login> <watch-csv>
_wb_services_triggers() {
    local at_login="$1" watch="$2" out="" w
    if [[ -n "${watch}" ]]; then
        while IFS= read -r w; do
            [[ -n "${w}" ]] && out="${out:+${out}, }watch ${w}"
        done < <(printf '%s\n' "${watch}" | tr ',' '\n')
    fi
    [[ "${at_login}" == "true" ]] && out="${out:+${out}, }at login"
    printf '%s\n' "${out}"
}

# _wb_services_describe <entry-lines>
# One line per service: name, command, triggers.
_wb_services_describe() {
    local line name at_login platforms watch rest cmd
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        IFS='|' read -r name at_login platforms watch rest <<< "${line}"
        cmd="$(printf '%s' "${rest}" | tr '|' ' ')"
        printf '  %s: %s  (%s)\n' "${name}" "${cmd}" "$(_wb_services_triggers "${at_login}" "${watch}")"
    done <<< "${1}"
}

_wb_services_approved_file() {
    printf '%s\n' "$(workbench_module_dir "$1")/services/approved.list"
}

# ── the service manager ──────────────────────────────────────────────────────

# _wb_services_manager_ok
# Linux: systemctl, and a user bus that answers. macOS: launchctl.
_wb_services_manager_ok() {
    case "$(_wb_services_platform)" in
        linux)
            command -v systemctl &>/dev/null || return 1
            systemctl --user show-environment &>/dev/null
            ;;
        macos)
            command -v launchctl &>/dev/null
            ;;
        *) return 1 ;;
    esac
}

_WB_SVC_LINGER_WARNED="false"

# _wb_services_systemctl <module> <args...>
# systemctl --user, warning (once per run) with the linger hint on failure.
_wb_services_systemctl() {
    local module="$1" out
    shift
    if out="$(systemctl --user "$@" 2>&1)"; then
        return 0
    fi
    log_warn "${module}: services: 'systemctl --user $*' failed: ${out}"
    if [[ "${_WB_SVC_LINGER_WARNED}" != "true" ]]; then
        _WB_SVC_LINGER_WARNED="true"
        log_warn "${module}: services: with no active user session, try 'loginctl enable-linger \$USER' and run 'wb update ${module}' again"
    fi
    return 1
}

# ── unit content ─────────────────────────────────────────────────────────────

# _wb_services_expand_watch <path>
_wb_services_expand_watch() {
    printf '%s\n' "${1/#\~/${HOME}}"
}

# _wb_services_render_service <module> <service> <at_login> <cur> <argv...>
_wb_services_render_service() {
    local module="$1" service="$2" at_login="$3" cur="$4" exec_line
    shift 4
    exec_line="${cur}/$1"
    shift
    while [[ $# -gt 0 ]]; do
        exec_line="${exec_line} $1"
        shift
    done
    printf '# %s\n' "$(_wb_services_marker "${module}" "${service}")"
    printf "# Don't edit. 'wb services disable %s' or 'wb remove %s' removes it.\n" "${module}" "${module}"
    printf '[Unit]\n'
    printf 'Description=workbench %s: %s\n' "${module}" "${service}"
    printf '\n[Service]\n'
    printf 'Type=oneshot\n'
    printf 'ExecStart=%s\n' "${exec_line}"
    printf 'Environment=WORKBENCH_MODULE_NAME=%s\n' "${module}"
    printf 'Environment=WORKBENCH_MODULE_DIR=%s\n' "${cur}"
    printf 'NoNewPrivileges=yes\n'
    printf 'RestrictSUIDSGID=yes\n'
    if [[ "${at_login}" == "true" ]]; then
        printf '\n[Install]\n'
        printf 'WantedBy=default.target\n'
    fi
}

# _wb_services_render_path <module> <service> <watch-csv>
_wb_services_render_path() {
    local module="$1" service="$2" watch="$3" w
    printf '# %s\n' "$(_wb_services_marker "${module}" "${service}")"
    printf '[Unit]\n'
    printf 'Description=workbench %s: watch for %s\n' "${module}" "${service}"
    printf '\n[Path]\n'
    while IFS= read -r w; do
        [[ -n "${w}" ]] && printf 'PathChanged=%s\n' "$(_wb_services_expand_watch "${w}")"
    done < <(printf '%s\n' "${watch}" | tr ',' '\n')
    printf 'Unit=%s.service\n' "$(_wb_services_base "${module}" "${service}")"
    printf '\n[Install]\n'
    printf 'WantedBy=default.target\n'
}

# _wb_services_render_plist <module> <service> <at_login> <watch-csv> <cur> <argv...>
_wb_services_render_plist() {
    local module="$1" service="$2" at_login="$3" watch="$4" cur="$5" w arg
    shift 5
    printf '<?xml version="1.0" encoding="UTF-8"?>\n'
    printf '<!-- %s -->\n' "$(_wb_services_marker "${module}" "${service}")"
    printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    printf '<plist version="1.0">\n<dict>\n'
    printf '    <key>Label</key>\n    <string>%s</string>\n' "$(_wb_services_base "${module}" "${service}")"
    printf '    <key>ProgramArguments</key>\n    <array>\n'
    printf '        <string>%s/%s</string>\n' "${cur}" "$1"
    shift
    for arg in "$@"; do
        printf '        <string>%s</string>\n' "${arg}"
    done
    printf '    </array>\n'
    printf '    <key>EnvironmentVariables</key>\n    <dict>\n'
    printf '        <key>WORKBENCH_MODULE_NAME</key>\n        <string>%s</string>\n' "${module}"
    printf '        <key>WORKBENCH_MODULE_DIR</key>\n        <string>%s</string>\n' "${cur}"
    printf '    </dict>\n'
    if [[ -n "${watch}" ]]; then
        printf '    <key>WatchPaths</key>\n    <array>\n'
        while IFS= read -r w; do
            [[ -n "${w}" ]] && printf '        <string>%s</string>\n' "$(_wb_services_expand_watch "${w}")"
        done < <(printf '%s\n' "${watch}" | tr ',' '\n')
        printf '    </array>\n'
    fi
    if [[ "${at_login}" == "true" ]]; then
        printf '    <key>RunAtLoad</key>\n    <true/>\n'
    fi
    printf '    <key>StandardOutPath</key>\n    <string>%s/services/%s.log</string>\n' "$(workbench_module_dir "${module}")" "${service}"
    printf '    <key>StandardErrorPath</key>\n    <string>%s/services/%s.log</string>\n' "$(workbench_module_dir "${module}")" "${service}"
    printf '</dict>\n</plist>\n'
}

# _wb_services_write_if_changed <file> <content>
# Returns 0 when it wrote the file, 3 when the file already had that content,
# 1 on a write failure. Never leaves a half-written unit behind.
_wb_services_write_if_changed() {
    local file="$1" content="$2" tmp
    if [[ -f "${file}" && ! -L "${file}" && "$(cat "${file}" 2>/dev/null)" == "${content}" ]]; then
        return 3
    fi
    tmp="$(mktemp "${file}.XXXXXX")" || return 1
    if printf '%s\n' "${content}" > "${tmp}" && mv "${tmp}" "${file}"; then
        return 0
    fi
    rm -f "${tmp}"
    return 1
}

# ── teardown ─────────────────────────────────────────────────────────────────

# _wb_services_teardown_bases <module> <base>...
# Removes what core owns under each base name; anything at those paths that
# isn't core's is left and recorded in WB_SERVICES_LEFT. Sets _WB_SVC_GONE
# (not stdout: the caller must see WB_SERVICES_LEFT too, which a command
# substitution would lose) to the bases that are now gone, one per line
# (removed, or already absent). Needs a usable
# service manager to disable what it removes; without one nothing is touched
# and nothing is reported gone.
_wb_services_teardown_bases() {
    local module="$1" base service file state reload="false" any_ours
    shift
    _WB_SVC_GONE=""
    [[ $# -gt 0 ]] || return 0
    if ! _wb_services_manager_ok; then
        log_info "${module}: services installed earlier are left as they are — no user service manager is reachable here"
        return 1
    fi
    for base in "$@"; do
        service="$(_wb_services_base_service "${module}" "${base}")" || continue
        any_ours="false"
        local -a ours=()
        while IFS= read -r file; do
            [[ -n "${file}" ]] || continue
            state="$(_wb_services_file_state "${file}" "${module}" "${service}")"
            case "${state}" in
                ours)    ours+=("${file}"); any_ours="true" ;;
                foreign)
                    WB_SERVICES_LEFT="${WB_SERVICES_LEFT}${file}"$'\n'
                    log_warn "${module}: services: ${file} isn't workbench's, so it was left alone"
                    ;;
            esac
        done < <(_wb_services_files "${base}")
        if [[ "${any_ours}" == "true" ]]; then
            case "$(_wb_services_platform)" in
                linux)
                    for file in "${ours[@]}"; do
                        case "${file}" in
                            *.path)    systemctl --user disable --now "${base}.path" &>/dev/null || true ;;
                            *.service) systemctl --user disable --now "${base}.service" &>/dev/null || true ;;
                        esac
                    done
                    reload="true"
                    ;;
                macos)
                    launchctl unload "${ours[0]}" &>/dev/null || true
                    ;;
            esac
            for file in "${ours[@]}"; do
                rm -f "${file}" || WB_SERVICES_LEFT="${WB_SERVICES_LEFT}${file}"$'\n'
            done
        fi
        _WB_SVC_GONE="${_WB_SVC_GONE}${base}"$'\n'
    done
    if [[ "${reload}" == "true" ]]; then
        systemctl --user daemon-reload &>/dev/null || true
    fi
    return 0
}

# _wb_services_drop_installed <module> <gone-bases>
# Removes those names from SERVICES_INSTALLED.
_wb_services_drop_installed() {
    local module="$1" gone="$2" installed keep="" base
    installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"
    for base in ${installed}; do
        case " $(printf '%s' "${gone}" | tr '\n' ' ') " in
            *" ${base} "*) continue ;;
        esac
        keep="${keep:+${keep} }${base}"
    done
    workbench_module_conf_set "${module}" SERVICES_INSTALLED "${keep}"
}

# workbench_services_teardown <module>
# Removes every unit core installed for <module> (the ownership rule applies)
# and updates SERVICES_INSTALLED. No consent check: this only removes what
# core wrote. ALLOW_SERVICES and the approved definition are left as they are.
workbench_services_teardown() {
    local module="$1" installed
    WB_SERVICES_LEFT=""
    installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"
    [[ -n "${installed}" ]] || return 0
    # shellcheck disable=SC2086  # space-separated base names
    _wb_services_teardown_bases "${module}" ${installed}
    _wb_services_drop_installed "${module}" "${_WB_SVC_GONE}"
    if [[ -z "$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")" ]]; then
        log_info "${module}: services removed"
    fi
    return 0
}

# ── apply ────────────────────────────────────────────────────────────────────

# _wb_services_apply <module> <entry-lines>
# Writes or updates the units for the declared services, tears down owned
# units no longer declared, reloads once, and records SERVICES_INSTALLED.
_wb_services_apply() {
    local module="$1" entries="$2"
    local cur platform line name at_login platforms watch argv0 rest
    local base installed_new="" declared_bases="" ops="" reload="false"
    local old_installed old_base gone
    local svc_file path_file st_svc st_path content rc changed had_svc op
    local -a argv more
    local plist out
    cur="$(workbench_module_current_dir "${module}")"
    platform="$(_wb_services_platform)"
    old_installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"

    # The module's own path has to need no quoting in a unit or plist.
    if ! _wb_service_token_ok "${cur}" || ! _wb_service_token_ok "${HOME}"; then
        log_warn "${module}: services not installed — ${cur} or your home directory has characters a unit file can't carry unquoted (only A-Z a-z 0-9 . _ / : = @ + - are allowed)"
        return 0
    fi

    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        IFS='|' read -r name at_login platforms watch argv0 rest <<< "${line}"
        declared_bases="${declared_bases} $(_wb_services_base "${module}" "${name}")"
    done <<< "${entries}"

    # Owned units that are no longer declared go first, while systemctl can
    # still see them.
    local stale=""
    for old_base in ${old_installed}; do
        case "${declared_bases} " in
            *" ${old_base} "*) ;;
            *) stale="${stale} ${old_base}" ;;
        esac
    done
    if [[ -n "${stale}" ]]; then
        # shellcheck disable=SC2086
        _wb_services_teardown_bases "${module}" ${stale}
        gone="${_WB_SVC_GONE}"
        _wb_services_drop_installed "${module}" "${gone}"
        [[ -n "${gone}" && "${platform}" == "linux" ]] && reload="true"
    fi

    case "${platform}" in
        linux) mkdir -p "$(_wb_services_unit_dir)" ;;
        macos) mkdir -p "$(_wb_services_agents_dir)" "$(workbench_module_dir "${module}")/services" ;;
    esac

    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        IFS='|' read -r name at_login platforms watch argv0 rest <<< "${line}"
        base="$(_wb_services_base "${module}" "${name}")"
        argv=("${argv0}")
        if [[ -n "${rest}" ]]; then
            IFS='|' read -r -a more <<< "${rest}"
            argv=("${argv0}" "${more[@]}")
        fi

        case "${platform}" in
        linux)
            svc_file="$(_wb_services_unit_dir)/${base}.service"
            path_file="$(_wb_services_unit_dir)/${base}.path"
            st_svc="$(_wb_services_file_state "${svc_file}" "${module}" "${name}")"
            st_path="$(_wb_services_file_state "${path_file}" "${module}" "${name}")"
            if [[ "${st_svc}" == "foreign" ]]; then
                log_warn "${module}: services: ${name} not installed — ${svc_file} isn't workbench's, so it was left alone"
                continue
            fi
            if [[ -n "${watch}" && "${st_path}" == "foreign" ]]; then
                log_warn "${module}: services: ${name} not installed — ${path_file} isn't workbench's, so it was left alone"
                continue
            fi
            had_svc="false"
            [[ "${st_svc}" == "ours" ]] && had_svc="true"
            changed="false"

            content="$(_wb_services_render_service "${module}" "${name}" "${at_login}" "${cur}" "${argv[@]}")"
            rc=0
            _wb_services_write_if_changed "${svc_file}" "${content}" || rc=$?
            case "${rc}" in
                0) changed="true" ;;
                3) ;;
                *) log_warn "${module}: services: could not write ${svc_file}"; continue ;;
            esac

            if [[ -n "${watch}" ]]; then
                content="$(_wb_services_render_path "${module}" "${name}" "${watch}")"
                rc=0
                _wb_services_write_if_changed "${path_file}" "${content}" || rc=$?
                case "${rc}" in
                    0) changed="true" ;;
                    3) ;;
                    *) log_warn "${module}: services: could not write ${path_file}"; continue ;;
                esac
            elif [[ "${st_path}" == "ours" ]]; then
                systemctl --user disable --now "${base}.path" &>/dev/null || true
                rm -f "${path_file}"
                changed="true"
            fi

            if [[ "${changed}" == "true" ]]; then
                reload="true"
                [[ -n "${watch}" ]] && ops="${ops}path ${base}"$'\n'
                if [[ "${at_login}" == "true" ]]; then
                    ops="${ops}login ${base}"$'\n'
                elif [[ "${had_svc}" == "true" ]]; then
                    ops="${ops}nologin ${base}"$'\n'
                fi
            fi
            ;;
        macos)
            svc_file="$(_wb_services_agents_dir)/${base}.plist"
            st_svc="$(_wb_services_file_state "${svc_file}" "${module}" "${name}")"
            if [[ "${st_svc}" == "foreign" ]]; then
                log_warn "${module}: services: ${name} not installed — ${svc_file} isn't workbench's, so it was left alone"
                continue
            fi
            content="$(_wb_services_render_plist "${module}" "${name}" "${at_login}" "${watch}" "${cur}" "${argv[@]}")"
            rc=0
            _wb_services_write_if_changed "${svc_file}" "${content}" || rc=$?
            case "${rc}" in
                0)
                    # launchd has no reload: an agent that's loaded must be
                    # unloaded first or load is a no-op against the old
                    # definition (the same rule as the scheduler's).
                    ops="${ops}load ${base}"$'\n'
                    ;;
                3) ;;
                *) log_warn "${module}: services: could not write ${svc_file}"; continue ;;
            esac
            ;;
        esac
        installed_new="${installed_new:+${installed_new} }${base}"
    done <<< "${entries}"

    if [[ "${platform}" == "linux" && "${reload}" == "true" ]]; then
        _wb_services_systemctl "${module}" daemon-reload || true
    fi
    while IFS= read -r op; do
        [[ -z "${op}" ]] && continue
        base="${op#* }"
        case "${op%% *}" in
            path)    _wb_services_systemctl "${module}" enable --now "${base}.path" || true ;;
            login)   _wb_services_systemctl "${module}" enable "${base}.service" || true ;;
            nologin) systemctl --user disable "${base}.service" &>/dev/null || true ;;
            load)
                plist="$(_wb_services_agents_dir)/${base}.plist"
                launchctl list "${base}" &>/dev/null && launchctl unload "${plist}" &>/dev/null
                if out="$(launchctl load -w "${plist}" 2>&1)"; then
                    log_info "${module}: services: ${base} loaded (launchd)"
                else
                    log_warn "${module}: services: 'launchctl load' for ${base} failed: ${out}"
                fi
                ;;
        esac
    done <<< "${ops}"

    workbench_module_conf_set "${module}" SERVICES_INSTALLED "${installed_new}"
    workbench_module_conf_set "${module}" SERVICES_PENDING "false"
    [[ -n "${installed_new}" ]] && log_debug "${module}: services in place: ${installed_new}"
    return 0
}

# ── reconcile ────────────────────────────────────────────────────────────────

# _wb_services_ask <module> <approved-lines> <new-lines>
# Shows what changed on the terminal and asks. True on yes.
_wb_services_ask() {
    local module="$1" old="$2" new="$3" answer=""
    {
        echo
        if [[ -n "${old}" ]]; then
            echo "${module}: the background services it declares have changed since you approved them."
            echo "  Approved:"
            _wb_services_describe "${old}"
        else
            echo "${module}: it declares background services, which aren't approved on this machine yet."
        fi
        echo "  Declared now:"
        _wb_services_describe "${new}"
        printf "Allow %s's services as declared now? [y/N]: " "${module}"
    } >/dev/tty
    IFS= read -r answer </dev/tty || answer=""
    case "${answer}" in
        y|Y|yes|YES) return 0 ;;
    esac
    return 1
}

# _wb_services_record_approval <module> <digest> <entry-lines> <reason> <old-digest>
_wb_services_record_approval() {
    local module="$1" digest="$2" entries="$3" reason="$4" old="$5" file
    workbench_module_conf_set "${module}" SERVICES_APPROVED_DIGEST "${digest}"
    file="$(_wb_services_approved_file "${module}")"
    mkdir -p "$(dirname "${file}")" 2>/dev/null
    printf '%s\n' "${entries}" > "${file}" 2>/dev/null || true
    _wb_adoption_log_event "services-approved" "${module}" "${old}" "${digest}" "" "${reason}"
}

# workbench_services_reconcile <module> <reason>
# reason: add, track, manual, scheduled (the sync engine's own reasons) or
# services-enable. Brings this module's units in line with its current
# manifest and what the user has approved. Never fails the caller.
workbench_services_reconcile() {
    local module="$1" reason="${2:-scheduled}"
    local installed allow declared rc=0 digest approved names="" line name old_lines

    WB_SERVICES_LEFT=""
    # A module this machine refuses installs nothing (D183); the units it
    # already has are removed by _wb_engine_policy_services.
    if command -v workbench_module_is_refused &>/dev/null && workbench_module_is_refused "${module}"; then
        log_debug "${module}: services left as they are — this machine's policy refuses the module"
        return 0
    fi
    installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"
    allow="$(workbench_module_conf_get "${module}" ALLOW_SERVICES false)"

    declared="$(_wb_services_all_declared "${module}")" || rc=$?
    if [[ "${rc}" -eq 2 ]]; then
        log_debug "${module}: services left as they are — its manifest needs a newer Core API than this host has"
        return 0
    fi
    declared="$(printf '%s\n' "${declared}" | _wb_services_filter_platform)"

    # A key this core doesn't know is ignored, so a module written for a later
    # core still syncs here; the validator is where it's an error.
    if [[ -n "${declared}" ]]; then
        local unknown_name unknown_key
        while IFS='|' read -r unknown_name unknown_key; do
            [[ -n "${unknown_key}" ]] && log_warn "${module}: services: '${unknown_name}' has a key this workbench doesn't know ('${unknown_key}'), so it was ignored"
        done < <(workbench_manifest_service_unknown_keys "$(workbench_resolve_manifest_path "$(workbench_module_current_dir "${module}")")")
    fi

    # Nothing to do, and nothing was ever done: say nothing, write nothing.
    if [[ -z "${declared}" && -z "${installed}" ]]; then
        return 0
    fi

    # Not registered, not allowed here, or nothing declared any more.
    if ! workbench_is_registered "${module}" || [[ "${allow}" != "true" || -z "${declared}" ]]; then
        if [[ -n "${installed}" ]]; then
            workbench_services_teardown "${module}"
        fi
        if [[ -z "${declared}" && "${allow}" == "true" ]]; then
            workbench_module_conf_set "${module}" SERVICES_PENDING "false"
        fi
        return 0
    fi

    if ! _wb_service_name_ok "${module}"; then
        log_warn "${module}: services not installed — the name '${module}' isn't one unit names can carry (lowercase letters and digits in words joined by single '-'). Add the module under a simpler name to use its services."
        return 0
    fi

    digest="$(_wb_services_digest "${declared}")"
    approved="$(workbench_module_conf_get "${module}" SERVICES_APPROVED_DIGEST "")"
    old_lines=""
    [[ -f "$(_wb_services_approved_file "${module}")" ]] && old_lines="$(cat "$(_wb_services_approved_file "${module}")" 2>/dev/null)"

    if [[ "${digest}" != "${approved}" ]]; then
        if [[ -z "${approved}" ]]; then
            # Nothing approved yet. 'wb services enable' has just asked. For
            # a module added with --allow-services, that flag is the consent
            # to whatever it declares first, and it holds for the next
            # command the user runs themselves — the add's own sync may have
            # failed (no release yet, no network) before it got here. An
            # unattended update has no such command behind it.
            case "${reason}" in
                add|track|manual|services-enable)
                    _wb_services_record_approval "${module}" "${digest}" "${declared}" "${reason}" "${approved}"
                    ;;
                *)
                    _wb_services_defer "${module}" "${reason}" "${approved}" "${digest}"
                    return 0
                    ;;
            esac
        else
            # What was approved has changed.
            case "${reason}" in
                services-enable)
                    _wb_services_record_approval "${module}" "${digest}" "${declared}" "${reason}" "${approved}"
                    ;;
                add|manual|track)
                    _wb_services_consent_or_defer "${module}" "${reason}" "${approved}" "${digest}" "${declared}" "${old_lines}" || return 0
                    ;;
                *)
                    _wb_services_defer "${module}" "${reason}" "${approved}" "${digest}"
                    return 0
                    ;;
            esac
        fi
    fi

    if ! _wb_services_manager_ok; then
        while IFS= read -r line; do
            [[ -z "${line}" ]] && continue
            name="${line%%|*}"
            names="${names:+${names}, }${name}"
        done <<< "${declared}"
        if [[ -n "${installed}" ]]; then
            log_info "${module}: services (${names}) not installed — no user service manager on this host. Units installed earlier are left as they are."
        else
            log_info "${module}: services (${names}) not installed — no user service manager on this host"
        fi
        return 0
    fi

    _wb_services_apply "${module}" "${declared}"
    return 0
}

# _wb_services_defer <module> <reason> <approved> <digest>
_wb_services_defer() {
    local module="$1" reason="$2" approved="$3" digest="$4"
    workbench_module_conf_set "${module}" SERVICES_PENDING "true"
    log_warn "${module}: its services were not installed or updated — what they run, or when, is new or has changed since you approved it, and an unattended update can't ask. Run 'wb update ${module}' to review and approve."
    _wb_adoption_log_event "services-deferred" "${module}" "${approved}" "${digest}" "" "${reason}"
}

# _wb_services_consent_or_defer <module> <reason> <approved> <digest> <new> <old>
# Asks on the terminal when there is one. Returns 0 when approved (and
# recorded), 1 when the units are to be left exactly as they are.
_wb_services_consent_or_defer() {
    local module="$1" reason="$2" approved="$3" digest="$4" declared="$5" old_lines="$6"
    if command -v _wb_have_tty &>/dev/null && _wb_have_tty; then
        if _wb_services_manager_ok; then
            if _wb_services_ask "${module}" "${old_lines}" "${declared}"; then
                _wb_services_record_approval "${module}" "${digest}" "${declared}" "${reason}" "${approved}"
                return 0
            fi
            workbench_module_conf_set "${module}" SERVICES_PENDING "true"
            log_info "${module}: services left as they are — run 'wb update ${module}' to review again"
            return 1
        fi
        # Nothing to install on, so nothing to ask: leave it for a host that has one.
        log_info "${module}: services not installed — no user service manager on this host"
        return 1
    fi
    _wb_services_defer "${module}" "${reason}" "${approved}" "${digest}"
    return 1
}

# ── commands: list, enable, disable ──────────────────────────────────────────

# _wb_services_state <module> <entry-line> <manager-ok>
# One word or phrase for where a declared service stands on this host.
_wb_services_state() {
    local module="$1" line="$2" manager="$3"
    local name at_login platforms watch rest base file state installed allow pending

    IFS='|' read -r name at_login platforms watch rest <<< "${line}"
    if ! _wb_services_on_platform "${platforms}"; then
        echo "not on this platform"
        return 0
    fi
    allow="$(workbench_module_conf_get "${module}" ALLOW_SERVICES false)"
    pending="$(workbench_module_conf_get "${module}" SERVICES_PENDING false)"
    if [[ "${allow}" != "true" ]]; then
        echo "not enabled"
        return 0
    fi
    if [[ "${pending}" == "true" ]]; then
        echo "pending approval"
        return 0
    fi
    if [[ "${manager}" != "true" ]]; then
        echo "no service manager"
        return 0
    fi
    base="$(_wb_services_base "${module}" "${name}")"
    while IFS= read -r file; do
        [[ -n "${file}" ]] || continue
        state="$(_wb_services_file_state "${file}" "${module}" "${name}")"
        if [[ "${state}" == "foreign" ]]; then
            echo "skipped: ${file} isn't workbench's"
            return 0
        fi
    done < <(_wb_services_files "${base}")
    installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"
    case " ${installed} " in
        *" ${base} "*) echo "installed" ;;
        *)             echo "not installed" ;;
    esac
}

# workbench_services_module_lines <module>
# "service|state|triggers|fix" for each service the module declares, in the
# manifest's order. Nothing when it declares none.
workbench_services_module_lines() {
    local module="$1" entries line name at_login platforms watch rest state manager fix rc=0
    entries="$(_wb_services_all_declared "${module}")" || rc=$?
    [[ "${rc}" -eq 0 && -n "${entries}" ]] || return 0
    manager="false"
    _wb_services_manager_ok && manager="true"
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        IFS='|' read -r name at_login platforms watch rest <<< "${line}"
        state="$(_wb_services_state "${module}" "${line}" "${manager}")"
        fix=""
        case "${state}" in
            "not enabled")      fix="wb services enable ${module}" ;;
            "pending approval") fix="wb update ${module}" ;;
        esac
        printf '%s|%s|%s|%s\n' "${name}" "${state}" "$(_wb_services_triggers "${at_login}" "${watch}")" "${fix}"
    done <<< "${entries}"
}

# workbench_services_list
# 'wb services' / 'wb services list': one line per declared service across
# the registered modules.
workbench_services_list() {
    local module lines line name state triggers fix any="false"
    while IFS= read -r module; do
        [[ -z "${module}" ]] && continue
        lines="$(workbench_services_module_lines "${module}")"
        [[ -n "${lines}" ]] || continue
        if [[ "${any}" == "false" ]]; then
            printf '%-16s %-16s %-30s %s\n' "MODULE" "SERVICE" "STATE" "TRIGGERS"
            any="true"
        fi
        while IFS='|' read -r name state triggers fix; do
            [[ -z "${name}" ]] && continue
            printf '%-16s %-16s %-30s %s\n' "${module}" "${name}" "${state}" "${triggers}"
        done <<< "${lines}"
    done < <(workbench_list_registered_modules)
    [[ "${any}" == "true" ]] || echo "No registered module declares background services."
}

# workbench_services_enable <module> <yes>
# Shows the definitions, asks, then allows the module's services on this
# machine and installs them. <yes> skips the question; with no terminal and
# no <yes> it refuses.
workbench_services_enable() {
    local module="$1" yes="${2:-false}" declared rc=0 answer=""
    if ! workbench_is_registered "${module}"; then
        log_error "wb services enable: '${module}' is not a registered module"
        return 1
    fi
    declared="$(_wb_services_all_declared "${module}")" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        log_error "wb services enable: ${module}'s current version needs a newer Core API than this host has"
        return 1
    fi
    declared="$(printf '%s\n' "${declared}" | _wb_services_filter_platform)"
    if [[ -z "${declared}" ]]; then
        log_error "wb services enable: ${module} declares no background services for this platform"
        return 1
    fi
    echo
    echo "${module} declares these background services:"
    _wb_services_describe "${declared}"
    echo
    if [[ "${yes}" != "true" ]]; then
        if ! { command -v _wb_have_tty &>/dev/null && _wb_have_tty; }; then
            log_error "wb services enable: needs a terminal to confirm — re-run with --yes. Nothing was changed."
            return 1
        fi
        printf "Allow %s's services on this machine? [y/N]: " "${module}" >/dev/tty
        IFS= read -r answer </dev/tty || answer=""
        case "${answer}" in
            y|Y|yes|YES) ;;
            *) log_info "wb services enable: nothing was changed"; return 0 ;;
        esac
    fi
    workbench_module_conf_set "${module}" ALLOW_SERVICES "true"
    workbench_services_reconcile "${module}" "services-enable"
    return 0
}

# workbench_services_disable <module>
# Removes what core installed for the module and stops allowing it. No
# question: this only removes what core wrote.
workbench_services_disable() {
    local module="$1" installed
    if [[ ! -f "$(workbench_module_conf_path "${module}")" ]]; then
        log_error "wb services disable: '${module}' is not a module on this machine"
        return 1
    fi
    installed="$(workbench_module_conf_get "${module}" SERVICES_INSTALLED "")"
    if [[ -z "${installed}" && "$(workbench_module_conf_get "${module}" ALLOW_SERVICES false)" != "true" ]]; then
        log_info "wb services disable: ${module}'s services are already off — no-op"
        return 0
    fi
    workbench_services_teardown "${module}"
    workbench_module_conf_set "${module}" ALLOW_SERVICES "false"
    workbench_module_conf_set "${module}" SERVICES_APPROVED_DIGEST ""
    workbench_module_conf_set "${module}" SERVICES_PENDING "false"
    rm -f "$(_wb_services_approved_file "${module}")"
    log_info "wb services disable: ${module}'s services are off on this machine"
    return 0
}
