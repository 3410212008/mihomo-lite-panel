# Security Policy

## Reporting a vulnerability

Please open a private security advisory on the GitHub repository (Security → Report a vulnerability) or open an issue without sensitive details. Do not include real proxy credentials, subscription URLs, tokens or personal network topology in reports.

## Scope and design notes

- The panel is a local Windows desktop tool. It talks to a mihomo external-controller (default `127.0.0.1:9099`) over HTTP with an optional `Authorization: Bearer <secret>` header.
- Controller requests explicitly bypass system/environment proxies to avoid loops and leaks.
- The base profile selected in settings is read-only; generated configs live in the panel's data directory.
- `settings.json` stores the controller secret in plain text on the local disk (no Windows credential vault integration). Protect your user profile and never share the data directory.
- The panel writes only the current user's `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings` values (`ProxyEnable`, `ProxyServer`) when system-proxy management is enabled, and restores the previous server on disable.
- No telemetry. The only outbound request is the optional exit-IP test to `api.ipify.org` through your local proxy port.

## Supported versions

Only the latest released version receives fixes.
