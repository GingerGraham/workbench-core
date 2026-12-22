#!/usr/bin/env bash
# tests/check-module-policy-effects.sh — D183: what a policy file and a
# withdrawn version do to 'wb add', 'wb status', the loader, 'wb tools',
# 'wb functions', bundles and background services, end to end.
#
# The policy path is fixed at /etc/workbench/policy.conf and must be owned by
# root, so most of this runs on a copy of the tree in which that path points
# into the work directory and the ownership test passes. The last part runs
# against the real path, and only on a CI runner that has passwordless sudo.
#
# SC2030/SC2031: new_home sets HOME in this shell on purpose; the fixture
#   builders run in subshells with their own HOME.
# SC2016: the loader's probe script is single-quoted so the shell it runs in
#   expands it.
# SC2329: _wb_have_tty is redefined in the subshell and called by the engine.
# shellcheck disable=SC2030,SC2031,SC2016,SC2329
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export GIT_CONFIG_NOSYSTEM=1 WORKBENCH_PAGER=cat

# ── A copy of the tree whose policy path is ours ────────────────────────────
TREE="${WORK}/tree"
POLICY="${WORK}/policy.conf"
mkdir -p "${TREE}"
cp -R "${REPO_ROOT}/bin" "${REPO_ROOT}/lib" "${TREE}/"
[[ -f "${REPO_ROOT}/VERSION" ]] && cp "${REPO_ROOT}/VERSION" "${TREE}/"
[[ -d "${REPO_ROOT}/contracts" ]] && cp -R "${REPO_ROOT}/contracts" "${TREE}/"
[[ -d "${REPO_ROOT}/docs" ]] && cp -R "${REPO_ROOT}/docs" "${TREE}/"
# Both -i forms differ between GNU and BSD sed; a temporary file works on both.
for f in "${TREE}"/bin/wb "${TREE}"/lib/*.sh "${TREE}"/lib/*/*.sh; do
    sed "s|/etc/workbench/policy.conf|${POLICY}|g" "${f}" > "${f}.tmp" && mv "${f}.tmp" "${f}"
done
chmod +x "${TREE}/bin/wb"
# The ownership check can't pass for a file this user made, so it passes here.
# The real check is exercised by tests/check-module-policy.sh and, at the end
# of this suite, against the real path.
printf '\n_wb_policy_root_owned() { return 0; }\n' >> "${TREE}/lib/modules/policy.sh"
WB="${TREE}/bin/wb"

# ── Module repositories ─────────────────────────────────────────────────────
make_module() {   # <name>
    local module="$1"
    (
        export HOME="${WORK}/buildhome"
        mkdir -p "${HOME}"
        git init -q --bare "${WORK}/${module}.git"
        git clone -q "${WORK}/${module}.git" "${WORK}/src-${module}" 2>/dev/null
        cd "${WORK}/src-${module}" || exit 1
        git config user.email t@t.com; git config user.name Test
        mkdir -p shell files
        printf '%s_marker() { echo %s-loaded; }\n' "${module//-/_}" "${module}" > shell/m.sh
        printf 'export %s_OVERRIDE=1\n' "$(printf '%s' "${module}" | tr 'a-z-' 'A-Z_')" > files/override.sh
        cat > workbench.yml <<MANIFEST
version: 2
core_api: ">=1.0 <2.0"
register:
  shell:
    - src: shell/m.sh
overrides_src: files/override.sh
MANIFEST
        git add -A; git commit -q -m v1; git branch -M main
        git push -q origin main 2>/dev/null
        git tag v1.0.0; git push -q origin v1.0.0 2>/dev/null
    )
}
make_module mod-one
make_module mod-two
make_module mod-three

