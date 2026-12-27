#!/usr/bin/env bash
# lib/manifest/validate.sh
# ─────────────────────────────────────────────────────────────────────────────
# Developer-time validator for a workbench-core manifest against
# contracts/manifest-spec.md — the authoritative contract. Ported from
# workbench-precursor's scripts/validate-sync-manifest.sh and extended for
# the new, additive `core_api`/`sync`/`register`/`overrides_src` keys
# (docs/architecture.md §5, build brief Phase 3) — its path-safety discipline
# (the src/dest denylist checks) is kept exactly as it was.
#
# With no path argument, discovers the manifest by checking, in order:
# workbench.yml, workbench.yaml, wb.yml, wb.yaml (each requiring a
# top-level version: key to be accepted, version: 2), then
# .dotfiles-sync.yml (version: 1, unconditionally trusted, no sniff-check)
# — see docs/decisions-log.md D46. An explicit path argument always bypasses
# discovery. Filename and version: are a bound pair, enforced below.
#
# This is the one place in workbench-core where yq is an acceptable
# dependency: it's a developer-time tool, run by hand or in a module repo's
# own CI before pushing a manifest, never on the hot/timer path — see
# lib/manifest/parse.sh for the pure bash/awk reader that path actually uses.
# Requires mikefarah/yq v4.
#
# Usage: validate.sh [path]   (default: discover, see above)
# Exit status: 0 if the manifest is valid, non-zero otherwise.
# ─────────────────────────────────────────────────────────────────────────────

set -uo pipefail

SCRIPT_NAME="$(basename "$0")"
ERRORS=0
WARNINGS=0

# The manifest schema version(s) this copy of the validator understands.
# Deliberately independent of the hot-path's own
# _WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED in lib/manifest/parse.sh — this
# script must run standalone, without workbench-core installed alongside
# it (a module repo's own CI, say), so it cannot read the live
# ~/.config/workbench/core/version file. Two constants, same reason
# bootstrap.sh duplicates fetch logic instead of sourcing
# lib/distribution/fetch-tarball.sh — structurally unavoidable. See
# docs/decisions-log.md D30/D46.
_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED="1 2"

# The manifest filenames this validator discovers, in order, and the
# version: each one is required to declare — ported verbatim from
# lib/manifest/parse.sh rather than sourced across the boundary, for the
# same standalone-execution reason the schema-versions constant above is
# duplicated. See docs/decisions-log.md D46.
_WB_MANIFEST_CANDIDATE_NAMES="workbench.yml workbench.yaml wb.yml wb.yaml .dotfiles-sync.yml"

workbench_resolve_manifest_path() {
    local dir="$1" name candidate version
    for name in ${_WB_MANIFEST_CANDIDATE_NAMES}; do
        candidate="${dir%/}/${name}"
        [[ -f "${candidate}" ]] || continue
        if [[ "${name}" == ".dotfiles-sync.yml" ]]; then
            printf '%s\n' "${candidate}"
            return 0
        fi
        version="$(yq eval '.version' "${candidate}" 2>/dev/null)"
        [[ -n "${version}" && "${version}" != "null" ]] && { printf '%s\n' "${candidate}"; return 0; }
    done
    return 1
}

workbench_manifest_expected_version() {
    case "$(basename -- "$1")" in
        .dotfiles-sync.yml) echo 1 ;;
        workbench.yml|workbench.yaml|wb.yml|wb.yaml) echo 2 ;;
        *) return 1 ;;
    esac
}

err()  { echo "[ERROR] $*" >&2; ERRORS=$((ERRORS + 1)); }
warn() { echo "[WARN]  $*" >&2; WARNINGS=$((WARNINGS + 1)); }
info() { echo "[INFO]  $*"; }

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/manifest/validate.sh" "0.10.0" || true

