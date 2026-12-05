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

- macOS 27 or later
- Apple silicon Mac
- Xcode 27 for building from source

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

## Statistics and activity history

TomatoBar records state transitions as JSON lines and uses the completed focus/rest intervals to calculate statistics. The log is stored inside the app's sandbox:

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
