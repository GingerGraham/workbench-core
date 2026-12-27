#!/usr/bin/env bash
# lib/manifest/parse.sh — hot-path manifest reader.
#
# `wb add`/`wb apply`'s initial fetch, and the sync engine's own re-check of
# a module's manifest, need to read a `.dotfiles-sync.yml` without
# depending on yq/python3 (both are fine for the developer-time
# validator in lib/manifest/validate.sh, neither is fine here — this runs on
# every hot-path/timer invocation). Pure bash + awk, reusing the
# "flatten a known-shape YAML subset with an awk state machine" technique
# workbench-precursor's install.sh already established for
# _read_external_repos_from_host_vars().
#
# This is a targeted parser for exactly the schema in
# contracts/manifest-spec.md — not a general YAML parser. It assumes
# 2-space indentation and the field ordering/shape documented there; a
# manifest that violates that shape should be caught by
# lib/manifest/validate.sh (the developer-time, yq-based validator) before
# it ever reaches this code path.

_wb_manifest_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/manifest/parse.sh" "0.8.0" || true

# The manifest schema version(s) this running core knows how to sync.
# Independent of lib/manifest/validate.sh's own
# _WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED — that script runs standalone
# without this file loaded; this constant is the hot-path's own answer to
# "what do I actually know how to process," checked live at sync time
# rather than at manifest-authoring time. See docs/decisions-log.md D30/D46.
_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED="1 2"

# _wb_manifest_schema_supported <version>
# True iff <version> (a manifest's own top-level `version:` scalar) is one
# this running core knows how to sync. Plain space-delimited membership
# test — bash-3.2-safe, matches the pattern _WB_SCRIPT_VERSIONS/prereqs
# lists already use elsewhere rather than an associative array.
_wb_manifest_schema_supported() {
    local version="$1"
    [[ " ${_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED} " == *" ${version} "* ]]
}

# The manifest filenames this running core will discover, in the order
# they are checked. .dotfiles-sync.yml is always last and is never
# sniff-checked below — it has been the trusted, permanent name since
# before this function existed (docs/architecture.md §5.2). See docs/decisions-log.md D46.
_WB_MANIFEST_CANDIDATE_NAMES="workbench.yml workbench.yaml wb.yml wb.yaml .dotfiles-sync.yml"

# workbench_resolve_manifest_path <dir>
# Prints the path to the manifest this module uses, or nothing (exit 1)
# if none is present. Checks _WB_MANIFEST_CANDIDATE_NAMES in order. For
# any candidate other than .dotfiles-sync.yml, the file must contain a
# top-level `version:` key to be accepted — a workbench.yml/wb.yml with
# no recognisable version: is treated as belonging to something else
# entirely (D46) and skipped, not errored on; a *wrong* version value
# for a filename that does declare one becomes a loud error downstream
# (lib/manifest/validate.sh, or the engine's own version gate), never
# silently skipped.
workbench_resolve_manifest_path() {
    local dir="$1" name candidate version
    for name in ${_WB_MANIFEST_CANDIDATE_NAMES}; do
        candidate="${dir%/}/${name}"
        [[ -f "${candidate}" ]] || continue
        if [[ "${name}" == ".dotfiles-sync.yml" ]]; then
            printf '%s\n' "${candidate}"
            return 0
        fi
        version="$(workbench_manifest_scalar version "${candidate}")"
        [[ -n "${version}" ]] && { printf '%s\n' "${candidate}"; return 0; }
    done
    return 1
}

# workbench_manifest_expected_version <path>
# The version: value the filename at <path> is required to declare — 1
# for .dotfiles-sync.yml (permanent), 2 for any of the new candidate
# names. Bash-3.2-safe basename dispatch, matching the case-based
# portability idiom used elsewhere rather than an associative array.
workbench_manifest_expected_version() {
    case "$(basename -- "$1")" in
        .dotfiles-sync.yml) echo 1 ;;
        workbench.yml|workbench.yaml|wb.yml|wb.yaml) echo 2 ;;
        *) return 1 ;;
    esac
}

