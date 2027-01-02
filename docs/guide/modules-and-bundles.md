# Modules and bundles

Workbench is a small core plus modules. Each module adds one area, such as git, ssh or cloud tooling, and works with only core installed.

A bundle is a named set of modules you add in one step. Use a bundle for a planned setup, or add modules one at a time.

## Bundles

| Bundle | Modules |
|---|---|
| `workstation` | git, gpg, ssh, shell, distro |
| `server` | git, ssh, shell, distro |
| `minimal` | git, ssh |
| `full` | every module in the table below |

Install a bundle when you first install workbench:

```sh
curl -fsSL https://raw.githubusercontent.com/GingerGraham/workbench-core/main/bootstrap.sh | bash -s -- --bundle workstation
```

Or add one to a machine that already has workbench:

```sh
wb install --bundle server
```

## Modules

| Module | What it adds |
|---|---|
| [`git`](https://github.com/GingerGraham/workbench-git) | Git identity, multi-context project management, and CLI-wiring helpers |
| [`gpg`](https://github.com/GingerGraham/workbench-gpg) | GPG day-to-day and key-lifecycle management |
| [`ssh`](https://github.com/GingerGraham/workbench-ssh) | Hardened SSH client config, agent routing, and pinned forge host keys |
| [`shell`](https://github.com/GingerGraham/workbench-shell) | Shell, editor and prompt layer: aliases, direnv, fzf, and the omp/starship/omz prompt engines |
| [`cloud`](https://github.com/GingerGraham/workbench-cloud) | AWS/Azure/GCP CLI aliases and installers |
| [`iac`](https://github.com/GingerGraham/workbench-iac) | Terraform/OpenTofu/Terragrunt/Ansible aliases and installers |
| [`containers`](https://github.com/GingerGraham/workbench-containers) | Docker/Podman/Kubernetes aliases and installers |
| [`security`](https://github.com/GingerGraham/workbench-security) | Security scanners, signing tooling, password manager CLIs/apps, and LUKS2+TPM2 disk encryption management |
| [`ai`](https://github.com/GingerGraham/workbench-ai) | Installers for AI CLIs (Claude Code, GitHub Copilot CLI, Antigravity, Specify/spec-kit), and what agents' command sandboxes need on Linux |
| [`desktop`](https://github.com/GingerGraham/workbench-desktop) | GUI desktop app installers and Flatpak |
| [`devtools`](https://github.com/GingerGraham/workbench-devtools) | Go/Python/Node dev environment wiring, plus nvm/Edit/jq/uv/mise/snapd and code editor (VS Code, Zed) installers |
| [`distro`](https://github.com/GingerGraham/workbench-distro) | Distro updates, release upgrades and DNF tuning: `distro-update`, `distro-upgrade`, `dnf-update`, `apt-update`, and per-distribution release-upgrade commands |

Add modules by name. You can add several at once:

```sh
wb add cloud iac
```

A module's commands are ready to use as soon as `wb add` finishes.

## Next steps

- [Getting started](getting-started.md) walks through installing workbench and adding your first modules.
- [Updating, pausing and removing modules](managing-modules.md) covers pinning a module to a version and removing one.
- [Command reference](commands.md) lists every `wb` command.
- To add a module that isn't in this list, such as one from your own repository, see [Add modules](getting-started.md#add-modules).
- If you manage machines and want to limit which modules people can add, see [Choosing which modules a machine may use](managed-machines.md).
