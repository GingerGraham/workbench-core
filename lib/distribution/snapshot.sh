#!/usr/bin/env bash
# lib/distribution/snapshot.sh — snapshots/ directory management: naming,
# the atomic `current` symlink swap, and pruning (docs/architecture.md §9.3).
# Generalises the atomic-symlink-swap/pruning *pattern* workbench-precursor's
# self-sync "release mode" (scripts/sync.sh) already established for itself
# — every module, core included, gets the identical mechanism here.

_wb_snapshot_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/sync/state.sh
[[ -f "${_wb_snapshot_lib_dir}/../sync/state.sh" ]] && source "${_wb_snapshot_lib_dir}/../sync/state.sh"

# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/distribution/snapshot.sh" "0.3.0" || true

# Default retention: keep this many snapshots per module, pruning the rest.
: "${WORKBENCH_SNAPSHOT_KEEP:=3}"

# _wb_slugify <string>
# Filesystem-safe slug: lowercase (via tr, bash-3.2-safe), anything outside
# [a-z0-9._-] collapsed to '-'. Used to build the <ref-slug> half of
# snapshots/<ref-slug>-<shortsha>/ from an arbitrary TRACK_REF (a branch
# name can contain '/', which a directory component must not).
_wb_slugify() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9._-' '-'
}

# workbench_snapshot_dirname <ref> <shortsha>
workbench_snapshot_dirname() {
    printf '%s-%s\n' "$(_wb_slugify "$1")" "$2"
}

# workbench_snapshot_path <module> <ref> <shortsha>
workbench_snapshot_path() {
    printf '%s/snapshots/%s\n' "$(workbench_module_dir "$1")" "$(workbench_snapshot_dirname "$2" "$3")"
}

# workbench_snapshot_swap <module> <new_snapshot_dir>
# Flips <module>/current to point at <new_snapshot_dir> — no window where
# `current` resolves to a partially-written directory (the new snapshot is
# always written out fully, under its own final name, before this is ever
# called). Uses `ln -sfn` directly against the final `current` path, the
# same primitive workbench-precursor's own release-mode symlink swap used
# (scripts/sync.sh release_sync()) — deliberately NOT a temp-symlink-then-
# `mv` pattern: `mv src dest` treats an existing symlink-to-directory `dest`
# as a directory to move *into* (POSIX/GNU/BSD mv all do this the same way),
# so it would silently nest the new snapshot inside the old one instead of
# replacing `current` — this is the exact footgun donor code's own comment
# on this warns about. `ln -sfn` (GNU) / `ln -sfh` (BSD/macOS, `-n`/`-h` are
# ln's "don't follow an existing symlink destination" flag on their
# respective platforms) unlinks the old symlink and creates the new one in
# its place — no directory-traversal ambiguity, and no window where the
# path points at a wrong or partial target (it's either the previous
# snapshot or the new one, never a half-written third state).
workbench_snapshot_swap() {
    local module="$1" new_dir="$2"
    local module_dir current_link
    module_dir="$(workbench_module_dir "${module}")"
    current_link="${module_dir}/current"

    [[ -d "${new_dir}" ]] || { log_error "workbench_snapshot_swap: ${new_dir} does not exist"; return 1; }

    mkdir -p "${module_dir}"
    # GNU coreutils ln (Linux) accepts -n for this; BSD ln (macOS) does not
    # recognise -n but accepts -h for the identical behaviour — there is no
    # single flag both accept, so try -n first and fall back to -h rather
    # than branching on WORKBENCH_OS (keeps this working under whatever `ln`
    # is actually on PATH, not just the platform's usual default).
    if ! ln -sfn "${new_dir}" "${current_link}" 2>/dev/null; then
        ln -sfh "${new_dir}" "${current_link}"
    fi
}

