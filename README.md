# 1132 Fixer

<img width="2086" height="216" alt="image" src="https://github.com/user-attachments/assets/7da05d6d-ebbc-4384-ae35-52d2a1e1e6b9" />

## [Download the latest release here](https://github.com/1132-Fixer/macos/releases/latest)

## [Discuss on Telegram](https://t.me/Team1132Fixer)

<img src="Sources/1132Fixer/Resources/AppIcon.png" width="128" alt="1132 Fixer app icon">

![GitHub Release](https://img.shields.io/github/v/release/1132-Fixer/macos?style=for-the-badge) ![GitHub Downloads (all assets, all releases)](https://img.shields.io/github/downloads/1132-Fixer/macos/total?style=for-the-badge) ![Static Badge](https://img.shields.io/badge/mac-silicone-yellow?logo=apple&style=for-the-badge) ![Static Badge](https://img.shields.io/badge/mac-intel-purple?logo=apple&style=for-the-badge) ![Static Badge](https://img.shields.io/badge/mac-universal-green?logo=apple&style=for-the-badge)

## Minimal macOS app with two actions

- `Start Zoom`: closes Zoom if it is running, stops immediately if a VPN interface is active, checks the active network, clears Zoom local data/cache/preferences/log state, requests admin access to flush system DNS caches, then launches Zoom in the required sandbox mode with camera/video access preserved. MAC spoofing uses the traditional method on macOS 13 and on Intel or Ethernet connections; on Apple Silicon Wi-Fi with macOS 14 or later it falls back to rotating the Private Wi-Fi Address, because the legacy method no longer works reliably there.
- `Report a Bug`: opens a small form for optional email + message, then sends metadata plus an attached diagnostics file to the bug report API

## Also in the app

- `Export Diagnostics`: saves the current log and system information as a text file, useful as an attachment for a bug report.
- `Zoom location`: shows where Zoom is expected. If it is not in `/Applications`, pick its `.app` bundle manually, or jump straight to the Zoom download page.
- `Second Zoom instance` (advanced, experimental): duplicates Zoom into a separate ad-hoc-signed copy and launches it in sandbox mode alongside your current Zoom, so you can be signed into two accounts at once. Only one instance can use the camera live at a time; the other keeps running. This may not comply with Zoom's terms depending on your account or license — use it at your own discretion.
- `Meeting links`: setting up the second instance also registers 1132 Fixer as the handler for `zoommtg://` and `zoomus://` links, so clicking a meeting link asks which instance should join it. Other URL schemes are left untouched.

## Updates

On launch, the app checks the GitHub Releases `latest` endpoint and prompts if a newer version is available.

## License and Risk

This project is licensed under the terms in `LICENSE`.
Commercial use is prohibited without prior written permission from the
copyright holders.

Attribution is required: any copy, fork, or derivative of this project must
give clear and prominent credit to the original project, **1132 Fixer**, with
a working link to <https://github.com/1132-Fixer/macos>. You may
not claim the original work as your own. See `LICENSE` for the full terms.

The software is provided "as is" with no warranty. Installing and using it is
at your own risk, and users accept responsibility for any impact on their
systems, network connectivity, or data.
