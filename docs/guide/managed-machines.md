# Choosing which modules a machine may use

This page is for administrators of machines where people use workbench. It shows how to limit the modules they can add: block a few, allow only workbench's own, or allow a fixed list and nothing else. It also shows how to trust your organisation's modules for everyone, and how to try a policy before it takes effect.

Without a policy file, which is how workbench ships, people can add any module they like.

## Before you start

**This is policy, not a sandbox.** Each user owns their own workbench install, in their home directory. Someone determined can source a file by hand or install workbench a second time. The policy stops workbench itself from adding, updating or loading a module you haven't allowed. If you need enforcement, use your endpoint management tooling.

**Try it in report mode first.** A `report` line makes the file refuse and trust nothing, while workbench says what it would do. See [Rolling it out](#rolling-it-out).

**Your first `allow` line changes everything.** With no `allow` lines, every module is allowed unless a `deny` line names it. As soon as the file has one `allow` line, only what the `allow` lines name is allowed. That includes workbench's own modules: if you want them, write `allow official`.

## Find your case

| You want | Example |
|---|---|
| Everything except a few repositories | [Block one module](#block-one-module), [an owner](#block-everything-from-one-owner), [a host](#block-a-whole-host) or [local folders](#block-modules-from-local-folders) |
| Workbench's own modules only | [Official modules only](#official-modules-only) |
| Workbench's own, minus some | [Official modules except some](#official-modules-except-some) |
| Only some of workbench's own | [Only some official modules](#only-some-official-modules) |
| A fixed list, from anywhere | [A fixed list and nothing else](#a-fixed-list-and-nothing-else) |
| Workbench's own and your organisation's | [Official modules plus your organisation](#official-modules-plus-your-organisation) |
| Your organisation's only | [Your organisation only](#your-organisation-only) |
| Modules from your own Git server | [Your own Git server](#your-own-git-server) |
| No modules at all | [Core only](#core-only) |
| Your organisation's modules to update themselves for everyone | [Trust your organisation's modules](#trust-your-organisations-modules) |
| To see what a policy would do before it takes effect | [Report mode](#report-mode) |

## The file

The file is `/etc/workbench/policy.conf`. The location is fixed, and no setting or environment variable moves it.

**It must belong to root, and only root may write to it.** The same goes for `/etc/workbench`. A file that a user or a group can write to isn't used, because anyone who could edit it could change the policy. See [When the file can't be used](#when-the-file-cant-be-used).

It applies to every user's workbench on the machine.

### Rules

Each line is one rule. Blank lines and lines starting with `#` are ignored.

```text
allow official
allow <repository>
deny  <repository>
trust <repository>
report
```

- `allow official` means every module workbench ships in its list of official modules. That list comes with core, so it grows when workbench adds a module. [Modules and bundles](modules-and-bundles.md) shows the current list.
- `<repository>` is the repository's host and path, with no `https://` or `git@`: `github.com/our-org/our-tools`.
- `/*` at the end matches everything below that point: `github.com/our-org/*`. There are no other wildcards.
- `trust <repository>` makes modules from that repository update themselves for every user, without the question `wb add` asks about modules from outside workbench. See [Trust your organisation's modules](#trust-your-organisations-modules).
- `report` makes the whole file refuse and trust nothing. Workbench only says what it would do. See [Report mode](#report-mode).

### How a repository is matched

Rules name the repository a module comes from, never the module's name. A user can't get round `allow github.com/GingerGraham/workbench-git` by adding something else under the name `git`.

- The same repository matches however it was added: `https://github.com/our-org/tools.git`, `git@github.com:our-org/tools.git` and `ssh://git@github.com/our-org/tools` are all `github.com/our-org/tools`.
- A `.git` at the end of a rule is ignored.
- Host names ignore case. On `github.com` the rest ignores case too. On any other host, the path's case matters.
- A private module that uses a deploy key is added as `git@workbench-<name>:…`. It is matched by the real host its SSH configuration points to.
- A module added from a folder on the machine is `file:` followed by the path: `file:/home/alex/src/my-module`.
- `github.com/our-org/*` matches `github.com/our-org/tools`, but not `github.com/our-org-labs/tools`.
- On GitHub, a rule must name a repository or end in `/*`. `allow github.com/our-org` matches nothing, because no repository is called that.

### How rules combine

For each module, workbench asks in this order and stops at the first answer:

1. **Is it core?** Allowed, always. Without core, nothing would apply the policy.
2. **Can the file be used?** If not, nobody can add or update a module, and modules already installed keep loading.
3. **Does a `deny` line match?** Refused.
4. **Does the file have any `allow` lines, and does none of them match?** Refused.
5. **Has workbench withdrawn this version?** Refused. See [Withdrawn versions](#withdrawn-versions).
6. Otherwise, allowed.

`trust` lines play no part in this. They don't allow anything: a repository you trust must also be allowed by the rules above.

Deny always wins, so an `allow` line can't make an exception inside a `deny`. To allow one repository from an owner and nothing else from them, allow that repository instead of denying the owner.

## Examples

### Block one module

```text
deny github.com/vendor/their-tool
```

Everything else is allowed.

### Block everything from one owner

```text
deny github.com/vendor/*
```

### Block a whole host

```text
deny gitlab.com/*
```

### Block modules from local folders

```text
deny file:/*
```

This stops people adding a module from a folder on the machine, such as a checkout they are working on. Any allow list does this too, unless you allow the folder.

### Official modules only

```text
allow official
```

### Official modules except some

```text
allow official
deny  github.com/GingerGraham/workbench-ai
deny  github.com/GingerGraham/workbench-desktop
```

### Only some official modules

```text
allow github.com/GingerGraham/workbench-git
allow github.com/GingerGraham/workbench-gpg
allow github.com/GingerGraham/workbench-ssh
allow github.com/GingerGraham/workbench-shell
```

There is no `allow official` here, so no other official module is allowed. Unlike `allow official`, this list doesn't grow when workbench adds a module.

### A fixed list and nothing else

```text
allow github.com/GingerGraham/workbench-git
allow github.com/GingerGraham/workbench-ssh
allow github.com/our-org/our-tools
allow git.example.com/platform/workbench-aws
```

The list can mix workbench's own modules with anyone else's.

### Official modules plus your organisation

```text
allow official
allow github.com/our-org/*
```

To leave one out:

```text
allow official
allow github.com/our-org/*
deny  github.com/our-org/retired-module
```

### Your organisation only

```text
allow github.com/our-org/*
```

No workbench module is allowed apart from core.

### Your own Git server

```text
allow official
allow git.example.com/platform/*
```

On a host other than GitHub, the path's case matters: `git.example.com/Platform/*` doesn't match `git.example.com/platform/tools`. Everything below `platform/` matches, including nested groups.

### Core only

```text
allow github.com/GingerGraham/workbench-core
```

Core is always allowed. Any `allow` line turns on the allow list, and this one names nothing but core, so no module can be added.

### Trust your organisation's modules

```text
allow official
allow github.com/our-org/*
trust github.com/our-org/*
```

Modules from `our-org` update themselves for everyone, as workbench's own do. People can add them without being asked first, and without `--accept-third-party` in scripts.

A `trust` line doesn't allow anything. With an allow list, write an `allow` line for the same repositories, as here. `wb policy check` warns about a `trust` line that names nothing the rules allow.

Users can't take back a trust you set. Someone who doesn't want a trusted module to update itself can run `wb sync disable <name>`.

A trusted module still asks before running a changed setup step (`post_deploy` hook), as a module the user trusts does.

### Report mode

```text
report
allow official
allow github.com/our-org/*
trust github.com/our-org/*
```

With a `report` line, the file refuses and trusts nothing, but workbench says what the other rules would do:

- `wb policy check` gives "would be refused" for each module the rules would refuse.
- `wb status` says the file is in report mode, and names each module that would be blocked.
- `wb add`, `wb update` and `wb trust` warn when the rules would refuse a module, then go ahead.
- New shells say nothing, and load every module.

Versions the workbench project has withdrawn are still refused. A file in report mode still has to be usable: a broken one blocks changes, as in [When the file can't be used](#when-the-file-cant-be-used).

When you're happy with what it reports, remove the `report` line.

## Rolling it out

1. **Write the file and check it** before it is installed. As your own user:

   ```bash
   wb policy check --file policy.conf https://github.com/our-org/tools
   ```

   It shows whether every line is a rule, a verdict for each of your modules and for each repository you name, and any `trust` line that can't apply. It exits 1 if the file can't be used.

2. **Install it in report mode** on one machine, with `report` as its first line:

   ```bash
   sudo install -d -o root -m 0755 /etc/workbench
   sudo install -o root -m 0644 policy.conf /etc/workbench/policy.conf
   ```

   With configuration management, deploy the same file with the same owner and modes. Mode `0644` is enough: users need to read it, not write it.

3. **See what it would do.** As a normal user, run `wb policy check` and `wb status`.

4. **Turn it on.** Remove the `report` line. `wb status` now shows `blocked` for the modules it refuses, and `wb add` refuses what it should.

5. **Roll it out** to the other machines.

`wb policy check` changes nothing, so it is safe to run at any time.

### What users see

| Where | What it says |
|---|---|
| `wb add` | `wb add: <url> isn't allowed on this machine: <reason> (/etc/workbench/policy.conf). Nothing was changed.` |
| `wb update` | `<name>: refusing <version> (<commit>) — <reason>`, when a newer version would have been installed |
| `wb trust` | `wb trust: <repository> isn't allowed on this machine: <reason>. Nothing was changed.` |
| A new shell | `workbench: not loading <name>: <reason> — see 'wb status'`, in every new shell while the module is still on their list |
| `wb status` | `blocked` in the `LOAD` column, and under the row: the reason, that whoever manages the machine set it in `/etc/workbench/policy.conf`, and that `wb remove <name>` takes it off their list |
| `wb trust` | For a module you trust: `wb trust` lists it as `trusted`, with `(by /etc/workbench/policy.conf)` after its repository, and `wb trust --revoke` says it still updates itself and that `wb sync disable <name>` stops that |

In report mode:

| Where | What it says |
|---|---|
| `wb add`, `wb update`, `wb trust` | `/etc/workbench/policy.conf would refuse <what>: <reason>. It is in report mode, so this goes ahead.` |
| `wb status` | At the top: `/etc/workbench/policy.conf is in report mode: it refuses and trusts nothing. 'wb policy check' shows what it would do`. Under a module the rules would refuse: `<name> would be blocked: <reason> (report mode)` |
| A new shell | Nothing |

`<reason>` is one of:

- `denied by the rule "deny <rule>"`
- `not on the allow list`
- `withdrawn: <why>`

## Changing the policy later

A new rule usually reaches machines that already have the module it refuses. Then:

- **New shells stop loading the module.** Shells already open keep it until they close, because a function already loaded can't reliably be taken back.
- **Nothing is deleted.** Its files, its config in the user's home and its settings stay where they are.
- **Its background services stop** the next time that user runs `wb`.
- **It isn't updated** while it is refused.

When you remove the rule, the module loads again in new shells and its services start again. Users don't have to do anything.

Users can't lift a rule themselves. To stop the message in every new shell, a user runs `wb remove <name>`.

## When the file can't be used

The file can't be used when:

- it isn't a readable file, or it is a link to nothing
- it or `/etc/workbench` isn't owned by root, or a group or other users can write to it
- a line isn't a rule, such as `alow official`, `allow *` or `deny https://github.com/a/b`

Workbench never treats a broken file as "no policy". Until it is fixed, nobody on the machine can add a module, update one or trust one. Modules already installed keep loading, so a typo doesn't break everyone's shell.

Users see the problem in every new shell, and at the top of `wb status`:

```text
workbench: /etc/workbench/policy.conf can't be used: line 3 is not a rule: alow official
```

## How it fits with the rest of workbench

### Modules from outside workbench

The policy decides whether a module is allowed at all. A module that is allowed, isn't one of workbench's own and that your file doesn't `trust` is treated as third-party:

- `wb add` asks once before adding it.
- It updates only when the user names it, until they run `wb trust <name>`.

`wb trust` can't trust a repository the policy refuses. A `trust` line in your file does the same for every user: see [Trust your organisation's modules](#trust-your-organisations-modules).

### Withdrawn versions

The workbench project keeps a list of versions it has withdrawn, such as a release made with a stolen token. It ships with core and applies whatever your policy says: a withdrawn version is refused even if you allow its repository.

You can't edit that list. To stop a repository yourself, deny it. The policy file can't refuse a single version.

### Bundles and the install script

`wb install --bundle <name>`, and the install script's `--bundle`, add every module in a bundle. Modules your policy refuses are skipped, and the rest are added. The command then ends with an error naming the modules it skipped.

### Forks and other copies

`wb add git <url> --fork` adds a fork under an official module's name. A user's own catalog can point a name at a mirror. Either way, the module comes from a different repository, so `allow official` doesn't cover it. Allow that repository if you want it.

### Workbench itself

Core is always allowed, and the policy doesn't control which version of core people run.

## What it doesn't cover

- **Enforcement.** See [Before you start](#before-you-start).
- **Containers.** The file applies on the system whose `/etc` it is in. A container or toolbox has its own `/etc`, so put the file there too if people use workbench inside one.
- **Different rules for different users.** One file covers the whole machine.
- **Versions.** You can't pin a module to a version or refuse just one of its versions.