# workbench_snapshot_seal <snapshot_dir>   (writable paths on stdin)
# Makes a snapshot read-only, as the architecture says it is once written
# (D120): nothing can write into a module's own content by accident — an
# editor, a tool run from a linked directory, a hook. Each line on stdin is
# a path relative to the snapshot that a link-mode deploy points at; those
# stay writable (D81 lets a user edit through a link, then holds the
# change), and so does the one directory each sits in, so an editor that
# saves by rename still works. A line of '.' means the whole snapshot is a
# link target: the snapshot is made fully writable again, since an earlier
# pass (a staged first sync seals before any link entry exists) may have
# sealed it. The result depends only on the arguments, never on the mode a
# previous pass left. Always read stdin: pass a here-string, or </dev/null
# for a full seal.
#
# Hardening, not a gate: a failure to change modes (a filesystem without
# permission bits) warns once and returns 0.
workbench_snapshot_seal() {
    local dir="$1" rel path
    local -a writable=()
    while IFS= read -r rel; do
        [[ -z "${rel}" ]] && continue
        if [[ "${rel}" == "." ]]; then
            workbench_snapshot_unseal "${dir}"
            return 0
        fi
        writable+=("${rel%/}")
    done
    [[ -d "${dir}" ]] || return 0
    if ! chmod -R a-w "${dir}" 2>/dev/null; then
        log_warn "workbench_snapshot_seal: couldn't make ${dir} read-only"
        return 0
    fi
    # Empty-array expansion fails under bash 3.2's set -u; guard on the count.
    if [[ "${#writable[@]}" -gt 0 ]]; then
        for rel in "${writable[@]}"; do
            path="${dir}/${rel}"
            [[ -e "${path}" ]] || continue
            chmod -R u+w "${path}" 2>/dev/null
            chmod u+w "$(dirname "${path}")" 2>/dev/null
        done
    fi
    return 0
}

# workbench_snapshot_unseal <dir>
# Gives the owner write access to a whole tree again, ahead of deleting it.
workbench_snapshot_unseal() {
    [[ -e "$1" ]] && chmod -R u+w "$1" 2>/dev/null
    return 0
}

# workbench_snapshot_remove <dir>
# Deletes a snapshot: a sealed directory can't have its contents removed, so
# unseal first. The only way core deletes one.
workbench_snapshot_remove() {
    workbench_snapshot_unseal "$1"
    rm -rf "$1"
}

# ── Snapshots fetched ahead of use (D185) ─────────────────────────────────────
# The timer downloads and checks a newer version of a module that doesn't
# update itself, without making it current. The module's 'prefetched' file
# names that snapshot. There is at most one: a newer one replaces it, so
# versions nobody switched to can't push out the ones 'wb revert' offers.
# Once it is current the name no longer counts.

# workbench_snapshot_prefetched <module>
# Prints the basename of the snapshot downloaded ahead and not in use, if any.
workbench_snapshot_prefetched() {
    local module_dir marker name current=""
    module_dir="$(workbench_module_dir "$1")"
    marker="${module_dir}/prefetched"
    [[ -f "${marker}" ]] || return 0
    name="$(head -n 1 "${marker}" 2>/dev/null)"
    [[ -n "${name}" && -d "${module_dir}/snapshots/${name}" ]] || return 0
    [[ -L "${module_dir}/current" ]] && current="$(basename "$(readlink "${module_dir}/current")")"
    [[ "${name}" == "${current}" ]] && return 0
    printf '%s\n' "${name}"
}

# workbench_snapshot_set_prefetched <module> <snapshot-dir>
# Remembers the snapshot, seals it, and removes the one it replaces.
workbench_snapshot_set_prefetched() {
    local module="$1" dir="$2" module_dir earlier
    module_dir="$(workbench_module_dir "${module}")"
    earlier="$(workbench_snapshot_prefetched "${module}")"
    if [[ -n "${earlier}" && "${earlier}" != "$(basename "${dir}")" ]]; then
        workbench_snapshot_remove "${module_dir}/snapshots/${earlier}"
        rm -f "${module_dir}/sums/${earlier}"
    fi
    basename "${dir}" > "${module_dir}/prefetched"
    workbench_snapshot_seal "${dir}" < /dev/null
    _wb_snapshot_trim_verdicts "${module}"
}

