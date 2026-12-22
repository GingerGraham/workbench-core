#!/usr/bin/env bash
# lib/modules/policy.sh — which repositories this machine may run modules
# from, and which it trusts (D183). Two sources:
#
#   /etc/workbench/policy.conf   an administrator's allow, deny and trust
#                                rules, or 'report' to only say what they
#                                would do
#   lib/modules/blocked.list     versions the workbench project has withdrawn
#
# Rules in policy.conf, one per line:
#   allow official | allow <repo> | deny <repo> | trust <repo> | report
#
# This is policy for people who use workbench as intended, not a sandbox: a
# user owns their own workbench install and can source any file by hand.
# Sourced by lib/loader.sh under bash and zsh, so nothing here relies on word
# splitting, 0-based arrays or =~.

_wb_policy_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/policy.sh" "0.2.0" || true

# Fixed on purpose: no environment variable moves it.
workbench_policy_file() { printf '/etc/workbench/policy.conf\n'; }
workbench_blocked_file() { printf '%s/blocked.list\n' "${_wb_policy_lib_dir}"; }

# _wb_policy_root_owned <path>
# True when <path> belongs to root and nobody else can write to it.
_wb_policy_root_owned() {
    [[ -n "$(find -L "$1" -maxdepth 0 -uid 0 ! -perm -0020 ! -perm -0002 2>/dev/null)" ]]
}

