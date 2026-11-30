#!/usr/bin/env bash
# lib/modules/remove.sh — `wb remove` (docs/architecture.md §10).
#
# Idempotent, non-destructive: flips REGISTERED=false so the loader stops
# sourcing this module's register.list and the sync engine stops touching
# it, but never deletes snapshots/, deployed content, or sync.conf itself
# (re-adding later, or hand-inspecting what was deployed, both still work).

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/remove.sh" "0.3.0" || true

# _wb_remove_services <name>
# A removed module's snapshots stay on disk, so a unit left behind would keep
# working. Take them down; ALLOW_SERVICES and the approved definition stay, so
# 'wb add <name>' puts them back on its first sync without asking again (D137).
# Sets _WB_REMOVE_SERVICES_NOTE for the log line: empty for a module that had
# none, so its output is what it always was.
_wb_remove_services() {
    local name="$1"
    _WB_REMOVE_SERVICES_NOTE=""
    [[ -n "$(workbench_module_conf_get "${name}" SERVICES_INSTALLED "")" ]] || return 0
    _wb_require sync/services.sh
    workbench_services_teardown "${name}"
    _WB_REMOVE_SERVICES_NOTE=", and its background services are removed"
}

# workbench_cmd_remove <name> [--restore [--yes]]
# --restore (docs/decisions-log.md D81): first 'wb files restore <name> all'
# — same preview and confirmation (bin/wb's _wb_files_restore_run) — and
# deregister only if that went ahead and succeeded.
workbench_cmd_remove() {
    local name="" restore="false" yes="false" rc
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --restore) restore="true" ;;
            --yes|-y)  yes="true" ;;
            -*)
                log_error "wb remove: unknown flag '$1'"
                return 2
                ;;
            *)
                if [[ -n "${name}" ]]; then
                    log_error "wb remove: unexpected extra argument '$1'"
                    return 2
                fi
                name="$1"
                ;;
        esac
        shift
    done
    if [[ -z "${name}" ]]; then
        log_error "wb remove: usage: wb remove <name> [--restore [--yes]]"
        return 2
    fi

    # Deregistering core would leave wb running with no core, and every
    # module with no loader. Removing it is a different operation.
    if [[ "${name}" == "core" ]]; then
        log_error "wb remove: core can't be deregistered — to remove workbench itself, use 'wb uninstall'"
        return 1
    fi

    if ! workbench_is_registered "${name}"; then
        log_info "wb remove: '${name}' is not registered — no-op"
        return 0
    fi

    if [[ "${restore}" == "true" ]]; then
        _wb_engine_require_files
        rc=0
        _wb_files_restore_run "${name}" all "${yes}" "wb remove" || rc=$?
        case "${rc}" in
            0) ;;
            2) log_info "wb remove: '${name}' is still registered"; return 0 ;;
            *) log_error "wb remove: '${name}' is still registered — restore didn't complete; see above"; return 1 ;;
        esac
        workbench_module_conf_set "${name}" REGISTERED "false"
        _wb_remove_services "${name}"
        log_info "wb remove: '${name}' deregistered and its files put back — its snapshots are left in place${_WB_REMOVE_SERVICES_NOTE}; 'wb add ${name}' brings it back and asks whether to put its config back too"
        return 0
    fi

    workbench_module_conf_set "${name}" REGISTERED "false"
    _wb_remove_services "${name}"
    log_info "wb remove: '${name}' deregistered — its deployed files, and its blocks in your config files (still active), are left in place${_WB_REMOVE_SERVICES_NOTE}; 'wb add ${name}' brings it back — to take them out and put back what it replaced, run 'wb remove ${name} --restore' instead"
}
