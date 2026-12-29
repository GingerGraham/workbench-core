# Changelog

All notable changes to `workbench-core` are documented here.

## [Unreleased]

## [2.49.3] - 2026-12-29

### Fixed

- **`wb files restore` puts your settings back after `use` and then `policy
  ... skip`.** It used to show a preview, then say there was nothing to
  restore, and `restore ... all` and `wb remove --restore` skipped these files
  without saying. The same applies to a block or file you deleted after `use`.
  `skip` now says how to get your settings back.

## [2.49.2] - 2026-12-29

### Fixed

- **`wb files use git gitconfig` keeps your logins, signing and aliases.** It
  removes only the settings the module's defaults also set, such as
  `pull.rebase`, instead of everything but `[user]`. "Use workbench's" at
  install and `--use-files` do the same.
- **`use` removes those settings from `~/.gitconfig` too** when the block is
  in `~/.config/git/config`, so the module's value applies. `restore` puts
  both files back.
- **`wb files restore` keeps the blocks that are there now**, and no longer
  brings back a block from the backup.

## [2.49.1] - 2026-12-29

### Fixed

- **`wb files` commands act on git's defaults block where it is** after you
  add settings to `~/.config/git/config`. `policy ... skip` and `restore`
  remove it from `~/.gitconfig`, `status` names the right file, and `use`
  moves it first. `skip` also removes a block that 2.49.0 left behind.
- **The block moves at the next scheduled update check**, not the module's
  next release. `wb files settle git` moves it straight away. The same check
  now puts any module's out-of-place block back.

## [2.49.0] - 2026-12-27

### Added

- **A module can leave its git ignore or attributes list out when you have
  your own**, by naming `~/.config/git/ignore` or `~/.config/git/attributes`
  in `yield_to`. Core API 1.19.

### Fixed

- **git defaults no longer override settings in `~/.config/git/config`.**
  When that file holds settings of yours, the defaults block goes at its top
  instead of in `~/.gitconfig`. An installed block moves across the next time
  its module updates.

## [2.48.2] - 2026-12-26

### Fixed

- **A module file that reads stdin while loading no longer stops the module's
  later files loading.**

## [2.48.1] - 2026-12-26

### Fixed

- **A refused release candidate fails in seconds**, not after a full CI run.
  The checks that can refuse one now run first, and again just before
  publishing. Module repositories get this by adding a `check` job to their
  `release-candidate.yml` (see `docs/module-repo-standards.md`); one without
  it still works as before.
- **A refusal over the pull request's title says what to change it to**,
  for example "give it the type fix or perf", and says "wouldn't release at
  all" for a title such as `docs:` instead of "makes a none one".

## [2.48.0] - 2026-12-23

### Added

- **`wb version` and `wb status` say when core is on a release candidate**,
  as in "workbench-core 2.46.3 (following v2.47.0-rc.1)". A candidate's
  own version file still reads the release before it.
- **A release candidate is refused when it couldn't be followed by its
  release**: when the branch would release as a version that is already
  out, or when the pull request's title would release at a different level
  than the branch's commits. The workflow says which, and what to change.
  It also comments the candidate and how to try it on the pull request.

## [2.47.0] - 2026-12-23

### Added

- **Release candidates.** A change's author can publish a numbered candidate
  such as `v1.3.0-rc.2` from a pull request's branch, as an immutable
  pre-release that passed CI. `wb track <name> --rc` follows the newest
  version, candidates included, with no waiting period, and moves to the
  final release when it is out. `wb track <name> --latest` goes back to
  releases only, which can be an older version. Nothing changes for anyone
  who doesn't opt in: releases, `bootstrap.sh` and the default tracking
  ignore candidates.

## [2.46.3] - 2026-12-23

### Changed

- Publish module-consumed CI changes since v2.46.2 (.github/actions, module-*.yml, .github/scripts/module-ci, .github/scripts/ci/decide-platforms.sh) so module CI picks them up (D80, D95, D178).

## [2.46.2] - 2026-12-22

### Fixed

- **The shell-pattern check now catches a download piped into a shell when
  the shell name is followed by `;`, `)` or `&`**, as in
  `curl … | bash; echo done` and `(curl … |sh)`. These passed before.
- **A third-party module's shell-pattern findings now appear on the question
  they bear on.** The screen that asks whether to add a module lists them.
  An update that brings a kind of finding the version you have didn't
  contain asks before it switches, and with no terminal to ask on it stays
  on the version you have. An update with no new kind asks nothing.
- **The malware scan works when the ClamAV daemon can't read your home
  directory**, as with `clamd` under SELinux on Fedora. `clamdscan` retries
  by sending the files' contents to the daemon. If both attempts fail, the
  module still reads as "wasn't checked".

## [2.46.1] - 2026-12-22

### Changed

- **`wb status` no longer says where a machine's policy file is** when it
  explains why a module is blocked. It still says why, and what you can do.

## [2.46.0] - 2026-12-22

### Added

- **Modules from elsewhere are checked before they go live.** When you add
  or update a module that isn't one of workbench's own, workbench looks
  through it for shell code worth reading first (running code straight from
  the network, sending data to a server, touching credentials or SSH keys)
  and shows one line per kind. It never blocks. If ClamAV is already
  installed, it also scans for known malware, and a hit refuses that version.
  Workbench doesn't install ClamAV, and says nothing about malware when it
  isn't there. If a scan can't finish, you're told the module wasn't checked.
- **The background timer downloads and checks newer versions of modules that
  don't update themselves**, without using them, so `wb update <name>`
  doesn't make you wait. Such a version isn't counted among the ones
  `wb revert` goes back to.
- **A module you added earlier is scanned for malware once.** If something is
  found, new shells stop loading it, `wb status` says why, and
  `wb load enable <name>` loads it anyway.

## [2.45.1] - 2026-12-22

### Fixed

- **With a policy file, zsh shells printed `tr: command not found` for each
  module, and an allow list refused every module, official ones included.**
  zsh ties a function's local variable named `path` to `PATH`, so working out
  a module's repository emptied `PATH` partway through. bash wasn't affected.
  Shells now decide the same thing under both. Machines with no policy file
  were not affected. If you installed a policy file on 2.45.0 and use zsh,
  run `wb update`.

## [2.45.0] - 2026-12-22

### Added

- **Administrators can limit which modules a machine may use.** A file at
  `/etc/workbench/policy.conf` allows, denies and trusts modules by the
  repository they come from. `allow official` allows workbench's own,
  `allow <host>/<owner>/*` an organisation's, `deny` refuses, and `trust`
  makes an organisation's modules update themselves for everyone. Without
  the file, nothing changes. A file that isn't root's, or has a line that
  isn't a rule, blocks adding and updating rather than being ignored, and
  modules already installed keep loading. A `report` line shows what the
  rules would do without doing it. `wb policy check` shows the verdicts,
  also for a file that isn't installed yet (`--file`). `wb add`, `wb update`
  and `wb trust` refuse what the rules refuse, and say why. A module that is
  refused after it was installed stops loading in new shells and its
  background services stop; nothing is deleted, and it all returns when the
  rule goes. `wb status` shows `blocked`, with the reason. See
  [Choosing which modules a machine may use](docs/guide/managed-machines.md).
- **Workbench can withdraw a version.** Core now ships a list of versions
  that must not be used. A machine that has one stops loading it, and no
  machine installs one, whatever its policy says. The list is empty today.
  `wb status` says `blocked` and what to do: `wb update <name>`, or
  `wb track <name> --latest` if the module is pinned.
- **`wb install --bundle` finishes the modules a policy allows** and then
  ends with an error naming the ones it skipped.

## [2.44.0] - 2026-12-21

### Changed

- **Updates are paused for modules added from elsewhere; `wb trust <name>`
  restores them.** A module that isn't one of workbench's own, such as one
  from your own repository, no longer updates with a plain `wb update`,
  in the background, or when core upgrades. It keeps working on the version
  it has. `wb update <name>` fetches it, and asks first when the new version
  adds a setup step, service, installer, config block or file the old one
  didn't have. `wb trust <name>` lets a repository you trust update by
  itself again, and `wb trust` lists where each module comes from. The next
  new shell after upgrading tells you once which modules are paused, and
  `wb status` shows `paused` for them.
- **`wb add` asks once before adding a module that isn't one of workbench's
  own.** It shows what the module adds and links to its code. The answer
  defaults to no. Without a terminal, add `--accept-third-party`; `wb
  install` takes the same flag. If an add stops before you answer, because
  the download failed or you pressed Ctrl-C, `wb update <name>` asks then,
  and installs nothing without a yes.
- **A changed setup step runs without a question only for official
  modules.** Run from a script with no terminal, a manual sync used to run
  any module's changed hook. It now does so only for workbench's own modules.
- **A new shell mentions waiting updates, at most once a day.** For modules
  that don't update themselves. It reads what the last update recorded and
  uses no network.

## [2.43.0] - 2026-12-21

### Security

- **An official release is adopted only once GitHub reports it as
  immutable.** `wb` used to resolve the highest release tag whether or not
  a release was ever published for it. For workbench's own modules, and for
  core at install time, a new `latest` release now needs a published,
  immutable release, which locks its tag to one commit. Until GitHub
  confirms that, the module stays on the version it has, and `wb status`
  says why. A version you pin by name still installs, with a warning.
  Nothing changes on a host until it is about to adopt a new release.
- **Only the release App creates `v*` tags.** Tag rulesets on every
  workbench repository, applied by
  `.github/scripts/ecosystem/apply-release-tag-rulesets.sh`.
- **A release job can be re-run after a failure,** and fails if the
  release isn't immutable.

### Fixed

- **A module's release after a recalled one is numbered correctly.**
  Recalling a release deletes its tag, but GitHub never accepts that name
  again, so the module's next release was numbered the same and couldn't be
  published. It now counts on from the newest version in `CHANGELOG.md` as
  well as the newest tag.
- **`wb status` no longer contradicts itself for a moved tag.** It said a
  module was on `v1.0.0` and, on the next line, that `v1.0.0` wasn't
  installed. The second line now says "the changed v1.0.0".
- **A refused `wb add git` names the official command.** Someone who removed
  a look-alike `git` module and ran `wb add git` was told only to pick
  another name or use `--fork`.

## [2.42.0] - 2026-12-21

### Added

- **`wb add <name> <url> --fork` registers a fork under an official name.**
  Contributors testing a fork of an official module need the official name;
  module CI passes the flag, so a fork's pull request is still tested
  against the fork.

### Security

- **A moved release tag is refused.** A module on `latest` or pinned with
  `--tag` used to adopt new code silently when its tag was moved upstream.
  The module now stays on the commit it has, `wb status` says it is held
  and why, and `wb track <name> --commit <sha>` accepts the change.
- **Official module names belong to their official repositories.**
  `wb add git <another url>` is now refused, where it used to register
  silently. Repository urls are compared in one canonical form, so `https`,
  `ssh` and `git@` forms of the same repository are equal and look-alike
  hosts are not. Modules already registered under an official name from
  another repository keep working.

## [2.41.1] - 2026-12-21

### Changed

- **`wb tools list --status` says it can take a few seconds.** The table
  appears once every tool's check has run, so the command now prints a
  note first instead of looking stuck.

## [2.41.0] - 2026-12-20

### Changed

- **`wb tools list` is now a table sized to its content: module, tool,
  and with `--status`, whether it's installed.** The `install-<name>`
  column is gone, because the tool name is what you type; `wb tools
  install install-<name>` still works. A long name no longer pushes its
  status out of line. On a narrow terminal each tool prints as a block
  titled `<module>/<tool>`; piped output is always the table. With
  `--status`, the table appears once every check has run, not row by row.

## [2.40.2] - 2026-12-20

### Changed

- **A pull request that changes only documentation skips the macOS
  tests, in this repo and in every module.** The root `*.md` files,
  `docs/`, `LICENSE`, the issue and PR templates and `assets/images/`
  count as documentation; any other path, including a `.md` file
  elsewhere, runs every platform. The Linux jobs still run, because some
  suites check documentation against code. Module CI also gains a
  `platforms` input, so a module's release workflow can skip macOS on the
  run on `main`, as this repo already does. Module release PRs change only
  `CHANGELOG.md`, so they run Linux only.

## [2.40.1] - 2026-12-17

### Fixed

- **Module CI's clean-shell check no longer fails on core's own reminder.**
  A module with preference layers (Core API 1.18) leaves its files waiting
  on you until you answer, and a new shell says so. The check read that
  reminder as the module writing to stderr. It now ignores it, and still
  fails on anything else.

## [2.40.0] - 2026-12-17

### Added

- **Workbench asks before adding taste defaults where you have no config
  (Core API 1.18).** A module can mark a layer `preference: true` and list
  what it changes in `summary:`. With no file of your own for that tool,
  the install question now shows the summary and asks, instead of creating
  the file: Enter keeps the tool's own defaults, and `--use-files --yes`
  still installs everything without asking. With no terminal to ask in,
  nothing is created and `wb files status` lists the layer as waiting;
  `wb files resolve <module> <layer> use|keep` decides. A file workbench
  created without asking on an earlier version is listed once as "defaults
  added without asking"; `use` keeps it, `keep` removes the block and the
  file. `wb module info` lists what a module's preference layers change.
  Module CI gains `check-preference-docs.sh`, which keeps a module's docs in
  step with its summaries. Baseline layers (git and ssh) are unchanged.

## [2.39.1] - 2026-12-16

### Fixed

- **A setting in `settings.sh` now reaches `wb tools` without `export`.**
  Uncommenting `# WORKBENCH_ALLOW_AUR=true`, as the file offers it, did
  nothing: installers run in a separate process, so AUR installs were still
  refused. `wb` now reads the `WORKBENCH_` settings in `settings.sh` and in
  your modules' overrides files itself, which also fixes
  `WORKBENCH_BITWARDEN_SOURCE` and `WORKBENCH_DEBUG` for `wb` commands.
  Lines you already uncommented work as they are. A value in your
  environment still wins, and the background sync timer doesn't read these
  files.

