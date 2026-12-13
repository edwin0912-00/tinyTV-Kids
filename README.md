# tinyTV Kids

Keep family videos on the Mac. Choose a folder, resume a film where it stopped and set different viewing hours for school nights and weekends.

[Local library](Sources/tinyTVKidsApp/LocalLibrary.swift) · [Player](Sources/tinyTVKidsApp/Resources/kino.html) · [Viewing rules](Sources/TinyTVKidsCore/Schedule.swift)

![Selecting a local video, resuming playback and setting a bedtime](demo/watch.gif)

*The included web interface, captured in Chromium with sample library data and a [B4](https://github.com/edwin0912-00/b4) render. Playback resumed at 0:04 and advanced past 0:06 in this check. The native Mac window was not used for these captures.*

| Find a film | Resume | Plan the evening |
| --- | --- | --- |
| [![Local library](demo/lib.png)](demo/lib.png) | [![Playback controls](demo/play.png)](demo/play.png) | [![Weekday and weekend limits](demo/hours.png)](demo/hours.png) |

## Run

Requires macOS 13 or later and Swift 5.9+. Build and open the app with `swift run tinyTVKidsApp`. Run the schedule suite with `swift test`.

Add MP4, M4V, MOV, or WebM videos to `~/Movies/tinyTV-Kids`, or choose another folder from the app menu. Playback stays on this Mac and uses byte-range requests for seeking. The first run creates separate `tinyTV-Kids` support and cache folders.

## Use cases

- Browse and play a personal local video library without copying media into the app.
- Resume local playback from saved progress.
- Preview weekday and weekend sleep windows and optional daily watch-time limits.

## Credits and limits

The native window, local library scanner, player, history, and schedule are adapted from the original tinyTV Kids source. The eight schedule cases use a regenerable synthetic seed (`python3 tools/generate-demo-seed.py`).

The public build contains no bundled films, copyrighted catalog dumps, remote catalog or streaming providers, parent relay, TinyBell integration, personal hostnames, credentials, or deployment data. It scans only folders the user selects and sends no media or activity to a service. The daily minute cap defaults to off; this is a local library app, not a device-wide parental-control system. The Swift build and all eight schedule cases passed. Playback in the native WebKit window has not been tested.

The app uses Apple’s AppKit, Foundation, WebKit and AVFoundation frameworks. The demo clip was rendered from the B4 example, and the screenshots show simulated library data.

## Authorship and rights

Original project code by [Edwin Novak](https://github.com/edwin0912-00). Publication grants no additional license to reuse, modify or redistribute this work. Existing licenses, contributor rights and third-party notices remain in effect.