# workbench_manifest_scalar <key> <file>
# Reads a bare top-level scalar (version, branch, core_api). Strips
# surrounding quotes and whitespace. Ported from install.sh's
# _read_yaml_scalar(), unchanged.
# A quoted value ends at its closing quote; anything after it may only be
# whitespace and a comment. An unquoted value ends at the first ' #'. A '#'
# inside quotes, or with no space before it (url#frag), is part of the value:
# the same rule YAML uses and workbench_manifest_info_description applies (D135).
# Escapes inside quotes (\" and '') are left as written, as before.
# Separate -e expressions so 't' (branch to end) means the same in GNU and
# BSD sed: BSD reads 't;' as a branch to a label named ';'.
workbench_manifest_scalar() {
    local key="$1" file="$2"
    [[ -f "${file}" ]] || return 1
    grep "^${key}:" "${file}" 2>/dev/null \
        | head -n 1 \
        | sed "s/^${key}: *//" \
        | sed -E \
            -e 's/^"(([^"\\]|\\.)*)"[[:space:]]*(#.*)?$/\1/' -e t \
            -e "s/^'(([^']|'')*)'[[:space:]]*(#.*)?\$/\\1/" -e t \
            -e 's/^#.*$//' \
            -e 's/[[:space:]]+#.*$//' \
        | sed -E 's/[[:space:]]+$//'
}

# workbench_manifest_sync_enabled <file>
# Reads sync.enabled — a nested scalar under a top-level `sync:` block.
# Defaults to "true" when the field or the whole block is absent (§5.3).
workbench_manifest_sync_enabled() {
    local file="$1"
    [[ -f "${file}" ]] || { echo "true"; return 0; }
    local val
    val="$(awk '
        /^sync:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { in_block = 0 }
        in_block && /^[[:space:]]+enabled:/ {
            line = $0
            sub(/^[[:space:]]+enabled:[[:space:]]*/, "", line)
            print line
            exit
        }
    ' "${file}")"
    # Comment first, then quotes: 'true  # x' and '"true" # x' both read true (D135).
    val="$(printf '%s' "${val}" | sed -E 's/[[:space:]]+#.*$//' | tr -d '"'"'"'' | sed -E 's/[[:space:]]+$//')"
    printf '%s\n' "${val:-true}"
}

# workbench_manifest_info_description <file>
# Reads info.description — a nested scalar under a top-level `info:`
# block, same shape as sync.enabled. Unlike sync.enabled there is no
# default: an absent block, an absent field, or an absent manifest all
# just print nothing — callers (bin/wb's _wb_cmd_module_info) treat "no
# output" uniformly as "not published," not as an error.
workbench_manifest_info_description() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        /^info:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { in_block = 0 }
        in_block && /^[[:space:]]+description:/ {
            line = $0
            sub(/^[[:space:]]+description:[[:space:]]*/, "", line)
            print clean(line)
            exit
        }
    ' "${file}"
}

