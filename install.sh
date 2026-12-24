#!/usr/bin/env bash
#
# os123 interactive installer
# Downloads and sets up the private os123 repo on a fresh machine.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/santiagofavrin/123os-install/main/install.sh | bash
#
# What it does:
#   1. Installs git if missing
#   2. Asks where to clone the repo, the repo URL, and how to authenticate
#   3. Clones the repo
#   4. Hands off to the repo's own bin/install.sh

set -euo pipefail

readonly INSTALLER_VERSION="1.3.0"

# Set to 1 when --dry-run is passed; commands that mutate state are skipped.
DRY_RUN=0

# Path to the temporary GIT_ASKPASS script; cleaned up on exit.
_ASKPASS_FILE=""

# ---------------------------------------------------------------------------
# Colors & icons
# ---------------------------------------------------------------------------
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly DIM='\033[2m'
readonly NC='\033[0m'

readonly ICON_OK="${GREEN}✓${NC}"
readonly ICON_ERR="${RED}✗${NC}"
readonly ICON_INFO="${CYAN}→${NC}"
readonly ICON_WARN="${YELLOW}!${NC}"

# ---------------------------------------------------------------------------
# Logging helpers
# ---------------------------------------------------------------------------

# Print a bold section header with a top separator line.
log_step() {
  echo ""
  echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
  echo -e "${BOLD}${CYAN}  $*${NC}"
  echo -e "${BOLD}${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

log_info()   { echo -e "  ${ICON_INFO} $*"; }
log_ok()     { echo -e "  ${ICON_OK} $*"; }
log_warn()   { echo -e "  ${ICON_WARN} ${YELLOW}$*${NC}" >&2; }
log_error()  { echo -e "  ${ICON_ERR} ${RED}$*${NC}" >&2; exit 1; }
log_dry_run() { echo -e "  ${YELLOW}[dry-run]${NC} ${DIM}$*${NC}"; }

# ---------------------------------------------------------------------------
# Spinner
# ---------------------------------------------------------------------------
_SPINNER_PID=""

# Start a background spinner. Call stop_spinner when the work is done.
# Usage: start_spinner "message"
start_spinner() {
  local msg="$1"
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  (
    local i=0
    while true; do
      printf "\r  ${CYAN}%s${NC}  %s  " "${frames[i]}" "${msg}"
      i=$(( (i + 1) % ${#frames[@]} ))
      sleep 0.1
    done
  ) &
  _SPINNER_PID=$!
}

stop_spinner() {
  if [[ -n "${_SPINNER_PID}" ]]; then
    kill "${_SPINNER_PID}" 2>/dev/null || true
    wait "${_SPINNER_PID}" 2>/dev/null || true
    _SPINNER_PID=""
    printf "\r\033[K"  # clear the spinner line
  fi
}

# Cleanup on exit: stop spinner and remove the askpass temp file if present.
_cleanup() {
  stop_spinner
  if [[ -n "${_ASKPASS_FILE}" && -f "${_ASKPASS_FILE}" ]]; then
    rm -f "${_ASKPASS_FILE}"
  fi
}

trap '_cleanup' EXIT

# ---------------------------------------------------------------------------
# OS detection
# ---------------------------------------------------------------------------

# Returns a short OS identifier: ubuntu, fedora, arch, pop, macos, unknown.
detect_os() {
  if [[ "$(uname)" == "Darwin" ]]; then
    echo "macos"
    return
  fi
  if [[ -f /etc/os-release ]]; then
    # shellcheck source=/dev/null
    source /etc/os-release
    echo "${ID:-unknown}"
    return
  fi
  echo "unknown"
}

# ---------------------------------------------------------------------------
# Preflight checks
# ---------------------------------------------------------------------------

check_connectivity() {
  log_step "Preflight"
  log_info "Checking internet connectivity..."

  if curl -s --head --max-time 5 https://github.com > /dev/null 2>&1; then
    log_ok "Internet connection OK"
  else
    log_error "No internet connection. Please connect and try again."
  fi
}

# ---------------------------------------------------------------------------
# Install prerequisites
# ---------------------------------------------------------------------------

# Install a single package via the appropriate package manager.
# Usage: install_pkg <os> <pkg_apt> <pkg_dnf> <pkg_pacman> <pkg_brew>
install_pkg() {
  local os="$1" pkg_apt="$2" pkg_dnf="$3" pkg_pacman="$4" pkg_brew="$5"
  case "${os}" in
    ubuntu|pop|debian)
      sudo apt-get install -y "${pkg_apt}" ;;
    fedora)
      sudo dnf install -y "${pkg_dnf}" ;;
    arch|manjaro)
      sudo pacman -S --noconfirm "${pkg_pacman}" ;;
    macos)
      brew install "${pkg_brew}" ;;
    *)
      log_error "Unsupported OS '${os}'. Install ${pkg_apt} manually and re-run." ;;
  esac
}

