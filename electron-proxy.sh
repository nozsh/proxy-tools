#!/bin/bash
TUN_PROXY=${TUN_PROXY_BIN:-/usr/local/bin/tun-proxy}

(( $# )) || { echo "usage: ${0##*/} [--tun] command [args...]" >&2; exit 1; }

use_tun=0
while (( $# )); do
  case $1 in
    -t | --tun) use_tun=1; shift ;;
    --) shift; break ;;
    *) break ;;
  esac
done

PROXY="${PROXY_ADDR:-socks5://127.0.0.1:10808}"

PROXY_FLAGS=(
  --proxy-server="$PROXY"
  --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE localhost , EXCLUDE 127.0.0.1 , EXCLUDE 192.168.*"
  --proxy-bypass-list="localhost;127.0.0.1;192.168.0.0/16"
)

if (( use_tun )); then
  [[ -x $TUN_PROXY ]] || { echo "${0##*/}: $TUN_PROXY not found" >&2; exit 1; }
  exec "$TUN_PROXY" "$@" "${PROXY_FLAGS[@]}"
else
  exec "$@" "${PROXY_FLAGS[@]}"
fi