# workbench_manifest_deploy_entries <file>
# Emits one line per deploy[] entry:
#   src|dest|dest_macos|mode|force|platforms|lifecycle|yield_to
# (platforms and yield_to comma-joined, lifecycle as written — empty if
# unset; the engine resolves the default, see docs/decisions-log.md D81).
# dest/dest_macos here are still the raw manifest strings (with a literal
# leading ~), expanded by the caller.
workbench_manifest_deploy_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item) print src "|" dest "|" dest_macos "|" mode "|" force "|" platforms "|" lifecycle "|" yield_to
            have_item = 0; src = ""; dest = ""; dest_macos = ""; mode = "copy"; force = "false"; platforms = ""; lifecycle = ""; yield_to = ""
        }
        /^deploy:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]*src:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*src:[[:space:]]*/, "", line)
            src = clean(line)
            have_item = 1
            next
        }
        in_block && have_item && /^[[:space:]]+dest_macos:/ {
            line = $0; sub(/^[[:space:]]+dest_macos:[[:space:]]*/, "", line); dest_macos = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+dest:/ {
            line = $0; sub(/^[[:space:]]+dest:[[:space:]]*/, "", line); dest = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+mode:/ {
            line = $0; sub(/^[[:space:]]+mode:[[:space:]]*/, "", line); mode = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+force:/ {
            line = $0; sub(/^[[:space:]]+force:[[:space:]]*/, "", line); force = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+lifecycle:/ {
            line = $0; sub(/^[[:space:]]+lifecycle:[[:space:]]*/, "", line); lifecycle = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+yield_to:/ {
            # Flow-sequence form only, same as platforms: yield_to: [~/.a, ~/.b]
            line = $0
            sub(/^[[:space:]]+yield_to:[[:space:]]*\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            gsub(/[[:space:]"'"'"']/, "", line)
            yield_to = line
            next
        }
        in_block && have_item && /^[[:space:]]+platforms:/ {
            # Flow-sequence form only: platforms: [linux, macos]
            line = $0
            sub(/^[[:space:]]+platforms:[[:space:]]*\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            gsub(/[[:space:]]/, "", line)
            platforms = line
            next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_layer_entries <file>
# Emits one line per layers[] entry (docs/decisions-log.md D82):
#   tool|src|position|adopt
# position as written — empty if unset; the engine applies the default
# (under). adopt comma-joined, flow-sequence form only, same as yield_to.
workbench_manifest_layer_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item) print tool "|" src "|" position "|" adopt
            have_item = 0; tool = ""; src = ""; position = ""; adopt = ""
        }
        /^layers:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]*tool:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*tool:[[:space:]]*/, "", line)
            tool = clean(line)
            have_item = 1
            next
        }
        in_block && have_item && /^[[:space:]]+src:/ {
            line = $0; sub(/^[[:space:]]+src:[[:space:]]*/, "", line); src = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+position:/ {
            line = $0; sub(/^[[:space:]]+position:[[:space:]]*/, "", line); position = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+adopt:/ {
            line = $0
            sub(/^[[:space:]]+adopt:[[:space:]]*\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            gsub(/[[:space:]"'"'"']/, "", line)
            adopt = line
            next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_layer_preferences <file>
# One line per layers[] entry that declares preference: true
# (docs/decisions-log.md D174):
#   tool|position
# position as written — empty if unset; the engine applies the default
# (under).
workbench_manifest_layer_preferences() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item && pref == "true") print tool "|" position
            have_item = 0; tool = ""; position = ""; pref = ""
        }
        /^layers:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]*tool:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*tool:[[:space:]]*/, "", line)
            tool = clean(line)
            have_item = 1
            next
        }
        in_block && have_item && /^[[:space:]]+position:/ {
            line = $0; sub(/^[[:space:]]+position:[[:space:]]*/, "", line); position = clean(line); next
        }
        in_block && have_item && /^[[:space:]]+preference:/ {
            line = $0; sub(/^[[:space:]]+preference:[[:space:]]*/, "", line); pref = clean(line); next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_layer_summary <file> <tool> [<position>]
# The summary: lines of one layers[] entry, one per line, in order.
# Block-sequence form only (validate.sh enforces it):
#     summary:
#       - mouse on
workbench_manifest_layer_summary() {
    local file="$1" want_tool="$2" want_pos="${3:-under}"
    [[ -f "${file}" ]] || return 0
    awk -v wt="${want_tool}" -v wp="${want_pos}" '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item && tool == wt && ((position == "") ? "under" : position) == wp) printf "%s", buf
            have_item = 0; tool = ""; position = ""; buf = ""; in_summary = 0
        }
        /^layers:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]*tool:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*tool:[[:space:]]*/, "", line)
            tool = clean(line)
            have_item = 1
            next
        }
        in_block && have_item && in_summary && /^[[:space:]]+-[[:space:]]/ {
            line = $0; sub(/^[[:space:]]+-[[:space:]]*/, "", line); buf = buf clean(line) "\n"; next
        }
        # Any other key ends the summary list (no next: the key is still read).
        in_block && have_item && /^[[:space:]]+[A-Za-z_]+:/ { in_summary = 0 }
        in_block && have_item && /^[[:space:]]+summary:[[:space:]]*$/ { in_summary = 1; next }
        in_block && have_item && /^[[:space:]]+position:/ {
            line = $0; sub(/^[[:space:]]+position:[[:space:]]*/, "", line); position = clean(line); next
        }
        END { flush() }
    ' "${file}"
}

# The layer adapters this running core knows (docs/decisions-log.md D82).
# Deliberately duplicated in lib/manifest/validate.sh, which runs standalone
# (same precedent as the dest denylist below); tests/check-dest-denylist-
# sync.sh fails if the two copies drift.
_WB_LAYER_ADAPTERS="gitconfig ssh_config tmux.conf vimrc"

# _wb_layer_adapter_known <tool>
_wb_layer_adapter_known() {
    [[ -n "$1" && " ${_WB_LAYER_ADAPTERS} " == *" $1 "* ]]
}

