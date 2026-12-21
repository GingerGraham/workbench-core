#!/usr/bin/env bash
# lib/modules/catalog.sh — known-modules catalog & bundles (docs/architecture.md
# §10). Ships the *structure* in Wave B, empty of real entries until Wave C
# — `wb add <name>`/`wb install --bundle` have somewhere to resolve against
# from day one, without any hardcoded profile branching in the engine
# itself (bundles are pure sugar over repeated `wb add` calls, principle 4).
#
# On-disk format matches the hot-path dependency constraint (build brief
# §10): plain pipe-delimited text, read with the same awk/grep technique
# used throughout lib/manifest/parse.sh — no new dependency introduced for
# this.
#
#   modules.list:  <name>|<url>|<private:true|false>
#   bundles.list:  <bundle-name>|<comma-separated module names>
#
# Both are host-overridable/extensible: a machine-local
# ${XDG_CONFIG_HOME}/workbench/catalog/{modules,bundles}.list, if present,
# is read INSTEAD of (not merged with) the shipped defaults below — the
# override is total per-file, matching the "small, host-overridable"
# framing in docs/architecture.md §10 without inventing a merge algorithm this
# task doesn't need yet.

_wb_catalog_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/catalog.sh" "0.1.4" || true

_wb_catalog_modules_file() {
    local override="${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/catalog/modules.list"
    [[ -f "${override}" ]] && { printf '%s\n' "${override}"; return 0; }
    printf '%s\n' "${_wb_catalog_lib_dir}/modules.list"
}

_wb_catalog_bundles_file() {
    local override="${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/catalog/bundles.list"
    [[ -f "${override}" ]] && { printf '%s\n' "${override}"; return 0; }
    printf '%s\n' "${_wb_catalog_lib_dir}/bundles.list"
}

# workbench_catalog_lookup <name>
# Prints "<url>|<private>" for a known module name, or nothing (exit 1).
workbench_catalog_lookup() {
    local name="$1" file n u p
    file="$(_wb_catalog_modules_file)"
    [[ -f "${file}" ]] || return 1
    while IFS='|' read -r n u p; do
        [[ -z "${n}" || "${n}" == \#* ]] && continue
        if [[ "${n}" == "${name}" ]]; then
            printf '%s|%s\n' "${u}" "${p:-false}"
            return 0
        fi
    done < "${file}"
    return 1
}

# workbench_catalog_bundle_modules <bundle-name>
# Prints the member module names, one per line, or nothing (exit 1) if the
# bundle isn't known.
workbench_catalog_bundle_modules() {
    local bundle="$1" file n members member member_lines
    file="$(_wb_catalog_bundles_file)"
    [[ -f "${file}" ]] || return 1
    while IFS='|' read -r n members; do
        [[ -z "${n}" || "${n}" == \#* ]] && continue
        if [[ "${n}" == "${bundle}" ]]; then
            # Split the list first, so `tr` has exited before anything is
            # written. Printing from inside a loop fed by a process
            # substitution wrote while that child could still be ending.
            member_lines="$(printf '%s\n' "${members}" | tr ',' '\n')"
            while IFS= read -r member; do
                [[ -z "${member}" ]] && continue
                if workbench_valid_module_name "${member}"; then
                    printf '%s\n' "${member}"
                else
                    log_warn "workbench_catalog_bundle_modules: bundle '${bundle}' lists '${member}', not a valid module name — skipping"
                fi
            done <<< "${member_lines}"
            return 0
        fi
    done < "${file}"
    return 1
}

# workbench_catalog_list_modules
# Prints every known-module name in the resolved catalog file (host
# override if present, else the shipped default — same resolution as
# workbench_catalog_lookup), one per line. Used by 'wb add <TAB>'
# completion (docs/decisions-log.md D54) — never hand-maintain a second
# copy of this list anywhere else.
workbench_catalog_list_modules() {
    local file n u p
    file="$(_wb_catalog_modules_file)"
    [[ -f "${file}" ]] || return 0
    while IFS='|' read -r n u p; do
        [[ -z "${n}" || "${n}" == \#* ]] && continue
        printf '%s\n' "${n}"
    done < "${file}"
}

# workbench_catalog_list_bundles
# Prints every named bundle in the resolved bundles file, one per line.
# Used by 'wb install --bundle <TAB>' completion (docs/decisions-log.md
# D54).
workbench_catalog_list_bundles() {
    local file n members
    file="$(_wb_catalog_bundles_file)"
    [[ -f "${file}" ]] || return 0
    while IFS='|' read -r n members; do
        [[ -z "${n}" || "${n}" == \#* ]] && continue
        printf '%s\n' "${n}"
    done < "${file}"
}

# workbench_catalog_shipped_url <name>
# The url core itself ships for <name>, or nothing (exit 1). Reads only
# core's own modules.list, never the user's override: this answers "is that
# name one of workbench's", which a local file must not be able to change.
workbench_catalog_shipped_url() {
    local name="$1" n u p
    if [[ "${name}" == "core" ]]; then
        printf 'https://github.com/GingerGraham/workbench-core.git\n'
        return 0
    fi
    while IFS='|' read -r n u p; do
        [[ -z "${n}" || "${n}" == \#* ]] && continue
        if [[ "${n}" == "${name}" ]]; then
            printf '%s\n' "${u}"
            return 0
        fi
    done < "${_wb_catalog_lib_dir}/modules.list"
    return 1
}
