# ─────────────────────────────────────────────────────────────
# update - Unified update command for the entire system
# ─────────────────────────────────────────────────────────────
#
# TODO: Evaluate ZeroBrew (https://github.com/lucasgelfond/zerobrew)
#   Rust-based Homebrew alternative with 2-20x speedup (benchmarked).
#   Currently only supports formulae — no cask or brew bundle support.
#   Once cask + bundle support lands, consider replacing the _update_brew()
#   Homebrew calls with ZeroBrew equivalents (zb install, zb bundle, zbx).
#   Track progress: https://github.com/lucasgelfond/zerobrew/issues
#
# TODO: Auto-flash ZSA keyboards on `update` when connected.
#   Add an `_update_keyboards()` target that detects a ZSA keyboard via USB
#   (vendor ID 0x3297 — Voyager / Moonlander / Ergodox EZ / Halfmoon / Planck EZ)
#   using `system_profiler SPUSBDataType -json` and, if found, runs `zapp update`
#   to fetch the latest Oryx layout revision and flash it automatically.
#   Notes:
#     - `zapp` is now installed via brew/Brewfile.80-misc.
#     - `zapp update` only works when the keyboard runs Oryx-built firmware
#       AND is NOT in bootloader mode — should prompt the user to reset
#       the keyboard once detected, then continue.
#     - Skip target silently if no ZSA device is connected (no _update_not_found
#       noise — keyboards are an optional, hardware-dependent target).
#   Track upstream: https://github.com/zsa/zapp
#
# Usage:
#   update              Interactive mode (prompts per target)
#   update -y           Update everything without prompting
#   update brew         Only update Homebrew
#   update brew zsh     Update Homebrew and Zsh
#   update -y -d        Update everything + rebuild dock
#   update help         Show help with available targets
#

# ── Privileges ──────────────────────────────────────────────
# No password caching here: only the `system` target needs sudo, and
# /etc/pam.d/sudo_local makes every sudo prompt a Touch ID tap (pam_tid,
# with pam_reattach for Rex/tmux sessions). Casks that need elevated
# rights prompt on their own the same way.

# ── UI Helpers ──────────────────────────────────────────────

typeset -ga _update_results=()

_update_header() {
  local emoji="$1" name="$2"
  echo ""
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  echo "\033[1;37m ${emoji}  ${name}\033[0m"
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
}

_update_success() {
  echo " \033[1;32m✓\033[0m  $1 done"
  _update_results+=("\033[1;32m ✓\033[0m  $1")
}

_update_fail() {
  echo " \033[1;31m✗\033[0m  $1"
  _update_results+=("\033[1;31m ✗\033[0m  $1")
}

_update_skip() {
  echo ""
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  echo "\033[1;33m ⏭  $1 (skipped)\033[0m"
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  _update_results+=("\033[1;33m ⏭\033[0m  $1 (skipped)")
}

_update_not_found() {
  echo ""
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  echo "\033[1;90m ○  $1 (not installed)\033[0m"
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  _update_results+=("\033[1;90m ○\033[0m  $1 (not installed)")
}

# Report progress to Rex (zsh/.local/bin/rex-status, OSC 7501): the tab shows a
# spinner while update runs, "blocked" while it waits for a y/N, and done/error
# at the end — with a notification when the tab is in the background.
_update_rex_status() {
  (( $+commands[rex-status] )) && REX_STATUS_APP=update rex-status "$@"
  return 0
}

_update_ask() {
  local name="$1"
  [[ "$_update_all" == true ]] && return 0
  _update_rex_status blocked "Update ${name}?"
  echo -n " ${name}: Update? [y/N] "
  read -r answer
  _update_rex_status working "update"
  [[ "$answer" =~ ^[Yy] ]]
}

_update_summary() {
  echo ""
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  echo "\033[1;37m 📋  Summary\033[0m"
  echo "\033[1;34m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\033[0m"
  for r in "${_update_results[@]}"; do
    echo "$r"
  done
  echo ""
}

# ── Update Targets ──────────────────────────────────────────

