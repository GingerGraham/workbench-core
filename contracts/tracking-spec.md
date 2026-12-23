# Tracking & distribution contract

How `workbench-core` decides what commit of a module is deployed, and when.
See `docs/architecture.md` §9 for the design rationale (D5-D8); this document is
the concrete, on-disk/behavioural contract.

## The five `TRACK_MODE` states

Persisted per module in `sync.conf` (`contracts/state-schema.md`):

| `TRACK_MODE` | Meaning | Re-checked every cycle? |
|---|---|---|
| `latest` (default) | Highest tag matching `X.Y.Z`, optionally `v`-prefixed | Yes |
| `rc` | Highest of the clean tags and `X.Y.Z-rc.N` tags; a release beats its own candidates (`v1.3.0` > `v1.3.0-rc.9`), and candidates compare by number (`rc.10` > `rc.9`) | Yes |
| `branch:<name>` | A branch's current tip | Yes (this is the point) |
| `tag:<name>` | An exact tag, clean or pre-release | No — re-verified only, never re-resolved |
| `commit:<sha>` | An exact commit | No — re-verified only |

`tag:`/`commit:` pins are static until explicitly changed via
`wb track <name> --tag <t>` / `--commit <sha>`; each cycle re-confirms the
pin still exists upstream but never advances it on its own.

**Release candidates (docs/decisions-log.md D188):** `rc` resolves like
`latest`, through the same public or `git ls-remote` path, over a wider set of
tags. `latest` and `core_ref` never see a candidate. The moved-tag and
immutable-release checks apply to `rc`; the release cooldown does not, because
being early is the point of a candidate. `wb track <name> --latest` from a
candidate returns to the highest clean tag, which can be older than the
candidate: the engine compares commits, not order.

**A moved tag is refused** (docs/decisions-log.md D180). For `latest`, `rc` and
`tag:`, if the tag a host deployed (`TRACK_REF`) now names a commit other
than `RESOLVED_SHA`, the sync refuses it, on every path (scheduled or
interactive), and the module stays on the commit it has. `HELD_VERSION`
records it for `wb status`. `wb track <name> --commit <sha>` accepts the new
commit. `branch:` tracking is unaffected: a moving branch is its purpose.

**Policy and withdrawn versions (docs/decisions-log.md D183):** before a
fetched version goes live, the engine asks `workbench_module_refusal`. An
unusable `/etc/workbench/policy.conf` stops every sync of a module other than
core (return 1). A repository the file refuses, or a commit on
`lib/modules/blocked.list`, makes `workbench_sync_module` return **4**, "this
version must not be used": nothing is deployed, and a staged `wb add` is
discarded. A withdrawn version also writes `HELD_VERSION` and logs
`withdrawn-refused`. A refused repository is neither logged nor stored; `wb
status` works it out live. In report mode the engine warns and goes on, except
for a withdrawn version. Core is never refused.

## Ref resolution (§9.1)

| Repo visibility | `TRACK_MODE` | Resolution | Fetch |
|---|---|---|---|
| Public | `latest` / `rc` / `tag:` / `commit:` | GitHub API (unauthenticated) | GitHub codeload tarball — **no `git` anywhere** |
| Public | `branch:<name>` | `git ls-remote` | Shallow clone-and-discard (git as transport only) |
| Private | any | `git ls-remote` (via the deploy key, `lib/ssh/bootstrap.sh`) | Shallow clone-and-discard |

The public, non-branch path never invokes `git` — enforced by
`tests/check-distribution-no-git.sh`, which scrubs `git` from `PATH` and
confirms the fetch still succeeds. `branch:` tracking is git-based by
design (the one deliberate exception), for any repo, public or private —
mechanically identical to the private-repo path, just re-run every cycle.

A depth-1 `git fetch` **by branch or tag name** works uniformly; a depth-1
fetch **by raw commit sha** additionally requires the remote to have
`uploadpack.allowReachableSHA1InWant` enabled, which isn't guaranteed for an
arbitrary remote — `lib/distribution/fetch-git-snapshot.sh` tries the
shallow form first and falls back to a full fetch + checkout when it fails.

## Snapshots (§9.3)