install_prerequisites() {
  log_step "Installing prerequisites"

  local os
  os=$(detect_os)
  log_info "Detected OS: ${BOLD}${os}${NC}"

  if [[ "${os}" == "unknown" ]]; then
    log_error "Could not detect OS. Please install git manually, then re-run."
  fi

  # Update package index once on Debian-based systems.
  if [[ "${os}" =~ ^(ubuntu|pop|debian)$ ]]; then
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_dry_run "sudo apt-get update -qq"
    else
      log_info "Updating package index..."
      sudo apt-get update -qq
      log_ok "Package index updated"
    fi
  fi

  # git
  if command -v git &> /dev/null; then
    log_ok "git already installed: $(git --version)"
  else
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_dry_run "install git via ${os} package manager"
    else
      log_info "Installing git..."
      install_pkg "${os}" git git git git
      log_ok "git installed: $(git --version)"
    fi
  fi

}

# ---------------------------------------------------------------------------
# Interactive configuration
# ---------------------------------------------------------------------------

# Prompt the user for a value with a styled default.
# Usage: ask_with_default <varname> <prompt_text> <default>
# Uses eval instead of local -n to support bash 3.2 (macOS default).
ask_with_default() {
  local _var_name="$1"
  local prompt_text="$2"
  local default="$3"
  local _input=""

  echo -e "  ${DIM}${prompt_text}${NC}"
  printf '%b' "  ${BOLD}>${NC} ${DIM}[${default}]${NC} "
  read -r _input < /dev/tty
  eval "${_var_name}=\"\${_input:-\${default}}\""
}

# Prompt for a secret (no echo).
# Usage: ask_secret <varname> <prompt_text>
# Uses eval instead of local -n to support bash 3.2 (macOS default).
ask_secret() {
  local _var_name="$1"
  local prompt_text="$2"
  local _input=""

  echo -e "  ${DIM}${prompt_text}${NC}"
  printf '%b' "  ${BOLD}>${NC} "
  read -rs _input < /dev/tty
  echo ""  # newline after hidden input
  if [[ -z "${_input}" ]]; then
    log_error "${prompt_text%%:*} cannot be empty."
  fi
  eval "${_var_name}=\"\${_input}\""
}

