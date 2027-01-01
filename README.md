# TomatoBar

A native macOS menu-bar Pomodoro timer based on the modern TomatoBar app, with daily and weekly productivity statistics integrated from TomatoBar-Stats.

## Features

- Configurable focus, short-break, and long-break intervals
- Focus sets with a long break after the final interval
- Liquid Glass popover with a live progress dial and session markers
- Daily focus/rest totals with percentages
- Monday-to-Sunday weekly chart with previous/next week navigation
- Hover to preview a day; click to pin it
- Persistent local activity history, including intervals stopped before completion
- Optional menu-bar countdown, global start/stop shortcut, notifications, and sound controls
- Launch at login
- `tomatobar://` URL scheme for timer automation
- Sandboxed; no network access

## Requirements

- macOS 15 or later
- Apple silicon Mac (arm64)
- Xcode 26 or later for building from source (required for the Liquid Glass implementation; the app itself runs on macOS 15+)

## Build

1. Open `TomatoBar.xcodeproj` in Xcode.
2. Select the **TomatoBar** scheme and **My Mac** as the destination.
3. Configure signing for your Mac if Xcode requests it.
4. Build and run.

Or build from Terminal:

```bash
xcodebuild -project TomatoBar.xcodeproj \
  -scheme TomatoBar \
  -configuration Release \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

## Signed macOS releases

The GitHub Actions workflow can create a Developer ID signed and Apple-notarized build. This requires an Apple Developer ID Application certificate and Apple notarization credentials; GitHub cannot create those credentials on your behalf.

Create/export your **Developer ID Application** certificate and private key as a password-protected `.p12` file. Base64-encode that file locally:

```bash
base64 -i DeveloperIDApplication.p12 | pbcopy
```

In the repository, open **Settings → Secrets and variables → Actions** and add these repository secrets:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | Base64 contents of the exported `.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | Password used to export the `.p12` |
| `APPLE_ID` | Apple Account email used for notarization |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for that Apple Account |
| `APPLE_TEAM_ID` | Team ID associated with the Developer ID certificate |

After all five secrets are configured, each push to `main` (or a manual workflow dispatch) builds, signs with **Developer ID Application**, submits the app to Apple for notarization, staples the notarization ticket, verifies the result, and uploads a `TomatoBar-4.1-arm64-notarized` artifact.

Without all five secrets, the workflow deliberately produces an **ad-hoc signed** artifact instead. An ad-hoc signature is useful for local testing but is not a substitute for Developer ID signing and notarization, and Gatekeeper may warn when opening it.

Never commit the `.p12` file, private key, certificate password, or Apple app-specific password to Git.

## Software license versus macOS code signing

The project retains the upstream **MIT License**, including the original copyright notice. MIT is the source-code redistribution license; it does not sign or notarize a macOS application. Developer ID signing and Apple notarization are handled separately by the workflow above.

## Statistics and activity history

TomatoBar records state transitions as JSON lines and uses the completed focus/rest intervals to calculate statistics. If the log already exists, TomatoBar reuses it and appends new events rather than truncating or rotating it. The log is stored inside the app's sandbox:

```text
~/Library/Containers/com.github.m-robot404.TomatoBar/Data/Library/Caches/TomatoBar.log
```

Statistics are calculated in the Mac's current time zone. Weeks start on Monday. The weekly chart splits intervals at local midnight, so sessions spanning two days are attributed to both days correctly. History remains on the Mac and is not uploaded.

## Automation

Start or stop the timer:

```bash
open 'tomatobar://startStop'
```

Skip a break:

```bash
open 'tomatobar://skipRest'
```

Show or hide the popover:

```bash
open 'tomatobar://show'
open 'tomatobar://hide'
```

## Credits and license

- The timer app and modern macOS interface are based on [xianlihuang/TomatoBar](https://github.com/xianlihuang/TomatoBar), which builds on the original TomatoBar by [Ilya Voronin](https://github.com/ivoronin/TomatoBar).
- The persistent history and daily/weekly statistics implementation is based on [MarcRibera/TomatoBar-Stats](https://github.com/MarcRibera/TomatoBar-Stats).

The timer sounds are credited by the upstream project to buddhabeats. Distributed under the MIT License; the original copyright and license notice is retained in [LICENSE](LICENSE).
