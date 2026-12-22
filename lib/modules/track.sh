#!/usr/bin/env bash
# lib/modules/track.sh — `wb track` (docs/architecture.md §9.2/§10). The single
# verb `wb dev` (lib/modules/dev.sh) wraps; returning a module to production
# is `wb track <name> --latest`, not a separate command.

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/track.sh" "0.3.0" || true

# _wb_track_ref_is_safe <value>
# TRACK_REF ends up written verbatim into sync.conf (a line-based
# KEY=VALUE file) and, for `latest`/`branch:`, into a snapshot directory
# name (_wb_slugify already makes that half filesystem-safe, but sync.conf
# itself has no such sanitising). Reject anything containing whitespace or
# control characters before it's ever written, rather than trusting every
# caller (a human typing `wb track`, or a future scripted caller) to have
# already done so.
_wb_track_ref_is_safe() {
    local v="$1"
    [[ -z "${v}" ]] && return 1
    case "${v}" in
        *[$' \t\n\r']*) return 1 ;;
    esac
    # Reject any other C0 control character (bytes 0x01-0x08, 0x0B-0x1F,
    # 0x7F) via LC_ALL=C so this is a byte-range check, not locale-dependent.
    if LC_ALL=C grep -q '[[:cntrl:]]' <<< "${v}"; then
        return 1
    fi
    return 0
}

# _wb_track_commit_is_safe <value>
# --commit must look like a git sha: 7-40 lowercase hex characters (git's
# minimum unambiguous abbreviation up to a full sha-1/sha-256 hex digest).
_wb_track_commit_is_safe() {
    local v="$1"
    case "${v}" in
        *[!0-9a-fA-F]*) return 1 ;;
        '') return 1 ;;
    esac
    local len="${#v}"
    [[ "${len}" -ge 7 && "${len}" -le 40 ]]
}