# workbench_policy_problem [<file>]
# Prints why the policy file can't be used, or nothing when it is absent or
# fine. A file that exists and can't be used must never read as "no policy".
# Ownership is checked only for the real file: 'wb policy check --file' reads
# a copy that isn't installed yet.
workbench_policy_problem() {
    local file="${1:-$(workbench_policy_file)}"
    [[ -e "${file}" || -L "${file}" ]] || return 0
    if [[ ! -f "${file}" || ! -r "${file}" ]]; then
        printf 'it is not a readable file\n'
    elif [[ "${file}" == "$(workbench_policy_file)" ]] \
        && { ! _wb_policy_root_owned "${file}" || ! _wb_policy_root_owned "$(dirname "${file}")"; }; then
        printf 'it and its directory must belong to root and be writable only by root\n'
    else
        awk '
            { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
            $0 == "" || /^#/ { next }
            $1 == "report" && NF == 1 { next }
            $1 == "allow" && $2 == "official" && NF == 2 { next }
            ($1 == "allow" || $1 == "deny" || $1 == "trust") && NF == 2 && $2 ~ /^[A-Za-z0-9.:-]+(\/[A-Za-z0-9._~-]+)*(\/\*)?$/ && $2 ~ /\// { next }
            { printf "line %d is not a rule: %s\n", NR, $0; exit }' "${file}"
    fi
}

# workbench_policy_report_only [<file>]
# True when the file has a 'report' line: it refuses and trusts nothing, and
# workbench only says what it would do. Doesn't check the file is usable.
workbench_policy_report_only() {
    local file="${1:-$(workbench_policy_file)}"
    [[ -f "${file}" ]] || return 1
    awk '{ sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") } $0 == "report" { found = 1; exit } END { exit !found }' "${file}"
}

# _wb_policy_match_awk
# The awk function both readers use: does a rule match the repository in the
# awk variable 'repo'? GitHub paths ignore case; other hosts' paths don't.
_wb_policy_match_awk() {
    printf '%s\n' '
        function matches(rule,    slash, host, path, name) {
            slash = index(rule, "/")
            host = tolower(substr(rule, 1, slash - 1))
            path = substr(rule, slash + 1)
            if (host == "github.com") path = tolower(path)
            sub(/\.git$/, "", path)
            rule = host "/" path
            # A .git at the end never matters, in the rule or in the name of
            # the repository (a local folder keeps it).
            name = repo
            sub(/\.git$/, "", name)
            if (rule ~ /\/\*$/) return index(name, substr(rule, 1, length(rule) - 1)) == 1
            return name == rule
        }'
}

# workbench_policy_refuses <canonical-repo> <is-official: true|false> [<file>]
# Exit 0 and prints the reason when the rules refuse this repository, whether
# or not the file is in report mode. Deny beats allow. With no allow line,
# everything not denied is allowed; with one or more, only what they name.
# Trust lines play no part. Call workbench_policy_problem first.
workbench_policy_refuses() {
    local repo="$1" official="$2" file="${3:-$(workbench_policy_file)}"
    [[ -f "${file}" ]] || return 1
    awk -v repo="${repo}" -v official="${official}" "$(_wb_policy_match_awk)"'
        { sub(/\r$/, "") }
        $1 == "deny" && repo != "" && matches($2) { denied = $2 }
        $1 == "allow" {
            allow_rules = 1
            if ($2 == "official") { if (official == "true") allowed = 1 }
            else if (repo != "" && matches($2)) allowed = 1
        }
        END {
            if (denied != "") { print "denied by the rule \"deny " denied "\""; exit 0 }
            if (allow_rules && !allowed) { print "not on the allow list"; exit 0 }
            exit 1
        }' "${file}"
}

# workbench_policy_trust_rule <canonical-repo> [<file>]
# Exit 0 and prints the first 'trust' rule that matches. Says nothing about
# whether the repository is allowed: see workbench_policy_trusts_repo.
workbench_policy_trust_rule() {
    local repo="$1" file="${2:-$(workbench_policy_file)}"
    [[ -n "${repo}" && -f "${file}" ]] || return 1
    awk -v repo="${repo}" "$(_wb_policy_match_awk)"'
        { sub(/\r$/, "") }
        $1 == "trust" && matches($2) { print $2; found = 1; exit }
        END { exit !found }' "${file}"
}

# workbench_policy_trusts_repo <canonical-repo>
# True when the administrator trusts this repository for every user: the
# file is usable and not in report mode, a trust line matches, and the
# allow and deny rules don't refuse it. Trust never widens what is allowed.
workbench_policy_trusts_repo() {
    local repo="$1" official="false"
    [[ -n "${repo}" && -f "$(workbench_policy_file)" ]] || return 1
    [[ -z "$(workbench_policy_problem)" ]] || return 1
    workbench_policy_report_only && return 1
    workbench_policy_trust_rule "${repo}" >/dev/null || return 1
    workbench_repo_is_official "${repo}" && official="true"
    ! workbench_policy_refuses "${repo}" "${official}" >/dev/null
}

# workbench_module_policy_verdict <name>
# What the allow and deny rules say about a registered module, whether or not
# the file is in report mode: prints the reason and exits 0 when they refuse
# it. For report mode's "would" messages and 'wb policy check'.
workbench_module_policy_verdict() {
    local name="$1" repo official="false"
    [[ "${name}" == "core" ]] && return 1
    repo="$(workbench_module_repo "${name}")" || repo=""
    workbench_repo_is_official "${repo}" && official="true"
    workbench_policy_refuses "${repo}" "${official}"
}

# workbench_module_report_refusal <name>
# In report mode, prints why the rules would refuse <name> and exits 0.
# Exit 1 when the file isn't in report mode or wouldn't refuse it.
workbench_module_report_refusal() {
    workbench_policy_report_only || return 1
    [[ -z "$(workbench_policy_problem)" ]] || return 1
    workbench_module_policy_verdict "$1"
}

# workbench_blocked_reason <canonical-repo> <sha>
# Exit 0 and prints the reason when this version is on the blocked list.
# Rows are <repo>|<full sha, or *>|<reason>.
workbench_blocked_reason() {
    local repo="$1" sha="$2" file
    file="$(workbench_blocked_file)"
    [[ -n "${repo}" && -f "${file}" ]] || return 1
    awk -F'|' -v repo="${repo}" -v sha="${sha}" '
        /^#/ || NF < 3 { next }
        $1 == repo && ($2 == "*" || (sha != "" && length(sha) >= 7 && index($2, sha) == 1)) { print "withdrawn: " $3; found = 1; exit }
        END { exit !found }' "${file}"
}

# workbench_module_refusal <name> <sha>
# The one question the engine, 'wb trust' and the loader ask. Exit 0 and
# prints why <name> at <sha> may not be used on this machine. In report mode
# the allow and deny rules refuse nothing; withdrawn versions still do.
# core is never refused by policy: nothing could then apply the policy.
workbench_module_refusal() {
    local name="$1" sha="$2" repo
    [[ "${name}" == "core" ]] && return 1
    if ! workbench_policy_report_only; then
        workbench_module_policy_verdict "${name}" && return 0
    fi
    repo="$(workbench_module_repo "${name}")" || repo=""
    workbench_blocked_reason "${repo}" "${sha}"
}

# workbench_module_block_line <name>
# For 'wb status': why a registered module is blocked on this machine and
# what the user can do about it. Exit 1, printing nothing, when it isn't.
workbench_module_block_line() {
    local name="$1" why
    why="$(workbench_module_refusal "${name}" "$(workbench_module_conf_get "${name}" RESOLVED_SHA "")")" || return 1
    case "${why}" in
        "withdrawn: "*)
            case "$(workbench_module_conf_get "${name}" TRACK_MODE latest)" in
                latest|rc|branch:*) printf "%s. 'wb update %s' moves to a newer version, 'wb revert %s' to an older one\n" "${why}" "${name}" "${name}" ;;
                *) printf "%s. 'wb track %s --latest' moves to the current version\n" "${why}" "${name}" ;;
            esac
            ;;
        # No path here: 'wb status' is read by anyone on the machine, and the
        # message needn't say where the rules live (D186).
        *) printf "%s. 'wb remove %s' takes the module off your list\n" "${why}" "${name}" ;;
    esac
}