## [2.39.0] - 2026-12-16

### Added

- **A numbered picker for modules, `workbench_pick` (Core API 1.17).** It
  lists rows on the terminal and prints the one you choose: type a number,
  or part of a row to narrow the list, or `q` to give up.

## [2.38.4] - 2026-12-16

### Fixed

- **Listing a bundle's modules could print an error on a busy machine.**
  `wb install --bundle` and bundle completion split the member list in a
  process that was still finishing while names were being printed. On macOS
  CI that once ended in "printf: write error: Interrupted system call". The
  list is now split in full before anything is printed. Output is unchanged.

## [2.38.3] - 2026-12-16

### Fixed

- **`wb` could misjudge a list lookup when its output was large.** Seven
  places in `wb` and its libraries passed a list to `grep -q` through
  `echo` or `printf` and a pipe. `grep -q` stops at the first match, the
  writer can then fail with "Broken pipe", and under `pipefail` a name that
  was in the list read as missing. It depended on timing, so it was rare
  and hard to repeat. The affected lookups are: whether a tool was already
  chosen in one `wb tools` run, whether a snapshot is pinned (when pruning
  old snapshots and when sealing them), whether a snapshot has modified
  files to back up, whether a deployed file is still in the module's
  targets (when settling files a new version dropped), whether a deploy
  entry applies to this OS, and whether GitHub's reply confirms a commit
  pin (`wb track --commit`). Each now gives `grep` the text directly, or
  matches it with `case`. The check that guards against the pattern
  (`tests/check-no-echo-pipe-grep-q.sh`) now covers `bin`, `lib` and
  `bootstrap.sh` too. See `docs/decisions-log.md` D164.

## [2.38.2] - 2026-12-16

### Fixed

- **A module's "add to core" CI check could report a module as broken when
  it was fine.** The check feeds the output of `wb functions`, `wb tools
  list` and `wb services list` to `grep -q` through `echo` and a pipe.
  `grep -q` stops at the first match, the writer can then fail with
  "Broken pipe", and under `pipefail` that read as "not found". It depended
  on timing, so it showed up as a failure that went away on a re-run. The
  check now gives `grep` the text directly, and the guard that already
  covers `tests/` (`tests/check-no-echo-pipe-grep-q.sh`) now covers
  `.github/scripts` too. Modules pick the fix up with the next core release
  tag. See `docs/decisions-log.md` D163.

## [2.38.1] - 2026-12-16

### Changed

- **Test checks no longer fail at random on slow runners.** About 180 checks
  in `tests/` fed command output to `grep -q` through `echo` or `printf`
  and a pipe. `grep -q` stops at the first match, the writer can then fail
  with "Broken pipe", and under `pipefail` that turned a match into a
  failure. On macOS CI, `wb version` reported a registered file as
  missing when it was there, which held back the Release workflow's
  "propose release" job. The checks now hand `grep` the text directly
  (`grep -q ... <<< "${VAR}"`), and a new check,
  `tests/check-no-echo-pipe-grep-q.sh`, fails on the pattern. See
  `docs/decisions-log.md` D159.

### Fixed

- **`wb uninstall` is less exposed to an interrupted write.** Listing the
  modules it leaves behind wrote one name at a time while another command
  was still finishing. On macOS CI that once ended in "printf: write error:
  Interrupted system call". The list is now read in full and written once.
  Output is unchanged.

## [2.38.0] - 2026-12-15

### Added

- **`workbench_table`, a helper for printing tables.** It takes
  TAB-separated rows on stdin, header first, and sizes each column to its
  longest value. When the table is wider than the terminal, each row prints
  as a short block instead, so long values such as email addresses no
  longer push the columns out of line. Piped or redirected output is always
  the table, one row per line. Modules that call it declare
  `core_api: ">=1.16 <2.0"` and fall back to `column -t`. See
  `docs/decisions-log.md` D158 and "Printing a table" in the module
  authoring guide.

## [2.37.7] - 2026-12-15

### Fixed

- **Loop variables are declared once, before the loop.** Five functions
  declared a `local` inside a loop body. Bash accepts that silently, but zsh
  prints `name=value` for it on every pass after the first, which corrupts
  any output that gets captured. The declarations now sit above their loops;
  nothing else about those functions changes. A new check,
  `tests/check-no-local-in-loop.sh`, fails on the pattern in core and in
  every module repo. See `docs/decisions-log.md` D157.

### Changed

- **Module structural tests run with zsh available on Linux.** The reusable
  `module-ci.yml` `structural-tests` job installs zsh on Ubuntu runners, so
  a module's own `tests/check-*.sh` can exercise its sourced code under zsh
  as well as bash (macOS runners already have it).

## [2.37.6] - 2026-12-15

### Fixed

- **`wb functions` uses the full terminal width.** On Linux the lists were
  laid out for 80 columns whatever the terminal width, so a full-screen
  terminal showed 2 columns where 5 or 6 fit. The built-in pager also
  measured tab-padded lines too wide, so on a wide terminal its pages came
  out about half full; they now fill the screen. A `COLUMNS` you set
  yourself (`COLUMNS=100 wb functions`) is honoured. Piped or redirected
  output is unchanged. See `docs/decisions-log.md` D155.

## [2.37.5] - 2026-12-11

### Fixed

- **`wb update` brings everything up to date in one run.** Modules whose
  names sort before `core` (`ai`, `cloud`, `containers`) were updated on
  the old core, and one that needed the new Core API was held until the
  next `wb update`. Core now always goes first, and the new release also
  picks up any module still held. `wb update core && wb update` is no
  longer needed. See `docs/decisions-log.md` D154.

### Changed

- **Decisions log: Gitea's `gt` and Forgejo's `fj` as CLI-context CLIs in
  workbench-git** (D153). Records the descriptor block, the `fj` shim for
  its fixed login store, and why `fj`'s release binary is installed only
  after a confirmation (it publishes no checksums). Shipped in
  workbench-git v1.3.0.

## [2.37.4] - 2026-12-10

### Fixed

- **Opening a shell no longer makes the distro offer to install tools that
  aren't installed.** On Fedora, a module that ran a missing tool while the
  shell started (for example `uv --version`) reached PackageKit's
  command-not-found handler, which asks on the terminal whether to install
  the package, again at every shell start. The loader now quietens that
  handler while module code is sourced and puts yours, or the distro's,
  back afterwards, so a typo at the prompt still gets the distro's offer.
  Modules should still check with `command -v` first, and module CI now
  fails when one doesn't (D151).

### Changed

- **Module CI and the ecosystem check fail when module code runs a tool
  that isn't installed.** Every shell start, in bash and zsh, and every
  getter, is checked against a log of missing commands, which stderr
  checks can't see because the offending call usually discards its own
  stderr. The module-authoring guide has a new "Never run a tool that may
  be missing" section.

## [2.37.3] - 2026-12-10

### Fixed

- **No startup-file warning for a distribution's unchanged default.** On a
  fresh Fedora host, `wb install` warned you to review a backup of
  `~/.bashrc` that held only Fedora's own default. A backup that is
  byte-for-byte the copy in `/etc/skel` is now kept but not flagged, and
  `wb apply` (including the one that runs after a core update) clears the
  warning on hosts that already have one. Anything that differs, or a host
  with no `/etc/skel` copy, warns as before (D152).

### Added

- **A "Modules and bundles" page in the user guide.** It lists the four
  bundles and what each contains, and every module with what it adds. The
  getting-started page links to it instead of to the README, so readers on
  shelltools.pro stay on the site. The README keeps a short pointer to the
  page.

### Changed

- **The ecosystem check no longer allows any tool to be `unresponsive`.**
  `bitwarden` was the only exception, and `workbench-security` now ships
  `installed-bitwarden` (D148). D147 records the `workbench-devtools` fix
  that puts nvm's default Node on `PATH` before nvm loads.

## [2.37.2] - 2026-12-05

### Added

- **Dependabot's core-workflow PR can merge itself.** New reusable
  `module-dependabot-automerge.yml` enables squash auto-merge on a module
  repo's grouped `workbench-core` Dependabot PR for patch and minor core
  releases, once required status checks pass. Module repos opt in with a
  thin `dependabot-automerge.yml` caller. See `docs/decisions-log.md` D145.

### Changed

- **The decisions log records how `open-workspace` lists and picks an editor.**
  The change itself is in `workbench-devtools`: a bare `open-workspace` always
  shows the list, every open says what it opened, and
  `WORKBENCH_WORKSPACE_EDITOR` chooses the editor. Nothing in `workbench-core`
  changed.

## [2.37.1] - 2026-12-05

### Fixed

- **Tab completion of names with spaces works in bash, and after them in zsh.**
  Completing a module command's argument that has a space in it, such as the
  Context `Acme Corp` in `open-workspace`, inserted `Acme Corp` as two words
  in bash, and a word typed as `Acme\ Corp` or `"Acme C` reached the module
  unmatched, in bash and zsh, so the next word was never narrowed to it. Bash
  now inserts `Acme\ Corp` (or `Acme Corp` inside quotes), and both shells give
  the module the words as the command would receive them. A candidate
  containing an apostrophe no longer empties the whole list in bash.

### Changed

- **The module authoring guide's example of a hand-written availability check
  now points at `open-workspace` in `workbench-devtools`.** The function moved
  there from `workbench-shell`. Nothing in `workbench-core` changed.

## [2.37.0] - 2026-12-03

### Added