new_home() {
    export HOME="${WORK}/home-$1"
    export XDG_DATA_HOME="${HOME}/.local/share"
    export XDG_CONFIG_HOME="${HOME}/.config"
    rm -rf "${HOME}"
    mkdir -p "${XDG_CONFIG_HOME}/workbench/catalog"
    {
        printf 'mod-one|file://%s|true\n' "${WORK}/mod-one.git"
        printf 'mod-two|file://%s|true\n' "${WORK}/mod-two.git"
        printf 'mod-three|file://%s|true\n' "${WORK}/mod-three.git"
    } > "${XDG_CONFIG_HOME}/workbench/catalog/modules.list"
    printf 'trio|mod-one,mod-two,mod-three\n' > "${XDG_CONFIG_HOME}/workbench/catalog/bundles.list"
    rm -f "${POLICY}"
}
run() {
    if command -v setsid >/dev/null 2>&1; then
        setsid -w bash "${WB}" "$@" </dev/null 2>&1
    else
        bash "${WB}" "$@" </dev/null 2>&1
    fi
}
policy() { printf '%s\n' "$@" > "${POLICY}"; }
registered() { grep -q '^REGISTERED=true' "${XDG_DATA_HOME}/workbench/modules/$1/sync.conf" 2>/dev/null; }
snapshot() { ( cd "${XDG_DATA_HOME}/workbench/modules" 2>/dev/null && find "$1" -type f -exec cksum {} + 2>/dev/null | sort ); }

# ── 1. Adding: denied, not on the allow list, allowed ──────────────────────
new_home add
policy "deny file:${WORK}/mod-one.git"
out="$(run add mod-one --accept-third-party)"
if [[ "${out}" == *"isn't allowed on this machine"* && "${out}" == *"deny file:"* ]] && ! registered mod-one; then
    ok "a denied repository is refused, with the rule named, and nothing is left"
else
    fail "denied add: ${out}"
fi
policy "allow official"
out="$(run add mod-one --accept-third-party)"
if [[ "${out}" == *"not on the allow list"* ]] && ! registered mod-one; then
    ok "a repository outside the allow list is refused"
else
    fail "allow-list add: ${out}"
fi
policy "allow file:/*"
run add mod-one --accept-third-party >/dev/null
if registered mod-one; then ok "a repository on the allow list is added"; else fail "allowed add did not register"; fi

# ── 2. A rule added and removed again leaves the module as it was ──────────
before="$(snapshot mod-one)"
policy "deny file:/*"
run status >/dev/null
rm -f "${POLICY}"
run status >/dev/null
after="$(snapshot mod-one)"
if [[ -n "${before}" && "${before}" == "${after}" ]]; then
    ok "adding then removing a deny rule leaves the module's files and state unchanged"
else
    fail "module changed across a deny rule"
fi

# ── 3. wb status says why, for each cause ───────────────────────────────────
policy "deny file:/*"
out="$(run status)"
if [[ "${out}" == *"blocked"* && "${out}" == *"deny file:"* ]]; then ok "status: denied"; else fail "status denied: ${out}"; fi
policy "allow official"
out="$(run status)"
if [[ "${out}" == *"blocked"* && "${out}" == *"not on the allow list"* ]]; then ok "status: not on the allow list"; else fail "status allow list: ${out}"; fi
# The blocked line says what the user can do, and doesn't say where the rules are kept (D186).
blocked_line="$(printf '%s\n' "${out}" | grep "blocked:" | head -n 1)"
if [[ -n "${blocked_line}" && "${blocked_line}" != *"${POLICY}"* && "${blocked_line}" != *"policy.conf"* && "${blocked_line}" != *"Whoever manages"* ]]; then
    ok "status: the blocked line doesn't name the policy file"
else
    fail "status blocked line: ${blocked_line}"
fi
policy "allow official" "alow nonsense"
out="$(run status)"
if [[ "${out}" == *"can't be used"* && "${out}" != *"blocked"*"mod-one"* ]]; then
    ok "status: an unusable file is named once, and no module is marked blocked"
else
    fail "status unusable: ${out}"
fi
policy "report" "deny file:/*"
out="$(run status)"
if [[ "${out}" == *"report mode"* && "${out}" == *"would be blocked"* ]]; then ok "status: report mode names what it would block"; else fail "status report: ${out}"; fi
rm -f "${POLICY}"

