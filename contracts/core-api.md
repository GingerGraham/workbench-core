# Core API contract

The interface `workbench-core` guarantees to every module — checked via a
manifest's `core_api: ">=X.Y <A.B>"` range against `CORE_API_VERSION`
(`~/.config/workbench/core/version`, see `contracts/state-schema.md`) before
any of that module's `register.shell[]` files are sourced. A module whose
declared range isn't satisfied is refused loudly (a warning naming the
module and the mismatch), never silently skipped.

**Before editing anything below this line:** adding a function, variable,
or platform fact to this file's documented surface requires bumping
`CORE_API_VERSION`'s minor segment in the same change (`lib/core/version.sh`
and `lib/core/version-defaults.conf`). Removing or changing the behaviour
of anything already documented here requires a major bump instead (reset
minor to `0`) — this invalidates every module's existing `<A.B>` upper
bound, so treat it as a real break, not a routine edit. See docs/decisions-log.md D29.

## Platform facts

Exported once per shell session (`lib/loader.sh`, re-affirmed idempotently
by `_workbench_detect_platform()` in `lib/core/functions.sh` if core's own
tier is sourced later):

| Variable | Values | Notes |
|---|---|---|
| `WORKBENCH_OS` | `Linux` \| `Mac` | |
| `WORKBENCH_WSL` | `true` \| `false` | |
| `WORKBENCH_DISTRO` | `rhel` \| `debian` \| `suse` \| `arch` \| `unknown` | Linux only; `unknown` on macOS. |
| `WORKBENCH_DISTRO_ID` | os-release `ID` as written (e.g. `fedora`, `ubuntu`, `pop`, `debian`, `arch`, `opensuse-leap`), or `unknown` | Linux only; `unknown` on macOS, without `/etc/os-release`, or for a value outside `a-z 0-9 . _ -`. Selects exact-ID `distro`-tier files. **New in `CORE_API_VERSION` 1.11** (docs/decisions-log.md D126). |
| `WORKBENCH_SHELL` | `bash` \| `zsh` \| `sh` | |
| `WORKBENCH_ARCH` | raw `uname -m` (e.g. `x86_64`, `arm64`, `aarch64`) | **New in workbench-core** — did not exist in the donor codebase at all. No universal name-normalizer is provided; see `docs/guide/module-authoring.md` for the two common per-tool normalization snippets. |

## Elevation & shell utility functions

Defined in `lib/core/functions.sh`, available in every interactive shell
once core's own `core`-tier registration is sourced:

- `elevate-cmd <command...>` — runs a command elevated (`sudo` or `run0`).
- `get-elevation-command` — prints `sudo` or `run0`, whichever is usable.
- `sudo-test` — checks (without prompting) whether the current user has
  `sudo`/`run0` access.
- `dedupe-path` — removes duplicate `PATH` entries in place, preserving
  first-seen order.
- `_str_lower <string>` — lowercases via `tr`, bash-3.2/zsh-safe (no
  `${var,,}`). **New in `CORE_API_VERSION` 1.1.**
- `detect-package-manager` — sets/exports `PACKAGE_MANAGER` to one of
  `apt`/`dnf`/`yum`/`zypper`/`pacman`/`brew`.
- `_read_prompt <prompt> <var>` / `_read_prompt_silent <prompt> <var>` —
  `/dev/tty`-safe interactive prompts, usable from a script even when stdin
  is not a terminal. Ported from workbench-precursor's `tools/git.sh` —
  deliberately part of core, not `workbench-git`, since it has no git-
  specific behaviour at all.
- `workbench_port_in_use <port>` — 0 when anything listens on TCP `<port>`
  on any address, 1 when nothing does, 2 when neither `ss` nor `lsof` is
  available. **New in `CORE_API_VERSION` 1.12** (docs/decisions-log.md
  D129).
- `workbench_port_pick <base> <label> [<taken>...]` — prints the first port
  from `<base>` to `<base>+99` that nothing listens on and that isn't one of
  `<taken>`. A port used on any address counts as used. Messages start with
  `<label>:`. Without `ss` or `lsof` it warns once and prints the first port
  not in `<taken>`; when every port in the range is used it logs an error
  and returns 1; a non-numeric `<base>` returns 2. **New in
  `CORE_API_VERSION` 1.12.**