collect_configuration() {
  log_step "Configuration"

  echo -e "\n  ${DIM}Answer each question or press Enter to accept the default.${NC}\n"

  # Repo is always santiagofavrin/123os; only the transport differs by auth.
  local repo_slug="santiagofavrin/123os"

  # --- Clone directory ---
  local clone_parent=""
  ask_with_default clone_parent \
    "Parent directory to clone into (absolute path, ~ is supported).\n  The repo will be cloned as a '123os' subfolder inside it." \
    "${HOME}/code/santiagofavrin"

  # Expand tilde manually (the variable may contain a literal ~).
  clone_parent="${clone_parent/#\~/${HOME}}"

  local clone_dir="${clone_parent}/123os"

  # --- Auth method ---
  echo ""
  echo -e "  ${DIM}Authentication method:${NC}"
  echo -e "  ${BOLD}1)${NC} HTTPS  ${DIM}(GitHub username + personal access token)${NC}"
  echo -e "  ${BOLD}2)${NC} SSH key"
  echo ""
  echo -e "  ${DIM}Note: GitHub no longer accepts plain passwords for git operations."
  echo -e "  For HTTPS you need a fine-grained Personal Access Token (PAT)."
  echo -e "  Generate one at https://github.com/settings/personal-access-tokens"
  echo -e "  scoped to the 123os repository with Contents: Read-only access.${NC}"
  echo ""
  local auth_choice=""
  ask_with_default auth_choice "Enter 1 or 2:" "1"

  local ssh_key_path=""
  local gh_user=""
  local pat=""

  case "${auth_choice}" in
    1)
      ask_with_default gh_user "GitHub username:" "santiagofavrin"
      ask_secret pat "Personal access token (nothing will appear as you type — that is normal):"
      log_ok "Token received (hidden)"
      ;;
    2)
      ask_with_default ssh_key_path \
        "Path to SSH private key:" \
        "${HOME}/.ssh/id_ed25519"
      ssh_key_path="${ssh_key_path/#\~/${HOME}}"
      if [[ ! -f "${ssh_key_path}" ]]; then
        log_error "SSH key not found at '${ssh_key_path}'."
      fi
      log_ok "SSH key: ${ssh_key_path}"
      ;;
    *)
      log_error "Invalid choice '${auth_choice}'. Please enter 1 or 2."
      ;;
  esac

  # Export for use in later functions.
  # Credentials are never embedded in REPO_URL — they are passed at clone time
  # via GIT_ASKPASS (HTTPS) or GIT_SSH_COMMAND (SSH) to avoid exposure in ps.
  CLONE_DIR="${clone_dir}"
  CLONE_PARENT="${clone_parent}"
  REPO_URL="https://github.com/${repo_slug}.git"
  REPO_URL_DISPLAY="${REPO_URL}"
  GH_USER="${gh_user}"
  GH_PAT="${pat}"
  SSH_KEY_PATH="${ssh_key_path}"
  AUTH_CHOICE="${auth_choice}"
  if [[ "${auth_choice}" == "2" ]]; then
    REPO_URL="git@github.com:${repo_slug}.git"
    REPO_URL_DISPLAY="${REPO_URL}"
  fi
}

# ---------------------------------------------------------------------------
# Summary + confirmation
# ---------------------------------------------------------------------------

confirm_plan() {
  log_step "Summary"

  echo ""
  log_info "Clone  ${BOLD}${REPO_URL_DISPLAY}${NC}"
  log_info "       to ${BOLD}${CLONE_DIR}${NC}"
  log_info "Run    ${BOLD}${CLONE_DIR}/bin/install.sh${NC}"
  echo ""

  printf '%b' "  Proceed? ${BOLD}[Y/n]${NC} "
  local answer=""
  read -r answer < /dev/tty
  case "${answer}" in
    n|N|no|No|NO)
      echo ""
      log_warn "Aborted by user."
      exit 0
      ;;
    *)
      ;;
  esac
}

# ---------------------------------------------------------------------------
# Clone
# ---------------------------------------------------------------------------

clone_repo() {
  log_step "Cloning repository"

  # Handle existing clone directory.
  if [[ -d "${CLONE_DIR}/.git" ]]; then
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log_dry_run "rm -rf ${CLONE_DIR}  # existing repo would be overwritten"
    else
      echo ""
      log_warn "'${CLONE_DIR}' already contains a git repo."
      printf '%b' "  Overwrite (delete and re-clone)? ${BOLD}[y/N]${NC} "
      local answer=""
      read -r answer < /dev/tty
      case "${answer}" in
        y|Y|yes|Yes|YES)
          log_info "Removing existing directory..."
          rm -rf "${CLONE_DIR}"
          ;;
        *)
          log_info "Skipping clone — using existing directory."
          return
          ;;
      esac
    fi
  elif [[ -d "${CLONE_DIR}" ]]; then
    log_error "'${CLONE_DIR}' exists but is not a git repo. Remove it and try again."
  fi

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_dry_run "mkdir -p ${CLONE_PARENT}"
    log_dry_run "git clone ${REPO_URL_DISPLAY} ${CLONE_DIR}"
    return
  fi

  # Create parent directory if needed.
  if [[ ! -d "${CLONE_PARENT}" ]]; then
    log_info "Creating ${CLONE_PARENT}..."
    mkdir -p "${CLONE_PARENT}"
    log_ok "Created ${CLONE_PARENT}"
  fi

  # Configure credentials — never embed them in the URL.
  if [[ "${AUTH_CHOICE}" == "1" ]]; then
    # HTTPS: write a tiny askpass script that echoes the credential from env.
    # The PAT lives in the environment, not in the script file itself.
    _ASKPASS_FILE="$(mktemp /tmp/os123-askpass-XXXXXX)"
    chmod 700 "${_ASKPASS_FILE}"
    cat > "${_ASKPASS_FILE}" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  Username*) echo "${GIT_AUTH_USER}" ;;
  Password*) echo "${GIT_AUTH_TOKEN}" ;;
