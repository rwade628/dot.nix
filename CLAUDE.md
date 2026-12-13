# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is Ryan's dotfiles configuration, managed as a Nix flake using `flake-parts`. It provisions three hosts across two platforms — one NixOS: **loki** (headless WSL server); and two Darwin: **idun** (personal Apple Silicon Mac) and **brokkr** (work Mac, a Work host — see `docs/adr/0007-work-hosts.md` and `docs/work-host-setup.md`), both via nix-darwin. The config uses home-manager for user environments, catppuccin for theming (mocha/lavender), and supports Niri and Plasma desktops (neither currently exercised by an active host — both stay maintained for whenever a desktop host returns). See `docs/adr/0001-darwin-platform-support.md` for why the Darwin tree is a sibling of the NixOS one rather than a shared abstraction.

## Key Commands

```bash
# Enter development shell (provides nix, nixos-rebuild, home-manager, nh, etc.)
nix develop

# Rebuild a specific host
nixos-rebuild switch --flake .#nixosConfigurations.<hostname>
# Example:
nixos-rebuild switch --flake .#nixosConfigurations.loki

# Preferred local rebuild (uses nh, shorter output, auto-generation-diffing)
nh os switch . --hostname <hostname>

# Build a host without switching
nixos-rebuild build --flake .#nixosConfigurations.<hostname>

# Home-manager switch (runs via nixos-rebuild modules)
home-manager switch --flake .#homeConfigurations.<hostname>.<user>

# Validate the flake (evaluates all outputs, including host assertions)
nix flake check

# Update flake inputs
nix flake update

# Check rebuild status
yay rebuild

# Clean old generations (configured via nh)
nh clean all --keep 10 --keep-since 10d
```

NixOS hosts are defined in `hosts/x86/<hostname>/default.nix` and imported by `modules/flake/nixos.nix` via `mkHost`; Darwin hosts live in `hosts/darwin/<hostname>/default.nix` and are imported by `modules/flake/darwin.nix` via `mkDarwinHost`. The `lib.custom.getHostsData pkgs` function evaluates all host specs for inspection.

## Architecture

```
flake.nix                          # Root flake, declares inputs + delegates to flake-parts
├── modules/flake/                 # flake-parts pieces
│   ├── nixos.nix                  # Generates nixosConfigurations per host
│   ├── darwin.nix                 # Generates darwinConfigurations per host (mkDarwinHost)
│   ├── overlays.nix               # Package overlays (additions, modifications, stable/unstable namespaces)
│   ├── packages.nix               # Exposes pkgs/* as flake packages
│   └── devshell.nix               # perSystem dev shell with all dev tools
├── modules/global/                # Shared spec modules (type definitions)
│   └── host-spec.nix              # HostSpec option types (network, mounts, DE, user, flags)
├── modules/nixos/                 # NixOS modules
│   ├── core/                      # Shared across all hosts: nix, ssh, user, fonts, packages, services
│   ├── desktop/                   # niri/ and plasma/ system-level DE config
│   ├── hardware/                  # audio.nix
│   └── services/                  # ddcutil, plymouth, gaming (steam/gamescope/lutris/sunshine)
├── modules/darwin/                # nix-darwin modules (standalone; shares nothing with modules/nixos)
│   └── core/                      # default, user, packages, services, fonts, homebrew (GUI casks + brew PATH)
├── modules/home/                  # Home-manager modules
│   ├── core/                      # Shared user config: neovim, zsh, bash, git, ssh, direnv, tmux, etc.
│   ├── desktop/                   # niri/ and plasma/ user-level DE config (binds, windows, apps)
│   ├── gaming/                    # mangohud, lsfgvk
│   ├── hosts/                     # Per-host user overrides (loki/, idun/, brokkr/)
│   ├── users/ryan/                # User-level config + theme
│   └── utilities/                 # xdg, mullvad
├── hosts/x86/<hostname>/          # Per-host NixOS configuration drop-ins
│   ├── default.nix                # Imports core modules + host-specific services
│   └── *.nix                      # Host-specific overrides (networking, mounts, nvidia, etc.)
├── hosts/darwin/<hostname>/       # Per-host Darwin configuration drop-ins (idun/, brokkr/)
│   └── default.nix                # Imports modules/darwin/core + host-specific config
├── lib/                           # Custom library (scanPaths, relativeToRoot, getHostConfig, mkAppriseUrl)
├── pkgs/                          # Custom packages (wine-app-wrapper.nix)
└── docs/agents/                   # Agent instructions: issue-tracker, triage-labels, domain
```

