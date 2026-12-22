# Updating, pausing and removing modules

This page covers how modules get updates, how to hold one on a version or go back, and how to stop using a module or workbench itself.

## How updates arrive

By default, nothing runs in the background. Modules update when you run:

```sh
wb update            # every module
wb update shell      # one module
```

To have modules update on their own, turn on background updates for this machine:

```sh
wb scheduler enable     # turn background updates on
wb scheduler status     # is it on, and is it running
wb scheduler disable    # turn it off again
```

On Linux and WSL2 this is a systemd user timer. On macOS it's a launchd agent. It checks every 5 minutes whether anything is due. Most of the time nothing is: modules that follow releases are checked weekly.

Background updates never ask you anything. If a file needs your decision, it's left as it is, and the next `wb update` you run asks.

If you had background updates set up by an older version of workbench, they stay on after you upgrade.

### Modules from elsewhere

A module you added from your own repository, or any repository that isn't one of workbench's, doesn't update with a bare `wb update` or in the background. It stays on the version you added. `wb status` shows `paused` in its `SYNC` column, and a line says why.

Workbench still looks for newer versions of these modules and says so, once a day at most, when a new shell starts. To take one:

```sh
wb update awsconfd       # fetch it; asks first if it adds a setup step, service, installer or config block
```

If the module is yours, or you trust its repository's owner, and you want it to update by itself, trust it:

```sh
wb trust awsconfd        # new versions install with a plain wb update, and in the background
wb trust --revoke awsconfd
wb trust                 # where each module comes from
```

Workbench's own modules, the ones in the [modules and bundles list](modules-and-bundles.md), update as before.

Modules you added before this existed keep working on the version they have. The next new shell tells you once which ones are paused.

### What workbench checks before it uses a module from elsewhere

Before a module that isn't one of workbench's own goes live, workbench runs two checks. Neither is a review, and neither one means the module is safe to use.

**Shell patterns.** Workbench looks through the module's files for shell code that is worth a second look: running code straight from the network, sending data to a server, touching SSH keys or credentials, changing scheduled jobs or sudo rights. A match is shown as one line per kind, with the number of places and an example. Seeing a line means "read this before you use it". Many sound modules do these things for a reason. Seeing no lines means nothing was matched, which is a much smaller claim than "nothing is wrong". On an update, a kind the version you have already contained isn't shown again. For a module from a third party, the lines are on the screen that asks whether to add it, and an update that brings a kind the version you have didn't contain asks before it switches. With no terminal to ask on, it stays on the version you have. A finding never refuses a version: you decide.

