#!/usr/bin/env bash
# lib/modules/policy-check.sh — 'wb policy check' (D183): what the
# administrator's policy file allows, refuses and trusts, for this user's
# modules and for any repository named. Reads only; changes nothing.

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/policy-check.sh" "0.2.0" || true

# _wb_policy_verdict <canonical-repo> <sha> <file> <name>
# One verdict, in words: allowed / allowed, trusted by the policy /
# refused: <reason>. In report mode refusals read "would be refused".
_wb_policy_verdict() {
    local repo="$1" sha="$2" file="$3" name="$4" official="false" why rule refused="refused"
    if [[ "${name}" == "core" ]]; then
        printf 'allowed (core always is)\n'
        return 0
    fi
    if [[ -z "${repo}" ]]; then
        printf "refused on any allow list: can't tell which repository it comes from\n"
        return 0
    fi
    workbench_policy_report_only "${file}" && refused="would be refused (report mode)"
    workbench_repo_is_official "${repo}" && official="true"
    if why="$(workbench_policy_refuses "${repo}" "${official}" "${file}")"; then
        printf '%s: %s\n' "${refused}" "${why}"
    elif why="$(workbench_blocked_reason "${repo}" "${sha}")"; then
        printf 'refused: %s\n' "${why}"
    elif rule="$(workbench_policy_trust_rule "${repo}" "${file}")"; then
        if workbench_policy_report_only "${file}"; then
            printf 'allowed; would be trusted by "trust %s" (report mode)\n' "${rule}"
        else
            printf 'allowed, trusted by "trust %s"\n' "${rule}"
        fi
    elif [[ "${official}" == "true" ]]; then
        printf 'allowed (official)\n'
    else
        printf 'allowed\n'
    fi
}

# _wb_policy_trust_warnings <file>
# A trust rule that the allow and deny rules refuse trusts nothing. Says so
# for each one, judged on a name under the rule that no other rule names.
_wb_policy_trust_warnings() {
    local file="$1" rule sample
    while IFS= read -r rule; do
        [[ -z "${rule}" ]] && continue
        sample="${rule%/\*}"
        [[ "${sample}" != "${rule}" ]] && sample="${sample}/workbench-policy-check-sample"
        sample="$(printf '%s' "${sample}" | sed -E 's/\.git$//')"
        case "${sample}" in
            github.com/*|GitHub.com/*|GITHUB.COM/*) sample="$(printf '%s' "${sample}" | tr '[:upper:]' '[:lower:]')" ;;
            *) sample="$(printf '%s' "${sample%%/*}" | tr '[:upper:]' '[:lower:]')/${sample#*/}" ;;
        esac
        if workbench_policy_refuses "${sample}" "false" "${file}" >/dev/null \
            && ! awk -v prefix="${rule%\*}" '$1 == "allow" && index($2, prefix) == 1 { found = 1 } END { exit !found }' "${file}"; then
            printf '  Warning: "trust %s" names repositories the other rules refuse, so it trusts nothing. Allow them too.\n' "${rule}"
        fi
    done < <(awk '{ sub(/\r$/, "") } $1 == "trust" { print $2 }' "${file}")
}

# workbench_cmd_policy check [--file <path>] [<url>...]
workbench_cmd_policy() {
    local sub="${1:-check}" file="" installed="true" problem a url repo name sha allows denies trusts
    local -a urls=()
    [[ $# -gt 0 ]] && shift
    if [[ "${sub}" != "check" ]]; then
        log_error "wb policy: unknown sub-command '${sub}' — try 'wb policy check'"
        return 2
    fi
    while [[ $# -gt 0 ]]; do
        a="$1"
        case "${a}" in
            --file)
                if [[ -z "${2:-}" ]]; then
                    log_error "wb policy check: --file needs a path"
                    return 2
                fi
                file="$2"
                installed="false"
                shift
                ;;
            -*) log_error "wb policy check: unknown flag '${a}'"; return 2 ;;
            *) urls+=("${a}") ;;
        esac
        shift
    done
    [[ -n "${file}" ]] || file="$(workbench_policy_file)"

    if [[ "${installed}" == "true" ]]; then
        printf 'Policy file: %s\n' "${file}"
    else
        printf 'Policy file: %s, checked as if it were %s\n' "${file}" "$(workbench_policy_file)"
        if [[ ! -e "${file}" ]]; then
            log_error "wb policy check: ${file} doesn't exist"
            return 1
        fi
    fi

    problem="$(workbench_policy_problem "${file}")"
    if [[ ! -e "${file}" && ! -L "${file}" ]]; then
        printf '  Not present: every module is allowed, and none is trusted for everyone.\n'
    elif [[ -n "${problem}" ]]; then
        printf "  Can't be used: %s.\n" "${problem}"
        if [[ "${installed}" == "true" ]]; then
            printf '  Until it is fixed, nobody on this machine can add, update or trust a module.\n'
            printf '  Modules already installed keep loading.\n'
        else
            printf '  Installed like this, it would stop anyone on this machine adding, updating\n'
            printf '  or trusting a module.\n'
        fi
        return 1
    else
        allows="$(awk '$1 == "allow" { n++ } END { print n + 0 }' "${file}")"
        denies="$(awk '$1 == "deny" { n++ } END { print n + 0 }' "${file}")"
        trusts="$(awk '$1 == "trust" { n++ } END { print n + 0 }' "${file}")"
        if workbench_policy_report_only "${file}"; then
            printf '  Report mode: it refuses and trusts nothing. Workbench says what it would do.\n'
        elif [[ "${installed}" == "true" ]]; then
            printf '  In use.\n'
        else
            printf '  Usable.\n'
        fi
        printf '  Rules: %s allow, %s deny, %s trust.\n' "${allows}" "${denies}" "${trusts}"
        if [[ "${allows}" -gt 0 ]]; then
            printf '  Only what an allow line names is allowed.\n'
        else
            printf '  No allow lines: everything not denied is allowed.\n'
        fi
        _wb_policy_trust_warnings "${file}"
        if [[ "${installed}" == "false" ]]; then
            printf '  Once installed, it and %s must belong to root and be writable only by root.\n' \
                "$(dirname "$(workbench_policy_file)")"
        fi
    fi

    printf '\nYour modules:\n'
    {
        printf 'MODULE\tREPOSITORY\tVERDICT\n'
        while IFS= read -r name; do
            [[ -z "${name}" ]] && continue
            repo="$(workbench_module_repo "${name}")" || repo=""
            [[ "${name}" == "core" ]] && repo="github.com/gingergraham/workbench-core"
            sha="$(workbench_module_conf_get "${name}" RESOLVED_SHA "")"
            printf '%s\t%s\t%s\n' "${name}" "${repo:--}" "$(_wb_policy_verdict "${repo}" "${sha}" "${file}" "${name}")"
        done < <(workbench_list_registered_modules)
    } | workbench_table --indent 2

    if [[ "${#urls[@]}" -gt 0 ]]; then
        printf '\nRepositories you named:\n'
        {
            printf 'URL\tREPOSITORY\tVERDICT\n'
            for url in "${urls[@]}"; do
                if repo="$(workbench_canonical_repo "${url}")"; then
                    printf '%s\t%s\t%s\n' "${url}" "${repo}" "$(_wb_policy_verdict "${repo}" "" "${file}" "")"
                else
                    printf "%s\t-\tnot a repository url workbench can use\n" "${url}"
                fi
            done
        } | workbench_table --indent 2
    fi
    return 0
}
