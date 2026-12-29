# LimitsTray

[Download for Windows x64](https://github.com/akridiy/LimitsTray/releases/latest/download/LimitsTray.exe) · [Download for macOS universal (Apple Silicon & Intel)](https://github.com/akridiy/LimitsTray/releases/download/macos-v1.3.0/LimitsTray-1.3.0-macOS-universal.zip)

LimitsTray is a system tray / menu bar widget for Codex and Google Antigravity. Hover over the ring to see your remaining quotas, local reset times, and countdowns. The upper arc shows your remaining five-hour Codex quota. The lower arc shows your weekly quota.

The widget shows the last known values immediately, then checks for updates. It also refreshes every 30 seconds in the background. Moving the pointer within the icon won't trigger extra requests.

## Getting started

### Windows

1. Download **LimitsTray.exe** from the [latest release](https://github.com/akridiy/LimitsTray/releases/latest). The executable is unsigned. You can compare its SHA-256 hash with the one in the release notes.
2. Run it on Windows 10 or 11 x64. No separate .NET installation is required.
3. If the ring is hidden, drag it from the tray overflow menu to the taskbar. Right-click it to open settings or quit.

### macOS

1. Download **LimitsTray-1.3.0-macOS-universal.zip** from the [macOS release](https://github.com/akridiy/LimitsTray/releases/tag/macos-v1.3.0). No Xcode or .NET installation is required.
2. Unzip it and drag **LimitsTray.app** into **Applications** (`/Applications`).
3. Launch **LimitsTray** on macOS 13 (Ventura) or later (Apple Silicon or Intel). Because the app is ad hoc signed and not notarized with Developer ID, Gatekeeper may warn on first launch: right-click **LimitsTray.app** and choose **Open**, or allow it in **System Settings → Privacy & Security**. Do not disable Gatekeeper globally.
4. Right-click (or Control-click) the ring icon in the menu bar to open settings or quit.

On Windows, the interface supports **English (`EN`)** and **Russian (`RU`)**. Switch between them in **Settings → Language** (`Настройки → Язык`); the UI updates immediately without restarting, and the selection persists in `settings.json`. Existing configurations and Russian OS locales default to Russian (`RU`), while new configurations on non-Russian locales default to English (`EN`). Product and model names (`Codex`, `Antigravity`, `LimitsTray`, etc.) stay unchanged.

In Settings, you can start the widget at sign-in, toggle the quota burn-rate forecast, clear burn-rate history, hide models with no quota data, switch theme (`Dark`/`Light`), change language (`EN`/`RU`), or choose which Antigravity models to display. Startup is off by default.

## Changelog (local candidate)

- **Windows EN/RU localization (on top of 1.3.0 / `6071e10`)**:
  - Added `Language` setting (`en` / `ru`) with live switching in **Settings → Language**, persistence in `settings.json`, Russian default for existing/legacy configs and Russian OS locales, and English default for new configs on non-Russian locales.
  - Localized tooltip headings, column labels (`Limit`, `Remaining`, `Resets at`, `In`), status badges (`Live`, `Cached`, `Logs (not live)`, `Stale`), empty states, burn-rate forecast messages (`About … left at this pace`, `Lasts until reset`, `Forecast unavailable`), reset news card and notifications, tray tooltip, context menu, and error dialogs.
  - Kept canonical internal window keys, brand/model names, API payloads, quota calculations, caching, and security behavior unchanged.
  - Formatted dates and decimal separators per active language while keeping reset timestamps in the local system timezone.
  - Added deterministic EN/RU checks in `Check.cs` (`--test`) with no external network calls.
- **macOS localization status**: Pending — macOS build/compiler is unavailable on Windows, and the previously reported macOS `BurnRate.swift` compile issue is not verified or concealed here.

## Optional Codex reset alerts

In Settings, check the item ending in **(codex-reset.com)** to enable native notifications and a separate section in the tooltip. This feature is off by default. [Data: codex-reset.com](https://codex-reset.com/).

- A watch indicates a possible bonus reset. Times are local. Forecasts for the next 24 and 48 hours are estimates, not personal reset times.
- The last reported reset may apply only to some accounts. Check your own quota above. The first successful check sets a baseline. Later announcements and confirmations can trigger notifications.
- Click the source link or a notification to open the tracker. If data is stale, the widget hides the forecast.

While enabled, the widget requests the public forecast over HTTPS every 15 minutes and respects `Retry-After`. The provider sees your IP address and the app version (`LimitsTray/1.3.1`). The request contains no account details, tokens, logs, or personal quotas. Turning this option off stops the requests. On Windows, running the optional diagnostic command `--check-resets` explicitly requests one forecast and writes `resets.png`.

## Data, privacy, and limitations

- **Codex** — LimitsTray reads live Codex rate limits via the local read-only `codex app-server --listen stdio://` (`initialize`, `initialized`, `account/rateLimits/read`; strictly the `codex` bucket; no model turns, network listener, or credentials stored). If live CLI reads fail or are unavailable, it falls back to local session logs (`$CODEX_HOME/sessions` or `~/.codex/sessions`, last megabyte of the 20 most recently modified files) with an explicit `Логи (не live)` timestamp badge, and never records fallback log snapshots into burn-rate history.
- **Antigravity** — Open Antigravity and sign in to get live quotas. Before sending the local token, LimitsTray checks that the expected language server owned by the current user owns the connection on `127.0.0.1` (Windows: `GetExtendedTcpTable`; macOS: `libproc` / `proc_pidfdinfo`). Proxies, redirects, and cookies are disabled for local requests. If ownership cannot be verified, no token is sent and the widget shows cached values or an unavailable status. After an account switch, cached values may belong to the previous account until the next successful refresh.
- **Burn-rate forecast** — Using only existing snapshots (no extra API calls, no polling changes, no telemetry), LimitsTray estimates consumption in percentage points per hour (`−8 п.п./ч · ~2 ч 30 мин`) via a Theil–Sen median slope and compares projected remaining quota to each limit's own reset time (`🟢` ok, `🟡` borderline, `🔴` likely to run out early, `⚪` insufficient/stale data). Independent windows, models, accounts (hashed via truncated SHA-256), and reset epochs are isolated in a bounded ring buffer (`burn_history.json`) with no raw emails, tokens, or session logs saved. Cached/offline snapshots are never recorded as new measurements.
- **Local storage** — Settings, cached Antigravity quotas, and burn-rate history (`burn_history.json`) are stored in `%LOCALAPPDATA%/LimitsTray` on Windows and `~/Library/Application Support/LimitsTray` on macOS. The widget does not upload session logs or account data to external services.
- **macOS verification status** — The macOS universal build and unit tests run on GitHub Actions `macos-latest` using synthetic data. Live integration against a signed-in macOS Antigravity installation, interactive hover UI on a physical Mac, and execution on Intel Mac hardware have not yet been verified.

LimitsTray is an independent project. It displays limits and does not change or reset them.

## Build from source

### Windows

On Windows with the .NET 10 SDK installed, run these commands in PowerShell from the project directory:

```powershell
dotnet run -c Release -- --test
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o dist
```

The self-test uses sample quota data and checks local connection ownership without accessing your accounts. The release executable is written to `dist/LimitsTray.exe`.

Run with `--check` to generate `preview.png` and `ring.png` from local data. These images may reveal your quotas. Git ignores them by default.

### macOS

On macOS 13+ with Xcode Command Line Tools installed:

```bash
cd macos
swift test
swift build -c release --arch arm64 --arch x86_64
```

The test suite uses synthetic data and verifies loopback connection ownership without sending headers to an unverified owner. The GitHub Actions workflow `.github/workflows/macos.yml` packages `LimitsTray.app`, ad hoc signs it, and archives `LimitsTray-1.3.0-macOS-universal.zip` via `ditto`.
