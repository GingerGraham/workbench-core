#!/usr/bin/env bash
# tests/check-module-policy.sh — D183: the policy file and blocked.list
# refuse what they should, by repository, and an unusable file blocks.
#
# The policy path is fixed and must be root-owned, so these tests replace the
# two functions that say so after sourcing the file. There is no setting that
# does this outside a test.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
export XDG_DATA_HOME="${WORK}/data" XDG_CONFIG_HOME="${WORK}/config" HOME="${WORK}/home"
mkdir -p "${HOME}"
# shellcheck source=lib/sync/state.sh
source "${REPO_ROOT}/lib/sync/state.sh"
# shellcheck source=lib/modules/origin.sh
source "${REPO_ROOT}/lib/modules/origin.sh"
# shellcheck source=lib/modules/policy.sh
source "${REPO_ROOT}/lib/modules/policy.sh"

if [[ "$(workbench_policy_file)" == "/etc/workbench/policy.conf" ]] \
    && [[ "$(WORKBENCH_POLICY_FILE=/tmp/x workbench_policy_file)" == "/etc/workbench/policy.conf" ]]; then
    ok "the policy path is fixed"
else
    fail "the policy path can be moved"
fi
real_owner_check="$(declare -f _wb_policy_root_owned)"
workbench_policy_file()  { printf '%s\n' "${WORK}/policy.conf"; }
workbench_blocked_file() { printf '%s\n' "${WORK}/blocked.list"; }
_wb_policy_root_owned()  { return 0; }

policy() { printf '%s\n' "$@" > "${WORK}/policy.conf"; }
expect() {   # <allow|refuse> <repo> <official> <what>
    local got="allow"
    workbench_policy_refuses "$2" "$3" >/dev/null && got="refuse"
    if [[ "${got}" == "$1" ]]; then ok "$4"; else fail "$4: got ${got}"; fi
}
GIT="github.com/gingergraham/workbench-git"

rm -f "${WORK}/policy.conf"
expect allow github.com/x/y false "no file: anything goes"
policy 'deny github.com/evil/*'
expect refuse github.com/evil/thing false "deny owner/*"
expect allow github.com/evilish/thing false "deny owner/* isn't a prefix match on the owner"
expect allow github.com/x/y false "only deny rules: the rest is allowed"
policy 'deny GitHub.com/Evil/Thing.git'
expect refuse github.com/evil/thing false "GitHub rules ignore case and .git"
policy 'allow official'
expect allow "${GIT}" true "allow official: official"
expect refuse github.com/x/y false "allow official: anything else"
policy 'allow github.com/org/*'
expect refuse "${GIT}" true "an allow list without 'allow official' refuses official modules"
policy 'allow github.com/org/*' 'deny github.com/org/bad'
expect refuse github.com/org/bad false "deny beats allow"
expect allow github.com/org/good false "allow owner/*"
policy 'allow official'
expect refuse "" false "a repository that can't be named isn't on an allow list"

problem() { if [[ -n "$(workbench_policy_problem)" ]]; then ok "$1: blocks"; else fail "$1: accepted"; fi; }
no_problem() { if [[ -z "$(workbench_policy_problem)" ]]; then ok "$1: fine"; else fail "$1: $(workbench_policy_problem)"; fi; }
rm -f "${WORK}/policy.conf";            no_problem "no file"
policy '# comment' '' '  allow official  ' 'deny git.example.com/team/sub/*'; no_problem "comments, blanks, spaces"
policy 'alow official';                 problem "a misspelt rule"
policy 'allow *';                       problem "a bare wildcard"
policy 'allow github.com/*/thing';      problem "a wildcard in the middle"
policy 'deny https://github.com/a/b';   problem "a full url"
rm -f "${WORK}/policy.conf"; mkdir "${WORK}/policy.conf"; problem "a directory"
rmdir "${WORK}/policy.conf"; ln -s "${WORK}/nowhere" "${WORK}/policy.conf"; problem "a dangling link"
rm -f "${WORK}/policy.conf"

# The real ownership check. Meaningful as a normal user, which CI is.
eval "${real_owner_check}"
if [[ "$(id -u)" -ne 0 ]]; then
    policy 'allow official'; problem "a file the user owns"
fi
touch "${WORK}/loose"; chmod 666 "${WORK}/loose"
if _wb_policy_root_owned "${WORK}/loose"; then fail "a world-writable file passes"; else ok "a world-writable file doesn't pass"; fi
rm -f "${WORK}/policy.conf"

SHA="0123456789abcdef0123456789abcdef01234567"
printf '%s|%s|stolen token\n%s|*|abandoned\n' "${GIT}" "${SHA}" "github.com/x/y" > "${WORK}/blocked.list"
blocked() {   # <yes|no> <repo> <sha> <what>
    local got="no"
    workbench_blocked_reason "$2" "$3" >/dev/null && got="yes"
    if [[ "${got}" == "$1" ]]; then ok "$4"; else fail "$4: got ${got}"; fi
}
blocked yes "${GIT}" "${SHA}" "withdrawn commit"
blocked no "${GIT}" "ffffffffffffffffffffffffffffffffffffffff" "another commit of the same module"
blocked yes github.com/x/y "${SHA}" "a whole repository"
blocked no "${GIT}" "" "nothing deployed yet"
if [[ "$(workbench_blocked_reason "${GIT}" "${SHA}")" == "withdrawn: stolen token" ]]; then ok "the reason is shown"; else fail "reason"; fi
if [[ ! -s "${REPO_ROOT}/lib/modules/blocked.list" ]] || ! grep -Ev '^[a-z0-9.-]+/[A-Za-z0-9._/-]+\|([0-9a-f]{40}|\*)\|.+$' "${REPO_ROOT}/lib/modules/blocked.list"; then
    ok "the shipped blocked.list is well formed"
