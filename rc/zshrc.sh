### ALIASES ###
alias zpx="pxroot zypper" # example
alias pxdlog="sudo journalctl --namespace=proxychains -f" # proxychains daemon

### FUNCTIONS ###
px() {
    local bg_mode=0
    local args=()

    for arg in "$@"; do
        if [[ "$arg" == "--gui" ]]; then
            bg_mode=1
        else
            args+=("$arg")
        fi
    done

    if (( ${#args[@]} == 0 )); then
        echo "px: define command" >&2
        return 1
    fi

    if (( bg_mode )); then
        nohup proxychains4 -q "${args[@]}" >/tmp/px_gui.log 2>&1 < /dev/null &!
        echo "Start in bg: ${args[1]} (logs in /tmp/px_gui.log)"
    else
        proxychains4 "${args[@]}"
    fi
}
_px() {
    _arguments \
        '--gui[Launch in background and detach from terminal]' \
        '*::command: _normal'
}

compdef _px px

pxroot() {
    local PX_URL="socks5h://127.0.0.1:${PX_PORT:-10808}"

    if (( ${#@} == 0 )); then
        echo "pxroot: Specify the command to run" >&2
        return 1
    fi

    if [[ $EUID -eq 0 ]]; then
        http_proxy="$PX_URL" https_proxy="$PX_URL" "$@"
    else
        sudo env http_proxy="$PX_URL" https_proxy="$PX_URL" "$@"
    fi
}