- `workbench_table [--indent <n>] [--title-columns <n>] [--width <n>]` —
  prints TAB-separated rows from stdin, header first, as an aligned table:
  each column as wide as its longest cell, two spaces apart, a rule of
  dashes under each heading, the last column never padded, and no line
  ending in a space. When the table is wider than the width, each row is
  printed as a block instead: the first `<n>` cells (`--title-columns`,
  default 1) joined with `/` on one line, then one line per other cell,
  `  <heading in lower case>  <value>`, blocks separated by a blank line.
  The width is `--width` when given (`0` is no limit); otherwise the
  terminal's when stdout is a terminal (`stty size` on `/dev/tty`, then
  `$COLUMNS`, then 80), and no limit when it isn't, so output that is
  piped or captured is always the table. `--indent` prefixes every line
  with `<n>` spaces and counts toward the width. Widths are counted by
  `awk`'s `length()`: characters in gawk with a UTF-8 locale, bytes in
  mawk and BSD awk. No input prints nothing and returns 0; an unknown
  option or a non-numeric value returns 2. A cell must not contain a TAB
  or a newline. **New in `CORE_API_VERSION` 1.16** (docs/decisions-log.md
  D158).
- `workbench_pick [--prompt <text>] [--default <n>] [--value-column <n>]
  [--hide-value] [--title-columns <n>]` — asks the user to choose one row.
  Input on stdin is `workbench_table`'s: TAB-separated rows, header first.
  The list is shown on `/dev/tty` with a `#` column in front; the chosen
  row's value column (default 1) is printed on stdout. At the prompt a
  number selects a row; other text is matched, ignoring case, against every
  cell, the hidden one included (one match selects, several are listed with
  their numbers and asked again); Enter takes `--default`; `q` gives up. A
  number of up to three digits that is no row's number is refused, a longer
  one is treated as text. `--hide-value` keeps the value column off the
  screen; `--title-columns` is passed to `workbench_table` for narrow
  terminals. Returns 0 with the value, 1 on `q`, end of input or no rows, 2
  for a bad option, and 3, printing nothing, when there is no terminal. **New
  in `CORE_API_VERSION` 1.17** (docs/decisions-log.md D169).
- `workbench_layers_is_preference <module> <layer-id>` and
  `workbench_layers_summary <module> <layer-id>` — whether the module's
  current manifest marks a layer `preference: true`, and the lines of its
  `summary:`. A preference layer is added where the user has no config of
  their own only once they have said yes (`wb files resolve`, the install
  question, a flag). **New in `CORE_API_VERSION` 1.18**: `preference:` and
  `summary:` on `layers[]`; `workbench_layers_is_preference`,
  `workbench_layers_summary` (docs/decisions-log.md D174).
- **New in `CORE_API_VERSION` 1.19**: `deploy[].yield_to` accepts
  `~/.config/git/ignore` and `~/.config/git/attributes`, and a `gitconfig`
  `under` layer goes into the user's `~/.config/git/config` when that file
  holds settings of theirs (docs/decisions-log.md D195). No new functions.
- `workbench_complete <provider> <command>...` — tab completion for a
  module's commands, in bash and zsh, from one provider function written in
  plain shell. Core calls `<provider> <index> <word0> <word1> ...`: `<word0>`
  is the command, and `<index>` is the position of the word being completed
  (0 is the command). The provider prints one candidate per line,
  optionally `candidate<TAB>description` (zsh shows the description, bash
  the candidate only), or the single line `@files` to hand the word to the
  shell's own file-name completion. The words arrive unquoted, as the command
  would receive them (`Acme Corp`, not `Acme\ Corp` or `"Acme C`), and a
  candidate is printed as plain text: core escapes a space or other special
  character when it inserts the candidate in bash, and zsh does so itself.
  It runs on every TAB, so it must be
  fast and print nothing on stderr. Command names are letters, digits, `-`
  and `_`; any other name returns 2 and nothing is registered. In zsh,
  registrations survive a later `compinit`: a precmd hook restores them.
  Modules guard the call with `command -v workbench_complete`: a core
  older than 1.13 refuses the module's new register list but keeps the
  previous one, which can still source the updated file.
  **New in `CORE_API_VERSION` 1.13** (docs/decisions-log.md D132).
