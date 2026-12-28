# LimitsTray

[Download for Windows x64](https://github.com/akridiy/LimitsTray/releases/latest/download/LimitsTray.exe)

LimitsTray is a Windows system tray widget for Codex and Google Antigravity. Hover over the ring to see your remaining quotas, local reset times, and countdowns. The upper arc shows your remaining five-hour Codex quota. The lower arc shows your weekly quota.

The widget shows the last known values immediately, then checks for updates. It also refreshes every 30 seconds in the background. Moving the pointer within the icon won't trigger extra requests.

## Getting started

1. Download **LimitsTray.exe** from the [latest release](https://github.com/akridiy/LimitsTray/releases/latest). The executable is unsigned. You can compare its SHA-256 hash with the one in the release notes.
2. Run it on Windows 10 or 11 x64. No separate .NET installation is required.
3. If the ring is hidden, drag it from the tray overflow menu to the taskbar. Right-click it to open settings or quit.

The interface is in Russian. In Settings, you can start the widget at sign-in, hide models with no quota data, or choose which Antigravity models to display. Startup is off by default.

## Optional Codex reset alerts

In Settings, check the item ending in **(codex-reset.com)** to enable Windows notifications and a separate section in the tooltip. This feature is off by default. [Data: codex-reset.com](https://codex-reset.com/).

- A watch indicates a possible bonus reset. Times are local. Forecasts for the next 24 and 48 hours are estimates, not personal reset times.
- The last reported reset may apply only to some accounts. Check your own quota above. The first successful check sets a baseline. Later announcements and confirmations can trigger notifications.
- Click the source link or a notification to open the tracker. If data is stale, the widget hides the forecast.

While enabled, the widget requests the public forecast over HTTPS every 15 minutes. The provider sees your IP address and the app version. The request contains no account details, tokens, logs, or personal quotas. Turning this option off stops the requests. Running the optional diagnostic command `--check-resets` explicitly requests one forecast and writes `resets.png`.

## Data and privacy

- **Codex** — LimitsTray reads quota events from the local session logs. It checks the last megabyte of each of the 20 most recently modified files. Values can stay unchanged until Codex records another event.
- **Antigravity** — Open Antigravity and sign in to get live quotas. Before sending the local token, LimitsTray checks that the expected language server owns the connection on 127.0.0.1. If the server is unavailable, the widget can show cached values. After an account switch, these may belong to the previous account until the next successful refresh.
- **Local storage** — Settings and cached Antigravity quotas are stored in `%LOCALAPPDATA%/LimitsTray`. The widget does not upload session logs or account data to external services.

LimitsTray is an independent project. It displays limits and does not change or reset them.

## Build from source

On Windows with the .NET 10 SDK installed, run these commands in PowerShell from the project directory.

```powershell
dotnet run -c Release -- --test
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o dist
```

The self-test uses sample quota data and checks local connection ownership without accessing your accounts. The release executable is written to `dist/LimitsTray.exe`.

Run with `--check` to generate `preview.png` and `ring.png` from local data. These images may reveal your quotas. Git ignores them by default.