_update_system() {
  _update_header "🖥️" "System"
  echo "Running macOS Software Update..."
  sudo softwareupdate -i -a
  _update_success "System"
}

_update_brew() {
  if ! command -v brew &>/dev/null; then
    _update_not_found "Homebrew"
    return
  fi
  _update_header "🍺" "Homebrew"
  echo "Updating Homebrew..."
  local -a _brew_failed=()
  brew update || _brew_failed+=("brew update exit $?")
  echo "Regenerating Brewfile..."
  cat "$HOME/.dotfiles/brew"/Brewfile.* >| "${HOMEBREW_BUNDLE_FILE:-$HOME/.Brewfile}"
  echo "Upgrading from Brewfile..."
  # Since Homebrew 6.0 `brew bundle` batches every formula and cask into a
  # single `brew install`. A single bad entry (tap conflict, keg-only clash)
  # aborts that batch in pre-flight, and bundle then reports *every* still
  # outdated entry as "Upgrading <x> has failed!" — dozens of red lines for
  # one root cause, with the real error buried in the batch output. Keep the
  # exit code so the summary stops claiming success.
  brew bundle || _brew_failed+=("brew bundle exit $?")
  # `brew bundle` only upgrades formulae declared in the Brewfile. Transitive
  # dependencies (openssl, python@x, …) are not declared, so without this step
  # they stay outdated forever — including security-relevant libraries.
  echo "Upgrading remaining formulae (dependencies)..."
  brew upgrade --formula || _brew_failed+=("brew upgrade exit $?")
  # --greedy-auto-updates covers self-updating apps but skips `version :latest`
  # casks (fonts etc.), which plain --greedy re-downloads on every single run.
  # Casks with a manual installer (`installer manual:`, e.g. battle-net) can't
  # be upgraded by brew at all — listed explicitly they abort the step with
  # "Not upgrading 1 `installer manual` cask". They update themselves anyway.
  echo "Upgrading Cask apps (auto-updating ones included)..."
  local -a _casks=(${(f)"$(brew outdated --cask --greedy-auto-updates --json=v2 | jq -r '.casks[].name')"})
  if (( ${#_casks} )); then
    _casks=(${(f)"$(brew info --cask --json=v2 "${_casks[@]}" \
      | jq -r '.casks[] | select(any(.artifacts[]; .installer? | arrays | any(has("manual"))) | not) | .token')"})
  fi
  if (( ${#_casks} )); then
    brew upgrade --cask --greedy-auto-updates "${_casks[@]}" || _brew_failed+=("brew upgrade --cask exit $?")
  else
    echo "All casks up to date."
  fi
  echo "Cleaning up..."
  brew cleanup || _brew_failed+=("brew cleanup exit $?")
  if (( ${#_brew_failed} )); then
    _update_fail "Homebrew (${(j:, :)_brew_failed})"
    echo "    Re-run 'brew bundle --verbose' to see the error that aborted the batch."
  else
    _update_success "Homebrew"
  fi
}

_update_mas() {
  if ! command -v mas &>/dev/null; then
    _update_not_found "Mac App Store"
    return
  fi
  _update_header "🍎" "Mac App Store"
  echo "Upgrading Mac App Store apps..."
  mas upgrade
  _update_success "Mac App Store"
}

_update_asdf() {
  if ! command -v asdf &>/dev/null; then
    _update_not_found "asdf"
    return
  fi
  _update_header "🔌" "asdf"
  echo "Updating all asdf plugins..."
  asdf plugin update --all
  _update_success "asdf"
}

_update_rust() {
  if ! command -v rustup &>/dev/null; then
    _update_not_found "Rust"
    return
  fi
  _update_header "🦀" "Rust"
  echo "Updating Rust toolchain..."
  rustup update
  # Crates without a Homebrew formula (declared in _install/cargo-tools.list);
  # the ones that do have a formula are covered by the brew target.
  local cargo_tools="$HOME/.dotfiles/_install/cargo-tools.sh"
  if [[ -x "$cargo_tools" ]]; then
    echo "Updating cargo tools (cargo-tools.list)..."
    bash "$cargo_tools" --update
  fi
  _update_success "Rust"
}

_update_nvim() {
  if ! command -v nvim &>/dev/null; then
    _update_not_found "Neovim"
    return
  fi
  _update_header "📝" "Neovim Plugins"
  echo "Syncing lazy.nvim plugins..."
  nvim --headless "+Lazy! sync" +qa
  _update_success "Neovim Plugins"
}

_update_krew() {
  if ! command -v kubectl &>/dev/null || ! kubectl krew version &>/dev/null 2>&1; then
    _update_not_found "Krew"
    return
  fi
  _update_header "☸️" "Krew"
  echo "Updating krew index..."
  kubectl krew update
  echo "Upgrading krew plugins..."
  kubectl krew upgrade
  _update_success "Krew"
}

_update_rex() {
  if ! command -v rex &>/dev/null; then
    _update_not_found "Rex"
    return
  fi
  _update_header "🦖" "Rex"
  # Rex.app updates itself (Sparkle, auto_updates cask) and restarts its server
  # when idle; what is ours to refresh is the agent skill + hooks and the config.
  local -a _rex_failed=()
  echo "Refreshing the Rex agent skill and hooks (Claude Code, Codex)..."
  rex skill setup --agent claude --agent codex --session-naming || _rex_failed+=("skill setup exit $?")
  echo "Checking ~/.config/rex/init.lua..."
  rex config check >/dev/null || _rex_failed+=("config check")
  if rex server status &>/dev/null; then
    rex config reload >/dev/null || _rex_failed+=("config reload exit $?")
  fi
  if (( ${#_rex_failed} )); then
    _update_fail "Rex (${(j:, :)_rex_failed})"
  else
    _update_success "Rex"
  fi
}

_update_plugins() {
  if ! command -v claude &>/dev/null; then
    _update_not_found "Claude Plugins"
    return
  fi
  _update_header "🔌" "Claude Plugins"
  local -a _plugins_failed=()
  local -a _github_marketplaces=() _plugins=()
  # Only GitHub-backed marketplaces: directory sources (e.g. gitkraken) are
  # managed by their own tools and must not be touched from here.
  _github_marketplaces=(${(f)"$(jq -r 'to_entries[] | select(.value.source.source == "github") | .key' \
    "$HOME/.claude/plugins/known_marketplaces.json")"})
  echo "Refreshing marketplaces..."
  for m in "${_github_marketplaces[@]}"; do
    claude plugin marketplace update "$m" >/dev/null || _plugins_failed+=("$m")
  done
  echo "Updating plugins..."
  _plugins=(${(f)"$(claude plugin list --json | jq -r '.[].id')"})
  local _out
  for p in "${_plugins[@]}"; do
    (( ${_github_marketplaces[(Ie)${p#*@}]} )) || continue
    if _out=$(claude plugin update "$p" 2>&1); then
      grep -E 'updated from' <<< "$_out"
    else
      _plugins_failed+=("$p")
    fi
  done
  if (( ${#_plugins_failed} )); then
    _update_fail "Claude Plugins (${(j:, :)_plugins_failed})"
  else
    echo "Note: restart Claude Code to load updated plugins."
    _update_success "Claude Plugins"
  fi
}

_update_skills() {
  if ! command -v npx &>/dev/null; then
    _update_not_found "Agent Skills"
    return
  fi
  _update_header "🧩" "Agent Skills"
  local -a _skills_failed=()
  echo "Updating installed agent skills (skills.sh CLI)..."
  # -g pins the scope to global: `update` runs from whatever directory the
  # shell happens to be in, and the project scope would otherwise be picked
  # up from that cwd. -y skips the remaining deletion prompt, so the target
  # stays non-interactive; upstream-deleted skills are reported, never removed.
  # The German-law skills are installed from a locally built bundle, which the
  # skills CLI reports as "cannot be checked" — they are rebuilt below.
  npx -y skills update -g -y || _skills_failed+=("skills update")
  echo "Rebuilding German-law skills from upstream..."
  local _legal_output
  if ! _legal_output=$(bash "$HOME/.dotfiles/_install/legal-skills.sh" 2>&1); then
    print -r -- "$_legal_output"
    _skills_failed+=("legal-skills")
  fi
  # Codex mirrors the claude-ads/claude-seo marketplace clones, so run this
  # after the `plugins` target has refreshed them.
  if command -v codex &>/dev/null; then
    echo "Mirroring Claude marketing plugins into Codex..."
    bash "$HOME/.dotfiles/_install/codex-marketing-skills.sh" >/dev/null || _skills_failed+=("codex-marketing-skills")
  fi
  # T3 Code's Claude config dirs link top-level ~/.claude entries, so new
  # ones (and the mcpServers block) only appear there after a re-run.
  if [[ -d "$HOME/.t3/userdata/providers/claudeAgent" ]]; then
    echo "Refreshing T3 Code config dirs..."
    bash "$HOME/.dotfiles/_install/t3.sh" >/dev/null || _skills_failed+=("t3")
  fi
  if (( ${#_skills_failed} )); then
    _update_fail "Agent Skills (${(j:, :)_skills_failed})"
  else
    _update_success "Agent Skills"
  fi
}

_update_zsh() {
  _update_header "🐚" "Zsh/Zim"
  echo "Updating Zim modules..."
  zimfw update
  echo "Upgrading Zim framework..."
  zimfw upgrade
  _update_success "Zsh/Zim"
}

# ── Dispatch ────────────────────────────────────────────────

_update_run() {
  case "$1" in
    system) _update_system ;;
    brew)   _update_brew ;;
    mas)    _update_mas ;;
    asdf)   _update_asdf ;;
    rust)   _update_rust ;;
    nvim)   _update_nvim ;;
    rex)    _update_rex ;;
    plugins) _update_plugins ;;
    skills) _update_skills ;;
    krew)   _update_krew ;;
    zsh)    _update_zsh ;;
    *)      echo "Unknown target: $1. Run 'update help' for available targets." ;;
  esac
}

# ── Target Registry ─────────────────────────────────────────

typeset -ga _UPDATE_TARGETS=()
# macOS-only: system updates (softwareupdate)
[[ "$(uname -s)" == "Darwin" ]] && _UPDATE_TARGETS+=("system:🖥️:System")
_UPDATE_TARGETS+=(
  "brew:🍺:Homebrew"
)
# macOS-only: Mac App Store (mas)
[[ "$(uname -s)" == "Darwin" ]] && _UPDATE_TARGETS+=("mas:🍎:Mac App Store")
_UPDATE_TARGETS+=(
  "asdf:🔌:asdf"
  "rust:🦀:Rust"
  "nvim:📝:Neovim Plugins"
  "rex:🦖:Rex (agent skill + config)"
  "plugins:🔌:Claude Plugins"
  "skills:🧩:Agent Skills"
  "krew:☸️:Krew"
  "zsh:🐚:Zsh/Zim"
)

# ── Help ────────────────────────────────────────────────────

_update_help() {
  echo ""
  echo "\033[1;37mUsage:\033[0m update [options] [targets...]"
  echo ""
  echo "\033[1;37mOptions:\033[0m"
  echo "  -y, --all            Update all without prompting"
  echo "  -d, --dock           Rebuild dock after updates"
  echo "  help                 Show this help message"
  echo ""
  echo "\033[1;37mTargets:\033[0m"
  if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "  system       macOS Software Update"
  fi
  echo "  brew         Homebrew (formulae + casks from Brewfile)"
  if [[ "$(uname -s)" == "Darwin" ]]; then
    echo "  mas          Mac App Store apps"
  fi
  echo "  asdf         asdf version manager plugins"
  echo "  rust         Rust toolchain (rustup) + cargo tools (cargo-tools.list)"
  echo "  nvim         Neovim plugins (lazy.nvim)"
  echo "  rex          Rex agent skill/hooks refresh + config check & reload"
  echo "  plugins      Claude Code plugins from GitHub marketplaces"
  echo "  skills       Agent skills (skills.sh CLI, German-law bundle, Codex ads/seo, T3 dirs)"
  echo "  krew         kubectl plugins (krew)"
  echo "  zsh          Zsh/Zim framework + plugins"
  echo ""
  echo "\033[1;37mExamples:\033[0m"
  echo "  update            Interactive mode (prompts per target)"
  echo "  update -y         Update everything"
  echo "  update brew       Only update Homebrew"
  echo "  update brew zsh   Update Homebrew and Zsh"
  echo "  update -y -d      Update everything + rebuild dock"
  echo ""
  echo "\033[1;37mInstalled tools:\033[0m"
  command -v brew &>/dev/null   && echo "  brew         $(brew --version 2>/dev/null | head -1)"
  command -v mas &>/dev/null    && echo "  mas          $(mas version 2>/dev/null)"
  command -v asdf &>/dev/null   && echo "  asdf         $(asdf version 2>/dev/null)"
  command -v rustup &>/dev/null && echo "  rustup       $(rustup --version 2>/dev/null | head -1)"
  command -v nvim &>/dev/null   && echo "  nvim         $(nvim --version 2>/dev/null | head -1)"
  command -v rex &>/dev/null    && echo "  rex          $(rex version 2>/dev/null | head -1)"
  command -v npx &>/dev/null    && echo "  skills       $(npx -y skills --version 2>/dev/null | head -1)"
  command -v kubectl &>/dev/null && echo "  kubectl      $(kubectl version --client --short 2>/dev/null || kubectl version --client 2>/dev/null | head -1)"
  command -v zimfw &>/dev/null  && echo "  zimfw        $(zimfw version 2>/dev/null)"
  echo ""
}

# ── Main Function ───────────────────────────────────────────

update() {
  local _update_all=false
  local _dock=false
  local -a _targets=()
  _update_results=()
  _update_rex_status working "update"

  # Parse arguments
  for arg in "$@"; do
    case $arg in
      -y|--all)           _update_all=true ;;
      -d|--dock)          _dock=true ;;
      help)               _update_help; return 0 ;;
      *)                  _targets+=("$arg") ;;
    esac
  done

  if (( ${#_targets} > 0 )); then
    # Direct targets: run without prompting
    for t in "${_targets[@]}"; do
      _update_run "$t"
    done
  else
    # Interactive mode: prompt per target (or run all with -y)
    for entry in "${_UPDATE_TARGETS[@]}"; do
      local key="${entry%%:*}"
      local rest="${entry#*:}"
      local emoji="${rest%%:*}"
      local name="${rest#*:}"

      if [[ "$_update_all" == true ]] || _update_ask "${emoji} ${name}"; then
        _update_run "$key"
      else
        _update_skip "$name"
      fi
    done
  fi

  # Optional dock rebuild
  if [[ "$_dock" == true ]]; then
    _update_header "🚢" "Dock"
    _mkdock
    _update_success "Dock"
  fi

  _update_summary

  # A failed target is reported as "✗" in the results (see _update_fail).
  local _failed=${#${(M)_update_results:#*✗*}}
  if (( _failed )); then
    _update_rex_status error "update: ${_failed} target(s) failed"
  else
    _update_rex_status "done" "update finished"
  fi
}

# ── Tab Completion ─────────────────────────────────────────
# Auto-registered by 70-functions.zsh (compdef _update update)

_update() {
  local state
  _arguments -s \
    '(-y --all)'{-y,--all}'[Update all without prompting]' \
    '(-d --dock)'{-d,--dock}'[Rebuild dock after updates]' \
    '*:target:->targets'

  if [[ "$state" == "targets" ]]; then
    local -a targets=('help:Show help with available targets')
    local entry
    for entry in "${_UPDATE_TARGETS[@]}"; do
      local key="${entry%%:*}"
      local rest="${entry#*:}"
      local desc="${rest#*:}"
      targets+=("${key}:${desc}")
    done
    _describe 'update target' targets
  fi
}

# ── Outdated ────────────────────────────────────────────────

outdated() {
  echo "\033[1;37mFormulae:\033[0m"
  brew outdated --formula
  echo ""
  echo "\033[1;37mCasks:\033[0m"
  brew outdated --cask --greedy-auto-updates
}