# workbench_cmd_track <name> --latest | --rc | --branch <b> | --tag <t> | --commit <sha>
workbench_cmd_track() {
    local name="${1:-}"; shift || true
    if [[ -z "${name}" ]]; then
        log_error "wb track: usage: wb track <name> --latest | --rc | --branch <b> | --tag <t> | --commit <sha>"
        return 2
    fi

    # A leading '--' means <name> was omitted and the first flag got
    # captured as the name instead (e.g. 'wb track --latest' with nothing
    # else). Module names are always repo/directory-derived and never
    # start with '--', so this check is unambiguous. Without it, a missing
    # name fell through to "'<flag>' is not registered — run 'wb add
    # <flag>' first", which sent people to 'wb add --latest' — not even a
    # valid flag for wb add.
    if [[ "${name}" == --* ]]; then
        case "${name}" in
            --latest|--rc|--branch|--tag|--commit)
                log_error "wb track: missing <name> — did you mean 'wb track <module> ${name}'?"
                ;;
            *)
                log_error "wb track: missing <name> — usage: wb track <name> --latest | --rc | --branch <b> | --tag <t> | --commit <sha>"
                ;;
        esac
        return 2
    fi

    if ! workbench_is_registered "${name}"; then
        log_error "wb track: '${name}' is not registered — run 'wb add ${name}' first"
        return 1
    fi

    local new_mode="" seen=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --latest) new_mode="latest"; seen=$((seen + 1)) ;;
            --rc)     new_mode="rc"; seen=$((seen + 1)) ;;
            --branch|--tag|--commit)
                if [[ -z "${2:-}" ]]; then
                    log_error "wb track: $1 requires a value"
                    return 2
                fi
                if ! _wb_track_ref_is_safe "$2"; then
                    log_error "wb track: $1 value must not contain whitespace or control characters: '$2'"
                    return 2
                fi
                case "$1" in
                    --branch) new_mode="branch:$2" ;;
                    --tag)    new_mode="tag:$2" ;;
                    --commit)
                        if ! _wb_track_commit_is_safe "$2"; then
                            log_error "wb track: --commit must be a 7-40 character hex sha — got '$2'"
                            return 2
                        fi
                        new_mode="commit:$2"
                        ;;
                esac
                seen=$((seen + 1))
                shift
                ;;
            *)
                log_error "wb track: unknown argument '$1'"
                return 2
                ;;
        esac
        shift
    done

    if [[ "${seen}" -eq 0 ]]; then
        log_error "wb track: exactly one of --latest, --rc, --branch, --tag, --commit is required"
        return 2
    fi
    if [[ "${seen}" -gt 1 ]]; then
        log_error "wb track: --latest/--rc/--branch/--tag/--commit are mutually exclusive — got ${seen}"
        return 2
    fi

    local current_mode
    current_mode="$(workbench_module_conf_get "${name}" TRACK_MODE latest)"
    if [[ "${current_mode}" == "${new_mode}" ]]; then
        log_info "wb track: '${name}' is already tracking ${new_mode} — no-op"
        return 0
    fi

    # Captured before the sync regardless of which module is being tracked —
    # _wb_maybe_reconverge_core (bin/wb, docs/decisions-log.md D20) already
    # no-ops via its own SHA-diff when core wasn't the module just synced, so
    # no extra name check is needed here.
    local core_sha_before held_before
    core_sha_before="$(workbench_module_conf_get core RESOLVED_SHA "")"
    held_before="$(workbench_module_conf_get "${name}" HELD_CORE_API "")"

    workbench_module_conf_set "${name}" TRACK_MODE "${new_mode}"
    log_info "wb track: '${name}' now tracking ${new_mode} (was ${current_mode}) — syncing now..."
    # D36: gate against what the running code provides, not a value an
    # earlier release left in the version file (D135).
    _workbench_sync_version_facts
    # A failed sync must not leave the new mode recorded: the module would
    # still be on its old version, and a retry would stop at the "already
    # tracking" no-op above (docs/decisions-log.md D108). A Core API hold
    # recorded for the version it didn't reach doesn't apply either.
    if ! workbench_sync_module "${name}" "track"; then
        workbench_module_conf_set "${name}" TRACK_MODE "${current_mode}"
        workbench_module_conf_set "${name}" HELD_CORE_API "${held_before}"
        log_error "wb track: '${name}' is unchanged, still tracking ${current_mode} — see above"
        return 1
    fi
    case "${new_mode}" in
        # Following a branch with sync off defeats the purpose ('wb help track').
        branch:*)
            workbench_module_conf_set "${name}" SYNC_ENABLED true
            workbench_module_updates_itself "${name}" \
                || log_info "wb track: '${name}' isn't an official module, so it won't follow the branch by itself — 'wb update ${name}' fetches it, 'wb trust ${name}' makes it automatic"
            ;;
        latest)
            workbench_is_sync_enabled "${name}" \
                || log_info "wb track: '${name}' is on the latest release, but its sync is off, so it won't update on its own — 'wb sync enable ${name}' turns that on"
            # A candidate is newer than the release it came from, not than the
            # release before it, so going back can mean an older version (D188).
            [[ "${current_mode}" == "rc" ]] \
                && log_info "wb track: back on releases only. If '${name}' was on a release candidate, that can be an older version than the candidate was"
            ;;
        rc)
            workbench_is_sync_enabled "${name}" \
                || log_info "wb track: '${name}' follows release candidates, but its sync is off, so it won't update on its own — 'wb sync enable ${name}' turns that on"
            log_info "wb track: '${name}' follows release candidates and moves to the final release when it is out. 'wb track ${name} --latest' goes back to releases only"
            ;;
    esac

    # _wb_maybe_reconverge_core is defined in bin/wb, not this file — guarded
    # so this file stays sourceable standalone (as tests already do).
    command -v _wb_maybe_reconverge_core &>/dev/null && _wb_maybe_reconverge_core "${core_sha_before}" false
}
