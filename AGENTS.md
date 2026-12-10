# Agent instructions — workbench-core

This file is the canonical, tool-agnostic entry point for any AI coding
agent working in this repo — Claude Code reads it via `CLAUDE.md`'s
`@AGENTS.md` import, GitHub Copilot discovers it directly as a
repository-root `AGENTS.md`. Keep this file itself short; put anything
substantial in the documents it points to, not here — this repo already
has a stated principle for that ("The Claude Project's own instructions
stay short and point here rather than duplicating it",
`docs/architecture.md` preamble), and this file follows the same rule.

## Read first

- [`docs/architecture.md`](docs/architecture.md) — full design rationale,
  repo topology, and rollout plan. Read this before proposing or making
  anything that touches repo structure, the manifest schema, or the
  sync engine.
- [`docs/decisions-log.md`](docs/decisions-log.md) — the full, numbered
  decisions log referenced from `docs/architecture.md` §12. Check it
  before proposing or making anything that touches repo structure, the
  manifest schema, or the sync engine. Log a new decision there (never
  rewrite an existing one) rather than letting an implementation drift
  from what's documented.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — dev setup, commit/CHANGELOG
  discipline, the PR checklist.
- [`docs/release-process.md`](docs/release-process.md) — the exact
  Conventional Commit grammar and scoping rules this repo's CI
  enforces.
- [`docs/guide/module-authoring.md`](docs/guide/module-authoring.md) — the
  manifest contract, for anything touching `register:`, `deploy:`, or
  `hooks:`.
- [`docs/module-repo-standards.md`](docs/module-repo-standards.md) — the
  canonical agent-instruction, governance, CI and release files for
  module repos. Change them there first, then propagate.

## Non-negotiables

These hold regardless of how a request is phrased — flag back rather
than silently reinterpreting one of these away:

- **Bash 3.2 compatible**: everything under `bin/`, `lib/`,
  `bootstrap.sh`, `tests/`. No associative arrays, no
  `${var,,}`/`${var^^}`, no `mapfile`. `.github/scripts/**` is the sole
  exception (GitHub-hosted-runner-only, Bash 4+ allowed — see its own
  header comments).
- **No `git` in the production distribution path.** Tarball-fetch via
  the GitHub API only. `git` is reserved for this repo's own developer
  checkout and for private-repo/`branch:`-tracked modules.
- **Destinations for module-authored content are always
  engine-computed**, never left to the module author to specify — this
  is a trust-boundary property, not a style preference
  (`docs/architecture.md` principle 1).
- **One generalised sync/install engine.** Core is "module zero," not a
  special case; a new bundle or capability is sugar over the engine,
  never a hardcoded branch inside it.
- **Manifest changes stay additive** — `.dotfiles-sync.yml version: 1` is
  permanent and unchanged. `version: 2` (`workbench.yml`/`workbench.yaml`/
  `wb.yml`/`wb.yaml`) is the preferred name for new/migrating repos,
  carrying the identical field set — filename and version are a bound
  pair; see `docs/decisions-log.md` D46.
- **`dotfiles` (the original monolith) is frozen at `v1.10.0`** — no
  feature work or refactors there; it auto-deploys unattended via a
  live timer on a real machine. `workbench-precursor` is a
  scratch/donor workspace, archived once its content is extracted —
  never a long-term destination for new work either.
- **Never run a tool that may be missing without checking first** — in
  anything sourced at shell start, in getters and in availability
  predicates, check with `command -v <tool> &>/dev/null` before running
  `<tool>`, including `--version` probes and `$(<tool> …)` captures. A
  missing command goes to the distro's command-not-found handler, and
  Fedora's asks the user to install the package on every shell start;
  `2>/dev/null` doesn't stop it. Module CI fails on any such call. See
  `docs/guide/module-authoring.md`, "Never run a tool that may be
  missing".
- **No Windows/PowerShell support** — out of scope by design.

## Working conventions

- Conventional Commits on every commit that touches a registered file
  (`bin/`, `lib/`, `bootstrap.sh`) — `pr-check.yml` enforces the
  grammar at PR time. See `docs/release-process.md`; before writing a
  commit message or PR title, check
  `.claude/skills/conventional-commits/SKILL.md` for the scope decision
  procedure.
- A `CHANGELOG.md` `[Unreleased]` entry, in the same change, for
  anything user-facing — `release.yml` gates a real version bump on
  this being non-empty. A clean merge doesn't prove the entry landed
  under `[Unreleased]`: if a release landed on `main` after you
  branched, git can put it inside the already-released section (D115).
  Before opening a PR, and again before any further push, run the
  stale-base check in `docs/release-process.md`
  ("The CHANGELOG discipline"). After the PR merges, look at the
  Release run on `main`; a red one is yours to fix.
- `tests/check-*.sh` (plain bash, numbered `OK:`/`FAIL:` checks, no
  framework) — match this style for new suites rather than introducing
  one. Run locally via `.github/scripts/ci/run-tests.sh`.
- `shellcheck` at full severity, no `.shellcheckrc` — suppress a
  known-safe idiom inline with `# shellcheck disable=` at the site,
  matching the existing annotation convention, rather than relaxing
  severity.
- `docs/guide/` is the user guide, also published outside GitHub. Follow
  `CONTRIBUTING.md` "Documentation": no decision numbers, internals or
  links to design docs in it, and links out of it are absolute URLs. A
  change to a `wb` command or user-facing flag updates
  `docs/guide/commands.md` in the same change.
