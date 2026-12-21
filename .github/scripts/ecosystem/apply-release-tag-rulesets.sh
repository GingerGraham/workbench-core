#!/usr/bin/env bash
# .github/scripts/ecosystem/apply-release-tag-rulesets.sh
#
# Creates or updates the two rulesets that protect v* tags in core and every
# module repository (D181). Run by hand, by a repository admin signed in to
# gh. Prints what it would do; --apply does it. workbench-template isn't
# included: nothing is released from it.
#
# Usage: apply-release-tag-rulesets.sh [--apply] [<repo>...]
set -euo pipefail

OWNER="GingerGraham"
# workbench-core-release-bot. The App is private, so GitHub answers 404 when a
# user asks for it by name. The id is shown in its settings, and in any ruleset
# that lets it bypass.
RELEASE_APP_ID=4806997
ADMIN_ROLE_ID=5   # GitHub's built-in repository "admin" role
CORE_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)"

apply="false"
repos=()
for arg in "$@"; do
    case "${arg}" in
        --apply) apply="true" ;;
        -*) echo "unknown flag: ${arg}" >&2; exit 2 ;;
        *) repos+=("${arg}") ;;
    esac
done
if [[ "${#repos[@]}" -eq 0 ]]; then
    repos=(workbench-core)
    while IFS='|' read -r name url _; do
        [[ -z "${name}" || "${name}" == \#* ]] && continue
        repo="${url##*/}"
        repos+=("${repo%.git}")
    done < "${CORE_ROOT}/lib/modules/modules.list"
fi

# ruleset <name> <bypass actor json> <rules json>
ruleset() {
    printf '{"name":"%s","target":"tag","enforcement":"active","bypass_actors":[%s],"conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},"rules":[%s]}' \
        "$1" "$2" "$3"
}

app_actor="{\"actor_id\":${RELEASE_APP_ID},\"actor_type\":\"Integration\",\"bypass_mode\":\"always\"}"
admin_actor="{\"actor_id\":${ADMIN_ROLE_ID},\"actor_type\":\"RepositoryRole\",\"bypass_mode\":\"always\"}"

create_name="release tags: created only by the release App"
delete_name="release tags: deleted only by an admin"
create_body="$(ruleset "${create_name}" "${app_actor}" \
    '{"type":"creation"},{"type":"update"}')"
delete_body="$(ruleset "${delete_name}" "${admin_actor}" '{"type":"deletion"}')"

put_ruleset() {
    local repo="$1" name="$2" body="$3" id method path
    id="$(gh api "repos/${OWNER}/${repo}/rulesets" --jq ".[] | select(.name == \"${name}\") | .id")"
    method="POST"
    path="repos/${OWNER}/${repo}/rulesets"
    if [[ -n "${id}" ]]; then
        method="PUT"
        path="${path}/${id}"
    fi
    echo "${repo}: ${method} ${name}"
    [[ "${apply}" == "true" ]] || return 0
    gh api --method "${method}" "${path}" --input - <<< "${body}" --jq '"  enforcement: \(.enforcement)"'
}

for repo in "${repos[@]}"; do
    put_ruleset "${repo}" "${create_name}" "${create_body}"
    put_ruleset "${repo}" "${delete_name}" "${delete_body}"
done
[[ "${apply}" == "true" ]] || echo "Nothing changed. Re-run with --apply."
