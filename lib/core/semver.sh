#!/usr/bin/env bash
# lib/core/semver.sh — pure-bash, bash-3.2-safe version comparison.
#
# Generalised from workbench-precursor's install.sh version_ge(), but
# deliberately NOT reusing its `sort -V` implementation — the build brief
# forbids introducing (or depending on) sort -V, python3, yq, or jq for any
# of this. Everything here is string/array manipulation and integer
# arithmetic only.
#
# Three independent uses:
#   1. Tag format filtering/comparison for TRACK_MODE=latest resolution
#      (docs/architecture.md §9.2) — only clean X.Y.Z tags, optionally
#      v-prefixed, participate.
#   2. core_api range satisfaction for manifest gating (docs/architecture.md §6) —
#      e.g. does CORE_API_VERSION=1 satisfy a module's declared
#      core_api: ">=1.0 <2.0"?
#   3. The release pipeline's own sanity check (docs/decisions-log.md D27) —
#      .github/scripts/release/lib.sh sources this file read-only, reusing
#      _wb_semver_cmp to assert a computed bump actually compares greater
#      than the version it's replacing, rather than duplicating comparison
#      logic in dev tooling.
#
# No [[ =~ ]] regex matching is used — zsh's extended-regex support for =~
# is not guaranteed to be loaded by default, unlike bash's. Tag-shape
# validation instead uses plain glob/case matching plus a per-segment
# digit-only check, which behaves identically in both shells.

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/core/semver.sh" "0.2.0" || true

# _wb_semver_is_clean_tag <tag>
# True iff <tag> is X.Y.Z, with an optional single leading 'v' — three
# numeric segments, no pre-release/build suffix. Anything else (two
# segments, "-rc1" suffix, non-numeric segment) is rejected. A rejected tag
# is not an error — it simply doesn't participate in `latest` resolution; it
# remains a perfectly valid explicit `tag:<name>` pin.
_wb_semver_is_clean_tag() {
    local tag="$1"
    # Optional single leading 'v' — vX.Y.Z and bare X.Y.Z both qualify
    # (docs/decisions-log.md D66, amending D6). _wb_semver_cmp already
    # strips 'v' from both operands, so the two forms sort correctly
    # against each other with no further change needed here.
    local rest="${tag#v}"
    local -a parts
    IFS='.' read -r -a parts <<< "${rest}"
    [[ "${#parts[@]}" -eq 3 ]] || return 1
    local p
    for p in "${parts[@]}"; do
        [[ -n "${p}" ]] || return 1
        case "${p}" in
            *[!0-9]*) return 1 ;;
        esac
    done
    return 0
}

