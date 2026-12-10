#!/bin/bash
# tun-proxy: run apps through a private TUN device (tun2socks -> local SOCKS5).
# Install as root:  sudo install -m755 -o root -g root tun-proxy /usr/local/bin/tun-proxy

SELF=/usr/local/bin/tun-proxy
T2S=/usr/local/bin/tun2socks          # fixed path on purpose, it runs as root
DEFAULT_SOCKS=127.0.0.1:10808
DEV=tunproxy0 ADDR=198.18.0.1/15 MARK=0x7a01 TABLE=7101 PREF=7100
SLICE=tunproxy
STATE=/run/tun-proxy
LOCK=$STATE/lock
finished=0                            # global on purpose (the EXIT trap reads it)

die() { echo "tun-proxy: $*" >&2; exit 1; }
log() { echo "tun-proxy: $*"; }

# ---------------- root side ----------------

remove_dev() {   # removes only the device; nft rules and the blackhole route stay
  ip link del $DEV 2>/dev/null
  return 0
}

teardown() {     # full cleanup, only when nobody uses the tunnel
  nft delete table inet tunproxy 2>/dev/null
  while ip rule del pref $PREF 2>/dev/null; do :; done
  while ip rule del pref $((PREF+1)) 2>/dev/null; do :; done
  ip route flush table $TABLE 2>/dev/null
  remove_dev
}

add_rule() {     # $1 = pref, rest = rule; adds it only if the pref is free
  local pref=$1; shift
  ip rule | grep -q "^$pref:" || ip rule add "$@" pref "$pref"
}

stop_t2s() {     # stop tun2socks and wait for it (SIGKILL after 3 seconds)
  [[ -n ${T2S_PID:-} ]] || return 0
  kill "$T2S_PID" 2>/dev/null
  ( sleep 3; kill -9 "$T2S_PID" 2>/dev/null ) &
  local wd=$!
  wait "$T2S_PID" 2>/dev/null
  kill "$wd" 2>/dev/null
  return 0
}

setup() {        # uses BASE, LEVEL, SOCKS
  remove_dev     # old device only, the old blackhole keeps blocking meanwhile
  "$T2S" --device $DEV --proxy "socks5://$SOCKS" --loglevel warn &
  T2S_PID=$!
  local i
  for i in {1..50}; do
    ip link show $DEV &>/dev/null && break
    kill -0 "$T2S_PID" 2>/dev/null || break      # tun2socks already died
    sleep 0.1
  done
  ip link show $DEV &>/dev/null || { echo "tun2socks did not start"; return 1; }

  ip addr add $ADDR dev $DEV &&
  ip link set $DEV mtu 1400 up &&
  sysctl -qw net.ipv4.conf.$DEV.rp_filter=2 &&
  ip route replace default dev $DEV table $TABLE &&
  ip route replace blackhole default metric 1000 table $TABLE &&
  add_rule $PREF       fwmark $MARK lookup main suppress_prefixlength 0 &&
  add_rule $((PREF+1)) fwmark $MARK lookup $TABLE &&
  nft -f - <<EOF
add table inet tunproxy
flush table inet tunproxy
table inet tunproxy {
  chain out {
    type route hook output priority mangle; policy accept;
    socket cgroupv2 level $LEVEL "$BASE" meta nfproto ipv4 meta mark set $MARK
    socket cgroupv2 level $LEVEL "$BASE" oifname != "lo" meta nfproto ipv6 reject
  }
}
EOF
}

populated() {    # is any process running inside the slice (or below it)?
  grep -qx 'populated 1' "/sys/fs/cgroup/$BASE/cgroup.events" 2>/dev/null
}

guard() {        # runs as a systemd service; owns the tunnel while the slice is in use
  SOCKS=$1 BASE=$2 LEVEL=$3
  stop_all() {
    (( finished )) && return
    finished=1
    # if a newer guard already took over, do not touch its state
    [[ $(<"$STATE/guard.pid" 2>/dev/null) == "$$" ]] || return
    rm -f "$STATE/ready"
    stop_t2s
    teardown
  }
  trap stop_all EXIT
  trap 'exit 0' TERM INT

  # were the rules already there? (leftovers after a tun2socks crash, apps may still run)
  local had_rules=0
  nft list table inet tunproxy &>/dev/null && had_rules=1

  echo $$ >"$STATE/guard.pid"      # before setup, so stop_all can clean up after a failed setup
  if ! setup; then
    if (( had_rules )); then
      # recovery after a crash: keep nft + blackhole so running apps stay blocked
      finished=1                   # stop_all will not call teardown
      stop_t2s
      remove_dev
    fi
    exit 1                         # clean start: stop_all removes everything
  fi
  echo "$SOCKS" >"$STATE/socks"
  echo "$BASE"  >"$STATE/base"
  : >"$STATE/ready"
  log "tunnel is up"

  while :; do
    sleep 2 & wait $!                            # a signal ends the wait at once
    if ! kill -0 "$T2S_PID" 2>/dev/null; then
      # keep the rules (blackhole route) so nothing leaks; the next start refreshes them
      log "tun2socks died, apps in the slice are blocked now"
      finished=1
      exit 1
    fi
    populated && continue
    # nobody is left: re-check under the lock, then remove everything
    exec 9>"$LOCK"; flock 9
    if ! populated; then
      rm -f "$STATE/ready"
      stop_t2s
      teardown
      finished=1
      exec 9>&-
      break
    fi
    exec 9>&-
  done
  log "no apps left, tunnel removed"
}

