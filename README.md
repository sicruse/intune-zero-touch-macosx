# Intune macOS Workstation Provisioning

Shell scripts for automated macOS workstation setup, deployed via [Microsoft Intune](https://learn.microsoft.com/en-us/mem/intune/). These scripts silently install and configure applications and system-level preferences — without requiring user interaction or password prompts — for two workstation profiles:

- **Business Workstation** — productivity apps, communications, and security tools for all employees.
- **Developer Workstation** — IDEs, CLI tools, databases, and container infrastructure layered on top of the business baseline.

## Table of Contents

- [Overview](#overview)
- [Workstation Profiles](#workstation-profiles)
- [Architecture](#architecture)
- [Scripts](#scripts)
  - [homebrew.sh](#homebrewsh)
  - [business-apps.sh](#business-appssh)
  - [dev-tools.sh](#dev-toolssh)
  - [docker-config.sh](#docker-configsh)
  - [touchid_sudo.sh](#touchid_sudosh)
  - [log-rotation.sh](#log-rotationsh)
- [Execution Order](#execution-order)
- [Logging](#logging)
- [Design Principles](#design-principles)
- [Requirements](#requirements)
- [License](#license)

## Overview

When a Mac is enrolled in Intune, the management agent can execute shell scripts on the device. This project uses that capability to provision workstations in a zero-touch, unattended fashion. Each script is self-contained, idempotent, and safe to re-run — suitable for both initial provisioning and ongoing configuration drift remediation.

Scripts are composed into profiles using Intune's assignment groups. A business workstation receives the base scripts; a developer workstation receives those plus the developer-specific scripts.

## Workstation Profiles

| Profile | Scripts Deployed |
|---------|-----------------|
| **Business** | `homebrew.sh` &#8594; `business-apps.sh` + `touchid_sudo.sh` + `log-rotation.sh` |
| **Developer** | Everything in Business + `dev-tools.sh` &#8594; `docker-config.sh` |

### Business Workstation

Covers the standard employee toolset — web browser, messaging, AI assistant, screen recording, window management, and hardware authentication.

| Cask | Application |
|------|-------------|
| `claude` | Claude Desktop |
| `google-chrome` | Google Chrome |
| `slack` | Slack |
| `loom` | Loom Screen Recorder |
| `rectangle` | Rectangle Window Manager |
| `yubico-authenticator` | Yubico Authenticator |
| `chatgpt` | ChatGPT Desktop |
| `chatgpt-atlas` | ChatGPT Atlas Browser |

### Developer Workstation

Adds development-specific tools on top of the business baseline — IDEs, AI coding assistants, database clients, CLI utilities, and container infrastructure.

| Cask | Application |
|------|-------------|
| `1password-cli` | 1Password CLI |
| `claude-code` | Claude Code |
| `cursor` | Cursor IDE |
| `github` | GitHub Desktop |
| `pgadmin4` | pgAdmin 4 |
| `dbvisualizer` | DbVisualizer |
| `docker-desktop` | Docker Desktop |

## Architecture

```
┌──────────────────────────────────────────────────────────┐
│                   Microsoft Intune                       │
│              (MDM / Script Deployment)                   │
└──────────────┬───────────────────────────────────────────┘
               │  Deploys & executes scripts
               ▼
┌──────────────────────────────────────────────────────────┐
│                    macOS Device                          │
│                                                         │
│  ┌─────────────────────────────────────────────────────┐ │
│  │  Phase 1 — Foundation (root)                        │ │
│  │  ┌──────────────┐  ┌────────────────────────┐      │ │
│  │  │ homebrew.sh  │  │ touchid_sudo.sh        │      │ │
│  │  │ Xcode CLT +  │  │ Enable Touch ID        │      │ │
│  │  │ Homebrew     │  │ for sudo               │      │ │
│  │  └──────┬───────┘  └────────────────────────┘      │ │
│  │         │                                           │ │
│  │         ▼                                           │ │
│  │  Phase 2 — Applications (user)                      │ │
│  │  ┌──────────────────┐  ┌──────────────┐            │ │
│  │  │ business-apps.sh │  │ dev-tools.sh │            │ │
│  │  │ All workstations │  │ Dev only     │            │ │
│  │  └──────────────────┘  └──────┬───────┘            │ │
│  │                               │                     │ │
│  │                               ▼                     │ │
│  │  Phase 3 — Post-Install Config (root, dev only)     │ │
│  │  ┌──────────────────┐  ┌────────────────────┐      │ │
│  │  │ docker-config.sh │  │ log-rotation.sh    │      │ │
│  │  │ Docker helper +  │  │ newsyslog for      │      │ │
│  │  │ dir setup        │  │ /var/log/intune    │      │ │
│  │  └──────────────────┘  └────────────────────┘      │ │
│  └─────────────────────────────────────────────────────┘ │
│                                                         │
│  Logs: /var/log/intune/         (root scripts)          │
│        ~/Library/Logs/intune/   (user scripts)          │
└──────────────────────────────────────────────────────────┘
```

## Scripts

### `homebrew.sh`

**Runs as:** root
**Logs to:** `/var/log/intune/homebrew.log`

Installs [Homebrew](https://brew.sh) for the logged-in console user. This is the foundational script — all application installs depend on it.

**What it does:**

1. Detects the currently logged-in console user (since Intune runs scripts as root).
2. Installs Xcode Command Line Tools silently via `softwareupdate` (avoids the GUI dialog that `xcode-select --install` would trigger).
3. Temporarily grants the user admin privileges and passwordless sudo (required by the Homebrew installer), then **revokes both immediately** after installation completes.
4. Installs Homebrew non-interactively under the user's account.
5. Ensures the user's `~/.zshrc` includes Homebrew's shell environment (`eval "$(brew shellenv)"`), with support for both Apple Silicon (`/opt/homebrew`) and Intel (`/usr/local`) paths.
6. Respects an opt-out marker file at `~/.config/intune/skip-zshrc` for users who manage their own shell configuration.

### `business-apps.sh`

**Runs as:** logged-in user
**Logs to:** `~/Library/Logs/intune/business-apps.log`

Installs standard business applications via `brew bundle` using a dynamically generated Brewfile. Deployed to all workstation profiles. All casks are installed to `~/Applications` (user-scoped, not system-wide).

**Platform gating:**

- `chatgpt` — skipped on macOS < 14 or Intel Macs (requires Apple Silicon).
- `chatgpt-atlas` — skipped on macOS < 14 or Intel Macs (requires Apple Silicon).

### `dev-tools.sh`

**Runs as:** logged-in user
**Logs to:** `~/Library/Logs/intune/dev-tools.log`

Installs developer applications via `brew bundle` using a dynamically generated Brewfile. Deployed only to developer workstations. All casks are installed to `~/Applications`.

**Platform gating:**

- `docker-desktop` — skipped on macOS < 14 (Sonoma).

### `docker-config.sh`

**Runs as:** root
**Logs to:** `/var/log/intune/docker-config.log`

Performs privileged post-install configuration for Docker Desktop so that the user is **never prompted for a password** on first launch. Only deployed to developer workstations.

**What it does:**

1. Pre-creates `/usr/local/bin` and `/usr/local/cli-plugins` with user ownership (required for Docker's symlinks on Apple Silicon, where these directories aren't managed by Homebrew).
2. Locates Docker Desktop in `~/Applications` or `/Applications`.
3. Installs Docker's privileged networking helper (`com.docker.vmnetd`) and its launchd plist, then loads the daemon. This eliminates the `osascript` password prompt Docker would otherwise show on first launch.
4. Compares the installed helper binary to the current Docker version and skips if already up to date.

### `touchid_sudo.sh`

**Runs as:** root
**Logs to:** `/var/log/intune/touchid_sudo.log`

Enables Touch ID authentication for `sudo` commands in the terminal.

**What it does:**

1. Copies `/etc/pam.d/sudo_local.template` to `/etc/pam.d/sudo_local` (the Apple-recommended approach since macOS Sonoma).
2. Uncomments the `pam_tid.so` authentication line.
3. Skips if Touch ID sudo is already enabled.

### `log-rotation.sh`

**Runs as:** root
**Logs to:** `/var/log/intune/log-rotation.log`

Deploys a `newsyslog` configuration to automatically rotate all Intune script logs in `/var/log/intune/`.

**Rotation policy:**

- Applies to all `*.log` files in `/var/log/intune/`.
- Retains **5** rotated copies per log file.
- Rotates when a log reaches **1 MB**.
- Uses gzip compression and sequential numbering (`GN` flags).
- Performs a dry-run validation after writing the config.

## Execution Order

### Business Workstation

| Order | Script | Depends On | Privilege |
|-------|--------|------------|-----------|
| 1 | `homebrew.sh` | — | root |
| 2 | `business-apps.sh` | `homebrew.sh` | user |
| — | `touchid_sudo.sh` | none (independent) | root |
| — | `log-rotation.sh` | none (independent) | root |

### Developer Workstation

| Order | Script | Depends On | Privilege |
|-------|--------|------------|-----------|
| 1 | `homebrew.sh` | — | root |
| 2 | `business-apps.sh` | `homebrew.sh` | user |
| 3 | `dev-tools.sh` | `homebrew.sh` | user |
| 4 | `docker-config.sh` | `dev-tools.sh` (installs Docker) | root |
| — | `touchid_sudo.sh` | none (independent) | root |
| — | `log-rotation.sh` | none (independent) | root |

`touchid_sudo.sh` and `log-rotation.sh` have no dependencies on the other scripts and can run at any point.

## Logging

Every script follows a consistent logging pattern:

- **Dual output** — all output is written to both a log file and stdout/stderr (captured by the Intune agent).
- **ISO 8601 timestamps** — every log line is prefixed with a UTC timestamp.
- **Diagnostic header** — each script logs its PID, executing user, macOS version, architecture, and local date at startup.
- **Exit trap** — the final exit code is always logged, regardless of how the script terminates.

**Log locations:**

| Script | Log File |
|--------|----------|
| `homebrew.sh` | `/var/log/intune/homebrew.log` |
| `docker-config.sh` | `/var/log/intune/docker-config.log` |
| `touchid_sudo.sh` | `/var/log/intune/touchid_sudo.log` |
| `log-rotation.sh` | `/var/log/intune/log-rotation.log` |
| `business-apps.sh` | `~/Library/Logs/intune/business-apps.log` |
| `dev-tools.sh` | `~/Library/Logs/intune/dev-tools.log` |

## Design Principles

- **Idempotent / Re-entrant** — every script checks current state before acting and is safe to run repeatedly. Running a script twice produces the same result as running it once.
- **Zero-touch** — no user interaction, no password prompts, no GUI dialogs. Everything runs silently in the background.
- **Composable** — scripts are building blocks assigned to workstation profiles through Intune groups. Business gets the base set; developers get additional scripts layered on top.
- **Least privilege** — temporary privilege escalations (admin group membership, passwordless sudo) are granted only when necessary and revoked immediately after use.
- **Defensive** — `set -euo pipefail` is enabled in every script. Exit traps ensure cleanup runs even on failure. Sudoers files are validated with `visudo` before use.
- **Enrollment-aware** — scripts that depend on the console user detect and abort when the active session belongs to `_mbsetupuser`, the transient account macOS uses during Intune device setup. This prevents configuration from targeting a temporary account before the real user has signed in.
- **Architecture-aware** — scripts detect Apple Silicon vs. Intel and adjust Homebrew paths and application compatibility accordingly.
- **Observable** — comprehensive logging with timestamps, diagnostic context, and exit status tracking makes troubleshooting straightforward from the Intune console or on-device.

## Requirements

- **macOS 13** (Ventura) or later
- **macOS 14** (Sonoma) or later for Docker Desktop and ChatGPT
- **Apple Silicon** required for ChatGPT Desktop
- **Microsoft Intune** enrollment for automated deployment
- **Internet access** for Homebrew and cask downloads

## License

Copyright (c) 2025–2026 **Si Cruse Consulting, LLC**. All rights reserved.

**Author:** Si Cruse

This software is proprietary. Unauthorized copying, distribution, or use of this software, via any medium, is strictly prohibited without prior written permission from Si Cruse Consulting, LLC.
