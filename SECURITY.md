# Security policy

## Supported versions

Only the latest tagged release (see `VERSION` at the repo root, or the
latest `vX.Y.Z` tag) is supported. There are no maintained LTS branches
— `workbench-core` is a single-maintainer, actively-developed project,
not yet at the point of parallel-maintaining old lines.

## Reporting a vulnerability

**Please don't open a public issue for a security problem.** Use
GitHub's private vulnerability reporting instead: go to the
[Security tab](https://github.com/GingerGraham/workbench-core/security)
→ "Report a vulnerability". This opens a private advisory only visible
to the maintainer until it's resolved.

This is a solo-maintained project — response is best-effort, not
covered by an SLA, but security reports get triaged ahead of everything
else in the backlog.

## Trust boundaries worth knowing about

`workbench-core` sources shell content from GitHub-hosted repos into an
interactive shell, and can elevate privileges via `sudo`/`run0`
(`lib/core/functions.sh`). That's real capability, not incidental —
worth reporting against specifically:

- **Production distribution never uses `git`.** `bootstrap.sh` and the
  sync engine resolve the latest release tag via the GitHub API and
  fetch a tarball — trust is rooted in GitHub's tag/release integrity,
  not an incrementally-mutated working tree.
- **`WORKBENCH_GITHUB_TOKEN` is sent only to `api.github.com`.** When set,
  it authenticates the release lookups (`docs/decisions-log.md` D99). It
  never goes to the tarball host or anywhere else, reaches `curl` on
  stdin rather than its argument list, and is never written to a file.
- **A moved release tag is refused.** If the tag a host installed later
  names a different commit, the sync keeps the commit it has and says so
  (`docs/decisions-log.md` D180). Official module names (`git`, `ssh`, …
  and `core`) can only be registered from their own repositories, unless
  `wb add --fork` says otherwise.
- **Official releases are immutable, and only the release App tags.**
  `wb` adopts an official module's `latest` release, and `bootstrap.sh`
  installs core's, only once GitHub reports the release as published and
  immutable, so its tag can't move. Tags matching `v*` can be created only
  by the release App, through repository rulesets
  (`docs/decisions-log.md` D181). Workbench still checks no signature of
  its own: the release cooldown (D77) and GitHub's records are what it
  relies on.
- **Private repos use SSH deploy keys** (`lib/ssh/bootstrap.sh`); public
  `branch:`-tracked modules use `git` over HTTPS. Both shallow-clone and
  discard rather than keep a persistent checkout.
- **A module from outside workbench is accepted once, and updates only
  when you name it.** Modules come from three origins, worked out from the
  repository url each time and never stored: `official` (workbench's own
  repositories), `trusted` (a repository you ran `wb trust` for) and
  `third-party` (the rest). `wb add` shows a third-party module's contents
  and a link to its code, and defaults to no
  (`docs/decisions-log.md` D182). Its updates then wait for
  `wb update <name>`, which asks first when the new version adds a hook,
  service, installer, config layer, setting or file the old one didn't have.
  Trust belongs to the repository, so a changed url is third-party again.
- **A machine's administrator can limit which modules it uses, and
  workbench can withdraw a version.** `/etc/workbench/policy.conf`
  (`docs/decisions-log.md` D183) allows, denies and trusts repositories by
  name, never by module name. The path is fixed, the file and its directory
  must belong to root and not be writable by anyone else, and a file that
  can't be used blocks installing and updating rather than meaning "no
  policy". `lib/modules/blocked.list`, shipped with core, names commits the
  workbench project withdrew; they are refused whatever the policy says.
  This is policy, not a sandbox: each user owns their own install, and
  someone determined can source a file by hand. The list reaches a host with
  a core release, so for an urgent withdrawal people are told to run
  `wb update`.
- **A module's `post_deploy` hook needs your consent.** Run from a script
  with no terminal, that consent is automatic on a `manual` or `track`
  sync only for an official module (security status N12, narrowed by D182
  to official modules); the scheduled sync never runs a hook without it.
  Any other module's changed hook waits for a terminal.
- **A module's background services need your consent, and the unit
  files are engine-computed.** A module's `services:` entries
  (`docs/decisions-log.md` D137) are installed only after you allow them on
  that machine (`wb add --allow-services`, `wb services enable`), and the
  consent is bound to the definition — name, command, triggers — so a
  release that changes what runs or when asks again, and a background sync
  leaves the installed units as they are. Unit and label names and paths
  are computed by core, never taken from the manifest. Core writes or
  removes only a file that carries its own marker for that module and
  service, and leaves anything else alone. Every command element and
  watched path is limited to `A-Z a-z 0-9 . _ / : = @ + -`, so it needs no
  quoting and carries no systemd specifier (`%`), no expansion (`$`) and no
  XML metacharacter. The service unit sets `NoNewPrivileges=yes` and
  `RestrictSUIDSGID=yes` on Linux; launchd has no equivalent, as with the
  scheduled sync below.
- **A module's registered shell content is engine-computed, not
  author-specified**, and confined to that module's own snapshot
  namespace (`docs/architecture.md` principle 1, `lib/manifest/validate.sh`'s
  rejection of a `dest` on `register.shell[]` entries) — a module
  cannot declare where its own content lands outside itself.
- **`deploy[]` destinations are module-declared, but constrained by a
  denylist** enforced at runtime, on every sync — not just by
  `validate.sh` at developer/CI time (`docs/decisions-log.md` D75). The
  sync engine refuses, before ever swapping a new snapshot live, any
  manifest whose `src`/`dest`-shaped fields are absolute, contain `..`,
  or target the denylist (`~/.ssh/` — the directory itself as well as
  anything in it — shell startup files including `~/.bashrc.d/` and
  `~/.bash_aliases`, `~/.local/bin/`, and more — see `contracts/manifest-spec.md`'s `dest` validation
  section for the full list), and re-checks every resolved deploy target
  against its symlink-resolved physical location immediately before the
  write, refusing a `deploy[].src` that is itself a symlink outright.
- **Scheduled sync privilege sandbox is Linux-only.** On Linux the
  `systemd --user` sync unit sets `NoNewPrivileges=yes` and
  `RestrictSUIDSGID=yes`, so the unattended path, module hooks included,
  cannot gain privileges through `sudo`, `pkexec` or setuid binaries. launchd
  has no equivalent. On macOS the scheduled path runs with your normal
  ability to use `sudo`, including a cached credential or `NOPASSWD` rule.
  Keep `sudo`'s timestamp timeout short, and avoid `NOPASSWD` rules, on Macs
  with the scheduler enabled.

If you find a way around any of these — a manifest that escapes its own
namespace, a way to get arbitrary content sourced without going through
`register:`, a gap in the no-`git`-in-production guarantee — that's
exactly what this policy wants reported privately first.

## Automated PR checks

Every pull request to `workbench-core` and to the eleven canonical
`workbench-*` module repos runs three automated checks before merge:

- **Secrets** (gitleaks) — hardcoded credentials, tokens, keys.
- **Malware signatures** (clamav) — known-malicious content via ClamAV's
  signature database.
- **Dangerous shell patterns** — a maintained list of known-bad
  constructs (remote-pipe-to-shell, world-writable permissions, etc),
  shipped from `workbench-core` (`.github/actions/scan-*`) so every
  module stays on the same list.

These run alongside the existing shellcheck lint and structural tests
already required on every PR. See `docs/decisions-log.md` D59.

Separately, on a user's machine, a module from outside these repos is
looked through for the same kind of shell patterns before it goes live,
and scanned with ClamAV when ClamAV is already installed (`docs/decisions-log.md`
D185). These are aids to a person reading the module, not a security
boundary: a pattern match is advice and never blocks, a clean result
doesn't make a module safe, and a malware hit on a signature the user
disagrees with has no workbench override on an update they chose to take.

This pipeline only runs against code in these twelve repos. It says
nothing about modules obtained from anywhere else. workbench has no
community module submission or validation pipeline (deliberately, for
now) — installing a module written outside these repos means reviewing
that code yourself first, the same as installing any unaudited script
from the internet.

## Out of scope

The frozen `dotfiles` repo (`v1.10.0`, no further feature work) isn't
covered by this policy — report issues there against that repo directly
if it's still accepting them.