- **`wb settings` finds and opens your settings.** It lists
  `~/.config/workbench/local/settings.sh` and the override files your modules
  deployed for you to change, numbered, and asks which to edit. `wb settings edit`
  opens `settings.sh` (creating it if it's missing), and `wb settings edit <module>`
  opens that module's overrides file. Each is checked for syntax errors after you
  save. `wb settings path` prints a file's path for scripts.

## [2.36.0] - 2026-11-30

### Added

- **`wb version` and `wb status` show your Core API level.** Modules state
  which Core API levels they work with, but until now the only place you saw
  yours was the error that held a module back. `wb version` prints a
  `Core API:` line and `wb status` starts with one. If the version file
  records a different level, a second line says so and that the next
  `wb update` or `wb apply` rewrites it; both commands still only read.

### Fixed

- **`wb status` judges a pinned module against the Core API level the
  running release provides,** not the number last written to the version
  file, which can lag behind it.

## [2.35.0] - 2026-11-30

### Added

- **Modules can run background services, Core API 1.15.** A module declares
  a `services:` list in its manifest: a command that runs at login, when a
  file or directory changes, or both. Workbench installs it as a systemd user
  unit on Linux or a launchd agent on macOS, chooses every unit name and path
  itself, and removes only what it wrote. Nothing is installed until you allow
  it, once per module on each machine: `wb add <name> <url> --allow-services`
  or `wb services enable <name>`. What you allow is the definition (name,
  command and triggers), so a new release that only changes the code behind a
  service doesn't ask again, while one that changes what runs or when does,
  the next time you run `wb update` in a terminal. A background update leaves
  the installed units as they are. A host with no user service manager, such
  as a container, gets a one-line note and nothing installed.
- **`wb services`** lists the services your modules declare, with their state
  and triggers; `wb services enable <name>` and `wb services disable <name>`
  allow and remove them. `wb status` shows the same states under each module
  that declares services.

### Changed

- **`wb remove` and `wb uninstall` remove a module's background services,**
  so nothing keeps running for a module you've removed. `wb add` brings them
  back without asking again. `wb uninstall` lists them in its preview and in
  its removal notes, and names any service file that isn't workbench's and
  was left alone. `wb load disable` and `wb sync disable` leave them running.
- **The manifest examples in the manifest spec now pass the validator.** The
  two quick-start examples that registered shell functions deployed to a path
  workbench refuses, so anyone who copied one got a manifest that failed
  validation and was refused at sync. They now use `register:` alone, and a
  new check validates every manifest example in the spec.
- **Core's own CI now runs the manifest validator tests.** They were skipped
  there because the test job had no `yq`.
- **The module authoring guide has a new section, "Integrating a standalone
  tool".** It covers putting a command on `PATH` with a shell function and an
  installer, recording paths that outlive a shell, and shell-start
  integration.

## [2.34.1] - 2026-11-29

### Fixed

- **A module whose manifest has a comment after `core_api` is no longer held
  at every Core API version.** `wb add` and `wb update` read
  `core_api: ">=1.14 <2.0"  # why` as one string, quotes and comment included,
  and reported "unrecognised clause". An inline `# comment` after `version`,
  `branch`, `tag`, `core_api` or `sync.enabled` is now read correctly. This
  held `workbench-distro` on every host; the module has also moved its comment
  onto its own line, which older cores read correctly.
- **After a core update, the rest of the sync runs on the new release.** It
  was meant to, but on an installed host the hand-over to the new release
  never happened, so the remaining modules were checked against the old
  release's Core API, and core's follow-up `wb apply` ran the old code. A
  module needing the new Core API was held until the next sync.
- **`wb add`, `wb track` and `wb revert` check a module against the Core API
  of the running release,** as `wb update` already did, not against a value an
  earlier release left in the version file.
- **The module CI manifest check now fails when `version` or `core_api` reads
  differently in workbench-core and in a YAML parser.** It passed distro's
  commented line, which workbench-core then misread.

## [2.34.0] - 2026-11-27

### Added

- **Homebrew is put on `PATH` before any module loads, Core API 1.14.** If
  Homebrew is installed, workbench finds it, adds its `bin` and `sbin`
  directories to `PATH`, exports `HOMEBREW_PREFIX`, and adds its zsh
  completions to `fpath`. They go at the front on macOS and at the end on
  Linux, so your distribution's packages still win there. A Homebrew
  directory already on `PATH` is never moved. Set `WORKBENCH_BREW_PATH` to
  `front`, `end` or `off` in `~/.config/workbench/local/settings.sh` to
  change it. Modules loaded later see Homebrew's commands, which a
  Homebrew line added to the end of `~/.bashrc` could not promise.
- **`wb uninstall`'s notes say Homebrew stays installed** and give the line
  that keeps it on `PATH`, since workbench was the thing putting it there.

## [2.33.0] - 2026-11-26

### Added

- **`workbench_complete`, Core API 1.13.** Modules get bash and zsh tab
  completion for their commands from one provider function in plain shell;
  zsh shows descriptions. In zsh, registrations survive a `compinit` run
  later in your `.zshrc` or by a plugin manager.
- **`wb module docs <module> <topic>`** shows a module's `docs/<topic>.md`.
  `wb module docs <module>` lists the topics after the README, and both
  are paged like `wb`'s other long output. Topics tab-complete.

### Fixed

- **`wb`'s zsh tab completion no longer disappears** when your `.zshrc`, or
  a plugin manager after the first prompt, runs `compinit` after
  workbench's loader line.

## [2.32.2] - 2026-11-25

### Fixed

- **`wb functions` and `get-functions` no longer print nothing when run from
  zsh.** `wb` runs under bash, but it took the shell name from the zsh that
  started it. With direnv installed, module files then ran direnv's zsh hook in
  bash, and that error ended `wb` before it printed anything. `wb` now always
  detects its own shell. (D130)

## [2.32.1] - 2026-11-25

### Added

- **Port helpers in the Core API (Core API 1.12).** `workbench_port_in_use
  <port>` and `workbench_port_pick <base> <label> [<taken>...]` let any module
  find a free TCP port without depending on another module. They are the port
  search `workbench-cloud` wrote for the AWS Emulator, moved here with a
  caller label, a list of ports to skip, and a check on the base port. A module
  that calls either declares `core_api: ">=1.12 <2.0"`. (D129)

### Changed

- Publish module-consumed CI changes since v2.32.0 (.github/actions, module-*.yml, .github/scripts/module-ci) so module CI picks them up (D80, D95).

## [2.32.0] - 2026-11-24

### Added

- **`workbench-distro` joins the catalog.** `wb add distro` gives you distro
  updates (`distro-update`, `dnf-update`, `apt-update`, `pacman-update`,
  `zypper-update`), release upgrades for Fedora, Debian, Ubuntu, Pop!_OS and
  openSUSE Leap, and `wb tools install dnf-tuning`. It is part of the
  `workstation`, `server` and `full` bundles, which restores the update
  commands the old `dotfiles` profiles had. (D127)

## [2.31.0] - 2026-11-24

### Added

- **Distro-tier files can target one distribution by its exact
  `/etc/os-release` `ID`.** Core now exports `WORKBENCH_DISTRO_ID` (`fedora`,
  `ubuntu`, `pop`, `opensuse-leap`, …, or `unknown`; Core API 1.11), and a
  `distro`-tier file loads when its name matches either the family
  (`WORKBENCH_DISTRO`) or that ID, never `ID_LIKE`. A module can now ship
  `fedora.sh` next to `rhel.sh`; list the family file first so the specific
  one wins. A shell started before this release picks up the new variable
  the next time `wb` runs. (D126)

## [2.30.1] - 2026-11-22

### Fixed

- **A reload no longer replaces an alias you redefined after workbench set
  it.** `wb reload`, and the reload that follows a `wb` command, used to
  put workbench's alias back over one you had replaced (a line of your own
  below workbench's in your startup file, or one typed at the prompt). Now
  workbench remembers the value it set, refreshes the alias only while it
  still is that value, and otherwise keeps yours, reports it once and lists
  it in `wb status`. A module update's new value still takes effect on
  reload; an alias you removed with `unalias` is defined again. Each alias
  already defined costs one subshell to check, so a reload takes roughly
  1.5 ms longer per alias (about 115 ms for the 76 `workbench-iac` aliases);
  a fresh shell start is unchanged. (D125)

## [2.30.0] - 2026-11-22

### Added

- **Workbench never replaces an alias or function you already have, and
  tells you once.** A module now defines an alias with
  `workbench_alias_define <name> <module> <value>` (Core API 1.10), which
  sets it only when the name is free: nothing uses it, workbench set it
  earlier in this shell, or your alias is identical. A function or a
  different alias of that name is kept and workbench's isn't defined. The
  first interactive shell after a clash prints one warning naming each
  name, whether yours is an alias or a function, and what workbench would
  have set; later shells say nothing about it. `wb status` lists the
  current clashes. Modules that define aliases declare
  `core_api: ">=1.10 <2.0"` once they use it. There is no setting yet
  that makes workbench's alias win. (D124)

### Fixed

- **`bashsource` no longer fails with `syntax error near unexpected token
  '('` on a host that defines a function workbench also had an alias for.**
  Bash reads an alias before it parses the line, so with workbench's
  `alias gd="git diff"` in place, re-reading a host file that defines
  `gd() {` failed, and in every new shell the alias had silently replaced
  the host's own `gd`. Workbench now leaves the host's function alone. A
  shell that started before the update still holds the old aliases: open a
  new terminal, or run `unalias <name>` first. (D124)
- `wb functions` and each module's `get-<name>-functions` no longer list a
  name workbench left alone because you already had it. (D124)

## [2.29.0] - 2026-11-21

### Added

- **Install helpers can refuse a Node.js that is too old before installing
  it.** `_ensure_npm` takes an optional minimum Node.js major version
  (Core API 1.9). When npm is missing and there is no `nvm`, it used to
  install the distro's `nodejs` with `sudo` whatever its version, and the
  caller's own version check failed afterwards. With a minimum, it asks the
  package manager what it would install first, and does nothing, with no
  `sudo`, if that is too old or can't be read. Modules that use it declare
  `core_api: ">=1.9 <2.0"`. (D123)

## [2.28.0] - 2026-11-20

### Added

- **Tab completion for flags and for `wb module reset` targets.** Type a
  dash and press Tab after any command (`wb add --pr<Tab>` gives
  `--private`), and each command offers the flags it accepts. After
  `wb module reset <module>` or `wb files use <module>`, Tab offers that
  module's own files, read from its current release, plus `all`. A flag
  that is accepted but does nothing, such as `wb install --skip-ansible`,
  is not offered. The flag lists come from the commands themselves, so a
  new flag completes without a second list to update. (D122)

### Changed

- **`~/.local/bin` goes at the end of `PATH`, not the front.** When
  workbench has to add it (it isn't there yet), it now goes after the
  system directories, so a program dropped into it can't shadow a system
  command such as `ls` or `sudo`. A `~/.local/bin` that is already on
  `PATH` is left where it is, so a distro that puts it first keeps doing
  so. A tool you install with `wb tools install` into `~/.local/bin` is
  now found only if no system package provides the same command; to
  prefer the one in `~/.local/bin`, put it first in your own startup
  file. `wb uninstall`'s notes suggest the same end-of-`PATH` line.
  (D121)
- **Downloaded module copies are read-only.** Each snapshot under
  `~/.local/share/workbench/modules/<name>/snapshots/` is made read-only
  once it is written, so an editor, a tool or a hook can't change what
  workbench deploys by accident. Files that a `link` or `link_tree`
  deploy points at stay writable, so editing through a link and having
  the change held still works. Copies workbench makes into your home
  directory are not affected and stay editable. To delete the data
  directory by hand, run `chmod -R u+w` on it first; `wb uninstall` does
  this itself. A `post_deploy` hook runs in its module's `current`
  directory, which is now read-only. (D120)

### Fixed

- **The dangerous-pattern scan missed common spellings.** It now catches
  `proxycommand` and other ssh_config and gitconfig keys in any letter
  case, `curl -k` and `--insecure` anywhere on the line (not just as the
  first flag), `wget --no-check-certificate`, and a script piped into a
  shell through `sudo` with flags such as `sudo -E bash`. It also scans
  files that aren't named `*.sh`: `*.bash`, `*.zsh`, CI workflow files,
  `*.conf`, and anything starting with a shell shebang. Module CI picks
  this up from core's next release. (D118)
- **Module releases no longer run core's scripts next to a write token.**
  The release job for a module repo runs scripts from core's latest
  release. It used to mint the release App's write token first and leave
  it in the checkout's git config while they ran. Now the checkouts keep
  no credentials, the scripts run before any token exists, a check fails
  the release unless `CHANGELOG.md` is the only file changed, and the
  token is minted last and used only for API calls that commit that one
  file and open the release PR. Signing the release remains a separate,
  deferred decision. (D119)

## [2.27.0] - 2026-11-19

### Changed

- **The installer asks before installing missing tools.** Both the
  bootstrap script and `wb install` now list each missing tool, the
  package that provides it and the exact command they would run, then
  ask `Install them now? [y/N]`. Answer no and the install stops with
  nothing changed. Before, the bootstrap script stopped on a missing
  `awk` while `wb install` installed a missing `git` without asking.
  Unattended installs (cloud-init, CI) that relied on that silent install
  now need `--yes`, which works in the bootstrap script too. On Fedora
  and RHEL, a missing `git` now installs `git-core`, without the Perl
  packages the full `git` package pulls in. (D117)

### Fixed

- **Package names for missing tools.** `tr` installs `coreutils`, `awk`
  installs `mawk` on Debian/Ubuntu (apt won't pick one by itself), and
  Arch and Homebrew get `openssh` for `ssh-keyscan`/`ssh-keygen`. As root
  without `sudo` (a bare container), packages are now installed directly.
  (D117)

## [2.26.3] - 2026-11-16

### Changed

- **A user guide, separate from the design docs.** Installing and using
  workbench is now covered in `docs/guide/`, with a new command
  reference (`docs/guide/commands.md`) listing every `wb` command with
  examples. Getting started is shorter, and config files and managing
  modules have their own pages. The module authoring guide moved to
  `docs/guide/module-authoring.md`. (D116)

## [2.26.2] - 2026-11-14

### Fixed

- **`wb update core`, `wb track` and `wb revert` name the right rc file when
  core's code changes.** Run from a terminal without the `wb` shell function
  (a developer checkout, `command wb`), the convergence step that follows ran
  as a child process and named `~/.bashrc` even for zsh. It now names the
  shell you ran the command from. Plain `wb update` was not affected. (D114)

## [2.26.1] - 2026-11-14

### Changed

- **`wb install` only asks you to load workbench when you have to.** Run
  from a shell that already has workbench loaded, it ends with `done.`,
  and the shell reloads as before. After a first install through
  bootstrap, it names the rc file of the shell you ran it from
  (`source ~/.zshrc` for zsh), not always `~/.bashrc`. Without a terminal
  it prints only `done.` (D113)
- **The README quick start installs a bundle.** It leads with
  `--bundle workstation`, keeps core-only as the second option, and says
  how to add a bundle to an existing install. (D113)

## [2.26.0] - 2026-11-13

### Added

- **`wb functions <filter>` finds one function without paging through the
  whole listing.** Any argument that doesn't start with `--` is a filter
  term. A term that is exactly a module's name (as `wb status` shows it)
  lists everything that module provides; any other term lists the functions,
  aliases and getters whose name contains it (case-sensitive). Several terms
  add up, a section with nothing left in it is left out, and a filter that
  matches nothing prints `No functions, aliases or getters match: <terms>`
  to stderr and exits 1, like `grep`. `--all`, `--no-aliases` and
  `--compact` work with a filter, and terms and flags can come in any order.
  `get-functions <filter>` forwards the same way. Without a filter the
  output is unchanged (D112).

## [2.25.0] - 2026-11-13

### Changed

- **`wb functions` now uses a built-in pager, and its output stays on
  screen after the command finishes.** The old default was `less`, which on a
  host with `workbench-shell` ran on the alternate screen: the listing
  vanished when you pressed `q`, and `less` opened even for short output.
  The built-in pager prints a screenful at a time (space/PgDn page,
  enter/`j`/down-arrow line, `a` rest, `q` stop), never leaves the normal
  screen, and prints with no prompt when the output fits. The mouse wheel
  scrolls everything it printed (D111).
- **Behaviour change: `PAGER` is no longer used by `wb`.** It is the
  system-wide viewer for man pages and `git`, and `workbench-shell` sets it
  to `less`, so it said nothing about how you want `wb`'s output handled. Set
  `WORKBENCH_PAGER` to use an external pager, for example
  `WORKBENCH_PAGER="less -FRX"`. `WORKBENCH_PAGER=none` (or `cat`, or empty)
  still turns paging off (D111).
- **The diff shown by "show differences" when installing over existing files
  now stays on screen while you answer the keep/use question.** The
  install question's `[d]` view and the per-file `[d] diff` under `[c]` use
  the same built-in pager, so the diff is no longer wiped when you quit it
  (D111).

## [2.24.1] - 2026-11-12

### Fixed

- **A reload no longer wipes the prompt hooks you already had.** Reloading
  (`source ~/.bashrc`, or the automatic reload after a `wb` command)
  cleared `PROMPT_COMMAND` outright, which removed hooks workbench never
  added: a prompt tool's, a terminal-title update, a directory jumper's.
  Each load now records the hook entries it added and the next one removes
  only those. Your own entries stay in place and in order, duplicates and
  empty ones included, for a plain or an array `PROMPT_COMMAND`. zsh gets the
  same treatment for `precmd_functions` and `preexec_functions` (D110).
- **An alias or wrapper on `cd`, `ls` and similar no longer changes what
  workbench's own code does.** An alias is baked into a function body when
  the function is defined, so a `cd` wrapper made the loader resolve its own
  directory as `/loader.sh`. Sourced code now uses `builtin cd` and
  `command` for `find`, `cat`, `cp`, `mv` and `diff`. A new guard,
  `tests/check-no-bare-cd.sh`, keeps it that way (D110).
- **The rc-file migration warning can be acknowledged.** For an rc file that
  is meant to stay as it is, the warning now prints a
  `touch '<backup>.acknowledged'` line under each backup. Running it silences
  that backup and keeps it on disk. A new backup warns again (D110).

### Added

- **`docs/existing-setups.md`: using workbench alongside a shell setup that
  was there first.** What workbench leaves alone, what it still does on
  purpose, how to diff your shell before and after, and the opt-outs (D110).

## [2.24.0] - 2026-11-03

### Added

- **`wb load enable|disable <name>` turns a module's shell code on or
  off.** New shells stop sourcing its functions, aliases, prompt setup,
  completions and environment. Updates, config files and `wb tools` carry
  on, so this answers "is its shell code the problem?" without changing
  anything else. `wb status` has a LOAD column, and `core` can't be turned
  off (D108).
- **`wb revert <name> [<version>] [--list]` goes back to a version still on
  this machine,** with no network, and pins it there. Repeating it keeps
  going back. Files the newer version added are taken out unless you've
  changed them. `wb track <name> --latest` returns to following releases.
  Going back with core is refused when the older core couldn't serve an
  installed module or read this host's state (D108).
- **`wb uninstall [--dry-run]` removes workbench itself:** the `wb`
  command, the loader lines in your shell rc files, the sync timer and
  core's own files. Modules and their config stay in place. Before
  anything changes it writes notes from what's really on the machine,
  linked from `~/workbench-removal-notes.md`. They say what was left
  behind on purpose and why (each module's config, backups, your
  settings, SSH config, installed software), the commands to remove each
  one, and how to come back. Reinstalling removes the notes (D108).

### Changed

- **`wb sync disable <name>` stops updates and nothing else.** Previously
  it also dropped the module's functions from new shells and its tools
  from `wb tools`. `wb load disable` now does that job. `wb update` with no
  name says which modules it skipped, and `wb status` warns when a module
  on a held version needs a Core API this host doesn't have (D108).
- **`wb add` brings back a module you removed instead of treating it as
  new.** Its URL, pin, sync, load and hook settings are kept. It shows the
  version you were on and the latest release, and asks which you want;
  `--latest` and `--keep-version` answer in advance. After `wb remove
  --restore`, it asks before putting the config back, defaulting to no
  (D108).
- **`wb remove core` now refuses** and points to `wb uninstall`. It used to
  succeed and leave a broken host (D108).

### Fixed

- **A failed `wb track` no longer records the new mode.** The module stayed
  on its old version, and a retry stopped at "already tracking". `--branch`
  now turns sync on, as its help says (D108).

## [2.23.1] - 2026-10-30

### Fixed

- **`~/.zshrc` and `~/.zshenv` get the loader stub when zsh is your login
  shell.** `wb install` only wrote them when `wb` ran under zsh or
  `~/.zshrc` already existed, so a bash user who switched to zsh (`wb tools
  install zsh-default-shell`, or `chsh` by hand) got zsh's new-user wizard
  and no workbench in their first zsh. The login shell is read from the
  system (`getent passwd` on Linux, `dscl` on macOS), not `${SHELL}`, which
  keeps its old value until the next login. `wb tools install` and
  `upgrade` now check the stubs again afterwards, and `wb apply` (including
  the automatic one after a core update) writes them on hosts already left
  without a `~/.zshrc` (D107).

## [2.23.0] - 2026-10-30

### Changed

- **Bug report template asks for OS family and environment separately.**
  The single "Platform" dropdown is replaced by an "Operating system"
  dropdown (Fedora/RHEL, Debian/Ubuntu, Arch, SUSE, other Linux, macOS),
  an optional distribution and version field, and an "Environment"
  dropdown (directly on the OS, container, or WSL2), so a report says
  which distro it ran on and whether that was WSL2 or a container.

## [2.22.0] - 2026-10-27

### Security

- **Downloads stay on https, redirects included.** Every `curl` that
  resolves or fetches core and modules (`bootstrap.sh`, the sync engine's
  GitHub API calls and tarball fetch) now refuses a redirect to anything
  but https (security status N14).
- **A commit sha from the GitHub API is checked before use.** The sha
  becomes part of a download URL and of a snapshot directory name;
  anything other than 40 lowercase hex characters is refused, in
  `bootstrap.sh` and the sync engine (N14).
- **`_wb_fetch_verified` replaces its destination atomically.** The
  verified file is staged beside the destination and renamed into place,
  so an interrupted copy across filesystems (a tmpfs `/tmp`) can no
  longer leave a partial binary behind (N13).
- **Changes to the module release and PR-check scripts now release core.**
  Modules run `.github/scripts/module-release/` and
  `.github/scripts/module-pr-check/` from core's latest release, so a
  change there now triggers a core patch release, as module CI changes
  already did (N10).

### Changed

- **`wb remove` says what stays active.** Without `--restore`, a removed
  module's blocks in your own config files (`~/.gitconfig`, `ssh_config`,
  …) stay in place and keep working; the message now says so, and that
  `--restore` takes them out.
- **`WORKBENCH_ALLOW_AUR`.** New hosts' `settings.sh` lists the switch
  that lets module installers use the Arch User Repository; it is off by
  default (`docs/decisions-log.md` D100). `docs/module-authoring.md`
  states the rule installers follow.
- **`SECURITY.md`** corrects which modules use deploy keys (private repos
  only) and adds that releases are unsigned and how hook consent works
  without a terminal.
- **Module CI's clean-shell check is stricter.** It writes the zsh rc
  stubs a zsh user gets (`.zshrc` and `.zshenv`), fails a shell start that
  leaves `WORKBENCH_LOADER_PATH` garbled, requires every getter to list at
  least one of the module's own names (a getter printing only `(none)`
  used to pass), and fails when a getter lists a name under "module gave
  no reason" (`docs/decisions-log.md` D98, D101). Declaring what a gated
  name needs is now required (`docs/module-authoring.md`).

### Added

- **`WORKBENCH_GITHUB_TOKEN`.** Set it to any GitHub token to
  authenticate bootstrap's and the sync engine's release lookups, for
  hosts behind a shared IP that run out of GitHub's 60 unauthenticated
  API requests an hour. It is sent only to `api.github.com`, passed to
  `curl` on stdin rather than its command line, and never written to a
  file (`docs/decisions-log.md` D99).

## [2.21.2] - 2026-10-26

### Security

- **A module can't deploy onto a protected directory itself.** The deploy
  denylist refused `~/.ssh/<file>` but not a bare `~/.ssh` (or `~/.gnupg`,
  `~/.local/bin`, `~/.config/systemd/user`, `~/.config/workbench`, …), so
  a manifest could write into, or with `force: true` replace, one of
  those directories. A denylisted directory is now refused with or
  without its trailing slash, and `~/.bashrc.d/` and `~/.bash_aliases`
  join the list. No published module deploys there. See
  `docs/decisions-log.md` D97.

### Fixed

- **zsh loads workbench once per start.** An interactive zsh read the
  loader stub from both `~/.zshenv` and `~/.zshrc` and ran the loader
  twice; with workbench-shell installed, the second pass printed `file
  name too long` on every start and garbled every path workbench computes.
  The `~/.zshenv` stub now loads workbench only for non-interactive zsh
  (`zsh -c`, ssh commands, scripts), and `wb apply` rewrites an existing
  stub in place — your next `wb apply`, or the automatic one after this
  update, fixes an existing install. A `chpwd` hook or `CDPATH` of your
  own can no longer break those paths either. See
  `docs/decisions-log.md` D96.

## [2.21.1] - 2026-10-25

### Fixed

- **Module CI's clean-shell check works with every module's workflow pin.**
  It installs zsh itself on Linux runners that don't have it (modules pin
  older `module-ci.yml` versions without the install step), and its bare
  `PATH` includes `locale`, which macOS's `/etc/zshrc` runs. Changes to
  `.github/scripts/module-ci/` now trigger a core release on their own, so
  fixes like this one reach module CI. See `docs/decisions-log.md` D95.

