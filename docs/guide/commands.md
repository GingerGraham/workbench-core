# Command reference

Every `wb` command, what it's for, and examples. For every option a command takes, run `wb help <command>` or `wb <command> --help`.

In the examples, `<name>` is a module name as `wb status` shows it, such as `git` or `shell`.

- [Everyday use](#everyday-use): `status`, `update`, `functions`, `tools`
- [Setting up a machine](#setting-up-a-machine): `install`, `apply`, `scheduler`, `uninstall`
- [Managing modules](#managing-modules): `add`, `remove`, `trust`, `policy`, `revert`, `track`, `dev`, `sync`, `load`, `module`
- [Your config files](#your-config-files): `files`, `settings`
- [Your shell](#your-shell): `reload`, `version`, `completion`, `help`

## Everyday use

### `wb status`

Shows every module you have, what version it follows, and whether its updates and shell code are turned on. It only reads; it never changes anything.

The first line shows your workbench-core release and its Core API level. Modules state which Core API levels they work with. When a module's newest release needs a later level than yours, its row is followed by a `held` line. `wb update` fixes it: it updates core first, then the module.

```sh
wb status
```

The columns:

| Column | Meaning |
|---|---|
| `MODE` | What the module follows: `latest`, a `tag`, a `branch` or a `commit`. |
| `REF` | The tag, branch or commit it's on. |
| `SYNC` | `true` if the module updates by itself, `false` if you turned that off, `paused` if it comes from outside workbench and you haven't trusted it. |
| `LOAD` | `true` if its shell functions and aliases load, `false` if you turned that off, `blocked` if whoever manages the machine doesn't allow the module (see [`wb policy`](#wb-policy)). |
| `HOOKS_PENDING` | `true` if a setup step is waiting for your approval. Run `wb update <name>` to review it. |

A module whose `LOAD` reads `blocked` has a line under it saying why. Its files and settings stay where they are, and it loads again when the block is lifted. A module whose `SYNC` reads `paused` has a line under it saying why and how to change it. A module with a newer version waiting for you has a line naming that version.

When a file is waiting on your decision, a line says how many. `wb files status` lists them.

The last section lists any aliases workbench didn't set because you already had an alias or function of that name, or says `none`. It's as of your last interactive shell start. See [Alias and function clashes](existing-setups.md#alias-and-function-clashes).

### `wb update`

Downloads and applies the latest version of your modules now, without waiting for a scheduled update.

```sh
wb update            # every module
wb update shell      # one module
```

Your own edits to config files are never overwritten. If something needs your decision, `wb update` asks.

Modules with updates turned off (`wb sync disable`) are skipped by a bare `wb update`, but `wb update <name>` still updates them.

The same goes for modules that come from outside workbench and that you haven't trusted (see [`wb trust`](#wb-trust)). A bare `wb update` doesn't touch them. It checks whether a newer version exists and says so. `wb update <name>` fetches it. If the new version adds something the old one didn't have, such as a setup step, a service, an installer or a config block, `wb update <name>` lists it and asks first.

Core is always updated first. If a new core release arrived, that release updates the rest of your modules, so a module that needs it moves on in the same run.

### `wb functions`

Lists the shell functions, aliases and helper commands your modules provide, grouped by module.

```sh
wb functions                   # everything
wb functions git               # only names containing "git", or everything from a module named git
wb functions ssh gpg           # names containing "ssh" or "gpg"
wb functions --all             # include functions whose tools aren't installed yet
wb functions --no-aliases      # functions only
```

A function that needs a tool you don't have yet is listed separately, under "available once tooling is installed", with the `wb tools install` command that installs it.

Long output is shown a page at a time: space for the next page, Enter for the next line, `a` for the rest, `q` to stop. `--no-pager` turns that off for one run. To use another pager, set `WORKBENCH_PAGER`, for example `WORKBENCH_PAGER="less -FRX"`. Set it to `none` to turn paging off.

### `wb tools`

Lists and runs the installers your modules provide, for software such as `direnv`, `terraform` or `jq`. Nothing is installed unless you ask, and installers never run on a schedule.

```sh
wb tools list                  # every tool, with its module
wb tools list --status         # also show which tools are already installed
wb tools install direnv        # install one tool
wb tools install direnv jq     # install several
wb tools install all           # install everything (asks first)
wb tools upgrade               # upgrade every tool that's already installed
wb tools upgrade direnv        # upgrade one
```

`wb tools list` shows each tool with the module it comes from. Use the name in the TOOL column with `wb tools install` and `wb tools upgrade`:

```text
  MODULE      TOOL         STATUS
  ------      ----         ------
  containers  k9s          installed
  containers  lazydocker   not-installed
  shell       zoxide       installed
```

On a terminal too narrow for the table, each tool is shown as a block, titled `<module>/<tool>`. Piped output (`wb tools list | grep shell`) is always the table, one tool per line.

`wb tools upgrade` only touches tools that are already installed. It never installs something new.

`wb update` and `wb tools` are separate. `wb update` updates your modules. `wb tools` installs and upgrades the software those modules know how to install.

## Setting up a machine

### `wb install`

Sets up workbench on this machine. The installer runs it for you, so you normally only run it yourself to add a bundle.

```sh
wb install --bundle workstation                      # add a bundle
wb install --bundle workstation --keep-files         # keep all your existing config, without asking
wb install --bundle workstation --use-files --yes    # use workbench's config everywhere, without asking
wb install --yes                                     # install any missing tools without asking
```

If tools workbench needs are missing, `wb install` lists them with their packages and the install command, and asks before installing them. `--yes` answers yes to that question and to the `--use-files` confirmation.

`--accept-third-party` answers the question `wb add` asks about a module that isn't one of workbench's own, for a bundle that includes one. Without a terminal it is required.

`--use-files` backs up your existing config before replacing it. Add `--follow` to keep those files following their module even after you edit them; your edits are backed up each time.

### `wb apply`

Runs the same setup as `wb install` again: checks the tools workbench needs, the `wb` command on your `PATH`, and the line in your shell startup files.

```sh
wb apply
```

Run it after changing something by hand. An update to workbench itself runs it for you.

### `wb scheduler`

Turns background updates on or off for this machine. They're off until you turn them on.

```sh
wb scheduler enable      # check for updates in the background
wb scheduler status      # is it on, and is it running
wb scheduler disable     # turn it off
```

On Linux this is a systemd user timer. On macOS it's a launchd agent.

Background updates only touch modules whose updates are turned on. See [`wb sync`](#wb-sync).

### `wb uninstall`

Removes workbench itself: the `wb` command, the line in your shell startup files, the background timer, and workbench's own files.

```sh
wb uninstall --dry-run    # see what would happen, change nothing
wb uninstall
```

Your modules' config files stay in place and keep working. Their functions and aliases stop in new shells. Backups, your settings, and your SSH config and keys are left alone. The modules' background services are removed, and the note lists them. A service file that isn't workbench's is left where it is and named in the note.

It leaves a note at `~/workbench-removal-notes.md` that lists everything left behind, why, and how to remove each part. To take a module's config out too, run `wb remove <name> --restore` before uninstalling.

See [Uninstalling workbench](managing-modules.md#uninstalling-workbench).

## Managing modules

### `wb add`

Adds a module and installs it.

```sh
wb add cloud                                         # a module from the list
wb add devtools cloud ai                             # several at once
wb add awsconfd https://github.com/you/awsconfd.git  # from your own repository
wb add awsconfd git@github.com:you/awsconfd.git --private   # a private repository
```

A module from your own repository isn't a workbench module, so `wb add` shows what the module adds and where to read it, and asks once before adding it. The default is no. Without a terminal it refuses unless you pass `--accept-third-party`. Updates for it then wait until you name it; see [`wb trust`](#wb-trust).

If the module would touch config you already have, `wb add` asks first. See [If you already have config files](getting-started.md#if-you-already-have-config-files).

Useful options:

| Option | What it does |
|---|---|
| `--keep-files` | Keep your existing config, without asking. |
| `--use-files` | Use the module's config. Yours is backed up first. |
| `--skip-layer <id>` | Don't add the module's block to one of your config files. `<id>` is `gitconfig`, `ssh_config`, `tmux.conf` or `vimrc`. |
| `--private` | The repository is private. Workbench creates a deploy key for it. |
| `--allow-hooks` | Let the module run its own setup step after each update. Off unless you allow it. |
| `--allow-services` | Let the module install the background services it declares. Off unless you allow it. See [`wb services`](#wb-services). |
| `--accept-third-party` | Add a module that isn't one of workbench's own without the question. Needed without a terminal. |
| `--fork` | Register a fork of an official module under its official name. Without it, a name such as `git` only goes with its own repository. |

Adding back a module you removed doesn't need its URL again. Workbench shows the version you were on and the latest release, and asks which you want. `--latest` or `--keep-version` answers in advance.

### `wb remove`

Stops using a module. By default its config files stay where they are.

```sh
wb remove cloud              # stop using it, keep its config
wb remove cloud --restore    # stop using it, and put back what it replaced
```

`--restore` shows what it will put back and asks first.

If the module installed background services, they're removed too, so nothing keeps running for a module you no longer use. Adding it back installs them again without asking.

To remove workbench itself, use [`wb uninstall`](#wb-uninstall).

### `wb trust`

Lists where each module comes from, or lets one from outside workbench update by itself.

```sh
wb trust                     # every module, and where it comes from
wb trust awsconfd            # let awsconfd update by itself; asks first
wb trust awsconfd --yes      # no question (needed without a terminal)
wb trust --revoke awsconfd   # back to updating only when you name it
```

Modules come from one of three places. `official` modules are the ones in the [modules and bundles list](modules-and-bundles.md). `trusted` modules are from a repository you said you trust. Everything else is `third-party`.

Updates for a third-party module wait until you run `wb update <name>`. Trusting a module lets its repository's new versions install with a plain `wb update` and the background updates, and run in your shell without review, so trust only a repository you control or whose owner you would give your login to. Trust belongs to the repository: if the module's URL changes, it goes back to third-party.

### `wb policy`

Shows what the policy file on this machine allows, refuses and trusts. It only reads.

```sh
wb policy check                                  # your modules, and the verdict for each
wb policy check https://github.com/acme/tools    # a repository you haven't added
wb policy check --file ./policy.conf             # a file that isn't installed yet
```

Whoever manages a machine can limit which modules people add by putting rules in `/etc/workbench/policy.conf`. Without that file, nothing is limited. `wb policy check` says whether the file can be used, what each of your modules and each repository you name would get, and anything in the file that has no effect. It exits with 1 when the file can't be used.

Administrators: [Choosing which modules a machine may use](managed-machines.md) has the rules, examples and a rollout plan.

### `wb revert`

Goes back to an earlier version of a module that's still on this machine, and stays there. It doesn't need the network.

```sh
wb revert shell --list       # the versions on this machine
wb revert shell              # go back one version
wb revert shell v1.4.0       # go back to a version from the list
wb track shell --latest      # follow new releases again
```

Workbench keeps the last 3 versions of each module. For anything older, use `wb track <name> --tag <tag>`.

### `wb track`

Sets which version a module follows, then updates it.

```sh
wb track shell --latest            # the newest release (the default)
wb track shell --rc                # the newest version, release candidates included
wb track shell --tag v1.2.0        # one release, and stay there
wb track shell --commit 3f2a9c1    # one commit, and stay there
wb track shell --branch my-fix     # a branch, checked for changes often
```

While any module follows a branch, background updates check every 5 minutes instead of weekly.

A release candidate is a test version of a change, published before it's released, such as `v1.3.0-rc.2`. A module on `--rc` gets candidates as soon as they're out, and moves to the release (`v1.3.0`) when that comes out. `wb track <name> --latest` goes back to releases only, which can mean an older version than the candidate you were on.

### `wb dev`

A guided version of `wb track`. It asks, module by module, what each should follow.

```sh
wb dev           # go through every module
wb dev shell     # just one
```

Use `wb track` when you already know what you want.

### `wb sync`

Turns updates for one module on or off. A module with updates off keeps working on the version it has.

```sh
wb sync disable shell    # stop updating it
wb sync enable shell     # start again
```

This is separate from [`wb scheduler`](#wb-scheduler), which turns background updates on for the whole machine. A module only updates in the background when both are on.

Turning updates off doesn't touch the module's background services (see [`wb services`](#wb-services)).

### `wb load`

Turns a module's shell functions, aliases and prompt setup on or off in new shells. Updates and config files carry on. Use it to find out whether a module's shell code is causing a problem.

```sh
wb load disable shell    # new shells don't load it
wb load enable shell     # load it again
```

A shell that's already open keeps what it loaded. Open a new terminal to see the change. Background services (see [`wb services`](#wb-services)) keep running.

Which one do you want?

| You want to | Run |
|---|---|
| Stop its shell code. Updates and config stay on. | `wb load disable <name>` |
| Stop its updates. Everything keeps working. | `wb sync disable <name>` |
| Take out one of its config files. | `wb files restore <name> <file>` |
| Stop using it. Its config stays in place. | `wb remove <name>` |
| Stop using it and take its config out. | `wb remove <name> --restore` |

### `wb services`

Some modules declare background services: a command that runs at login, or when a file or directory changes. Workbench installs them as systemd user units on Linux and launchd agents on macOS. Nothing is installed until you allow it, once per module, on each machine.

```sh
wb services                    # list them, with their state and triggers
wb services enable awsconfd    # show what they run, ask, then install
wb services enable awsconfd --yes   # no question (needed without a terminal)
wb services disable awsconfd   # remove them and stop allowing them
```

`wb status` shows the same states under each module that declares services.

| State | Meaning |
|---|---|
| `installed` | In place, and you allowed this definition. |
| `not enabled` | The module declares it. You haven't allowed it. Run `wb services enable <name>`. |
| `pending approval` | The module changed what runs or when. Run `wb update <name>` in a terminal to see the change and decide. |
| `no service manager` | No user systemd or launchd here: a container, or WSL without systemd. |
| `skipped: <file> isn't workbench's` | A file you made is already at the unit's path. It's left alone. |
| `not on this platform` | The service is for the other operating system. |

What you allow is the definition: each service's name, command and triggers. A new release that only changes the code behind a service you allowed doesn't ask again. One that changes what runs, or when, does, the next time you run `wb update` in a terminal. A background update leaves the installed units as they are.

[`wb remove`](#wb-remove) and [`wb uninstall`](#wb-uninstall) remove a module's services. [`wb sync`](#wb-sync) and [`wb load`](#wb-load) leave them running. See [Troubleshooting](troubleshooting.md) if services stop when you log out.

### `wb module`

Shows what a module says about itself.

```sh
wb module info shell     # where it comes from, what it follows, and a description
wb module docs shell     # its own help or README, then a list of its doc topics
wb module docs containers stacks   # one of its doc topics
```

`wb module docs` output is paged like `wb`'s other long output.

`wb module reset <name> <file>` is the same as [`wb files use`](#wb-files).

## Your config files

### `wb files`

Shows and manages the config files modules put on your machine, and the blocks they add to your own files. [Your config files](config-files.md) explains the ideas behind these commands.

```sh
wb files status                      # every file, and anything waiting on you
wb files status shell                # one module's files
wb files diff shell tmux.conf        # your copy against the module's
wb files resolve shell all           # decide about everything of shell's that's waiting
wb files resolve shell vimrc use     # add a module's defaults where you have no config (or keep)
wb files use shell tmux.conf         # use the module's version (yours is backed up)
wb files use shell all               # every file the module ships
wb files restore shell tmux.conf     # put back what you had before
wb files policy                      # show every file's policy
wb files policy shell tmux.conf skip # never touch this file again
wb files settle                      # put workbench's blocks back where they belong
```

A file can be named by its path (`~/.config/tmux/tmux.conf`), its filename (`tmux.conf`), or, for a block in your own config, the tool's name (`gitconfig`, `ssh_config`, `tmux.conf`, `vimrc`).

For `gitconfig`, `use` replaces only the settings the module also sets. [Your config files](config-files.md) lists what each tool keeps.

Anything that writes shows a preview, says where backups go, and asks first.

### `wb settings`

Finds and opens your own settings, so you don't have to remember where they are. With no subcommand, it lists your settings file and the override files your modules deployed, numbered, and asks which one to edit.

```sh
wb settings              # list them and pick one to edit
wb settings edit         # open settings.sh
wb settings edit shell   # open the shell module's overrides file
wb settings path         # print settings.sh's path, for scripts
```

`settings.sh` is read before modules load and again at the end, so what you set there wins. A module's overrides file holds that module's defaults, deployed once for you to change. Only modules that ship one have it, and `settings.sh` wins over it.

`wb` reads the `WORKBENCH_` settings in these files too, so `WORKBENCH_ALLOW_AUR=true` reaches `wb tools install` with or without `export` in front. A value already in your environment wins, so `WORKBENCH_ALLOW_AUR=false wb tools install <name>` overrides the file for one run. The background sync timer doesn't read these files.

The editor is `VISUAL`, then `EDITOR`, then `nano`, `vim` or `vi`. After you save, workbench checks the file for syntax errors and offers to open it again if it finds one.

## Your shell

### `wb reload`

Reloads workbench into the shell you're in. Commands that change what's installed already do this for you. Use it after a background update, or after adding your own files to `~/.config/workbench/local/`.

```sh
wb reload
```

### `wb version`

Shows which version of workbench you have, its Core API level, and the version of each script it loaded. A module that needs a later Core API level than yours stays on its current release until core is updated. `wb update` does both.

```sh
wb version
```

### `wb completion`

Prints the tab-completion script for bash or zsh. Completion is set up for you, so you don't normally need this.

```sh
wb completion bash
wb completion zsh
```

Tab completes command and sub-command names, the modules, bundles and tools on your machine, and each command's flags once you type a dash (`wb add --pr<Tab>`). For `wb module reset <name>` and `wb files use <name>`, it offers that module's own files, and `all`.

### `wb help`

Lists every command, grouped. With a command name, shows everything that command can do.

```sh
wb help
wb help files
wb files --help    # the same thing
```
