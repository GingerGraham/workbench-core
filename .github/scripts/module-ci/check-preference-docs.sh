#!/usr/bin/env bash
# check-preference-docs.sh [--check|--write] — run from a module repo root.
#
# A module's preference layers (docs/decisions-log.md D<new>) list what
# they change in the manifest's summary:. The module's docs carry the same
# list, generated between two marker lines, so the page people read and
# the question workbench asks can't drift apart:
#   <!-- workbench:preferences:start -->
#   <!-- workbench:preferences:end -->
# --check (default) fails when the section is missing or differs.
# --write rewrites it in place.
# Bash 3.2.
set -euo pipefail

mode="${1:---check}"
case "${mode}" in --check|--write) ;; *) echo "usage: $0 [--check|--write]" >&2; exit 2 ;; esac

core_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=/dev/null
source "${core_dir}/lib/manifest/parse.sh"

start='<!-- workbench:preferences:start -->'
end='<!-- workbench:preferences:end -->'

manifest=""
for f in workbench.yml workbench.yaml wb.yml wb.yaml; do
    if [[ -f "${f}" ]]; then manifest="${f}"; break; fi
done
if [[ -z "${manifest}" ]] || [[ -z "$(workbench_manifest_layer_preferences "${manifest}")" ]]; then
    echo "No preference layers — nothing to check."
    exit 0
fi

docs=()
for f in README.md docs/*.md; do
    [[ -f "${f}" ]] || continue
    grep -qxF "${start}" "${f}" && docs+=("${f}")
done
if [[ "${#docs[@]}" -ne 1 ]]; then
    echo "FAIL: ${manifest} has preference layers, so exactly one of README.md or docs/*.md needs the lines" >&2
    echo "      ${start}" >&2
    echo "      ${end}" >&2
    echo "      found in ${#docs[@]} file(s). Add them where the module describes its defaults, then run: $0 --write" >&2
    exit 1
fi
doc="${docs[0]}"
if ! grep -qxF "${end}" "${doc}"; then
    echo "FAIL: ${doc} has the start marker but no '${end}' line." >&2
    exit 1
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-prefdocs.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

{
    printf '%s\n' "${start}"
    printf '<!-- Generated from the summary: lines in %s. Edit them there, then run workbench-core'"'"'s .github/scripts/module-ci/check-preference-docs.sh --write. -->\n' "${manifest}"
    while IFS='|' read -r tool position; do
        case "${tool}" in
            vimrc)      name="vim" ;;
            tmux.conf)  name="tmux" ;;
            gitconfig)  name="git" ;;
            ssh_config) name="ssh" ;;
            *)          name="${tool}" ;;
        esac
        # shellcheck disable=SC2016  # backticks are markdown, not a command
        printf '\n**%s** (`%s`)\n\n' "${name}" "${tool}"
        workbench_manifest_layer_summary "${manifest}" "${tool}" "${position:-under}" | sed 's/^/- /'
    done < <(workbench_manifest_layer_preferences "${manifest}")
    printf '\n%s\n' "${end}"
} > "${work}/generated"

awk -v s="${start}" -v e="${end}" -v gen="${work}/generated" '
    $0 == s { while ((getline l < gen) > 0) print l; skip = 1; next }
    skip && $0 == e { skip = 0; next }
    !skip { print }
' "${doc}" > "${work}/new"

if cmp -s "${doc}" "${work}/new"; then
    echo "OK: ${doc} matches the summaries in ${manifest}."
    exit 0
fi
if [[ "${mode}" == "--write" ]]; then
    cat "${work}/new" > "${doc}"
    echo "Wrote the preferences section in ${doc}."
    exit 0
fi
echo "FAIL: ${doc}'s preferences section differs from ${manifest}'s summaries:" >&2
diff -u -L "${doc}" -L "generated from ${manifest}" "${doc}" "${work}/new" >&2 || true
echo "Run: $0 --write" >&2
exit 1