usage() {
    cat << EOF
Usage: ${SCRIPT_NAME} [path]

Validates a workbench-core manifest against contracts/manifest-spec.md.

  path   Path to the manifest to validate. If omitted, discovers one in the
         current directory by checking, in order: ${_WB_MANIFEST_CANDIDATE_NAMES}
         — workbench.yml/workbench.yaml/wb.yml/wb.yaml must declare
         version: 2, .dotfiles-sync.yml must declare version: 1
         (docs/decisions-log.md D46).

Checks (fail the manifest) — unchanged from schema version 1:
  - the file parses as YAML
  - version is present and equal to 1
  - every deploy[] entry has src and dest
  - src is a safe relative path (no leading /, no .. segment)
  - dest (and dest_macos) starts with ~/, contains no .. segment, and does
    not target the dest denylist
  - mode, when given, is copy, link, or link_tree
  - mode: link_tree requires src: '.'
  - platforms, when given, only contains linux/macos
  - lifecycle, when given, is seed, managed, or generated; copy mode only;
    force: true alongside any lifecycle but generated is an error
    (docs/decisions-log.md D81)
  - yield_to, when given, is a flow-form list of strings, each passing the
    full dest validation (denylist included)
  - dest, dest_macos and every yield_to item contain no '|' or ','
  - hooks.post_deploy.command, when declared, is a non-empty list whose [0]
    is a safe relative path that exists in the repo
  - hooks.post_deploy.run_on, when given, is changed/always/initial
  - hooks.post_deploy.timeout, when given, is a positive integer

layers[] (docs/decisions-log.md D82):
  - tool is required and one of the core-owned adapters: gitconfig,
    ssh_config, tmux.conf, vimrc
  - src is required, a safe relative path, an existing regular file (not a
    symlink); each adopt item likewise; adopt uses flow form
  - position, when given, is under or over; at most one entry per
    (tool, position)

New checks (register:, additive per docs/architecture.md §5):
  - core_api, when given, is a non-empty string (a semver range consumed by
    the Core API gate — not deeply validated here, just checked non-empty)
  - sync.enabled, when given, is true or false
  - info.description, when given, is reported informationally (free text,
    no format constraint — read regardless of whether core_api is declared)
  - overrides_src, when given, is a safe relative path; a create-once
    file deployed to ~/.config/workbench/local/overrides/<module-name>.sh
    — no dest field exists for it, the destination is always
    engine-computed
  - register.shell[].src is required and a safe relative path; register.
    shell[].dest is REJECTED if present — destinations for registered shell
    content are always engine-computed, never author-specified
  - register.shell[].tier, when given, is one of env/core/tools/platform/
    distro/lazy
  - register.installers[].src is required and a safe relative path
  - register.getters[].name and .function are required and non-empty
  - unknown keys under register: (and its sub-blocks) are ignored, not
    fatal — same forward-compatibility posture as the rest of the spec

services[] (docs/decisions-log.md D137, Core API 1.15):
  - name is required, lowercase words joined by single '-', unique
  - command is required: a non-empty flow-form list of strings, each using
    only A-Z a-z 0-9 . _ / : = @ + -; command[0] is a safe relative path to
    an executable regular file in the repo (not a symlink)
  - watch, when given, is a flow-form list of ~/ paths in that character set
    with no '.', '..' or empty segment; at_login is true or false
  - platforms, when given, is a flow-form list of linux/macos
  - at least one of watch / at_login: true (a service needs a trigger)
  - unknown keys in an entry are errors here (workbench-core only warns)
  - what workbench-core's own reader makes of the block must equal what this
    parser makes of it

Requires mikefarah/yq v4: https://github.com/mikefarah/yq#install
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

require_yq() {
    if ! command -v yq &>/dev/null; then
        err "yq is required for manifest validation."
        err "Install: https://github.com/mikefarah/yq#install"
        exit 1
    fi
    if ! yq --version 2>&1 | grep -qE 'mikefarah|version v4|yq \(https://github.com/mikefarah'; then
        err "Wrong yq detected — mikefarah/yq v4 is required."
        err "Found: $(yq --version 2>&1)"
        err "Install: https://github.com/mikefarah/yq#install"
        err "On Ubuntu/Debian, python3-yq may be shadowing the correct binary — check 'which -a yq'."
        exit 1
    fi
}

require_yq

if [[ -n "${1:-}" ]]; then
    MANIFEST="$1"   # explicit path always bypasses discovery
else
    MANIFEST="$(workbench_resolve_manifest_path .)"
    [[ -n "${MANIFEST}" ]] || { err "no manifest found (checked ${_WB_MANIFEST_CANDIDATE_NAMES})"; exit 1; }
fi

if [[ ! -f "${MANIFEST}" ]]; then
    err "Manifest not found: ${MANIFEST}"
    exit 1
fi

if ! yq eval '.' "${MANIFEST}" > /dev/null 2>&1; then
    err "Manifest does not parse as YAML: ${MANIFEST}"
    exit 1
fi

REPO_ROOT="$(builtin cd -- "$(dirname -- "${MANIFEST}")" >/dev/null 2>&1 && pwd)"

# ── Path-safety helpers (unchanged from the donor script) ───────────────────

_split_path_segments() {
    _PATH_SEGMENTS=()
    IFS='/' read -r -a _PATH_SEGMENTS <<< "$1"
}

_is_safe_relative_path() {
    local p="$1"
    [[ -z "${p}" || "${p}" == "null" ]] && return 1
    [[ "${p}" == /* ]] && return 1

    _split_path_segments "${p}"
    local seg
    if [[ "${#_PATH_SEGMENTS[@]}" -gt 0 ]]; then
        for seg in "${_PATH_SEGMENTS[@]}"; do
            [[ "${seg}" == ".." ]] && return 1
        done
    fi
    return 0
}

# Byte-identical to lib/manifest/parse.sh's copy of the same two lines
# (this file must run standalone — same precedent as D30/D46 — so the list
# can't be sourced from there). tests/check-dest-denylist-sync.sh fails if
# the two copies drift.
_WB_DEST_DENYLIST_DIRS_REL=".ssh/ .gnupg/ .config/shell/ .config/git/ .config/dotfiles/ .config/workbench/ .config/external-sync/ .config/systemd/user/ library/launchagents/ .local/bin/ .local/share/workbench/ .config/autostart/ .config/environment.d/ .bashrc.d/"
_WB_DEST_DENYLIST_FILES_REL=".bashrc .zshrc .profile .gitconfig .bash_profile .bash_login .bash_logout .zshenv .zprofile .zlogin .zlogout .bash_aliases"

# _is_safe_dest <dest>
# Lexical dest check (docs/decisions-log.md D75). Compared lowercase so a
# case-insensitive filesystem (macOS default) can't be used to slip past it.
# The single exception to the .local/share/workbench/ entry is a module's
# own modules/<name>/files/ subtree — this validator runs against a source
# repo, not an installed module instance, so it doesn't know the eventual
# registration name and allows any single path segment there.
_is_safe_dest() {
    local d="$1" rel lower entry
    [[ -z "${d}" || "${d}" == "null" ]] && return 1
    # shellcheck disable=SC2088
    [[ "${d}" == "~/"* ]] || return 1
    rel="${d#\~/}"
    [[ -z "${rel}" ]] && return 1
    case "${rel}" in
        */../*|../*|*/..|..) return 1 ;;
        *//*) return 1 ;;
        ./*|*/./*|*/.|.) return 1 ;;
    esac
    _is_safe_relative_path "${rel}" || return 1

    lower="$(printf '%s' "${rel}" | tr '[:upper:]' '[:lower:]')"
    case "${lower}" in
        .local/share/workbench/modules/*/files/?*) return 0 ;;
    esac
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

# Byte-identical to lib/manifest/parse.sh's copy.
_WB_YIELD_ALLOWED_REL=".config/git/ignore .config/git/attributes"

_is_safe_yield() {
    local entry
    for entry in ${_WB_YIELD_ALLOWED_REL}; do
        # shellcheck disable=SC2088
        [[ "$1" == "~/${entry}" ]] && return 0
    done
    _is_safe_dest "$1"
}

# ── version ──────────────────────────────────────────────────────────────────

_version=$(yq eval '.version' "${MANIFEST}")
_expected_version="$(workbench_manifest_expected_version "${MANIFEST}")"
if [[ -z "${_version}" || "${_version}" == "null" ]]; then
    err "version is required (contracts/manifest-spec.md §Field reference)."
elif [[ " ${_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED} " != *" ${_version} "* ]]; then
    err "version must be one of: ${_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED} — found '${_version}' (contracts/manifest-spec.md §Schema version 1)."
elif [[ -n "${_expected_version}" && "${_version}" != "${_expected_version}" ]]; then
    # Filename/version pairing only applies to the five recognised manifest
    # names — workbench_manifest_expected_version returns nothing (exit 1)
    # for any other basename, which happens whenever an explicit path
    # argument bypasses discovery (see the usage note above) and points at
    # a differently-named file. Such a file still validates on its
    # version: value alone, exactly as before this pairing check existed.
    err "$(basename -- "${MANIFEST}") must declare version: ${_expected_version} — found '${_version}' (docs/decisions-log.md D46)."
fi

# ── deploy[] ─────────────────────────────────────────────────────────────────

_has_deploy=$(yq eval '.deploy != null' "${MANIFEST}")
_deploy_count=0
if [[ "${_has_deploy}" == "true" ]]; then
    _deploy_count=$(yq eval '.deploy | length' "${MANIFEST}")
fi

if [[ "${_deploy_count}" -gt 0 ]]; then
    _i=0
    while [[ "${_i}" -lt "${_deploy_count}" ]]; do
        _src=$(yq eval ".deploy[${_i}].src" "${MANIFEST}")
        _dest=$(yq eval ".deploy[${_i}].dest" "${MANIFEST}")
        _dest_macos=$(yq eval ".deploy[${_i}].dest_macos" "${MANIFEST}")
        _mode=$(yq eval ".deploy[${_i}].mode" "${MANIFEST}")
        _label="deploy[${_i}] (src: ${_src})"

        if [[ "$(yq eval ".deploy[${_i}].preference | type" "${MANIFEST}")" != "!!null" ]]; then
            err "${_label}: preference applies to layers[] only (docs/decisions-log.md D174)."
        fi

        if [[ -z "${_src}" || "${_src}" == "null" ]]; then
            err "${_label}: src is required (contracts/manifest-spec.md §Field reference)."
        elif ! _is_safe_relative_path "${_src}"; then
            err "${_label}: src '${_src}' must be a path relative to the repo root, without '..' segments or a leading '/' (contracts/manifest-spec.md §Deploy semantics)."
        elif [[ ! -e "${REPO_ROOT}/${_src}" ]]; then
            warn "${_label}: src '${_src}' does not exist in the repo (checked ${REPO_ROOT}/${_src})."
        fi

        if [[ -z "${_dest}" || "${_dest}" == "null" ]]; then
            err "${_label}: dest is required (contracts/manifest-spec.md §Field reference)."
        elif ! _is_safe_dest "${_dest}"; then
            err "${_label}: dest '${_dest}' must start with ~/, contain no '..' segments, and must not target the dest denylist (contracts/manifest-spec.md §dest validation)."
        fi

        if [[ -n "${_dest_macos}" && "${_dest_macos}" != "null" ]] && ! _is_safe_dest "${_dest_macos}"; then
            err "${_label}: dest_macos '${_dest_macos}' must start with ~/, contain no '..' segments, and must not target the dest denylist (contracts/manifest-spec.md §dest validation)."
        fi

        if [[ -n "${_mode}" && "${_mode}" != "null" && "${_mode}" != "copy" && "${_mode}" != "link" && "${_mode}" != "link_tree" ]]; then
            err "${_label}: mode must be 'copy', 'link', or 'link_tree' — found '${_mode}'."
        fi

        if [[ "${_mode}" == "link_tree" && "${_src}" != "." ]]; then
            err "${_label}: mode: link_tree requires src: '.' — link_tree symlinks the whole repo as a single unit, it cannot target a subpath (contracts/manifest-spec.md)."
        fi

        _platforms_count=$(yq eval ".deploy[${_i}].platforms // [] | length" "${MANIFEST}")
        if [[ "${_platforms_count}" -gt 0 ]]; then
            _p=0
            while [[ "${_p}" -lt "${_platforms_count}" ]]; do
                _platform=$(yq eval ".deploy[${_i}].platforms[${_p}]" "${MANIFEST}")
                if [[ "${_platform}" != "linux" && "${_platform}" != "macos" ]]; then
                    err "${_label}: platforms[${_p}] must be 'linux' or 'macos' — found '${_platform}'."
                fi
                _p=$((_p + 1))
            done
        fi

        # ── lifecycle / force / yield_to (docs/decisions-log.md D81) ──
        _lifecycle=$(yq eval ".deploy[${_i}].lifecycle" "${MANIFEST}")
        _force=$(yq eval ".deploy[${_i}].force" "${MANIFEST}")
        if [[ -n "${_lifecycle}" && "${_lifecycle}" != "null" ]]; then
            case "${_lifecycle}" in
                seed|managed|generated) ;;
                *) err "${_label}: lifecycle must be 'seed', 'managed', or 'generated' — found '${_lifecycle}'." ;;
            esac
            if [[ "${_force}" == "true" && "${_lifecycle}" != "generated" ]]; then
                err "${_label}: force: true is the legacy spelling of lifecycle: generated — drop one."
            fi
            if [[ "${_mode}" == "link" || "${_mode}" == "link_tree" ]]; then
                err "${_label}: lifecycle applies to copy-mode entries; linked entries always follow the module, and the host chooses what happens to local changes."
            fi
        fi

        # '|' and ',' would corrupt core's '|'-delimited state files and the
        # comma-joined yield_to list the parser emits.
        for _pathfield in dest dest_macos; do
            _pathval=$(yq eval ".deploy[${_i}].${_pathfield}" "${MANIFEST}")
            if [[ "${_pathval}" == *'|'* || "${_pathval}" == *,* ]]; then
                err "${_label}: ${_pathfield} '${_pathval}' must not contain '|' or ','."
            fi
        done

        _yield_type=$(yq eval ".deploy[${_i}].yield_to | type" "${MANIFEST}")
        if [[ "${_yield_type}" != "!!null" ]]; then
            if [[ "${_yield_type}" != "!!seq" ]]; then
                err "${_label}: yield_to must be a list of ~/ paths — found ${_yield_type}."
            elif [[ "$(yq eval ".deploy[${_i}].yield_to | style" "${MANIFEST}")" != "flow" ]]; then
                err "${_label}: yield_to must use flow form, e.g. yield_to: [~/.a, ~/.b] — core's parser reads only that form (same as platforms)."
            else
                _yield_count=$(yq eval ".deploy[${_i}].yield_to | length" "${MANIFEST}")
                _y=0
                while [[ "${_y}" -lt "${_yield_count}" ]]; do
                    _yield_item_type=$(yq eval ".deploy[${_i}].yield_to[${_y}] | type" "${MANIFEST}")
                    _yield_item=$(yq eval ".deploy[${_i}].yield_to[${_y}]" "${MANIFEST}")
                    if [[ "${_yield_item_type}" != "!!str" ]]; then
                        err "${_label}: yield_to[${_y}] must be a string — found ${_yield_item_type}."
                    elif [[ "${_yield_item}" == *'|'* || "${_yield_item}" == *,* ]]; then
                        err "${_label}: yield_to[${_y}] '${_yield_item}' must not contain '|' or ','."
                    elif ! _is_safe_yield "${_yield_item}"; then
                        # Full dest validation: 'wb files use' can move what's
                        # at these paths aside, so they must be exactly as
                        # trustworthy as a dest.
                        err "${_label}: yield_to[${_y}] '${_yield_item}' must start with ~/, contain no '..' segments, and must not target the dest denylist (contracts/manifest-spec.md §dest validation)."
                    fi
                    _y=$((_y + 1))
                done
            fi
        fi

        _i=$((_i + 1))
    done
fi

# ── layers[] (docs/decisions-log.md D82) ─────────────────────────────────────

# Byte-identical to lib/manifest/parse.sh's copy (this file runs standalone);
# tests/check-dest-denylist-sync.sh fails if the two copies drift.
_WB_LAYER_ADAPTERS="gitconfig ssh_config tmux.conf vimrc"

# _check_layer_path <label> <field> <path>
_check_layer_path() {
    local label="$1" field="$2" p="$3"
    if [[ -z "${p}" || "${p}" == "null" ]]; then
        err "${label}: ${field} is required (contracts/manifest-spec.md §layers)."
    elif ! _is_safe_relative_path "${p}"; then
        err "${label}: ${field} '${p}' must be a path relative to the repo root, without '..' segments or a leading '/'."
    elif [[ "${p}" == *'|'* || "${p}" == *,* ]]; then
        err "${label}: ${field} '${p}' must not contain '|' or ','."
    elif [[ -L "${REPO_ROOT}/${p}" ]]; then
        err "${label}: ${field} '${p}' is a symlink — layer files must be regular files (docs/decisions-log.md D75)."
    elif [[ ! -f "${REPO_ROOT}/${p}" ]]; then
        err "${label}: ${field} '${p}' does not exist in the repo (checked ${REPO_ROOT}/${p})."
    fi
}

_layers_count=$(yq eval '.layers // [] | length' "${MANIFEST}")
_layers_seen=" "
_layers_pref_count=0
_layers_errors_before="${ERRORS}"
_li=0
while [[ "${_li}" -lt "${_layers_count}" ]]; do
    _ltool=$(yq eval ".layers[${_li}].tool" "${MANIFEST}")
    _lsrc=$(yq eval ".layers[${_li}].src" "${MANIFEST}")
    _lpos=$(yq eval ".layers[${_li}].position" "${MANIFEST}")
    _llabel="layers[${_li}] (tool: ${_ltool})"

    if [[ -z "${_ltool}" || "${_ltool}" == "null" ]]; then
        err "${_llabel}: tool is required — one of ${_WB_LAYER_ADAPTERS}."
    elif [[ " ${_WB_LAYER_ADAPTERS} " != *" ${_ltool} "* ]]; then
        err "${_llabel}: unknown adapter '${_ltool}' — one of ${_WB_LAYER_ADAPTERS} (contracts/manifest-spec.md §layers)."
    fi

    _check_layer_path "${_llabel}" src "${_lsrc}"

    if [[ -z "${_lpos}" || "${_lpos}" == "null" ]]; then
        _lpos="under"
    elif [[ "${_lpos}" != "under" && "${_lpos}" != "over" ]]; then
        err "${_llabel}: position must be 'under' or 'over' — found '${_lpos}'."
    fi

    if [[ "${_layers_seen}" == *" ${_ltool}#${_lpos} "* ]]; then
        err "${_llabel}: more than one layer for ${_ltool} at position ${_lpos} — at most one per (tool, position)."
    fi
    _layers_seen="${_layers_seen}${_ltool}#${_lpos} "

    _adopt_type=$(yq eval ".layers[${_li}].adopt | type" "${MANIFEST}")
    if [[ "${_adopt_type}" != "!!null" ]]; then
        if [[ "${_adopt_type}" != "!!seq" ]]; then
            err "${_llabel}: adopt must be a list of paths — found ${_adopt_type}."
        elif [[ "$(yq eval ".layers[${_li}].adopt | style" "${MANIFEST}")" != "flow" ]]; then
            err "${_llabel}: adopt must use flow form, e.g. adopt: [files/legacy/x] — core's parser reads only that form."
        else
            _adopt_count=$(yq eval ".layers[${_li}].adopt | length" "${MANIFEST}")
            _a=0
            while [[ "${_a}" -lt "${_adopt_count}" ]]; do
                _check_layer_path "${_llabel}" "adopt[${_a}]" "$(yq eval ".layers[${_li}].adopt[${_a}]" "${MANIFEST}")"
                _a=$((_a + 1))
            done
        fi
    fi

    # preference / summary (docs/decisions-log.md D174)
    _lpref_type=$(yq eval ".layers[${_li}].preference | type" "${MANIFEST}")
    _lpref="false"
    if [[ "${_lpref_type}" == "!!bool" ]]; then
        _lpref=$(yq eval ".layers[${_li}].preference" "${MANIFEST}")
    elif [[ "${_lpref_type}" != "!!null" ]]; then
        err "${_llabel}: preference must be true or false — found ${_lpref_type}."
    fi
    _lsum_type=$(yq eval ".layers[${_li}].summary | type" "${MANIFEST}")
    if [[ "${_lpref}" == "true" ]]; then
        _layers_pref_count=$((_layers_pref_count + 1))
        if [[ "${_lpos}" != "under" ]]; then
            err "${_llabel}: preference: true only goes with position under — an over layer records the user's own choices, not workbench's."
        fi
        if [[ "${_lsum_type}" != "!!seq" ]]; then
            err "${_llabel}: preference: true needs a summary — a list of what these defaults change, one short line each (contracts/manifest-spec.md §layers)."
        elif [[ "$(yq eval ".layers[${_li}].summary | style" "${MANIFEST}")" == "flow" ]]; then
            err "${_llabel}: summary must use block form, one '- line' per item — core's parser reads only that form."
        else
            _lsum_n=$(yq eval ".layers[${_li}].summary | length" "${MANIFEST}")
            if [[ "${_lsum_n}" -lt 1 || "${_lsum_n}" -gt 12 ]]; then
                err "${_llabel}: summary needs 1 to 12 lines — found ${_lsum_n}."
            fi
            _ls=0
            while [[ "${_ls}" -lt "${_lsum_n}" ]]; do
                _lsline_type=$(yq eval ".layers[${_li}].summary[${_ls}] | type" "${MANIFEST}")
                _lsline=$(yq eval ".layers[${_li}].summary[${_ls}]" "${MANIFEST}")
                if [[ "${_lsline_type}" != "!!str" || -z "${_lsline}" ]]; then
                    err "${_llabel}: summary[${_ls}] must be a non-empty string."
                elif [[ "${#_lsline}" -gt 80 || "${_lsline}" == *'|'* || "${_lsline}" == *' #'* || "${_lsline}" == *$'\n'* ]]; then
                    err "${_llabel}: summary[${_ls}] must be one line of at most 80 characters, without '|' or ' #'."
                fi
                _ls=$((_ls + 1))
            done
        fi
    elif [[ "${_lsum_type}" != "!!null" ]]; then
        err "${_llabel}: summary only goes with preference: true."
    fi

    _li=$((_li + 1))
done

if [[ "${_layers_count}" -gt 0 ]]; then
    info "layers: ${_layers_count} entr$([[ "${_layers_count}" -eq 1 ]] && echo y || echo ies) — needs workbench-core with Core API 1.6 or later; declare core_api: \">=1.6 <2.0\"."
fi
if [[ "${_layers_pref_count}" -gt 0 ]]; then
    info "layers: ${_layers_pref_count} preference entr$([[ "${_layers_pref_count}" -eq 1 ]] && echo y || echo ies) — needs workbench-core with Core API 1.18 or later; declare core_api: \">=1.18 <2.0\"."
    _lp_parse_sh="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/parse.sh"
    # shellcheck disable=SC1090  # path computed from this script's own location
    if [[ "${ERRORS}" -ne "${_layers_errors_before}" ]]; then
        :   # already failing; a comparison on top would only repeat it
    elif [[ -f "${_lp_parse_sh}" ]] && ( source "${_lp_parse_sh}" >/dev/null 2>&1 && declare -F workbench_manifest_layer_summary >/dev/null 2>&1 ); then
        _lp_yq="$(yq eval '.layers[] | select(.preference == true) | .tool + "|" + (.position // "") + "|" + (.summary | join("|"))' "${MANIFEST}")"
        # shellcheck disable=SC1090  # same computed path
        _lp_rt="$( source "${_lp_parse_sh}" >/dev/null 2>&1
            while IFS='|' read -r _t _p; do
                printf '%s|%s|' "${_t}" "${_p}"
                workbench_manifest_layer_summary "${MANIFEST}" "${_t}" "${_p:-under}" \
                    | awk 'BEGIN { ORS = "" } { printf "%s%s", (NR > 1 ? "|" : ""), $0 }'
                printf '\n'
            done < <(workbench_manifest_layer_preferences "${MANIFEST}") )"
        # $(...) drops the final newline of each view, so compare as they are.
        if [[ "${_lp_yq}" != "${_lp_rt}" ]]; then
            err "layers: workbench reads different preference summaries than the YAML says. YAML:"$'\n'"${_lp_yq}"$'\n'"workbench:"$'\n'"${_lp_rt}"$'\n'"(Keep each summary line on its own '- ' line under summary:, with no trailing comment.)"
        fi
        unset _lp_yq _lp_rt
    else
        warn "lib/manifest/parse.sh isn't beside this script, so the preference summaries weren't compared with the reader the engine uses."
    fi
    unset _lp_parse_sh
fi

# ── core_api / sync.enabled (new, additive) ─────────────────────────────────

_core_api=$(yq eval '.core_api' "${MANIFEST}")
if [[ -n "${_core_api}" && "${_core_api}" != "null" ]]; then
    if [[ -z "${_core_api// /}" ]]; then
        err "core_api, when given, must be a non-empty version range string (e.g. '>=1.0 <2.0') (contracts/manifest-spec.md §core_api)."
    else
        info "core_api: ${_core_api}"
    fi
else
    info "core_api not declared — register: entries (if any) will be ignored by workbench-core (deploy/sync-only, legacy-compatible manifest)."
fi

# The engine reads these with workbench_manifest_scalar (grep/sed), not yq.
# A value only yq can read passes here and is then misread on every host
# (D135: distro's commented core_api was held everywhere since v0.1.0).
# The reader is run from lib/manifest/parse.sh beside this script, in a
# subshell so its function names can't collide with the copies above. Module
# CI runs this from a full workbench-core checkout, where it is always there;
# a lone copy of this file skips the comparison with a warning.
_parse_sh="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/parse.sh"
# shellcheck disable=SC1090  # path computed from this script's own location
if [[ -f "${_parse_sh}" ]] && ( source "${_parse_sh}" >/dev/null 2>&1 && declare -F workbench_manifest_scalar >/dev/null 2>&1 ); then
    for _key in version core_api; do
        _yq_val="$(yq eval ".${_key} // \"\"" "${MANIFEST}")"
        # shellcheck disable=SC1090  # same computed path
        _rt_val="$( source "${_parse_sh}" >/dev/null 2>&1; workbench_manifest_scalar "${_key}" "${MANIFEST}" )"
        if [[ "${_yq_val}" != "${_rt_val}" ]]; then
            err "${_key}: workbench reads '${_rt_val}', YAML says '${_yq_val}'. Put comments on their own line (contracts/manifest-spec.md)."
        fi
    done
    unset _key _yq_val _rt_val
else
    warn "lib/manifest/parse.sh isn't beside this script, so version and core_api weren't compared with the reader the engine uses."
fi
unset _parse_sh

_sync_enabled=$(yq eval '.sync.enabled' "${MANIFEST}")
if [[ -n "${_sync_enabled}" && "${_sync_enabled}" != "null" ]]; then
    if [[ "${_sync_enabled}" != "true" && "${_sync_enabled}" != "false" ]]; then
        err "sync.enabled, when given, must be true or false — found '${_sync_enabled}'."
    fi
fi

_info_description=$(yq eval '.info.description' "${MANIFEST}")
if [[ -n "${_info_description}" && "${_info_description}" != "null" ]]; then
    info "info.description: ${_info_description}"
fi

_overrides_src=$(yq eval '.overrides_src' "${MANIFEST}")
if [[ -n "${_overrides_src}" && "${_overrides_src}" != "null" ]]; then
    if ! _is_safe_relative_path "${_overrides_src}"; then
        err "overrides_src '${_overrides_src}' must be a path relative to the repo root, without '..' segments or a leading '/' (contracts/manifest-spec.md §overrides_src)."
    elif [[ ! -e "${REPO_ROOT}/${_overrides_src}" ]]; then
        warn "overrides_src '${_overrides_src}' does not exist in the repo (checked ${REPO_ROOT}/${_overrides_src})."
    else
        info "overrides_src: ${_overrides_src} (deploys once to ~/.config/workbench/local/overrides/<module-name>.sh — create-once, no dest field, contracts/manifest-spec.md §overrides_src)."
    fi
fi

# ── register: (new, additive) ────────────────────────────────────────────────

_has_register=$(yq eval '.register != null' "${MANIFEST}")
if [[ "${_has_register}" == "true" && ( -z "${_core_api}" || "${_core_api}" == "null" ) ]]; then
    warn "manifest declares register: but no core_api — register: is ignored without core_api (contracts/manifest-spec.md §core_api)."
fi

_VALID_TIERS=(env core tools platform distro lazy)
_is_valid_tier() {
    local t="$1" v
    for v in "${_VALID_TIERS[@]}"; do [[ "${t}" == "${v}" ]] && return 0; done
    return 1
}

_shell_count=$(yq eval '.register.shell // [] | length' "${MANIFEST}")
_si=0
while [[ "${_si}" -lt "${_shell_count}" ]]; do
    _rsrc=$(yq eval ".register.shell[${_si}].src" "${MANIFEST}")
    _rtier=$(yq eval ".register.shell[${_si}].tier" "${MANIFEST}")
    _rdest=$(yq eval ".register.shell[${_si}].dest" "${MANIFEST}")
    _rlabel="register.shell[${_si}] (src: ${_rsrc})"

    if [[ -z "${_rsrc}" || "${_rsrc}" == "null" ]]; then
        err "${_rlabel}: src is required (contracts/manifest-spec.md §register.shell)."
    elif ! _is_safe_relative_path "${_rsrc}"; then
        err "${_rlabel}: src '${_rsrc}' must be a path relative to the repo root, without '..' segments or a leading '/'."
    elif [[ ! -e "${REPO_ROOT}/${_rsrc}" ]]; then
        warn "${_rlabel}: src '${_rsrc}' does not exist in the repo (checked ${REPO_ROOT}/${_rsrc})."
    fi

    if [[ -n "${_rdest}" && "${_rdest}" != "null" ]]; then
        err "${_rlabel}: dest is not permitted on register.shell[] entries — the destination is always engine-computed (contracts/manifest-spec.md §register.shell, docs/architecture.md principle 1)."
    fi

    if [[ -n "${_rtier}" && "${_rtier}" != "null" ]] && ! _is_valid_tier "${_rtier}"; then
        err "${_rlabel}: tier must be one of ${_VALID_TIERS[*]} — found '${_rtier}'."
    fi

    _si=$((_si + 1))
done

_installers_count=$(yq eval '.register.installers // [] | length' "${MANIFEST}")
_ii=0
while [[ "${_ii}" -lt "${_installers_count}" ]]; do
    _isrc=$(yq eval ".register.installers[${_ii}].src" "${MANIFEST}")
    _ilabel="register.installers[${_ii}] (src: ${_isrc})"

    if [[ -z "${_isrc}" || "${_isrc}" == "null" ]]; then
        err "${_ilabel}: src is required."
    elif ! _is_safe_relative_path "${_isrc}"; then
        err "${_ilabel}: src '${_isrc}' must be a path relative to the repo root, without '..' segments or a leading '/'."
    elif [[ ! -e "${REPO_ROOT}/${_isrc}" ]]; then
        warn "${_ilabel}: src '${_isrc}' does not exist in the repo (checked ${REPO_ROOT}/${_isrc})."
    fi

    _ii=$((_ii + 1))
done

_getters_count=$(yq eval '.register.getters // [] | length' "${MANIFEST}")
_gi=0
while [[ "${_gi}" -lt "${_getters_count}" ]]; do
    _gname=$(yq eval ".register.getters[${_gi}].name" "${MANIFEST}")
    _gfunc=$(yq eval ".register.getters[${_gi}].function" "${MANIFEST}")
    _glabel="register.getters[${_gi}] (name: ${_gname})"

    if [[ -z "${_gname}" || "${_gname}" == "null" ]]; then
        err "${_glabel}: name is required."
    fi
    if [[ -z "${_gfunc}" || "${_gfunc}" == "null" ]]; then
        err "${_glabel}: function is required."
    fi

    _gi=$((_gi + 1))
done

# ── hooks.post_deploy (unchanged) ────────────────────────────────────────────

_hook_declared=$(yq eval '.hooks.post_deploy != null' "${MANIFEST}")

if [[ "${_hook_declared}" == "true" ]]; then
    warn "manifest declares a post_deploy hook — remember allow_hooks: true is required per machine, in host_vars (docs/guide/module-authoring.md#hooks)."

    _command_type=$(yq eval '.hooks.post_deploy.command | type' "${MANIFEST}")
    if [[ "${_command_type}" == "!!str" ]]; then
        err "hooks.post_deploy.command must be a list (argv form), not a string — found a string. A string would be silently word-split."
    elif [[ "${_command_type}" != "!!seq" ]]; then
        err "hooks.post_deploy.command is required and must be a non-empty list."
    else
        _command_len=$(yq eval '.hooks.post_deploy.command | length' "${MANIFEST}")
        if [[ "${_command_len}" -eq 0 ]]; then
            err "hooks.post_deploy.command must be a non-empty list."
        else
            _command0=$(yq eval '.hooks.post_deploy.command[0]' "${MANIFEST}")
            if ! _is_safe_relative_path "${_command0}"; then
                err "hooks.post_deploy.command[0] '${_command0}' must be a path relative to the repo root, without '..' segments or a leading '/'."
            elif [[ ! -e "${REPO_ROOT}/${_command0}" ]]; then
                err "hooks.post_deploy.command[0] '${_command0}' does not exist in the repo (checked ${REPO_ROOT}/${_command0})."
            fi
        fi
    fi

    _run_on=$(yq eval '.hooks.post_deploy.run_on' "${MANIFEST}")
    if [[ -n "${_run_on}" && "${_run_on}" != "null" ]]; then
        case "${_run_on}" in
            changed|always|initial) ;;
            *) err "hooks.post_deploy.run_on must be changed, always, or initial — found '${_run_on}'." ;;
        esac
    fi

    _timeout=$(yq eval '.hooks.post_deploy.timeout' "${MANIFEST}")
    if [[ -n "${_timeout}" && "${_timeout}" != "null" ]]; then
        if ! [[ "${_timeout}" =~ ^[0-9]+$ ]] || [[ "${_timeout}" -eq 0 ]]; then
            err "hooks.post_deploy.timeout must be a positive integer — found '${_timeout}'."
        fi
    fi
fi

# ── services[] (docs/decisions-log.md D137, Core API 1.15) ──────────────────

# Byte-for-byte the same rules as lib/manifest/parse.sh's _wb_service_*
# helpers (this file runs standalone, like the dest denylist above).
_svc_token_ok() {
    local LC_ALL=C
    [[ -n "$1" ]] || return 1
    case "$1" in
        *[!A-Za-z0-9._/:=@+-]*) return 1 ;;
    esac
    return 0
}

_svc_name_ok() {
    local LC_ALL=C
    [[ "$1" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]
}

_svc_watch_ok() {
    local p="$1" rest seg
    # shellcheck disable=SC2088
    [[ "${p}" == "~/"* ]] || return 1
    rest="${p#\~/}"
    [[ -n "${rest}" ]] || return 1
    _svc_token_ok "${rest}" || return 1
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

# _svc_flow_list <label> <yq-path> <expected-item-type-message>
# Checks that a field, when present, is a flow-form list of strings. Prints
# nothing; returns 0 when absent or fine, 1 after reporting an error.
_svc_flow_list() {
    local label="$1" path="$2" type n i item_type
    type="$(yq eval "${path} | type" "${MANIFEST}")"
    [[ "${type}" == "!!null" ]] && return 0
    if [[ "${type}" != "!!seq" ]]; then
        err "${label}: ${path##*.} must be a list — found ${type}."
        return 1
    fi
    if [[ "$(yq eval "${path} | style" "${MANIFEST}")" != "flow" ]]; then
        err "${label}: ${path##*.} must use flow form, e.g. ${path##*.}: [a, b] — core's parser reads only that form."
        return 1
    fi
    n="$(yq eval "${path} | length" "${MANIFEST}")"
    i=0
    while [[ "${i}" -lt "${n}" ]]; do
        item_type="$(yq eval "${path}[${i}] | type" "${MANIFEST}")"
        if [[ "${item_type}" != "!!str" ]]; then
            err "${label}: ${path##*.}[${i}] must be a string — found ${item_type}."
            return 1
        fi
        i=$((i + 1))
    done
    return 0
}

_services_type=$(yq eval '.services | type' "${MANIFEST}")
_services_count=0
_services_errors_before="${ERRORS}"
if [[ "${_services_type}" != "!!null" ]]; then
    if [[ "${_services_type}" != "!!seq" ]]; then
        err "services must be a list of entries — found ${_services_type} (contracts/manifest-spec.md §services)."
    else
        _services_count=$(yq eval '.services | length' "${MANIFEST}")
    fi
fi

_services_seen=" "
_vi=0
while [[ "${_vi}" -lt "${_services_count}" ]]; do
    _v_entry_type=$(yq eval ".services[${_vi}] | type" "${MANIFEST}")
    _vname=$(yq eval ".services[${_vi}].name" "${MANIFEST}")
    _vlabel="services[${_vi}] (name: ${_vname})"
    if [[ "${_v_entry_type}" != "!!map" ]]; then
        err "${_vlabel}: each entry must be a map with name and command — found ${_v_entry_type}."
        _vi=$((_vi + 1))
        continue
    fi

    # name
    if [[ -z "${_vname}" || "${_vname}" == "null" ]]; then
        err "${_vlabel}: name is required (contracts/manifest-spec.md §services)."
    elif [[ "${_vname}" == *--* ]]; then
        err "${_vlabel}: name must not contain '--' — workbench uses it to separate the parts of a unit name."
    elif ! _svc_name_ok "${_vname}"; then
        err "${_vlabel}: name must be lowercase letters and digits in words joined by single '-' (e.g. build, sync-now)."
    elif [[ "${_services_seen}" == *" ${_vname} "* ]]; then
        err "${_vlabel}: name '${_vname}' is used twice — names are unique within a manifest."
    fi
    _services_seen="${_services_seen}${_vname} "

    # unknown keys
    while IFS= read -r _vkey; do
        [[ -z "${_vkey}" ]] && continue
        case "${_vkey}" in
            name|command|watch|at_login|platforms) ;;
            *) err "${_vlabel}: unknown key '${_vkey}' — one of name, command, watch, at_login, platforms. (workbench-core ignores it with a warning, but a typo here would silently drop a setting.)" ;;
        esac
    done < <(yq eval ".services[${_vi}] | keys | .[]" "${MANIFEST}")

    # command
    _vcmd_type=$(yq eval ".services[${_vi}].command | type" "${MANIFEST}")
    if [[ "${_vcmd_type}" == "!!str" ]]; then
        err "${_vlabel}: command must be a list (argv form), not a string — found a string. A string would be silently word-split."
    elif [[ "${_vcmd_type}" != "!!seq" ]]; then
        err "${_vlabel}: command is required and must be a non-empty list."
    elif [[ "$(yq eval ".services[${_vi}].command | length" "${MANIFEST}")" -eq 0 ]]; then
        err "${_vlabel}: command must be a non-empty list."
    elif _svc_flow_list "${_vlabel}" ".services[${_vi}].command"; then
        _vn=$(yq eval ".services[${_vi}].command | length" "${MANIFEST}")
        _vc=0
        while [[ "${_vc}" -lt "${_vn}" ]]; do
            _varg=$(yq eval ".services[${_vi}].command[${_vc}]" "${MANIFEST}")
            if ! _svc_token_ok "${_varg}"; then
                err "${_vlabel}: command[${_vc}] '${_varg}' may only use A-Z a-z 0-9 . _ / : = @ + - (no spaces, quotes, '%', '\$' or ',': a unit file and a plist carry it unquoted)."
            fi
            _vc=$((_vc + 1))
        done
        _vcmd0=$(yq eval ".services[${_vi}].command[0]" "${MANIFEST}")
        if ! _is_safe_relative_path "${_vcmd0}"; then
            err "${_vlabel}: command[0] '${_vcmd0}' must be a path relative to the repo root, without '..' segments or a leading '/'."
        elif [[ -L "${REPO_ROOT}/${_vcmd0}" ]]; then
            err "${_vlabel}: command[0] '${_vcmd0}' is a symlink — it must be a regular file (docs/decisions-log.md D75)."
        elif [[ ! -f "${REPO_ROOT}/${_vcmd0}" ]]; then
            err "${_vlabel}: command[0] '${_vcmd0}' does not exist in the repo as a regular file (checked ${REPO_ROOT}/${_vcmd0})."
        elif [[ ! -x "${REPO_ROOT}/${_vcmd0}" ]]; then
            err "${_vlabel}: command[0] '${_vcmd0}' is not executable — run 'chmod +x ${_vcmd0}' and commit it."
        fi
    fi

    # watch
    _vwatch_n=0
    if _svc_flow_list "${_vlabel}" ".services[${_vi}].watch"; then
        _vwatch_n=$(yq eval ".services[${_vi}].watch // [] | length" "${MANIFEST}")
        _vw=0
        while [[ "${_vw}" -lt "${_vwatch_n}" ]]; do
            _vwp=$(yq eval ".services[${_vi}].watch[${_vw}]" "${MANIFEST}")
            if ! _svc_watch_ok "${_vwp}"; then
                err "${_vlabel}: watch[${_vw}] '${_vwp}' must be ~/ followed by a path of A-Z a-z 0-9 . _ / : = @ + - with no '.', '..' or empty segment."
            fi
            _vw=$((_vw + 1))
        done
    fi

    # at_login
    _vlogin_type=$(yq eval ".services[${_vi}].at_login | type" "${MANIFEST}")
    _vlogin=false
    if [[ "${_vlogin_type}" == "!!bool" ]]; then
        _vlogin=$(yq eval ".services[${_vi}].at_login" "${MANIFEST}")
    elif [[ "${_vlogin_type}" != "!!null" ]]; then
        err "${_vlabel}: at_login must be true or false — found ${_vlogin_type}."
    fi

    # platforms
    if _svc_flow_list "${_vlabel}" ".services[${_vi}].platforms"; then
        _vpn=$(yq eval ".services[${_vi}].platforms // [] | length" "${MANIFEST}")
        _vp=0
        while [[ "${_vp}" -lt "${_vpn}" ]]; do
            _vplat=$(yq eval ".services[${_vi}].platforms[${_vp}]" "${MANIFEST}")
            if [[ "${_vplat}" != "linux" && "${_vplat}" != "macos" ]]; then
                err "${_vlabel}: platforms[${_vp}] must be 'linux' or 'macos' — found '${_vplat}'."
            fi
            _vp=$((_vp + 1))
        done
    fi

    # a service with no trigger never runs
    if [[ "${_vwatch_n}" -eq 0 && "${_vlogin}" != "true" ]]; then
        err "${_vlabel}: needs a trigger — give it a watch list, or at_login: true."
    fi

    _vi=$((_vi + 1))
done

if [[ "${_services_count}" -gt 0 ]]; then
    info "services: ${_services_count} entr$([[ "${_services_count}" -eq 1 ]] && echo y || echo ies) — needs workbench-core with Core API 1.15 or later; declare core_api: \">=1.15 <2.0\". Users allow them per machine (wb services enable)."
    if [[ -z "${_core_api}" || "${_core_api}" == "null" ]]; then
        warn "manifest declares services: but no core_api — services: is ignored without core_api (contracts/manifest-spec.md §services)."
    fi
    # Same discipline as version and core_api above: the engine reads this
    # block with its own awk reader, so what it reads has to be what yq reads.
    _parse_sh="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/parse.sh"
    _svc_reader_ok="false"
    # shellcheck disable=SC1090  # path computed from this script's own location
    if [[ -f "${_parse_sh}" ]] && ( source "${_parse_sh}" >/dev/null 2>&1 && declare -F workbench_manifest_service_entries >/dev/null 2>&1 ); then
        _svc_reader_ok="true"
    fi
    if [[ "${ERRORS}" -ne "${_services_errors_before}" ]]; then
        :   # already failing; a comparison on top would only repeat it
    elif [[ "${_svc_reader_ok}" == "true" ]]; then
        _svc_yq_view="$(yq eval '.services[] | .name + "|" + ((.at_login // false) | tostring) + "|" + ((.platforms // []) | join(",")) + "|" + ((.watch // []) | join(",")) + "|" + (.command | join("|"))' "${MANIFEST}")"
        # shellcheck disable=SC1090  # same computed path
        _svc_rt_view="$( source "${_parse_sh}" >/dev/null 2>&1; workbench_manifest_service_entries "${MANIFEST}" )"
        if [[ "${_svc_yq_view}" != "${_svc_rt_view}" ]]; then
            err "services: workbench reads a different block than the YAML says. YAML:"$'\n'"${_svc_yq_view}"$'\n'"workbench:"$'\n'"${_svc_rt_view}"$'\n'"(Put comments on their own line, and keep each service's keys at one indent under its '- '.)"
        fi
        unset _svc_yq_view _svc_rt_view
    else
        warn "lib/manifest/parse.sh isn't beside this script, so the services block wasn't compared with the reader the engine uses."
    fi
    unset _svc_reader_ok
    unset _parse_sh
fi

if [[ "${_deploy_count}" -eq 0 && "${_layers_count}" -eq 0 && "${_hook_declared}" != "true" && "${_shell_count}" -eq 0 && "${_services_count}" -eq 0 && ( -z "${_overrides_src}" || "${_overrides_src}" == "null" ) ]]; then
    warn "manifest has no deploy entries, no register.shell entries, no hooks, and no overrides_src — this is a valid clone-only manifest, but confirm that was deliberate."
fi

# ── Summary ──────────────────────────────────────────────────────────────────

echo
if [[ "${ERRORS}" -eq 0 ]]; then
    info "${MANIFEST}: valid (${WARNINGS} warning(s))."
    exit 0
else
    err "${MANIFEST}: ${ERRORS} error(s), ${WARNINGS} warning(s)."
    exit 1
fi
