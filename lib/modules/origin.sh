#!/usr/bin/env bash
# lib/modules/origin.sh — where a module comes from, and what that allows
# (D181).
#
# "official" means the module's repository is core's own or one core ships in
# lib/modules/modules.list. It is worked out from the repository url each time
# and never stored, so changing a module's url can't leave an old answer
# behind. A user's own catalog/modules.list is not consulted: it can add
# names, but it can't make a repository official.

_wb_origin_lib_dir="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd)"
# shellcheck disable=SC2015
command -v _workbench_register_script_version &>/dev/null && _workbench_register_script_version "lib/modules/origin.sh" "0.1.0" || true

# workbench_repo_is_official <canonical-repo>
# One awk pass. It relies on every shipped url having the form
# https://github.com/<owner>/<repo>.git, which tests/check-immutable-release.sh
# holds modules.list to.
workbench_repo_is_official() {
    [[ -n "$1" ]] || return 1
    [[ "$1" == "github.com/gingergraham/workbench-core" ]] && return 0
    awk -F'|' -v want="$1" '
        /^#/ || NF < 2 { next }
        {
            repo = tolower($2)
            sub(/^https:\/\//, "", repo)
            sub(/\.git$/, "", repo)
            if (repo == want) { found = 1; exit }
        }
        END { exit !found }' "${_wb_origin_lib_dir}/modules.list"
}