# _wb_semver_cmp <a> <b>
# Prints -1, 0, or 1 (a<b, a==b, a>b) to stdout. Handles a leading 'v' on
# either side and differing segment counts (missing trailing segments treat
# as 0) — so "1" compares equal to "1.0" and "1.0.0", which is what lets this
# same primitive serve both the 3-segment tag comparator and the 2-segment
# core_api range check.
_wb_semver_cmp() {
    local a="${1#v}" b="${2#v}"
    local -a A B
    IFS='.' read -r -a A <<< "${a}"
    IFS='.' read -r -a B <<< "${b}"
    local n="${#A[@]}"
    [[ "${#B[@]}" -gt "${n}" ]] && n="${#B[@]}"
    local i=0 ai bi
    while [[ "${i}" -lt "${n}" ]]; do
        ai="${A[${i}]:-0}"
        bi="${B[${i}]:-0}"
        # Strip any non-digit noise defensively; both call sites only ever
        # pass segments already validated as numeric, but a bad input here
        # should compare as 0 rather than blow up the arithmetic below.
        case "${ai}" in *[!0-9]*) ai=0 ;; esac
        case "${bi}" in *[!0-9]*) bi=0 ;; esac
        ai=$((10#${ai:-0}))
        bi=$((10#${bi:-0}))
        if [[ "${ai}" -lt "${bi}" ]]; then
            echo -1
            return 0
        elif [[ "${ai}" -gt "${bi}" ]]; then
            echo 1
            return 0
        fi
        i=$((i + 1))
    done
    echo 0
}

# _wb_semver_is_rc_tag <tag>
# True iff <tag> is a clean version followed by "-rc.<number>".
_wb_semver_is_rc_tag() {
    local base="${1%-rc.*}" number="${1##*-rc.}"
    [[ "${base}" != "$1" ]] || return 1
    case "${number}" in ''|*[!0-9]*) return 1 ;; esac
    _wb_semver_is_clean_tag "${base}"
}

# _wb_semver_in_channel <tag> <channel>
# latest takes clean versions only; rc takes those and release candidates.
_wb_semver_in_channel() {
    _wb_semver_is_clean_tag "$1" && return 0
    [[ "$2" == "rc" ]] && _wb_semver_is_rc_tag "$1"
}

# _wb_semver_cmp_release <a> <b>
# _wb_semver_cmp for tags that may be release candidates. A release beats
# its own candidates (v1.2.0 > v1.2.0-rc.9), and candidates compare by number
# (rc.10 > rc.9).
_wb_semver_cmp_release() {
    local a="$1" b="$2" cmp ra="" rb=""
    cmp="$(_wb_semver_cmp "${a%%-*}" "${b%%-*}")"
    if [[ "${cmp}" != "0" ]]; then
        printf '%s\n' "${cmp}"
        return 0
    fi
    [[ "${a}" == *-rc.* ]] && ra="${a##*-rc.}"
    [[ "${b}" == *-rc.* ]] && rb="${b##*-rc.}"
    if [[ -z "${ra}" && -z "${rb}" ]]; then echo 0
    elif [[ -z "${ra}" ]]; then echo 1
    elif [[ -z "${rb}" ]]; then echo -1
    else _wb_semver_cmp "${ra}" "${rb}"
    fi
}

# _wb_semver_highest
# Reads candidate tags one per line from stdin, filters to clean vX.Y.Z tags
# only (_wb_semver_is_clean_tag), and prints the highest. Prints nothing
# (empty output, exit 0) if no candidate tag was clean.
_wb_semver_highest() {
    local tag best="" cmp
    while IFS= read -r tag; do
        [[ -z "${tag}" ]] && continue
        _wb_semver_is_clean_tag "${tag}" || continue
        if [[ -z "${best}" ]]; then
            best="${tag}"
        else
            cmp="$(_wb_semver_cmp "${tag}" "${best}")"
            [[ "${cmp}" == "1" ]] && best="${tag}"
        fi
    done
    printf '%s\n' "${best}"
}

# _wb_version_satisfies <version> <range>
# <range> is a space-separated list of clauses, each "<op><number>" with op
# one of >= <= > < = ==, e.g. ">=1.0 <2.0". Every clause must hold for the
# range to be satisfied (AND semantics — sufficient for the core_api use
# case; no OR/union ranges are needed anywhere in this contract).
_wb_version_satisfies() {
    local version="$1" range="$2"
    local clause op num cmp
    for clause in ${range}; do
        case "${clause}" in
            '>='*) op='>='; num="${clause#>=}" ;;
            '<='*) op='<='; num="${clause#<=}" ;;
            '>'*)  op='>';  num="${clause#>}"  ;;
            '<'*)  op='<';  num="${clause#<}"  ;;
            '=='*) op='=='; num="${clause#==}" ;;
            '='*)  op='='; num="${clause#=}"   ;;
            *)
                log_warn "_wb_version_satisfies: unrecognised clause '${clause}' in range '${range}'"
                return 1
                ;;
        esac
        cmp="$(_wb_semver_cmp "${version}" "${num}")"
        case "${op}" in
            '>=') [[ "${cmp}" == "0" || "${cmp}" == "1" ]]  || return 1 ;;
            '<=') [[ "${cmp}" == "0" || "${cmp}" == "-1" ]] || return 1 ;;
            '>')  [[ "${cmp}" == "1" ]]  || return 1 ;;
            '<')  [[ "${cmp}" == "-1" ]] || return 1 ;;
            '='|'==') [[ "${cmp}" == "0" ]] || return 1 ;;
        esac
    done
    return 0
}
