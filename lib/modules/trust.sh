#!/usr/bin/env bash
# lib/modules/trust.sh — reviewing modules that aren't official, and
# 'wb trust' (D182).

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/trust.sh" "0.4.1" || true

# _wb_review_link <canonical-repo> <old-sha> <new-sha>
# Where to read the code: the changes since <old-sha>, or the whole tree
# when there is none. Only for GitHub; prints nothing for anything else.
_wb_review_link() {
    case "$1" in
        github.com/*) ;;
        *) return 0 ;;
    esac
    if [[ -n "$2" ]]; then
        printf 'https://%s/compare/%s...%s\n' "$1" "$2" "$3"
    else
        printf 'https://%s/tree/%s\n' "$1" "$3"
    fi
}

# _wb_ask_yes <question>
# Default no. The caller has already checked there is a terminal.
_wb_ask_yes() {
    local answer=""
    printf '%s [y/N]: ' "$1" >/dev/tty
    IFS= read -r answer </dev/tty || answer=""
    case "${answer}" in
        y|Y|yes|YES) return 0 ;;
    esac
    return 1
}

# workbench_accept_new_module <name> [<snapshot-dir>]
# Exit 0 when nobody has to be asked, or the answer is yes. 'wb add' marks a
# module ACCEPT_PENDING before it registers it; only a yes here clears that,
# so an add that was interrupted or couldn't fetch is asked about next time.
workbench_accept_new_module() {
    local name="$1"
    [[ "$(workbench_module_conf_get "${name}" ACCEPT_PENDING "")" == "true" ]] || return 0
    # The administrator trusting it since counts as the yes (D183).
    [[ "$(workbench_module_origin "${name}")" == "third-party" ]] || return 0
    if ! _wb_have_tty; then
        log_warn "${name}: it isn't a workbench module, nobody has said yes to it yet, and there's no terminal to ask on. Run 'wb update ${name}' from a terminal."
        return 1
    fi
    workbench_review_new_module "$@" || return 1
    workbench_module_conf_set "${name}" ACCEPT_PENDING ""
}

# workbench_review_new_module <name> [<snapshot-dir>]
# The one screen shown before a module that isn't official is added. Reads
# the staged snapshot; nothing has been deployed or sourced yet.
workbench_review_new_module() {
    local name="$1" repo dir sha link declares findings
    repo="$(workbench_module_repo "${name}")" || repo="$(workbench_module_conf_get "${name}" REPO_URL "")"
    dir="${2:-$(workbench_module_current_dir "${name}")}"
    sha="$(builtin cd -P "${dir}" && basename "$(pwd)")"
    declares="$(workbench_module_declares "${dir}")"
    # The author's own pattern-scan:ignore comments don't count here (D185).
    findings="$(workbench_scan_patterns "${dir}" false | workbench_scan_group)"
    link="$(_wb_review_link "${repo}" "" "${sha##*-}")"
    {
        printf '\n%s is not a workbench module. It comes from %s,\n' "${name}" "${repo}"
        printf 'and nobody on the workbench project has reviewed it.\n'
        case "${declares}" in
            *'shell|'*) printf 'If you add it, its code runs as you in every new shell.\n' ;;
        esac
        if [[ -n "${declares}" ]]; then
            printf '\n  It adds:\n'
            printf '%s\n' "${declares}" | workbench_module_print_declares
        fi
        if [[ -n "${findings}" ]]; then
            printf '\n  Shell code worth reading before you use it:\n%s\n' "${findings}"
        fi
        [[ -n "${link}" ]] && printf '\n  Read it first: %s\n' "${link}"
        printf "\n  It won't update by itself: 'wb update %s' updates it.\n\n" "${name}"
    } >/dev/tty
    _wb_ask_yes "Add ${name}?"
}

# workbench_review_update <name> <old-snapshot> <new-snapshot> <old-sha> <new-sha> <label> [<new-findings>]
# Asked by the sync engine before it switches a third-party module to a new
# version, and only when that version declares something the old one didn't,
# or has a kind of shell-pattern finding the old one didn't (<new-findings>,
# grouped by workbench_scan_group).
# An ordinary update prints one line and asks nothing.
workbench_review_update() {
    local name="$1" old_dir="$2" new_dir="$3" old_sha="$4" new_sha="$5" label="$6" found="${7:-}" added link
    link="$(_wb_review_link "$(workbench_module_repo "${name}")" "${old_sha}" "${new_sha}")"
    added="$(workbench_module_declares_new "${old_dir}" "${new_dir}")"
    if [[ -z "${added}" && -z "${found}" ]]; then
        log_info "${name}: ${label} is from a third party${link:+; changes: ${link}}"
        return 0
    fi
    if ! _wb_have_tty; then
        if [[ -n "${found}" ]]; then
            log_warn "${name}: ${label} contains shell code worth reading before you use it:"
            printf '%s\n' "${found}" >&2
        fi
        log_warn "${name}: ${label} adds things the current version doesn't have, and there's no terminal to ask on. Staying on ${old_sha:0:7}; run 'wb update ${name}' from a terminal."
        return 1
    fi
    {
        printf '\n%s %s\n' "${name}" "${label}"
        if [[ -n "${added}" ]]; then
            printf '\n  It adds:\n'
            printf '%s\n' "${added}" | workbench_module_print_declares
        fi
        if [[ -n "${found}" ]]; then
            printf '\n  New shell code worth reading:\n%s\n' "${found}"
        fi
        [[ -n "${link}" ]] && printf '\n  Changes: %s\n' "${link}"
        printf '\n'
    } >/dev/tty
    _wb_ask_yes "Update ${name}?" && return 0
    log_info "${name}: staying on ${old_sha:0:7}"
    return 1
}

# workbench_cmd_trust [<name> [--yes] | --revoke <name>]
workbench_cmd_trust() {
    local name="" revoke="false" yes="false" a repo origin refusal note
    for a in "$@"; do
        case "${a}" in
            --revoke) revoke="true" ;;
            --yes|-y) yes="true" ;;
            -*) log_error "wb trust: unknown flag '${a}'"; return 2 ;;
            *)
                if [[ -n "${name}" ]]; then
                    log_error "wb trust: one module at a time"
                    return 2
                fi
                name="${a}"
                ;;
        esac
    done

    if [[ -z "${name}" ]]; then
        if [[ "${revoke}" == "true" ]]; then
            log_error "wb trust: usage: wb trust --revoke <name>"
            return 2
        fi
        printf '%-20s %-12s %s\n' "MODULE" "ORIGIN" "REPOSITORY"
        while IFS= read -r name; do
            [[ -z "${name}" ]] && continue
            repo="$(workbench_module_repo "${name}")" || repo="$(workbench_module_conf_get "${name}" REPO_URL -)"
            note=""
            workbench_policy_trusts_repo "${repo}" && note="  (by $(workbench_policy_file))"
            printf '%-20s %-12s %s%s\n' "${name}" "$(workbench_module_origin "${name}")" "${repo}" "${note}"
        done < <(workbench_list_registered_modules)
        return 0
    fi

    if ! workbench_is_registered "${name}"; then
        log_error "wb trust: '${name}' is not registered — add it first ('wb add ${name} <url>')"
        return 1
    fi
    origin="$(workbench_module_origin "${name}")"

    if [[ "${revoke}" == "true" ]]; then
        if [[ "${origin}" != "trusted" ]]; then
            log_info "wb trust: '${name}' is ${origin} — nothing to revoke"
            return 0
        fi
        workbench_module_conf_set "${name}" TRUSTED_REPO ""
        if workbench_policy_trusts_repo "$(workbench_module_repo "${name}")"; then
            log_info "wb trust: $(workbench_policy_file) trusts '${name}' for everyone on this machine, so it still updates itself. 'wb sync disable ${name}' stops that for you."
            return 0
        fi
        log_info "wb trust: '${name}' is no longer trusted. It keeps working on its current version, and updates only when you run 'wb update ${name}'."
        return 0
    fi

    case "${origin}" in
        official) log_info "wb trust: '${name}' is an official workbench module — nothing to do"; return 0 ;;
        trusted)
            if workbench_policy_trusts_repo "$(workbench_module_repo "${name}")"; then
                log_info "wb trust: $(workbench_policy_file) already trusts '${name}' — no-op"
            else
                log_info "wb trust: '${name}' is already trusted — no-op"
            fi
            return 0
            ;;
    esac
    if ! repo="$(workbench_module_repo "${name}")"; then
        log_error "wb trust: can't tell which repository '${name}' comes from ($(workbench_module_conf_get "${name}" REPO_URL "no url on record")) — not trusting it"
        return 1
    fi
    # Trust never widens what the administrator allows.
    refusal="$(workbench_policy_problem)"
    if [[ -n "${refusal}" ]]; then
        log_error "wb trust: $(workbench_policy_file) can't be used: ${refusal}. Nothing was changed."
        return 1
    fi
    if refusal="$(workbench_module_refusal "${name}" "$(workbench_module_conf_get "${name}" RESOLVED_SHA "")")"; then
        log_error "wb trust: ${repo} isn't allowed on this machine: ${refusal}. Nothing was changed."
        return 1
    elif refusal="$(workbench_module_report_refusal "${name}")"; then
        log_warn "wb trust: $(workbench_policy_file) would refuse ${repo}: ${refusal}. It is in report mode, so this goes ahead."
    fi
    if [[ "${yes}" != "true" ]]; then
        if ! _wb_have_tty; then
            log_error "wb trust: needs a terminal to confirm — or re-run with --yes"
            return 1
        fi
        {
            printf '\nTrusting %s means new versions from %s install themselves,\n' "${name}" "${repo}"
            printf 'with the scheduled sync and with a plain "wb update", and run in your shell unreviewed.\n'
            printf 'Do this for repositories you control, or whose owner you would give your login to.\n\n'
        } >/dev/tty
        if ! _wb_ask_yes "Trust ${repo}?"; then
            log_info "wb trust: nothing changed"
            return 0
        fi
    fi
    workbench_module_conf_set "${name}" TRUSTED_REPO "${repo}"
    # Trusting is a yes to the module itself.
    workbench_module_conf_set "${name}" ACCEPT_PENDING ""
    log_info "wb trust: '${name}' (${repo}) is trusted — 'wb trust --revoke ${name}' undoes it"
    workbench_is_sync_enabled "${name}" \
        || log_info "wb trust: its sync is off, so it still won't update by itself — 'wb sync enable ${name}' turns that on"
}

# workbench_update_notice_path <name>
workbench_update_notice_path() { printf '%s/update.available\n' "$(workbench_module_dir "$1")"; }

# workbench_check_named_updates <prefetch: true|false>
# For every registered module that follows releases but doesn't update itself
# (third-party, or its sync is off): is there a newer one? Records the answer
# in the module's update.available, which 'wb status' and the loader read.
# With <prefetch>, also downloads and checks the new version without using
# it, so 'wb update <name>' has nothing left to wait for (D185). And, for a
# module in use before these checks existed, scans the version in use once.
workbench_check_named_updates() {
    local prefetch="${1:-false}" name resolved label sha notice held
    while IFS= read -r name; do
        [[ -z "${name}" || "${name}" == "core" ]] && continue
        workbench_scan_deployed "${name}" "${prefetch}"
        case "$(workbench_module_conf_get "${name}" TRACK_MODE latest)" in
            latest|rc) ;;
            *) continue ;;
        esac
        workbench_module_updates_itself "${name}" && continue
        resolved="$(workbench_resolve_module "${name}")" || continue
        [[ -n "${resolved}" ]] || continue
        label="${resolved%%|*}"
        sha="${resolved#*|}"
        notice="$(workbench_update_notice_path "${name}")"
        if [[ "${sha}" == "$(workbench_module_conf_get "${name}" RESOLVED_SHA "")" ]]; then
            rm -f "${notice}"
            continue
        fi
        # A version already refused isn't an update to offer. One newer than
        # the refused one is, and makes the old refusal history. The timer
        # asks again anyway: a refusal that rested on a scanner that wasn't
        # there, or a rule that changed, can come out differently.
        held="$(workbench_module_conf_get "${name}" HELD_VERSION "")"
        if [[ "${held}" == *"|${sha}|"* && "${prefetch}" != "true" ]]; then
            rm -f "${notice}"
            continue
        fi
        [[ "${held}" == *"|${sha}|"* ]] || _wb_engine_clear_hold "${name}"
        if [[ "${prefetch}" == "true" ]]; then
            # Already downloaded and checked on an earlier run: nothing to do.
            if [[ -s "${notice}" && "$(workbench_snapshot_prefetched "${name}")" == *"-${sha:0:7}" ]] \
                && [[ "${held}" != *"|${sha}|"* ]]; then
                continue
            fi
            if ! workbench_sync_module "${name}" prefetch "${resolved}"; then
                # Refused, or not fetched: the log says which. Offer nothing.
                rm -f "${notice}"
                continue
            fi
            # Refused on an earlier run and fine now: it is no longer held.
            _wb_engine_clear_hold "${name}"
        fi
        printf '%s|%s\n' "${label}" "${sha}" > "${notice}"
    done < <(workbench_list_registered_modules)
}

# workbench_module_is_paused <name>
# True for a module the user left on automatic updates that no longer gets
# them, because it is third-party and not trusted.
workbench_module_is_paused() {
    workbench_is_sync_enabled "$1" && ! workbench_module_updates_itself "$1"
}

# workbench_paused_notice_path
workbench_paused_notice_path() { printf '%s/workbench/paused.notice\n' "${XDG_DATA_HOME:-${HOME}/.local/share}"; }

# workbench_note_paused_modules
# For machines that had third-party modules before D182: leaves their names
# for the next interactive shell to announce, once per module. A module added
# since then was announced by 'wb add' itself, which sets the same key.
workbench_note_paused_modules() {
    local name names=""
    while IFS= read -r name; do
        [[ -z "${name}" || -n "$(workbench_module_conf_get "${name}" PAUSE_NOTED "")" ]] && continue
        workbench_module_is_paused "${name}" || continue
        names="${names} ${name}"
        workbench_module_conf_set "${name}" PAUSE_NOTED "true"
    done < <(workbench_list_registered_modules)
    [[ -n "${names}" ]] || return 0
    printf '%s\n' "${names# }" >> "$(workbench_paused_notice_path)"
}

# workbench_print_update_notices
# One line per waiting update.
workbench_print_update_notices() {
    local name notice label
    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        notice="$(workbench_update_notice_path "${name}")"
        [[ -s "${notice}" ]] || continue
        IFS='|' read -r label _ < "${notice}"
        printf "%s %s is available (you have %s) — 'wb update %s'\n" \
            "${name}" "${label}" "$(workbench_module_conf_get "${name}" TRACK_REF "nothing yet")" "${name}"
    done < <(workbench_list_registered_modules)
}
