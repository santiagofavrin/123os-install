#!/usr/bin/env bash
#
# Set up a work machine: a fresh Omarchy (Arch Linux) with nothing on it.
#
# Usage:
#   bash <(curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/work.sh)
#
# What it does:
#   1. Downloads one fixed version of the Bitwarden CLI and checks its hash
#   2. Asks you to log in to the Bitwarden account for work, reads the notes with
#      the keys and secrets, and logs out again
#   3. Downloads the private 123os-work repository with one of those keys
#   4. Puts the other keys and secrets in place
#   5. Hands over to bin/setup-work-machine.sh of that repository, which builds
#      123os, applies it and checks the machine
#
# The Bitwarden CLI and the unlocked notes only ever exist in memory. This file
# is public: it holds no key, address or account. Safe to run again.

set -euo pipefail

readonly BW_VERSION=2026.11.2
readonly BW_SHA256=c03ed7f6612a39e9850b53db9154358e301679a162b06f31acd428be3fa6bd88
readonly BW_ZIP="https://github.com/bitwarden/clients/releases/download/cli-v${BW_VERSION}/bw-oss-linux-${BW_VERSION}.zip"

readonly REPO="${HOME}/code/santiagofavrin/123os"
readonly KEYS=config/shared/dotfiles/ssh/keys
readonly REPO_KEY=123os-work
# Notes: "SSH key - <key>" is <key>.secrets in the folder with the keys, and
# "123os secrets - <path>" is config/<path>.secrets. The text is the whole file.
readonly KEY_NOTE="SSH key - "
readonly FILE_NOTE="123os secrets - "

# Only for the test in a container: another repository and another bw.
readonly REPO_URL="${WORK_SH_REPO_URL:-git@github.com:santiagofavrin/123os-work.git}"
readonly TEST_BW="${WORK_SH_BW:-}"

tmp=""
bw=""

step() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
info() { printf '   %s\n' "$*"; }
fail() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

clean_up() {
  [[ -n "${tmp}" ]] || return 0
  if [[ -n "${bw}" ]]; then
    "${bw}" logout >/dev/null 2>&1 || true
  fi
  rm -rf "${tmp}"
}

check_machine() {
  local origin tool missing=0
  [[ -r /etc/arch-release ]] || fail "this script is for Omarchy (Arch Linux)"
  ((EUID != 0)) || fail "run it as your own user, not as root"
  [[ "$(id -un)" == san ]] || fail "123os expects the user name 'san', not '$(id -un)'"
  [[ -t 0 ]] || fail "it has to ask questions, so do not pipe it into bash; run it as: bash <(curl -fsSL <url>)"
  if [[ -d "${REPO}" ]]; then
    origin="$(git -C "${REPO}" config --get remote.origin.url || true)"
    [[ "${origin}" == "${REPO_URL}" ]] || fail "${REPO} is a copy of '${origin}'; move it away first"
  fi
  for tool in git jq bsdtar ssh curl; do
    command -v "${tool}" >/dev/null || missing=1
  done
  if ((missing)); then
    step "Install the tools this script needs"
    sudo pacman -S --needed --noconfirm git jq libarchive openssh curl
  fi
}

get_bitwarden() {
  step "Get the Bitwarden CLI ${BW_VERSION}"
  if [[ -n "${TEST_BW}" ]]; then
    bw="${TEST_BW}"
    return
  fi
  curl -fsSL "${BW_ZIP}" -o "${tmp}/bw.zip"
  echo "${BW_SHA256}  ${tmp}/bw.zip" | sha256sum --check --quiet - >/dev/null ||
    fail "the download is not the expected file; stopping"
  bsdtar -xf "${tmp}/bw.zip" -C "${tmp}" bw
  rm "${tmp}/bw.zip"
  chmod 700 "${tmp}/bw"
  bw="${tmp}/bw"
  info "the file is the expected one"
}

