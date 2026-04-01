# ClaudeUsage

A lightweight macOS menu bar app that shows your **Claude.ai usage** at a glance — no browser tab required.

```
🟡 74%  ·  ⚡39%
```

- **Left number** = current 5-hour session usage
- **Right number** = weekly usage
- Color changes: 🟢 < 70% · 🟡 70–89% · 🔴 ≥ 90%
- Auto-refreshes every 5 minutes
- Shows time until next reset

## How it works

The app uses an embedded **WKWebView** with a persistent cookie store. After a one-time login, it silently calls the `claude.ai` usage API in the background — no browser needed, no cookies to copy, no API keys.

## Requirements

- macOS 12 (Monterey) or later
- Xcode Command Line Tools (`xcode-select --install`)
- A Claude.ai account (Pro or Max)

## Build & Install

```bash
git clone https://github.com/YOUR_USERNAME/ClaudeUsage
cd ClaudeUsage
./build.sh
cp -r build/ClaudeUsage.app /Applications/
open /Applications/ClaudeUsage.app
```

The first launch opens a login window. Sign in to Claude.ai — the window closes automatically and the usage appears in your menu bar.

## Add to Login Items

**System Settings → General → Login Items** → add `ClaudeUsage.app` to start it automatically on boot.

## Project structure

```
Sources/
├── main.swift              Entry point
├── AppDelegate.swift       App lifecycle
├── UsageFetcher.swift      WKWebView + API call logic
└── StatusBarManager.swift  Menu bar UI
Info.plist                  App bundle config
build.sh                    Build script (universal binary)
```

## License

MIT