```
${XDG_DATA_HOME}/workbench/modules/<name>/
├── sync.conf
├── snapshots/<ref-slug>-<shortsha>/     immutable once written (read-only on disk, D120)
├── current -> snapshots/<ref-slug>-<shortsha>
└── register.list / deploy is read live from the manifest in `current`
```

`current` is flipped with `ln -sfn`/`ln -sfh` directly against the final
path — not a temp-symlink-then-`mv`, which would silently nest the new
snapshot inside the old one (`mv` treats an existing symlink-to-directory
destination as a directory to move *into*). There is never a window where
`current` resolves to a partially-written directory: the new snapshot is
always written out completely, under its own name, before the swap.

Retention defaults to the 3 most recent snapshots per module
(`WORKBENCH_SNAPSHOT_KEEP`); pruning never removes whatever `current`
currently points at, even if it would otherwise fall outside the window.
These are the versions `wb revert` can return to with no network
(docs/decisions-log.md D108).

## Cadence (§9.4/D8)

One shared interval, **recomputed fresh on every check** — weekly
(604800s) by default, 300s (5 minutes) for as long as any registered
module (core included) is `branch:`-tracked, reverting the moment none are.

The OS-level scheduling primitive (systemd timer / launchd agent — see
`lib/sync/scheduler.sh`) is a **fixed**
5-minute poll that never itself changes: it invokes `wb sync run-if-due`
every 5 minutes unconditionally, and `lib/sync/engine.sh`'s
`workbench_sync_due()` decides in userspace whether this firing should
actually do anything, by comparing elapsed time since the last run against
the currently-applicable interval. This is deliberate: reconfiguring a
*running* systemd timer's own interval (or a loaded launchd agent's
`StartInterval`) requires reloading/restarting that unit, which is exactly
the "restart of the timer infrastructure" a tracking-mode change must never
require. Polling a fixed 5-minute floor and self-throttling in userspace
sidesteps that architecture question entirely, at the cost of one cheap
no-op invocation every 5 minutes even while the interval is nominally
weekly.

`wb update [<name>]` bypasses `workbench_sync_due()` entirely — always
runs immediately, regardless of cadence state.

**Opt-in, host-wide, default OFF (docs/decisions-log.md D38):** the OS timer/agent above is
never installed automatically. `wb scheduler enable|disable|status`
controls it explicitly, separate from — and required in addition to —
each module's own `SYNC_ENABLED` (`wb sync enable|disable [<name>]`). A
host upgrading from an Ansible-installed timer that predates D38 has its
existing enabled state carried forward once, automatically, rather than
silently losing it (`_workbench_scheduler_migrate_existing_install`,
`lib/sync/scheduler.sh`).

**Sync reason `prefetch` (docs/decisions-log.md D185):** the scheduled
sync's check for newer versions of modules that don't update themselves
(`workbench_check_named_updates true`) calls
`workbench_sync_module <name> prefetch <label>|<sha>`. It resolves,
fetches, and runs the manifest, path, Core API and malware checks, then
stops before the snapshot swap: nothing becomes current, nothing deploys,
no hook or service runs, and no cooldown starts or ends. The snapshot is
recorded in `<module>/prefetched` and replaces the one a previous
prefetch left. A later `wb update <name>` reuses it and finds the malware
check done (`scan.verdicts`).

**Release cooldown (security review H3 tier 2; docs/decisions-log.md
D77):** an unattended (`scheduled`) sync of a `latest`-tracked module
adopts a newly-resolved release only after it has been continuously
resolved for `RELEASE_COOLDOWN_DAYS` (`scheduler.conf`, default 3 days;
`0` disables), measured from first-seen time on the host — no remote
timestamps, no extra API calls. Gives the maintainer a window to delete a
bad tag before it reaches every host. Interactive commands (`wb
update`/`wb add`/`wb track`) adopt immediately, and `branch:`/`tag:`/
`commit:` modes are unaffected — cooldown only applies to `latest`, not to `rc`.

