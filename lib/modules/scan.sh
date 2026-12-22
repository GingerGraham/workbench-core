#!/usr/bin/env bash
# lib/modules/scan.sh — checks on a fetched snapshot before it goes live
# (D185). Only for modules that aren't official: those are scanned in CI.
#
# Two checks. Known-bad shell patterns, always, with grep. Malware signatures,
# only when a scanner is already installed. Neither proves code is safe: the
# pattern list is short and easy to write around, so messages say what was
# looked for and never call a module safe or clean.

_wb_scan_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/scan.sh" "0.2.1" || true

# The CI scanner's rules, shipped in core's own snapshot, plus rules that
# only make sense for code nobody here has reviewed.
_wb_scan_rule_files() {
    printf '%s\n' "${_wb_scan_lib_dir}/../../.github/actions/scan-patterns/dangerous-patterns.txt"
    printf '%s\n' "${_wb_scan_lib_dir}/third-party-patterns.txt"
}

# workbench_scan_patterns <dir> <honour-suppressions: true|false>
# Prints one "<file>:<line>|<description>" per match, sorted.
# Exit: 0 nothing matched, 1 something matched, 2 the check didn't run.
# A module can carry 'pattern-scan:ignore' comments; they count only when
# the caller says so, because the module's author wrote them.
workbench_scan_patterns() {
    local dir="$1" honour="$2" rules pattern description flags matches rc file line rest
    local found="" opts tab
    tab="$(printf '\t')"
    [[ -d "${dir}" ]] || return 2
    while IFS= read -r rules; do
        [[ -r "${rules}" ]] || return 2
        while IFS="${tab}" read -r pattern description flags || [[ -n "${pattern}" ]]; do
            case "${pattern}" in ''|'#'*) continue ;; esac
            opts="-rnIE"
            case "${flags}" in *i*) opts="-rnIEi" ;; esac
            matches="$(builtin cd -- "${dir}" && LC_ALL=C grep "${opts}" --exclude='*.md' --exclude-dir=.git --exclude-dir=.github -e "${pattern}" . 2>/dev/null)"
            rc=$?
            [[ "${rc}" -gt 1 ]] && return 2
            [[ -z "${matches}" ]] && continue
            while IFS=: read -r file line rest; do
                if [[ "${honour}" == "true" ]]; then
                    case "${rest}" in *'pattern-scan:ignore -- '?*) continue ;; esac
                fi
                found="${found}${file#./}:${line}|${description}
"
            done <<< "${matches}"
        done < "${rules}"
    done < <(_wb_scan_rule_files)
    [[ -z "${found}" ]] && return 0
    printf '%s' "${found}" | LC_ALL=C sort -u
    return 1
}

# workbench_scan_malware_tool
# Prints the scanner to use: clamdscan when its daemon answers (fast, the
# signatures are already loaded), else clamscan (loads them on every run,
# which can take most of a minute), else nothing (exit 1).
workbench_scan_malware_tool() {
    if command -v clamdscan &>/dev/null && clamdscan --ping 1 >/dev/null 2>&1; then
        printf 'clamdscan\n'
    elif command -v clamscan &>/dev/null; then
        printf 'clamscan\n'
    else
        return 1
    fi
}

# workbench_scan_malware <tool> <dir> [<low-priority: true|false>]
# Prints the scanner's own lines for infected files.
# Exit, following ClamAV: 0 none found, 1 found, 2 the scan didn't complete.
# clamdscan passes each file to the daemon as an open descriptor, and falls
# back to streaming the contents when that fails.
# Low priority is for the timer: clamscan loads its signatures on every run,
# which takes a lot of memory, so it runs under nice. Someone waiting on a
# command gets normal priority.
workbench_scan_malware() {
    local tool="$1" dir="$2" low="${3:-false}" out rc
    local -a runner=()
    if [[ "${low}" == "true" ]] && command -v nice &>/dev/null; then
        runner=(nice -n 19)
    fi
    case "${tool}" in
        clamdscan)
            out="$(${runner[@]+"${runner[@]}"} clamdscan --fdpass --multiscan --infected --no-summary "${dir}" 2>/dev/null)"
            rc=$?
            # A confined clamd (SELinux on Fedora, AppArmor on Ubuntu) may not
            # read files in the user's home even through a passed descriptor.
            # --stream has clamdscan read them and send the contents instead.
            if [[ "${rc}" -eq 2 ]]; then
                out="$(${runner[@]+"${runner[@]}"} clamdscan --stream --multiscan --infected --no-summary "${dir}" 2>/dev/null)"
                rc=$?
            fi
            ;;
        clamscan)
            out="$(${runner[@]+"${runner[@]}"} clamscan --recursive --infected --no-summary "${dir}" 2>/dev/null)"
            rc=$?
            ;;
        *)  return 2 ;;
    esac
    [[ -n "${out}" ]] && printf '%s\n' "${out}"
    [[ "${rc}" -le 1 ]] || return 2
    return "${rc}"
}

