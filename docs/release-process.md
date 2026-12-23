# Release process

How `workbench-core` gets from a merged PR to a tagged release, a bumped
`VERSION`, and a GitHub Release — automatically, on every merge to `main`.
Mechanism lives in `.github/workflows/pr-check.yml`/`release.yml` and
`.github/scripts/release/`; this doc is the human-readable map. See
`docs/decisions-log.md` D27 and `architecture.md` §14 for the decision record.

## The three version concepts (recap)

`architecture.md` §6.1 and `docs/decisions-log.md` D18 have the full detail; the short version, since this
whole pipeline exists to move two of these three automatically:

- **Contract versions** (`CORE_API_VERSION`, `MANIFEST_SCHEMA_VERSION`,
  `STATE_SCHEMA_VERSION`) — unrelated to this pipeline. Bumped by hand,
  rarely, when the actual contract changes.
- **Release version** (`VERSION` at the repo root, `vX.Y.Z` tags) — what
  this pipeline bumps and tags. "The overall product version."
- **Script-local versions** (`_workbench_register_script_version` calls, one
  per operational file) — what this pipeline also bumps, per file, based on
  what actually changed. `wb version` shows the full list.

## Writing a commit that should bump something

Every commit that should influence a version bump follows Conventional
Commits:

```
<type>[(<scope>)][!]: <subject>

[optional body]

[BREAKING CHANGE: <description>]
```

- `type` is one of `feat` (minor), `fix`/`perf` (patch), or
  `refactor`/`docs`/`test`/`chore`/`ci`/`build` (no version effect —
  informational only).
- A `!` right after `type`/`scope`, or a `BREAKING CHANGE:` footer, forces
  **major** regardless of `type`.
- `scope`, if you give one, is either:
  - the exact repo-relative path of the one file this commit's bump
    applies to (`fix(lib/core/semver.sh): ...`) — use this when a commit
    touches several files but should only bump the one that actually
    changed behaviour (a comment-only edit to another file, say), or
  - the literal `core` (`feat(core): ...`) — see below.
- No `scope` at all → auto-detected: every registered file this commit's
  diff actually touches gets this commit's severity. This is the common
  case; reach for an explicit scope only when auto-detection would bump
  the wrong thing.
- An explicit `scope` that is neither a registered file's exact path nor
  `core` is **not** caught at PR time (`pr-check.yml` only checks
  Conventional Commit grammar) and is **not** a no-op — `compute-bumps.sh`
  logs a one-line warning and silently drops that commit's severity
  entirely, permanently, rather than falling back to auto-detection. A
  component-style scope that isn't an actual path (`tools`, `sync`, ...)
  is the easy way to hit this — see `docs/decisions-log.md` D42, a real
  incident. When unsure a scope resolves, omit it.
- A commit that touches a registered file but whose `type` doesn't parse
  fails `pr-check.yml` at PR time — fix it with `git commit --amend` or an
  interactive rebase before merging. If one somehow gets through anyway
  (an admin merge, say), `release.yml` logs a visible warning and simply
  doesn't count that commit toward any bump — it never blocks the release.