# workbench_manifest_register_shell_entries <file>
# Emits src|tier per register.shell[] entry. tier defaults to "tools" (§5.3).
workbench_manifest_register_shell_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item) print src "|" tier
            have_item = 0; src = ""; tier = "tools"
        }
        /^register:[[:space:]]*$/ { in_register = 1; next }
        in_register && /^[A-Za-z]/ { flush(); in_register = 0; in_shell = 0 }
        in_register && /^[[:space:]]{2}shell:[[:space:]]*$/ { in_shell = 1; next }
        in_register && in_shell && /^[[:space:]]{2}[A-Za-z]/ && !/^[[:space:]]{2}shell:/ { flush(); in_shell = 0 }
        in_register && in_shell && /^[[:space:]]+-[[:space:]]*src:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*src:[[:space:]]*/, "", line)
            src = clean(line)
            have_item = 1
            next
        }
        in_register && in_shell && have_item && /^[[:space:]]+tier:/ {
            line = $0; sub(/^[[:space:]]+tier:[[:space:]]*/, "", line); tier = clean(line); next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_register_installer_entries <file>
# Emits src per register.installers[] entry.
workbench_manifest_register_installer_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        /^register:[[:space:]]*$/ { in_register = 1; next }
        in_register && /^[A-Za-z]/ { in_register = 0; in_installers = 0 }
        in_register && /^[[:space:]]{2}installers:[[:space:]]*$/ { in_installers = 1; next }
        in_register && in_installers && /^[[:space:]]{2}[A-Za-z]/ && !/^[[:space:]]{2}installers:/ { in_installers = 0 }
        in_register && in_installers && /^[[:space:]]+-[[:space:]]*src:/ {
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*src:[[:space:]]*/, "", line)
            print clean(line)
        }
    ' "${file}"
}

# workbench_manifest_register_getter_entries <file>
# Emits name|function|label per register.getters[] entry.
workbench_manifest_register_getter_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            sub(/[[:space:]]+#.*$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flush() {
            if (have_item) print name "|" fn "|" label
            have_item = 0; name = ""; fn = ""; label = ""
        }
        /^register:[[:space:]]*$/ { in_register = 1; next }
        in_register && /^[A-Za-z]/ { flush(); in_register = 0; in_getters = 0 }
        in_register && /^[[:space:]]{2}getters:[[:space:]]*$/ { in_getters = 1; next }
        in_register && in_getters && /^[[:space:]]{2}[A-Za-z]/ && !/^[[:space:]]{2}getters:/ { flush(); in_getters = 0 }
        in_register && in_getters && /^[[:space:]]+-[[:space:]]*name:/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]*name:[[:space:]]*/, "", line)
            name = clean(line)
            have_item = 1
            next
        }
        in_register && in_getters && have_item && /^[[:space:]]+function:/ {
            line = $0; sub(/^[[:space:]]+function:[[:space:]]*/, "", line); fn = clean(line); next
        }
        in_register && in_getters && have_item && /^[[:space:]]+label:/ {
            line = $0; sub(/^[[:space:]]+label:[[:space:]]*/, "", line); label = clean(line); next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_hook_post_deploy <file>
# Emits a single line: run_on|timeout|argv0|argv1|... — empty output if no
# hooks.post_deploy block is declared. command: is a YAML flow sequence
# (["a", "b"]), parsed by stripping brackets/quotes and splitting on commas.
workbench_manifest_hook_post_deploy() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        /^hooks:[[:space:]]*$/ { in_hooks = 1; next }
        in_hooks && /^[A-Za-z]/ { in_hooks = 0; in_pd = 0 }
        in_hooks && /^[[:space:]]{2}post_deploy:[[:space:]]*$/ { in_pd = 1; next }
        in_hooks && in_pd && /^[[:space:]]{2}[A-Za-z]/ && !/^[[:space:]]{2}post_deploy:/ { in_pd = 0 }
        in_hooks && in_pd && /^[[:space:]]+command:/ {
            line = $0
            sub(/^[[:space:]]+command:[[:space:]]*\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            n = split(line, parts, ",")
            argv = ""
            for (i = 1; i <= n; i++) {
                v = clean(parts[i])
                if (v == "") continue
                argv = (argv == "" ? v : argv "|" v)
            }
            next
        }
        in_hooks && in_pd && /^[[:space:]]+run_on:/ {
            line = $0; sub(/^[[:space:]]+run_on:[[:space:]]*/, "", line); run_on = clean(line); next
        }
        in_hooks && in_pd && /^[[:space:]]+timeout:/ {
            line = $0; sub(/^[[:space:]]+timeout:[[:space:]]*/, "", line); timeout = clean(line); next
        }
        END {
            if (argv != "") print (run_on == "" ? "changed" : run_on) "|" (timeout == "" ? "300" : timeout) "|" argv
        }
    ' "${file}"
}

# workbench_manifest_service_entries <file>
# Emits one line per services[] entry (docs/decisions-log.md D137):
#   name|at_login|platforms|watch|argv0|argv1|...
# at_login is true or false (default false). platforms and watch are
# comma-joined, empty when unset. command: and watch: and platforms: are
# read in flow form only (["a", "b"]), as hooks.post_deploy.command is. The
# character-set rule in workbench_manifest_services_safe keeps '|' and ','
# out of every field, so the line splits unambiguously. An entry may start
# with any of its keys, and its keys may come in any order.
workbench_manifest_service_entries() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function clean(s) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^'"'"'|'"'"'$/, "", s)
            return s
        }
        function flow(line, sep,    n, parts, i, v, out) {
            sub(/^[[:space:]]*\[/, "", line)
            sub(/\][[:space:]]*$/, "", line)
            n = split(line, parts, ",")
            out = ""
            for (i = 1; i <= n; i++) {
                v = clean(parts[i])
                if (v == "") continue
                out = (out == "" ? v : out sep v)
            }
            return out
        }
        function flush() {
            if (have_item) print name "|" at_login "|" platforms "|" watch "|" argv
            have_item = 0; name = ""; at_login = "false"; platforms = ""; watch = ""; argv = ""
        }
        function key_line(line,    key, val) {
            if (line !~ /^[A-Za-z_]+:/) return
            key = line; sub(/:.*$/, "", key)
            val = line; sub(/^[A-Za-z_]+:[[:space:]]*/, "", val)
            sub(/[[:space:]]+#.*$/, "", val)
            if (key == "name")          name = clean(val)
            else if (key == "at_login") at_login = clean(val)
            else if (key == "platforms") platforms = flow(val, ",")
            else if (key == "watch")    watch = flow(val, ",")
            else if (key == "command")  argv = flow(val, "|")
        }
        BEGIN { at_login = "false" }
        /^[[:space:]]*#/ { next }
        /^services:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]+/ {
            flush()
            have_item = 1
            line = $0
            sub(/^[[:space:]]+-[[:space:]]+/, "", line)
            key_line(line)
            next
        }
        in_block && have_item && /^[[:space:]]+[A-Za-z_]+:/ {
            line = $0
            sub(/^[[:space:]]+/, "", line)
            key_line(line)
            next
        }
        END { flush() }
    ' "${file}"
}