# A withdrawn version, following releases, then pinned.
sha="$(workbench_sha=$(grep '^RESOLVED_SHA=' "${XDG_DATA_HOME}/workbench/modules/mod-one/sync.conf" | cut -d= -f2); printf '%s' "${workbench_sha}")"
repo="file:${WORK}/mod-one.git"
blocked_row() { printf '%s|%s|%s\n' "$1" "$2" "$3" > "${TREE}/lib/modules/blocked.list"; }
canonical="$(bash -c "source '${TREE}/lib/sync/state.sh'; workbench_canonical_repo '${WORK}/mod-one.git'" 2>/dev/null)"
[[ -n "${canonical}" ]] || canonical="${repo}"
blocked_row "${canonical}" "${sha}" "test withdrawal"
out="$(run status)"
if [[ "${out}" == *"blocked"* && "${out}" == *"withdrawn: test withdrawal"* ]]; then
    ok "status: a withdrawn version"
else
    fail "status withdrawn: ${out}"
fi
# blocked and paused at once says blocked
printf 'PAUSED=true\n' >> "${XDG_DATA_HOME}/workbench/modules/mod-one/sync.conf" 2>/dev/null || true
out="$(run status)"
if [[ "${out}" == *"blocked"* ]]; then ok "status: blocked wins when the module is also paused"; else fail "status blocked+paused: ${out}"; fi
sed -i.bak '/^PAUSED=true/d' "${XDG_DATA_HOME}/workbench/modules/mod-one/sync.conf"; rm -f "${XDG_DATA_HOME}/workbench/modules/mod-one/sync.conf.bak"

# The shipped list is empty; the next sections start from that.
: > "${TREE}/lib/modules/blocked.list"

# ── 4. The loader: a refused module contributes nothing ─────────────────────
new_home loader
policy "allow file:/*"
run add mod-one mod-two --accept-third-party >/dev/null
mkdir -p "${XDG_CONFIG_HOME}/workbench/local/overrides"
cp "${WORK}/src-mod-one/files/override.sh" "${XDG_CONFIG_HOME}/workbench/local/overrides/mod-one.sh"
cp "${WORK}/src-mod-two/files/override.sh" "${XDG_CONFIG_HOME}/workbench/local/overrides/mod-two.sh"
load_shell() {   # <what to print>
    HOME="${HOME}" XDG_DATA_HOME="${XDG_DATA_HOME}" XDG_CONFIG_HOME="${XDG_CONFIG_HOME}" \
        bash -c "source '${TREE}/lib/loader.sh' 2>&1; $1" 2>&1 </dev/null
}
out="$(load_shell 'echo "ONE=${MOD_ONE_OVERRIDE:-unset} TWO=${MOD_TWO_OVERRIDE:-unset}"; type mod_one_marker >/dev/null 2>&1 && echo one-fn; type mod_two_marker >/dev/null 2>&1 && echo two-fn')"
if [[ "${out}" == *"ONE=1 TWO=1"* && "${out}" == *"one-fn"* && "${out}" == *"two-fn"* && "${out}" != *"not loading"* ]]; then
    ok "loader: with a policy that allows both, both load and nothing extra is said"
else
    fail "loader baseline: $(printf "%s" "${out}" | tr "\n" " ")"
fi
policy "deny file:${WORK}/mod-one.git"
out="$(load_shell 'echo "ONE=${MOD_ONE_OVERRIDE:-unset} TWO=${MOD_TWO_OVERRIDE:-unset}"; type mod_one_marker >/dev/null 2>&1 && echo one-fn; type mod_two_marker >/dev/null 2>&1 && echo two-fn')"
if [[ "${out}" == *"not loading mod-one"* && "${out}" == *"ONE=unset TWO=1"* && "${out}" != *"one-fn"* && "${out}" == *"two-fn"* ]]; then
    ok "loader: a denied module's shell content and overrides file are skipped; the other loads"
else
    fail "loader deny: $(printf "%s" "${out}" | tr "\n" " ")"
