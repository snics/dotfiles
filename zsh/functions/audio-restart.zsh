# Revive macOS audio when the default output stops delivering IO.
#
# Known cause: the audio endpoint of an external monitor (LG ULTRAWIDE) dies
# while coreaudiod keeps running. Every app that opens the default output then
# hangs for 10 s and fails with 1937010544 ('stop').
#
#   audio-restart           probe, cycle the sample rate, restart coreaudiod if needed
#   audio-restart --check   only probe
#   audio-restart --hard    restart coreaudiod right away (sudo)
[[ "$OSTYPE" == darwin* ]] || return 0

audio-restart() {
    emulate -L zsh
    local src="${${(%):-%x}:A:h}/audio-restart.rs"  # next to this file
    local bin="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles/audio-restart"
    local mode="${1:-}" rc

    if (( $# > 1 )) || [[ -n "$mode" && "$mode" != --check && "$mode" != --hard ]]; then
        print -u2 "Usage: audio-restart [--check|--hard]"
        return 2
    fi

    # Compile on first use and after every source change
    if [[ ! -x "$bin" || "$src" -nt "$bin" ]]; then
        if (( ! $+commands[rustc] )); then
            print -u2 "audio-restart needs rustc (run _install/rust.sh)"
            return 2
        fi
        mkdir -p "${bin:h}" && rustc --edition 2024 -O -o "$bin" "$src" || return 2
    fi

    if [[ "$mode" == --check ]]; then
        "$bin" --check
        return
    fi

    if [[ "$mode" != --hard ]]; then
        "$bin"
        rc=$?
        (( rc == 1 )) || return $rc
    fi

    # launchd starts coreaudiod again immediately
    print "Restarting coreaudiod (audio drops out in every app for a moment)..."
    sudo killall coreaudiod || return 1
    sleep 3
    "$bin" && return 0

    print -u2 "Still dead. Pick another output in the Sound settings or power-cycle the monitor."
    return 1
}