# workbench_manifest_service_unknown_keys <file>
# One "name|key" line per key in a services[] entry that core doesn't know.
# The validator rejects them; at sync time they are ignored with a warning,
# so a module written for a later core still syncs here (D137).
workbench_manifest_service_unknown_keys() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    awk '
        function check(line,    key) {
            if (line !~ /^[A-Za-z_]+:/) return
            key = line; sub(/:.*$/, "", key)
            if (key == "name") { name = line; sub(/^name:[[:space:]]*/, "", name); sub(/[[:space:]]+#.*$/, "", name); gsub(/"/, "", name); return }
            if (key == "command" || key == "watch" || key == "at_login" || key == "platforms") return
            n_unknown++
            unknown[n_unknown] = key
        }
        function flush(    i) {
            for (i = 1; i <= n_unknown; i++) print (name == "" ? "?" : name) "|" unknown[i]
            n_unknown = 0; name = ""
        }
        /^[[:space:]]*#/ { next }
        /^services:[[:space:]]*$/ { in_block = 1; next }
        in_block && /^[A-Za-z]/ { flush(); in_block = 0 }
        in_block && /^[[:space:]]+-[[:space:]]+/ {
            flush()
            line = $0
            sub(/^[[:space:]]+-[[:space:]]+/, "", line)
            check(line)
            next
        }
        in_block && /^[[:space:]]+[A-Za-z_]+:/ {
            line = $0
            sub(/^[[:space:]]+/, "", line)
            check(line)
            next
        }
        END { flush() }
    ' "${file}"
}

# _wb_service_token_ok <string>
# True for a non-empty string of only A-Z a-z 0-9 . _ / : = @ + -
# Such a string needs no quoting in a systemd unit or a plist, and holds
# nothing systemd expands (%, $) and no XML metacharacter. ',' and '|' are
# left out as well: the entry line above is split on them (D137).
_wb_service_token_ok() {
    local LC_ALL=C
    [[ -n "$1" ]] || return 1
    case "$1" in
        *[!A-Za-z0-9._/:=@+-]*) return 1 ;;
    esac
    return 0
}

