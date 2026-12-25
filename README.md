# 123os-install

Interactive installer for [os123](https://github.com/santiagofavrin/123os) — an idempotent OS bootstrapping tool. Run this on a fresh machine before SSH keys or dotfiles are in place. It installs `git` if missing, prompts for the private repo URL and credentials (SSH key or GitHub PAT), clones the repo, then hands off to the repo's own installer to build os123 and run the full bootstrap.

```sh
curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/install.sh | bash
```

## Work machine

`work.sh` gets the key of a private repository from Bitwarden, downloads that repository and starts its setup. It needs a fresh Omarchy (Arch Linux).

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/work.sh)
```