### Spec/Implementation Pattern

Host data uses a two-file pattern with `lib.evalModules`:

- **Spec** (`modules/global/host-spec.nix`): defines option types and validation assertions
- **Implementation** (`lib/hosts.nix`): provides concrete values

This enables type-safe config access via `host.*` in specialArgs. Validation runs at flake evaluation time (e.g., VPN without WireGuard, mutually exclusive DEs, minimal hosts without desktop).

### Module Loading

`lib.custom.scanPaths` recursively scans directories for `.nix` files (excluding `default.nix`) and returns paths for import. Each host's `default.nix` uses this to auto-import its drop-in files. The core modules are always explicitly imported: `(lib.custom.relativeToRoot "modules/nixos/core")`.

### Secrets

All secrets are sops-nix (see `docs/adr/0006-sops-nix-replaces-git-crypt-for-secrets.md` — git-crypt was fully removed once every consumer migrated). Each host has its own `hosts/<platform>/<hostname>/secrets.yaml`, decryptable only by that host's age key — derived at activation time from its own SSH host key (`sops.age.sshKeyPaths`), no separate key file to manage. A Common secrets file (`secrets/common.yaml`) is encrypted to every host's key for values every host should have (git identity, the shared server SSH key). Recipients are declared in `.sops.yaml`. `modules/nixos/core/sops.nix` wires this per-host, guarded by `builtins.pathExists` so a newly-added host with no `secrets.yaml` yet just gets no sops secrets wired rather than failing evaluation. `hashedPassword` is sourced as `hashedPasswordFile` (via `modules/nixos/core/user.nix`) so the value never lands in the Nix store.

### Host Characteristics

Each host declares flags in `lib/hosts.nix`:

- `isServer` — role label only (headless, always-on network service); no functional effect on packages or home-manager — see `hasDesktop` for GUI package gating (`docs/adr/0002-hasdesktop-flag.md`)
- `isMinimal` — home-manager is always enabled; this only chooses whether it imports just `modules/home/core` (`true`) or `modules/home/users/<name>` (`false`, default), which adds that host's `modules/home/hosts/<hostname>` overrides
- `isExternal` — not on local network
- `isWork` — employer-owned machine: shared terminal environment only; no sops/Common secrets, personal SSH keys, Homelab tooling, sshd, passwordless sudo, or machine-name setting. Reads Attic over the LAN rather than the tailnet (`docs/adr/0008-work-hosts-read-fafnir-over-the-lan.md`). Its private values (`user.osName`, `user.gitIdentity`, `fafnirEndpoint`, `fafnirResolver`) come from a Work wrapper flake on the machine, never `lib/hosts.nix` (the repo is public)
- `niri` / `plasma` — mutually exclusive desktop environments

Assertions prevent invalid combinations (both DEs, minimal+desktop, VPN without WireGuard, Work host with personal SSH keys/config).

## Important Conventions

