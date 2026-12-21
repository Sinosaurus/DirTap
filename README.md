# DirTap · 顺手开

**English** · [简体中文](README.zh-CN.md)

[![Docs](https://img.shields.io/badge/docs-GitHub%20Pages-blue)](https://sinosaurus.github.io/DirTap/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Right-click a folder in Finder to open it with your favorite app, or right-click an empty area of a Finder window or the desktop to open the current directory. Supports macOS 15 and later across your home directory and its subfolders. Displays as **DirTap** in English and **顺手开** in Simplified Chinese.

- Download (macOS Release): [Latest GitHub Release](https://github.com/Sinosaurus/DirTap/releases/latest)
- Live Docs & Showcase: [https://sinosaurus.github.io/DirTap/](https://sinosaurus.github.io/DirTap/)
- Feedback & Bug Reports: [GitHub Issues](https://github.com/Sinosaurus/DirTap/issues)
- License: [MIT License](LICENSE)

![DirTap Settings](docs/assets/settings-en.png)

## Installation & Setup

Download the latest release archive from [GitHub Releases](https://github.com/Sinosaurus/DirTap/releases/latest), unzip it, and open `Install DirTap.app` — or build from source by running `./build.sh` from the project root on your Mac.

1. Open `build/Install DirTap.app` and choose **Open DirTap Settings**. First-time installation places the app at `~/Applications/DirTap.app` (upgrades automatically migrate earlier bundle names such as Foldwing, 右启, or TerminalHere when the target name is free).
2. On first launch, choose **Authorize a Folder…** to grant read-only access to the parent folder where you keep projects (for example, `Projects`), so existing and future subfolders can reuse that authorization. If you only use Terminal, choose **Set Up Later**. Turn on the apps you want to see in Finder—Terminal is enabled by default, with Visual Studio Code and iTerm2 available, plus **Add App…** to pick any other installed app that can open folders.
3. In your home directory, right-click a single folder and choose **Open Terminal Here** or **Open Folder with …**. To open the directory you are viewing, right-click an empty area of the Finder window. Right-clicking an empty area of the desktop opens the Desktop folder. DirTap uses the built-in macOS Terminal service when available; for other apps, authorizing a parent folder once covers its subfolders.
4. Changes in Settings are saved automatically and take effect the next time you open the Finder context menu. The bottom of the Settings window shows whether the Finder extension is enabled and links directly to System Settings. Use the **Privacy & Help** menu to view bundled policies, open GitHub Issues, or clear saved folder permissions.

Use the language menu beside the globe icon in the top-right corner of Settings to choose **System Default**, **简体中文**, or **English**. The Settings window switches immediately and the Finder menu follows on its next open.

To uninstall, disable DirTap in System Settings → Finder Extensions and move the installed app to the Trash.

## Local Development

Run a single command from the project root to rebuild and execute the offline regression suite:

```sh
./build.sh
```

The build script uses the local macOS SDK, Swift compiler, and Python 3. It builds the app and installer for the current architecture in a temporary directory, runs offline checks for Terminal launching, folder authorization, menu routing, installer upgrades, entitlements, and bilingual resources, and only updates `build/DirTap.app` and `build/Install DirTap.app` if all checks pass. You can re-run the same suite against an existing build with `./Tests/run-all.sh`.

To include live desktop Terminal launch verification in the build, run `./build.sh --test-terminal` in a logged-in GUI session (or `python3 Tests/terminal-integration.py` standalone).

### Full Regression & Verification

- `./build.sh --full`: Rebuilds in a staging directory and runs offline tests, bilingual UI rendering, live Terminal launch, Store archive checks, and build gates before replacing artifacts. See [Tests/测试用例.md](Tests/测试用例.md) for manual checklist items.
- `python3 Tests/verify.py`: Runs offline functional, rollback-safety, and universal Store archive checks, saving logs under `build/QA-…`.
- `python3 Tests/verify.py --live` / `--real-apps`: Renders bilingual Settings windows, verifies minimum-size scrolling, and tests live launches with Terminal, VS Code, and iTerm2.

### Key Source Files

- `Sources/App/SettingsWindow.swift` & `FolderAccess.swift`: Native settings UI and security-scoped folder bookmark handling.
- `Sources/Shared/MenuPreferences.swift`: Imports existing menu/language preferences on first run and publishes updates via App Group for the Finder extension.
- `Sources/FinderExtension/FinderSync.swift`: Provides context menus for single folders, Finder window backgrounds, and the desktop. Check extension registration with `pluginkit -m -v -i local.mactools.TerminalHere.FinderExtension`.

## Mac App Store Preparation

Open `DirTap.xcodeproj` and select the **DirTap** scheme to build the sandboxed Store bundle (the one-click local installer is built separately).

- App icon assets live at [Assets/AppIcon-1024.png](Assets/AppIcon-1024.png) and [Assets/AppIcon.icns](Assets/AppIcon.icns).
- Store metadata and bilingual screenshots are in [Release/商店文案.md](Release/商店文案.md) and [Release/Screenshots](Release/Screenshots) (regenerable via `python3 Release/Tools/render-screenshots.py`).
- Run `python3 Release/Tools/export-website.py` to generate `build/DirTap-website.zip`, or use the `docs/` site deployed via GitHub Pages. Support and privacy pages direct users to [GitHub Issues](https://github.com/Sinosaurus/DirTap/issues).
- Run `python3 Release/Tools/archive-store.py` to create and validate a signed universal archive, then follow [Release/提交指南.md](Release/提交指南.md).