# _wb_service_name_ok <name>
# Lowercase words joined by single hyphens, so a '--' in a unit name always
# separates the parts (D137).
_wb_service_name_ok() {
    local LC_ALL=C
    [[ "$1" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]
}

# _wb_service_watch_ok <path>
# ~/ then segments, none empty, '.' or '..', in the token character set.
# Not checked against the deploy denylist: watching writes nothing.
_wb_service_watch_ok() {
    local p="$1" rest seg
    # shellcheck disable=SC2088
    [[ "${p}" == "~/"* ]] || return 1
    rest="${p#\~/}"
    [[ -n "${rest}" ]] || return 1
    _wb_service_token_ok "${rest}" || return 1
    while :; do
        seg="${rest%%/*}"
        case "${seg}" in
            ''|.|..) return 1 ;;
        esac
        [[ "${rest}" == */* ]] || break
        rest="${rest#*/}"
    done
    return 0
}

# workbench_manifest_services_safe <manifest> <module-name>
# The rules a services[] entry must meet at sync time (D137). Logs one error
# per violation and returns 1 if there were any; the sync engine runs it
# before the snapshot swap, with the other path checks. command[0] is looked
# for beside the manifest, which is the snapshot being checked.
workbench_manifest_services_safe() {
    local file="$1" bad=0
    local name at_login platforms watch argv0 arg seen=" " manifest_dir w
    local -a fields
    [[ -f "${file}" ]] || return 0
    manifest_dir="$(dirname "${file}")"

    # shellcheck disable=SC2034 # at_login/platforms need no check here
    while IFS='|' read -r name at_login platforms watch argv0 _rest; do
        [[ -z "${name}${argv0}${watch}" ]] && continue
        if ! _wb_service_name_ok "${name}"; then
            log_error "manifest: services name '${name}' must be lowercase letters and digits in words joined by single '-'"
            bad=1
        elif [[ "${seen}" == *" ${name} "* ]]; then
            log_error "manifest: services name '${name}' is used twice"
            bad=1
        fi
        seen="${seen}${name} "
        if [[ -z "${argv0}" ]]; then
            log_error "manifest: services '${name}' has no command"
            bad=1
            continue
        fi
        if ! _wb_path_is_safe_relative "${argv0}"; then
            log_error "manifest: services '${name}' command[0] '${argv0}' is absolute or contains '..'"
            bad=1
        elif [[ -L "${manifest_dir}/${argv0}" || ! -f "${manifest_dir}/${argv0}" || ! -x "${manifest_dir}/${argv0}" ]]; then
            log_error "manifest: services '${name}' command[0] '${argv0}' must be an executable regular file in the repo, not a symlink"
            bad=1
        fi
        # The whole line after the fixed fields is the command: re-read it so
        # every element is checked, command[0] included.
        IFS='|' read -r -a fields <<< "${name}|${at_login}|${platforms}|${watch}|${argv0}|${_rest}"
        for arg in "${fields[@]:4}"; do
            [[ -z "${arg}" ]] && continue
            if ! _wb_service_token_ok "${arg}"; then
                log_error "manifest: services '${name}' command element '${arg}' may only use A-Z a-z 0-9 . _ / : = @ + -"
                bad=1
            fi
        done
        if [[ -n "${watch}" ]]; then
            while IFS= read -r w; do
                [[ -z "${w}" ]] && continue
                if ! _wb_service_watch_ok "${w}"; then
                    log_error "manifest: services '${name}' watch '${w}' must be ~/ then a path of A-Z a-z 0-9 . _ / : = @ + - with no '.', '..' or empty segment"
                    bad=1
                fi
            done < <(printf '%s\n' "${watch}" | tr ',' '\n')
        fi
    done < <(workbench_manifest_service_entries "${file}")

    return "${bad}"
}

# ── Path safety — runtime enforcement (security review H1; D75) ──────────────
# contracts/manifest-spec.md §dest validation, enforced on the hot path. Until
# D75 these rules lived only in lib/manifest/validate.sh (developer/CI time),
# so any manifest that never went through a canonical repo's CI — every
# `wb add <n> <url>` — was deployed verbatim.
#
# The two denylist constants are deliberately duplicated in validate.sh, which
# must run standalone (same precedent as D30/D46). tests/check-dest-denylist-
# sync.sh fails if the two copies drift. Space-separated, not arrays, so the
# drift test can compare single lines.
_WB_DEST_DENYLIST_DIRS_REL=".ssh/ .gnupg/ .config/shell/ .config/git/ .config/dotfiles/ .config/workbench/ .config/external-sync/ .config/systemd/user/ library/launchagents/ .local/bin/ .local/share/workbench/ .config/autostart/ .config/environment.d/ .bashrc.d/"
_WB_DEST_DENYLIST_FILES_REL=".bashrc .zshrc .profile .gitconfig .bash_profile .bash_login .bash_logout .zshenv .zprofile .zlogin .zlogout .bash_aliases"

# _wb_path_is_safe_relative <path>
# True iff <path> is non-empty, not absolute, and has no ".." segment.
_wb_path_is_safe_relative() {
    local p="$1" rest seg
    [[ -z "${p}" ]] && return 1
    [[ "${p}" == /* ]] && return 1
    rest="${p}"
    while [[ -n "${rest}" ]]; do
        seg="${rest%%/*}"
        [[ "${seg}" == ".." ]] && return 1
        [[ "${rest}" == */* ]] || break
        rest="${rest#*/}"
    done
    return 0
}

# _wb_dest_is_safe <dest> <module-name>
# Lexical dest check. <dest> must start with ~/, have no "..", "." or empty
# segments, and not fall under the denylist. Compared lowercase so a
# case-insensitive filesystem (macOS default) can't be used to slip past it.
#
# The single exception to the .local/share/workbench/ entry is the module's own
# modules/<module-name>/files/ subtree (workbench-git deploys its excludes and
# attributes files there) — never that module's sync.conf, snapshots/, current
# or rendered lists, and never another module's directory.
_wb_dest_is_safe() {
    local d="$1" module="$2" rel lower entry
    [[ -z "${d}" ]] && return 1
    # shellcheck disable=SC2088
    [[ "${d}" == "~/"* ]] || return 1
    rel="${d#\~/}"
    [[ -z "${rel}" ]] && return 1
    case "${rel}" in
        */../*|../*|*/..|..) return 1 ;;
        *//*) return 1 ;;
        ./*|*/./*|*/.|.) return 1 ;;
    esac
    _wb_path_is_safe_relative "${rel}" || return 1

    lower="$(printf '%s' "${rel}" | tr '[:upper:]' '[:lower:]')"
    if [[ -n "${module}" && "${lower}" == ".local/share/workbench/modules/${module}/files/"?* ]]; then
        return 0
    fi
    # A denylisted directory is refused as itself too, not only what's
    # beneath it: "~/.ssh" as a dest writes into ~/.ssh (cp) or replaces it
    # (link + force) (docs/decisions-log.md D97).
    for entry in ${_WB_DEST_DENYLIST_DIRS_REL}; do
        [[ "${lower}" == "${entry}"* || "${lower}" == "${entry%/}" ]] && return 1
    done
    for entry in ${_WB_DEST_DENYLIST_FILES_REL}; do
        [[ "${lower}" == "${entry}" ]] && return 1
    done
    return 0
}

