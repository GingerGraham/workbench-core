#!/usr/bin/env bash
# .github/scripts/module-release/candidate-tag.sh <X.Y.Z> [<severity> <pr-title>]
#
# Names the next release candidate for a branch that would release as
# X.Y.Z (docs/decisions-log.md D188, D189) and prints it:
#
#   vX.Y.Z-rc.N
#
# N counts on from the candidates already tagged for X.Y.Z. Run from the
# repository's own checkout, with every tag fetched.
#
# Exits 1 without printing a tag when X.Y.Z isn't above every release tag
# in the repository. compute-bump.sh counts from the newest release in the
# branch's own history, so a branch cut before main's latest release can
# work out a version that is already out. Its candidates would sit below
# that release, and nobody on 'wb track --rc' would ever be offered them.
#
# With <severity> (what compute-bump.sh worked out from the branch's commits)
# and the title of the branch's open pull request, it also exits 1 when the
# two differ. The candidate's version comes from the commits; the release's
# comes from the title, because the pull request is squash-merged. If they
# differ, testers on 'wb track --rc' can be left on a candidate whose
# release never comes.
#
# Dev/release tooling only: runs on GitHub-hosted runners, bash 4+ allowed.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=.github/scripts/module-release/lib.sh
source "${SCRIPT_DIR}/lib.sh"

next="${1:-}"
branch_sev="${2:-}"
title="${3:-}"
if [[ ! "${next}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { [[ -n "${branch_sev}" ]] && [[ -z "${title}" ]]; }; then
    echo "candidate-tag: usage: candidate-tag.sh <X.Y.Z> [<severity> <pr-title>]" >&2
    exit 2
fi

if [[ -n "${title}" ]]; then
    title_sev="$(_rel_commit_severity "${title}")"
    if [[ "${title_sev}" != "${branch_sev}" ]]; then
        if [[ "${title_sev}" == "none" ]]; then
            what="wouldn't release at all"
        else
            what="makes a ${title_sev} release"
        fi
        case "${branch_sev}" in
            major) want="add ! after its type, as in feat!:" ;;
            minor) want="give it the type feat" ;;
            *)     want="give it the type fix or perf" ;;
        esac
        echo "::error::The commits on this branch make a ${branch_sev} release, but the pull request's title ('${title}') ${what}, and the title is what releases. To match the commits, ${want}, then run this again." >&2
        exit 1
    fi
fi

# _cand_cmp <a> <b> — -1, 0 or 1 for two X.Y.Z versions.
_cand_cmp() {
    local -a a b
    local i
    IFS='.' read -r -a a <<< "$1"
    IFS='.' read -r -a b <<< "$2"
    for i in 0 1 2; do
        if (( a[i] > b[i] )); then echo 1; return; fi
        if (( a[i] < b[i] )); then echo -1; return; fi
    done
    echo 0
}

highest=""
while IFS= read -r tag; do
    [[ "${tag}" =~ ^v?([0-9]+\.[0-9]+\.[0-9]+)$ ]] || continue
    if [[ -z "${highest}" || "$(_cand_cmp "${BASH_REMATCH[1]}" "${highest}")" == "1" ]]; then
        highest="${BASH_REMATCH[1]}"
    fi
done < <(git tag --list)

if [[ -n "${highest}" && "$(_cand_cmp "${next}" "${highest}")" != "1" ]]; then
    echo "::error::This branch would release as v${next}, but v${highest} is already out, so nobody would be offered its candidates. Merge main into the branch, then run this again." >&2
    exit 1
fi

last=0
while IFS= read -r tag; do
    n="${tag##*-rc.}"
    [[ "${n}" =~ ^[0-9]+$ ]] || continue
    (( n > last )) && last="${n}"
done < <(git tag --list "v${next}-rc.*")

printf 'v%s-rc.%s\n' "${next}" "$(( last + 1 ))"
