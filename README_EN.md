# Mihomo Lite Panel

[简体中文](README.md) | English

A lightweight, customizable Windows GUI for [mihomo](https://github.com/MetaCubeX/mihomo) with **per-app proxy controls**, a system tray, network diagnostics and a smart app picker.

> Third-party notice: this is an independent third-party GUI for mihomo. It does **not** provide proxy nodes, subscriptions or proxy services, and is not affiliated with or endorsed by mihomo / MetaCubeX.

![Main window](docs/screenshots/panel.png)

*Screenshot from a sanitized demo environment (mock controller + example data).*

## Features

- **Master switch** — "Enable proxy" / "Direct for everything": switches mihomo between `rule` and `direct` modes and optionally manages the Windows system proxy.
- **Per-app routing** — one sliding switch per app: checked = your proxy group, unchecked = `DIRECT`; unlisted processes follow your base profile rules.
- **Smart app picker** — when adding apps, scans **running processes**, **Desktop / Start-menu shortcuts**, registry **App Paths** and **Microsoft Store packages**; extracts icons and display names; search by name or exe; "running only" filter; refresh; multi-select batch add; already-added entries are hidden; manual exe entry and file browsing remain.
- **System tray & window restore** — the close button hides the window to the tray (left click restores; right-click menu: open console, enable proxy, direct all, exit console; check marks and tooltip reflect live state). Launching it again restores the existing window (minimized, hidden or in tray) instead of failing; exiting the console leaves the proxy state untouched.
- **No console window** — `MihomoLitePanel.exe` (C# WinExe, starts PowerShell with `CreateNoWindow`), built from included source with the project's own icon.
- **Enhanced exit test** — via the local proxy: public IP, country/region/city, ISP & ASN (IPWHOIS, fallback ipify), median HTTPS latency over 3 requests, download speed from a ~2 MB Cloudflare sample (Mbps and MB/s). Runs asynchronously, is cancellable / repeatable and keeps partial results. **The speed test consumes about 2 MB of proxy traffic; results are indicative.**
- **Never edits your profile** — the base YAML is read-only; the panel generates `core\config.active.yaml` (base + `PROCESS-NAME` block) in its data directory.
- **Hot reload with transactional rollback** — rule changes are pushed through the external controller; on any failure (HTTP 400/500, auth failure, offline controller…) files, system proxy and core mode are rolled back.
- **UI** — WPF, dark ice-blue theme, resizable/adaptive layout with scrolling, two original generated starry covers plus custom JPG/PNG/BMP covers remembered across restarts with fallback on load errors.
- **First-run wizard** — core path, base profile, controller address/secret, mixed port, proxy group, system-proxy option; editable later via "设置" (Settings).
- **Reliability** — single-instance mutex (second launch restores the window), validated state files, atomic writes, corrupt JSON preserved, duplicate marker & invalid process-name checks, Unicode/space paths.

## Requirements

| Item | Requirement |
|---|---|
| OS | Windows 10 / 11 (x64) |
| Runtime | Windows PowerShell 5.1 + WPF + .NET Framework 4.8 (built in) |
| Core | Download [mihomo](https://github.com/MetaCubeX/mihomo/releases) yourself (v1.18+, `PROCESS-NAME` rules + `external-controller`) |
| Privileges | Normal user (system proxy is written to HKCU) |

## Quick start

1. Get the project (Release zip or `git clone`).
2. Download the Windows build of [mihomo](https://github.com/MetaCubeX/mihomo/releases) and extract `mihomo.exe`.
3. Prepare a working YAML profile (start from [`config/config.example.yaml`](config/config.example.yaml); replace the placeholder node `192.0.2.10`). It needs `mixed-port`, `external-controller: 127.0.0.1:9099`, `find-process-mode: strict`, `proxies`, a `proxy-groups` entry (e.g. `PROXY`) and `rules` ending with `- MATCH,PROXY`.
4. Double-click **`MihomoLitePanel.exe`** (recommended, no console; `Start.bat` also works).
5. Complete the first-run wizard (core, profile, controller, secret, mixed port, proxy group, system-proxy flag).
6. Click **"开启代理" (Enable proxy)**. If the controller is offline the panel starts your `mihomo.exe -f <data>\core\config.active.yaml -d <data>\core`, reloads the config and points the system proxy at `127.0.0.1:<mixedPort>`.

## Tray behaviour

- **Close (×)** hides the window to the system tray; proxying continues.
- **Left click** the tray icon restores/focuses the main window.
- **Right click** offers Open console · Enable proxy · Direct all · Exit console. Exit leaves the proxy state as is.
- Launching `MihomoLitePanel.exe` again restores the existing window (minimized / hidden / tray) — no duplicate instances.

## How it works

Default data directory: `%APPDATA%\MihomoLitePanel` (override with env `MIHOMO_LITE_PANEL_HOME` or `-DataDir <path>`):

```
settings.json              core/profile paths, controller, port, proxy group, system-proxy flag
state.json                 master switch + app list (name / exes / proxy)
theme.json                 cover preference
core/config.active.yaml    generated working config (base profile + APP-PROXY block)
core/core.pid              PID of the core started by the panel
logs/core.out.log(.err)    core logs
```

On every change the panel:

1. Validates settings/state, injects the block below into `rules:` right before the first `MATCH` rule and writes `core/config.active.yaml`:

   ```yaml
   # >>> APP-PROXY-BEGIN >>>
   # Generated by Mihomo Lite Panel. Do not edit this block by hand.
   # Checked = proxy group, unchecked = DIRECT.
   - PROCESS-NAME,msedge.exe,PROXY
   - PROCESS-NAME,steam.exe,DIRECT
   # <<< APP-PROXY-END <<<
   ```

   A base profile that already contains `APP-PROXY` markers is rejected.
2. Starts the core (if offline and enabling) and waits for the controller.
3. `PUT /configs?force=true` to hot-reload, `PATCH /configs` to set `rule` / `direct` and reads the mode back.
4. Optionally writes `ProxyEnable` / `ProxyServer` under `HKCU\...\Internet Settings` (restores the remembered previous server and disables it on "direct").
5. Atomically saves `state.json`.

Any error rolls back changed files, the system proxy, a newly started core and the core mode. Controller requests are plain local HTTP with `Authorization: Bearer <secret>` when set and **ignore** system/environment proxies. Your `profilePath` file is never modified. The app picker and exit test run in background runspaces (`src\panel-apps.ps1`, `src\panel-test-exit.ps1`) so the UI stays responsive.

## Scope of per-app routing (important)

`PROCESS-NAME` only sees traffic that reaches mihomo:

- ✅ Apps using the Windows system proxy: browsers, Electron apps (VS Code, Discord…), DingTalk, etc.
- ✅ Apps explicitly configured with a local proxy / proxy env vars (e.g. `curl`).
- ⚠️ Apps that ignore the system proxy (many games, UDP apps, some downloaders) bypass mihomo and cannot be controlled by these switches; use mihomo TUN or a process-redirecting tool such as ProxyBridge / Netch / Proxifier.
- `find-process-mode: strict` is required (included in the example).

## Known limitations

- Windows + Windows PowerShell 5.1 (WPF) only; UI text is Simplified Chinese.
- App picker relies on process / shortcut / App Paths / Store scans; a few portable or service apps may need manual exe entry.
- Exit test needs working proxy access to `ipwho.is`, `api.ipify.org`, `speed.cloudflare.com`; partial failures show the results that succeeded.
- The panel manages a core it starts; another client restricting config paths (`SAFE_PATHS`) may cause reload refusals.
- No traffic statistics, autostart or rule editor yet.
- Single-user local use only — never expose the controller publicly.

## Repository layout

```
mihomo-lite-panel/
├── MihomoLitePanel.exe           no-console launcher (built by tools/build-launcher.ps1)
├── Start.bat                     fallback launcher
├── src/                          MihomoLitePanel.ps1, MihomoLitePanel.Core.ps1,
│                                 panel-apps.ps1, panel-test-exit.ps1, panel.xaml, wizard.xaml
├── launcher/MihomoLitePanelLauncher.cs
├── assets/                       cover-night.png, cover-stars.png, app.ico (all original)
├── config/config.example.yaml
├── docs/                         screenshots/panel.png, TESTING.md
├── tests/                        run-tests.ps1, mock-controller.ps1
├── tools/                        generate-art.ps1, build-launcher.ps1
└── README.md / README_EN.md / CHANGELOG.md / SECURITY.md / LICENSE (MIT)
```

## Build & test

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\generate-art.ps1     # covers + icon
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-launcher.ps1  # launcher exe
powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\run-tests.ps1  # 12 tests, mock controller
```

## Privacy & security

- No telemetry. Beyond your local controller, only the optional exit test contacts:
  - `https://ipwho.is/?lang=zh-CN` — IP geo / ISP / ASN;
  - `https://api.ipify.org` — fallback IP query only when ipwho.is fails;
  - `https://speed.cloudflare.com/__down?bytes=...` — latency (1-byte requests) and download speed (~2 MB sample).
  All go through your configured local proxy; a full test uses about 2 MB of traffic.
- The app picker reads local process names, shortcuts, registry App Paths and installed Store package info only; nothing is uploaded and command lines are not read.
- The data directory holds the controller secret; `data/` is git-ignored. Never publish `%APPDATA%\MihomoLitePanel` or real profile YAML files.
- Keep the controller bound to `127.0.0.1`. See [SECURITY.md](SECURITY.md).

## License & acknowledgements

- Code and original art/icon: [MIT License](LICENSE).
- mihomo is **not bundled**; get it from [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) and follow its license.
- Thanks to mihomo / MetaCubeX and contributors. Not affiliated with or endorsed by them.
- `192.0.2.10` in the example profile is an RFC 5737 documentation address.
