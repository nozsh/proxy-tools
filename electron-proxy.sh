#!/bin/bash
TUN_PROXY=${TUN_PROXY_BIN:-/usr/local/bin/tun-proxy}

usage() {
  echo "usage: ${0##*/} [-t|--tun] [-e|--env] [-c|--chromium] [--] command [args...]" >&2
  exit 1
}

use_tun=0
use_env=0
use_chromium=0

while (( $# )); do
  case $1 in
    --tun)      use_tun=1; shift ;;
    --env)      use_env=1; shift ;;
    --chromium) use_chromium=1; shift ;;
    --)         shift; break ;;
    --*)        echo "${0##*/}: unknown option $1" >&2; usage ;;
    -[!-]*)
      flags=${1#-}
      for (( i=0; i<${#flags}; i++ )); do
        case ${flags:i:1} in
          t) use_tun=1 ;;
          e) use_env=1 ;;
          c) use_chromium=1 ;;
          *) echo "${0##*/}: unknown option -${flags:i:1}" >&2; usage ;;
        esac
      done
      shift
      ;;
    *) break ;;
  esac
done

(( $# )) || usage

# if --env is not specified, default to chromium mode
if (( ! use_env && ! use_chromium )); then
  use_chromium=1
fi

PROXY="${PROXY_ADDR:-socks5://127.0.0.1:10808}"
HTTP_PROXY_VAL="${HTTP_PROXY_ADDR:-http://127.0.0.1:10808}"
NO_PROXY_VAL="${NO_PROXY_ADDR:-localhost,127.0.0.1,::1,192.168.0.0/16}"

PROXY_FLAGS=()
if (( use_chromium )); then
  PROXY_FLAGS=(
    --proxy-server="$PROXY"
    --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE localhost , EXCLUDE 127.0.0.1 , EXCLUDE 192.168.*"
    --proxy-bypass-list="localhost;127.0.0.1;192.168.0.0/16"
  )
fi

ENV_CMD=()
if (( use_env )); then
  ENV_CMD=(
    env
    HTTP_PROXY="$HTTP_PROXY_VAL"
    HTTPS_PROXY="$HTTP_PROXY_VAL"
    http_proxy="$HTTP_PROXY_VAL"
    https_proxy="$HTTP_PROXY_VAL"
    NO_PROXY="$NO_PROXY_VAL"
    no_proxy="$NO_PROXY_VAL"
  )
fi

if (( use_tun )); then
  [[ -x $TUN_PROXY ]] || { echo "${0##*/}: $TUN_PROXY not found" >&2; exit 1; }
  exec "$TUN_PROXY" "${ENV_CMD[@]}" "$@" "${PROXY_FLAGS[@]}"
else
  exec "${ENV_CMD[@]}" "$@" "${PROXY_FLAGS[@]}"
fi
