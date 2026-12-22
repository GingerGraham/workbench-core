#!/usr/bin/env bash
# tests/check-policy-loader-zsh.sh — D184: with a policy file, the loader
# decides the same thing under zsh as under bash, for modules from GitHub.
# v2.45.0 refused every module under zsh when the file had an allow list,
# official ones included, and printed "command not found: tr" once per module.
#
# A copy of the tree reads its own policy file, as in
# tests/check-module-policy-effects.sh. Skipped where zsh isn't installed.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v zsh >/dev/null 2>&1; then
    echo "SKIP: zsh is not installed"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export GIT_CONFIG_NOSYSTEM=1

TREE="${WORK}/tree"
POLICY="${WORK}/policy.conf"
mkdir -p "${TREE}"
cp -R "${REPO_ROOT}/bin" "${REPO_ROOT}/lib" "${TREE}/"
[[ -f "${REPO_ROOT}/VERSION" ]] && cp "${REPO_ROOT}/VERSION" "${TREE}/"
for f in "${TREE}"/bin/wb "${TREE}"/lib/*.sh "${TREE}"/lib/*/*.sh; do
    sed "s|/etc/workbench/policy.conf|${POLICY}|g" "${f}" > "${f}.tmp" && mv "${f}.tmp" "${f}"
done
chmod +x "${TREE}/bin/wb"
printf '\n_wb_policy_root_owned() { return 0; }\n' >> "${TREE}/lib/modules/policy.sh"

export XDG_DATA_HOME="${WORK}/data" XDG_CONFIG_HOME="${WORK}/config" XDG_CACHE_HOME="${WORK}/cache"
export HOME="${WORK}/home" ZDOTDIR="${WORK}/home"
mkdir -p "${HOME}"
# shellcheck source=lib/sync/state.sh
source "${TREE}/lib/sync/state.sh"

# Two modules installed from local folders, then given GitHub urls: the
# loader reads only REPO_URL and the deployed files, and GitHub urls are the
# ones whose canonical form goes through the path handling.
for m in good other; do
    mkdir -p "${WORK}/${m}/shell"
    git init -q -b main "${WORK}/${m}"
    git -C "${WORK}/${m}" config user.email t@t.com
    git -C "${WORK}/${m}" config user.name Test
    printf 'version: 2\ncore_api: ">=1.0 <2.0"\nregister:\n  shell:\n    - src: shell/x.sh\n' > "${WORK}/${m}/workbench.yml"
    echo "zsh_policy_${m}() { :; }" > "${WORK}/${m}/shell/x.sh"
    git -C "${WORK}/${m}" add -A
    git -C "${WORK}/${m}" commit -q -m v1
    git -C "${WORK}/${m}" tag v1.0.0
    bash "${TREE}/bin/wb" add "${m}" "file://${WORK}/${m}" --private --accept-third-party </dev/null >/dev/null 2>&1
done
workbench_module_conf_set good REPO_URL "https://github.com/GingerGraham/workbench-git.git"
workbench_module_conf_set other REPO_URL "https://github.com/someone/other.git"

# <shell>: prints which of the two functions a new shell has, and any error.
loaded() {
    "$1" -ic "source '${TREE}/lib/loader.sh'
        for f in zsh_policy_good zsh_policy_other; do
            command -v \$f >/dev/null 2>&1 && printf '%s ' \$f
        done" 2>&1 | grep -vE 'job control|process group'
}

for mode in enforce report; do
    if [[ "${mode}" == "report" ]]; then
        printf 'report\nallow official\n' > "${POLICY}"
        want="zsh_policy_good zsh_policy_other "
    else
        printf 'allow official\n' > "${POLICY}"
        want="zsh_policy_good "
    fi
    for sh in bash zsh; do
        out="$(loaded "${sh}")"
        if [[ "${out}" == *"not found"* ]]; then
            fail "${sh}, ${mode}: a command went missing: ${out}"
        elif [[ "${out}" == *"${want}" && "${out}" != *"not loading good"* ]]; then
            ok "${sh}, ${mode}: the official module loads$([[ "${mode}" == enforce ]] && echo ', the other is refused')"
        else
            fail "${sh}, ${mode}: got '${out}'"
        fi
    done
done

# A withdrawn version, with no policy file at all: the row names the
# repository in its canonical form, so it only matches if that form is right
# under zsh too.
rm -f "${POLICY}"
sha="$(workbench_module_conf_get good RESOLVED_SHA "")"
printf 'github.com/gingergraham/workbench-git|%s|test withdrawal\n' "${sha}" > "${TREE}/lib/modules/blocked.list"
for sh in bash zsh; do
    out="$(loaded "${sh}")"
    if [[ "${out}" == *"not found"* ]]; then
        fail "${sh}, withdrawn: a command went missing: ${out}"
    elif [[ -n "${sha}" && "${out}" == *"not loading good: withdrawn: test withdrawal"* && "${out}" == *"zsh_policy_other "* && "${out}" != *"zsh_policy_good "* ]]; then
        ok "${sh}, withdrawn: the withdrawn version doesn't load, the other module does"
    else
        fail "${sh}, withdrawn: got '${out}'"
    fi
done
: > "${TREE}/lib/modules/blocked.list"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