**Immutable releases (docs/decisions-log.md D181):** for an official
repository (core's own, or one in the shipped `modules.list`), a `latest` or
`rc` release is adopted only once GitHub reports a published release for its tag
with `immutable: true`. Otherwise the module stays on its current commit,
`HELD_VERSION` says why, and the next sync asks again. A `tag:` pin to a
release that isn't immutable is adopted with a warning. `commit:`/`branch:`,
a known version (`wb revert`), private and unofficial repositories are not
asked. The check runs once per adoption, after the cooldown.

## Persistence & `WORKBENCH_TRACK_<MODULE>` (§9.5/D7)

`sync.conf`'s `TRACK_MODE`/`TRACK_REF`/`RESOLVED_SHA` is the sole persistent
source of truth for both the sync engine and `wb status`. The manifest's
`branch:` field is a default only, consulted exactly once — the first time
a module is registered and no `sync.conf` yet exists for it.

The loader additionally exports a derived, **read-only**
`WORKBENCH_TRACK_<MODULE>` for every *registered* module (whether or not
its sync is currently enabled), formatted `<TRACK_MODE>:<TRACK_REF>` (e.g.
`branch:my-feature`) or bare `<TRACK_MODE>` when there's no ref yet
(`latest` with nothing resolved). `<MODULE>` is the registration name,
uppercased with `-` folded to `_` (via `tr`, not `${var^^}` — bash 3.2 has
no case-conversion parameter expansion).

## Loadable vs. registered vs. sync-enabled

Three related but distinct predicates (`lib/sync/state.sh`):

- **Registered** (`REGISTERED=true` in `sync.conf`, the default the moment
  `sync.conf` exists at all) — this module is part of the machine's
  configuration. `wb remove` sets this to `false` without deleting anything
  — idempotent, non-destructive deregistration.
- **Sync-enabled** (`SYNC_ENABLED=true`, independent of `TRACK_MODE`) —
  whether the timer/bulk `wb update` touches this module at all. Toggled by
  `wb sync enable|disable <name>`. Together with registered **and with the
  module updating itself** (below), this is the set
  `workbench_list_syncable_modules` returns.
- **Updates itself** (`workbench_module_updates_itself`, docs/decisions-log.md
  D182) — the module's origin is `official` or `trusted`. The origin is
  derived from `REPO_URL` each time and never stored: `official` is core's own
  repository or one in the shipped `modules.list`; `trusted` is a repository
  whose canonical form equals `TRUSTED_REPO` (set by `wb trust`); everything
  else is `third-party`. A third-party module is skipped by the scheduled
  sync, by a bare `wb update` and by an upgrade's hand-over to the new
  release; `wb update <name>` fetches it. A module that is registered, has sync
  on and is third-party reads `paused` in `wb status`.
- **Load-enabled** (`LOAD_ENABLED=true`, independent of the others) —
  whether new shells source this module's shell content. Toggled by
  `wb load enable|disable <name>`.
- **Loadable** = registered AND load-enabled. This is the set
  `lib/loader.sh` sources `register.list` from into a new interactive shell.
  A module with sync paused stays on the version it last deployed and keeps
  loading (docs/decisions-log.md D108). To stop a broken module's shell
  functions, use `wb load disable <name>`. `wb tools`, `wb status` and
  convergence work from registered modules, so they still see it.
  `WORKBENCH_TRACK_<MODULE>` is exported for every registered module, so
  `wb status`/scripts can always see what a paused module was last tracking.

## Resilience guarantees (§9.6, unchanged from `external-sync.sh`)

- One module's failure (bad URL, network error, failed fetch) is logged and
  never aborts any other module's sync — `workbench_sync_run_one()` isolates
  each module's cycle.
- A `post_deploy` hook's failure is recorded but never fails that module's
  sync, let alone any other's.
- `wb status` (and anything reading `sync.conf`/`register.list` directly)
  performs no fetch and takes no lock — read-only, local plumbing only.

## Developer workflow & disk duplication (§9.6)

A developer's own working clone of a module — wherever they manage it,
`git push`ed normally — is entirely outside anything `workbench` tracks.
Pointing that module's tracking at that same branch (`wb dev`/
`wb track --branch`) produces a **separate**, independently-fetched
snapshot under `snapshots/`, fetched fresh every cycle the same way any
`branch:`-tracked content is. This means a developer actively working on a
module has two copies of the same files on disk at once: their own editing
clone, and workbench's fetched snapshot. This is expected, low-impact
(small text files, not large binaries), and not a bug or drift — see
`docs/guide/module-authoring.md`'s note on this.