## [2.21.0] - 2026-10-25

### Added

- **`full` bundle.** `wb install --bundle full` registers every module in
  the catalog. `workstation`, `server` and `minimal` are unchanged. See
  `docs/decisions-log.md` D88.
- **Core generates module getters (Core API 1.8).** A module can declare a
  getter in `register.getters[]` without defining it; core defines it, and
  it lists the module's functions and aliases in bash and zsh alike, under
  whatever name the module was registered with. Hand-written getters keep
  working and always win. See `docs/decisions-log.md` D89.
- `_wb_gh_release_asset_url`, an installer helper that picks a release
  asset URL from a GitHub releases-API response, replacing four identical
  private copies in modules (Core API 1.8, D90).
- Function listings now include functions written as `function name {`.

### Changed

- **Module CI checks that a shell starts clean.** With only core and the
  module registered, interactive bash and zsh must start with nothing on
  stderr (with and without the module's tools installed), every declared
  getter must list something in both shells, and no `register.shell` file
  may call an `install-*` function — say `wb tools install <name>`
  instead. See `docs/module-authoring.md` and `docs/decisions-log.md` D94.

### Removed

- **Ansible.** `wb install`/`wb apply` no longer have an Ansible step or
  print anything about it; everything it still did is done in shell (XDG
  directories, the version file, module registration via bundles,
  scheduled sync). The `ansible/` directory is gone. `--skip-ansible` is
  still accepted and does nothing. To keep your own module set across
  machines, define a bundle in `~/.config/workbench/catalog/bundles.list`
  (see `docs/getting-started.md`). See `docs/decisions-log.md` D92.

### Fixed

- `wb install --bundle <unknown>` now exits 2, lists the known bundles and
  changes nothing. Previously it registered nothing and reported success.
- `wb install --bundle` now ends with an error, exit 1, naming any bundle
  module that failed to register, instead of reporting success.
- **zsh now loads module content.** The loader's tier loop relied on word
  splitting that zsh doesn't do, so an interactive zsh loaded no module
  functions at all. Every interactive zsh start also printed a "no matches
  found" error for the pending-files check; it no longer does (D89).
- **A module release that needs a newer workbench-core no longer leaves the
  module empty.** The Core API check now runs before the new release is
  switched in: the module stays on the release it is on, `wb status` shows
  `held: needs Core API <range> — run 'wb update core'`, and the release is
  adopted once core supports it. Previously the module lost all its shell
  functions and later syncs reported it up to date. See
  `docs/decisions-log.md` D91.
- **One installer can no longer end a `wb tools install all` or `wb tools
  upgrade all` run.** Each installer and each `installed-*` check now runs
  in its own subshell without `wb`'s strict-mode options, so an unset
  variable or an installer's own `exit` stops only that tool. An installer
  that reads input no longer swallows the rest of the tool list. Failed
  tools are named at the end of the run. See `docs/decisions-log.md` D93.

## [2.20.2] - 2026-10-24

### Fixed

- `wb tools install` / `wb tools upgrade` now load core's installer helpers
  (`lib/core/installers-common.sh`) before running a module's `install-*`
  function. Previously they ran in a process that never loaded them, so any
  installer using `_wb_gh_asset_digest`, `_wb_fetch_verified`,
  `_download_file_robust` and friends failed with `command not found` —
  seen as `install-yq` reporting "GitHub publishes no SHA-256" on
  Pop!_OS. See `docs/decisions-log.md` D87.

## [2.20.1] - 2026-10-23

### Fixed

- **No more "time stamp … in the future" lines from tar during `wb
  update` or bootstrap.** GitHub's tarballs stamp every file with the
  commit time, and GNU tar printed a warning per file whenever the host's
  clock was behind it — for a freshly cut release, a few seconds of clock
  difference was enough. Tarballs now extract with `tar -m`: files get the
  fetch time, so snapshot pruning keeps the most recently fetched
  snapshots (as `git`-fetched snapshots already did).

## [2.20.0] - 2026-10-22

### Added

- **Listings show what you could have, and how to get it** (D86). A
  getter or `wb functions` used to end with "N more hidden", naming a
  missing command only in some cases. It now prints a block under the
  available list, grouped by what the names need, with
  `install: wb tools install <tool>` when an installer for that tool is
  registered:

  ```
  [INFO] Git functions — available once tooling is installed:
    yq v4 (mikefarah/yq) — install: wb tools install yq
      git-add-project  git-list-projects  ...
  ```

  Names whose module gave no reason are listed too, under "module gave no
  reason", and so are predicates that hit the availability timeout.
  Nothing about what gets defined or callable changed. The aliases list
  gets the same split.
- **`wb functions --compact`** folds each of those blocks into one line
  (`7 functions need tooling you don't have: yq (7), gh (2) — run 'wb
  functions' for details`). The `WORKBENCH_SHOW_FUNCTIONS` startup banner
  uses it; module getters never do.
- **Core API 1.7:** `_wb_availability_needs [--install <tool>] <text>
  <name>...` records what a name needs for any kind of predicate, and
  `_wb_alias_availability` takes optional `--needs`/`--install` flags
  (the flagless form is unchanged). `_wb_declare_availability` records its
  command as the need and the installer name automatically.

### Changed

- A getter now clears the availability-timeout log at the start of each
  call, as `wb functions` already did, so a predicate that timed out once
  in a shell is not reported as timed out on later calls.

## [2.19.1] - 2026-10-21

### Fixed

- **An update that brings in a new core finishes on that core** (D85).
  Before, `wb update` and the scheduled sync kept running the release
  that started them: a module released alongside a new core (for example
  workbench-git 0.3.0 with core 2.19.0) was synced by the old code — its
  layers not applied, its shell content refused on the old Core API
  version — and later syncs saw it as up to date. Now core syncs first
  and, when it changes, the new release syncs the remaining modules and
  runs the follow-up `wb apply`. Every sync also records the running Core
  API version before checking modules against it. On a host already in
  that state, run `wb apply`, then `wb files policy <module> <layer-id>
  default` for each layer `wb files status` shows as `not applied`.
- **`wb files status` columns line up.** Each column is as wide as its
  longest entry, so long paths no longer push the rest of a row out of
  line; the same for the Layers and "Waiting on you" tables.

## [2.19.0] - 2026-10-21

### Added

- **Install asks about your existing config before writing anything**
  (D84). `wb add`, `wb install --bundle` and bootstrap now fetch first,
  then — if a module would touch config you already have — list those
  files and ask once: keep mine (default; layered files get workbench's
  defaults underneath, whole files are left alone), use workbench's
  (backed up and replaced), choose per file (keep, use or skip), show
  differences, or quit with nothing changed. A fresh machine sees no
  question; with no terminal (cloud-init, CI, the scheduled sync) the
  answer is always keep. After a quit, the next `wb update` asks again.
  Enter repeats your last whole-host answer (`INSTALL_DEFAULT` in
  `files.conf`).
- **`--keep-files`** on `wb add` and `wb install --bundle` answers keep
  without asking; `--use-files --yes` is the scripted "give me
  everything" install, through bootstrap too.
- **"Use workbench's" keeps your personal entries**: your `[user]`
  section is carried into the new `~/.gitconfig`; top-level `Include`
  lines and host-specific `Host`/`Match` blocks into the new
  `~/.ssh/config` (`Match exec` and mixed `Host *` patterns are kept and
  flagged for you to check). The whole original is still backed up, and
  `wb files restore` puts it back byte-for-byte.

### Fixed

- Questions are asked through `/dev/tty`, so they work under
  `curl … | bash`, where stdin is the pipe — `wb files` confirmations,
  `wb files resolve`, the `wb update` resolve prompt, and the hook
  approval prompt previously checked stdin and could never ask there.

## [2.18.0] - 2026-10-21

### Added

- **Config layers** (D82). A module can now contribute to a config file
  you already own instead of shipping a whole one: manifest `layers:`
  names a core-owned adapter — `gitconfig`, `ssh_config`, `tmux.conf`,
  `vimrc` — and core adds one marked block to your `~/.gitconfig`,
  `~/.ssh/config`, tmux.conf or vimrc that includes the module's file.
  Your own settings outside the block always win; module updates flow
  through without holds or prompts; removing the block undoes everything.
  Core relocates lines a tool writes inside its block, puts a block back
  in place when something is appended after one that must stay last,
  never re-adds a block you deleted, asks before writing through a
  symlinked file (stow, chezmoi), and validates git and ssh config before
  and after each write, rolling back if it broke a valid file. A D81 copy
  of a module's file at a layer's target becomes a layer automatically.
- **`wb files settle [<module>]`** and **`wb add … --skip-layer <id>`**;
  `wb files status|diff|use|restore|policy|resolve` cover layers by id.
- **Core API 1.6**: `_wb_layers_settle <module>` and
  `_wb_prompt_hook_registered <function>`.
- Module CI's pattern scan flags gitconfig directives that run commands
  (`fsmonitor`, `sshCommand`, `hooksPath`, `!` credential helpers, filter
  `clean`/`smudge`/`process`), and a module's own `tests/check-add-to-core.sh`
  now also gets `MODULE_URL`, `MODULE_BRANCH` and `MODULE_ROOT`.

## [2.17.0] - 2026-10-21

### Added

- **Core now owns the whole lifecycle of every file a module deploys, and
  never discards a change it didn't make** (D81, architecture principle
  7). A per-module ledger (`files.list`) records what core wrote, and
  checksums are kept for every fetched snapshot, so core can always tell
  its own unedited default from your content. A file you already have is
  left alone — including the other places a tool reads its config from
  (new `deploy[].yield_to`) — a file you edit stays yours, and a file you
  delete isn't recreated.