# Paths a yield_to may name although they are under the denylist: git's own
# default ignore and attributes files. They hold patterns, not commands. Core
# only looks at them, or moves them aside when the user runs 'wb files use'.
# They are never a dest. Duplicated in validate.sh, like the denylist.
_WB_YIELD_ALLOWED_REL=".config/git/ignore .config/git/attributes"

# _wb_yield_is_safe <path> <module-name> — _wb_dest_is_safe, plus the above.
_wb_yield_is_safe() {
    local entry
    for entry in ${_WB_YIELD_ALLOWED_REL}; do
        # shellcheck disable=SC2088
        [[ "$1" == "~/${entry}" ]] && return 0
    done
    _wb_dest_is_safe "$1" "$2"
}

# _wb_dest_physical_is_safe <absolute-target> <module-name> [<check>]
# <check> is _wb_dest_is_safe (default) or _wb_yield_is_safe.
# Symlink-aware re-check, run immediately before each write. Resolves the
# nearest existing ancestor of <target> with `pwd -P`, rebuilds the path from
# there, and re-applies _wb_dest_is_safe to the result. Catches a dest whose
# parent is (or passes through) a symlink into ~/.ssh or anywhere outside $HOME.
_wb_dest_physical_is_safe() {
    local target="$1" module="$2"
    local probe suffix phys_probe phys_home phys_target rel

    probe="$(dirname "${target}")"
    suffix="/$(basename "${target}")"
    while [[ ! -d "${probe}" ]]; do
        suffix="/$(basename "${probe}")${suffix}"
        probe="$(dirname "${probe}")"
    done
    phys_probe="$(builtin cd -- "${probe}" >/dev/null 2>&1 && pwd -P)" || return 1
    phys_home="$(builtin cd -- "${HOME}" >/dev/null 2>&1 && pwd -P)" || return 1
    phys_target="${phys_probe}${suffix}"

    case "${phys_target}" in
        "${phys_home}"/*) rel="${phys_target#"${phys_home}"/}" ;;
        *) return 1 ;;
    esac
    # shellcheck disable=SC2088
    "${3:-_wb_dest_is_safe}" "~/${rel}" "${module}"
}

# workbench_manifest_paths_safe <manifest> <module-name>
# Checks every path-shaped field in a manifest. Logs one error per violation
# and returns 1 if there were any. Used as a pre-swap gate by the sync engine,
# alongside the D30 version gate.
workbench_manifest_paths_safe() {
    local file="$1" module="$2" bad=0
    local src dest dest_macos mode force platforms yield_to tier overrides_src hook_line argv0
    [[ -f "${file}" ]] || return 0

    local yield_path
    # shellcheck disable=SC2034 # mode/force/platforms unused — only path fields need checking here
    while IFS='|' read -r src dest dest_macos mode force platforms _lifecycle yield_to; do
        [[ -z "${src}" && -z "${dest}" ]] && continue
        if ! _wb_path_is_safe_relative "${src}"; then
            log_error "manifest: deploy src '${src}' is absolute or contains '..'"
            bad=1
        fi
        if ! _wb_dest_is_safe "${dest}" "${module}"; then
            log_error "manifest: deploy dest '${dest}' violates dest validation (contracts/manifest-spec.md §dest validation)"
            bad=1
        fi
        if [[ -n "${dest_macos}" ]] && ! _wb_dest_is_safe "${dest_macos}" "${module}"; then
            log_error "manifest: deploy dest_macos '${dest_macos}' violates dest validation"
            bad=1
        fi
        # D81: yield_to paths get the full dest validation, denylist
        # included — 'wb files use' can move what's at them aside.
        while IFS= read -r yield_path; do
            [[ -z "${yield_path}" ]] && continue
            if ! _wb_yield_is_safe "${yield_path}" "${module}"; then
                log_error "manifest: deploy yield_to '${yield_path}' violates dest validation"
                bad=1
            fi
        done < <(printf '%s\n' "${yield_to}" | tr ',' '\n')
    done < <(workbench_manifest_deploy_entries "${file}")

    overrides_src="$(workbench_manifest_scalar overrides_src "${file}")"
    if [[ -n "${overrides_src}" ]] && ! _wb_path_is_safe_relative "${overrides_src}"; then
        log_error "manifest: overrides_src '${overrides_src}' is absolute or contains '..'"
        bad=1
    fi

    # shellcheck disable=SC2034 # tier unused — only src needs checking here
    while IFS='|' read -r src tier; do
        [[ -z "${src}" ]] && continue
        if ! _wb_path_is_safe_relative "${src}"; then
            log_error "manifest: register.shell src '${src}' is absolute or contains '..'"
            bad=1
        fi
    done < <(workbench_manifest_register_shell_entries "${file}")

    while IFS= read -r src; do
        [[ -z "${src}" ]] && continue
        if ! _wb_path_is_safe_relative "${src}"; then
            log_error "manifest: register.installers src '${src}' is absolute or contains '..'"
            bad=1
        fi
    done < <(workbench_manifest_register_installer_entries "${file}")

    # D82: layers[].src and every adopt path — safe relative, present in
    # the snapshot, never a symlink (D75). Unknown adapters, positions and
    # duplicate entries are not path problems: the engine skips those with a
    # warning (workbench_files_targets), so a module using a future adapter
    # still syncs everything else on this core.
    local manifest_dir tool position adopt layer_path
    manifest_dir="$(dirname "${file}")"
    # shellcheck disable=SC2034 # tool/position unused — only path fields need checking here
    while IFS='|' read -r tool src position adopt; do
        [[ -z "${tool}" && -z "${src}" ]] && continue
        if [[ -z "${src}" ]]; then
            log_error "manifest: layers entry (tool: ${tool}) has no src"
            bad=1
        fi
        while IFS= read -r layer_path; do
            [[ -z "${layer_path}" ]] && continue
            if ! _wb_path_is_safe_relative "${layer_path}"; then
                log_error "manifest: layers path '${layer_path}' is absolute or contains '..'"
                bad=1
            elif [[ -L "${manifest_dir}/${layer_path}" ]]; then
                log_error "manifest: layers path '${layer_path}' is a symlink"
                bad=1
            elif [[ ! -f "${manifest_dir}/${layer_path}" ]]; then
                log_error "manifest: layers path '${layer_path}' does not exist in the snapshot"
                bad=1
            fi
        done < <(printf '%s\n%s\n' "${src}" "${adopt}" | tr ',' '\n')
    done < <(workbench_manifest_layer_entries "${file}")

    hook_line="$(workbench_manifest_hook_post_deploy "${file}")"
    if [[ -n "${hook_line}" ]]; then
        argv0="$(printf '%s' "${hook_line}" | cut -d'|' -f3)"
        if ! _wb_path_is_safe_relative "${argv0}"; then
            log_error "manifest: hooks.post_deploy.command[0] '${argv0}' is absolute or contains '..'"
            bad=1
        fi
    fi

    workbench_manifest_services_safe "${file}" "${module}" || bad=1

    return "${bad}"
}