esac
EOF
    export GIT_AUTH_USER="${GH_USER}"
    export GIT_AUTH_TOKEN="${GH_PAT}"
    export GIT_ASKPASS="${_ASKPASS_FILE}"
    log_info "Authenticating via HTTPS"
  elif [[ "${AUTH_CHOICE}" == "2" && -n "${SSH_KEY_PATH}" ]]; then
    export GIT_SSH_COMMAND="ssh -i ${SSH_KEY_PATH} -o StrictHostKeyChecking=accept-new -o BatchMode=yes"
    log_info "Using SSH key: ${SSH_KEY_PATH}"
  fi

  log_info "Cloning ${REPO_URL_DISPLAY}..."

  local git_err
  git_err="$(mktemp)"

  start_spinner "git clone"
  local clone_exit=0
  git clone "${REPO_URL}" "${CLONE_DIR}" 2>"${git_err}" || clone_exit=$?
  stop_spinner

  # Scrub credentials from memory immediately after clone.
  unset GIT_AUTH_USER GIT_AUTH_TOKEN GIT_ASKPASS
  if [[ -n "${_ASKPASS_FILE}" && -f "${_ASKPASS_FILE}" ]]; then
    rm -f "${_ASKPASS_FILE}"
    _ASKPASS_FILE=""
  fi

  if [[ "${clone_exit}" -ne 0 ]]; then
    echo ""
    echo -e "  ${RED}git output:${NC}"
    sed 's/^/    /' "${git_err}" >&2
    rm -f "${git_err}"
    log_error "git clone failed (exit ${clone_exit}). Check your credentials, URL, and network."
  fi

  rm -f "${git_err}"

  if [[ ! -d "${CLONE_DIR}/.git" ]]; then
    log_error "Clone appeared to succeed but '${CLONE_DIR}/.git' was not created."
  fi

  log_ok "Cloned to ${CLONE_DIR}"
}

# ---------------------------------------------------------------------------
# Hand off
# ---------------------------------------------------------------------------

run_installer() {
  log_step "Running os123 installer"

  local installer="${CLONE_DIR}/bin/install.sh"

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log_dry_run "exec bash ${installer}"
    return
  fi

  if [[ ! -f "${installer}" ]]; then
    log_error "Expected installer not found at '${installer}'. The clone may be incomplete. Try running: bash ${CLONE_DIR}/bin/install.sh"
  fi

  chmod +x "${installer}"
  log_info "Launching os123 installer: ${installer}"
  log_info "From this point on, follow the prompts from the os123 installer."
  echo ""

  exec bash "${installer}"
}

# ---------------------------------------------------------------------------
# Banner
# ---------------------------------------------------------------------------

print_banner() {
  echo ""
  echo -e "${BOLD}${CYAN}"
  echo '   ██████╗ ███████╗ ██╗ ██████╗  ██████╗'
  echo '  ██╔═══██╗██╔════╝███║╚════██╗╚════██╗'
  echo '  ██║   ██║███████╗╚██║ █████╔╝  █████╔╝'
  echo '  ██║   ██║╚════██║ ██║██╔═══╝   ╚═══██╗'
  echo '  ╚██████╔╝███████║ ██║███████╗ ██████╔╝'
  echo '   ╚═════╝ ╚══════╝ ╚═╝╚══════╝ ╚═════╝'
  echo -e "${NC}"
  local dry_label=""
  [[ "${DRY_RUN}" -eq 1 ]] && dry_label="  ${YELLOW}[dry-run]${NC}"
  echo -e "  ${DIM}Idempotent OS bootstrapping tool — fresh system installer  v${INSTALLER_VERSION}${NC}${dry_label}"
  echo ""
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
  for arg in "$@"; do
    case "${arg}" in
      --dry-run) DRY_RUN=1 ;;
      *) log_error "Unknown argument: ${arg}" ;;
    esac
  done

  print_banner
  check_connectivity
  install_prerequisites
  collect_configuration
  confirm_plan
  clone_repo
  run_installer
}

main "$@"
