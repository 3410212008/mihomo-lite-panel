# Security Policy

## Reporting a vulnerability

Please open a private security advisory on the GitHub repository (Security → Report a vulnerability) or open an issue without sensitive details. Do not include real proxy credentials, subscription URLs, tokens or personal network topology in reports.

## Scope and design notes

- The panel is a local Windows desktop tool. It talks to a mihomo external-controller (default `127.0.0.1:9099`) over HTTP with an optional `Authorization: Bearer <secret>` header.
- Controller requests explicitly bypass system/environment proxies to avoid loops and leaks.
- The base profile selected in settings is read-only; generated configs live in the panel's data directory.
- `settings.json` stores the controller secret in plain text on the local disk (no Windows credential vault integration). Protect your user profile and never share the data directory.
- The panel writes only the current user's `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings` values (`ProxyEnable`, `ProxyServer`) when system-proxy management is enabled, and restores the previous server on disable.
- The app picker (`panel-apps.ps1`) reads local running process names/paths, shortcuts, registry App Paths and installed Microsoft Store package metadata only; command lines are not read and nothing is uploaded.

## Outbound requests

Beyond the local mihomo controller, the only external requests are made by the optional exit test (`panel-test-exit.ps1`), sent **through the configured local proxy**:

| Endpoint | Purpose | Typical traffic |
|---|---|---|
| `https://ipwho.is/?lang=zh-CN` | Exit IP geo / ISP / ASN | a few KB of JSON |
| `https://api.ipify.org` | Fallback IP lookup when ipwho.is fails | tiny plain-text response |
| `https://speed.cloudflare.com/__down?bytes=...` | Latency probes (1-byte requests) and download speed sample (about 2 MB) | ~2 MB per full test |

Results are indicative; a full test consumes roughly 2 MB on your proxy line. No telemetry is collected.

## Supported versions

Only the latest released version receives fixes.
