# 123os-install

Interactive installer for [os123](https://github.com/santiagofavrin/123os) — an idempotent OS bootstrapping tool. Run this on a fresh machine before SSH keys or dotfiles are in place. It installs `git` if missing, prompts for the private repo URL and credentials (SSH key or GitHub PAT), clones the repo, then hands off to the repo's own installer to build os123 and run the full bootstrap.

```sh
curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/install.sh | bash
```

## Work machine

`work.sh` sets up a work machine: a fresh Omarchy (Arch Linux) with the user name `san`. It downloads a fixed version of the Bitwarden CLI and checks its hash, asks for the Bitwarden account for work, reads the keys and secrets from its notes, and downloads and applies the private `123os-work` repository.

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/work.sh)
```
