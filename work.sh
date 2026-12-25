#!/usr/bin/env bash
#
# Usage:
#   bash <(curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/work.sh)
#
# Gets the key of one private repository from Bitwarden, downloads that
# repository and starts its setup, which does everything else. This file is
# public: keep out of it whatever the private repository can do.

set -euo pipefail

readonly BW_VERSION=2026.11.2
readonly BW_SHA256=c03ed7f6612a39e9850b53db9154358e301679a162b06f31acd428be3fa6bd88
readonly BW_ZIP="https://github.com/bitwarden/clients/releases/download/cli-v${BW_VERSION}/bw-oss-linux-${BW_VERSION}.zip"

readonly REPO_URL=git@github.com:santiagofavrin/123os-work.git
readonly REPO="${HOME}/code/santiagofavrin/123os"
readonly NOTE="SSH key - 123os-work"

tmp=""

fail() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

clean_up() {
  [[ ! -x "${tmp}/bw" ]] || "${tmp}/bw" logout >/dev/null 2>&1 || true
  rm -rf "${tmp}"
}

get_key() {
  local answer email
  curl -fsSL "${BW_ZIP}" -o "${tmp}/bw.zip"
  echo "${BW_SHA256}  ${tmp}/bw.zip" | sha256sum --check --quiet - >/dev/null ||
    fail "the Bitwarden CLI is not the expected file"
  bsdtar -xf "${tmp}/bw.zip" -C "${tmp}" bw
  chmod 700 "${tmp}/bw"

  read -r -p "Email of the Bitwarden account: " email
  read -r -p "Server: 1) bitwarden.com  2) bitwarden.eu  [1]: " answer
  case "${answer:-1}" in
    1) "${tmp}/bw" config server https://vault.bitwarden.com >/dev/null ;;
    2) "${tmp}/bw" config server https://vault.bitwarden.eu >/dev/null ;;
    *) fail "invalid choice '${answer}'" ;;
  esac
  # bw asks for the master password and the second factor itself.
  BW_SESSION="$("${tmp}/bw" login "${email}" --raw)" || fail "the login failed"
  # The note holds NAME="<key>"; ssh needs the key alone.
  BW_SESSION="${BW_SESSION}" "${tmp}/bw" get notes "${NOTE}" |
    sed -e '1s/^[A-Z0-9_]*="//' -e '$s/"$//' >"${tmp}/key" ||
    fail "this account does not have the key"
  "${tmp}/bw" logout >/dev/null
}

download() {
  # GitHub publishes its host keys over HTTPS.
  curl -fsSL https://api.github.com/meta | jq -r '.ssh_keys[] | "github.com " + .' >"${tmp}/known_hosts"
  mkdir -p "${REPO%/*}"
  GIT_SSH_COMMAND="ssh -i ${tmp}/key -o IdentitiesOnly=yes -o UserKnownHostsFile=${tmp}/known_hosts -o StrictHostKeyChecking=yes" \
    git clone -q "${REPO_URL}" "${REPO}"
}

main() {
  [[ -t 0 ]] || fail "run it as: bash <(curl -fsSL <url>)"
  [[ ! -e "${REPO}" ]] || fail "${REPO} is here already; run bin/setup-work-machine.sh in it"
  type git jq bsdtar ssh curl >/dev/null 2>&1 ||
    sudo pacman -S --needed --noconfirm git jq libarchive openssh curl

  trap clean_up EXIT
  umask 077
  tmp="$(mktemp -d /dev/shm/setup.XXXXXX)"
  export BITWARDENCLI_APPDATA_DIR="${tmp}/bitwarden"
  get_key
  umask 022
  download
  clean_up
  exec "${REPO}/bin/setup-work-machine.sh"
}

main "$@"
