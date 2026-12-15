# Shell integration for Rex (decided 2026-12-16).
#
# Rex's terminal engine understands the semantic prompt marks (OSC 133) and the
# working-directory report (OSC 7) but injects no shell script of its own, and
# neither zsh nor Starship sends them. With them:
#   - Cmd+Up / Cmd+Down jump between prompts (client.prompt.previous/next),
#   - Rex knows each pane's cwd (popups and splits open there),
#   - "working"/"blocked" program-status records end at the next prompt.
# Only inside Rex; loaded after Starship (zim), so the prompt end mark can be
# appended to Starship's PROMPT.

[[ $TERM_PROGRAM == rex ]] || return 0

autoload -Uz add-zsh-hook

_rex_osc7() {
  print -rn -- $'\e]7;file://'"${HOST//[[:cntrl:]]}${PWD//[[:cntrl:]]}"$'\a'
}

# zsh hands every precmd hook the last command's exit status in $?.
_rex_precmd() {
  local status_=$?
  if (( ${+_rex_cmd_running} )); then
    print -n "\e]133;D;${status_}\a"   # command finished, with its exit code
    unset _rex_cmd_running
  fi
  print -n '\e]133;A\a'                # prompt starts
  _rex_osc7
}

_rex_preexec() {
  print -n '\e]133;C\a'                # command output starts
  typeset -g _rex_cmd_running=1
}

add-zsh-hook precmd _rex_precmd
add-zsh-hook preexec _rex_preexec
add-zsh-hook chpwd _rex_osc7

# Input starts after the prompt (B). Starship sets PROMPT once at init, so append once.
[[ $PROMPT == *$'\e]133;B'* ]] || PROMPT+=$'%{\e]133;B\a%}'