fi
rm -f "${POLICY}"
blocked_row "$(bash -c "source '${TREE}/lib/sync/state.sh'; workbench_canonical_repo '${WORK}/mod-two.git'" 2>/dev/null)" "*" "gone"
out="$(load_shell 'echo "ONE=${MOD_ONE_OVERRIDE:-unset} TWO=${MOD_TWO_OVERRIDE:-unset}"; type mod_two_marker >/dev/null 2>&1 && echo two-fn')"
if [[ "${out}" == *"not loading mod-two: withdrawn: gone"* && "${out}" == *"TWO=unset"* && "${out}" != *"two-fn"* && "${out}" == *"ONE=1"* ]]; then
    ok "loader: a withdrawn module is skipped (blocked.list row, no policy file)"
else
    fail "loader withdrawn: ${out}"
fi
: > "${TREE}/lib/modules/blocked.list"
out="$(load_shell 'echo done')"
if [[ "${out}" == "done" ]]; then ok "loader: no policy file and an empty list print nothing"; else fail "loader quiet: ${out}"; fi

# A shell that loaded the policy code leaves no more behind than one that didn't.
state() { load_shell 'declare -F | sed "s/^declare -f //" | sort; compgen -v | sort' | grep -v '^$' | md5sum 2>/dev/null || true; }
without="$(state)"
policy "allow file:/*"
with="$(state)"
rm -f "${POLICY}"
if [[ -n "${without}" && "${without}" == "${with}" ]]; then
    ok "loader: a policy file adds no function or variable to the shell"
else
    fail "loader: a policy file changes the names left in the shell"
fi

# ── 5. wb tools and wb functions ────────────────────────────────────────────
new_home tools
mkdir -p "${WORK}/src-mod-one/installers"
(
    cd "${WORK}/src-mod-one" || exit 1
    printf 'install-policyprobe() { echo probe-ran > "%s/probe-ran"; }\n' "${WORK}" > installers/probe.sh
    cat > workbench.yml <<MANIFEST
version: 2
core_api: ">=1.0 <2.0"
register:
  shell:
    - src: shell/m.sh
  installers:
    - src: installers/probe.sh
MANIFEST
    git add -A; git commit -q -m v2; git tag v2.0.0; git push -q origin main v2.0.0 2>/dev/null
)
policy "allow file:/*"
run add mod-one --accept-third-party >/dev/null
out="$(run tools list)"
if [[ "${out}" == *"policyprobe"* ]]; then ok "tools: an allowed module's installer is listed"; else fail "tools list: ${out}"; fi
policy "deny file:/*"
out="$(run tools list)"
if [[ "${out}" != *"policyprobe"* ]]; then ok "tools: a refused module offers no installer"; else fail "tools list refused: ${out}"; fi
rm -f "${WORK}/probe-ran"
run tools install policyprobe >/dev/null
if [[ ! -e "${WORK}/probe-ran" ]]; then ok "tools: install does not source a refused module's installer"; else fail "tools install ran a refused installer"; fi
out="$(run functions)"
if [[ "${out}" != *"mod_one_marker"* ]]; then ok "functions: a refused module's functions aren't listed"; else fail "functions listed a refused module"; fi
rm -f "${POLICY}"
out="$(run functions)"
if [[ "${out}" == *"mod_one_marker"* ]]; then ok "functions: listed again once the rule is gone"; else fail "functions after lifting: ${out}"; fi

# ── 6. Bundles: one member refused, the others added, the command fails ────
new_home bundle
policy "deny file:${WORK}/mod-two.git" "allow file:/*"
out="$(run install --bundle trio --accept-third-party --yes)"
if registered mod-one && registered mod-three && ! registered mod-two; then
    ok "bundle: the members the policy allows are added, the refused one isn't"
else
    fail "bundle membership: one=$(registered mod-one && echo y || echo n) two=$(registered mod-two && echo y || echo n) three=$(registered mod-three && echo y || echo n)"
fi
if [[ "${out}" == *"mod-two"* && "${out}" == *"not registered"* ]]; then ok "bundle: the command ends naming the refused module"; else fail "bundle message: ${out}"; fi
rm -f "${POLICY}"

