# Contributing to workbench-core

`workbench-core` is a single-maintainer project today (Graham Watts,
[@GingerGraham](https://github.com/GingerGraham)) but it's public and
contributions — issues, discussion, PRs — are welcome. This doc is the
condensed, practical version of the rules; the reasoning behind them
lives in [`docs/architecture.md`](docs/architecture.md), which is the
source of truth if the two ever disagree.

## Before you start

Read [`docs/architecture.md`](docs/architecture.md) — especially the
[`docs/decisions-log.md`](docs/decisions-log.md) it points to from §12
— before proposing anything that touches repo structure, the manifest
schema, or the sync engine. Something you're about to
propose may already be a settled (or deliberately rejected) decision;
if it is, argue for reopening it rather than re-litigating it from
scratch.

A handful of things are non-negotiable regardless of how a change is
framed:

- **Bash 3.2 compatibility** for everything under `bin/`, `lib/`,
  `bootstrap.sh`, and `tests/` — macOS ships Bash 3.2 by default and
  this project targets it directly. No associative arrays
  (`declare -A`), no `${var,,}`/`${var^^}`, no `mapfile`/`readarray`.
  Use an indexed array plus a registration/getter function pair
  instead — see `lib/core/version.sh`'s `_WB_SCRIPT_VERSIONS` handling
  for the pattern this codebase already uses. `.github/scripts/**` is
  the one exception: it runs only on GitHub-hosted `ubuntu-latest`
  runners and is free to use Bash 4+ features (see that directory's own
  header comments) — though by convention it still avoids associative
  arrays, for consistency rather than necessity.
- **No `git` in the production distribution path.** `bootstrap.sh` and
  the sync engine resolve and fetch via the GitHub API and a tarball —
  never a clone. `git` is reserved for this repo's own developer
  checkout (see below) and for private-repo/`branch:`-tracked modules,
  which shallow-clone-and-discard rather than persist a working tree.
- **Engine-computed destinations.** A module — or a change to core
  itself — never gets to specify where its own registered shell content
  lands. See `docs/architecture.md` principle 1 and `lib/manifest/validate.sh`'s
  rejection of a `dest` on `register.shell[]` entries.
- **One generalised engine.** Core is "module zero," not a special
  case. A capability that only core can trigger, with every other
  module hitting a hardcoded branch to skip it, is the wrong shape —
  extend the engine so core is just the first caller.
- **Manifest changes stay additive.** `.dotfiles-sync.yml version: 1`
  must stay backward-compatible, forever. `version: 2` —
  `workbench.yml`/`workbench.yaml`/`wb.yml`/`wb.yaml` — is the preferred
  name for new/migrating repos, same field set; see
  `docs/decisions-log.md` D46.
- No Windows/PowerShell support — out of scope by design.

## Dev setup

Use a real `git clone`, not `bootstrap.sh` — this is the one case
meant to track a persistent, incrementally-pulled checkout
(`docs/architecture.md` §9.6):

```sh
git clone https://github.com/GingerGraham/workbench-core.git
cd workbench-core
./bin/wb install
```

`wb install` detects the `.git` checkout and registers core with
`TRACK_MODE=branch:<your current branch>` — the same dev-tracking path
`wb dev`/`wb track --branch` gives every other module. Your clone is
where you edit; workbench fetches its own copy of the branch you're on,
so the files appear twice on disk. That's expected, not a bug
(`docs/architecture.md` §9.6).

## Making a change

### Commit messages

Every commit is [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>[(<scope>)][!]: <subject>

[optional body]

[BREAKING CHANGE: <description>]
```

- `type` is one of `feat` (minor bump), `fix`/`perf` (patch bump), or
  `refactor`/`docs`/`test`/`chore`/`ci`/`build` (no version effect).
- A `!` right after `type`/`scope`, or a `BREAKING CHANGE:` footer,
  forces **major** regardless of `type`.
- Leave `scope` off unless auto-detection would bump the wrong file —
  the full scoping rules (explicit file-path scope, the literal `core`
  scope) are in [`docs/release-process.md`](docs/release-process.md).
- A commit that touches a registered file (anything under `bin/`,
  `lib/`, or `bootstrap.sh`) with an unparseable type fails
  `pr-check.yml` — fix it with `git commit --amend` or an interactive
  rebase before the PR is reviewed, not after.

### CHANGELOG

Add an entry to `CHANGELOG.md`'s `## [Unreleased]` section, under the
[Keep a Changelog](https://keepachangelog.com/) heading it belongs
under (`### Added`, `### Fixed`, etc.), in the same PR that makes the
change. This isn't optional for anything user-facing: `release.yml`
refuses to cut a release if a real version bump is pending but
`[Unreleased]` is still empty — deliberately, since that emptiness is
the signal someone forgot the entry, not something the pipeline should
paper over. If a release landed on `main` after you branched, check
that your entry still sits under `[Unreleased]` before you push; a clean
merge doesn't prove it. See
[`docs/release-process.md`](docs/release-process.md#the-changelog-discipline).

### Tests

```sh
.github/scripts/ci/run-tests.sh
```

runs every `tests/check-*.sh` suite and prints the same OK:/FAIL:
summary CI does — safe to run locally, no GitHub Actions context
needed. Add or extend a suite when you change behaviour; the existing
suites are plain bash, numbered checks, no framework — match that
style rather than introducing one.

### Lint

```sh
shopt -s globstar
shellcheck bin/wb bootstrap.sh lib/**/*.sh tests/*.sh .github/scripts/**/*.sh
```

Runs at full severity, no `.shellcheckrc`. If a warning is a
known-safe idiom (the codebase's own `cond && ok || fail` pattern, for
instance), suppress it inline with `# shellcheck disable=` at the site,
matching the existing annotation convention — don't relax severity or
add a `.shellcheckrc` to make a warning go away.

### Bash 3.2 compatibility

Covered above under "Before you start" — repeated here because it's
the single most common way a PR fails after otherwise looking fine.
`tests/check-bash32-compat.sh` catches some violations mechanically but
isn't exhaustive.

### zsh special parameters

Code that `lib/loader.sh` sources into the user's shell may run under zsh.
In zsh a function's local variable keeps the special meaning of a parameter
with the same name: `local path` is tied to `PATH`, so assigning to it
empties `PATH` until the function returns, and every command after that is
"not found". Don't declare `path`, `status`, `argv`, `fpath`, `cdpath`,
`manpath`, `pipestatus` or the other names listed in
`tests/check-zsh-special-locals.sh` as locals in `lib/loader.sh`,
`lib/loader-select.sh`, `lib/sync/state.sh`, `lib/modules/origin.sh`,
`lib/modules/policy.sh` or `lib/core/`; use `repo_path`, `file_path` and the
like. The suite fails on one, and a line can opt out with
`# wb-allow-zsh-special`. Code that only runs under `wb` (bash) isn't
covered.

## Documentation

`docs/guide/` is the user guide. It's written for people using
workbench, and it's also published on
[shelltools.pro](https://shelltools.pro/products/shell-scripting/workbench/).
Everything else under `docs/`, and `contracts/`, is for people working
on workbench or writing modules.

When you change the guide:

- Write for someone using workbench, not someone working on it. Say what
  a command does for them, not how it's built.
- No decision numbers (`D…`), no internal function or file names, and no
  links to `docs/architecture.md`, `docs/decisions-log.md`,
  `docs/release-process.md`, `contracts/`, `tests/` or source files. The
  pointers to the module authoring guide and this file in
  `docs/guide/README.md` are the only exceptions.
- Link between guide pages with relative links. Link to anything outside
  `docs/guide/` with an absolute
  `https://github.com/GingerGraham/workbench-core/...` URL, so links
  still work where the guide is published.
- Plain, literal language, short sentences and short paragraphs. Address
  the reader as "you".
- A change that adds or changes a `wb` command or a user-facing flag
  updates `docs/guide/commands.md` in the same PR.

`docs/guide/module-authoring.md` is for people writing modules, so it
can name Core API functions and variables, manifest fields, and the
scripts and workflows module authors use, and it links to `contracts/`
(by absolute URL) as the full reference. The other rules still apply.

The issue forms in `.github/ISSUE_TEMPLATE/` are read by the same people
as the guide, so the same rules apply to them, with every link an
absolute URL. `module_proposal.yml` is for module authors and has the
same exception as `module-authoring.md`.

Why something was built the way it was belongs in `docs/architecture.md`
and `docs/decisions-log.md`. The guide says what happens, not why.

## Opening a PR

`main`'s branch ruleset requires a PR (no direct pushes), signed
commits, linear history, and passing status checks. The
[PR template](.github/PULL_REQUEST_TEMPLATE.md) walks through the
checklist above — fill it in rather than deleting it. `pr-check.yml`
enforces the commit-format rule automatically; everything else is
checked by a human (currently just Graham) at review time.

### Release candidates

A merge to `main` that carries a `feat`, `fix`, `perf` or `!` is
released straight away. To let people try a change first, cut a release
candidate from your branch when you open the PR:

1. Merge `main` into your branch, and run the stale-base check in
   [`docs/release-process.md`](docs/release-process.md#the-changelog-discipline).
   A branch that would release as a version that is already out can't
   have a candidate.
2. Title the PR with the type of your branch's highest-severity commit,
   and `!` if any commit is breaking. The candidate's version comes from
   your commits, and the release's from the title, so a mismatch is
   refused.
3. Open the PR as a **draft**, and write "Pending" under "Release
   candidate" in the description.
4. Start the candidate: `gh workflow run release-candidate.yml --ref
   <your-branch>`, or **Actions → Release candidate → Run workflow** on
   your branch. It checks first that the branch can have a candidate,
   which takes seconds, then runs the full CI on every platform, then
   publishes `vX.Y.Z-rc.N` as an immutable pre-release.
5. The workflow comments the candidate and its link on your PR. Copy the
   link into "Release candidate", newest first.
6. Testers run `wb track core --rc` (or `wb track <module> --rc` in a
   module repository). After a change that needs testing again, cut
   another candidate; each one counts up (`-rc.2`, `-rc.3`).
7. Once a candidate has been tried, mark the PR ready for review. Merging
   it releases `vX.Y.Z`, and everyone on `--rc` moves to it by themselves.

A PR that wouldn't release (`docs`, `chore`, `ci`, `test`, `refactor`,
`build`) opens as a normal PR, with "None: nothing here releases".

`workbench-core` cuts its own candidates the same way modules do, with
`.github/workflows/release-candidate.yml`: run it on your branch, and it runs
core's full CI on every platform, then publishes `vX.Y.Z-rc.N` as an immutable
pre-release and comments it on your PR. Testers run `wb track core --rc`.
Module repositories carry a caller instead, in
[`docs/module-repo-standards.md`](docs/module-repo-standards.md#commit-ci-and-release-workflows).
See [`docs/release-process.md`](docs/release-process.md#release-candidates-docsdecisions-logmd-d188)
for what the workflow does.

## Questions

Open an issue — the
[bug report](.github/ISSUE_TEMPLATE/bug_report.yml) and
[feature request](.github/ISSUE_TEMPLATE/feature_request.yml)
templates cover the common cases.
