# The workbench-core manifest spec

This is the authoritative contract for a workbench-core manifest. If you are
authoring a module or an independent tracked tool, everything you need is in
this file.

`.dotfiles-sync.yml`'s filename and `version: 1` semantics are permanent —
this keeps existing `dotfiles`-era manifests working unmodified. It is no
longer the _only_ permanent name, though: `workbench.yml` / `workbench.yaml`
/ `wb.yml` / `wb.yaml`, `version: 2`, is a parallel, equally-supported
spelling with the identical field set — see
[Manifest filenames & discovery](#manifest-filenames--discovery) below and
docs/decisions-log.md D46. All of `core_api`/`sync`/`register` below are new,
optional, namespaced keys that only `workbench-core` looks for; a manifest
with none of them behaves exactly as it always has.

If this file and `lib/manifest/validate.sh` (the developer-time validator)
or `lib/manifest/parse.sh` (the hot-path reader) ever disagree, **this file
wins** — both cite the relevant section here in their own error output.

## Table of contents

- [The workbench-core manifest spec](#the-workbench-core-manifest-spec)
  - [Table of contents](#table-of-contents)
  - [Manifest filenames \& discovery](#manifest-filenames--discovery)
  - [Quick start](#quick-start)
  - [Schema version 1 — unchanged fields](#schema-version-1--unchanged-fields)
  - [`core_api`](#core_api)
  - [`sync.enabled`](#syncenabled)
  - [`info`](#info)
  - [`overrides_src`](#overrides_src)
  - [`register:`](#register)
    - [`register.shell[]`](#registershell)
    - [`register.installers[]`](#registerinstallers)
    - [`register.getters[]`](#registergetters)
  - [Field reference](#field-reference)
  - [`dest` validation](#dest-validation)
  - [Deploy modes, lifecycle and yield\_to](#deploy-modes-lifecycle-and-yield_to)
    - [`mode: copy` (default)](#mode-copy-default)
    - [`mode: link`](#mode-link)
    - [`mode: link_tree`](#mode-link_tree)
    - [`yield_to`](#yield_to)
  - [`layers`](#layers)
    - [Adapters](#adapters)
    - [`adopt`](#adopt)
    - [Compatibility](#compatibility)
  - [`services`](#services)
  - [Hook contract](#hook-contract)
  - [The compatibility boundary](#the-compatibility-boundary)
  - [Validating your manifest](#validating-your-manifest)

## Manifest filenames & discovery

`workbench-core` discovers a module's manifest by checking, in this order,
in the module's repo root:

1. `workbench.yml`
2. `workbench.yaml`
3. `wb.yml`
4. `wb.yaml`
5. `.dotfiles-sync.yml`

Only the first match found is read — manifests are never merged across
filenames. Filename and `version:` are a bound pair: any of the first four
names **must** declare `version: 2`; `.dotfiles-sync.yml` **must** declare
`version: 1`. Either mismatch is a loud validation/sync-refusal error, not a
silent correction.

Because `wb.yml`/`wb.yaml` are generic enough to plausibly be some other
tool's own config file, a candidate with any of the first four names must
contain a top-level `version:` key to be accepted as a workbench manifest at
all — one with no `version:` key is silently treated as not ours, and
discovery moves on to the next candidate rather than erroring on a
stranger's file. `.dotfiles-sync.yml` is exempt from this sniff-check and is
always trusted unconditionally, as it always has been.

There is no deprecation timeline for `.dotfiles-sync.yml` — it may remain a
fully supported name indefinitely. `workbench.yml`/`version: 2` is simply
the name this spec's own examples lead with for new or migrating repos. See
docs/decisions-log.md D46 for the full decision.

## Quick start

A minimal module manifest — deploy only, no shell registration. This is the
form new and migrating repos should lead with:

```yaml
# workbench.yml — schema version 2
version: 2
branch: main

deploy:
  - src: claude/
    dest: ~/.claude/
    mode: copy
```

A module that also registers shell functions and a getter:

```yaml
# workbench.yml — schema version 2
version: 2
branch: main

core_api: ">=1.0 <2.0"
sync:
  enabled: true

info:
  description: "AWS config helpers and credential rotation"

register:
  shell:
    - src: shell/aws.sh
      tier: tools
  installers:
    - src: shell/installers.sh
  getters:
    - name: aws
      function: get-aws-functions
      label: "AWS config helpers"
```

The legacy/reference form — identical fields, `.dotfiles-sync.yml`,
`version: 1` — still works exactly as it always has:

```yaml
# .dotfiles-sync.yml — schema version 1
version: 1
branch: main

core_api: ">=1.0 <2.0"
register:
  shell:
    - src: shell/aws.sh
      tier: tools
```

No manifest at all is also valid — a clone-only mirror that deploys
nothing.

## Schema version 1 — unchanged fields

`version`, `branch`, `deploy[]`, and `hooks.post_deploy` behave exactly as
they did for `dotfiles`' `external-sync` engine. `branch:` is now explicitly
a **default only** (see [tracking-spec.md](tracking-spec.md)) — once a
machine has its own persisted `TRACK_MODE`/`TRACK_REF` for this module,
that machine-side state is authoritative and `branch:` is never consulted
again for that module on that machine.

## `core_api`

```yaml
core_api: ">=1.0 <2.0"
```

A semver-range string against `CORE_API_VERSION` (see
[core-api.md](core-api.md)). **Required for `register:` to be honoured** —
absent, the manifest is treated as deploy/sync-only (legacy behaviour) and
any `register:` block is ignored. Core checks this range **before** sourcing
any of the module's `register.shell[]` files, and refuses loudly (not a
silent skip) if it isn't satisfied by the running Core API version.

**Comments on top-level scalars.** Put a comment about `version`, `branch`,
`tag` or `core_api` on its own line above the key. From this release the
engine reads an inline `# comment` correctly, but older cores misread it as
part of the value, and a module has to sync on those cores too. The module CI
check (`lib/manifest/validate.sh`) reports a `version` or `core_api` that the
engine's reader and a YAML parser read differently.

## `sync.enabled`

```yaml
sync:
  enabled: true # default
```

The manifest-declared default for whether this module auto-syncs on the
timer. Machine-side state (`sync.conf`) can independently override this per
machine — see [tracking-spec.md](tracking-spec.md) §Toggles.

## `info`

```yaml
info:
  description: "One-line summary of what this module does"
```

Free-text, author-supplied metadata surfaced by `wb module info <name>`
(see `docs/guide/module-authoring.md`). Unlike `register:`, `info:` has no
functional effect on sync, deploy, or the loader — it's display-only, so
it's read regardless of whether `core_api` is declared. `description` is
optional; a module that omits it still gets a full `wb module info`
output built entirely from what core already tracks (repository,
tracking state, registration) — omitting it just means that one line
reads as not yet published, not as an error.

Keep `description` to one line — anything longer belongs in a `HELP.md`
or `README.md` at the repo root, shown in full by `wb module docs
<name>`. That lookup is convention-only, not a manifest field: `HELP.md`
is tried first, falling back to `README.md`; neither present is reported
as "not published," not an error.

## `overrides_src`

```yaml
overrides_src: shell/overrides.sh
```

A module's answer to "I ship an opinionated default, but you should be
able to change it without editing a file that lives inside my immutable,
per-sync snapshot." `src` is validated exactly like `deploy[].src` (safe
relative path, no leading `/`, no `..` segment) — there is deliberately no
`dest` field, for the same reason `register.shell[]` has none (see
above): the destination is always engine-computed, never
author-specified, because this file lands inside
`~/.config/workbench/local/` — the one directory a user's own shell
trusts enough to source unconditionally on every start, and the one
place this project's non-negotiables specifically forbid a module from
choosing its own path into.

The engine deploys it once, to
`${XDG_CONFIG_HOME:-~/.config}/workbench/local/overrides/<module-name>.sh`
(`<module-name>` is the module's registration name — the same name `wb
add <name>` uses), with the same `copy`/`force: false` semantics
`deploy[]` already has — create once, never touched again by the engine.
There is no `force: true` escape hatch for this field: once deployed,
the file is the user's, permanently, by design. A module bumping
`overrides_src`'s content in a later release does **not** update anyone
who already has the file — same one-way-publish model `deploy[]`'s own
`copy` mode already documents above. If a module doesn't yet have an
opinion worth exposing, it simply omits this field — there is no blank
placeholder, and none is ever created on a module's behalf.

Loaded early — before every module's own tier content, and before
`~/.config/workbench/local/settings.sh`'s own early pass — so a value it
sets is visible to a module's own `${VAR:-default}`-style tier code, and
a user's own `settings.sh` always wins if both set the same variable. See
`lib/loader.sh`'s "Module-shipped overrides" section and
`docs/guide/module-authoring.md`'s "Shipping overridable defaults" section for
the full load-order picture and the `WORKBENCH_OVERRIDE_<SCOPE>` naming
convention this field exists to support.

## `register:`

The fix for a structural gap in the pre-`workbench` design: a manifest-
driven module's `deploy[]` entries can never land in `~/.config/shell/`
(that destination is on the `dest` denylist, for good reason — see below),
which means a manifest-driven module could never get its shell functions
somewhere the loader would actually find them. `register:` closes this gap
by having the _engine_ compute the destination, never the author.

### `register.shell[]`

```yaml
register:
  shell:
    - src: shell/aws.sh # required, path relative to repo root
      tier: tools # optional, default "tools"
```

- `src` — validated exactly like `deploy[].src` (safe relative path, no
  leading `/`, no `..` segment).
- `tier` — one of `env` / `core` / `tools` / `platform` / `distro` / `lazy`,
  matching the loader's tier order (see the Core API loader docs). Governs
  load order and eagerness the same way it does for core's own files.
- `dest` — **not a field.** The engine computes it: each `register.list`
  entry the sync engine writes points at `<module>/current/<src>` — i.e.
  your file, exactly where it already lives inside your own module's
  fetched snapshot (`${XDG_DATA_HOME}/workbench/modules/<name>/current/`),
  never copied or symlinked anywhere else (see
  `contracts/state-schema.md`'s `register.list` section and
  `workbench_render_register_list()` in `lib/sync/engine.sh`). A manifest
  that supplies `dest` here fails validation loudly — this is deliberate: a
  `register:` entry structurally cannot target anything outside its own
  module namespace, so there is no denylist to defend, and none is needed.
  (An earlier design draft described a separate
  `${WORKBENCH_HOME}/modules.d/<module-name>/<basename>` symlink tree for
  this — the sync engine reading `register.list` straight out of each
  module's own `current` snapshot makes that indirection unnecessary; see
  `docs/decisions-log.md` D16.)

### `register.installers[]`

```yaml
register:
  installers:
    - src: shell/installers.sh
```

Files scanned for `install-<name>`-shaped functions, folded into the
generalised tool-updating registry `wb tools` walks (docs/decisions-log.md
D23). Same `src` validation as `register.shell[]`. See
`docs/guide/module-authoring.md#declaring-installers-wb-tools` for the naming
convention (a hard requirement, not a suggestion) and the collision rule
when two modules declare the same friendly name.

### `register.getters[]`

```yaml
register:
  getters:
    - name: aws # required
      function: get-aws-functions # required
      label: "AWS config helpers" # optional
```

Declares a domain getter so `wb functions` can enumerate it without a
hardcoded registry entry in core. `name` and `function` are required and
must be non-empty; `label` is free text shown in `wb functions`' output.

Defining the function is optional (**Core API 1.8**, docs/decisions-log.md
D89): if no registered file defines it, core generates it — it lists the
functions and aliases in the module's `register.shell[]` files under
`label`. A hand-written definition always wins. A module relying on the
generated getter declares `core_api: ">=1.8 <2.0"`. `function` is used as a
shell function name, so core skips (with a warning) any entry whose
`function` starts with `_` or contains anything outside `A-Z a-z 0-9 _ -`.

Unknown keys anywhere under `register:` (including unrecognised sub-blocks
alongside `shell`/`installers`/`getters`) are ignored, not fatal — same
forward-compatibility posture as the rest of this spec.

## Field reference

| Field                         | Required                          | Default                                  | Meaning                                                                                                                                         |
| ----------------------------- | --------------------------------- | ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| `version`                     | yes                               | —                                        | Must be `1`.                                                                                                                                    |
| `branch`                      | no                                | `main`                                   | Default `TRACK_REF` only — see tracking-spec.md.                                                                                                |
| `deploy[].src`                | yes, per entry                    | —                                        | Path within repo, relative, no `..`.                                                                                                            |
| `deploy[].dest`               | yes, per entry                    | —                                        | Must start with `~/`, no `..`, not on the dest denylist.                                                                                        |
| `deploy[].dest_macos`         | no                                | —                                        | Overrides `dest` on macOS only. Same validation as `dest`.                                                                                      |
| `deploy[].mode`               | no                                | `copy`                                   | `copy` \| `link` \| `link_tree`. See "Deploy modes" below.                                                                                      |
| `deploy[].force`              | no                                | `false`                                  | Legacy spelling of `lifecycle: generated` (copy mode). Contradicting `lifecycle` is a validation error.                                         |
| `deploy[].platforms`          | no                                | (all)                                    | List containing only `linux`/`macos`.                                                                                                           |
| `deploy[].lifecycle`          | no                                | `managed` (`generated` if `force: true`) | `seed` \| `managed` \| `generated`. Copy mode only.                                                                                             |
| `deploy[].yield_to`           | no                                | —                                        | Flow list of `~/` paths where the same tool also reads its config. Full dest validation applies. Any mode.                                      |
| `core_api`                    | no                                | —                                        | Semver range this module targets. Absent = `register:` ignored.                                                                                 |
| `sync.enabled`                | no                                | `true`                                   | Module-level default; machine state can override.                                                                                               |
| `info.description`            | no                                | —                                        | Free text, shown by `wb module info`. No functional effect — read regardless of whether `core_api` is declared.                                 |
| `overrides_src`               | no                                | —                                        | Path to a file deployed once (never overwritten) to `~/.config/workbench/local/overrides/<module-name>.sh`. No `dest` — always engine-computed. |
| `register.shell[].src`        | yes, per entry                    | —                                        | Validated like `deploy[].src`.                                                                                                                  |
| `register.shell[].tier`       | no                                | `tools`                                  | Loader tier.                                                                                                                                    |
| `register.shell[].dest`       | —                                 | —                                        | **Not permitted.** Engine-computed only.                                                                                                        |
| `register.installers[].src`   | yes, per entry                    | —                                        | Validated like `deploy[].src`.                                                                                                                  |
| `register.getters[].name`     | yes, per entry                    | —                                        | Non-empty string.                                                                                                                               |
| `register.getters[].function` | yes, per entry                    | —                                        | Non-empty string.                                                                                                                               |
| `register.getters[].label`    | no                                | —                                        | Free text.                                                                                                                                      |
| `hooks.post_deploy.command`   | yes, if `hooks.post_deploy` given | —                                        | Non-empty list (argv form). `[0]` must exist in the repo.                                                                                       |
| `hooks.post_deploy.run_on`    | no                                | `changed`                                | `changed` \| `always` \| `initial`.                                                                                                             |
| `hooks.post_deploy.timeout`   | no                                | `300`                                    | Positive integer, seconds.                                                                                                                      |
| `services[].name`             | yes, per entry                    | —                                        | `^[a-z0-9]+(-[a-z0-9]+)*$`, unique. Core API 1.15.                                                                                              |
| `services[].command`          | yes, per entry                    | —                                        | Flow list, non-empty. `[0]` an executable regular file in the repo; every element in `A-Z a-z 0-9 . _ / : = @ + -`.                             |
| `services[].watch`            | no                                | —                                        | Flow list of `~/` paths in that character set.                                                                                                  |
| `services[].at_login`         | no                                | `false`                                  | `true` \| `false`. With no `watch`, must be `true`.                                                                                             |
| `services[].platforms`        | no                                | (both)                                   | Flow list containing only `linux`/`macos`.                                                                                                      |

## `dest` validation

Every `deploy[].dest`/`dest_macos` must:

- Start with `~/` (anchored at the user's home directory — no absolute
  paths outside it).
- Contain no `..`, `.`, `//`, or empty path segment.
- Not fall under the dest denylist, compared **case-insensitively** (so a
  case-insensitive filesystem, macOS's default, can't be used to slip past
  it): `~/.ssh/`, `~/.gnupg/`, `~/.config/shell/`, `~/.config/git/`,
  `~/.config/dotfiles/`, `~/.config/workbench/`,
  `~/.config/external-sync/`, `~/.config/systemd/user/`,
  `~/Library/LaunchAgents/`, `~/.local/bin/`,
  `~/.local/share/workbench/`, `~/.config/autostart/`,
  `~/.config/environment.d/`, `~/.bashrc.d/`, `~/.bashrc`, `~/.zshrc`,
  `~/.profile`, `~/.gitconfig`, `~/.bash_profile`, `~/.bash_login`,
  `~/.bash_logout`, `~/.zshenv`, `~/.zprofile`, `~/.zlogin`, `~/.zlogout`,
  `~/.bash_aliases`.
  - A denylisted directory is refused as itself as well as everything
    beneath it: `~/.ssh` is refused just like `~/.ssh/x`
    (`docs/decisions-log.md` D97).
  - The single exception to `~/.local/share/workbench/` is a module's own
    `~/.local/share/workbench/modules/<name>/files/` subtree (used to
    deploy a file only that module's own registered content should ever
    read, e.g. `workbench-git`'s excludes/attributes files) — never
    another module's directory, and never that module's own `sync.conf`,
    `snapshots/`, `current`, or rendered lists.
- Not resolve, once expanded, through a symlink into any of the above —
  a `deploy[].src` that is itself a symlink is refused outright, and every
  resolved deploy target is re-checked against its own physical
  (symlink-resolved) location immediately before the write.

This denylist is exactly why `register:` had to exist as a separate,
engine-routed mechanism — a manifest-driven module can never `deploy:` its
way into shell-loader-visible territory, by design.

Enforced by the sync engine at runtime (D75), not only by `validate.sh`.

## Deploy modes, lifecycle and yield_to

A `deploy[]` entry says what a module provides. What happens on a given host is core's decision, made from the entry, the host's policy, and what's actually on disk (docs/decisions-log.md D81). In every mode, core never removes or overwrites something it didn't put there, never re-creates a file the user deleted, and never discards a change the user (or their tools) made — unless the user has chosen `follow` for that file or runs an explicit command, and then it backs the change up first.

### `mode: copy` (default)

The file (or every file under a directory `src`) is copied to `dest`. `lifecycle` says what kind of file it is:

| `lifecycle`         | Meaning                                                         | Default host behaviour                                                                              |
| ------------------- | --------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| `managed` (default) | An opinionated default the user may adopt, edit, or replace.    | Kept current while unedited. Once edited, never touched; the user is told when the default changes. |
| `seed`              | A starting point meant to be edited — a template, a knobs file. | Created once if absent, never updated.                                                              |
| `generated`         | Fully generated, no user content expected.                      | Always refreshed; an edited copy is backed up first. `force: true` means this.                      |

### `mode: link`

`dest` is a symlink to the file inside the module's snapshot, through `<module>/current`, so it follows every update. A directory `src` links each file individually.

### `mode: link_tree`

`src` must be `.`. `dest` is one symlink to `<module>/current` — the whole module, following every update. This is the workbench meaning of the dotfiles-era mode; the "develop in place in a git clone" half doesn't carry over, because workbench keeps no git working tree on a user's machine (docs/architecture.md principle 6). To develop in place, keep your own clone at `dest`; core treats it as yours.

For both linked modes: a link is core's only while it points into that module's own state; anything else at `dest` — a real file or directory, or a symlink the user made — is the user's. A linked `dest` exposes the snapshot, so anything a tool writes there (a plugin manager's lock file, say) changes the snapshot. Core detects that at the next update and holds that entry at its current version until the user chooses what to do (`wb files resolve`) — the rest of the module still updates. If a tool routinely writes into its config directory, `mode: copy` avoids the question entirely.

### `yield_to`

The other places the same tool reads its config from:

```yaml
- src: files/vimrc
  dest: ~/.vimrc
  yield_to: [~/.vim/vimrc, ~/.config/vim/vimrc]
```

If any of them exists when `dest` doesn't, the user already has their own config and core leaves the entry alone. If the user later opts in to the module's version (`wb files use`), core moves those files aside — so the tool finds only one config — and `wb files restore` puts them back. Because core can move what's at these paths, each must pass the full dest validation above, denylist included.

Older cores ignore `lifecycle` and `yield_to`, and keep their previous behaviour for each mode.

## `layers`

A module's contribution to a config file the user already owns (docs/decisions-log.md D82). Instead of delivering a whole `~/.gitconfig`, a module ships a file of its own, and core adds one marked block to the user's file that includes it — placed so the user's own settings win.

```yaml
layers:
  - tool: gitconfig # required: gitconfig | ssh_config | tmux.conf | vimrc
    src: files/gitconfig # required: a file in this module
    position: under # optional: under (default) | over
    adopt: [files/legacy/x] # optional: legacy content core removes on first apply
```

| Field      | Rules                                                                                                                                                                                                                                 |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tool`     | One of core's adapters (below). A module names an adapter; it never names a target path.                                                                                                                                              |
| `src`      | Safe relative path; must exist in the repo as a regular file, not a symlink (D75).                                                                                                                                                    |
| `position` | `under` (default) — the user's content wins. `over` — the block's content wins; only for content that records the user's _own_ choices made through module functions (workbench-git's per-project identities), never module opinions. |
| `adopt`    | Flow-form list of files, each a safe relative path to a regular file. Lines an older version of the module wrote into the user's file from a hook; core removes them on the layer's first apply, after backing the whole target up.   |

At most one entry per (`tool`, `position`). Valid in `version: 1` and `version: 2` manifests alike (D46); older cores ignore the key. Modules using it declare `core_api: ">=1.6 <2.0"`.

### Adapters

| Adapter      | Candidate targets, in the tool's load order                                         | Target when none exists                                            | `under`                   | `over` | Validated with                                  |
| ------------ | ----------------------------------------------------------------------------------- | ------------------------------------------------------------------ | ------------------------- | ------ | ----------------------------------------------- |
| `gitconfig`  | `~/.gitconfig` only                                                                 | `~/.gitconfig`                                                     | top                       | bottom | `git config --file <target> --includes --list`  |
| `ssh_config` | `~/.ssh/config` only                                                                | `~/.ssh/config` (600, in a 700 `~/.ssh`)                           | bottom, after `Match all` | top    | `ssh -F <target> -G workbench-validate.invalid` |
| `tmux.conf`  | `~/.tmux.conf`, `$XDG_CONFIG_HOME/tmux/tmux.conf`, `~/.config/tmux/tmux.conf`       | `~/.config/tmux/tmux.conf` if `tmux -V` ≥ 3.1, else `~/.tmux.conf` | top                       | bottom | —                                               |
| `vimrc`      | `~/.vimrc`, `~/.vim/vimrc`, `$XDG_CONFIG_HOME/vim/vimrc` (or `~/.config/vim/vimrc`) | `~/.vimrc`                                                         | top                       | bottom | —                                               |

The target is the first candidate that exists, and stays that file once core has recorded it. `gitconfig` never targets `~/.config/git/config`: when `~/.gitconfig` is absent, `git config --global` writes into the XDG file, so the user's own settings would land inside workbench's file. git, tmux and vim keep the last value they read, so `under` goes at the top; ssh keeps the first, so its `under` block goes at the bottom.

The block holds an absolute-path include of `<module>/current/<src>`, so every update flows through without rewriting it:

```
# >>> workbench git/gitconfig under >>>
# Managed by workbench (wb files status). Put your settings outside this block.
[include]
	path = "/home/me/.local/share/workbench/modules/git/current/files/gitconfig"
# <<< workbench git/gitconfig under <<<
```

`ssh_config` uses `Include "<p>"` (with `Match all` above it in an `under` block, since an `Include` after a `Host` block is scoped to that host), `tmux.conf` `source-file -q "<p>"`, `vimrc` an `if filereadable(...) | execute 'source' ... | endif` line with `"` markers. A vimrc core creates also gets vim's `defaults.vim`, which creating a vimrc would otherwise switch off. A path containing a quote, a backslash or a newline is refused.

### `adopt`

Raw files — no comment lines. For `gitconfig`, each line is `<key> <value>`, removed with `git config --fixed-value --unset-all` in both the `~/` and the expanded `$HOME/` form (git ≥ 2.30). For the other adapters the file is one contiguous block, removed where its lines match exactly (trailing whitespace trimmed, `~/` and `$HOME/` equal), along with one blank line directly above it. Anything that still matches afterwards is warned about and left alone.

### Compatibility

A core that doesn't know an adapter, or a position, skips that layer with a warning and syncs everything else, so a module can adopt a future adapter without breaking hosts on an older core. `lib/manifest/validate.sh` treats both as errors.

## `services`

A module's request for per-user background services: a command that runs at login, or when a file or directory changes (docs/decisions-log.md D137, **new in Core API 1.15**). Core installs them as user-level systemd units on Linux and launchd agents on macOS, and removes them again. Core decides every path and name; the module declares what runs and when; the user allows it per machine.

```yaml
# workbench.yml — a module with a background service
version: 2
branch: main
core_api: ">=1.15 <2.0"
services:
  - name: build # required
    command: ["bin/awsconfd", "build", "--quiet"] # required, argv form
    watch: [~/.aws/config.d] # optional: run when this path changes
    at_login: true # optional: run at login (default false)
    platforms: [linux, macos] # optional (default: both)
```

Valid in `version: 1` and `version: 2` manifests alike (D46). Like `register:`, it is honoured only when the manifest declares `core_api`, and a module that uses it declares `core_api: ">=1.15 <2.0"`.

| Field       | Rule                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `name`      | Required. `^[a-z0-9]+(-[a-z0-9]+)*$`, unique within the manifest. No `--`, which keeps the `--` in a unit name unambiguous.                                                                                                                                                                                                                                                                                                       |
| `command`   | Required. A flow list, non-empty. `command[0]` is a safe relative path (no leading `/`, no `..`) to a regular, executable file in the repo, not a symlink. Every element, and the module's own `current` path, uses only `A-Z a-z 0-9 . _ / : = @ + -`: nothing that needs quoting in a unit file or a plist. That excludes `%` and `$` (systemd specifiers and expansion), whitespace, quotes, `,`, `\|` and XML metacharacters. |
| `watch`     | A flow list of paths, each starting `~/`, in that character set, with no `..`, `.`, empty or trailing-`/` segment. Not checked against the deploy denylist: watching writes nothing. Core never creates a watched path.                                                                                                                                                                                                           |
| `at_login`  | `true` or `false` (default `false`).                                                                                                                                                                                                                                                                                                                                                                                              |
| `platforms` | A flow list containing only `linux` and `macos`. Default: both.                                                                                                                                                                                                                                                                                                                                                                   |
| (entry)     | At least one of `watch` and `at_login: true`: a service with no trigger is an error. An unknown key is an **error** in `lib/manifest/validate.sh` and is ignored with a warning at sync time, so a module written for a later core still syncs on this one.                                                                                                                                                                       |

`command`, `watch` and `platforms` are read in flow form only, as `hooks.post_deploy.command` is. The validator compares what it reads (with `yq`) with what core's own reader reads, and fails if they differ.

**Names, never from the manifest.** For a module registered as `<module>` (its name must itself match `^[a-z0-9]+(-[a-z0-9]+)*$`, else it gets no services and core says why):

- systemd: `workbench--<module>--<service>.service`, plus `workbench--<module>--<service>.path` when `watch` is set, in `${XDG_CONFIG_HOME:-~/.config}/systemd/user/`.
- launchd: label `com.workbench.<module>.<service>`, file `~/Library/LaunchAgents/com.workbench.<module>.<service>.plist`.

**Unit content.** The service is `Type=oneshot`, runs `<module current dir>/<command[0]> <args…>` (the logical `…/modules/<module>/current/…` path, never a snapshot), has `WORKBENCH_MODULE_NAME` and `WORKBENCH_MODULE_DIR` in its environment, and sets `NoNewPrivileges=yes` and `RestrictSUIDSGID=yes`. `watch` becomes `PathChanged=` lines in a `.path` unit; `at_login` becomes `WantedBy=default.target`. On macOS, `watch` is `WatchPaths`, `at_login` is `RunAtLoad`, and output goes to `<module dir>/services/<service>.log`. Core runs `systemctl --user daemon-reload` once per sync, then `enable --now` for the `.path` unit and `enable` (no `--now`) for the service when `at_login`.

**Ownership.** The first line of a unit (the XML comment after the declaration, for a plist) is `# Managed by workbench-core: module <module>, service <service>.` Core writes or removes a file only if it is absent or carries that marker for the same module and service. Anything else at the path is skipped with a warning and left alone. A file is rewritten only when its content differs.

**Consent.** Services run module code unattended, so they are opt-in per machine, like hooks, with one difference: consent is bound to the **definition** (name, command, triggers), not the commit, so new code behind an approved service needs no new approval, as with `register.shell` code. A changed definition does. `wb add <name> <url> --allow-services` and `wb services enable <name>` are the consent; `wb update` and `wb track` in a terminal ask about a changed definition; a background sync leaves the installed units as they are, sets `SERVICES_PENDING` and says so. See [state-schema.md](state-schema.md) for the `sync.conf` keys.

**No service manager.** With no `systemctl`, or no user bus (containers, CI, WSL without systemd), or no `launchctl`, core writes nothing, logs one line per sync, and leaves any units installed earlier as they are. It never fails the module's sync.

**Teardown.** `wb remove` and `wb uninstall` remove a module's services. `wb load disable` and `wb sync disable` don't touch them.

**Not in this version:** `interval` and timers, debounce, socket activation, system-level units, a per-user override of `watch` paths.

## Hook contract

`hooks.post_deploy` runs after a successful sync+deploy cycle for this
module, gated by **both** the manifest declaring it and the machine's own
`allow_hooks: true` for this module (set via `wb add --allow-hooks` or
machine-side state) — an ungated hook declaration is a no-op, not an error.

- `command` must be a list (argv form), never a bare string — a string
  would be silently word-split.
- `command[0]` is resolved relative to the module's deployed source tree
  and must exist in the repo at validation time.
- `run_on: changed` (default) fires when the module's tracked ref moved or a
  deploy action actually changed something this cycle, or on the module's
  very first successful sync. `always` fires unconditionally, every cycle.
  `initial` fires only on the module's first successful sync, ever.
- `timeout` (seconds, default 300) is enforced with `timeout`/`gtimeout` if
  available; a hook without either running is a logged, non-fatal warning.
- A hook's exit code is recorded but never fails the module's own sync —
  see [tracking-spec.md](tracking-spec.md) §Resilience.
- **Consent is bound to a commit** (`docs/decisions-log.md` D76):
  `HOOKS_APPROVED_SHA` records the commit whose hook the user last
  approved. A **scheduled** sync runs the hook only when the current
  `RESOLVED_SHA` matches; otherwise it defers (`HOOKS_PENDING=true`,
  logged) rather than running a hook — or hook-read file — the user
  never saw. An **interactive** sync (`wb add`, `wb update`, `wb track`)
  runs a deferred or changed hook: it prompts for approval on a real
  terminal (`wb add`'s own `--allow-hooks` flag is itself the consent,
  so it never prompts), and records the approved commit. This means a
  `run_on: changed` hook can wait for the next interactive `wb update`
  after an unattended adoption — a deliberate trade-off, not a bug.

See `docs/guide/module-authoring.md` for the full hook environment (env vars
exposed to a running hook) and a reference hook skeleton.

## The compatibility boundary

`services:` is additive (D137): a core older than 1.15 ignores the key, as it ignores any unknown top-level key, so a manifest that declares it still syncs there and simply gets no services. A module that needs them declares `core_api: ">=1.15 <2.0"`, and an older core then holds it on its current release. The validator is strict where the sync engine is lenient: it rejects an unknown key inside a `services[]` entry, which the engine would only warn about.

The additive approach above covers everything currently in scope. A genuine
break would only be needed for something like changing `dest` validation
semantics incompatibly, making `register:` mandatory, or supporting multiple
manifests per repo. `version: 2` is now spoken for by the filename change
above (docs/decisions-log.md D46), so a future genuine break would need
`version: 3` — see docs/architecture.md §5.4. Nothing today requires this.

## Validating your manifest

```sh
lib/manifest/validate.sh [path/to/manifest]
```

With no path, the validator discovers a manifest in the current directory
using the same precedence as the sync engine (see
[Manifest filenames & discovery](#manifest-filenames--discovery) above).

Requires [mikefarah/yq v4](https://github.com/mikefarah/yq#install) — a
developer-time dependency only; nothing on the hot/timer sync path depends
on `yq` (see `lib/manifest/parse.sh`, which reads the same manifest with
plain `awk`). On Ubuntu/Debian, `python3-yq` can shadow the real binary
under the same `yq` name — it is a completely different (jq-wrapper) tool
with no compatible CLI surface; `lib/manifest/validate.sh` detects and
rejects it rather than producing confusing parse errors.
