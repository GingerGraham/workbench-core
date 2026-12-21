#!/usr/bin/env bash
# tests/check-services.sh — docs/decisions-log.md D137: module-owned user
# services (the `services:` manifest key, lib/sync/services.sh).
#
# No real systemctl or launchctl: stubs first on PATH log their arguments and
# keep just enough state to answer. 'show-environment' exits 0, or 1 while
# ${STUBS}/no-manager exists (no user bus). Modules are fake directories
# (snapshots/x, current -> snapshots/x) as the engine tests build them, with
# a bare git repo only where a real sync has to run.
#
# Needs no yq: the runtime rules are checked through
# workbench_manifest_paths_safe, the engine's own gate. The validator's
# half of the same rules is in tests/check-manifest-validate.sh.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2088: ~/ in manifests and expected text is literal.
# SC2329: _wb_have_tty is redefined here and called by the code under test.
# SC2031/SC2030: wb() sets rc in this shell.
# SC2016: '$' and backticks in expected text and manifests are literal.
# shellcheck disable=SC2015,SC2016,SC2088,SC2329,SC2031,SC2030
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
# Snapshots are read-only (D120): unseal before deleting them.
trap 'chmod -R u+w "${WORK}" 2>/dev/null; rm -rf "${WORK}"' EXIT
export HOME="${WORK}/home"
export XDG_DATA_HOME="${WORK}/data"
export XDG_CONFIG_HOME="${WORK}/config"
export XDG_CACHE_HOME="${WORK}/cache"
mkdir -p "${HOME}"

STUBS="${WORK}/stubs"
mkdir -p "${STUBS}/loaded"
export STUBS
cat > "${STUBS}/systemctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "${STUBS}/systemctl.log"
case "$*" in
    "--user show-environment") [ -e "${STUBS}/no-manager" ] && exit 1 ;;
esac
exit 0
EOF
cat > "${STUBS}/launchctl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "${STUBS}/launchctl.log"
case "$1" in
    list)   [ -e "${STUBS}/loaded/$2" ] || exit 1 ;;
    load)   for a in "$@"; do case "$a" in -w|load) ;; *) touch "${STUBS}/loaded/$(basename "$a" .plist)" ;; esac; done ;;
    unload) rm -f "${STUBS}/loaded/$(basename "$2" .plist)" ;;
esac
exit 0
EOF
chmod +x "${STUBS}/systemctl" "${STUBS}/launchctl"
export PATH="${STUBS}:${PATH}"

# shellcheck source=lib/sync/engine.sh
source "${REPO_ROOT}/lib/sync/engine.sh"
_wb_engine_require_services
# No terminal: a question can't be asked (the one real answer is in the
# suites that use a pty; here every consent question is the unattended kind).
_wb_have_tty() { return 1; }

MODULES="$(workbench_modules_dir)"
UNIT_DIR="${XDG_CONFIG_HOME}/systemd/user"
AGENTS="${HOME}/Library/LaunchAgents"
ADOPTION="${XDG_DATA_HOME}/workbench/adoption.log"
LOG="${WORK}/reconcile.log"