guard_alive() {
  local p cmd
  [[ -e $STATE/ready && -r $STATE/guard.pid ]] || return 1
  p=$(<"$STATE/guard.pid")
  [[ $p =~ ^[0-9]+$ ]] || return 1
  [[ $(stat -c %u "/proc/$p" 2>/dev/null) == 0 ]] || return 1   # guard runs as root
  cmd=$(tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null) || return 1
  [[ $cmd == *--_guard* ]]
}

priv_up() {      # $1 = pid of the caller, $2 = SOCKS host:port
  local pid=$1 socks=$2 cg base level i unit
  [[ $pid =~ ^[0-9]+$ && -r /proc/$pid/cgroup ]] || die "bad pid"
  [[ -z ${SUDO_UID:-} || $(stat -c %u "/proc/$pid" 2>/dev/null) == "$SUDO_UID" ]] \
    || die "pid is not owned by the caller"
  [[ $socks =~ ^[A-Za-z0-9.-]+:[0-9]{1,5}$ ]] || die "bad SOCKS address, use host:port"
  cg=$(sed -n 's/^0:://p' "/proc/$pid/cgroup")
  [[ $cg =~ ^/[A-Za-z0-9._@/-]+$ && $cg != *..* && $cg == */$SLICE.slice/* ]] \
    || die "caller is not inside $SLICE.slice"
  base=${cg%%/$SLICE.slice/*}/$SLICE.slice; base=${base#/}
  level=$(awk -F/ '{print NF}' <<<"$base")

  [[ -x $T2S && $(stat -c %u "$T2S") == 0 ]] && (( (8#$(stat -c %a "$T2S") & 8#022) == 0 )) \
    || die "$T2S must exist, be owned by root and not be writable by others"

  mkdir -p -m 755 "$STATE"
  exec 9>"$LOCK"; flock 9

  if guard_alive; then
    [[ $(<"$STATE/base") == "$base" ]] || die "the tunnel is used by another user"
    [[ $(<"$STATE/socks") == "$socks" ]] \
      || echo "tun-proxy: tunnel already runs with SOCKS $(<"$STATE/socks"), keeping it" >&2
    return 0
  fi

  # stale state from a crash: drop the markers only, setup() refreshes the rules without a gap
  rm -f "$STATE"/{ready,guard.pid,socks,base}
  : >"$STATE/guard.log"
  unit="tunproxy-guard-$RANDOM"
  systemd-run --quiet --collect --unit="$unit" \
      --property=StandardOutput=append:"$STATE/guard.log" --property=StandardError=inherit \
      -- "$SELF" --_guard "$socks" "$base" "$level" || die "could not start the guard service"
  for i in {1..100}; do
    [[ -e $STATE/ready ]] && return 0
    systemctl is-active --quiet "$unit.service" || break    # guard already died
    sleep 0.1
  done
  systemctl stop "$unit.service" 2>/dev/null
  tail -n 5 "$STATE/guard.log" >&2
  die "the tunnel did not start"
}

priv_stop() {    # force stop; apps that are still running will go direct
  mkdir -p -m 755 "$STATE"
  exec 9>"$LOCK"; flock 9                        # a new start waits until we are done
  systemctl stop 'tunproxy-guard-*.service' 2>/dev/null   # waits for the real stop
  teardown
  rm -f "$STATE"/{ready,guard.pid,socks,base}
  log "tunnel stopped"
}

if [[ ${1:-} == --_priv || ${1:-} == --_guard ]]; then
  (( EUID == 0 )) || die "internal command, must run as root"
  mode=$1; shift
  if [[ $mode == --_guard ]]; then guard "$@"; exit $?; fi
  cmd=${1:-}; shift
  case $cmd in
    up)   priv_up "$@" ;;
    stop) priv_stop ;;
    *)    die "unknown internal command" ;;
  esac
  exit $?
fi

# ---------------- user side ----------------

usage() { echo "usage: ${0##*/} [--stop] command [args...]" >&2; exit 1; }
case ${1:-} in
  "" | -h | --help) usage ;;
  --stop) exec sudo -- "$SELF" --_priv stop ;;
esac
SOCKS=${TUN_SOCKS:-$DEFAULT_SOCKS}

cg=$(sed -n 's/^0:://p' /proc/self/cgroup)
owns_scope=0
if [[ $cg != */$SLICE.slice/* ]]; then
  [[ -n ${TUNPROXY_REEXEC:-} ]] && die "cannot move this process into $SLICE.slice (need cgroup v2 and a systemd user manager)"
  export TUNPROXY_REEXEC=1
  exec systemd-run --user --scope --quiet --slice="$SLICE" -- "$SELF" "$@"
fi
# the marker exists only in the instance that created the scope
[[ -n ${TUNPROXY_REEXEC:-} ]] && owns_scope=1
unset TUNPROXY_REEXEC     # the app must not inherit it

sudo -- "$SELF" --_priv up $$ "$SOCKS" || exit 1

"$@"; rc=$?

# wait only in the instance that owns the scope (a nested run would wait forever)
if (( owns_scope )); then
  while :; do
    mapfile -t procs <"/sys/fs/cgroup$cg/cgroup.procs"
    (( ${#procs[@]} <= 1 )) && break
    sleep 2
  done
fi
exit $rc
