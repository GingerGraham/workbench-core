## Summary

<!-- What does this change do, and why? -->

## Related

<!-- Issue link, and/or the docs/decisions-log.md decision this
     implements or requires (e.g. "Implements D31"). Leave blank if
     neither applies. -->

## Release candidate

<!-- For a PR that would release (feat, fix, perf or !): open it as a draft,
     cut a candidate from this branch, and list it here, newest first, e.g.
     "[v2.47.0-rc.1](<release link>), wb track core --rc". The candidate
     workflow comments the link on this PR. Otherwise write "None: nothing
     here releases", or "None: this repository can't cut candidates yet".
     See CONTRIBUTING.md, "Release candidates". -->

## Type of change

- [ ] `feat` — new capability (minor bump)
- [ ] `fix` / `perf` — bug fix or performance fix (patch bump)
- [ ] `refactor` / `docs` / `test` / `chore` / `ci` / `build` — no version effect
- [ ] Breaking change (`!` after type/scope, or a `BREAKING CHANGE:` footer)

## Checklist

- [ ] Every commit touching a registered file (`bin/`, `lib/`,
      `bootstrap.sh`) follows Conventional Commits — `pr-check.yml`
      fails the PR otherwise. See [`docs/release-process.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/release-process.md).
- [ ] If this is user-facing, `CHANGELOG.md`'s `## [Unreleased]` has a
      new entry under the right heading — `release.yml` refuses to cut
      a release with an empty `[Unreleased]` section. If a release
      landed on `main` after you branched, the entry still sits under
      `[Unreleased]` once `main` is merged in (see "Stale-base check" in
      [`docs/release-process.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/release-process.md#the-changelog-discipline)).
- [ ] `tests/check-*.sh` pass locally (`.github/scripts/ci/run-tests.sh`),
      and a new/updated suite exists if behaviour changed.
- [ ] `shellcheck bin/wb bootstrap.sh lib/**/*.sh tests/*.sh .github/scripts/**/*.sh` is clean.
- [ ] Anything under `bin/`, `lib/`, `bootstrap.sh`, or `tests/` stays
      Bash 3.2 compatible — see [`CONTRIBUTING.md`](https://github.com/GingerGraham/workbench-core/blob/main/CONTRIBUTING.md#bash-32-compatibility).
      `.github/scripts/**` is exempt.
- [ ] If this touches repo structure, the manifest schema, or the sync
      engine, [`docs/decisions-log.md`](https://github.com/GingerGraham/workbench-core/blob/main/docs/decisions-log.md) has been
      checked for an existing decision, and a new entry added if this
      settles something new.
- [ ] Docs (`docs/guide/`, `docs/`, `contracts/`, `README.md`) updated if
      behaviour or a contract changed, and `docs/guide/commands.md` if a
      command or flag changed.

## How was this tested?

<!-- Manual steps, or "covered by tests/check-whatever.sh" -->