- `_extract_function_names` / `_extract_alias_names` / `_get_functions_in`
  / `_get_aliases_in` — the getter-introspection primitives every
  `get-<domain>-functions` getter (declared via a module's
  `register.getters[]`) is built from. `_get_functions_in`/
  `_get_aliases_in` also filter on the `_<name>-available` predicate
  convention below and print, under the available list, a block of the
  names left out grouped by what they need (with an install command only
  where `wb tools` has such an installer) — additive, script-transparent
  to a getter that never declares any predicates. The block replaced an
  earlier one-line hidden-count hint; this is presentation only, in the
  same class as D72/D73 (docs/decisions-log.md D86).
- `_wb_declare_availability <command> <name> [<name> ...]` /
  `_wb_alias_availability <check-function> <name> [<name> ...]` —
  bulk-declare a `_<name>-available` predicate for one or more
  function/alias names, backed by a `command -v <command>` check or an
  existing boolean-returning `<check-function>` respectively. **New in
  `CORE_API_VERSION` 1.2.** A module may also hand-write `_<name>-available`
  directly for anything more specific — that's a naming convention
  `_get_functions_in`/`_get_aliases_in` read, not a function this contract
  needs to declare. Exit 0 means the paired `<name>` is available/shown,
  exit 1 hides it from every listing surface; a `<name>` with no predicate
  declared is always shown. `wb functions --all` /
  `WORKBENCH_FUNCTIONS_SHOW_ALL=true` bypasses gating regardless of any
  predicate. See `docs/guide/module-authoring.md`, "Declaring function
  availability", for the full contract.
- `_wb_availability_needs [--install <tool>] <needs-text> <name> [<name> ...]`
  — records, for each `<name>`, what it needs (shown in listings under
  "available once tooling is installed") and, with `--install`, the
  `wb tools` friendly name that would provide it. Defines no predicate:
  pair it with a hand-written `_<name>-available`. Tabs and newlines in
  `<needs-text>` are replaced with spaces. A name with a predicate but no
  recorded needs text is listed under "module gave no reason". **New in
  `CORE_API_VERSION` 1.7.**
- `_wb_alias_availability [--needs <text>] [--install <tool>] <check-function> <name> [<name> ...]`
  — the existing function with two optional leading flags: `--needs`
  records the needs text through `_wb_availability_needs`, `--install`
  adds the `wb tools` name (and requires `--needs`). The flagless form is
  unchanged. An unknown `--flag` is an error (status 2) and declares
  nothing. `_wb_declare_availability` now also records its `<command>` as
  both needs text and install name. **New in `CORE_API_VERSION` 1.7.**