# workbench_scan_group [<earlier-findings>]
# Reads workbench_scan_patterns output on stdin and prints one line per kind
# of finding: how many places, and the first. With <earlier-findings>, kinds
# the earlier version already had are left out, so an update repeats nothing.
workbench_scan_group() {
    # The earlier findings span lines, and BSD awk (macOS) refuses a newline in
    # a -v assignment, so they go in through the environment.
    WB_SCAN_EARLIER="${1:-}" awk -F'|' '
        BEGIN {
            n = split(ENVIRON["WB_SCAN_EARLIER"], rows, "\n")
            for (i = 1; i <= n; i++) { split(rows[i], f, "|"); if (f[2] != "") known[f[2]] = 1 }
        }
        $2 == "" || ($2 in known) { next }
        !($2 in count) { order[++kinds] = $2; first[$2] = $1 }
        { count[$2]++ }
        END {
            for (i = 1; i <= kinds; i++) {
                k = order[i]
                if (count[k] == 1) printf "    %s (%s)\n", k, first[k]
                else               printf "    %s (%d places, first %s)\n", k, count[k], first[k]
            }
        }'
}

# workbench_scan_verdict_get <name> <sha> / workbench_scan_verdict_set <name> <sha> <0|1> <tool>
# The malware result for one version, so a version checked in the background
# isn't checked again when the user asks for it. A sha names fixed content.
# Only finished scans are recorded. get exits 2 when there's no record.
workbench_scan_verdict_get() {
    local file row
    file="$(workbench_module_dir "$1")/scan.verdicts"
    [[ -f "${file}" ]] || return 2
    row="$(grep -E "^$2\|" "${file}" 2>/dev/null | tail -n 1)"
    case "${row}" in
        "$2|0|"*) return 0 ;;
        "$2|1|"*) return 1 ;;
    esac
    return 2
}
workbench_scan_verdict_set() {
    printf '%s|%s|%s|%s\n' "$2" "$3" "$4" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        >> "$(workbench_module_dir "$1")/scan.verdicts"
}

# workbench_scan_deployed <name> <allow-slow: true|false>
# Checks the version already in use, once, for a module that was installed
# before these checks existed or before ClamAV was. A hit stops new shells
# loading it. It is done with LOAD_ENABLED, so 'wb load enable' is the way
# back for someone sure it is a false alarm; SCAN_BLOCKED records why.
workbench_scan_deployed() {
    local name="$1" allow_slow="$2" sha tool rc
    [[ "$(workbench_module_origin "${name}")" != "official" ]] || return 0
    sha="$(workbench_module_conf_get "${name}" RESOLVED_SHA "")"
    [[ -n "${sha}" ]] || return 0
    workbench_scan_verdict_get "${name}" "${sha}"
    [[ $? -eq 2 ]] || return 0
    tool="$(workbench_scan_malware_tool)" || return 0
    [[ "${tool}" == "clamscan" && "${allow_slow}" != "true" ]] && return 0
    # allow_slow is only true for the timer, which also wants low priority.
    workbench_scan_malware "${tool}" "$(workbench_module_current_dir "${name}")/" "${allow_slow}" >&2
    rc=$?
    [[ "${rc}" -eq 2 ]] && return 0
    workbench_scan_verdict_set "${name}" "${sha}" "${rc}" "${tool}"
    [[ "${rc}" -eq 1 ]] || return 0
    workbench_module_conf_set "${name}" LOAD_ENABLED "false"
    workbench_module_conf_set "${name}" SCAN_BLOCKED "${sha}"
    log_error "${name}: ${tool} found known malware in the version you have. New shells won't load it — 'wb status' says what to do."
    _wb_adoption_log_event "malware-blocked" "${name}" "${sha}" "${sha}" "$(workbench_module_conf_get "${name}" TRACK_REF "")" "scan"
}
