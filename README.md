<div align="center">

# MacPulse

**Lightweight, native macOS system monitor for Apple Silicon in your menu bar.**

Built in pure **Swift 6 + SwiftUI** with zero external dependencies and no Xcode required.

<p>
  <strong>English</strong> · <a href="README.es.md">Español</a>
</p>

<p>
  <a href="https://github.com/diegomadariaga/macpulse/releases/latest">
    <img src="https://img.shields.io/github/v/release/diegomadariaga/macpulse?style=flat-square&label=release&color=0A84FF" alt="Latest Release" />
  </a>
  <a href="https://github.com/diegomadariaga/macpulse/releases">
    <img src="https://img.shields.io/github/downloads/diegomadariaga/macpulse/total?style=flat-square&color=30D158" alt="Downloads" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-black?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="LICENSE">
    <img src="https://img.shields.io/github/license/diegomadariaga/macpulse?style=flat-square" alt="MIT License" />
  </a>
</p>

<h3>
  <a href="https://github.com/diegomadariaga/macpulse/releases/latest/download/MacPulse.dmg">⬇️ Download MacPulse.dmg (Latest)</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/diegomadariaga/macpulse/releases">All Releases</a>
</h3>

</div>

<!--
### Screenshots
Add screenshots in `docs/screenshots/` and uncomment this block:

<p align="center">
  <img src="docs/screenshots/popover.png" alt="MacPulse Popover" width="420" />
  <img src="docs/screenshots/dashboard.png" alt="MacPulse Detailed View" width="420" />
</p>
-->

---

## Features

- **Customizable Menu Bar** — Displays live network throughput (`↓ / ↑`) by default, with toggles for `CPU%`, `GPU%`, `RAM%`, and `SSD%` directly from popover settings.
- **Smart Power-Saving Sampling** — When the popover and detailed window are closed, MacPulse only samples the metrics currently visible in the menu bar.
- **Network** — Live global download/upload speeds, historical chart, per-interface breakdown (Wi-Fi, Ethernet, VPN), local IP address, and session totals.
- **CPU & GPU** — Overall and per-core utilization (P-cores and E-cores on Apple Silicon), GPU usage (Device, Renderer, Tiler, and in-use VRAM via `IOKit`), plus top CPU processes (read-only).
- **Memory (RAM)** — Physical usage, breakdown (Apps, Wired, Compressed), Memory Pressure, Swap usage, and top RAM processes (read-only).
- **Storage & Disk Scanner** — All mounted volumes (internal + external/USB, distinguishing macOS purgeable space), live read/write throughput (MB/s), quick Finder reveal, safe external drive ejection, and an **on-demand large-folder scanner** with breadcrumb navigation and safe move-to-Trash deletion.

---

## Requirements

- **macOS 14.0 (Sonoma)** or later
- **Apple Silicon** (`arm64`)
- **Zero external dependencies** (native AppKit, SwiftUI, IOKit, Network)

---

## Installation

### Option 1: Download DMG (Recommended)

1. Download the latest **[MacPulse.dmg](https://github.com/diegomadariaga/macpulse/releases/latest/download/MacPulse.dmg)** from [GitHub Releases](https://github.com/diegomadariaga/macpulse/releases).
2. Open `MacPulse.dmg` and drag **MacPulse.app** into your **Applications** folder.
3. Launch **MacPulse** from Applications or Spotlight.

> [!NOTE]
> **First-time launch (Gatekeeper notice):** MacPulse is currently ad-hoc signed and not notarized with an Apple Developer ID. If macOS says the app cannot be opened or is damaged, clear the quarantine attribute in Terminal:
>
> ```bash
> xattr -cr /Applications/MacPulse.app
> ```
>
> Alternatively, try opening the app once and then go to **System Settings → Privacy & Security → Open Anyway**.

### Option 2: Build from Source

Only **Xcode Command Line Tools** are required (full Xcode is not needed):

```bash
git clone https://github.com/diegomadariaga/macpulse.git
cd macpulse

# Run unit tests and live sensor verification
./scripts/run_tests.sh

# Build MacPulse.app into ./build/MacPulse.app
./scripts/build_app.sh

# Build and install directly into /Applications/MacPulse.app
./scripts/build_app.sh --install
```

---

## Privacy & Security

- **Zero telemetry or analytics** — Never collects usage metrics, crash reports, or personal identifiers.
- **Transparent, minimal network activity** — The only outbound internet connection is an optional update check against GitHub Releases (`api.github.com`), which can be disabled from popover Settings. Downloaded updates require a valid SHA-256 checksum, optional Ed25519 signature verification (when built with a release public key), and `codesign --verify --deep --strict` before installation. When the Android TV / Google TV remote is enabled, MacPulse communicates strictly over your local network (LAN).
- **Read-only process monitoring** — Inspects CPU/RAM usage without terminating or modifying processes.
- **Safe file cleanup** — The disk scanner only runs on demand and sends deleted items to the macOS Trash.
- Includes a standard [`PrivacyInfo.xcprivacy`](Sources/MacPulse/Resources/PrivacyInfo.xcprivacy) manifest covering `UserDefaults`, `DiskSpace`, and `FileTimestamp`.

---

## Project Structure

```text
macpulse/
├── Sources/
│   ├── MacPulseCore/   # System monitors (CPU, GPU, RAM, Network, Storage), models & state
│   └── MacPulse/       # SwiftUI app entry point, menu bar & views
├── Tests/
│   └── MacPulseTests/  # Unit and sensor tests
└── scripts/
    ├── run_tests.sh    # Run tests and live sensor checks
    ├── build_app.sh    # Build and optionally install MacPulse.app
    └── release.sh      # Package MacPulse.dmg and publish a GitHub Release
```

---

## Releasing (Maintainers)

Releases are managed with **[Release Please](https://github.com/googleapis/release-please)** via [`.github/workflows/release.yml`](.github/workflows/release.yml):

1. Merge PRs into `main` using **Conventional Commits** (`feat:`, `fix:`, `perf:`, `refactor:`, or `BREAKING CHANGE:` / `type!:`).
2. Release Please automatically opens and updates a single **Release PR** (`chore(main): release X.Y.Z`) that batches all changes into `CHANGELOG.md` and computes the next SemVer version.
3. Nothing is published while that PR remains open. When you are ready to ship, **merge the Release PR** — GitHub Actions will run tests on `macos-15`, package `MacPulse.dmg` and `MacPulse.zip` with SHA-256 checksums, attach them to the release, and publish it atomically.
4. You can also test or package a release locally with `./scripts/release.sh`:

```bash
# Test everything locally (tests + release build + DMG) without pushing
./scripts/release.sh 1.0.0 --dry-run

# Manual local release (requires authenticated `gh` CLI)
./scripts/release.sh 1.0.0
```

---

## Contributing

Issues and pull requests are welcome! Before opening a PR, please make sure `./scripts/run_tests.sh` passes locally.

## License

Licensed under the [MIT License](LICENSE).