**Known malware.** If [ClamAV](https://www.clamav.net/) is installed on the machine, workbench scans the module with it. A hit means the version is refused: an install doesn't happen, an update doesn't switch, and `wb status` says why. If ClamAV isn't installed, nothing is checked and nothing is said. Workbench never installs ClamAV and doesn't need it. It uses `clamdscan` when the ClamAV daemon is running, which takes a moment. If the daemon isn't allowed to read your home directory, as with a confined daemon under SELinux or AppArmor, `clamdscan` sends it the files' contents instead. Without the daemon it uses `clamscan`, which can take up to a minute, and says so before it starts. If the scan can't finish, you're told that the module wasn't checked.

For modules you updated by choice, both checks run when you run `wb update <name>`. For modules that don't update by themselves, the background timer downloads and scans a newer version ahead of time. It doesn't use it: `wb update <name>` switches to it, and has nothing left to wait for. The version a background check fetches doesn't count against the versions `wb revert` can go back to.

A module you added before these checks existed is scanned for malware once. The background timer does it with whichever ClamAV tool is installed. A plain `wb update` does it only when the ClamAV daemon is running, so that it never makes you wait. If something is found, new shells stop loading it and `wb status` says so. `wb revert <name>` goes back a version. `wb remove <name>` takes it off your list. If you're sure it's a false alarm, `wb load enable <name>` loads it anyway. Allowing a signature in ClamAV is the way to stop it flagging a file you've decided to keep.

Modules from workbench's own repositories are not scanned this way. They go through the same checks before they are released.

### Turning updates off for one module

```sh
wb sync disable shell    # stop updating it
wb sync enable shell     # start again
```

A module with updates off keeps working on the version it has, and its shell functions still load. `wb update shell` still updates it when you ask.

`wb scheduler` is the switch for the whole machine. `wb sync` is the switch for one module. A module only updates in the background when both are on.

## Choosing which version a module follows

New modules follow the latest release. To change that:

```sh
wb track shell --tag v1.2.0        # stay on one release
wb track shell --commit 3f2a9c1    # stay on one commit
wb track shell --branch my-fix     # follow a branch
wb track shell --latest            # follow releases again
wb track shell --rc                # try release candidates, then the final release
```

A module on a tag or a commit stays there until you change it.

### Trying a release candidate

Before a change is released, its author can publish a release candidate: a numbered version such as `v1.3.0-rc.2`, built from the change's branch and tested like a release. Nobody sees these unless they ask:

```sh
wb track shell --rc       # newest version, release candidates included
```

A candidate is checked the same way a release is, and installs at once, with no waiting period. When the final release (`v1.3.0`) comes out, a module on `--rc` moves to it by itself, because a release is newer than its own candidates.

To go back to releases only:

```sh
wb track shell --latest
```

That can mean an older version than the candidate you were on. `wb status` shows the version a module is on, candidates included.

A module on a branch is checked every 5 minutes while background updates are on. That's mostly useful when you're working on a module yourself: the module's own repository is where you edit, and workbench keeps a separate copy of the branch, so you'll see the files twice on disk. That's expected.

`wb dev` asks you, module by module, what each should follow, if you'd rather not remember the options.

## Going back to an earlier version

If an update breaks something:

```sh
wb revert shell --list     # the versions still on this machine
wb revert shell            # go back one version and stay there
wb track shell --latest    # when you're ready to follow releases again
```

This doesn't need the network. Workbench keeps the last 3 versions of each module. For anything older, use `wb track <name> --tag <tag>`.

Files the newer version added are removed when you go back, unless you've changed them.

## Pausing, removing and coming back

| You want to | Run | Updates | Shell functions | Config files and blocks |
|---|---|---|---|---|
| Stay on this version | `wb sync disable <name>` | Only when you run `wb update <name>` | On | On |
| Go back to an earlier version | `wb revert <name>` | Pinned until `wb track <name> --latest` | On | Earlier version |
| Check if its shell code is the problem | `wb load disable <name>` | Unchanged | Off | On |
| Check if one config file is the problem | `wb files restore <name> <file>` | Unchanged | On | That file off |
| Stop using it, keep its config | `wb remove <name>` | Off | Off | On |
| Stop using it and take its config out | `wb remove <name> --restore` | Off | Off | Off |

`wb load enable <name>` and `wb sync enable <name>` turn those back on. `wb status` shows each setting.

### Coming back to a module you removed

```sh
wb add shell
```

You don't need its URL again. Workbench shows the version you were on and the latest release, and asks which you want. It recommends the latest. Your update and load settings are kept.

If you took its config out with `--restore`, it then asks whether to put that back.

With no terminal it can't ask, so the module comes back as you left it. To decide in advance, add `--latest` or `--keep-version`, and `--use-files` or `--keep-files`.

## Uninstalling workbench

```sh
wb uninstall --dry-run    # see what would happen, and the notes it would leave
wb uninstall
```

This removes the `wb` command, the line in your shell startup files, the background timer and workbench's own files.

Your modules stay in place:

- Their config files and blocks keep applying.
- Their functions, aliases and prompt setup stop in new shells, because workbench is what loaded them.

Backups, your settings, your SSH config and keys, and software workbench installed are all left alone, so removing workbench doesn't break anything you still use.

To take a module's config out as well, run `wb remove <name> --restore` before you uninstall. That command isn't available afterwards.

`~/workbench-removal-notes.md` lists everything left behind, why it was kept, and the commands to remove each part if you don't want it.

### Coming back

Install again with the same command you used the first time. Every module still on the machine comes back on the version it was on, and the removal notes are deleted.
