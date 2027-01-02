# Module repo standards

The files, CI and release workflows every `workbench-*` module repo
carries, and the canonical content `workbench-template` is snapshotted
from. This is maintainer material. For writing a module, see the
[module authoring guide](guide/module-authoring.md).

When any of the content below needs to change, edit it here first,
then propagate it to every module repo and to `workbench-template`,
not the other way round.

## Creating a module repository

Before the first release, turn on **immutable releases** in the repository's
settings, then apply the tag rulesets from core with
`.github/scripts/ecosystem/apply-release-tag-rulesets.sh --apply <repo>`
(`docs/decisions-log.md` D181). `wb` adopts an official module's `latest`
release only once GitHub reports it as immutable, and only the release App
may create `v*` tags. `module-release-finalize.yml` fails a release that
isn't immutable.

## Commit, CI and release workflows

Every module repo's `.github/workflows/ci.yml` is a thin caller of
`workbench-core`'s reusable `module-ci.yml` (`docs/decisions-log.md`
D40). What it checks is in the module authoring guide's
[Testing your manifest](guide/module-authoring.md#testing-your-manifest)
section.

Commit messages are gated by a second thin workflow,
`.github/workflows/pr-check.yml` (`uses:
GingerGraham/workbench-core/.github/workflows/module-pr-check.yml@main`):
every commit on the PR must parse as a Conventional Commit
(`<type>[(scope)][!]: <subject>`) — module repos have no per-file
version-registration convention to gate on selectively, so this applies to
every commit, no exceptions.

Release automation (`.github/workflows/release.yml` /
`release-finalize.yml`, thin callers of `module-release.yml` /
`module-release-finalize.yml`) mirrors core's own propose-PR-then-finalize
release pipeline, but bumps only your repo's overall version/tag — module
repos have no per-file script version to bump individually.

A sixth thin caller, `.github/workflows/release-candidate.yml`, lets someone
cut a release candidate from a pull request's branch (D188). It is a
`workflow_dispatch` workflow that runs three jobs in order. `check` calls
`module-release-candidate.yml` with `check_only: true`, which runs the
checks that can refuse a candidate and publishes nothing, so a refusal
comes in seconds rather than after a CI run. `ci` runs the module's full
CI; `platforms` is left out on purpose, so a candidate runs every
platform. `candidate` calls `module-release-candidate.yml` again to
publish, running the same checks first. Every `uses:` line pins the same
`workbench-core` tag, one from a release that carries the reusable
workflow. `check` and `candidate` read the branch's open pull request, to
compare its title with the commits, so they need `pull-requests: read`.
Only `candidate` gets the release App's key.
Add the file to `workbench-template` as well, so new modules start with it.
Canonical content, with `<module>` and the core tag filled in:

```yaml
name: Release candidate

# By hand, from a pull request's branch: Actions tab, or
#   gh workflow run release-candidate.yml --ref <branch>
on:
  workflow_dispatch:

permissions:
  contents: read

jobs:
  check:
    permissions:
      contents: read
      pull-requests: read
    uses: GingerGraham/workbench-core/.github/workflows/module-release-candidate.yml@<core tag>
    with:
      check_only: true

  ci:
    name: ci
    needs: check
    permissions:
      contents: read
    uses: GingerGraham/workbench-core/.github/workflows/module-ci.yml@<core tag>
    with:
      module_name: <module>

  candidate:
    needs: ci
    permissions:
      contents: read
      pull-requests: read
    uses: GingerGraham/workbench-core/.github/workflows/module-release-candidate.yml@<core tag>
    secrets:
      RELEASE_APP_PRIVATE_KEY: ${{ secrets.RELEASE_APP_PRIVATE_KEY }}
```

Dependabot's grouped core-workflow PR (D109) merges itself through a fifth
thin caller, `.github/workflows/dependabot-automerge.yml`, which calls
`module-dependabot-automerge.yml`. It acts only on the `workbench-core`
group, never on a major core release, and only when `main`'s ruleset
requires status checks. See `workbench-core`'s `docs/decisions-log.md` D145.

Each module repo's own thin `release.yml` also carries a
`workflow_dispatch` trigger (`bump_type`: patch/minor/major, optional
`reason`), passed straight through to the reusable `module-release.yml`'s
own `bump_type`/`reason` inputs — see `workbench-core`'s
`docs/release-process.md#manual-releases-workflow_dispatch` and
`docs/decisions-log.md` D67 for the full mechanics (a floor on the
computed severity, never a downgrade; the CHANGELOG gate still applies in
full). The trigger itself has to be declared in each module's own
workflow file — `workflow_call` doesn't inherit triggers — so a new
module scaffolded from `workbench-template` should carry it from the
start; check `workbench-template`'s own `release.yml` is current before
assuming a fresh module already has it.

That `release.yml` also passes `platforms: linux` on its `ci` job. The PR
that brought the code to `main` already ran every platform, so the run on
`main` runs lint, the scans and the Linux jobs only (`docs/decisions-log.md`
D167, D178). The line needs a `module-ci.yml` pin from the release that
added the `platforms` input; an older pin fails at parse time. Keep every
`workbench-core` pin in the repo on one tag.

```yaml
  # Lint, scans and the Linux jobs only: the PR that brought the code to main
  # ran every platform (workbench-core docs/decisions-log.md D167, D178).
  ci:
    name: ci
    needs: guard
    if: needs.guard.outputs.proceed == 'true'
    permissions:
      contents: read
    uses: GingerGraham/workbench-core/.github/workflows/module-ci.yml@<core tag>
    with:
      module_name: <module>
      platforms: linux
```

The module's `ci.yml` passes no `platforms`: its scope job decides, and a
pull request that changes only documentation (a release PR included) runs
Linux only.

## Module documentation

Every module documents itself for the people using it, in a layout
`wb module docs` can serve in the shell and GitHub can render
(`docs/decisions-log.md` D132, D149). `workbench-template`'s `README.md`
is snapshotted from the skeleton at the end of this section. The writing
rules are in the canonical module [`CONTRIBUTING.md`](#contributingmd)
under "Documentation".

### Layout

```text
README.md                 landing page: what, why, install, quick start, concepts in brief, guide map
docs/<topic>.md           one page per concept or task. Each one is a 'wb module docs <module> <topic>' topic
docs/reference.md         every function, alias, installer, setting and file the module provides
docs/upgrading.md         only if the module has migration notes from older versions
docs/dev/*.md             design notes, internals, interfaces for other modules. Not a topic, not published
```

- Topic filenames: lowercase letters, digits and `-` only, starting with a letter or digit. Core ignores anything else.
- `docs/dev/` is a subdirectory, so core never lists it as a topic (it only reads `docs/*.md`). It's the only place D-numbers, Core API names and design rationale may appear.
- No `HELP.md`. `wb module docs <module>` shows the README, which is now the landing page.
- `workbench-ai` is the exception: no `docs/tools.md` or `docs/reference.md`. Its installers are covered in the README, and `docs/` holds only the Context guides.

### README (landing page)

Sections, in this order. Target 150 lines or fewer. Put depth in `docs/`, not here.

1. `# workbench-<name>`, then one paragraph saying what the module is for, in the reader's terms.
2. `## Why use it`: 3–6 bullets, each naming a problem the module solves.
3. `## Install`: `wb add <name>`. Say it needs only workbench-core, which bundles include it, and link to the core guide's [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md).
4. `## Quick start`: the shortest path to something useful, as commands with one-line comments.
5. `## What it does`: one `###` per concept, 2–5 sentences each, ending with a link to its page.
6. `## Guides`: a table with columns `Page`, `Read it when`, `In the shell` (`wb module docs <name> <topic>`).
7. `## Works with`: the other modules this one pairs with, and what each pairing gives you. Absolute links.
8. `## Requirements`.
9. `## Working on this module`: links to `CONTRIBUTING.md`, `CHANGELOG.md`, `SECURITY.md` and `docs/dev/` if it exists.

The README is also printed in a terminal by `wb module docs`, so: no HTML, no badges, no images, and no tables wider than about 100 columns where you can avoid it.

### Concept pages (`docs/<topic>.md`)

Use the parts that apply, in this order:

1. Title, then one sentence on what the page covers.
2. **The problem.** Why you'd want this, in a concrete situation. ("You work for two clients from one laptop and commit to both from the same GitHub account…")
3. **How it works.** The mechanism at user level: what file gets written, what the tool reads, in what order. Define each term the first time it appears, in one sentence (`includeIf`, subkey, `sec#`, TOFU, PCR, `IdentityAgent`). Text trees and short config excerpts are fine.
4. **Walkthrough.** Real commands, in order, with the output or check that shows each step worked.
5. **Commands.** Every command in this area: arguments, options and examples. Each command is documented in full here, once. `reference.md` gives it one line and links here.
6. **Files and undoing it.** What's created or changed, what's yours to edit, and how to opt out or reverse it.
7. **Related.** Links to the pages in this module and others that someone on this page will likely need next.

### `docs/reference.md`

Every module except ai has one. Sections:

- **Functions**: grouped as in the concept pages. One line each, with the usage line and a link to where it's explained.
- **Aliases**: every alias, with what it runs and when it's defined (platform, or the tool that must be installed). Build the list from every `workbench_alias_define` call in `shell/`, and conditional `alias` lines. For systematic sets, such as iac's `tf*`/`otf*`/`hctf*`/`tg*`, use one table: suffix by prefix.
- **Installers**: name, what it installs, how it's verified, and a link to where the details live. Keep every verification statement the current README makes. You can move them, but don't drop or soften any.
- **Settings**: every variable the module reads with a default that a user may set (`${VAR:-…}` in `shell/`, plus installer environment variables). Columns: name, default, effect, where to set it (`settings.sh` or `overrides/<module>.sh`).
- **Files**: everything the module creates or changes on disk, who owns it, and whether updates touch it. This replaces the README "File ownership" tables, rewritten in user terms.

### README skeleton

`workbench-template`'s `README.md` carries this above its "Using this
template" divider.

````markdown
# workbench-__MODULE_SHORT__

<!-- TODO: one paragraph — what this module is for, in the reader's terms. -->

## Why use it

<!-- TODO: 3–6 bullets, each a problem this module solves. -->

## Install

Needs [workbench-core](https://github.com/GingerGraham/workbench-core) only.

```sh
wb add __MODULE_SHORT__
```

New to workbench? Start with [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md).

## Quick start

<!-- TODO: the shortest useful path, as commands with one-line comments. -->

## What it does

<!-- TODO: one ### per concept, 2–5 sentences, ending with a link to its docs/ page. -->

## Guides

| Page | Read it when | In the shell |
|---|---|---|
| [Reference](docs/reference.md) | You want every command, alias, installer and setting. | `wb module docs __MODULE_SHORT__ reference` |

## Works with

<!-- TODO: other modules this one pairs with, and what the pairing gives you. Absolute links. -->

## Requirements

<!-- TODO -->

## Working on this module

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [SECURITY.md](SECURITY.md).
````

## Agent instructions for module repos

Every `workbench-*` module repo carries the same four agent-instruction
files, ported from this repo's own topology (`docs/decisions-log.md`
D32, D58): `AGENTS.md` is the canonical, tool-agnostic entry point;
`CLAUDE.md` is a one-line `@AGENTS.md` import (Claude Code doesn't
auto-discover a root `AGENTS.md`); `.github/copilot-instructions.md` is
a maintained duplicate (Copilot's various surfaces don't uniformly
discover the root file either); and
`.claude/skills/conventional-commits/SKILL.md` is a module-scoped skill
covering this repo's own Conventional Commit grammar and PR-title
rules.

Module repos need neither a second `.github/instructions/*.instructions.md`
split (that exists in `workbench-core` only because core carries its own
`.github/scripts/**`, which is bash-4+-exempt — module repos check
core's scripts out at CI-time instead of committing anything
script-shaped locally) nor local relative doc links (a module's
`AGENTS.md` points at `workbench-core`'s docs on GitHub, since those
docs live in a different repo).

This section is the single source of truth for the four templates
below — when their content needs to change, edit it here first, then
re-propagate to all eleven module repos, not the other way round.
`<module>` is literal placeholder text a module author replaces with
the repo's own short name (`git`, `gpg`, `ssh`, `shell`, `cloud`, `iac`,
`containers`, `security`, `ai`, `devtools`, `desktop`).

### `AGENTS.md` (repo root)

````markdown
# Agent instructions — workbench-<module>

This file is the canonical, tool-agnostic entry point for any AI coding
agent working in this repo — Claude Code reads it via `CLAUDE.md`'s
`@AGENTS.md` import, GitHub Copilot discovers it directly as a
repository-root `AGENTS.md`. Keep this file itself short; anything
substantial belongs in the docs it points to.

This is a `workbench` ecosystem module — it's meaningless standalone.
It exists to be installed by `workbench-core`'s `wb add <module>`.

## Read first

- [`workbench-core`'s `docs/architecture.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/architecture.md) —
  full design rationale, repo topology, and rollout plan. Read this
  before proposing or making anything that touches this module's
  manifest schema or how it integrates with the sync engine.
- [`workbench-core`'s `docs/decisions-log.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/decisions-log.md) —
  check before proposing anything that touches repo structure or the
  manifest schema. Log a new decision there (never rewrite an existing
  one) rather than letting an implementation drift from what's
  documented.
- [`workbench-core`'s module authoring guide](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/module-authoring.md) —
  the manifest contract: what `register:`, `deploy:`, and `hooks:` in
  this repo's manifest can and can't do, and what `workbench-core`'s
  reusable `module-ci.yml` "add to core" check (called from this repo's
  own `.github/workflows/ci.yml`) actually verifies.
- [`workbench-core`'s `docs/module-repo-standards.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/module-repo-standards.md) —
  the canonical content of this repo's agent-instruction, governance,
  CI and release files. Change them there first, then propagate here.
- [`README.md`](README.md) — what this module actually installs/gives
  you.
- [`.claude/skills/conventional-commits/SKILL.md`](.claude/skills/conventional-commits/SKILL.md) —
  read before writing any commit message or PR title in this repo.

## Non-negotiables

These hold regardless of how a request is phrased — flag back rather
than silently reinterpreting one of these away:

- **Bash 3.2 compatible**: everything under `shell/`, `hooks/`,
  `tests/`. No associative arrays, no `${var,,}`/`${var^^}`, no
  `mapfile`.
- **Destinations are always engine-computed by `workbench-core`** —
  this module's manifest never specifies where its own registered
  content lands. Don't add a `dest`-style field.
- **No `git` assumed at runtime** — this module is fetched as an
  immutable tarball snapshot, same as core; `git` is a developer-only
  convenience, never a production dependency.
- **Never run a tool that may be missing without checking first** — in
  anything sourced at shell start, in getters and in availability
  predicates, check with `command -v <tool> &>/dev/null` before running
  `<tool>`, including `--version` probes and `$(<tool> …)` captures. A
  missing command goes to the distro's command-not-found handler, and
  Fedora's asks the user to install the package on every shell start;
  `2>/dev/null` doesn't stop it. Module CI fails on any such call. See
  `workbench-core`'s `docs/guide/module-authoring.md`, "Never run a tool
  that may be missing".
- **Conventional Commits on every commit, and the PR title itself
  must also parse as one** — this repo squash-merges PRs; see the
  skill file above before writing either.
- **A `CHANGELOG.md` `[Unreleased]` entry for anything user-facing** —
  `release.yml` refuses to cut a release with an empty one.
- **No Windows/PowerShell support** — out of scope by design, same as
  `workbench-core`.
- `README.md` and `docs/*.md` are user documentation, readable in the
  shell through `wb module docs` and published outside GitHub. Follow
  `CONTRIBUTING.md` "Documentation": no decision numbers, Core API names
  or design history in them (those go in `docs/dev/`), links out of the
  repo are absolute, and a change to a function, alias, installer or
  setting updates `docs/reference.md` in the same change.

## Pull requests and release candidates

A pull request that would release gets a release candidate, and opens as
a draft until the candidate has been tested. It "would release" when its
title's type is `feat`, `fix` or `perf`, or it carries `!`. The full
steps are in [`CONTRIBUTING.md`](CONTRIBUTING.md#release-candidates):

1. Merge `main` into the branch first. A branch that would release as a
   version that is already out can't have a candidate.
2. Give the PR title the type of the branch's highest-severity commit,
   with `!` if any commit is breaking. The workflow refuses a mismatch.
3. Open the PR as a draft, with "Pending" under "Release candidate".
4. Run `gh workflow run release-candidate.yml --ref <branch>`, and wait
   for it (`gh run watch`). It runs the full CI first.
5. The workflow comments the candidate's link and
   `wb track <module> --rc` on the PR. Copy the link into "Release
   candidate", newest first. If the run fails, put the run's link and the
   reason there, and fix it.
6. Cut another candidate after any push that needs testing again.
7. Leave the PR as a draft. A person marks it ready once they have tried
   the candidate. Don't mark it ready or merge it unless you're asked to.

If you can't start the workflow, say so in the PR and in your reply, with
the command for a person to run. A PR that wouldn't release opens as a
normal PR, with "None: nothing here releases". So does any PR while
`main` has no `.github/workflows/release-candidate.yml`, with "None: this
repository can't cut candidates yet". Release and Dependabot PRs are
opened by automation and stay as they are.
````

### `CLAUDE.md` (repo root) — identical to core's, no module-specific content at all

````markdown
Canonical agent instructions for this repo live in `AGENTS.md` — this
file exists only so Claude Code auto-loads it as project memory.

@AGENTS.md
````

### `.github/copilot-instructions.md` — adapted duplicate of `AGENTS.md`

````markdown
# Copilot instructions — workbench-<module>

Adapted from `AGENTS.md` at the repo root — same content, with this
file's own preface and its relative links path-adjusted for its
location under `.github/`. Copilot's various surfaces (CLI, coding
agent, Chat, code review) don't uniformly discover a root `AGENTS.md`,
so this is a deliberate, maintained duplicate — see `workbench-core`'s
`docs/decisions-log.md` D32 and D58. `AGENTS.md` is always the
canonical, current version; if the two ever disagree, update this file
to match it rather than treating the drift as acceptable.

This is a `workbench` ecosystem module — it's meaningless standalone.
It exists to be installed by `workbench-core`'s `wb add <module>`.

## Read first

- [`workbench-core`'s `docs/architecture.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/architecture.md) —
  full design rationale, repo topology, and rollout plan. Read this
  before proposing or making anything that touches this module's
  manifest schema or how it integrates with the sync engine.
- [`workbench-core`'s `docs/decisions-log.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/decisions-log.md) —
  check before proposing anything that touches repo structure or the
  manifest schema. Log a new decision there (never rewrite an existing
  one) rather than letting an implementation drift from what's
  documented.
- [`workbench-core`'s module authoring guide](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/module-authoring.md) —
  the manifest contract: what `register:`, `deploy:`, and `hooks:` in
  this repo's manifest can and can't do, and what `workbench-core`'s
  reusable `module-ci.yml` "add to core" check (called from this repo's
  own `.github/workflows/ci.yml`) actually verifies.
- [`workbench-core`'s `docs/module-repo-standards.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/module-repo-standards.md) —
  the canonical content of this repo's agent-instruction, governance,
  CI and release files. Change them there first, then propagate here.
- [`README.md`](../README.md) — what this module actually
  installs/gives you.
- [`.claude/skills/conventional-commits/SKILL.md`](../.claude/skills/conventional-commits/SKILL.md) —
  read before writing any commit message or PR title in this repo.

## Non-negotiables

These hold regardless of how a request is phrased — flag back rather
than silently reinterpreting one of these away:

- **Bash 3.2 compatible**: everything under `shell/`, `hooks/`,
  `tests/`. No associative arrays, no `${var,,}`/`${var^^}`, no
  `mapfile`.
- **Destinations are always engine-computed by `workbench-core`** —
  this module's manifest never specifies where its own registered
  content lands. Don't add a `dest`-style field.
- **No `git` assumed at runtime** — this module is fetched as an
  immutable tarball snapshot, same as core; `git` is a developer-only
  convenience, never a production dependency.
- **Never run a tool that may be missing without checking first** — in
  anything sourced at shell start, in getters and in availability
  predicates, check with `command -v <tool> &>/dev/null` before running
  `<tool>`, including `--version` probes and `$(<tool> …)` captures. A
  missing command goes to the distro's command-not-found handler, and
  Fedora's asks the user to install the package on every shell start;
  `2>/dev/null` doesn't stop it. Module CI fails on any such call. See
  `workbench-core`'s `docs/guide/module-authoring.md`, "Never run a tool
  that may be missing".
- **Conventional Commits on every commit, and the PR title itself
  must also parse as one** — this repo squash-merges PRs; see the
  skill file above before writing either.
- **A `CHANGELOG.md` `[Unreleased]` entry for anything user-facing** —
  `release.yml` refuses to cut a release with an empty one.
- **No Windows/PowerShell support** — out of scope by design, same as
  `workbench-core`.
- `README.md` and `docs/*.md` are user documentation, readable in the
  shell through `wb module docs` and published outside GitHub. Follow
  `CONTRIBUTING.md` "Documentation": no decision numbers, Core API names
  or design history in them (those go in `docs/dev/`), links out of the
  repo are absolute, and a change to a function, alias, installer or
  setting updates `docs/reference.md` in the same change.

## Pull requests and release candidates

A pull request that would release gets a release candidate, and opens as
a draft until the candidate has been tested. It "would release" when its
title's type is `feat`, `fix` or `perf`, or it carries `!`. The full
steps are in [`CONTRIBUTING.md`](../CONTRIBUTING.md#release-candidates):

1. Merge `main` into the branch first. A branch that would release as a
   version that is already out can't have a candidate.
2. Give the PR title the type of the branch's highest-severity commit,
   with `!` if any commit is breaking. The workflow refuses a mismatch.
3. Open the PR as a draft, with "Pending" under "Release candidate".
4. Run `gh workflow run release-candidate.yml --ref <branch>`, and wait
   for it (`gh run watch`). It runs the full CI first.
5. The workflow comments the candidate's link and
   `wb track <module> --rc` on the PR. Copy the link into "Release
   candidate", newest first. If the run fails, put the run's link and the
   reason there, and fix it.
6. Cut another candidate after any push that needs testing again.
7. Leave the PR as a draft. A person marks it ready once they have tried
   the candidate. Don't mark it ready or merge it unless you're asked to.

If you can't start the workflow, say so in the PR and in your reply, with
the command for a person to run. A PR that wouldn't release opens as a
normal PR, with "None: nothing here releases". So does any PR while
`main` has no `.github/workflows/release-candidate.yml`, with "None: this
repository can't cut candidates yet". Release and Dependabot PRs are
opened by automation and stay as they are.
````

### `.claude/skills/conventional-commits/SKILL.md`

Identical across all eleven modules — no `<module>` substitution needed
anywhere in this file.

````markdown
---
name: conventional-commits
description: Use before writing any commit message or PR title in this module repo. Covers Conventional Commit grammar, why the PR title matters (squash-merge), and what type maps to what version-bump severity.
---

# Conventional Commits & PR titles — workbench module repos

This repo's release pipeline (its own thin `.github/workflows/release.yml`,
calling `workbench-core`'s reusable `module-release.yml` and
`.github/scripts/module-release/`) parses every commit and the PR title
as a Conventional Commit and takes the highest severity of any commit
since the last tag. There's a single overall module version — no
per-file versions, no `core` scope (those are `workbench-core`-only
concepts; see `workbench-core`'s `docs/decisions-log.md` D40).

## Type → severity

| `type` | Severity | Notes |
|---|---|---|
| `feat` | minor | |
| `fix`, `perf` | patch | |
| `refactor`, `docs`, `test`, `chore`, `ci`, `build` | none | informational only, no version effect |
| any type + `!` after type/scope, or a `BREAKING CHANGE:` footer | major | overrides the type's own severity |

Scope is optional and, unlike `workbench-core`, unvalidated — there's no
registered-file list to check it against. Omit it unless it genuinely
clarifies the subject.

## The PR title matters as much as the commit message

This repo squash-merges every PR. GitHub's squash commit message is the
PR *title*, not any individual commit's message — so the title needs
`type[(scope)][!]: subject` grammar too. A perfectly-formatted commit
inside a badly-titled PR still lands on `main` unparseable, and that
merge's severity is silently dropped — no version bump, no release, for
a real change. This repo's own `.github/workflows/pr-check.yml`
(`commit-format` job, calling `workbench-core`'s reusable
`module-pr-check.yml`) catches this before merge; don't rely on it
as the first time you check the title.

## Before opening the PR

- [ ] Every commit follows `type[(scope)][!]: subject`.
- [ ] The PR title itself is a valid Conventional Commit header.
- [ ] `CHANGELOG.md`'s `[Unreleased]` section has an entry for anything
      user-facing — the release workflow refuses to cut a release with
      an empty one.
- [ ] If the title's type releases (`feat`, `fix`, `perf` or `!`), it
      matches the branch's highest-severity commit, the PR opens as a
      draft, and a release candidate is cut from the branch
      (`CONTRIBUTING.md`, "Release candidates"). The candidate's version
      comes from the commits and the release's from the title.

Full mechanics live in `workbench-core`'s `docs/release-process.md` and
`docs/decisions-log.md` (D40, D47, D57, D188, D189).
````

## Guard scripts every module repo carries

Four scripts in `tests/` fail CI on shell patterns that work in a quick
test and break on a user's machine or a CI runner (D110, D124, D157, D165).
Each is carried byte-for-byte by `workbench-core`, `workbench-template` and
every module repo, so module CI's "structural tests" job runs them on
ubuntu and macOS (ubuntu only for a documentation-only PR and on `main`):

| Script | Fails on |
|---|---|
| `tests/check-no-bare-alias.sh` | an `alias` defined without `workbench_alias_define`, which replaces one the user already had |
| `tests/check-no-bare-cd.sh` | a `cd` that is not `builtin cd`, or an `ls` that is not `command ls`, which run the host's own aliases |
| `tests/check-no-local-in-loop.sh` | a bare `local` inside a loop, which zsh prints |
| `tests/check-no-echo-pipe-grep-q.sh` | `echo` or `printf` piped into `grep -q`, which fails at random under `pipefail` |

When one of these changes, edit it in core first, then copy it unchanged to
every module repo and to `workbench-template`. A repo that has none of the
directories a script scans is fine: missing paths are skipped. Adding a
guard here means a repo that still has the pattern fails CI until it is
fixed, so the copy and the fixes go in one PR.

## Governance files for module repos

Every `workbench-*` module repo carries the same seven repo-governance
files, ported from this repo's own topology (`docs/decisions-log.md`
D31, D60): `.github/PULL_REQUEST_TEMPLATE.md`, three
`.github/ISSUE_TEMPLATE/*` files (`bug_report.yml`,
`feature_request.yml`, `config.yml`), `.github/CODEOWNERS`,
`CONTRIBUTING.md`, and `SECURITY.md`.

Three differences from core's own versions, not oversights:

- **No `module_proposal.yml`.** Proposing a brand-new `workbench-*`
  module is a decision about `workbench-core`'s own catalog — it
  belongs on core's tracker, not any individual module repo's.
- **`CONTRIBUTING.md` has no commit-scope section.** Core's own
  `CONTRIBUTING.md` documents a `scope` naming convention because core
  has per-file registered-script versions a scope can disambiguate
  (`docs/decisions-log.md` D40). A module repo has a single overall
  version and no such registered-file list — there's nothing for a
  scope to disambiguate, so the module version omits the convention
  entirely rather than describing a validation that doesn't exist.
- **`SECURITY.md`'s trust-boundary section is scoped down.** Core's
  version documents the sync engine's own trust boundaries (no `git`
  in production, SSH deploy keys, engine-computed destinations, path
  rejection) because core *is* that engine. A module's `SECURITY.md`
  points at core's `SECURITY.md` for those and instead documents only
  what's specific to the module itself: that `hooks.post_deploy` is
  opt-in per machine (`--allow-hooks`) and that its registered shell
  content can't declare a `dest` outside its own snapshot namespace.

This section is the single source of truth for the seven templates
below — when their content needs to change, edit it here first, then
re-propagate to every module repo and `workbench-template`, not the
other way round. `<module>` is literal placeholder text a module author
replaces with the repo's own short name (`ai`, `cloud`, `containers`,
`desktop`, `devtools`, `distro`, `git`, `gpg`, `iac`, `security`,
`shell`, `ssh`). Two of the templates below (`bug_report.yml`,
`SECURITY.md`'s "Automated PR checks" section) are close cousins of
core's own equivalents rather than identical — see each template's
surrounding note.

Two path lists below (the PR template's `shellcheck` line and
`CONTRIBUTING.md`'s Bash-3.2 note) assume a module repo has `shell/`,
`hooks/`, and `tests/` directories, matching `workbench-core`'s own
`module-ci.yml` lint job (which globs `shell/**/*.sh hooks/*.sh` —
`tests/*.sh` is deliberately excluded from shellcheck, run instead
under "structural tests"). Adjust a specific repo's copy if its layout
genuinely differs — don't carry that assumption forward silently. The
PR template's `shellcheck` line uses `find shell hooks -name '*.sh'
-exec shellcheck {} +` rather than `module-ci.yml`'s own
`shell/**/*.sh` glob: `**` needs Bash's `globstar` enabled (which
`module-ci.yml` does via `shopt -s globstar` before it globs, running
on a modern Actions-runner Bash) and isn't available in Bash 3.2 at
all, so a contributor pasting the glob form into their own shell can
silently shellcheck fewer files than CI does, or nothing at all — a
correctness gap `find` doesn't have (caught by automated review during
the ten-repo batch rollout). Drop `hooks` from the `find` invocation
for a repo with no `hooks/` directory.

The issue forms are read by people using the module, so they follow
the user-documentation rules in the module `CONTRIBUTING.md`
"Documentation" section: plain words, no function, manifest or Core API
names, and absolute links.

The "Which part of the module?" list in `bug_report.yml` and
`feature_request.yml` is the one part of the forms each module writes
for itself. Build it from the README's guide table, in the same order:
usually one option per guide page, leaving out Reference and
Upgrading. Add "Aliases" if the module defines any. End with
"Documentation", "This repository's CI and releases" and "Something
else". Keep the two forms' lists identical, and update them in the same
PR that adds or removes a guide page.

### `.github/PULL_REQUEST_TEMPLATE.md`

````markdown
## Summary

<!-- What does this change do, and why? -->

## Related

<!-- Issue link, and/or the workbench-core docs/decisions-log.md decision
     this implements or requires. Leave blank if neither applies. -->

## Release candidate

<!-- For a PR that would release (feat, fix, perf or !): open it as a draft,
     cut a candidate from this branch, and list it here, newest first, e.g.
     "[v1.4.0-rc.1](<release link>), wb track <module> --rc". The candidate
     workflow comments the link on this PR. Otherwise write "None: nothing
     here releases", or "None: this repository can't cut candidates yet".
     See CONTRIBUTING.md, "Release candidates". -->

## Type of change

- [ ] `feat` — new capability (minor bump)
- [ ] `fix` / `perf` — bug fix or performance fix (patch bump)
- [ ] `refactor` / `docs` / `test` / `chore` / `ci` / `build` — no version effect
- [ ] Breaking change (`!` after type, or a `BREAKING CHANGE:` footer)

## Checklist

- [ ] Every commit follows Conventional Commits, and the **PR title**
      itself parses too — this repo squash-merges, and
      `module-pr-check.yml`'s `pr-title-format` job fails the PR
      otherwise. See [`CONTRIBUTING.md`](../CONTRIBUTING.md).
- [ ] If this is user-facing, `CHANGELOG.md`'s `## [Unreleased]` has a
      new entry under the right heading — `release.yml` refuses to cut
      a release with an empty one.
- [ ] `tests/check-*.sh` pass locally, if this module has any, and a
      new/updated suite exists if behaviour changed.
- [ ] `find shell hooks -name '*.sh' -exec shellcheck {} +` is clean.
- [ ] Everything under `shell/`, `hooks/`, `tests/` stays Bash 3.2
      compatible — see [`CONTRIBUTING.md`](../CONTRIBUTING.md#bash-32-compatibility).
- [ ] If this touches repo structure, the manifest schema, or the sync
      engine, `workbench-core`'s
      [`docs/decisions-log.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/decisions-log.md)
      has been checked for an existing decision.
- [ ] `README.md` and `docs/` updated if behaviour changed, and
      `docs/reference.md` if a function, alias, installer or setting
      changed.

## How was this tested?

<!-- Manual steps, or "covered by tests/check-whatever.sh" -->
````

### `.github/ISSUE_TEMPLATE/bug_report.yml`

Adapted from core's own version. It asks for `wb status`, which shows
this module's version and core's in one paste, since a module bug can
come from either side.

````yaml
name: Bug report
description: Something in workbench-<module> doesn't work the way you expected
title: "[Bug]: "
labels: ["bug"]
body:
  - type: markdown
    attributes:
      value: |
        Thanks for reporting this.

        If the problem is with installing, updating or loading workbench itself, rather than with this module's commands, check workbench-core's [troubleshooting guide](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/troubleshooting.md) first. If that doesn't help, [report it on workbench-core](https://github.com/GingerGraham/workbench-core/issues/new/choose) instead.
  - type: dropdown
    id: area
    attributes:
      label: Which part of the module?
      description: Pick the closest. "Something else" is fine.
      # Replace these with this module's own parts, in the README's guide order:
      # usually one per guide page (not Reference or Upgrading), then Aliases if
      # the module defines any, then the last three below. Plain words, no
      # function or manifest names. Keep both forms' lists identical.
      options:
        - Commands and aliases
        - Installers (wb tools install)
        - Documentation
        - This repository's CI and releases
        - Something else
    validations:
      required: false
  - type: textarea
    id: what-happened
    attributes:
      label: What happened?
      description: What you ran, what you expected, and what you got instead.
    validations:
      required: true
  - type: textarea
    id: repro
    attributes:
      label: Steps to reproduce
      description: The commands you ran, in order. Leave this empty if it happened by itself, for example when a shell started.
    validations:
      required: false
  - type: textarea
    id: logs
    attributes:
      label: Output
      description: |
        Paste what the command printed. For more detail, run `export WORKBENCH_DEBUG=true`, run the command again, then `unset WORKBENCH_DEBUG`.

        Remove anything private before you paste: names, email addresses, hostnames, key IDs and tokens.
      render: shell
    validations:
      required: false
  - type: textarea
    id: wb-status
    attributes:
      label: Output of wb status
      description: This shows your workbench-core version and the version of every module you have. If `wb` doesn't run, say so, and how far the install got.
      render: shell
    validations:
      required: true
  - type: dropdown
    id: os-family
    attributes:
      label: Operating system
      description: For WSL2 or a container, pick the distribution running inside it.
      options:
        - Fedora / RHEL family (Fedora, RHEL, CentOS Stream, Rocky, Alma)
        - Debian / Ubuntu family (Debian, Ubuntu, Linux Mint, Pop!_OS)
        - Arch family (Arch, Omarchy, Manjaro, EndeavourOS, CachyOS, Garuda)
        - SUSE family (openSUSE Tumbleweed or Leap, SLE)
        - Other Linux
        - macOS
    validations:
      required: true
  - type: input
    id: distro-version
    attributes:
      label: Distribution and version
      description: "`PRETTY_NAME` from `/etc/os-release`, or the output of `sw_vers` on macOS."
      placeholder: "Fedora Linux 43 (Workstation Edition)"
    validations:
      required: false
  - type: dropdown
    id: environment
    attributes:
      label: Where was it running?
      options:
        - Directly on the OS (physical machine or VM)
        - Container
        - WSL2
      default: 0
    validations:
      required: true
  - type: dropdown
    id: shell
    attributes:
      label: Shell
      description: The shell you ran the command in.
      options:
        - bash
        - zsh
        - Not run from a shell (a background update, a script or an IDE)
    validations:
      required: true
````

### `.github/ISSUE_TEMPLATE/feature_request.yml`

````yaml
name: Feature request
description: Suggest something workbench-<module> should do, or do differently
title: "[Feature]: "
labels: ["enhancement"]
body:
  - type: markdown
    attributes:
      value: |
        Say what you're trying to do. A rough idea is fine. You don't need a design.
  - type: dropdown
    id: area
    attributes:
      label: Which part of the module?
      description: Pick the closest. "Something else" is fine.
      # Replace these with this module's own parts, in the README's guide order:
      # usually one per guide page (not Reference or Upgrading), then Aliases if
      # the module defines any, then the last three below. Plain words, no
      # function or manifest names. Keep both forms' lists identical.
      options:
        - Commands and aliases
        - Installers (wb tools install)
        - Documentation
        - This repository's CI and releases
        - Something else
    validations:
      required: true
  - type: textarea
    id: problem
    attributes:
      label: What are you trying to do?
      description: What can't you do today, or what's awkward about how it works now?
    validations:
      required: true
  - type: textarea
    id: solution
    attributes:
      label: What would you like to happen?
      description: Describe it from your side, for example the command you'd run and what you'd see. Leave this empty if you're not sure.
    validations:
      required: false
  - type: textarea
    id: alternatives
    attributes:
      label: Anything you've tried or considered instead?
    validations:
      required: false
````

### `.github/ISSUE_TEMPLATE/config.yml`

````yaml
blank_issues_enabled: false
contact_links:
  - name: workbench-<module> documentation
    url: https://github.com/GingerGraham/workbench-<module>#readme
    about: What this module does and how to use it. In your shell, wb module docs <module> shows the same pages.
  - name: Troubleshooting workbench
    url: https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/troubleshooting.md
    about: Fixes for common problems installing, updating and loading workbench, whichever modules you have.
  - name: Report a problem with workbench itself
    url: https://github.com/GingerGraham/workbench-core/issues/new/choose
    about: For problems that aren't specific to this module, such as wb commands, updates or shell start.
````

**Do not add `module_proposal.yml`** — proposing a brand-new
`workbench-*` module belongs on `workbench-core`'s tracker, not an
individual module repo's.

### `.github/CODEOWNERS`

````
# Sole maintainer today — mirrors workbench-core's CODEOWNERS
# (docs/decisions-log.md D31/D33). This file exists so review requests
# are automatic and so a future collaborator's ownership boundaries are
# explicit and file-path-based rather than assumed. No branch ruleset on
# this repo requires Code Owner review yet, for the same reason core
# doesn't (D33) — a single owner can't satisfy a required-reviewer rule
# for their own PR.

* @GingerGraham
````

### `CONTRIBUTING.md`

````markdown
# Contributing to workbench-<module>

This is a `workbench` ecosystem module — it doesn't stand alone. It's
installed into a machine via `workbench-core`'s `wb add <module>`. Full
design rationale lives in `workbench-core`'s
[`docs/architecture.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/architecture.md)
and [`docs/decisions-log.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/decisions-log.md)
— check both before proposing anything that touches this module's
manifest schema or how it integrates with the sync engine.

## Non-negotiables

- **Bash 3.2 compatible** — see [below](#bash-32-compatibility).
- **Destinations are always engine-computed by `workbench-core`** — this
  module's manifest never specifies where its own registered content
  lands. Don't add a `dest`-style field to `register.shell[]` entries.
- **No `git` assumed at runtime** — this module is fetched as an
  immutable tarball snapshot; `git` is a developer-only convenience.
- **No Windows/PowerShell support** — out of scope by design, same as
  `workbench-core`.

## Dev setup

This repo isn't installed standalone. To develop against your own
working branch, from a machine that already has `workbench-core`
installed:

```sh
git clone https://github.com/GingerGraham/workbench-<module>.git
cd workbench-<module>

# if not already registered on this machine:
wb add <module>

# point this module's tracking at your working branch:
wb dev <module>
# — or directly:
wb track <module> --branch <your-branch>
```

`wb dev`/`wb track --branch` fetches a **separate**, independently
synced snapshot of your branch — your own editing clone and
workbench's fetched snapshot are two copies on disk by design, not
drift. See `workbench-core`'s `docs/architecture.md` §9.6.

## Making a change

### Commit messages

Every commit is [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>[!]: <subject>

[optional body]

[BREAKING CHANGE: <description>]
```

- `type` is one of `feat` (minor bump), `fix`/`perf` (patch bump), or
  `refactor`/`docs`/`test`/`chore`/`ci`/`build` (no version effect).
- A `!` right after `type`, or a `BREAKING CHANGE:` footer, forces
  **major** regardless of `type`.
- No `scope` convention here — unlike `workbench-core`, this repo has no
  per-file registered-script version to bump individually, so there's
  nothing for a scope to disambiguate.
- This repo squash-merges PRs, and the **PR title itself** must also
  parse as Conventional Commits — `module-pr-check.yml`'s
  `pr-title-format` job fails the PR otherwise.

### CHANGELOG

Add an entry to `CHANGELOG.md`'s `## [Unreleased]` section, under the
[Keep a Changelog](https://keepachangelog.com/) heading it belongs
under, in the same PR that makes the change. `release.yml` refuses to
cut a release if a real version bump is pending but `[Unreleased]` is
still empty.

### Documentation

`README.md` and `docs/*.md` are user documentation. `wb module docs`
prints them in the shell and they're published outside GitHub. For the
layout, see the
[Module documentation](https://github.com/GingerGraham/workbench-core/blob/main/docs/module-repo-standards.md#module-documentation)
section of `workbench-core`'s `docs/module-repo-standards.md`.

These rules extend the "Documentation" section of `workbench-core`'s
`CONTRIBUTING.md`:

- **Write for someone using the module.** Explain why before how. Say what a command does for them, not how it's built.
- **Plain, literal language.** Short sentences and short paragraphs. Address the reader as "you". British spelling, matching core.
- **Nothing from design or history in `README.md` or `docs/*.md`.** That means:
  - no D-numbers;
  - no `ARCHITECTURE.md`, `decisions-log`, `contracts/` or "principle N";
  - no Core API function or variable names (`workbench_alias_define`, `_wb_layers_settle`, `WORKBENCH_PROMPT_SET`);
  - no manifest field names (`register:`, `overrides_src`, `layers:`, `deploy:`);
  - no `workbench-precursor`, `dotfiles`, Ansible or `host_vars` history;
  - no decision dates such as "2026-10 decision".

  Replace a dated decision with a plain statement of what happens, for example "Nothing checks this script's contents. Its project publishes no signature or checksum." The material itself moves to `docs/dev/`, the only place D-numbers, Core API names and design rationale may appear.
- **Safety statements survive the rewrite.** Keep their full meaning, with every condition attached:
  - what runs as root;
  - what is downloaded unverified;
  - what a checksum does and doesn't prove;
  - opt-ins such as `WORKBENCH_ALLOW_AUR` and `WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN`, and why each is off by default;
  - threat models (TPM2-only unlock, the multiplexing window, an exported token being readable by child processes);
  - anything that is never touched or never deleted.

  Cut words around them, never the statement.
- **Behaviour comes from the code, not the old README.** Before writing about a function, read it. Where the README and the code disagree, write what the code does and flag the mismatch in the PR.
- **Links:**
  - Within a module, use relative links.
  - To another module or to core, use absolute `https://github.com/GingerGraham/workbench-<x>/blob/main/...` URLs.
  - To core, link to `docs/guide/` pages only, never `docs/architecture.md`, `docs/decisions-log.md` or `contracts/`.
  - `docs/dev/` may link anywhere.
- **Consistent example names in every module:**
  - Contexts: `Personal` and `Acme`.
  - Providers: `GitHub` and `AzureDevOps`.
  - Emails: `you@example.com` and `you@acme.example`.
  - Key IDs: obviously fake hex such as `0xABCD1234EF567890`.
  - Projects base: `~/Projects`.
- **Standalone wording:** "Needs workbench-core only." Never "meaningless standalone".

A change that adds, removes or changes a function, alias, installer or setting updates `docs/reference.md` and the concept page for it in the same PR.

### Tests

If this module has a `tests/` suite, run its `check-*.sh` scripts
directly before pushing — `module-ci.yml` runs the same suite on
`ubuntu-latest` and `macos-latest`. A pull request that changes only
documentation, and every run on `main`, runs `ubuntu-latest` only.
Validate the manifest with
`lib/manifest/validate.sh` from a `workbench-core` checkout (or let CI
do it for you).

### Release candidates

A merge to `main` that carries a `feat`, `fix`, `perf` or `!` is
released straight away. To let people try a change first, cut a release
candidate from your branch when you open the PR:

1. Merge `main` into your branch. A branch that would release as a
   version that is already out can't have a candidate.
2. Title the PR with the type of your branch's highest-severity commit,
   and `!` if any commit is breaking. The candidate's version comes from
   your commits and the release's from the title, so a mismatch is
   refused.
3. Open the PR as a **draft**, and write "Pending" under "Release
   candidate" in the description.
4. Start the candidate: `gh workflow run release-candidate.yml --ref
   <your-branch>`, or **Actions → Release candidate → Run workflow** on
   your branch. It runs this module's full CI on every platform, then
   publishes `vX.Y.Z-rc.N` as an immutable pre-release.
5. The workflow comments the candidate and its link on your PR. Copy the
   link into "Release candidate", newest first.
6. Testers run `wb track <module> --rc`, and `wb track <module> --latest`
   to go back. After a change that needs testing again, cut another
   candidate; each one counts up (`-rc.2`, `-rc.3`).
7. Once a candidate has been tried, mark the PR ready for review. Merging
   it releases `vX.Y.Z`, and everyone on `--rc` moves to it by themselves.

A PR that wouldn't release (`docs`, `chore`, `ci`, `test`, `refactor`,
`build`) opens as a normal PR, with "None: nothing here releases".

### Bash 3.2 compatibility

Everything under `shell/`, `hooks/`, `tests/` must run under Bash 3.2:
no associative arrays, no `${var,,}`/`${var^^}`, no `mapfile`. This
mirrors `workbench-core`'s own constraint — see its `CONTRIBUTING.md`
for the full rationale.
````

### `SECURITY.md`

Adapted from core's own version — see this section's preamble for why
the "Supported versions" and "Reporting a vulnerability" content is
near-identical while "Trust boundaries worth knowing about" is scoped
down to what's specific to a module rather than repeating the engine's
own trust boundaries.

````markdown
# Security policy

## Supported versions

Only the latest tagged release (the latest `vX.Y.Z` tag) is supported.
There are no maintained LTS branches.

## Reporting a vulnerability

**Please don't open a public issue for a security problem.** Use
GitHub's private vulnerability reporting instead: go to the
[Security tab](https://github.com/GingerGraham/workbench-<module>/security)
→ "Report a vulnerability". This opens a private advisory only visible
to the maintainer until it's resolved.

This is a solo-maintained project — response is best-effort, not
covered by an SLA, but security reports get triaged ahead of everything
else in the backlog.

## Trust boundaries worth knowing about

This module ships shell content (aliases, functions) and, where
declared, an `install-<tool>` function and a `hooks.post_deploy`
script — but it's `workbench-core`'s sync engine that actually fetches,
places, and sources any of it. The engine-level trust boundaries
(tarball-only production fetch, SSH deploy keys for private/
`branch:`-tracked modules, engine-computed destinations, `..`/
absolute-path rejection) live in `workbench-core`'s own
[`SECURITY.md`](https://github.com/GingerGraham/workbench-core/blob/main/SECURITY.md)
— report anything that breaks those there.

What's specific to this repo:

- **`hooks.post_deploy` only runs if the machine explicitly opted in**
  with `wb add <module> --allow-hooks` — an undeclared or ungated hook
  is silently a no-op. If you find a way for this module's hook to run
  without that flag, report it.
- **This module's registered shell content is confined to its own
  snapshot namespace** — it cannot declare a `dest` and land content
  anywhere else. If you find a manifest shape that escapes that, report
  it.

## Automated PR checks

Every pull request to this repo runs three automated checks before
merge, shipped from `workbench-core` so every module stays on the same
list:

- **Secrets** (gitleaks) — hardcoded credentials, tokens, keys.
- **Malware signatures** (clamav) — known-malicious content via ClamAV's
  signature database.
- **Dangerous shell patterns** — a maintained list of known-bad
  constructs (remote-pipe-to-shell, world-writable permissions, etc).
  Scans shell scripts of any extension (`.sh`, `.bash`, `.zsh`, anything
  with a shell shebang), `bin/`, `hooks/`, `shell/`, `files/`, CI
  workflow files and `*.conf`. ssh_config and gitconfig keys match in any
  letter case.

These run alongside shellcheck and this repo's own structural tests.

## Out of scope

This pipeline only runs against code in `workbench-core` and the eleven
canonical `workbench-*` module repos. It says nothing about modules
obtained from anywhere else — `workbench` has no community module
submission or validation pipeline (deliberately, for now).
````