- **The PR title matters too.** This repo squash-merges every PR, and
  GitHub's default squash commit message uses the PR's *title* as the
  resulting commit's subject — not any of the PR's individual commit
  messages, which only survive in the squash commit's body. A PR whose
  every commit is correctly formatted can still land on `main` as a single
  unparseable commit if the PR title itself wasn't given a
  `type[(scope)][!]: subject` prefix — `pr-check.yml`'s "PR title format"
  job checks this at PR time, the same fail-loud-while-fixable principle
  as the per-commit check above. Give the PR itself a real Conventional
  Commit title, not just its commits. See `docs/decisions-log.md` D47 — the
  real incident (PR #46) this check exists to prevent from recurring.

### `core`-scoped commits: when to reach for one

`core` doesn't map to any file — it's a way to say "this merge is a
product-level decision, independent of which files happened to change."
Its severity feeds directly into the overall `VERSION` bump, on top of
whatever the per-file rollup already produces. Reach for it when the
*decision* is the release-worthy thing, not any one file's content — e.g.
declaring a new supported platform, a policy change that touches many
files equally, or a milestone that doesn't correspond to a single
component's behaviour change. For anything that's really about one file's
(or one component's) behaviour, use auto-detection or an explicit path
scope instead — `core` is the exception, not the default.

Since D55, `pr-check.yml` enforces this at PR time: a commit or PR title
scoped `core` that also touches a registered file fails the check
outright, rather than silently leaving that file on its old script-local
version.

## What happens on merge

`main`'s branch ruleset requires a pull request, signed commits, linear
history, and passing status checks — so the bump can't land as a direct
push, and D28 splits the mechanism into a propose step and a finalize step
accordingly.

On every push to `main` (i.e. every feature-PR merge), `release.yml`:

1. Runs `ci.yml` as a required first job, with `platforms: linux`: lint,
   the security scans and the Linux test suite. The macOS suite already
   ran on the feature PR that brought the code to `main`, and is not
   repeated (D167). A red `ci` run blocks the release outright, and
   this workflow never runs its own separate test pass.
2. Walks every commit since the last `vX.Y.Z` tag, computing the highest
   severity that applies to each registered file and to the `core` scope.
3. If nothing qualifies (severity `none` everywhere — a docs/chore-only
   merge, say), the workflow exits cleanly: no bump, no branch, no PR.
4. Otherwise: bumps each qualifying file's script-local version, bumps the
   overall `VERSION`, renames `CHANGELOG.md`'s `## [Unreleased]` heading to
   `## [<version>] - <date>` and inserts a fresh empty `## [Unreleased]`
   above it, commits all of that on a new `release/v<version>` branch
   (`chore(release): v<version>`), opens a PR from it against `main`, and
   enables auto-merge (squash).

That PR is opened using a dedicated GitHub App's installation token, not
`GITHUB_TOKEN` — a `GITHUB_TOKEN`-authored PR wouldn't trigger `ci.yml` at
all (GitHub doesn't cascade workflow triggers from `GITHUB_TOKEN`-driven
events), which would leave auto-merge waiting forever on a check that
never runs. On the release PR, `ci.yml`'s `ci scope` job runs
`.github/scripts/release/check-release-pr-diff.sh`; when the diff is
bump-only (`VERSION`, `CHANGELOG.md` and version lines), both platform
test jobs are skipped and report as passed (D167). Lint and the
security scans still run. A module repo's release PR changes only
`CHANGELOG.md`, so module CI treats it as a documentation-only PR and runs
Linux only (D178). Once they pass, GitHub merges the PR
itself — signing the merge commit, keeping history linear.

`release-finalize.yml` then picks up: triggered when a `release/v*` PR
against `main` closes merged, it tags the resulting squash-merge commit
`v<version>` and publishes a GitHub Release, using that PR's own
description (built by `release.yml`, listing every bumped file's old →
new version) as the release body — no bump recomputation, no duplicated
notes format.

The `chore(release):` commit-message prefix guards `release.yml` against
re-triggering its own bump computation when that squash-merge commit lands
back on `main`.

## Manual releases (`workflow_dispatch`)

`release.yml` also accepts a manual trigger, from the Actions tab or
`gh workflow run release.yml -f bump_type=<patch|minor|major> [-f reason=<text>]`.
This exists for releases that don't have anything to do with what
Conventional Commits since the last tag would compute — an operational
need to cut a release right now, at a bump level you choose yourself.

`bump_type` is a floor, not an override: the pipeline still walks every
commit since the last tag exactly as it does on a normal push, and takes
the higher of that computed severity and whatever you asked for. A manual
`patch` run against a `main` that already has a `feat:` commit pending
still ships a minor release — the commit history is a more reliable
signal than a dropdown selection, so this never quietly ships something
smaller than what's actually pending. It can, however, force a release
when nothing would otherwise qualify (severity `none`) — that's the main
reason to reach for it.

Per-file script-local version bumps are untouched by the override — only
the overall `VERSION` is floored. If no commit touched any registered
file, the resulting release PR has no per-file bump lines at all, the
same shape as a pure `core`-scoped commit.

The CHANGELOG discipline still applies whenever real qualifying commits
exist and were left undocumented — that case fails at `apply-bumps.sh`
exactly as an automatic release would. But when the manual floor is the
*sole* reason for the bump (severity was otherwise `none` — the main
reason to dispatch manually in the first place), there's genuinely
nothing else to describe: `apply-bumps.sh` auto-inserts a synthetic
`[Unreleased]` entry from your `reason` input (or a default
"no functional changes" note if you didn't give one) instead of failing.
No CHANGELOG pre-edit is needed before a purely operational dispatch.

Manual dispatch only runs from `main` — dispatching against any other ref
fails immediately in a `guard` job, before CI even starts, to stop a
release branch being cut from stale or divergent content.

See `docs/decisions-log.md` D67, D69.

## Release candidates (docs/decisions-log.md D188)

A merge to `main` that carries a `feat` or `fix` is released. A release
candidate is the way to put a change in front of testers first: a fixed,
immutable, CI-passed version they opt into, which hands them to the final
release when it lands.

- **Cut from a pull request's branch, never from `main`.** The workflow
  refuses `main`, because `main` releases on merge. Start it by hand, from
  the branch: `gh workflow run release-candidate.yml --ref <branch>`, or the
  Actions tab. GitHub offers a `workflow_dispatch` workflow only once the file
  is on the default branch.
- **Naming.** `vX.Y.Z-rc.N`. `X.Y.Z` is what the branch would release as,
  worked out the way the release does it (`compute-bump.sh`); `N` starts at 1
  and counts up for that `X.Y.Z` (`candidate-tag.sh`). A branch with nothing
  that would cause a release can't have a candidate.
- **Refused when the branch is behind** (D189). `compute-bump.sh` counts
  from the newest release in the branch's own history. If `main` has
  released since the branch was cut, that can be a version that is already
  out, and its candidates would sit below that release, where nobody on
  `--rc` is offered them. The workflow refuses any `X.Y.Z` that isn't above
  every release tag, and says to merge `main` into the branch.
- **Refused when the PR title disagrees** (D189). The candidate's version
  comes from the branch's commits; the release's comes from the PR title,
  because the PR is squash-merged. If the branch's open PR has a title
  whose severity differs (a `fix:` title on a branch with a `feat:` commit,
  or a breaking branch without `!`), testers could be left on a candidate
  whose release never comes, so the workflow refuses. With no open PR,
  nothing is compared.
- **Where the link goes.** The workflow comments the candidate, its release
  link and the `wb track` commands on the branch's open PR, and writes the
  same lines to the run's summary.
- **Checks first** (D190). The checks above run in a quick job before
  CI, so a refused run fails in seconds, not after the length of a CI run.
  They run again just before publishing, because another candidate can
  be published while CI runs. Module callers get this from a `check` job
  that calls `module-release-candidate.yml` with `check_only: true`; a
  caller without one still works, and is refused only after CI.
- **What is published.** The branch's head, tagged and released as an
  immutable GitHub **pre-release**, after the module's full CI (every
  platform) passes. No version file is bumped in the tree.
- **A merge is still what releases.** A candidate changes nothing about
  `main`, the release PR or the final tag. Release scripts ignore candidate
  tags when they look for the previous release.
- **Testers** run `wb track <name> --rc`, and `wb track <name> --latest` to
  go back. Hosts that don't opt in never see a candidate, including through
  `bootstrap.sh` and `core_ref`.
- **Drafts until tested** (D189). A PR that would release opens as a
  draft, with a candidate cut at the same time, and its "Release candidate"
  section lists each candidate, newest first. A person marks it ready once
  a candidate has been tried. A PR that wouldn't release opens as a normal
  PR. `CONTRIBUTING.md` "Release candidates" has the steps, and `AGENTS.md`
  the same rule for agents.
- **Core on a candidate.** `VERSION` in a candidate's tree still reads the
  release before it. When core itself follows a candidate, `wb version` and
  the first line of `wb status` add "(following vX.Y.Z-rc.N)".

Core cuts its own candidates with `.github/workflows/release-candidate.yml`,
which does what `module-release-candidate.yml` does, as a workflow of its own
rather than a reusable one. Its `check` job runs the refusals before CI; it
runs `ci.yml` with no `platforms`, so every platform runs; works out the version with core's `compute-bumps.sh`, with the same patch floor for module CI changes that `release.yml` applies (D80); goes
through the same `candidate-tag.sh` refusals; and runs the branch's own
scripts, which is what is being tested. `wb track core --rc` follows its
candidates. Publishing one is a `release: published` event, so `ecosystem.yml`
runs against the candidate.

## Releasing CI changes to modules

Every module repo's own thin `.github/workflows/{ci,pr-check,release}.yml`
calls core's reusable workflows (`module-ci.yml`, `module-pr-check.yml`,
`module-release.yml`, `module-release-finalize.yml`) pinned to a core
release tag — never `@main` (security review H3 tier 1;
`docs/decisions-log.md` D78). A change to `.github/` here therefore
doesn't reach any module until the next core release cuts a new tag for
those callers to update to. Dependabot proposes the bump automatically,
as one PR per module repo: each module's `.github/dependabot.yml` groups
every `GingerGraham/workbench-core/*` reference together, so the workflow
callers move to the new tag in a single merge
(`docs/decisions-log.md` D109).

That PR merges itself. Each module's `dependabot-automerge.yml` calls
`module-dependabot-automerge.yml`, which turns on squash auto-merge for the
`workbench-core` group only, and only for patch and minor core releases.
GitHub then merges once the required status checks pass. A major core
release, or any other Dependabot PR, waits for a manual merge. The merge
doesn't trigger the module's `release.yml`. A `chore(deps):` commit doesn't
release anything anyway (`docs/decisions-log.md` D145).

Changes under `.github/actions/**` or `.github/workflows/module-*.yml` —
the files module CI actually consumes from a core release — therefore
trigger a patch release automatically: on every push to `main`,
`release.yml` runs `.github/scripts/release/detect-module-ci-changes.sh`,
and if any of those paths changed since the last tag it applies the D67
severity floor (`patch`) even though no registered file changed
(`docs/decisions-log.md` D80). The `[Unreleased]` CHANGELOG discipline
below still applies; if it is empty, the D69 synthetic entry is inserted.

The D67 manual `workflow_dispatch` path remains the override, for cutting a
release of any other kind on demand or raising the severity.

## The CHANGELOG discipline

Nothing here writes changelog prose for you — it only renames the heading.
Keep filling in `## [Unreleased]` under the headings Keep a Changelog uses
(`### Added`, `### Fixed`, etc.) exactly as you do today, as part of the
same PR that makes the change. If a merge would produce a real version
bump but `[Unreleased]` is still empty, the release fails loudly, before
touching anything — that emptiness is the signal that someone forgot to
write the changelog entry, not something the pipeline can paper over.

### Stale-base check (docs/decisions-log.md D115)

Writing the entry isn't enough. The release PR (`chore(release): vX.Y.Z`)
renames `[Unreleased]` to the new version heading and inserts a fresh
empty one, so a branch cut before that PR merged has a CHANGELOG hunk
written against a file that no longer has that shape. Git merges such a
hunk without a conflict and can place it under the version that was just
released. `[Unreleased]` is then empty, the entry claims a change that
release doesn't contain, and the next release fails the gate above. This
happened with #194 (a `fix:` branched before v2.26.1, merged after).

Run this before opening the PR, and again before any later push:

```sh
git fetch origin main
git log --oneline HEAD..origin/main -- CHANGELOG.md
```

A `chore(release)` line in that output means a release landed after you
branched. Merge `origin/main` into your branch (rebase only if the branch
is yours alone), then check the result, not the diff:

```sh
sed -n '/^## \[Unreleased\]/,/^## \[[0-9]/p' CHANGELOG.md
```

Your entry must sit between the `## [Unreleased]` heading and the first
version heading. If `git log` printed nothing, the same `sed` command is
still a cheap last look.

After the PR merges, open the `Release` run for the merge commit on
`main`. If it failed on the CHANGELOG gate, fix it as described under "If
a release fails" below; don't leave it for the next merge to find.

## Release tags, re-runs and recall (docs/decisions-log.md D181)

Immutable releases are on for every workbench repository. `wb` adopts an
official module's `latest` release only once GitHub reports it as published
and immutable, and both finalize workflows end by checking that. A release
that isn't immutable fails the job; turn the setting on in the repository's
settings and cut a new release.

Two rulesets cover `refs/tags/v*` in core and every module repository:

| Ruleset | Rules | Who may bypass |
|---|---|---|
| `release tags: created only by the release App` | creation, update | the release App |
| `release tags: deleted only by an admin` | deletion | repository admins |

`.github/scripts/ecosystem/apply-release-tag-rulesets.sh` creates or updates
them. It needs a repository admin signed in to `gh`, prints what it would do,
and changes nothing until run with `--apply`. Pass repository names to limit
it. `workbench-template` isn't included, because nothing is released from it.
A new module repository gets them as part of its creation.

**Re-running a finalize job** after a failed publish is safe. A tag that
already names this release commit is left alone, and one that names any other
commit stops the job. A release that already exists is not created again.

**Recalling a bad release** (during the cooldown window, D77): as an admin,
delete the GitHub release, then its tag. Both steps are needed: GitHub won't
delete the tag while its release exists, and hosts find the latest version
from tags. The version number can never be used again, so the fix gets the
next one. A module's next version counts on from the newest of its latest tag
and the newest version in `CHANGELOG.md` (the recalled version is still
listed there), so a recalled `v1.9.2` is followed by `v1.9.3`. Core counts
from `VERSION`.

## Withdrawing a version (docs/decisions-log.md D183)

Recalling a release (above) stops hosts that haven't adopted it. It doesn't
reach one that has. `lib/modules/blocked.list` does: every machine with a core
release that carries the row stops loading that version and refuses to install
it, whatever its administrator allows.

1. Delete the release and its tag, as above, if it is still there.
2. Add a row to `lib/modules/blocked.list` in core:
   `<host/path>|<full 40-character commit>|<why, shown to people>`. Use `*`
   instead of a commit to withdraw a whole repository. The host and path are
   lowercase for GitHub, as `wb policy check` shows them.
3. Release core with a `fix:` commit and a `CHANGELOG.md` entry.
4. Tell people to run `wb update`. Machines that update unattended pick it up
   with the next core release, on the usual weekly cadence and cooldown, so
   for anything urgent say so out loud.

The row is a record that stays. A machine on a newer version of the module is
not affected by a row for an older commit.

## If a release fails

- **`ci` job red**: this is a real problem with the code on `main`, not the
  release pipeline — fix it the same way you'd fix any other CI failure,
  then push again. No bump, tag, or commit happens until it's green.
- **CHANGELOG gate fails**: add the missing `[Unreleased]` entry in a
  follow-up commit/PR to `main`; the next merge picks up the same pending
  bump (nothing was lost — the commit range still reaches back to the last
  tag).
- **`compute-bumps.sh`/`apply-bumps.sh` fails for another reason**: check
  the job log — both scripts log exactly what they were doing (`path: old
  -> new`) before failing, and the sanity assertion (new version must
  compare greater than old, via `lib/core/semver.sh`'s `_wb_semver_cmp`)
  is deliberately loud rather than silently skipping a file.
- Nothing here ever partially applies: `apply-bumps.sh` checks the
  CHANGELOG gate before writing anything, and a failed run leaves no
  partial commit on `main`.
- **The release PR itself goes red**: `ci.yml` runs again on the
  `release/v<version>` PR (this is what lets auto-merge fire in the first
  place) — lint and the security scans only, unless `ci scope` found more
  than the bump in the diff, in which case it runs every platform and
  says why in a warning annotation. A failure leaves the PR open with
  auto-merge armed but waiting.
  Treat it like any other red PR: fix and push to the release branch, or
  close it and let the next merge to `main` recompute the same pending
  bump from scratch.
- **Release PR goes green but auto-merge never completes**: the release
  App must be on `main`'s ruleset bypass list with bypass mode **Always**,
  not "For pull requests only" — the latter lets the App open the PR but
  leaves the actual merge blocked by the same rules everyone else is
  subject to, which reads as `main`'s ruleset simply refusing every
  completion attempt. Also allow a short delay: GitHub completes
  auto-merge asynchronously after the check suite finishes, not the
  instant it goes green.
- **Manual dispatch refused at the `guard` job**: you ran it against a
  ref other than `main` — re-run with "Use workflow from" set to `main`.