read_notes() {
  local answer email server session
  step "Log in to your WORK Bitwarden account"
  read -r -p "   Server: 1) bitwarden.com  2) bitwarden.eu  [1]: " answer
  case "${answer:-1}" in
    1) server=https://vault.bitwarden.com ;;
    2) server=https://vault.bitwarden.eu ;;
    *) fail "invalid choice '${answer}'" ;;
  esac
  "${bw}" config server "${server}" >/dev/null
  read -r -p "   Email of the work account: " email
  [[ -n "${email}" ]] || fail "no email given"
  # bw asks for the master password and the second factor itself.
  session="$("${bw}" login "${email}" --raw)" || fail "login failed"
  BW_SESSION="${session}" "${bw}" list items |
    jq --arg key "${KEY_NOTE}" --arg file "${FILE_NOTE}" \
      '[.[] | select(.type == 2 and (.name | startswith($key) or startswith($file)))
        | {name, notes: ((.notes // "") | rtrimstr("\n"))}]' >"${tmp}/notes.json"
  "${bw}" logout >/dev/null
  info "read $(jq length "${tmp}/notes.json") notes and logged out"
  [[ "$(jq '[.[].name] | length - (unique | length)' "${tmp}/notes.json")" == 0 ]] ||
    fail "two notes have the same name; fix that in Bitwarden"
  has_note "${KEY_NOTE}${REPO_KEY}" || fail "this account has no note '${KEY_NOTE}${REPO_KEY}'. Is it the work account?"
}

has_note() { jq -e --arg name "$1" 'any(.[]; .name == $name)' "${tmp}/notes.json" >/dev/null; }

note() { jq -r --arg name "$1" '.[] | select(.name == $name) | .notes' "${tmp}/notes.json"; }

download() {
  local ssh
  step "Download 123os-work"
  # A note holds SSH_KEY_<NAME>="<key>"; ssh needs the key alone.
  note "${KEY_NOTE}${REPO_KEY}" | sed -e '1s/^SSH_KEY_[A-Z0-9_]*="//' -e '$s/"$//' >"${tmp}/key"
  # GitHub publishes its host keys over HTTPS.
  curl -fsSL https://api.github.com/meta | jq -r '.ssh_keys[] | "github.com " + .' >"${tmp}/known_hosts"
  ssh="ssh -i ${tmp}/key -o IdentitiesOnly=yes -o UserKnownHostsFile=${tmp}/known_hosts -o StrictHostKeyChecking=yes"
  if [[ -d "${REPO}" ]]; then
    GIT_SSH_COMMAND="${ssh}" git -C "${REPO}" pull -q --ff-only
  else
    mkdir -p "${REPO%/*}"
    GIT_SSH_COMMAND="${ssh}" git clone -q "${REPO_URL}" "${REPO}"
  fi
  info "$(git -C "${REPO}" log -1 --format='%s (%cs)')"
  mkdir -p "${HOME}/.ssh"
  chmod 700 "${HOME}/.ssh"
  if ! ssh-keygen -F github.com >/dev/null 2>&1; then
    cat "${tmp}/known_hosts" >>"${HOME}/.ssh/known_hosts"
  fi
}

place_secrets() {
  local name path missing
  step "Put the keys and secrets in place"
  while read -r name; do
    case "${name}" in
      "${KEY_NOTE}"*) path="${KEYS}/${name#"${KEY_NOTE}"}" ;;
      *) path="config/${name#"${FILE_NOTE}"}" ;;
    esac
    # Only files that belong to this repository, and nothing outside of it.
    if [[ "${path}" == *..* || ! -f "${REPO}/${path}" ]]; then
      info "skipped, 123os-work has no such file: ${name}"
      continue
    fi
    (umask 077 && note "${name}" >"${REPO}/${path}.secrets")
  done < <(jq -r '.[].name' "${tmp}/notes.json")
  missing="$(cd "${REPO}/${KEYS}" && for path in *; do
    [[ "${path}" == *.pub || "${path}" == *.secrets || -f "${path}.secrets" ]] || echo "${path}"
  done)"
  [[ -z "${missing}" ]] || fail "no note for these keys: ${missing//$'\n'/, }"
  rm -f "${tmp}/key" "${tmp}/notes.json"
}

main() {
  check_machine
  trap clean_up EXIT
  umask 077
  if [[ -d /dev/shm && -w /dev/shm ]]; then
    tmp="$(mktemp -d /dev/shm/work-setup.XXXXXX)"
  else
    tmp="$(mktemp -d)"
  fi
  export BITWARDENCLI_APPDATA_DIR="${tmp}/bitwarden"

  get_bitwarden
  read_notes
  download
  place_secrets
  umask 022
  "${REPO}/bin/setup-work-machine.sh"
  printf '\n\033[1;32mDone.\033[0m Restart the computer.\n'
}

main "$@"
