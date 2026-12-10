**Some proxy tools/utils and tricks.**

## Electron/Chromium

```bash
ln -sf "$PWD"/electron-proxy.sh ~/.local/bin/electron-proxy
```

TCP only:

```bash
electron-proxy app
```

With TUN (UDP) support (required: `tun-proxy` script):

```bash
electron-proxy --tun app
```

## tun2socks

- `tun2socks/tun-proxy.sh` - per-app TUN wrapper (one shared tunnel, removed when last app exits).
- `tun2socks/install.sh` - easy install (via [eget](https://github.com/zyedidia/eget)) and setup.
- [tun2socks repository](https://github.com/xjasonlyu/tun2socks) - for (semi-)manual setup.

Requirements:

- systemd with cgroup v2
- nftables
- sudo

Install:

```bash
cd tun2socks && ./install.sh -u -i -p
```

Example:

```bash
tun-proxy curl ifconfig.me
```

Force TUN stop:

```bash
tun-proxy --stop
```

Logs:

```bash
tail -f /run/tun-proxy/guard.log
```