- `_wb_run_with_timeout <seconds> <command> [args...]` — portable
  (bash-3.2-safe) watchdog: backgrounds `<command>`, races it against a
  sleep/kill watchdog, and returns its real exit status if it finished in
  time, or `124` (GNU `timeout`'s own convention) if it had to be killed.
  `_wb_function_available` (above) now runs every `_<name>-available`
  predicate through this, bounded to
  `WORKBENCH_AVAILABILITY_TIMEOUT_SECONDS` (default `1`, overridable) — a
  predicate that hangs is killed and hidden, never blocks a listing
  command indefinitely. **New in `CORE_API_VERSION` 1.3.**
- `_wb_cache_bool <cache-key> -- <command> [args...]` — runs `<command>`
  at most once per `<cache-key>` for the lifetime of the current
  top-level process, returning the cached exit status on every later
  call with the same key, even across the subprocess boundary
  `_wb_run_with_timeout` introduces (file-backed, not an in-shell
  variable, precisely so a predicate call backgrounded by
  `_wb_run_with_timeout` still shares the cache). For a hand-written
  predicate whose real check is expensive (a live agent/hardware/network
  probe) but conceptually shared across several exposed names. `<cache-
  key>` is the author's own choice, never derived from `<command>` — see
  `docs/guide/module-authoring.md`, "Declaring function availability", for a
  worked example. **New in `CORE_API_VERSION` 1.3.**
- `_wb_layers_settle <module>` — puts that module's workbench blocks back
  in position after a module function wrote to one of their target files
  (docs/decisions-log.md D82). Call it after `git config --global ...` or
  any other write to a layered file: git appends a new section at the end
  of the file, after a block that has to stay last. Runs `wb files
  settle <module>` (the interactive shell doesn't load `lib/files/`);
  silent, never fails the caller. **New in `CORE_API_VERSION` 1.6.**
- `_wb_module_getter <module> <function>` — the body of every
  core-generated getter: lists the functions and aliases in `<module>`'s
  registered shell files (its `register.list`, platform/distro files that
  don't apply to the host left out), labelled from its `getters.list`.
  Needs no `BASH_SOURCE`, so it works the same in bash and zsh. The loader
  defines `<function>() { _wb_module_getter <module> <function>; }` for
  every `register.getters[]` entry that no registered file defined itself;
  a hand-written getter always wins. Rule: declare the getter in
  `register.getters[]` and don't define it; a module relying on generated
  getters declares `core_api: ">=1.8 <2.0"` (docs/decisions-log.md D89).
  `_extract_function_names` now also matches `function name {` and
  `function name() {`. **New in `CORE_API_VERSION` 1.8.**
- `_wb_prompt_hook_registered <function-name>` — true when
  `<function-name>` is already hooked into the prompt cycle: bash
  `PROMPT_COMMAND` (scalar or array) or zsh `precmd_functions`. Lets a
  module install a tool's shell hook (direnv's `_direnv_hook`, say) only
  when nothing else has, without duplicating it (docs/decisions-log.md
  D83). **New in `CORE_API_VERSION` 1.6.**

- `workbench_alias_define <name> <module> <value>` — defines the alias
  `<name>` as `<value>` only when the name is free; returns 0 when it
  defined, refreshed or found an identical alias, and 1 when an existing
  definition was left in place. **Modules define aliases only through
  this function** (docs/decisions-log.md D124). A name is free when
  workbench defined it earlier in this shell and it is still the alias
  workbench set (a reload refreshes it, so a module update's new value
  takes effect), when nothing of that name exists, or when an alias exists whose
  definition is identical to `<value>`'s. It is not free when a function
  of that name exists, or a different alias does (this includes an alias
  workbench set earlier and the user has since replaced: it is no longer
  workbench's, and a reload leaves the user's); the clash is recorded
  (name, `<module>`, `alias` or `function`, `<value>`) and the existing
  definition stays. A command on `PATH` is not a clash. `<module>` is the
  module's name, used only to report the clash. Works the same in bash and
  zsh, and forks no process for a free name. Write each call at the start
  of a line (inside an `if` block, not after `&&`): listings find a name
  only there. The function is defined in `lib/core/functions.sh`, so it
  exists from the `core` tier on. **New in `CORE_API_VERSION` 1.10.**
- `workbench_alias_is_ours <name>` — true when workbench defined an alias
  of that name in this shell. **New in `CORE_API_VERSION` 1.10.**
- `WORKBENCH_ALIASES_OURS` (space-separated names) and
  `WORKBENCH_ALIAS_CLASHES` (newline-separated `name|module|kind|value`
  records) — the shell state behind the two functions. Read-only for
  modules; not exported. The loader empties the second at the start of
  every pass and never touches the first. **New in `CORE_API_VERSION`
  1.10.**
- `_extract_alias_names` also matches `workbench_alias_define NAME ...` at
  the start of a line, and a name workbench left alone is dropped from
  `get-<domain>-functions` and `wb functions`. **Changed in 1.10**
  (additive: every name listed before is still listed).

Modules that declare `layers:` or call either 1.6 function declare
`core_api: ">=1.6 <2.0"`. Modules that call `_wb_availability_needs` or
pass `--needs`/`--install` to `_wb_alias_availability` declare
`core_api: ">=1.7 <2.0"`. Modules that rely on core-generated getters, or call
`_wb_gh_release_asset_url`, declare `core_api: ">=1.8 <2.0"`. Modules that
pass `<min_major>` to `_ensure_npm` declare `core_api: ">=1.9 <2.0"`: on an
older core the argument is ignored and the fallback installs whatever
Node.js the distro has. Modules that call `workbench_alias_define` declare
`core_api: ">=1.10 <2.0"`: on an older core the function doesn't exist, so
the alias is never defined. Modules that call `workbench_port_in_use` or
`workbench_port_pick` declare `core_api: ">=1.12 <2.0"`. Modules that call
`workbench_complete` declare `core_api: ">=1.13 <2.0"`. Modules that call
`workbench_table` declare `core_api: ">=1.16 <2.0"`, and guard the call
with `command -v`, falling back to `column -t`. Modules that call
`workbench_pick` declare `core_api: ">=1.17 <2.0"`, and guard the call with
`command -v`, falling back to a prompt of their own. Modules that
mark a layer `preference: true` declare `core_api: ">=1.18 <2.0"`: an older
core ignores the key and adds the layer without asking. Modules that name
git's ignore or attributes file in `yield_to` declare
`core_api: ">=1.19 <2.0"`: an older core refuses the whole manifest.

## Install-helper functions (`lib/core/installers-common.sh`)

**New in `CORE_API_VERSION` 1.1.** Promoted from workbench-precursor's
`installers-common.sh` (docs/decisions-log.md D34) so every module's
`install-<name>` functions (`register.installers[]`) share one
implementation instead of each ecosystem module (`workbench-cloud`,
`workbench-iac`, `workbench-containers`, `workbench-security`,
`workbench-ai`, `workbench-devtools`, `workbench-desktop`, and any future
module) carrying its own copy:

- `_download_file_robust <url> <output_file>` — retried https-only download
  that fails on HTTP errors; writes via temp file + rename, never resumes onto
  an existing file (changed in 1.4 — D74).
- `_node_version_at_least <major>` — true if the active `node`'s major
  version is `>= <major>`.
- `_ensure_npm [<min_major>]` — ensures `npm` resolves, preferring `nvm`
  (live shell function → unsourced `nvm.sh` → LTS install →
  package-manager fallback). **`<min_major>` is new in 1.9:** when given,
  the package-manager fallback — the only step that elevates — runs only if
  the manager's own candidate Node.js is at least `<min_major>`; a lower or
  unreadable candidate returns 1 without elevating, so the caller can point
  the user at `nvm`. `brew` doesn't elevate and isn't gated. Without it the
  behaviour is unchanged. A caller that needs a minimum should still check
  the active Node.js afterwards with `_node_version_at_least`.
- `_npm_global_install <package>` — installs/updates a global npm package,
  redirecting to `~/.local` when the active npm prefix is system-owned
  (`/usr`, `/opt`) so no elevation is required.

**New in `CORE_API_VERSION` 1.4.**

- `_wb_sha256 <file>` — prints the lowercase hex SHA-256 of `<file>`, via
  `sha256sum` (Linux) or `shasum -a 256` (macOS).
- `_wb_gh_asset_digest <releases-api-json> <browser_download_url>` — prints
  the hex SHA-256 GitHub publishes for one release asset (the asset's
  `"digest": "sha256:<hex>"` field), or nothing when the asset is absent or
  its digest is null. Integrity only: it proves the bytes are the ones GitHub
  stored for that release, not that upstream is trustworthy.
- `_wb_fetch_verified <url> <dest> <expectation> [asset-name]` — downloads
  `<url>`, verifies its SHA-256, and only then moves it to `<dest>`. Fails
  closed: any missing, malformed or mismatching hash leaves `<dest>`
  untouched and returns non-zero. `<expectation>` is one of:
  - `<64 hex chars>` — the expected SHA-256 itself
  - `sums:<url>` — an upstream checksums file, lines `"<hex>  <name>"` or
    `"<hex> *<name>"`; the line for `[asset-name]` is used (default: the
    last path segment of `<url>`)
  - `hashfile:<url>` — a file whose first whitespace-separated token is the
    hex digest (e.g. kubectl's `.sha256`, helm's `.sha256sum`)
- `_wb_key_has_fingerprint <keyfile> <fingerprint>` — true iff the OpenPGP
  key file (armored or binary) contains a primary key whose fingerprint is
  exactly `<fingerprint>` (40 hex; spaces and case ignored). Uses a
  throwaway `GNUPGHOME` so the user's keyring is never touched. **Presence
  check only — never a trust decision** (see 1.5 below).

**New in `CORE_API_VERSION` 1.8.**

- `_wb_gh_release_asset_url <releases-api-json> <ERE>` — prints the first
  `browser_download_url` in a GitHub releases-API response that matches
  `<ERE>`, or nothing. Promoted from identical private
  `_gh_release_asset_url` copies in workbench-desktop, -devtools, -git and
  -shell (docs/decisions-log.md D90).

**New in `CORE_API_VERSION` 1.5.** Vendor signing keys are trusted only as
pinned, local copies (D79). Modules must not pass a downloaded key file to
`rpm --import` or apt directly.

- `_wb_key_extract_pinned <keyfile> <out_file> <armor|binary> <fingerprint> [<fingerprint> ...]`
  — writes to `<out_file>` only the primary keys from `<keyfile>` whose
  fingerprints are pinned; any other key is dropped with a warning; fails if
  no pinned key is present.
- `_wb_rpm_import_pinned_key <key_url> <local_name> <fingerprint> [<fingerprint> ...]`
  — downloads the key, keeps only the pinned key(s), installs them as
  `/etc/pki/rpm-gpg/RPM-GPG-KEY-workbench-<local_name>` and `rpm --import`s
  that local file. Prints the installed path.
- `_wb_apt_keyring_pinned <key_url> <keyring_path> <fingerprint> [<fingerprint> ...]`
  — downloads the key and installs only the pinned key(s) as a binary apt
  keyring at `<keyring_path>` (`/etc/apt/keyrings/*.gpg` or
  `/usr/share/keyrings/*.gpg`).
- `_wb_dnf_vendor_repo --id <id> --name <name> --baseurl <https-url> --key-url <https-url> --fingerprint <fpr> [--fingerprint <fpr> ...] --include <pkg> [--include <pkg> ...] [--repo-gpgcheck]`
  — writes `/etc/yum.repos.d/<id>.repo` with `gpgcheck=1`, a local pinned
  `gpgkey=file://…` and `includepkgs=`, so dnf can never import a different
  key from the vendor later. Rewritten on every call.

Registered in core's own `.dotfiles-sync.yml` at `tier: core`, the same
tier `functions.sh`/`version.sh` use — every module's `lazy`-tier installer
file is guaranteed these are already sourced by the time it runs.

These helpers are available to `install-*` functions however they are
invoked: from an interactive shell, during a sync, and through
`wb tools install` / `wb tools upgrade`. The last runs in a fresh `wb`
process that never goes through the loader, so `bin/wb` requires
`lib/core/installers-common.sh` itself before it runs a module's installer
(docs/decisions-log.md D87). `bin/wb` still does not load the file at
startup (D65).

## Loader tiers

`register.shell[].tier` is one of `env` / `core` / `tools` / `platform` /
`distro` / `lazy`, sourced in that fixed order across every registered,
load-enabled module (`lib/loader.sh`). Within a tier, modules are processed
in module-name order, and a module's own files in the order its
`register.list` lists them (by convention, prefix env-tier filenames
numerically — `00-`, `10-`, `20-` — the same way workbench-precursor's
`env/` directory did, to control intra-module ordering explicitly).

`platform` and `distro` are the two tiers with a filename-as-selector
convention layered on top: a `platform`-tier file only loads if its
basename (minus `.sh`) is `linux`, `macos`, or `wsl` (the last loading
*additionally* whenever `WORKBENCH_WSL=true`, not instead of the OS file); a
`distro`-tier file loads if its basename matches `WORKBENCH_DISTRO` or
`WORKBENCH_DISTRO_ID` exactly (never `ID_LIKE`); both load, in
`register.list` order, when a module ships a family file and an ID file.
Where an ID equals a family name (`rhel`, `debian`, `arch`), the file is the
family file. Every other tier loads unconditionally — a module wanting narrower
conditional loading does so inside its own sourced file (e.g. guard on
`command -v <tool>`).

## Homebrew on PATH

**New in `CORE_API_VERSION` 1.14** (docs/decisions-log.md D134).

Before the first tier, the loader looks for an executable `brew` at
`$HOMEBREW_PREFIX/bin/brew` (when `HOMEBREW_PREFIX` is set), then at
`/opt/homebrew` and `/usr/local` on macOS, or `/home/linuxbrew/.linuxbrew` and
`~/.linuxbrew` on Linux. When it finds one it:

- adds `<prefix>/bin` and `<prefix>/sbin` to `PATH`, at the front on macOS and
  at the end on Linux, or as `WORKBENCH_BREW_PATH` (`front` | `end` | `off`)
  says. A directory already on `PATH` is never moved.
- exports `HOMEBREW_PREFIX`, and `HOMEBREW_CELLAR` and `HOMEBREW_REPOSITORY`
  when they are unset.
- in zsh, adds `<prefix>/share/zsh/site-functions` to `fpath`, on the same
  side as `PATH`.

With `WORKBENCH_BREW_PATH=off` the loader does none of this.

A module may rely on `command -v brew` and `HOMEBREW_PREFIX` from the `env`
tier on. `detect-package-manager` is unchanged: on Linux a native package
manager is reported even when brew is on `PATH`.

## Module services

**New in `CORE_API_VERSION` 1.15** (docs/decisions-log.md D137).

A module's manifest may declare `services:`: commands core installs as per-user systemd units (Linux) or launchd agents (macOS), run at login or when a path changes. The key, its field rules, the unit and label names, the ownership marker and the consent model are in [manifest-spec.md](manifest-spec.md#services). What a module can rely on:

- The command runs with `WORKBENCH_MODULE_NAME` (the name the user added the module under) and `WORKBENCH_MODULE_DIR` (its `current` directory, the logical path) in its environment. It runs from the user's login environment, not an interactive shell: no `register.shell` function is defined there.
- `WORKBENCH_MODULE_DIR` is a path that survives updates. A snapshot path doesn't: record the `current` one.
- Nothing is installed until the user allows it (`wb add --allow-services`, `wb services enable`). A module can't tell whether they have.
- Declare `core_api: ">=1.15 <2.0"`. An older core ignores the key.

## The prompt-ownership convention

Core sets only a bare, functional fallback `PS1`/`PROMPT` — no opinionated
prompt-manager election (that belongs to `workbench-shell`, Wave C). A
module that wants to manage the prompt should do so from one of its own
registered tier files, then set `WORKBENCH_PROMPT_SET=true`; the loader
skips its own fallback whenever that variable is already set. This keeps
the loader itself free of any hardcoded list of known prompt tools.

Before every tier pass — including a reload in an already-running shell,
not just a fresh shell start — the loader clears `WORKBENCH_PROMPT_SET`/
`WORKBENCH_PROMPT_ENGINE` and, only if a previous pass in this same shell
had already set them, resets bash's `PROMPT_COMMAND`/zsh's
`precmd_functions` too (docs/decisions-log.md D50). A prompt-owning module
can rely on this: your own guard never needs to defensively clear a
competing engine's leftover hook before running — by the time your tier
content is reached, the slate is already as clean as a brand-new shell's.

## The tracking-variable contract

For every registered module (core included), the loader exports a
**derived, read-only** `WORKBENCH_TRACK_<MODULE>` environment variable,
sourced from that module's `sync.conf` (`TRACK_MODE:TRACK_REF`, e.g.
`latest:v1.4.2` or `branch:my-feature`) — never written back the other
direction. `<MODULE>` is the module's registration name, uppercased (ASCII,
ported through `tr` — no `${var^^}`, for bash 3.2 compatibility) with any
`-` replaced by `_`. Published now as a standing contract (docs/architecture.md
§9.5/D7) so Wave C's modules have something settled to build against, even
though none exist yet. See `contracts/tracking-spec.md` for the full
`TRACK_MODE` state machine this variable reflects.

## Versioning

Three independent values (the first, `CORE_API_VERSION`, is itself `X.Y`,
not a bare integer — see D29) in `~/.config/workbench/core/version` —
see `contracts/state-schema.md` for the full file shape and
`lib/core/semver.sh` for the range-satisfaction check.

`CORE_API_VERSION` is unconditionally resynced to the currently-running
release's value on every `wb install`/`wb apply`
(`_workbench_sync_version_facts`, `lib/core/version.sh`) — it states only
what the running code provides, with no side effect to sequence, so an
existing host is never allowed to lag a fresh install (docs/decisions-log.md
D36). `STATE_SCHEMA_VERSION` keeps its separate, deliberate
migrate-then-advance semantics (`_workbench_migrate_state_schema`),
unchanged — it asserts a claim about the shape of other on-disk files, so
advancing it has to be sequenced with that shape's own migration.

The version file previously also carried a `MANIFEST_SCHEMA_VERSION`
field; it has been retired (docs/decisions-log.md D37) — its getter had zero
callers, and real manifest-schema-version enforcement was always the
separate, hardcoded `_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED` constant
(`lib/manifest/parse.sh`/`validate.sh`).