- **stateVersion**: `system.stateVersion` is `25.11` on all hosts; home-manager's `home.stateVersion` defaults to `25.05` (`modules/home/core/default.nix`) except for `root`, which is pinned to `25.11` (`modules/nixos/core/user.nix`)
- **unfree**: enabled globally (`nixpkgs.config.allowUnfree = true`)
- **Wayland-first**: all DE configs target Wayland (Niri native, Plasma via SDDM Wayland)
- **Catppuccin**: mocha flavor with lavender accent, auto-enabled everywhere
- **Binary caches**: cache.nixos.org, nix-community, and Attic (`fafnir`) in the homelab cluster, reached through `hostSpec.fafnirEndpoint` (tailnet address by default; a Work host's wrapper supplies the LAN one, plus a macOS per-name resolver via `fafnirResolver`, see ADR-0008) — CI is the only writer (`docs/adr/0005-nix-cache-moves-to-cluster-ci-builds-all-platforms.md`). Fafnir is pinned to `?priority=30` so it wins over cache.nixos.org (40) and nix-community (both advertise 41). CI pushes each host's full closure, upstream-signed paths included (`--ignore-upstream-cache-filter`), because cache.nixos.org's local Fastly POP is slow
- **IPv6**: disabled on all hosts
- **SSH**: key-based auth only, root login disabled, mosh enabled
- **Timezone**: America/New_York
- **Locale**: en_US.UTF-8

## Adding a New Host

1. Add entry to `lib/hosts.nix` under `hostSpec` with network, user, and flags
2. Create `hosts/x86/<hostname>/default.nix` importing core modules and host-specific config
3. Optionally add host-specific drop-in files (mounted auto-scanned by `scanPaths`)
4. If user config needed, add `modules/home/hosts/<hostname>/`
5. Create `hosts/x86/<hostname>/secrets.yaml` (add the host's age key to `.sops.yaml` first) with at least `hashedPassword` — there's no fallback path anymore, so the user account has no password until this exists

## Adding a New NixOS Module

Place in `modules/nixos/` under the appropriate subdirectory (core, desktop, hardware, services). The module should be a standalone `.nix` file accepting standard NixOS module arguments (`config`, `lib`, `pkgs`, `host`, `inputs`, ...). It will be auto-scanned if placed in a subdirectory, or explicitly imported in a host's `default.nix`.

## Adding a New Home-Manager Module

Place in `modules/home/` under the appropriate subdirectory. Core modules are shared across all hosts; host-specific overrides go under `modules/home/hosts/<hostname>/`. User-level config lives under `modules/home/users/ryan/`.

## Agent skills

### Issue tracker

Issues and PRDs live as GitHub issues, managed via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default label vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: root `CONTEXT.md` + `docs/adr/`. See `docs/agents/domain.md`.

## Gotchas

- **`lib.custom` availability**: propagated into home-manager modules by extending `lib` itself in `specialArgs` (`modules/flake/nixos.nix`), not via `extraSpecialArgs`. Reference it as `lib.custom.*`, not as a standalone arg.
- **`nh` config lives in home-manager, not the NixOS module**: `programs.nh` is set in `modules/home/core/default.nix`, keyed off `config.home.sessionVariables.FLAKE` — not `modules/nixos/core/default.nix`. nix-darwin has no system-level `programs.nh` module, so this is the only way `nh` reaches idun. Exception: NixOS hosts also set the system `programs.nh.clean` in `modules/nixos/core/default.nix`, because the home-manager clean only runs `nh clean user` and never prunes system generations.
- **`FLAKE` env var**: set via `lib.mkDefault` in `modules/home/core/default.nix` to `<homeDirectory>/git/dot.nix` (Work hosts: `<homeDirectory>/.config/nix-darwin`, the wrapper flake). `homeDirectory` itself comes from `users.users.<osName>.home`, so `/home/...` vs `/Users/...` needs no per-host override.
- **Work host private values**: `darwinConfigurations.brokkr` in this repo builds with placeholders (CI only). The real config is the wrapper flake calling `outputs.lib.mkDarwinSystem { hostName; hostSpec; }` — keep that function's signature stable, or the work Mac breaks on its next `nix flake update`.
- **`scanPaths` skips `default.nix`**: any `default.nix` in an auto-scanned directory must be imported explicitly elsewhere — it is never picked up by the scan itself.
- **`neovim.nix` is a redirect**: `modules/home/core/neovim.nix` just imports `./neovim/`; the real config lives in that subdirectory.
- **Wine package**: use `wineWow64Packages.full` (or `.waylandFull`/`.stable`), not `wineWowPackages.full`.
- **Not every host has a sops `secrets.yaml` yet**: `modules/nixos/core/sops.nix` only wires sops-nix for hosts where `hosts/x86/<hostname>/secrets.yaml` exists — relevant if you're adding a new host before creating its secrets file (see "Adding a New Host"); such a host simply has no sops secrets wired, not a fallback to anything.
- **NixOS/Home Manager lookups**: prefer the `nixos` MCP server's `nix`/`nix_versions` tools over guessing option names or package attributes — nixpkgs moves faster than training data.