else
    fail "the shipped blocked.list has a malformed row"
fi

# What 'wb status' tells the user, by cause.
module() { mkdir -p "$(workbench_module_dir "$1")"; printf 'REPO_URL=https://%s.git\nTRACK_MODE=%s\nRESOLVED_SHA=%s\n' "$2" "$3" "${SHA}" > "$(workbench_module_conf_path "$1")"; }
_wb_policy_root_owned() { return 0; }
says() {   # <module> <text the line must have> <what>
    local line
    line="$(workbench_module_block_line "$1")"
    if [[ "${line}" == *"$2"* ]]; then ok "$3"; else fail "$3: '${line}'"; fi
}
module git github.com/GingerGraham/workbench-git latest
says git "withdrawn: stolen token. 'wb update git'" "withdrawn, following releases: update moves off it"
workbench_module_conf_set git TRACK_MODE tag:v1.0.0
says git "'wb track git --latest'" "withdrawn, pinned: track moves off it"
module mine github.com/a/b latest
if workbench_module_block_line mine >/dev/null; then fail "an allowed module has a block line"; else ok "an allowed module has none"; fi
policy 'deny github.com/a/*'
says mine "'wb remove mine'" "denied: names the rule and what the user can do"

# Trust rules and report mode.
policy 'trust official';                 problem "trust official"
policy 'report now';                     problem "report with a word after it"
policy '  report  ' 'trust github.com/org/*'; no_problem "report and trust lines"
policy 'allow official' 'allow github.com/org/*' 'trust github.com/org/*'
if [[ "$(workbench_policy_trust_rule github.com/org/tools)" == "github.com/org/*" ]]; then ok "a trust rule matches"; else fail "trust rule"; fi
if workbench_policy_trusts_repo github.com/org/tools; then ok "trusted for everyone when allowed"; else fail "allowed and trusted: not trusted"; fi
module tools github.com/org/tools latest
if [[ "$(workbench_module_origin tools)" == "trusted" ]]; then ok "origin: trusted by the policy"; else fail "origin: $(workbench_module_origin tools)"; fi
policy 'allow official' 'trust github.com/org/*'
if workbench_policy_trusts_repo github.com/org/tools; then fail "trust widened the allow list"; else ok "trust doesn't allow what the allow list refuses"; fi
policy 'trust github.com/org/*' 'deny github.com/org/tools'
if workbench_policy_trusts_repo github.com/org/tools; then fail "trusted a denied repository"; else ok "deny beats trust"; fi
policy 'trust github.com/org/*'
if workbench_policy_refuses github.com/x/y false >/dev/null; then fail "a trust line turned on the allow list"; else ok "a trust line isn't an allow line"; fi
policy 'report' 'allow official' 'trust github.com/org/*'
if workbench_policy_trusts_repo github.com/org/tools; then fail "report mode trusted"; else ok "report mode trusts nothing"; fi
if workbench_module_refusal mine "${SHA}" >/dev/null; then fail "report mode refused"; else ok "report mode refuses nothing"; fi
if [[ "$(workbench_module_report_refusal mine)" == "not on the allow list" ]]; then ok "report mode says what it would refuse"; else fail "report: '$(workbench_module_report_refusal mine)'"; fi
module mine github.com/x/y latest
if [[ "$(workbench_module_refusal mine "${SHA}")" == "withdrawn: abandoned" ]]; then ok "report mode still refuses a withdrawn version"; else fail "withdrawn in report mode"; fi
rm -f "${WORK}/policy.conf"
if workbench_policy_report_only || workbench_policy_trusts_repo github.com/org/tools; then fail "no file: report or trust"; else ok "no file: no report mode, no trust"; fi

# 'wb policy check' against a file that isn't installed.
# shellcheck source=lib/core/functions.sh
source "${REPO_ROOT}/lib/core/functions.sh"
# shellcheck source=lib/modules/policy-check.sh
source "${REPO_ROOT}/lib/modules/policy-check.sh"
printf 'allow official\nalow github.com/x/*\n' > "${WORK}/candidate"
out="$(workbench_cmd_policy check --file "${WORK}/candidate" 2>&1)"; rc=$?
if [[ "${rc}" -eq 1 && "${out}" == *"line 2 is not a rule"* && "${out}" == *"Installed like this"* ]]; then
    ok "check: a broken candidate fails and says why"
else
    fail "check, broken candidate (exit ${rc}): ${out}"
fi
printf 'allow github.com/org/*\ntrust github.com/org/*\ntrust github.com/vendor/*\n' > "${WORK}/candidate"
out="$(workbench_cmd_policy check --file "${WORK}/candidate" https://github.com/org/tools https://github.com/vendor/x 2>&1)"; rc=$?
if [[ "${rc}" -eq 0 && "${out}" == *'trusted by "trust github.com/org/*"'* && "${out}" == *"refused: not on the allow list"* \
    && "${out}" == *'"trust github.com/vendor/*" names repositories the other rules refuse'* ]]; then
    ok "check: verdicts for named repositories, and a trust rule that can't apply"
else
    fail "check, good candidate (exit ${rc}): ${out}"
fi
printf 'report\nallow official\n' > "${WORK}/candidate"
if [[ "$(workbench_cmd_policy check --file "${WORK}/candidate" https://github.com/x/y 2>&1)" == *"would be refused (report mode): not on the allow list"* ]]; then
    ok "check: report mode says 'would be refused'"
else
    fail "check: report mode verdict"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
