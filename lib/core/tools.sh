#!/usr/bin/env bash
# lib/core/tools.sh — the tool-updating framework's discovery/consumption
# half (docs/decisions-log.md D23, baseline-completion brief §Phase 3).
#
# `register.installers[].src` was declared, parsed, and validated from Wave
# B onward but nothing ever consumed it at runtime — this is that consumer.
# Rendering each module's installers.list (workbench_render_installers_list)
# lives in lib/sync/engine.sh, right alongside workbench_render_register_list,
# since it runs at exactly the same point in the sync/convergence cycle.
# This file owns turning the resulting per-module installers.list files into
# one aggregated, de-duplicated registry that `wb tools` consumes.
#
# Core has no idea how any individual tool is installed, checked, or
# updated — it only discovers and invokes install-* functions a module
# declares, exactly the way register.getters[]/get-functions already works
# (principle 4: core provides the mechanism, modules provide the content).

_wb_tools_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/core/tools.sh" "1.4.0" || true

# workbench_tools_collect
# Emits one line per discovered installer, across every registered
# module, AFTER de-duplication by friendly
# name: module|abs_path|function|friendly.
#
# Collisions (two modules declaring the same install-<name> function) are
# resolved by first-encountered-wins — modules are walked in the same
# module-name sort order workbench_list_loadable_modules already returns,
# so "first" here means "first alphabetically by module name," the same
# tie-break convention the loader's tier-sourcing already uses. Each
# collision is warned about exactly once.
#
# A friendly name matching a reserved wb-tools word (all, list, install,
# upgrade, status — docs/decisions-log.md D43) is excluded from discovery
# entirely, also with a one-time warning, before collision resolution
# even runs.
#
# Tracks what's already been seen as a newline-delimited "friendly|owner"
# string rather than a bash array — friendly names are restricted to
# [a-zA-Z0-9_-] by _extract_function_names' own pattern, so a plain grep
# match is safe, and this sidesteps the empty-array-under-`set -u` hazard
# documented in lib/core/version.sh for bash 3.2.
workbench_tools_collect() {
    local name instlist abs_path func friendly
    local seen="" already

    while IFS= read -r name; do
        [[ -z "${name}" ]] && continue
        # A module this machine refuses offers no installers (D183): 'wb tools
        # install' would otherwise source its installer file.
        if command -v workbench_module_is_refused &>/dev/null && workbench_module_is_refused "${name}"; then
            continue
        fi
        instlist="$(workbench_module_dir "${name}")/installers.list"
        [[ -f "${instlist}" ]] || continue

        while IFS='|' read -r abs_path func friendly; do
            [[ -z "${friendly}" ]] && continue

            case "${friendly}" in
                all|list|install|upgrade|status)
                    log_warn "wb tools: '${name}' declares install-${friendly}, but '${friendly}' is a reserved wb tools word and can never be a discoverable friendly name — rename install-${friendly} to something else."
                    continue
                    ;;
            esac

            already="$(printf '%s\n' "${seen}" | grep "^${friendly}|" | head -n 1 | cut -d'|' -f2)"
            if [[ -n "${already}" ]]; then
                log_warn "wb tools: '${friendly}' is declared by both '${already}' and '${name}' — '${already}' wins (first by module-name order); rename one of the two install-${friendly} functions to resolve this."
                continue
            fi

            seen="${seen}
${friendly}|${name}"
            printf '%s|%s|%s|%s\n' "${name}" "${abs_path}" "${func}" "${friendly}"
        done < "${instlist}"
    done < <(workbench_list_registered_modules)
}

# workbench_tools_lookup <name>
# Prints "<module>|<abs_path>|<function>" for exactly one discovered,
# de-duplicated installer, or nothing (exit 1) if no such tool exists.
#
# <name> is matched against the friendly name first — the primary key
# (e.g. "direnv"), what 'wb tools list' shows in its TOOL column and what
# de-duplication/collision resolution in workbench_tools_collect operates
# on. As a fallback only, if no friendly-name match is found and <name>
# starts with "install-", that prefix-stripped spelling is also accepted —
# 'wb tools list' printed the raw install-<name> function until
# docs/decisions-log.md D179, and it was the value most often copied by
# mistake (D41), so the spelling stays accepted. This never changes which
# tool wins a collision; it just maps a second spelling onto the same
# lookup.
#
# Both spellings are checked in a single pass over workbench_tools_collect
# (rather than a second, recursive call) so a collision warning fires at
# most once per lookup, and the fallback spelling is only ever returned
# once the whole stream has been checked for an exact match.
workbench_tools_lookup() {
    workbench_tools_lookup_in "$(workbench_tools_collect)" "$1"
}

# workbench_tools_lookup_in <collected> <name>
# The same match as workbench_tools_lookup, against <collected>: the
# output of one earlier workbench_tools_collect call. 'wb tools install
# a b c' resolves every name against one collection, so a collision or
# reserved-name warning prints once per command, not once per name
# (docs/decisions-log.md D106).
workbench_tools_lookup_in() {
    local collected="$1" target="$2"
    local fallback=""
    case "${target}" in
        install-*) fallback="${target#install-}" ;;
    esac

    local name abs_path func friendly fallback_hit=""
    while IFS='|' read -r name abs_path func friendly; do
        [[ -z "${friendly}" ]] && continue
        if [[ "${friendly}" == "${target}" ]]; then
            printf '%s|%s|%s\n' "${name}" "${abs_path}" "${func}"
            return 0
        fi
        if [[ -n "${fallback}" && -z "${fallback_hit}" && "${friendly}" == "${fallback}" ]]; then
            fallback_hit="${name}|${abs_path}|${func}"
        fi
    done <<< "${collected}"

    if [[ -n "${fallback_hit}" ]]; then
        printf '%s\n' "${fallback_hit}"
        return 0
    fi
    return 1
}