- **`mode: link` and `mode: link_tree` are real symlinks through the
  module's `current`**, so they follow every update. A change made through
  a link (`:Lazy update` rewriting `lazy-lock.json`) holds that one entry
  at its current version until you decide, while the rest of the module
  updates. A new interactive shell says when anything is waiting, and so
  does `wb status`.
- **`wb files status|diff|use|resolve|policy|restore`.** See every file a
  module deploys and what the next update will do; take a module's version
  (`use`, moving yours and any competing config aside); settle anything
  waiting (`resolve … keep|manage|use`); set a per-file or host-wide policy
  (`skip|seed|managed|follow`); and put things back (`restore`).
- **`wb add … --use-files [--follow]`, `wb install --bundle … --use-files
  [--follow]`, and `wb remove … --restore`** for opting in to a module's
  files at install time and putting yours back on removal.
- **`deploy[].lifecycle: seed|managed|generated`** (copy mode). `force:
  true` is the legacy spelling of `generated`. The validator checks
  `lifecycle` and `yield_to` (flow form, full dest validation).

### Changed

- **An unedited `mode: copy` file without `force: true` now refreshes when
  the module's version changes**, instead of being seeded once and frozen.
  Edited files are untouched, as before. Deliberate — see D81.
- **`wb module reset` is now an alias of `wb files use`**: it covers
  linked entries too, and without a terminal it needs `--yes`.
- **`mode: link` no longer repoints a symlink it didn't create** (a
  stow/chezmoi link, say) — that's yours and is left alone.

## [2.16.3] - 2026-10-15

### Changed

- Publish module-consumed CI changes since v2.16.2 (.github/actions, module-*.yml) so module CI picks them up (D80).

## [2.16.2] - 2026-10-10

### Security

- **The pattern scanner is now governed and covers more** (security review
  follow-up R3-R5; D80). Suppressions must be `pattern-scan:ignore --
  <reason>`: a bare marker now fails the scan, and every accepted
  suppression is printed as a CI `::notice`. The scan now also covers
  `files/*` (content modules copy into places like `~/.ssh`), and gains
  patterns for ssh_config directives that run commands (`ProxyCommand`,
  `LocalCommand`, `KnownHostsCommand`, `PermitLocalCommand yes`,
  `Match ... exec`).
- **Changes to `.github/actions/**` or `.github/workflows/module-*.yml` now
  trigger a core patch release automatically** (R3; D80), so module CI,
  which uses core's latest release, no longer scans with stale rules until
  someone remembers to force a D67 release.

## [2.16.1] - 2026-10-01

### Security

- **`wb module reset` now applies the same symlink checks as sync-time
  deploys** (security review follow-up R6). It refuses a snapshot `src`
  that is a symlink, and re-checks each destination's physical location
  with `_wb_dest_physical_is_safe`, so a confirmed reset can no longer copy
  a user-readable file to a module-declared destination or write through a
  symlinked parent into a denied location.
- **`SECURITY.md` documents that the scheduled-sync privilege sandbox is
  Linux-only** (follow-up R7): launchd has no `NoNewPrivileges`
  equivalent, so on macOS the scheduled path can use `sudo`.

- **Vendor signing keys are now trusted only as pinned, local copies; Core
  API 1.5** (security review follow-up R1, R2; D79). New install helpers
  `_wb_key_extract_pinned`, `_wb_rpm_import_pinned_key`,
  `_wb_apt_keyring_pinned` and `_wb_dnf_vendor_repo` export only the pinned
  primary key(s) from a downloaded key file (extra keys are dropped with a
  warning), install them locally, and write dnf repo definitions with
  `gpgkey=file://…` and `includepkgs=`, so a later `dnf -y` can no longer
  import whatever key the vendor URL serves. `_wb_key_has_fingerprint` is
  unchanged but now documented as a presence check only, never a trust
  decision. `CORE_API_VERSION` is now 1.5.

