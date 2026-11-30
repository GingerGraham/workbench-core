#!/usr/bin/env bash
# tests/check-spec-examples.sh — every manifest example in
# contracts/manifest-spec.md must pass lib/manifest/validate.sh.
#
# An example is a fenced yaml block whose first line is a comment naming a
# manifest file: "# workbench.yml", "# workbench.yaml", "# wb.yml",
# "# wb.yaml" or "# .dotfiles-sync.yml", optionally followed by more text on
# that line. Each is written under that filename in its own scratch
# directory. Every file the example names (src:, command[0], overrides_src:)
# is created empty, so the validator checks the manifest and not the
# example's imaginary repository.
#
# Fragments (a block that starts with `core_api:` or `register:`, say) have
# no filename comment and are not checked: they aren't whole manifests.
#
# Requires mikefarah/yq v4 on PATH; skips (not fails) without it, as
# tests/check-manifest-validate.sh does. Bash 3.2: awk, no mapfile.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SPEC="${REPO_ROOT}/contracts/manifest-spec.md"
VALIDATE="${REPO_ROOT}/lib/manifest/validate.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v yq &>/dev/null || ! yq --version 2>&1 | grep -qE 'mikefarah|version v4'; then
    echo "SKIP: mikefarah/yq v4 not on PATH — lib/manifest/validate.sh needs it, skipping this check."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# ── Extract: one directory per example, holding the manifest under its own
# filename. The directory's number is the example's order in the spec. ──────
awk -v out="${WORK}" '
    /^```yaml[[:space:]]*$/ { in_block = 1; first = 1; next }
    /^```[[:space:]]*$/     { in_block = 0; fh = ""; next }
    !in_block               { next }
    first {
        first = 0
        name = ""
        if (match($0, /^# (workbench\.yml|workbench\.yaml|wb\.yml|wb\.yaml|\.dotfiles-sync\.yml)([^A-Za-z0-9._-]|$)/)) {
            line = $0
            sub(/^# /, "", line)
            sub(/[^A-Za-z0-9._-].*$/, "", line)
            name = line
        }
        if (name == "") { skip = 1; next }
        skip = 0
        count++
        dir = out "/ex" count
        system("mkdir -p " dir)
        fh = dir "/" name
        print $0 > fh
        next
    }
    !skip && fh != "" { print $0 > fh }
' "${SPEC}"

count=0
for dir in "${WORK}"/ex*/; do
    [[ -d "${dir}" ]] && count=$((count + 1))
done

if [[ "${count}" -ge 3 ]]; then
    ok "found ${count} manifest examples in contracts/manifest-spec.md"
else
    fail "expected at least 3 manifest examples in contracts/manifest-spec.md, found ${count} — has the '# workbench.yml' first-line convention changed?"
fi

# _wb_example_touch <dir> <relative path>
# Creates the path an example names: a directory when it ends in '/', an
# empty executable file otherwise (a service or hook command must be one).
_wb_example_touch() {
    local dir="$1" rel="$2"
    case "${rel}" in
        ''|/*|*..*) return 0 ;;
        */) mkdir -p "${dir}/${rel}" ;;
        *)
            mkdir -p "${dir}/$(dirname -- "${rel}")"
            : > "${dir}/${rel}"
            chmod +x "${dir}/${rel}"
            ;;
    esac
}

for dir in "${WORK}"/ex*/; do
    [[ -d "${dir}" ]] || continue
    dir="${dir%/}"
    manifest=""
    for candidate in workbench.yml workbench.yaml wb.yml wb.yaml .dotfiles-sync.yml; do
        [[ -f "${dir}/${candidate}" ]] && manifest="${dir}/${candidate}"
    done
    [[ -n "${manifest}" ]] || continue
    label="$(basename -- "${dir}")/$(basename -- "${manifest}")"

    # src: and overrides_src: values.
    while IFS= read -r rel; do
        _wb_example_touch "${dir}" "${rel}"
    done < <(sed -nE \
        -e 's/^[[:space:]]*-?[[:space:]]*(overrides_)?src:[[:space:]]*//p' "${manifest}" \
        | sed -E -e 's/[[:space:]]+#.*$//' -e 's/^"(.*)"$/\1/' -e "s/^'(.*)'\$/\\1/")

    # command[0] of a flow-form command: ["x", ...] (hooks, and services).
    while IFS= read -r rel; do
        _wb_example_touch "${dir}" "${rel}"
    done < <(sed -nE 's/^[[:space:]]*command:[[:space:]]*\[[[:space:]]*"?([^",]*)"?.*$/\1/p' "${manifest}")

    if out="$("${VALIDATE}" "${manifest}" 2>&1)"; then
        ok "${label}: the example validates"
    else
        fail "${label}: the example fails lib/manifest/validate.sh"
        printf '%s\n' "${out}" | sed 's/^/        /'
    fi
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
