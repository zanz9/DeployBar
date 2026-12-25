<p align="center">
  <img src="assets/deploybar-icon.png" alt="DeployBar app icon" width="112">
</p>

<h1 align="center">DeployBar</h1>

<p align="center">
  Track your Coolify deployments from the macOS menu bar.
</p>

<p align="center">
  <a href="https://github.com/zanz9/DeployBar/releases/download/v0.1.7/DeployBar-0.1.7-macos-arm64.dmg"><strong>Download</strong></a>
  · <a href="https://github.com/zanz9/DeployBar/releases/tag/v0.1.7">Release notes</a>
  · <a href="README.ru.md">Русский</a>
</p>

<p align="center"><sub>macOS 14+ · Apple Silicon</sub></p>

<p align="center">
  <img src="assets/deploybar-demo.png" width="365" alt="DeployBar in demo mode showing one active deployment and two recent deployments">
  <br>
  <sub>Demo mode uses sample data. No Coolify connection required.</sub>
</p>

## What it does

- See the number of active deployments at a glance. Click the box in the menu bar for deployment status, app, project, and environment when available.
- Right-click or Control-click the menu bar icon for Open and Quit. Only one instance can run per user.
- See up to 25 recent completed deployments across your apps.
- Click a deployment card with an arrow to open that deployment in your default browser.
- Active deployments and recent history refresh independently about every 20 seconds while DeployBar is running, even with the popover closed. History loads progressively and preserves the last successful results when individual apps fail.
- Try demo mode without a Coolify server, or enable launch at login in the app's settings.

## Install and connect

1. On **macOS 14 or later** with an **Apple Silicon** Mac, open the DMG and drag DeployBar into **Applications**.
2. Open DeployBar and click its icon in the menu bar. It does not appear in the Dock.
3. Enter your Coolify server's HTTPS URL and an API token with **read** permission for the resources you want to monitor. Saved tokens are masked and prefilled for the same server in settings.

**Signing:** The downloadable app is ad hoc signed and not notarized by Apple. If macOS blocks the downloaded app, build it locally using the steps below. You do not need to disable macOS security protections.

## Privacy

The server address and token are empty on first launch. DeployBar uses read-only requests directly to your Coolify server and stores the token in macOS Keychain, scoped to that server. There is no separate DeployBar server.

## Build from source

On a Mac with the Xcode Command Line Tools and Swift installed:

```sh
git clone https://github.com/zanz9/DeployBar.git
cd DeployBar
./scripts/build-app.sh
open dist/DeployBar.app
```

To package a DMG locally, run `./scripts/build-dmg.sh`. To try demo mode from Terminal, run `open dist/DeployBar.app --args --demo`.
