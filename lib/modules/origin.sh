#!/usr/bin/env bash
# lib/modules/origin.sh — where a module comes from, and what that allows
# (D181).
#
# Every registered module has one origin:
#   official     its repository is core's own or one core ships in
#                lib/modules/modules.list
#   trusted      any other repository the user has named with 'wb trust',
#                or that /etc/workbench/policy.conf trusts (D183)
#   third-party  everything else
#
# Origin is worked out from the repository url each time it is asked for and
# never stored, so changing a module's url can't leave an old answer behind.
# A user's own catalog/modules.list is not consulted: it can add names, but it
# can't make a repository official.

_wb_origin_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# Origin depends on the administrator's trust rules (D183), so whatever
# loads this file gets them too.
# shellcheck source=lib/modules/policy.sh
command -v workbench_policy_trusts_repo &>/dev/null || source "${_wb_origin_lib_dir}/policy.sh"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/origin.sh" "0.4.0" || true

# workbench_repo_is_official <canonical-repo>
# One awk pass. It relies on every shipped url having the form
# https://github.com/<owner>/<repo>.git, which tests/check-immutable-release.sh
# holds modules.list to.
workbench_repo_is_official() {
    [[ -n "$1" ]] || return 1
    [[ "$1" == "github.com/gingergraham/workbench-core" ]] && return 0
    awk -F'|' -v want="$1" '
        /^#/ || NF < 2 { next }
        {
            repo = tolower($2)
            sub(/^https:\/\//, "", repo)
            sub(/\.git$/, "", repo)
            if (repo == want) { found = 1; exit }
        }
        END { exit !found }' "${_wb_origin_lib_dir}/modules.list"
}

# workbench_module_origin <name>
# Prints official, trusted or third-party.
workbench_module_origin() {
    local name="$1" repo
    # core is the code asking the question.
    if [[ "${name}" == "core" ]]; then
        printf 'official\n'
        return 0
    fi
    if ! repo="$(workbench_module_repo "${name}")"; then
        printf 'third-party\n'
        return 0
    fi
    if workbench_repo_is_official "${repo}"; then
        printf 'official\n'
    elif [[ "$(workbench_module_conf_get "${name}" TRUSTED_REPO "")" == "${repo}" ]] \
        || workbench_policy_trusts_repo "${repo}"; then
        printf 'trusted\n'
    else
        printf 'third-party\n'
    fi
}

# workbench_module_updates_itself <name>
# True when the timer and a bare 'wb update' may move this module: its sync
# is on, and someone vouches for its repository.
workbench_module_updates_itself() {
    workbench_is_sync_enabled "$1" || return 1
    [[ "$(workbench_module_origin "$1")" != "third-party" ]]
}

# workbench_module_declares <snapshot-dir>
# What this version of a module would put on the machine, one
# "<kind>|<detail>" line each, sorted. Empty for a module with no manifest.
workbench_module_declares() {
    local dir="$1" manifest line
    manifest="$(workbench_resolve_manifest_path "${dir}")"
    [[ -n "${manifest}" ]] || return 0
    {
        workbench_manifest_register_shell_entries "${manifest}" | awk -F'|' '$1 != "" { print "shell|" $1 }'
        workbench_manifest_register_installer_entries "${manifest}" | awk 'NF { print "installer|" $0 }'
        workbench_manifest_deploy_entries "${manifest}" | awk -F'|' '$2 != "" { print "file|" $2 }'
        workbench_manifest_layer_entries "${manifest}" | awk -F'|' '$1 != "" { print "config layer|" $1 }'
        workbench_manifest_service_entries "${manifest}" | awk -F'|' '$1 != "" { print "service|" $1 }'
        line="$(workbench_manifest_hook_post_deploy "${manifest}")"
        [[ -n "${line}" ]] && printf '%s\n' "${line}" | awk -F'|' '{ print "hook|" $3 }'
        line="$(workbench_manifest_scalar overrides_src "${manifest}")"
        [[ -n "${line}" ]] && printf 'settings|%s\n' "${line}"
    } | LC_ALL=C sort -u
}

# workbench_module_declares_new <old-snapshot-dir> <new-snapshot-dir>
# The lines the new version declares and the old one didn't. Shell files are
# left out: a module gaining one is ordinary, and it already runs shell code.
workbench_module_declares_new() {
    local old new line
    old="$(workbench_module_declares "$1")"
    new="$(workbench_module_declares "$2")"
    printf '%s\n' "${new}" | while IFS= read -r line; do
        case "${line}" in ''|'shell|'*) continue ;; esac
        printf '%s\n' "${old}" | grep -Fx -e "${line}" >/dev/null || printf '%s\n' "${line}"
    done
}

# workbench_module_print_declares
# Reads workbench_module_declares lines on stdin and prints them for a
# person, one row per kind: counts for shell and installer files, names for
# the rest.
workbench_module_print_declares() {
    awk -F'|' '
        { if (!($1 in count)) order[++kinds] = $1
          count[$1]++
          names[$1] = names[$1] (names[$1] == "" ? "" : ", ") $2 }
        END {
            for (i = 1; i <= kinds; i++) {
                k = order[i]
                if (k == "shell" || k == "installer")
                    printf "    %-13s %d file%s\n", k, count[k], (count[k] == 1 ? "" : "s")
                else
                    printf "    %-13s %s\n", k, names[k]
            }
        }'
}
