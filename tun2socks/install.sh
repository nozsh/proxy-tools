#!/bin/bash
set -euo pipefail
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

if [[ $# -eq 0 ]]; then
  echo
  echo "  -u  download/update via eget"
  echo "  -i  binary/script root install"
  echo "  -p  set/remove nopasswd for script"
  exit 1
fi

INSTALL=false UPDATE=false NOPASSWD=false

run() {
  echo -e "\033[1;32m>>\033[0m $*" >&2
  "$@"
}

insudo() {
  sudo -v || return 1 && echo
}

while getopts "uip" opt; do
  case $opt in
    i)
      INSTALL=true
      ;;
    u)
      UPDATE=true
      ;;
    p)
      NOPASSWD=true
      ;;
    \?)
      exit 1
      ;;
  esac
done

if [ "$UPDATE" = true ]; then
  run eget xjasonlyu/tun2socks --to . -a amd64-v3.zip
fi

if [ "$NOPASSWD" = true ]; then
  insudo
  nopasswd() {
    local file="/etc/sudoers.d/tun-proxy"
    if sudo test -f "$file"; then
      run sudo rm "$file"
      run sudo -l | grep tun-proxy || true
      run sudo ls -la "$file" || true
    else
      local tmp_file
      tmp_file=$(mktemp)
      run echo "$USER ALL=(root) NOPASSWD: /usr/local/bin/tun-proxy --_priv *" > "$tmp_file"

      if sudo visudo -c -f "$tmp_file"; then
        run sudo install -o root -g root -m 440 "$tmp_file" "$file"
        run rm "$tmp_file"
        run sudo -l | grep tun-proxy
        run sudo cat "$file"
        run sudo ls -la "$file"
      else
        run rm "$tmp_file"
        echo "visudo sudoers syntax error" >&2
        exit 1
      fi
    fi
  }
  nopasswd
fi

if [ "$INSTALL" = true ]; then
  insudo
  run sudo install -m755 "$PWD"/tun2socks-linux* /usr/local/bin/tun2socks
  run sudo install -m755 "$PWD"/tun-proxy.sh /usr/local/bin/tun-proxy
fi