# ── 7. Every example on the administrators' page ────────────────────────────
# One official module, one from another GitHub owner, a nested path on another
# host, and a local folder, each as a repository name through 'wb policy check'.
new_home page
run_check() {   # <policy lines...> -- <repo...>
    local -a lines=() repos=()
    local seen_sep="false" arg
    for arg in "$@"; do
        if [[ "${arg}" == "--" ]]; then seen_sep="true"; continue; fi
        if [[ "${seen_sep}" == "true" ]]; then repos+=("${arg}"); else lines+=("${arg}"); fi
    done
    policy "${lines[@]}"
    run policy check ${repos[@]+"${repos[@]}"}
}
OFFICIAL="https://github.com/GingerGraham/workbench-git"
OTHER="https://github.com/vendor/their-tool"
NESTED="https://git.example.com/platform/sub/team/tool"
LOCAL="file:///home/alex/src/my-module"
verdict_of() {   # <output> <repo-fragment> -> allowed|refused
    local line
    line="$(printf '%s\n' "$1" | grep -F -- "$2" | head -1)"
    case "${line}" in
        *refused*) echo refused ;;
        *allow*) echo allowed ;;
        *) echo "unknown:${line}" ;;
    esac
}
page_case() {   # <label> <expected official,other,nested,local> <policy lines...>
    local label="$1" expected="$2"
    shift 2
    local out got
    out="$(run_check "$@" -- "${OFFICIAL}" "${OTHER}" "${NESTED}" "${LOCAL}")"
    got="$(verdict_of "${out}" workbench-git),$(verdict_of "${out}" their-tool),$(verdict_of "${out}" "platform/sub/team/tool"),$(verdict_of "${out}" my-module)"
    if [[ "${got}" == "${expected}" ]]; then ok "page example: ${label}"; else fail "page example: ${label}: expected ${expected}, got ${got}"; fi
}
page_case "block one module" "allowed,refused,allowed,allowed" "deny github.com/vendor/their-tool"
page_case "block an owner" "allowed,refused,allowed,allowed" "deny github.com/vendor/*"
page_case "block a host" "allowed,allowed,refused,allowed" "deny git.example.com/*"
page_case "block local folders" "allowed,allowed,allowed,refused" "deny file:/*"
page_case "official only" "allowed,refused,refused,refused" "allow official"
page_case "official except some" "refused,refused,refused,refused" "allow official" "deny github.com/GingerGraham/workbench-git"
page_case "only some official" "allowed,refused,refused,refused" "allow github.com/GingerGraham/workbench-git"
page_case "a fixed list" "allowed,refused,allowed,refused" "allow github.com/GingerGraham/workbench-git" "allow git.example.com/platform/*"
page_case "official plus an organisation" "allowed,allowed,refused,refused" "allow official" "allow github.com/vendor/*"
page_case "your own Git server" "allowed,refused,allowed,refused" "allow official" "allow git.example.com/platform/*"
page_case "core only" "refused,refused,refused,refused" "allow github.com/GingerGraham/workbench-core"
rm -f "${POLICY}"

