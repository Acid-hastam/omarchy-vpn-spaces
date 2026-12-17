# omarchy-vpn-spaces

Per-app WireGuard VPN network namespaces for **Omarchy** (Arch Linux + Hyprland + Quickshell) with native **`Super + Space`** launcher & dock integration.

Instead of routing your entire machine through a single global VPN tunnel, `omarchy-vpn-spaces` keeps your host on direct internet (**No VPN**) and creates isolated WireGuard network namespaces (`vpn-<slug>`) on demand for any app you choose — even running multiple countries simultaneously (e.g., `No VPN`, `VPN DE`, `VPN TR`).

## Features

- **Isolated WireGuard namespaces (`vpn-<slug>`):** Each selected WireGuard profile gets its own network namespace (`vpn-de`, `vpn-tr`, ...) whose outer UDP socket stays bound to `PID 1`'s host network while its inner interface, routes, and DNS stay strictly inside that namespace.
- **Zero DNS leaks on Arch/systemd-resolved:** Automatically overrides `/etc/netns/<ns>/nsswitch.conf` and `/etc/netns/<ns>/resolv.conf` inside each VPN namespace so apps use the VPN tunnel's DNS instead of the host's `systemd-resolved` socket.
- **`Super + Space` launcher toggle:** Clones and patches `omarchy.dock` (`<user>.dock`) to add a dynamic `No VPN | VPN ...` selector (`ButtonGroup`), `Tab` / `Alt+V` cycling, and per-route right-click launch actions.
- **Per-app Dock pin memory:** Pinning an app (`Keep in dock` or dragging onto the dock) remembers whether it was pinned under `No VPN` or a specific VPN profile, and persists across reboots. Right-clicking any dock icon lets you switch its VPN profile too.
- **Concurrent browser support:** Automatically seeds separate Firefox / Chromium-family profiles from your real default profile (bookmarks, logins, extensions) so you can run `No VPN` and `VPN` browsers simultaneously without profile lock crashes.
- **Full desktop theme & IME preservation:** Passes the UWSM user session environment (`QT_QPA_PLATFORMTHEME`, `GTK_*`, `fcitx`, `WAYLAND_DISPLAY`, `PATH`) cleanly into namespaces so Qt/GTK/Electron apps keep your exact Omarchy theme.
- **Interactive CLI installer:** Auto-discovers WireGuard profiles from NetworkManager (`nmcli`) or `/etc/wireguard/*.conf` (or custom `.conf` files), lets you pick profiles & button labels, sets up scoped passwordless `sudoers`, and optionally installs `ip info` (`ip-api.com` lookup) and a `Super+Return` VPN terminal binding.

## Requirements

- Omarchy / Arch Linux with Hyprland & `omarchy-shell`
- `iproute2`, `wireguard-tools`, `util-linux` (`nsenter`, `setpriv`), `python3`, `sudo`
- `NetworkManager` (`nmcli`) or WireGuard `.conf` files

## Quick Start

```bash
git clone https://github.com/Acid-hastam/omarchy-vpn-spaces.git
cd omarchy-vpn-spaces
./bin/omarchy-vpn-spaces install
```

The interactive installer will:
1. Scan NetworkManager and `/etc/wireguard/` for WireGuard profiles (never printing private keys).
2. Let you choose which profiles to enable and customize their launcher button labels (e.g., `VPN DE`, `VPN TR`).
3. Ask whether to disable `autoconnect` on those NetworkManager connections (so the host stays `No VPN` by default), optionally disable the top-bar WireGuard widget, optionally bind `Super+Enter` to open your terminal inside a VPN namespace, and optionally install the `ip info` bash helper.
4. Install `/usr/local/bin/vpn-netns`, `/usr/local/bin/vpn-launch`, `/etc/vpn-netns/<slug>.conf` (`0600 root:root`), and `/etc/sudoers.d/vpn-netns` (`0440`, validated with `visudo -cf`).
5. Clone `omarchy.dock` (if not already cloned), apply the dynamic launcher/dock patch, validate the plugin, and restart `omarchy-shell`.

## CLI Usage

```bash
# Discover available WireGuard profiles without changing anything
./bin/omarchy-vpn-spaces discover

# Scripted (non-interactive) install
./bin/omarchy-vpn-spaces install --profiles germany,turkey --labels germany="VPN DE",turkey="VPN TR" --yes

# List configured profiles & namespace states
./bin/omarchy-vpn-spaces profiles

# Show WireGuard handshakes, routes, and DNS for active namespaces
./bin/omarchy-vpn-spaces status

# Manually start, stop, or execute a command inside a namespace
./bin/omarchy-vpn-spaces up germany
./bin/omarchy-vpn-spaces exec germany -- curl -s https://icanhazip.com
./bin/omarchy-vpn-spaces down all

# Full clean uninstall (restores original cloned dock files)
./bin/omarchy-vpn-spaces uninstall
```

## Security & Privacy Notes

- **No secrets in this repo:** WireGuard private keys and endpoints are never stored in this repository. During `install`, configs are written directly to `/etc/vpn-netns/<slug>.conf` with `0600` (`root:root`) permissions.
- **Scoped sudoers:** `/etc/sudoers.d/vpn-netns` only permits passwordless `sudo` for `/usr/local/bin/vpn-netns` subcommands on the explicitly installed profile slugs, and `vpn-netns exec-user` always drops privileges back to the calling non-root user via `setpriv` before executing any app.
- **Safe backups:** Patching `<user>.dock` saves original files in `.vpn-spaces-backup/` inside the cloned plugin directory so `uninstall` can restore them cleanly.

## License

MIT