- **`dangerous-patterns.txt` (CI's pattern scanner) now catches more
  remote-script-execution and verification-bypass shapes** (security
  review M3): `bash <(curl …)` / `bash <(wget …)` process substitution,
  `sh -c "$(curl|wget|fetch …)"` command substitution, a remote script
  piped through `env … sh`, `--allow-unsigned-rpm`, `--nogpgcheck`,
  `--gpg-auto-import-keys`, `curl -k`/`--insecure`, and
  `StrictHostKeyChecking=no`/`StrictHostKeyChecking no`. Previously only a
  literal `curl … | bash` shape was caught.
- **Fixed a bug in `pattern-scan.sh` that made any pattern starting with
  `-` match nothing, ever.** It called `git grep -nE "${pattern}"` without
  `-e`; git grep parsed a pattern like `--allow-unsigned-rpm` as one of
  its own unrecognised options, errored, and the script's `2>/dev/null ||
  true` silently swallowed the failure — three of this release's own new
  patterns would otherwise have been dead on arrival. Now calls
  `git grep -nE -e "${pattern}"`.
- **`dangerous-patterns.txt` no longer uses GNU-only regex escapes
  (`\s`, `\b`).** macOS's `git grep -E` isn't PCRE-backed, so on macOS
  these were either literal characters or no-ops — every pattern using
  them (all four pre-existing patterns, plus four of this release's own
  eight new ones) silently matched nothing on macOS runners while
  working correctly on Linux. Rewritten with POSIX character classes
  (`[[:space:]]`) and explicit `([[:space:]]|$)` boundaries, confirmed
  identical behaviour on Linux via `tests/check-pattern-scan.sh`.

## [2.16.0] - 2026-09-24

### Security

- **CI supply-chain hardening.** Module repos' CI no longer calls core's
  reusable workflows or scan actions at `@main` — every caller pins to a
  core release tag (Dependabot-maintained), and the scan jobs
  (`secrets-scan`/`malware-scan`/`pattern-scan`) load from that same
  resolved ref instead of core's unreleased `main`. Every third-party
  GitHub Action `workbench-core` itself uses is now SHA-pinned rather than
  tag-pinned (`actions/checkout`, `actions/upload-artifact`,
  `actions/create-github-app-token`, `actions/github-script`,
  `actions/cache`). Every workflow declares least-privilege
  `permissions:` (`contents: read` at minimum), and the release App
  token is minted with only `contents: write` and `pull-requests: write`
  rather than every permission the App has. The `yq` binary
  `manifest-validate` downloads is now verified against its published
  SHA-256 before use. See `docs/decisions-log.md` D78 and
  `docs/release-process.md`'s "Releasing CI changes to modules".
- **Unattended syncs now hold a new `latest` release in cooldown before
  adopting it.** Previously, any new clean tag on a registered repo was
  adopted on the very next unattended sync — a compromised account,
  token, or release automation reached every host within one cycle, with
  no local record of what was adopted when. A scheduled sync of a
  `latest`-tracked module now adopts a newly-resolved release only once
  it's been continuously resolved for `RELEASE_COOLDOWN_DAYS`
  (`scheduler.conf`, default 3 days; `0` disables) — giving the
  maintainer a window to delete a bad tag before it reaches every host.
  Interactive commands (`wb update`/`wb add`/`wb track`) adopt
  immediately regardless, and `branch:`/`tag:`/`commit:` modes are
  unaffected. A new local, append-only `adoption.log` records every
  adopt, cooldown-start, and hook event, for incident response. See
  `docs/decisions-log.md` D77.
- **`post_deploy` hook consent is now bound to a specific commit, not
  granted forever by `--allow-hooks`.** Previously, once a module was
  added with hooks allowed, any later release could add a hook, change
  the hook script, or change files the hook copies into sensitive places
  — and the unattended timer would run it with no re-consent. A
  scheduled sync now only runs a module's hook at the commit
  (`HOOKS_APPROVED_SHA`) the user already approved on that host;
  otherwise it defers (`HOOKS_PENDING=true`, logged) rather than running
  unreviewed content. An interactive sync (`wb add`, `wb update`, `wb
  track`) runs a deferred or changed hook, prompting for approval on a
  real terminal (with a compare-URL link for GitHub-hosted modules) and
  recording the approved commit — `wb add --allow-hooks` is itself the
  consent and never prompts. A pre-existing host with `ALLOW_HOOKS=true`
  and no recorded approval approves its current commit silently on its
  first *unchanged* cycle; a *changed* cycle is deferred like any other.
  `wb status` gained a `HOOKS_PENDING` column. See `docs/decisions-log.md`
  D76. The hook-execution command array now only appends its argument list
  when non-empty — under macOS's stock bash 3.2, `"${arr[@]}"` on a
  declared-but-empty array trips `set -u`'s unbound-variable check (fixed
  in bash 4.4+, but 3.2 is this repo's floor), which previously made every
  post_deploy hook invocation fail silently on macOS.
- **The sync timer's systemd unit now blocks privilege escalation.** The
  unattended `wb sync run-if-due` path — module `post_deploy` hooks
  included — runs with the user's full ability to invoke `sudo`, `pkexec`,
  and other setuid binaries (NOPASSWD rules, cached credentials).
  `workbench-sync.service` now sets `NoNewPrivileges=yes` and
  `RestrictSUIDSGID=yes`. Existing hosts pick this up automatically on the
  next `wb apply`/`wb install`, since the scheduler rewrites the unit
  whenever it's enabled.
- **Module names and `REPO_URL` values are now validated.** A module name
  becomes a directory name, an `ssh_config` `Host` alias, and an
  environment-variable suffix — `workbench_valid_module_name` now
  restricts it to lowercase letters, digits and `-`, starting with a
  letter or digit, at most 64 characters. `REPO_URL` is passed to `git
  ls-remote`/`git remote add` — `workbench_valid_repo_url` now allowlists
  the URL shapes those calls actually understand, so a value starting
  with `-` (which `git` would otherwise parse as an option) is rejected.
  Both are checked by `wb add`, catalog bundle resolution (an invalid
  member is skipped with a warning, not silently registered), private-repo
  SSH bootstrap (also validates the extracted git host before writing it
  into `ssh_config`), and the sync engine's own ref resolution.
  `workbench_valid_module_name` pins `LC_ALL=C` around its character-class
  check — under some hosts' UTF-8 locale, bash's `[a-z]` bracket range
  follows locale collation order rather than a strict ASCII range, which
  could let an uppercase name slip past `*[!a-z0-9-]*`.
- **Manifest path rules (`dest`/`src` denylist and safety checks) are now
  enforced at runtime by the sync engine, not only by `validate.sh` at
  developer/CI time.** Previously a module added via `wb add <name> <url>`
  never passed through a canonical repo's CI, so an absolute path, a `..`
  segment, or a denylisted destination (`~/.ssh/`, shell startup files,
  and more) in its manifest was deployed verbatim. The sync engine now
  refuses, before ever swapping a new snapshot live, any manifest that
  fails this check, and re-validates every entry again per-deploy. The
  denylist is extended (`~/.local/bin/`, `~/.local/share/workbench/`
  except a module's own `files/` subtree, autostart/environment.d
  locations, and more shell startup files), compared case-insensitively,
  and a `deploy[].src` that is itself a symlink — or whose resolved
  target passes through one into a denylisted location — is refused.
  See `docs/decisions-log.md` D75.
- **Module fetches are content-addressed by commit sha, not by tag/branch
  name.** The sync engine now fetches every public-repo tarball as
  `tar.gz/<resolved-sha>` (never `refs/tags/<tag>` or `refs/heads/<branch>`),
  and the git-transport path verifies the checked-out commit against the
  sha resolved just before the fetch, refusing (and retrying next cycle) if
  it doesn't match. Resolving a ref and fetching it are two separate
  network calls; a tag or branch that moves in between previously produced
  a snapshot whose content didn't match `RESOLVED_SHA` or its own directory
  name. `bootstrap.sh` picked up the same content-addressed fetch.
- **`bootstrap.sh` fails closed on a GitHub API error instead of silently
  installing unreleased `main`.** A failed tags-API call (network error, or
  the 60-requests/hour unauthenticated limit) is no longer treated the same
  as "no release exists yet" — only an empty tag list still falls back to
  `main`. `bootstrap.sh` is also now wrapped in a single `main()` function
  called only after the whole file has been read, so a connection dropped
  mid-transfer under `curl | bash` can no longer execute a truncated
  script.

## [2.15.0] - 2026-09-24

### Security

- **`_download_file_robust` no longer resumes onto an existing file, and
  now fails on HTTP errors and non-https redirects.** Downloads land in a
  fresh temp file next to the destination and are only renamed into place
  on full success; a resumed (`curl -C -`) download onto an existing binary
  could previously splice old-head + new-tail content together on
  re-install. `curl` now runs with `--fail --proto/--proto-redir =https`
  instead of bare `-L -C -`. See `docs/decisions-log.md` D74.

### Added

- **New verified-fetch helpers in `lib/core/installers-common.sh`**
  (`CORE_API_VERSION` 1.3 → 1.4): `_wb_sha256`, `_wb_gh_asset_digest`,
  `_wb_fetch_verified`, and `_wb_key_has_fingerprint`, so any module
  installer can download a release asset or vendor GPG key and verify it
  before trusting it, instead of each module hand-rolling its own
  checksum/fingerprint logic. See `contracts/core-api.md` and
  `docs/decisions-log.md` D74.

## [2.14.0] - 2026-09-23

### Added

- **`wb functions` output is now piped through a pager on a real
  terminal** once it's long enough to matter (`lib/core/pager.sh`, new).
  Resolution order: `WORKBENCH_PAGER` (wb-specific override;
  empty/`cat`/`none` disables paging outright) → `PAGER` → a bare
  `less -F -R -X` if present → plain output. Never pages when stdout
  isn't a terminal, so no existing script, test, or `$(...)` capture of
  `wb functions` is affected. New `--no-pager` flag for a one-off
  override, and a new `--no-aliases` flag that skips the "Loaded
  aliases" section entirely. The automatic `WORKBENCH_SHOW_FUNCTIONS`
  startup banner now always uses `--no-pager --no-aliases` — it never
  opens an interactive pager on shell launch/reload, and stays a quick
  functions+getters summary rather than the full listing; run
  `wb functions` by hand for that. Also fixes a real regression this
  introduced: `column`-formatted output silently collapsed to a much
  narrower layout than before once it was piped through the pager
  machinery, even outside an actual paging session — the real terminal
  width is now captured and preserved across that pipe. See
  `docs/decisions-log.md` D72, D73.

## [2.13.2] - 2026-09-23

### Fixed

- **`wb status` no longer false-positives on installers-only modules.**
  The `register.list`/`installers.list` check (D21) summed
  `register.shell[]` and `register.installers[]` counts but checked only
  `register.list` — an installers-only module (e.g. `workbench-ai`)
  correctly renders an empty `register.list`, since its content only ever
  reaches `installers.list`, so it warned on every run with no way for
  `wb apply` to clear it. The check is now split per-list: each block is
  checked against the file it actually renders to. See
  `docs/decisions-log.md` D71.

## [2.13.1] - 2026-09-23

### Changed

- **`wb module info`/`wb module docs` no longer trigger a full shell
  reload** (`lib/loader.sh`) — a gap in the `wb` wrapper's read-only
  exclusion list, same class as D65's `__complete` fix: `module` was
  never added to the list, so every `wb module` call fell through to the
  default-reload path. `wb module reset` (state-changing) is unaffected
  and still reloads. See `docs/decisions-log.md` D70.

## [2.13.0] - 2026-09-22

### Changed

- **Manual `workflow_dispatch` releases no longer require a pre-dispatch
  CHANGELOG edit when there's genuinely nothing to describe.** When the
  manual floor is the sole reason for a bump (no qualifying commits of
  its own), `apply-bumps.sh`/`apply-bump.sh` now auto-insert a synthetic
  `[Unreleased]` entry from the dispatch's `reason` input, or a default
  note if none was given, instead of hard-failing. A manual dispatch with
  real, undocumented qualifying commits still hits the CHANGELOG gate
  exactly as before. See `docs/decisions-log.md` D69.

## [2.12.1] - 2026-09-22

### Fixed

- **`compute-bumps.sh` re-counted already-released commits when a manual
  `workflow_dispatch` release was run with `HEAD` exactly on the just-cut
  release commit** — the baseline-tag lookup used `HEAD^`, which walks
  past a tag sitting on `HEAD` itself, silently widening the diff range
  back to the *previous* release and re-including its commits. A manual
  `patch` dispatch run right after a release could therefore propose a
  version far higher than intended. Fixed by resolving the baseline tag
  from `HEAD` instead. See `docs/decisions-log.md` D68.

## [2.12.0] - 2026-09-22

### Added

- **Manual `workflow_dispatch` release override.** `release.yml` (and the
  reusable `module-release.yml`) now accept a `bump_type`
  (patch/minor/major) input to force a release regardless of what
  Conventional Commits since the last tag would compute — a floor, never
  a downgrade of a higher severity already pending. Manual dispatch only
  runs from `main`. See `docs/decisions-log.md` D67.

## [2.11.2] - 2026-09-21

### Changed

- **`docs/decisions-log.md` D66** — `TRACK_MODE=latest` tag resolution now
  accepts bare `X.Y.Z` release tags, not just `vX.Y.Z` (`_wb_semver_is_clean_tag`,
  `lib/core/semver.sh`, and its `bootstrap.sh` duplicate, `_is_clean_tag`).
  A module tagged `2.5.6` with no leading `v` is now `latest`-trackable
  without falling back to `--branch`.

## [2.11.1] - 2026-09-21

### Added

- **`docs/decisions-log.md` D65** — `_wb_run_with_timeout`/`_wb_cache_bool`
  (`lib/core/functions.sh`, `CORE_API_VERSION` 1.2 → 1.3): every
  `_<name>-available` predicate `wb functions` runs is now bounded to
  `WORKBENCH_AVAILABILITY_TIMEOUT_SECONDS` (default 1s, overridable) — a
  hand-written predicate that hangs is killed and hidden, named in a
  warning line, instead of blocking the whole command indefinitely.
  `_wb_cache_bool <cache-key> -- <command...>` lets several predicates
  that really share one expensive check (a live agent/hardware probe) run
  it once per `wb functions` invocation instead of once per name — see
  `docs/module-authoring.md`, "Declaring function availability".

### Changed

- **`wb __complete <kind>`, the hidden dispatcher the generated bash/zsh
  completion scripts shell out to on every keystroke past the first TAB
  level, no longer triggers a full shell reload** (`lib/loader.sh`) — a
  gap in the reload wrapper's read-only exclusion list, not a deliberate
  choice. See `docs/decisions-log.md` D65.
- **`bin/wb` now lazy-loads its heavier lib files** (`distribution/
  resolve.sh`, `distribution/fetch-tarball.sh`, `distribution/fetch-git-
  snapshot.sh`, `distribution/snapshot.sh`, `ssh/bootstrap.sh`, `sync/
  scheduler.sh`, `modules/catalog.sh`, `modules/add.sh`, `modules/
  remove.sh`, `modules/track.sh`, `modules/dev.sh`, `modules/sync-
  toggle.sh`, `modules/info.sh`) via a new internal `_wb_require`
  idempotent-source helper, instead of sourcing all 24 lib files
  unconditionally on every invocation — a real cost on hosts where
  opening a shell script file is expensive (e.g. some WSL2/AV
  configurations), and previously paid on every single keystroke of
  second-level tab completion (`wb __complete`) regardless of which
  subcommand was actually being completed. No behavioural change to any
  command's output. See `docs/decisions-log.md` D65.
- **`wb functions` reads its "Loaded functions"/"Loaded aliases" listing
  from live shell state after sourcing each registered file once, instead
  of re-opening every file a second time to grep it** — removes a
  redundant file read on a frequently-invoked command, and is also more
  accurate: a function a module only conditionally defines (inside an
  `if command -v <tool>; then ... fi` guard) now shows correctly instead
  of always showing regardless of whether the guard actually passed.
  Register-list and manifest-getter entries are also now gathered in one
  walk of the loadable-module set instead of two. See
  `docs/decisions-log.md` D65.

## [2.11.0] - 2026-09-21

### Added

- **`docs/decisions-log.md` D64** — `wb install`/`wb apply` now back up
  pre-existing `.bashrc`/`.zshrc`/`.zshenv` content (tagged `rc-stub`,
  reusing D53's backup mechanism) the first time the loader stub is
  appended, and a persistent warning fires on every new interactive shell
  until the backup is reviewed and cleared. See "Migrating from an
  existing shell config" in `docs/getting-started.md`.
- **`docs/decisions-log.md` D63** — `GingerGraham/workbench-template`, a
  GitHub template repository for scaffolding new `workbench-*` extension
  modules, with a self-removing bootstrap workflow that fills in the new
  module's name on first push.

### Changed

- **`docs/module-authoring.md`** — "Do you need this at all?" now points
  new module repos at `workbench-template` (generate via "Use this
  template") instead of copying an existing module's tree by hand;
  `docs/module-authoring.md` remains the canonical source the template
  is periodically re-snapshotted from.

### Fixed

- **`lib/loader.sh`'s prompt fallback no longer silently overwrites a
  non-workbench-aware prompt tool** (starship, oh-my-posh, oh-my-zsh,
  powerlevel10k) that already claimed the prompt from earlier rc content.
  It now also checks whether `PROMPT_COMMAND` (bash) or
  `precmd_functions` (zsh) is already non-empty the first time the loader
  runs, and skips itself if so — see `docs/decisions-log.md` D64.

## [2.10.1] - 2026-09-16

### Fixed

- **`wb functions` no longer crashes when a registered module has a
  shell file that references a genuinely-unset variable** (e.g. a bare
  `${DISPLAY}`, confirmed in `workbench-shell`'s `shell/editors.sh`).
  2.10.0's eager-source step (for `_<name>-available` predicates) ran
  every registered file inside `bin/wb`'s own `set -u` — every module's
  shell files are written and tested only against `lib/loader.sh`'s own
  sourcing, which never sets `-u`, so under `nounset` a non-interactive
  shell doesn't just fail that one expansion, it exits the whole
  process outright, silently (no output, exit 1), taking out every
  other module's listing in the same run along with it. The
  eager-source loop now runs with `set +u`, matching the guarantee
  every module has always had.

## [2.10.0] - 2026-09-16

### Added

- **Function/alias availability gating for `wb functions` and module
  getters.** A function or alias can now declare an optional
  `_<name>-available` predicate (same contract shape as `installed-<name>`
  — exit 0 means available, exit 1 means hidden) to be excluded from every
  listing surface when a dependency it needs isn't actually present on
  this host. `_wb_declare_availability`/`_wb_alias_availability`
  (`lib/core/functions.sh`) bulk-declare predicates for the common cases;
  `_get_functions_in`/`_get_aliases_in` apply the filter automatically, so
  every current and future `get-<domain>-functions` getter inherits it
  with no code changes. `wb functions --all` (or
  `WORKBENCH_FUNCTIONS_SHOW_ALL=true` in front of any getter) shows
  everything regardless of gating, and a hint line under any listing that
  hid something reports a count and, where mechanically recoverable, the
  specific missing command. See `docs/module-authoring.md` "Declaring
  function availability". `_wb_declare_availability`/
  `_wb_alias_availability` join the guaranteed Core API surface —
  `CORE_API_VERSION` bumps `1.1` -> `1.2` (`contracts/core-api.md`).

## [2.9.1] - 2026-09-15

### Fixed

- **`wb functions` now lists `tier: lazy` registered functions.** Previously
  excluded from the "Loaded functions" section under a stale assumption
  that lazy-tier files aren't eagerly sourced — they are (`lib/loader.sh`
  sources every tier unconditionally except `platform`/`distro`). See
  workbench-gpg#7.

## [2.9.0] - 2026-09-15

### Added

- **`plain-shell`/`pretty-shell`/`cheat`** (`lib/core/functions.sh`) —
  ports the last three functions from workbench-precursor's
  `core/functions.sh` that hadn't yet landed. `plain-shell`/`pretty-shell`
  wire into `WORKBENCH_PLAIN_SHELL`, which `lib/loader.sh` has supported
  since Wave B but nothing set until now. See workbench-shell#8.

- **Canonical agent-instruction templates for module repos.**
  `docs/module-authoring.md` gains a new "Agent instructions for module
  repos" section holding the four files (`AGENTS.md`, `CLAUDE.md`,
  `.github/copilot-instructions.md`,
  `.claude/skills/conventional-commits/SKILL.md`) every `workbench-*`
  module repo now carries, porting this repo's own D32 topology across
  the ecosystem. See `docs/decisions-log.md` D58.

- **Canonical repo-governance templates for module repos.**
  `docs/module-authoring.md` gains a new "Governance files for module
  repos" section holding the seven files (`.github/PULL_REQUEST_TEMPLATE.md`,
  three `.github/ISSUE_TEMPLATE/*.yml`, `.github/CODEOWNERS`,
  `CONTRIBUTING.md`, `SECURITY.md`) every `workbench-*` module repo now
  carries, porting this repo's own D31 governance-file topology across
  the ecosystem. See `docs/decisions-log.md` D60.

## [2.8.0] - 2026-09-14

### Added

- **`module-pr-check.yml` gains a "PR title format" job.** Module repos
  squash-merge PRs the same way `workbench-core` does, so an unparseable
  PR title silently dropped that merge's release severity with no check
  to catch it before merge — the same hazard D47 closed for this repo's
  own PRs. `.github/scripts/module-pr-check/check-pr-title-format.sh`
  (grammar-only; module repos have no scope-vs-registered-file rule to
  check) plus a new `pr-title-format` job propagate automatically to all
  eleven `workbench-*` module repos via the reusable workflow — no
  per-module edits required. See `docs/decisions-log.md` D57.

### Changed

- **Docs reorg.** `ARCHITECTURE.md` moved to `docs/architecture.md`, and
  its §12 decisions log split out into its own file,
  `docs/decisions-log.md`, referenced from `architecture.md` §12 rather
  than embedded. Every cross-reference repo-wide now points at the new
  paths. See `docs/decisions-log.md` D56.

## [2.7.0] - 2026-09-13

### Added

- **`wb` shell completions — Phase 2.** Bash/zsh tab-completion now
  covers each command group's own sub-commands (`tools`, `module`,
  `sync`, `scheduler`) and the actual current registered module names,
  catalog module/bundle names, and discovered tool names on this host —
  queried fresh on every completion via a new hidden `wb __complete
  <kind>` fast path, not baked into the cached script. Deregistered
  modules are never offered. Flag-name completion and `wb module reset
  <name> <target>`'s own target argument are deliberately deferred to a
  follow-up Phase 3. See `ARCHITECTURE.md` §12, D54.

## [2.6.0] - 2026-09-13

### Added

- **Backup-before-overwrite for force copy/link deploys** — any real
  (non-symlink) file or directory about to be overwritten or removed by
  a `force: true` copy/link deploy, including `wb module reset`, is now
  backed up first under `~/.local/share/workbench/backups/`, reported in
  the log output. No prompt — automatic and unconditional, since the
  same code path also runs unattended off the sync timer. See
  ARCHITECTURE.md §12 D53.

## [2.5.1] - 2026-09-12

### Fixed

- **`sudo-test`/`get-elevation-command` no longer crash with an
  "unbound variable" error when `$USER` isn't exported** — reproduced
  in a bare `docker run -it fedora:latest` root shell, where the crash
  was swallowed by `elevate-cmd`'s own error handling and surfaced only
  as a generic "could not install all missing prerequisites
  automatically" warning, silently skipping prerequisite installation.
  Both functions now resolve the invoking user via `id -un` instead of
  reading `${USER}` directly. See ARCHITECTURE.md §12 D52.

## [2.5.0] - 2026-09-11

### Added

- **`wb module reset <module> <name>|all`** — force-redeploys a
  copy-mode `deploy[]` file from a module's current snapshot, discarding
  any local edit. Always confirms first, for a single named target as
  well as `all`. See ARCHITECTURE.md §12 D51.

### Fixed

- **`workbench_deploy_copy_file` no longer corrupts a module's own
  snapshot file** when force-copying over a destination that's a stale
  symlink (the situation a `mode: link` → `mode: copy` manifest change
  creates on any host that already has the module installed) — the
  symlink is now removed before the copy, rather than followed. Affects
  every caller of this function, not just the new `wb module reset`.

## [2.4.1] - 2026-09-11

### Fixed

- **`module-ci.yml`'s `manifest-validate` job** was passing
  `.dotfiles-sync.yml` as an explicit path argument to
  `lib/manifest/validate.sh`, which always bypasses D46's filename
  discovery — breaking CI for any module migrating to `workbench.yml`.
  Now calls `validate.sh` with no argument so discovery runs, matching
  what D46 shipped. See ARCHITECTURE.md §12 D49.

- **Prompt-engine state now resets on reload** — re-sourcing
  `lib/loader.sh` in an already-running shell (`source ~/.bashrc`, `wb
  reload`, or the automatic reload after any state-changing `wb`
  command) no longer leaves a previously-elected prompt engine's shell
  hook (`PROMPT_COMMAND`/zsh's `precmd_functions`) behind when a
  different engine is elected instead — the visible prompt now updates
  without needing a full shell restart. See ARCHITECTURE.md §12 D50.

## [2.4.0] - 2026-09-11

### Added

- **`overrides_src`** — a module can now declare a manifest field
  pointing at a file deployed once (never overwritten) to
  `~/.config/workbench/local/overrides/<module-name>.sh`, for opinionated
  defaults a user should be able to change without editing a file inside
  the module's immutable per-sync snapshot. No `dest` field — the
  destination is always engine-computed. New `WORKBENCH_OVERRIDE_<SCOPE>`
  naming convention for election-type opinions (`docs/module-authoring.md`).
  See ARCHITECTURE.md §12 D48.

## [2.3.0] - 2026-09-10

### Added

- **Manifest discovery now also checks `workbench.yml`/`workbench.yaml`/
  `wb.yml`/`wb.yaml`** (`version: 2`) ahead of `.dotfiles-sync.yml`
  (`version: 1`, unchanged) — a parallel, workbench-focused manifest
  filename carrying the identical field set. Filename and `version:` are
  a bound pair, enforced by both the developer-time validator and the
  sync engine's own refusal gate. No breaking change for existing repos
  — `.dotfiles-sync.yml`/`version: 1` continues to work exactly as it
  always has, with no deprecation timeline. See ARCHITECTURE.md §12 D46.

## [2.2.0] - 2026-09-10

### Added

- **`wb module info <name>` / `wb module docs <name>`.** `info` shows
  what core already tracks about a registered module (repository,
  visibility, tracking mode/ref, resolved SHA, `core_api` floor,
  registration/sync-enabled state) plus an optional one-line
  `info.description` a module's manifest can publish. `docs` prints a
  module's `HELP.md`, falling back to `README.md`, read straight from
  its synced snapshot — no manifest field, convention only. Neither
  requires `core_api` (no functional effect on sync/deploy/the loader).
  A module that publishes neither still gets full, useful `info` output
  and a friendly pointer back to its own repository from `docs`.

## [2.1.0] - 2026-09-10

### Added

- **`wb completion bash|zsh`**: tab-completion for wb's top-level
  subcommands, generated by introspecting bin/wb's own dispatch case (no
  hand-maintained command list to drift). Wired up automatically via
  shell/completions/wb.sh, a version-stamped cache keyed on
  workbench-core's own release version — same pattern as the
  gh.sh/uv.sh-style tool-completion wrappers other modules ship. Phase 1:
  top-level commands only, no argument-level completion yet.
  `tests/check-wb-completion.sh`. See `ARCHITECTURE.md` §12, D44.
  `wb completion` is also added to the shell wrapper's purely-informational
  command list (`lib/loader.sh`), so running it doesn't trigger a needless
  shell reload (D39).

### Fixed

- `commit-format` (both the module-PR check and core's own release check)
  now exempts merge commits from Conventional Commit grammar. GitHub
  itself writes a merge commit's message (e.g. "Merge branch 'main' into
  <branch>") whenever a contributor clicks a PR's "Update branch" button
  or resolves a conflict via GitHub's web merge editor — that text was
  never something the contributor authored, so failing the check on it
  only punished keeping a branch current with its base.

## [2.0.0] - 2026-09-09

### Changed

- **`wb tools install`/`upgrade` redesign.** `wb tools install <name>|all`
  now always requires an explicit target — no more bare invocation
  silently running every discovered installer; `all` lists everything
  first and asks for y/N confirmation. New `wb tools upgrade [<name>|all]`
  only touches tools an optional `installed-<name>` predicate reports as
  already installed — anything not installed is silently skipped,
  anything unresponsive (no predicate, or one that errors) is never run
  and reported once. `wb tools list --status` shows the same
  installed/not-installed/unresponsive check per tool. **`wb tools
  update` is removed**, not aliased — use `install`/`upgrade` instead.
  See `ARCHITECTURE.md` §12 D43.

### Fixed

- Release pipeline (`release.yml`/`release-finalize.yml`/`module-release.yml`/
  `module-release-finalize.yml`): `actions/create-github-app-token`'s
  `app-id` input renamed to `client-id` (`app-id` is deprecated as of
  v3.1.0, same major version already in use — no version bump needed).
  The other reported warning, `actions/github-script`'s Node.js 20
  deprecation, is already covered by Dependabot's own open PR #37
  (`v7` → `v9`) — confirmed safe for these scripts (neither uses
  `require('@actions/github')`, v9's only breaking change) rather than
  duplicating that bump here.

## [1.5.0] - 2026-09-08

### Added

- Reusable module CI/release workflows (ARCHITECTURE.md §12 D40):
  `module-ci.yml` (shellcheck, manifest validation, each module's own
  structural tests, and a new "add to core" check that runs real `wb add`/
  `wb track --branch`/`wb update` against a module's own branch under
  test), `module-pr-check.yml` (Conventional Commit gate), and
  `module-release.yml`/`module-release-finalize.yml` (repo-level release
  automation), each called by every ecosystem module repo's own thin
  `.github/workflows/*.yml`. See `docs/module-authoring.md`'s "Testing
  your manifest" section.
- **`wb tools install` alias + tools UX fix.** `wb tools install [<name>]` is now
  an exact alias for `wb tools update [<name>]` — same behaviour, same exit
  status; log lines echo back whichever verb was used. `wb tools list`'s
  output now carries a one-time usage hint pointing at the friendly-name
  column (not the raw `install-<name>` function name in the right column) as
  what to pass to `update`/`install`. `workbench_tools_lookup` also accepts
  the raw `install-<name>` spelling as a fallback, tried only after an exact
  friendly-name match fails. See `ARCHITECTURE.md` §12 D41.

## [1.4.0] - 2026-09-08

### Added

- `wb` is now also a shell function (defined by `lib/loader.sh`, in scope
  in any shell that's sourced it) wrapping the real binary: `wb update`/
  `apply`/`add`/`remove`/`track`/`dev`/`sync` now auto-reload
  workbench-core in the *same* shell they were run from afterwards, so
  freshly-registered functions/getters/aliases are callable immediately —
  no more needing to open a new shell or run `source ~/.bashrc` by hand
  after every change. New `wb reload` command re-sources on demand (e.g.
  after the background scheduled-sync timer changed something). See
  `ARCHITECTURE.md` §12 D39.

## [1.3.1] - 2026-09-07

### Added

- `wb scheduler enable|disable|status` — host-wide on/off switch for the
  OS-level scheduled-sync timer, separate from and layered underneath the
  existing per-module `wb sync enable|disable [<name>]`. **Off by
  default** — no background timer is ever written to a host's disk, or
  handed to systemd/launchd, without an explicit `wb scheduler enable`.

### Fixed

- Fixed: an existing host's `CORE_API_VERSION` (in
  `~/.config/workbench/core/version`) stayed frozen at its
  original-bootstrap value forever, since `_workbench_ensure_version_file`
  correctly never overwrites an existing file and nothing else ever
  advanced it — permanently refusing any module whose declared `core_api`
  floor rose past that frozen value on every subsequent core release, with
  no self-healing path short of a manual file edit. Unlike
  `STATE_SCHEMA_VERSION` (which asserts a claim about the shape of other
  on-disk files and rightly needs a deliberate, sequenced migration step),
  `CORE_API_VERSION` states only what the currently-running release
  provides — a pure fact with no side effect to sequence. Fixed by
  unconditionally resyncing it to `_WB_CORE_API_VERSION_CURRENT` on every
  `wb install`/`wb apply` (`_workbench_sync_version_facts`,
  `lib/core/version.sh`) — the same discipline D21 already gave
  `register.list`/`installers.list`. See `ARCHITECTURE.md` §12 D36,
  `tests/check-version-file-sync.sh`.
- Removed the dead `MANIFEST_SCHEMA_VERSION` version-file field — its
  getter had zero callers; real manifest-schema enforcement was always a
  separate, hardcoded constant (`_WB_MANIFEST_SCHEMA_VERSIONS_SUPPORTED`,
  `lib/manifest/parse.sh`/`validate.sh`), and keeping an unread second copy
  of the same fact implied it did something it never did. See
  `ARCHITECTURE.md` §12 D37.
- Fixed: the scheduled-sync OS timer (systemd `--user` timer on
  Linux/WSL2, launchd agent on macOS) depended entirely on
  `ansible-playbook` being installed — `wb install`/`wb apply` silently
  skipped scheduled-sync setup on any host without it, with `wb sync
  enable <module>` reporting a false-positive "already true — no-op" the
  whole time, since it only ever checked the `SYNC_ENABLED` config flag,
  never the OS timer's actual existence. Confirmed on a real host, not
  hypothetical. Moved timer install out of the Ansible `module_sync` role
  entirely into `lib/sync/scheduler.sh` (`workbench_scheduler_install`),
  independent of whether Ansible is present at all, and gated behind the
  new opt-in `wb scheduler enable|disable` switch above — **off by
  default**, so nothing is written to systemd/launchd without an explicit
  choice. A host with an already-working Ansible-installed timer from
  before this change has that state carried forward automatically on
  first upgrade, rather than silently losing it. Unit/plist content and
  the fixed 5-minute poll design are otherwise unchanged from the
  Ansible-era templates. See `ARCHITECTURE.md` §12 D38,
  `tests/check-scheduler-install.sh`.

## [1.3.0] - 2026-09-07

### Added

- `lib/modules/modules.list` populated with the remaining seven Wave C
  ecosystem modules (`cloud`/`iac`/`containers`/`security`/`ai`/`desktop`/
  `devtools`), now that each has landed its own decomposition PR — `wb add
  <name>` resolves all eleven catalogued modules without an explicit
  `--url` (ARCHITECTURE.md §12 D35). `lib/modules/bundles.list` is
  unchanged; see D35 for why.

## [1.2.0] - 2026-09-07

### Added

- `lib/core/installers-common.sh` — install-helper primitives
  (`_download_file_robust`, `_ensure_npm`, `_node_version_at_least`,
  `_npm_global_install`) promoted from `workbench-precursor` to Core API
  surface, registered at `tier: core` in core's own manifest so every
  Wave C module's `install-<name>` functions can rely on them instead of
  duplicating the file. Also ported `_str_lower` (`lib/core/functions.sh`)
  — used by multiple Wave C modules but never carried into core's own
  `functions.sh` during Wave B, a confirmed gap. `CORE_API_VERSION`
  bumped `1.0` → `1.1` (`contracts/core-api.md`, ARCHITECTURE.md §12 D34).
- `lib/modules/modules.list`/`bundles.list` populated with real URLs for
  `workbench-git`, `workbench-gpg`, `workbench-ssh`, `workbench-shell` —
  the `workstation`/`server`/`minimal` bundles now resolve. See D34.
- Repo governance and agent-instruction files: `.github/PULL_REQUEST_TEMPLATE.md`,
  `.github/ISSUE_TEMPLATE/bug_report.yml`,
  `.github/ISSUE_TEMPLATE/feature_request.yml`,
  `.github/ISSUE_TEMPLATE/module_proposal.yml`,
  `.github/ISSUE_TEMPLATE/config.yml`,
  `.github/CODEOWNERS`, `CONTRIBUTING.md`, `SECURITY.md` — the first
  documented, discoverable version of the discipline `pr-check.yml`/
  `release.yml` (D26–D30) already enforced silently. Also `AGENTS.md`
  (canonical agent instructions), `CLAUDE.md` (a single-line
  `@AGENTS.md` import, per Claude Code's documented import syntax), a
  mirrored `.github/copilot-instructions.md`, and two path-scoped
  `.github/instructions/*.instructions.md` files distinguishing the
  Bash-3.2-constrained shell surface from the Bash-4+-exempt
  `.github/scripts/**` release tooling. `CODEOWNERS` assigns
  `@GingerGraham` but `main`'s ruleset deliberately does not require
  Code Owner review yet. See `ARCHITECTURE.md` §12 D31–D33.

## [1.1.1] - 2026-09-04

### Fixed

- `wb track`'s missing-`<name>` argument no longer gets silently swallowed
  by the next flag. `wb track --latest` (name omitted) used to capture
  `--latest` itself as `<name>`, report it as unregistered, and suggest
  `wb add --latest` — not even a valid flag for `wb add`, so that path
  dead-ended too. `lib/modules/track.sh` now checks for a leading `--` in
  the name slot before the not-registered check, naming the intended flag
  directly when it's one of `--latest`/`--branch`/`--tag`/`--commit`.
- A bare `wb track` (zero arguments) crashed with an unbound-variable error
  under `bin/wb`'s `set -uo pipefail` instead of showing usage —
  `local name="$1"` dereferenced `$1` before the empty-name check ever ran.
  Now `${1:-}`, matching the same pattern already used in `dev.sh`.
- Added `tests/check-wb-track-parsing.sh` regression coverage for both.

## [1.1.0] - 2026-09-04

### Changed

- `CORE_API_VERSION` widened from a bare integer to `X.Y` (`1` → `1.0`) so
  additive, non-breaking growth of the Core API surface
  (`contracts/core-api.md`) can be signalled to modules via a minor-version
  floor, without forcing every module's existing
  `core_api: ">=1.0 <2.0"` declaration to change (ARCHITECTURE.md §12 D29).

### Fixed

- The hot sync path (`lib/sync/engine.sh`) now enforces a manifest's
  declared `version:` against the schema versions this core knows how to
  sync, refusing the whole module sync (deploy and register both) on a
  mismatch. Previously only the standalone, developer-time
  `lib/manifest/validate.sh` checked this field, so an unsupported
  `version:` would silently sync and deploy as if it were `version: 1`
  (ARCHITECTURE.md §12 D30).

## [1.0.2] - 2026-09-03

### Fixed

- `docs/release-process.md`'s "If a release fails" section didn't cover
  the release App's own ruleset bypass mode — an App bypass-listed as
  "For pull requests only" can open the release PR but never completes
  its merge, since that mode doesn't cover the merge itself. Documented
  alongside the (separate, expected) short async delay before GitHub
  completes an auto-merge.

## [1.0.1] - 2026-09-03

### Fixed

- `release.yml`'s release-branch commit was made via plain `git commit`/
  `git push`, which is never signed regardless of which credential pushes
  it — only a commit created through GitHub's own API (or web UI) gets its
  automatic "Verified" badge. `main`'s ruleset requires verified commit
  signatures, so every release PR was stuck `blocked`, unable to auto-merge.
  The release commit is now created via the `createCommitOnBranch` GraphQL
  mutation instead, exactly like the web editor would.
- `lib/core/semver.sh`'s header comment was stale — it documented two
  consumers of `_wb_semver_cmp` but the release pipeline (`ARCHITECTURE.md`
  §12 D27) added a third (its own sanity assertion that a computed bump
  actually compares greater than the version it replaces). Updated to
  list all three.

## [1.0.0] - 2026-09-02

### Added

- `unzip`/`zip` added to the optional prerequisite list
  (`_WB_SHELL_PREREQS_OPTIONAL`), ahead of Wave C modules that will
  need to unpack `.zip`-distributed tools. Same optional treatment as
  `gpg` — nothing in core itself depends on either. See
  `ARCHITECTURE.md` §12 D25.
- **`wb tools`: the tool-updating framework.** `register.installers[].src`
  was declared/parsed/validated since Wave B but nothing ever consumed it
  at runtime — closed by a new, generalised registry: each declared file
  is introspected (as plain text, never sourced at render time) for
  `install-<name>`-shaped functions, rendered into a new per-module
  `installers.list` (`workbench_render_installers_list`,
  `lib/sync/engine.sh`) at exactly the same points `register.list` is.
  `wb tools list` / `wb tools update [<name>]` (`lib/core/tools.sh`, `bin/wb`)
  discover and invoke; core has no idea how any tool is installed, checked,
  or updated — that, and idempotency/version-checking, is entirely the
  module author's responsibility. Manual-only, never on the sync timer,
  and excluded for disabled modules exactly like `register.list`. Two
  modules declaring the same friendly name is resolved by
  first-by-module-name-order-wins, warned about once. `wb help`'s
  cross-reference mechanism extended to disambiguate `wb tools` from `wb
  update`. `STATE_SCHEMA_VERSION` bumped `1` → `2` for the new
  `installers.list` file (purely additive; migrated in place by `wb
  install`/`wb apply`, `workbench_migrate_state_schema`). See
  `ARCHITECTURE.md` §12 D23, `docs/module-authoring.md`.
- **Local overrides directory.** `~/.config/workbench/local/` replaces the
  single-file `90-local.sh`: one reserved-name `settings.sh` keeps exactly
  the old early+final two-pass semantics (this is where
  `WORKBENCH_PLAIN_SHELL`/`WORKBENCH_SHOW_FUNCTIONS`/etc. live), plus any
  number of other user-authored `*.sh` files, sourced once, together,
  filename-sorted, immediately after `settings.sh`'s final pass and before
  `WORKBENCH_USER_EXT_DIR` (unchanged, still the true last word of every
  content tier). `wb install`/`wb apply` scaffold the directory and a
  default, commented `settings.sh` if one doesn't already exist, never
  overwriting one that does. See `ARCHITECTURE.md` §12 D22,
  `contracts/state-schema.md`, `docs/getting-started.md`.
- **Core self-convergence on update**: `wb update`/`wb track`/`wb dev`
  targeting `core`, and the background timer's `wb sync run-if-due`, now
  detect when `core`'s resolved commit actually changed and automatically
  re-run `wb apply` afterward, so a `core` update always leaves the host
  fully converged (PATH symlink, rc stub, prereqs, SSH bootstrap, Ansible)
  without a separate manual step. Only fires on an actual commit change,
  never on a no-op cycle; a convergence failure is logged as a warning and
  never fails the triggering command. The Ansible pass is skipped when
  triggered from the unattended timer path via a new `--skip-ansible` flag
  on `wb install`/`wb apply` (also usable directly, e.g. `wb apply
  --skip-ansible`, for a faster convergence run without Ansible). Scoped to
  `core` only. See `ARCHITECTURE.md` §12 D20.
- **`wb help` rewrite**: the top-level `wb`/`wb help`/`wb -h`/`wb --help`
  block is now grouped by purpose (daily use / setup & host-level
  convergence / managing modules / advanced-internal) and explicitly
  disambiguates `update` vs `apply`, `track` vs `dev`, and `sync
  enable|disable` vs `track` — the confusion that motivated the core
  self-convergence work above. Every command also now has detailed,
  per-command help, reachable via both `wb help <command>` and `wb
  <command> --help`/`-h`, including explicit cross-references for the
  commands people confuse with each other. An unrecognised command name
  degrades gracefully (top-level block + a one-line note) instead of
  erroring.
- `tests/check-core-auto-apply.sh` and `tests/check-wb-help.sh`.
- **`bootstrap.sh`** (repo root): the canonical, documented production
  install path — `curl -fsSL .../bootstrap.sh | bash`. No `git` anywhere;
  resolves the latest `vX.Y.Z` release tag (falling back to `main`,
  permanently, when no tag exists yet), fetches it straight into the real
  `snapshots/<ref-slug>-<shortsha>/` path (never a scratch/temp directory),
  writes core's own `sync.conf`, and hands off to `bin/wb install`.
  Idempotent — re-running it hands off to convergence instead of
  re-fetching. Closes the drift between the intended tarball-based install
  design and the git-clone-only path the first-pass build actually shipped
  (see `ARCHITECTURE.md` §9.1a, D17). The `git clone` + `./bin/wb install`
  path is unchanged and still correct — it's now documented as "Developer
  setup" rather than the only path.
- **`wb version`**: new subcommand printing the release version
  (`workbench_release_version()`, reading the new repo-root `VERSION` file)
  and every loaded file's own script-local version. `wb install`/`wb apply`
  print the release version once at the start; `wb update`/
  `sync run-if-due`/the loader log it at `log_debug`, gated by
  `WORKBENCH_DEBUG`. Script-local versions are tracked via a new
  registration helper (`workbench_register_script_version()`/
  `workbench_print_script_versions()`, `lib/core/version.sh`) rather than a
  repeated same-named variable, avoiding clobbering across `bin/wb`'s
  ~20-file single-process source pass. See `ARCHITECTURE.md` §6.1, D18.
- `VERSION` file (repo root, `unreleased` until the first tag is cut) —
  the release/tag version, distinct from the existing contract-version
  integers and the new per-file script-local versions.
- `tests/check-bootstrap.sh` and `tests/check-wb-version.sh`.
- `tests/check-tools-registry.sh` and `tests/check-local-overrides.sh`.

- Initial `workbench-core` build (Wave B): version taxonomy, Core API
  surface (elevation helpers, distro/OS/WSL/shell/arch detection, getter
  introspection), manifest contract with `register:` ingestion, the
  multi-root shell loader, the distribution/tracking/sync engine (tarball
  fetch for public repos, shallow-clone-and-discard for private repos and
  `branch:` tracking, atomic snapshot swap, dynamic-cadence timer), SSH
  bootstrap for private-repo access, the `wb` CLI, and the Ansible
  convergence path for `wb install`/`wb apply`.
- `ARCHITECTURE.md` copied in from `workbench-precursor` as the canonical
  design reference (see its own §12 decisions log, D10-D15, for build-time
  clarifications).
- Known-modules catalog structure (`lib/modules/catalog.sh`), empty of real
  entries until Wave C.
- 14 test suites under `tests/` (plain bash, no framework), covering the
  Core API, manifest contract, multi-root loader, semver comparator,
  distribution engine (including a live no-`git`-in-`PATH` check), snapshot
  atomicity, sync-engine isolation, dynamic cadence, SSH bootstrap gating,
  and the `wb` CLI's convergence/idempotency guarantees.
- `contracts/{core-api,manifest-spec,tracking-spec,state-schema}.md` and
  `docs/{getting-started,module-authoring,troubleshooting}.md`.

### Fixed

- Fixed: **`register.list` was never rendered on a `bootstrap.sh`-driven
  install**, so `get-functions`, `sudo-test`, `get-elevation-command`,
  `dedupe-path`, and any other module's registered shell content silently
  never reached a real interactive shell, with `wb install` reporting full
  success and no warning anywhere. Root cause: `bootstrap.sh` registers
  core itself before handing off to `bin/wb install`, so
  `_wb_bootstrap_core_module`'s early-return fires and its
  `workbench_render_register_list` call (further down in that same
  function's non-early-return body) never runs — and nothing else in `wb
  install`/`wb apply`/`wb update` called it unconditionally; only a
  fetch-triggered sync cycle ever did. Fixed by making
  `register.list`/`installers.list` rendering an unconditional, idempotent
  step of `wb install`/`wb apply` for every loadable module, every run
  (`_wb_converge_module_registrations`, `bin/wb`) — one general fix, not a
  core-specific patch. `wb status` now also loudly flags a registered,
  sync-enabled module whose manifest declares register content but whose
  `register.list` is missing or empty. See `ARCHITECTURE.md` §12 D21,
  `tests/check-bootstrap-register-list.sh`.
- Fixed a latent `lib/loader.sh` ordering bug, found while reworking local
  overrides into a directory (`installers.list`/local-overrides work
  above): the "Behaviour flags" block (which forces
  `WORKBENCH_SHOW_FUNCTIONS=false` when `WORKBENCH_PLAIN_SHELL=true`) ran
  *before* the local-overrides file was ever sourced, so a
  `WORKBENCH_PLAIN_SHELL=true` set only there (rather than as a real
  pre-existing environment variable) correctly gated the prompt fallback
  but silently failed to gate `WORKBENCH_SHOW_FUNCTIONS`. The early source
  now runs first.
- Fixed: `wb` was never exposed on `PATH` after install — `wb install`/
  `wb apply` now symlink it into `~/.local/bin`, and `lib/loader.sh`
  defensively ensures `~/.local/bin` is on `PATH` on every shell start.
  See `ARCHITECTURE.md` §12 D19.