reset_stubs() { : > "${STUBS}/systemctl.log"; : > "${STUBS}/launchctl.log"; rm -f "${STUBS}/no-manager"; rm -f "${STUBS}"/loaded/*; }
calls() { grep -c -- "$1" "${STUBS}/systemctl.log" 2>/dev/null || true; }
conf() { workbench_module_conf_get "$1" "$2" ""; }

# new_module <name> <snapshot> <manifest-body> [<conf-lines>]
# A module directory with current -> snapshots/<snapshot>, a manifest, and two
# executables, bin/build and bin/other.
new_module() {
    local name="$1" snap="$2" body="$3" confs="${4:-}" dir
    dir="$(workbench_module_dir "${name}")"
    mkdir -p "${dir}/snapshots/${snap}/bin"
    printf '%s\n' "${body}" > "${dir}/snapshots/${snap}/workbench.yml"
    printf '#!/bin/sh\n' > "${dir}/snapshots/${snap}/bin/build"
    cp "${dir}/snapshots/${snap}/bin/build" "${dir}/snapshots/${snap}/bin/other"
    chmod +x "${dir}/snapshots/${snap}/bin/build" "${dir}/snapshots/${snap}/bin/other"
    ln -sfn "snapshots/${snap}" "${dir}/current"
    {
        printf 'REPO_URL=https://example.invalid/%s.git\nREGISTERED=true\nSYNC_ENABLED=true\n' "${name}"
        [[ -n "${confs}" ]] && printf '%s\n' "${confs}"
    } > "$(workbench_module_conf_path "${name}")"
}

reconcile() { workbench_services_reconcile "$1" "$2" >"${LOG}" 2>&1; }

HEADER='version: 2
branch: main
core_api: ">=1.15 <2.0"'
M_BUILD="${HEADER}
services:
  - name: build
    command: [\"bin/build\", \"--quiet\"]
    watch: [~/.aws/config.d]
    at_login: true"

# ── 1. Linux, watch + at_login ──────────────────────────────────────────────
export WORKBENCH_OS=Linux
reset_stubs
new_module svctest x "${M_BUILD}" "ALLOW_SERVICES=true"
CUR="$(workbench_module_current_dir svctest)"
reconcile svctest add
SVC="${UNIT_DIR}/workbench--svctest--build.service"
PTH="${UNIT_DIR}/workbench--svctest--build.path"

EXPECT_SVC="# Managed by workbench-core: module svctest, service build.
# Don't edit. 'wb services disable svctest' or 'wb remove svctest' removes it.
[Unit]
Description=workbench svctest: build

[Service]
Type=oneshot
ExecStart=${CUR}/bin/build --quiet
Environment=WORKBENCH_MODULE_NAME=svctest
Environment=WORKBENCH_MODULE_DIR=${CUR}
NoNewPrivileges=yes
RestrictSUIDSGID=yes

[Install]
WantedBy=default.target"
EXPECT_PTH="# Managed by workbench-core: module svctest, service build.
[Unit]
Description=workbench svctest: watch for build

[Path]
PathChanged=${HOME}/.aws/config.d
Unit=workbench--svctest--build.service

[Install]
WantedBy=default.target"

[[ -f "${SVC}" && "$(cat "${SVC}")" == "${EXPECT_SVC}" ]] && ok "linux: the .service unit is written with the exact content" || { fail "linux: .service content differs"; cat "${SVC}" 2>/dev/null; cat "${LOG}"; }
[[ -f "${PTH}" && "$(cat "${PTH}")" == "${EXPECT_PTH}" ]] && ok "linux: the .path unit is written with the exact content" || { fail "linux: .path content differs"; cat "${PTH}" 2>/dev/null; }
grep -q 'ExecStart=.*/current/bin/build' "${SVC}" && ! grep -q 'snapshots/' "${SVC}" && ok "linux: ExecStart goes through current, never a snapshot" || fail "linux: ExecStart names a snapshot path"
[[ "$(calls '^--user daemon-reload$')" -eq 1 ]] && ok "linux: daemon-reload ran once" || fail "linux: daemon-reload ran $(calls '^--user daemon-reload$') times"
[[ "$(calls '^--user enable --now workbench--svctest--build.path$')" -eq 1 ]] && ok "linux: the .path unit was enabled with --now" || fail "linux: .path not enabled with --now"
[[ "$(calls '^--user enable workbench--svctest--build.service$')" -eq 1 ]] && ok "linux: the service was enabled (login), without --now" || fail "linux: service not enabled at login"
[[ "$(conf svctest SERVICES_INSTALLED)" == "workbench--svctest--build" ]] && ok "linux: SERVICES_INSTALLED records the base name" || fail "linux: SERVICES_INSTALLED is '$(conf svctest SERVICES_INSTALLED)'"
[[ -n "$(conf svctest SERVICES_APPROVED_DIGEST)" ]] && ok "add: the definition is approved by the command itself (the digest is recorded)" || fail "add: no digest recorded"

# ── 2. Again, nothing changed ───────────────────────────────────────────────
sleep 1
touch "${WORK}/marker"
: > "${STUBS}/systemctl.log"
reconcile svctest scheduled
{ [[ ! "${SVC}" -nt "${WORK}/marker" ]] && [[ ! "${PTH}" -nt "${WORK}/marker" ]]; } && ok "unchanged: no unit file was rewritten" || fail "unchanged: a unit was rewritten"
{ [[ "$(calls 'enable')" -eq 0 && "$(calls 'daemon-reload')" -eq 0 ]]; } && ok "unchanged: no enable and no daemon-reload" || fail "unchanged: systemctl was asked to enable or reload"

# ── 3. Not allowed ──────────────────────────────────────────────────────────
reset_stubs
new_module svcoff x "${M_BUILD}"
reconcile svcoff add
{ [[ ! -e "${UNIT_DIR}/workbench--svcoff--build.service" ]] && [[ -z "$(conf svcoff SERVICES_INSTALLED)" ]]; } && ok "not allowed: ALLOW_SERVICES unset installs nothing" || fail "not allowed: something was installed"
grep -q '^SERVICES_' "$(workbench_module_conf_path svcoff)" && fail "not allowed: SERVICES_* keys were written for a module that never opted in" || ok "not allowed: sync.conf gains no SERVICES_* keys"
workbench_module_conf_set svctest ALLOW_SERVICES false
reconcile svctest scheduled
{ [[ ! -e "${SVC}" && ! -e "${PTH}" && -z "$(conf svctest SERVICES_INSTALLED)" ]]; } && ok "allowed then not: teardown removes the units and clears SERVICES_INSTALLED" || fail "allowed then not: units or SERVICES_INSTALLED remain"
[[ "$(calls 'disable --now workbench--svctest--build.path')" -ge 1 ]] && ok "teardown: the path unit was disabled before removal" || fail "teardown: path unit never disabled"
workbench_module_conf_set svctest ALLOW_SERVICES true

# ── 4. Changed definition ───────────────────────────────────────────────────
reset_stubs
reconcile svctest services-enable
cp "${SVC}" "${WORK}/svc.before"
M_BUILD2="${HEADER}
services:
  - name: build
    command: [\"bin/build\", \"--quiet\", \"--all\"]
    watch: [~/.aws/config.d]
    at_login: true"
mkdir -p "${MODULES}/svctest/snapshots/y/bin"
printf '%s\n' "${M_BUILD2}" > "${MODULES}/svctest/snapshots/y/workbench.yml"
cp "${MODULES}/svctest/snapshots/x/bin/build" "${MODULES}/svctest/snapshots/y/bin/build"
ln -sfn snapshots/y "${MODULES}/svctest/current"
: > "${STUBS}/systemctl.log"
reconcile svctest scheduled
cmp -s "${SVC}" "${WORK}/svc.before" && ok "changed, scheduled: the installed unit is left exactly as it was" || fail "changed, scheduled: the unit changed"
[[ "$(conf svctest SERVICES_PENDING)" == "true" ]] && ok "changed, scheduled: SERVICES_PENDING=true" || fail "changed, scheduled: not pending"
grep -q "services-deferred	svctest" "${ADOPTION}" 2>/dev/null && ok "changed, scheduled: a services-deferred event is in the adoption log" || fail "changed, scheduled: no adoption-log event"
grep -q 'wb update svctest' "${LOG}" && ok "changed, scheduled: the warning names 'wb update svctest'" || fail "changed, scheduled: warning doesn't name wb update"
reconcile svctest manual
{ cmp -s "${SVC}" "${WORK}/svc.before" && [[ "$(conf svctest SERVICES_PENDING)" == "true" ]]; } && ok "changed, manual without a terminal: still pending, unit unchanged" || fail "changed, manual without a terminal: it was applied"
# --allow-services on 'wb add' is the consent: ALLOW on, nothing approved.
workbench_module_conf_set svctest SERVICES_APPROVED_DIGEST ""
reconcile svctest add
{ grep -q -- '--all' "${SVC}" && [[ "$(conf svctest SERVICES_PENDING)" == "false" ]]; } && ok "changed, add --allow-services: applied, and no longer pending" || fail "changed, add --allow-services: not applied"

# ── 5. A service dropped from the manifest ──────────────────────────────────
reset_stubs
M_TWO="${HEADER}
services:
  - name: build
    command: [\"bin/build\"]
    at_login: true
  - name: other
    command: [\"bin/other\"]
    watch: [~/.other]"
new_module svctwo x "${M_TWO}" "ALLOW_SERVICES=true"
reconcile svctwo add
{ [[ -f "${UNIT_DIR}/workbench--svctwo--build.service" && -f "${UNIT_DIR}/workbench--svctwo--other.service" && -f "${UNIT_DIR}/workbench--svctwo--other.path" && ! -e "${UNIT_DIR}/workbench--svctwo--build.path" ]]; } && ok "two services: both installed, and only 'other' has a .path unit" || fail "two services: wrong files"
M_ONE="${HEADER}
services:
  - name: build
    command: [\"bin/build\"]
    at_login: true"
mkdir -p "${MODULES}/svctwo/snapshots/y/bin"
printf '%s\n' "${M_ONE}" > "${MODULES}/svctwo/snapshots/y/workbench.yml"
cp "${MODULES}/svctwo/snapshots/x/bin/build" "${MODULES}/svctwo/snapshots/y/bin/build"
ln -sfn snapshots/y "${MODULES}/svctwo/current"
reconcile svctwo services-enable
{ [[ ! -e "${UNIT_DIR}/workbench--svctwo--other.service" && ! -e "${UNIT_DIR}/workbench--svctwo--other.path" && -f "${UNIT_DIR}/workbench--svctwo--build.service" ]]; } && ok "dropped service: its units are removed, the other is kept" || fail "dropped service: wrong files remain"
[[ "$(conf svctwo SERVICES_INSTALLED)" == "workbench--svctwo--build" ]] && ok "dropped service: SERVICES_INSTALLED lists only what is left" || fail "dropped service: SERVICES_INSTALLED is '$(conf svctwo SERVICES_INSTALLED)'"

# ── 6. A foreign file at the unit path ──────────────────────────────────────
reset_stubs
new_module svcforeign x "${M_TWO}" "ALLOW_SERVICES=true"
printf '[Unit]\nDescription=mine\n' > "${UNIT_DIR}/workbench--svcforeign--other.service"
cp "${UNIT_DIR}/workbench--svcforeign--other.service" "${WORK}/foreign.before"
reconcile svcforeign add
cmp -s "${UNIT_DIR}/workbench--svcforeign--other.service" "${WORK}/foreign.before" && ok "foreign file: left untouched" || fail "foreign file: was overwritten"
grep -q "workbench--svcforeign--other.service isn't workbench's" "${LOG}" && ok "foreign file: the warning names the file" || { fail "foreign file: no warning"; cat "${LOG}"; }
{ [[ -f "${UNIT_DIR}/workbench--svcforeign--build.service" && "$(conf svcforeign SERVICES_INSTALLED)" == "workbench--svcforeign--build" ]]; } && ok "foreign file: the other service is still installed" || fail "foreign file: the other service wasn't installed"
workbench_module_conf_set svcforeign ALLOW_SERVICES false
reconcile svcforeign scheduled
[[ -f "${UNIT_DIR}/workbench--svcforeign--other.service" && ! -e "${UNIT_DIR}/workbench--svcforeign--build.service" ]] && ok "foreign file: teardown removes ours and never the foreign one" || fail "foreign file: teardown touched the wrong file"

# ── 7. No user service manager ──────────────────────────────────────────────
reset_stubs
: > "${STUBS}/no-manager"
new_module svcnomgr x "${M_TWO}" "ALLOW_SERVICES=true"
reconcile svcnomgr add
rc=$?
{ [[ ! -e "${UNIT_DIR}/workbench--svcnomgr--build.service" && ! -e "${UNIT_DIR}/workbench--svcnomgr--other.service" ]]; } && ok "no manager: nothing is written" || fail "no manager: a unit was written"
[[ "$(grep -c 'no user service manager on this host' "${LOG}")" -eq 1 ]] && ok "no manager: exactly one info line, not one per service" || { fail "no manager: wrong number of info lines"; cat "${LOG}"; }
grep -q 'svcnomgr: services (build, other) not installed — no user service manager on this host' "${LOG}" && ok "no manager: the line names the module and its services" || fail "no manager: line text"
[[ "${rc}" -eq 0 ]] && ok "no manager: the reconcile still succeeds" || fail "no manager: reconcile returned ${rc}"
rm -f "${STUBS}/no-manager"
reconcile svcnomgr scheduled
[[ -f "${UNIT_DIR}/workbench--svcnomgr--build.service" ]] && ok "no manager: a later reconcile on a host with one installs them" || fail "no manager: nothing installed once a manager exists"
: > "${STUBS}/no-manager"
reconcile svcnomgr scheduled
{ [[ -f "${UNIT_DIR}/workbench--svcnomgr--build.service" ]] && grep -q 'left as they are' "${LOG}"; } && ok "no manager: units installed earlier are left on disk, and the line says so" || fail "no manager: earlier units not left, or not said"
workbench_module_conf_set svcnomgr ALLOW_SERVICES false
reconcile svcnomgr scheduled
{ [[ -f "${UNIT_DIR}/workbench--svcnomgr--build.service" && -n "$(conf svcnomgr SERVICES_INSTALLED)" ]]; } && ok "no manager: teardown with no manager leaves the units and the record" || fail "no manager: teardown removed units it couldn't disable"
rm -f "${STUBS}/no-manager"

# ── 8. macOS ────────────────────────────────────────────────────────────────
export WORKBENCH_OS=Mac
reset_stubs
new_module svcmac x "${M_BUILD}" "ALLOW_SERVICES=true"
reconcile svcmac add
PLIST="${AGENTS}/com.workbench.svcmac.build.plist"
CURM="$(workbench_module_current_dir svcmac)"
if [[ -f "${PLIST}" ]]; then
    { [[ "$(sed -n 2p "${PLIST}")" == "<!-- Managed by workbench-core: module svcmac, service build. -->" ]] \
        && grep -q '<string>com.workbench.svcmac.build</string>' "${PLIST}" \
        && grep -q "<string>${CURM}/bin/build</string>" "${PLIST}" \
        && grep -q '<string>--quiet</string>' "${PLIST}" \
        && grep -q '<key>WORKBENCH_MODULE_NAME</key>' "${PLIST}" \
        && grep -q "<string>${CURM}</string>" "${PLIST}" \
        && grep -q '<key>WatchPaths</key>' "${PLIST}" \
        && grep -q "<string>${HOME}/.aws/config.d</string>" "${PLIST}" \
        && grep -q '<key>RunAtLoad</key>' "${PLIST}" \
        && grep -q "<string>$(workbench_module_dir svcmac)/services/build.log</string>" "${PLIST}"; } \
        && ok "macos: the plist has the marker, label, arguments, environment, WatchPaths, RunAtLoad and log paths" || { fail "macos: plist content"; cat "${PLIST}"; }
else
    fail "macos: no plist was written"; cat "${LOG}"
fi
[[ -d "$(workbench_module_dir svcmac)/services" ]] && ok "macos: the module's services/ log directory exists" || fail "macos: no services/ directory"
grep -q '^load -w .*com.workbench.svcmac.build.plist$' "${STUBS}/launchctl.log" && ok "macos: the agent was loaded" || fail "macos: launchctl load not called"
: > "${STUBS}/launchctl.log"
reconcile svcmac scheduled
[[ ! -s "${STUBS}/launchctl.log" ]] && ok "macos: reconciling again calls launchctl for nothing" || { fail "macos: launchctl was called again"; cat "${STUBS}/launchctl.log"; }
# A changed definition is unloaded before it is rewritten.
sed -i.bak 's/--quiet/--changed/' "${PLIST}" && rm -f "${PLIST}.bak"
: > "${STUBS}/launchctl.log"
workbench_module_conf_set svcmac SERVICES_APPROVED_DIGEST ""
reconcile svcmac add
{ grep -q '^unload ' "${STUBS}/launchctl.log" && grep -q '^load -w ' "${STUBS}/launchctl.log" && grep -q -- '--quiet' "${PLIST}"; } && ok "macos: a loaded agent is unloaded, rewritten, and loaded again" || fail "macos: reload sequence"
workbench_module_conf_set svcmac ALLOW_SERVICES false
reconcile svcmac scheduled
{ [[ ! -e "${PLIST}" ]] && grep -q '^unload ' "${STUBS}/launchctl.log"; } && ok "macos: teardown unloads and removes the plist" || fail "macos: teardown"
printf '<?xml version="1.0"?>\n<plist/>\n' > "${PLIST}"
workbench_module_conf_set svcmac ALLOW_SERVICES true
workbench_module_conf_set svcmac SERVICES_APPROVED_DIGEST ""
reconcile svcmac add
{ grep -q '<plist/>' "${PLIST}" && grep -q "isn't workbench's" "${LOG}"; } && ok "macos: a plist that isn't ours is skipped with a warning" || fail "macos: foreign plist"
rm -f "${PLIST}"

# ── 11. The platform filter ─────────────────────────────────────────────────
export WORKBENCH_OS=Linux
reset_stubs
M_PLAT="${HEADER}
services:
  - name: macsvc
    command: [\"bin/build\"]
    at_login: true
    platforms: [macos]
  - name: both
    command: [\"bin/other\"]
    at_login: true"
new_module svcplat x "${M_PLAT}" "ALLOW_SERVICES=true"
reconcile svcplat add
{ [[ ! -e "${UNIT_DIR}/workbench--svcplat--macsvc.service" && -f "${UNIT_DIR}/workbench--svcplat--both.service" ]]; } && ok "platform: a macos-only service is not installed on Linux, the other is" || fail "platform: wrong units"
PLAT_LINES="$(workbench_services_module_lines svcplat)"
grep -q '^macsvc|not on this platform|' <<< "${PLAT_LINES}" && ok "platform: it is listed as 'not on this platform'" || { fail "platform: not listed so"; echo "${PLAT_LINES}"; }

# ── 9. Runtime rules, through the engine's own gate ─────────────────────────
safe_case() {
    # safe_case <label> <expect: ok|refused> <services yaml> [<mode setup cmd>]
    local label="$1" expect="$2" yaml="$3" setup="${4:-}" dir rc=0
    dir="$(mktemp -d "${WORK}/safe.XXXXXX")"
    mkdir -p "${dir}/bin"
    printf '#!/bin/sh\n' > "${dir}/bin/build"; chmod +x "${dir}/bin/build"
    printf '#!/bin/sh\n' > "${dir}/bin/plain"; chmod -x "${dir}/bin/plain"
    ln -s build "${dir}/bin/link"
    printf '%s\nservices:\n%s\n' "${HEADER}" "${yaml}" > "${dir}/workbench.yml"
    [[ -n "${setup}" ]] && ( cd "${dir}" && eval "${setup}" )
    workbench_manifest_paths_safe "${dir}/workbench.yml" safecheck >"${dir}/out" 2>&1 || rc=$?
    if [[ "${expect}" == "ok" ]]; then
        [[ "${rc}" -eq 0 ]] && ok "runtime: ${label} is accepted" || { fail "runtime: ${label} was refused"; cat "${dir}/out"; }
    else
        [[ "${rc}" -ne 0 ]] && ok "runtime: ${label} is refused" || fail "runtime: ${label} was accepted"
    fi
}
safe_case "a valid entry" ok '  - name: build
    command: ["bin/build", "--quiet", "x=1:y@z+2"]
    watch: [~/.aws/config.d, ~/a/b]
    at_login: true'
safe_case "an uppercase name" refused '  - name: Build
    command: ["bin/build"]
    at_login: true'
safe_case "a name with --" refused '  - name: a--b
    command: ["bin/build"]
    at_login: true'
safe_case "a trailing - in a name" refused '  - name: a-
    command: ["bin/build"]
    at_login: true'
safe_case "a duplicate name" refused '  - name: build
    command: ["bin/build"]
    at_login: true
  - name: build
    command: ["bin/build"]
    at_login: true'
safe_case "a command[0] that isn't executable" refused '  - name: build
    command: ["bin/plain"]
    at_login: true'
safe_case "a command[0] that is a symlink" refused '  - name: build
    command: ["bin/link"]
    at_login: true'
safe_case "a command[0] with .." refused '  - name: build
    command: ["../bin/build"]
    at_login: true'
safe_case "an absolute command[0]" refused '  - name: build
    command: ["/bin/sh"]
    at_login: true'
safe_case "a % in an argument" refused '  - name: build
    command: ["bin/build", "%h"]
    at_login: true'
safe_case "a \$ in an argument" refused '  - name: build
    command: ["bin/build", "$HOME"]
    at_login: true'
safe_case "a space in an argument" refused '  - name: build
    command: ["bin/build", "a b"]
    at_login: true'
safe_case "a watch path not starting ~/" refused '  - name: build
    command: ["bin/build"]
    watch: [/etc/x]'
safe_case "a watch path with .." refused '  - name: build
    command: ["bin/build"]
    watch: [~/a/../b]'
safe_case "a watch path with an empty segment" refused '  - name: build
    command: ["bin/build"]
    watch: [~/a//b]'
safe_case "a watch path with a trailing /" refused '  - name: build
    command: ["bin/build"]
    watch: [~/a/]'
safe_case "a watch path with a bad character" refused '  - name: build
    command: ["bin/build"]
    watch: [~/a;b]'

# A key this core doesn't know is ignored, with a warning.
M_UNK="${HEADER}
services:
  - name: build
    command: [\"bin/build\"]
    at_login: true
    restart: always"
new_module svcunk x "${M_UNK}" "ALLOW_SERVICES=true"
reconcile svcunk add
{ [[ -f "${UNIT_DIR}/workbench--svcunk--build.service" ]] && grep -q "key this workbench doesn't know ('restart')" "${LOG}"; } && ok "runtime: an unknown key is ignored with a warning, the service still installs" || { fail "runtime: unknown key handling"; cat "${LOG}"; }

# A module name a unit name can't carry unambiguously.
new_module "a--b" x "${M_BUILD}" "ALLOW_SERVICES=true"
reconcile "a--b" add
{ [[ -z "$(ls "${UNIT_DIR}"/workbench--a--b* 2>/dev/null)" ]] && grep -q "Add the module under a simpler name" "${LOG}"; } && ok "a module name with '--' gets no services, and the line says why" || fail "a module name with '--' was installed"

# services: without core_api is ignored, like register:
new_module svcnoapi x "version: 2
services:
  - name: build
    command: [\"bin/build\"]
    at_login: true" "ALLOW_SERVICES=true"
reconcile svcnoapi add
[[ ! -e "${UNIT_DIR}/workbench--svcnoapi--build.service" ]] && ok "no core_api: services: is ignored" || fail "no core_api: it was installed"

# ── A module that declares nothing is left exactly as it was ────────────────
new_module svcplain x "${HEADER}
register:
  shell:
    - src: shell/x.sh" "ALLOW_SERVICES=false"
cp "$(workbench_module_conf_path svcplain)" "${WORK}/plain.conf.before"
: > "${STUBS}/systemctl.log"
workbench_services_reconcile svcplain scheduled >"${LOG}" 2>&1
{ cmp -s "$(workbench_module_conf_path svcplain)" "${WORK}/plain.conf.before" && [[ ! -s "${LOG}" && ! -s "${STUBS}/systemctl.log" ]]; } && ok "no services: sync.conf, output and systemctl are untouched" || fail "no services: something changed"
[[ -z "$(workbench_services_module_lines svcplain)" ]] && ok "no services: nothing is listed" || fail "no services: a line was listed"

# ── 10. wb remove, wb add again, wb status, wb services — through bin/wb ───
WB="${REPO_ROOT}/bin/wb"
OUT="${WORK}/wb.out"
ERR="${WORK}/wb.err"
unset WORKBENCH_OS
wb() { rc=0; bash "${WB}" "$@" >"${OUT}" 2>"${ERR}" </dev/null || rc=$?; }
case "$(uname -s)" in
    Darwin) NATIVE=macos ;;
    *)      NATIVE=linux ;;
esac
native_exists() {   # native_exists <module> <service>
    if [[ "${NATIVE}" == "linux" ]]; then
        [[ -f "${UNIT_DIR}/workbench--$1--$2.service" ]]
    else
        [[ -f "${AGENTS}/com.workbench.$1.$2.plist" ]]
    fi
}

BARE="${WORK}/svcgit.git"
SRC="${WORK}/svcgit-src"
git init -q --bare "${BARE}"
git clone -q "${BARE}" "${SRC}" 2>/dev/null
git -C "${SRC}" config user.email t@t.com
git -C "${SRC}" config user.name Test
mkdir -p "${SRC}/bin"
printf '#!/bin/sh\n' > "${SRC}/bin/build"; chmod +x "${SRC}/bin/build"
cat > "${SRC}/workbench.yml" <<'YAML'
version: 2
branch: main
core_api: ">=1.15 <2.0"
services:
  - name: build
    command: ["bin/build", "--quiet"]
    watch: [~/.aws/config.d]
    at_login: true
YAML
git -C "${SRC}" add -A
git -C "${SRC}" commit -q -m v1
git -C "${SRC}" branch -qM main
git -C "${SRC}" tag v1.0.0
git -C "${SRC}" push -q origin main v1.0.0

reset_stubs
wb add svcgit "${BARE}" --private --accept-third-party
{ [[ "${rc}" -eq 0 ]] && ! native_exists svcgit build && [[ "$(conf svcgit ALLOW_SERVICES)" != "true" ]]; } && ok "wb add without --allow-services installs nothing" || { fail "wb add without the flag installed something"; cat "${ERR}"; }
wb services list
grep -Eq '^svcgit +build +not enabled ' "${OUT}" && ok "wb services list: 'not enabled' before it is allowed" || { fail "wb services list before enabling"; cat "${OUT}"; }
wb status
grep -q "svcgit: service build — not enabled" "${OUT}" && grep -q "run 'wb services enable svcgit'" "${OUT}" && ok "wb status: a services line with the fix command" || { fail "wb status services line"; cat "${OUT}"; }
wb services enable svcgit
{ [[ "${rc}" -eq 1 ]] && ! native_exists svcgit build; } && ok "wb services enable with no terminal and no --yes refuses with exit 1" || { fail "wb services enable without a terminal"; cat "${ERR}"; }
wb services enable svcgit --yes
{ [[ "${rc}" -eq 0 ]] && native_exists svcgit build && [[ "$(conf svcgit ALLOW_SERVICES)" == "true" ]]; } && ok "wb services enable --yes allows and installs" || { fail "wb services enable --yes"; cat "${ERR}"; }
wb services
grep -Eq '^svcgit +build +installed +watch ~/.aws/config.d, at login' "${OUT}" && ok "wb services: 'installed', with its triggers" || { fail "wb services list after enabling"; cat "${OUT}"; }
wb remove svcgit
{ [[ "${rc}" -eq 0 ]] && ! native_exists svcgit build && [[ -z "$(conf svcgit SERVICES_INSTALLED)" && "$(conf svcgit ALLOW_SERVICES)" == "true" ]]; } && ok "wb remove tears the services down and keeps the allowance" || { fail "wb remove"; cat "${ERR}"; }
grep -q 'its background services are removed' "${ERR}" && ok "wb remove: the log line mentions it" || fail "wb remove: no mention in the log line"
wb add svcgit
{ [[ "${rc}" -eq 0 ]] && native_exists svcgit build; } && ok "wb add again reinstalls them, without a prompt" || { fail "wb add again"; cat "${ERR}"; }
wb services disable svcgit
{ [[ "${rc}" -eq 0 ]] && ! native_exists svcgit build && [[ "$(conf svcgit ALLOW_SERVICES)" == "false" && -z "$(conf svcgit SERVICES_APPROVED_DIGEST)" ]]; } && ok "wb services disable removes them and clears the allowance" || { fail "wb services disable"; cat "${ERR}"; }
wb services enable
[[ "${rc}" -eq 2 ]] && ok "wb services enable with no name is a usage error" || fail "wb services enable with no name returned ${rc}"
wb add svcgit svcother --allow-services
{ [[ "${rc}" -eq 2 ]] && grep -q -- '--allow-services is a per-module decision' "${ERR}"; } && ok "wb add with several names rejects --allow-services" || { fail "multi-name --allow-services"; cat "${ERR}"; }
wb remove svcgit
wb add svcgit --allow-services
{ [[ "${rc}" -eq 0 ]] && native_exists svcgit build; } && ok "wb add --allow-services on a returning module consents and installs" || { fail "returning with --allow-services"; cat "${ERR}"; }

# A fresh 'wb add --allow-services': the staged first sync installs nothing, the
# deploy sync that follows approves what the module declares and installs it.
wb add svcgit2 "${BARE}" --private --accept-third-party --allow-services
{ [[ "${rc}" -eq 0 ]] && native_exists svcgit2 build && [[ -n "$(conf svcgit2 SERVICES_APPROVED_DIGEST)" ]]; } && ok "wb add --allow-services on a new module installs and approves in one command" || { fail "fresh wb add --allow-services"; cat "${ERR}"; }
wb remove svcgit2

# A module with no services: wb status prints nothing extra for it.
wb status
grep -q 'service ' "${OUT}" && ok "wb status lists a services line for the module that has them" || fail "wb status: no services line"
wb remove svcgit

# ── 10b. wb uninstall ───────────────────────────────────────────────────────
mkdir -p "${HOME}/.ssh" "${WORK}/fake-bin"
CORE_SNAP="${MODULES}/core/snapshots/v9.9.9-abcdef0"
mkdir -p "${CORE_SNAP}"
(cd "${REPO_ROOT}" && tar --exclude=.git -cf - .) | (cd "${CORE_SNAP}" && tar -xf -)
ln -sfn "${CORE_SNAP}" "${MODULES}/core/current"
cat > "${MODULES}/core/sync.conf" <<CONF
REPO_URL=https://github.com/GingerGraham/workbench-core.git
PRIVATE=false
TRACK_MODE=tag:v9.9.9
TRACK_REF=v9.9.9
REGISTERED=true
SYNC_ENABLED=false
RESOLVED_SHA=abcdef0
CONF
WBCORE="${MODULES}/core/current/bin/wb"
wb_core() { rc=0; bash "${WBCORE}" "$@" >"${OUT}" 2>"${ERR}" </dev/null || rc=$?; }
if [[ "${NATIVE}" == "linux" ]]; then export WORKBENCH_OS=Linux; else export WORKBENCH_OS=Mac; fi
new_module svcuninst x "${M_BUILD}" "ALLOW_SERVICES=true"
new_module svcuninst2 x "${M_TWO}" "ALLOW_SERVICES=true"
reconcile svcuninst add
reconcile svcuninst2 add
printf '[Unit]\nDescription=mine\n' > "${UNIT_DIR}/workbench--svcuninst2--other.path.keep"
unset WORKBENCH_OS
# Only these two modules' services are in play for the uninstall.
for m in a--b svcforeign svcgit svcmac svcnoapi svcnomgr svcoff svcplain svcplat svctest svctwo svcunk; do
    rm -rf "${MODULES:?}/${m}"
done
native_exists svcuninst build && native_exists svcuninst2 build && ok "uninstall fixture: two modules with services installed" || fail "uninstall fixture"
wb_core uninstall --dry-run
{ grep -q 'the background services of svcuninst: build' "${OUT}" && grep -q 'the background services of svcuninst2: build, other' "${OUT}"; } && ok "wb uninstall --dry-run: the preview lists each module's services" || { fail "uninstall preview"; cat "${OUT}"; }
{ grep -q 'The background services of `svcuninst`: build' "${OUT}"; } && ok "wb uninstall --dry-run: the notes list them too" || fail "uninstall notes (dry run)"
native_exists svcuninst build && ok "wb uninstall --dry-run: nothing was removed" || fail "dry run removed a unit"
# A unit of ours that was replaced by the user's own file since it was installed.
if [[ "${NATIVE}" == "linux" ]]; then
    printf '[Unit]\nDescription=replaced by the user\n' > "${UNIT_DIR}/workbench--svcuninst2--other.service"
fi
wb_core uninstall --yes
{ ! native_exists svcuninst build && ! native_exists svcuninst2 build; } && ok "wb uninstall removes every module's services" || { fail "uninstall left a service"; cat "${OUT}" "${ERR}"; }
if [[ "${NATIVE}" == "linux" ]]; then
    { [[ -f "${UNIT_DIR}/workbench--svcuninst2--other.service" ]] && grep -q 'workbench--svcuninst2--other.service' "${XDG_DATA_HOME}/workbench/REMOVAL-NOTES.md" 2>/dev/null; } && ok "wb uninstall leaves a unit that isn't workbench's, and the notes name it" || { fail "uninstall: the replaced unit"; cat "${OUT}" "${ERR}"; }
fi
grep -q 'The background services of `svcuninst`' "${XDG_DATA_HOME}/workbench/REMOVAL-NOTES.md" 2>/dev/null && ok "wb uninstall: the removal notes list what was removed" || fail "uninstall: notes lack the services section"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
