# omarchy-vpn-spaces

![omarchy-vpn-spaces on Omarchy](preview.png)

Run any app through its own **WireGuard VPN** while keeping your desktop on **No VPN** — directly from **`Super + Space`** on **Omarchy**.

![Launcher route toggle](assets/launcher-toggle.png)

No more toggling a global VPN on and off for games, LAN tools, or local servers. Run **No VPN**, **VPN DE**, **VPN TR** (or as many countries as you have) side by side at the same time.

---

## How It Works

![Architecture diagram](assets/architecture.svg)

- Your host (`No VPN`) stays on your normal internet — ideal for games and LAN overlays (like PacketRaft).
- Each WireGuard profile runs in its own isolated Linux network namespace (`vpn-<slug>`) with its own routes, DNS, and **IPv6 kill-switch**.
- Your `Super + Space` launcher gets a clean **`No VPN | VPN ...`** toggle (`Tab` / `Alt+V` to cycle), and **Keep in dock** remembers each app's VPN.
- Optional **Top Bar widget** (`io.github.acid-hastam.vpn-spaces`) shows active namespaces, handshake age, and **Start / Restart / Stop / IP Info** actions.

---

## Quick Start

```bash
git clone https://github.com/Acid-hastam/omarchy-vpn-spaces.git
cd omarchy-vpn-spaces
./install.sh
```

The installer checks dependencies, finds your WireGuard profiles (NetworkManager, `/etc/wireguard/*.conf` with `--scan-root`, or custom `.conf`), lets you choose labels like `VPN DE` / `VPN TR`, patches a clone of `omarchy.dock`, and optionally installs the top-bar widget and `ip info` helper.

> **Requirements:** Omarchy (Arch Linux + Hyprland + `omarchy-shell`), `iproute2`, `wireguard-tools`, `util-linux`, `python3`, `sudo`.  
> **Optional:** `networkmanager`, `curl`, `wl-clipboard` (clipboard import), `zbar` (QR import).

---

## Common Commands

| Task | Command |
| --- | --- |
| Discover WireGuard profiles | `./bin/omarchy-vpn-spaces discover --scan-root` |
| Import from clipboard | `./bin/omarchy-vpn-spaces import --clipboard --name nl --install` |
| Import from QR image | `./bin/omarchy-vpn-spaces import --qr ~/wg.png --name fi --install` |
| Update binaries safely (keeps active VPNs up) | `./install.sh --update --update-sudoers` |
| Install / update top-bar widget | `./install.sh --update --bar-widget` |
| Run read-only health check | `./bin/omarchy-vpn-spaces doctor` |
| Show active status + exit IP | `./bin/omarchy-vpn-spaces status --check` |
| Run a command inside a VPN | `./bin/omarchy-vpn-spaces exec germany -- curl -s https://icanhazip.com` |
| Start / restart / stop a namespace | `./bin/omarchy-vpn-spaces up\|restart\|down germany` |
| Full uninstall | `./bin/omarchy-vpn-spaces uninstall --purge-data --restore-nm-autoconnect` |

---

## Key Features

- **Zero DNS leaks:** Writes per-namespace `resolv.conf` and strips `resolve` from `nsswitch.conf` so apps never leak queries through host `systemd-resolved`.
- **Safe config parsing & IPv6 kill-switch:** Parses WireGuard configs without shell `source`, supports multi-`[Peer]` and IPv4+IPv6 configs, and disables IPv6 inside namespaces with no IPv6 tunnel address.
- **Non-disruptive health checks:** Idle tunnels stay open; changed DNS endpoints are refreshed in-place with `wg set`, and overlapping host subnets (e.g. `10.88.0.0/16`) print a clear warning.
- **Concurrent browsers & link routing:** Automatically seeds separate Firefox / Chromium profiles (`--fast-seed` skips cache bloat). Clicking VPN Firefox again opens a new window inside that same VPN (`MOZ_APP_REMOTINGNAME`), and `vpn-open-url` keeps clicked `http(s)` links inside the same namespace.
- **Safe, atomic dock patching:** `patch_dock.py` checks Omarchy compatibility (`--check`) and prepares all edits in memory before writing.

---

## Security

- No keys or endpoints are stored in this repository. Configs are written to `/etc/vpn-netns/<slug>.conf` (`0600 root:root`).
- Passwordless `sudoers` only covers `/usr/local/bin/vpn-netns` **without `SETENV`**, resets environment/PATH inside `vpn-netns`, and derives namespace/interface names solely from validated slugs.
- `vpn-launch` passes desktop session variables as argv to `/usr/bin/env` **after** `exec-user` drops back to your non-root user with `setpriv`.
- Mutating operations (`up`, `ensure`, `restart`, `down`, and the ensure phase of `exec-user`) are serialized with `flock`, and failed setups roll back partial interfaces/namespaces.
- Original cloned dock files are backed up in `.vpn-spaces-backup/` so `uninstall` restores them cleanly.

---

## Omarchy Community Plugin

The optional Top Bar status widget lives in [`bar-widget/`](bar-widget/) with plugin ID `io.github.acid-hastam.vpn-spaces` and passes `omarchy plugin validate`.

![VPN Spaces Bar Widget](assets/widget-preview.png)

```bash
./install.sh --update --bar-widget
omarchy bar put io.github.acid-hastam.vpn-spaces --section right
```

> **Note:** To list the bar widget in the official [Omarchy Plugin Marketplace](https://github.com/omacom/omarchy-plugin-marketplace), package `bar-widget/` (+ `preview.png`, `README.md`, `LICENSE`) in a standalone plugin repository with `manifest.json` at the repo root and submit a `[Plugin]: VPN Spaces` issue.

---

## License

MIT
