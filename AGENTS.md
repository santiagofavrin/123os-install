# AGENTS.md

This file provides guidance to AI coding agents working in this repository — Claude Code, Droid, Cursor, and any other. It is the single source of truth; there is no separate `CLAUDE.md`.

## What this project is

A single-file Bash bootstrap script (`install.sh`) meant to be run on a **fresh machine** (before SSH keys or dotfiles exist) via:

```sh
curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/install.sh | bash
```

It installs git if missing, prompts for auth credentials, clones the private `santiagofavrin/123os` repo, then hands off to that repo's own `bin/install.sh`.

This repo is public precisely so a bare machine with nothing but `curl` can reach it. Everything that requires the `123os` source tree to already exist on disk belongs in `123os/bin/`, not here.

## Relationship to the 123os repo

`install.sh` hardcodes two things about [`santiagofavrin/123os`](https://github.com/santiagofavrin/123os): the repo slug and the `bin/install.sh` handoff path. If either is renamed or moved on that side, update this repo in the same session. `123os/AGENTS.md` carries the mirror of this note.

## Testing

There is no test suite. Before committing, check all three:

```sh
bash -n install.sh          # syntax
shellcheck install.sh       # lint
bash install.sh --dry-run   # behaviour
```

Dry-run prints what would be executed without making any changes to the system: no packages installed, no clone, no handoff.

## Architecture

The entire installer is `install.sh` — a single Bash script. Execution flow:

1. `check_connectivity` — verifies internet access
2. `install_prerequisites` — installs git via distro package manager if absent
3. `collect_configuration` — interactive prompts for clone dir and auth (HTTPS PAT or SSH key)
4. `confirm_plan` — summary + Y/n prompt before any mutations
5. `clone_repo` — clones `santiagofavrin/123os`, passing credentials via `GIT_ASKPASS` (HTTPS) or `GIT_SSH_COMMAND` (SSH) — never embedded in the URL
6. `run_installer` — `exec bash ${CLONE_DIR}/bin/install.sh`

`INSTALLER_VERSION` at the top of the script is printed in the banner — bump it when installer behaviour changes.

### Credential security model

- HTTPS: credentials pass through a temp `GIT_ASKPASS` script (`/tmp/os123-askpass-XXXXXX`, mode 700) that reads from env vars `GIT_AUTH_USER`/`GIT_AUTH_TOKEN`. The file is deleted immediately after clone and also on EXIT trap.
- SSH: uses `GIT_SSH_COMMAND` with `-i <key> -o BatchMode=yes`.
- Neither method embeds credentials in the git URL (avoids exposure in `ps`).
- Never log, echo, or persist a token. Secrets are read with `read -rs` and unset as soon as the clone finishes.

## Work machines

`work.sh` is a second, independent entry point for the private `santiagofavrin/123os-work` repository. It is public: it must not name an account, an employer or a machine. It hardcodes the repository slug, the Bitwarden note names ("SSH key - <key>" and "123os secrets - <path>"), the folder with the keys, and the handoff to `bin/setup-work-machine.sh`.

- The Bitwarden CLI is pinned by version and SHA-256. To update it, take both from the `cli-v*` release of `bitwarden/clients`. Never install it from npm here.
- The CLI, its session and the unlocked notes live in `/dev/shm` and are removed on exit. The master password only goes to `bw` itself.
- It must run from a file, because `bw` and `sudo` ask questions.
- Test it with `sync/prove.sh` of the `123os` repository, which runs it in a container with a stand-in for `bw`.

## Interactive prompt constraints

The script is piped into `bash`, so stdin is the script itself, not the terminal. Every prompt must read from `/dev/tty` (`read -r answer < /dev/tty`). A prompt that reads plain stdin will silently consume script text or hang.

## In-progress work

Device flow + QR code auth is planned (see `TODO.md`). The goal is to replace the current PAT/SSH prompts with a GitHub OAuth Device Authorization Flow (RFC 8628) that displays a QR code in the terminal. An OAuth App named `123os-install` has already been registered.

## Shell standards

- Shebang: `#!/usr/bin/env bash`
- `set -euo pipefail` at top
- `eval` is used instead of `local -n` namerefs for bash 3.2 compatibility (macOS default shell) — keep every addition bash 3.2 compatible so the one-liner works on stock macOS
- Follow the Google Shell Style Guide

## After every change

Once the checks above pass, always commit and push. Do not leave finished work sitting in the working tree.

```sh
git add -A && git commit -m "fix: ..." && git push
```

Commit messages: single line, no body, no trailing period, 50 characters or less including the prefix, prefixed with `feat:` or `fix:`. Split unrelated work into separate commits. Never use `--no-verify`.