# _wb_snapshot_trim_verdicts <module>
# scan.verdicts holds a line per scanned version. Keep the ones whose snapshot
# is still on disk.
_wb_snapshot_trim_verdicts() {
    local module_dir file keep="" row sha snap found
    module_dir="$(workbench_module_dir "$1")"
    file="${module_dir}/scan.verdicts"
    [[ -f "${file}" ]] || return 0
    while IFS= read -r row; do
        [[ -z "${row}" ]] && continue
        sha="${row%%|*}"
        found="false"
        for snap in "${module_dir}/snapshots"/*; do
            [[ -d "${snap}" ]] || continue
            case "$(basename "${snap}")" in *"${sha:0:7}"*) found="true"; break ;; esac
        done
        [[ "${found}" == "true" ]] && keep="${keep}${row}"$'\n'
    done < "${file}"
    if [[ -n "${keep}" ]]; then
        printf '%s' "${keep}" > "${file}.tmp" && mv "${file}.tmp" "${file}"
    else
        rm -f "${file}"
    fi
}

# workbench_snapshot_prune <module> [keep_count]
# Removes snapshot directories beyond the retention window, oldest first by
# mtime — when each was fetched (tar -m, fetch-tarball.sh) — never
# touching whatever `current` points at (even if it would
# otherwise fall outside the retention count — a manually-pinned old
# snapshot some other mechanism still references is never the thing this
# function deletes out from under it).
workbench_snapshot_prune() {
    local module="$1" keep="${2:-${WORKBENCH_SNAPSHOT_KEEP}}"
    local module_dir snapshots_dir current_target
    module_dir="$(workbench_module_dir "${module}")"
    snapshots_dir="${module_dir}/snapshots"
    [[ -d "${snapshots_dir}" ]] || return 0

    # Plain `readlink` (no -f) is sufficient and portable: workbench_snapshot_swap
    # always writes `current` as an absolute-path symlink (workbench_snapshot_path
    # builds from workbench_module_dir, itself absolute), so there's no relative
    # target to resolve. `-f` is a GNU coreutils extension BSD/macOS readlink
    # does not have at all — using it here would silently break pruning's own
    # "never delete what current points at" guarantee on macOS (current_target
    # would come back empty, matching nothing).
    current_target=""
    [[ -L "${module_dir}/current" ]] && current_target="$(readlink "${module_dir}/current" 2>/dev/null || true)"

    local -a all=()
    local d
    while IFS= read -r d; do
        [[ -n "${d}" ]] && all+=("${d}")
    done < <(find "${snapshots_dir}" -mindepth 1 -maxdepth 1 -type d -exec ls -1dt {} + 2>/dev/null)

    # Snapshots a held file is pinned to (docs/decisions-log.md D81) are
    # never pruned — they hold changes the user hasn't decided about yet.
    local pinned=""
    command -v workbench_files_pinned_snapshots &>/dev/null && pinned="$(workbench_files_pinned_snapshots "${module}")"

    # A snapshot fetched ahead and not in use isn't a version to keep: it is
    # neither counted nor removed here (D185).
    local prefetched
    prefetched="$(workbench_snapshot_prefetched "${module}")"

    local i count=0
    for ((i = 0; i < ${#all[@]}; i++)); do
        [[ -n "${prefetched}" && "$(basename "${all[$i]}")" == "${prefetched}" ]] && continue
        count=$((count + 1))
        [[ "${count}" -le "${keep}" ]] && continue
        [[ -n "${current_target}" && "${all[$i]}" == "${current_target}" ]] && continue
        if [[ -n "${pinned}" ]] && grep -qxF "$(basename "${all[$i]}")" <<< "${pinned}"; then
            continue
        fi
        workbench_snapshot_remove "${all[$i]}"
        rm -f "${module_dir}/sums/$(basename "${all[$i]}")"
        log_info "workbench_snapshot_prune: removed old snapshot ${all[$i]}"
    done
    _wb_snapshot_trim_verdicts "${module}"
}