# ── 8. Background services stop and come back ───────────────────────────────
# A stub systemctl stands in for the user's service manager. Run in a subshell:
# it sources the engine of the copied tree.
new_home svc
SVC_RESULT="$(
    export WORKBENCH_OS=Linux
    export STUBS="${WORK}/stubs"
    mkdir -p "${STUBS}"
    printf '#!/bin/sh\nexit 0\n' > "${STUBS}/systemctl"
    chmod +x "${STUBS}/systemctl"
    export PATH="${STUBS}:${PATH}"
    # shellcheck disable=SC1091
    source "${TREE}/lib/sync/engine.sh" >/dev/null 2>&1
    _wb_engine_require_services
    _wb_have_tty() { return 1; }
    dir="$(workbench_module_dir svcmod)"
    mkdir -p "${dir}/snapshots/x/bin"
    printf 'version: 2\nbranch: main\ncore_api: ">=1.15 <2.0"\nservices:\n  - name: build\n    command: ["bin/build"]\n    at_login: true\n' > "${dir}/snapshots/x/workbench.yml"
    printf '#!/bin/sh\n' > "${dir}/snapshots/x/bin/build"; chmod +x "${dir}/snapshots/x/bin/build"
    ln -sfn snapshots/x "${dir}/current"
    printf 'REPO_URL=https://policy-test.invalid/org/svcmod.git\nREGISTERED=true\nSYNC_ENABLED=true\nALLOW_SERVICES=true\n' > "$(workbench_module_conf_path svcmod)"
    unit="${XDG_CONFIG_HOME}/systemd/user/workbench--svcmod--build.service"
    workbench_services_reconcile svcmod add >/dev/null 2>&1
    [[ -f "${unit}" ]] && echo "installed" || echo "not-installed"
    printf 'deny policy-test.invalid/*\n' > "${POLICY}"
    _wb_engine_policy_services >/dev/null 2>&1
    [[ ! -f "${unit}" ]] && echo "removed" || echo "still-there"
    [[ "$(workbench_module_conf_get svcmod SERVICES_SUSPENDED "")" == "true" ]] && echo "suspended" || echo "not-suspended"
    [[ -n "$(workbench_module_conf_get svcmod SERVICES_APPROVED_DIGEST "")" && "$(workbench_module_conf_get svcmod ALLOW_SERVICES "")" == "true" ]] && echo "consent-kept" || echo "consent-lost"
    rm -f "${POLICY}"
    _wb_engine_policy_services >/dev/null 2>&1
    [[ -f "${unit}" ]] && echo "back" || echo "not-back"
    [[ -z "$(workbench_module_conf_get svcmod SERVICES_SUSPENDED "")" ]] && echo "unsuspended" || echo "still-suspended"
)"
svc_says() { [[ "${SVC_RESULT}" == *"$1"* ]]; }
if svc_says installed && svc_says removed && svc_says suspended; then ok "services: a refused module's units are removed and it is marked suspended"; else fail "services removal: ${SVC_RESULT}"; fi
if svc_says consent-kept; then ok "services: the user's consent survives the refusal"; else fail "services consent: ${SVC_RESULT}"; fi
if svc_says back && svc_says unsuspended; then ok "services: the units are written again when the rule goes, with no question"; else fail "services return: ${SVC_RESULT}"; fi
rm -f "${POLICY}"

# ── 9. The real path, on a CI runner only ───────────────────────────────────
# Never on a developer machine: this writes under /etc.
if [[ "${GITHUB_ACTIONS:-}" == "true" ]] && command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    new_home real
    sudo install -d -o root -m 0755 /etc/workbench
    printf 'deny file:/*\n' | sudo tee /etc/workbench/policy.conf >/dev/null
    sudo chown root /etc/workbench/policy.conf
    sudo chmod 0644 /etc/workbench/policy.conf
    out="$(bash "${REPO_ROOT}/bin/wb" add mod-one --accept-third-party </dev/null 2>&1)"
    if [[ "${out}" == *"isn't allowed on this machine"* ]]; then
        ok "real path: a root-owned /etc/workbench/policy.conf is applied"
    else
        fail "real path: ${out}"
    fi
    sudo chmod 0666 /etc/workbench/policy.conf
    out="$(bash "${REPO_ROOT}/bin/wb" add mod-one --accept-third-party </dev/null 2>&1)"
    if [[ "${out}" == *"can't be used"* ]]; then
        ok "real path: a world-writable file is not used, and blocks changes"
    else
        fail "real path (writable): ${out}"
    fi
    sudo rm -f /etc/workbench/policy.conf
    sudo rmdir /etc/workbench 2>/dev/null || true
else
    echo "SKIP: the real /etc/workbench/policy.conf test runs only on a CI runner with passwordless sudo"
fi

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
else
    echo "${FAILED} of ${check_no} checks FAILED."
    exit 1
fi
