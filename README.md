# MyTime

A personal time tracker that lives in the macOS menu bar. Click a type to start or stop its
timer; several can run at once. Everything stays on this Mac: the app is sandboxed and has no
network entitlement, and it uses no third-party code.

- Types nest one level. Starting a child also starts its parent; stopping a parent stops its children.
- Totals count overlapping time once, so a parent's total is the time covered by it or any child.
- History, reports, CSV export and import, a one-time import from aTimeLogger, an automatic CSV
  copy, and a daily database backup.

Requires macOS 26 (Tahoe) or later on a Mac with Apple silicon.

## Install

1. Download `MyTime-<version>.zip` from the
   [latest release](https://github.com/AaronCoplan/MyTime/releases/latest), unzip it and move
   `MyTime.app` to `/Applications`.
2. Open it. The app is not notarized by Apple, so macOS refuses the first time.
3. Open System Settings → Privacy & Security, scroll down to Security and click Open Anyway. The
   button is there for about an hour after step 2.

The app has no Dock icon: look for it in the menu bar. To build it yourself instead, see
[Build from source](#build-from-source).

To update, quit MyTime and replace the app with the new version. Your data is not inside the app
(see [Where the data is](#where-the-data-is)), so it stays. Each version is a new app as far as
macOS is concerned: allow it again as above, turn "Open MyTime at login" off and on again, and
choose the CSV folder again if Settings asks for it.

## Build from source

You need macOS 27 and Xcode 27 (the full app, not only the command line tools). Nothing else is
downloaded: the project has no dependencies.

1. Get the code and build the Release configuration:

   ```
   git clone https://github.com/AaronCoplan/MyTime.git
   cd MyTime
   xcodebuild -project MyTime.xcodeproj -scheme MyTime -configuration Release \
     -derivedDataPath build/DerivedData build
   ```

   It ends with `** BUILD SUCCEEDED **`. If `xcodebuild` says it requires Xcode, point it at
   Xcode with `sudo xcode-select -s /Applications/Xcode.app` and run it again.

2. If an older copy of MyTime is running, quit it: right-click its menu bar item and choose Quit.

3. Install the app and open it:

   ```
   rm -rf /Applications/MyTime.app
   cp -R build/DerivedData/Build/Products/Release/MyTime.app /Applications/
   open /Applications/MyTime.app
   ```

A copy you build yourself opens without the Privacy & Security step. To update it later, run
`git pull` in the `MyTime` folder and repeat the build and the install. Your data is not inside
the app (see [Where the data is](#where-the-data-is)), so replacing the app leaves it alone.

Or open `MyTime.xcodeproj` in Xcode and run the `MyTime` scheme.

## Using it

The app has no Dock icon: look for it in the menu bar, or press ⌃⌥Space to open the panel from
anywhere. Right-click the menu bar item for Open MyTime, Settings and Quit. Opening the app again
while it is running brings its window forward.

The menu bar item shows the latest timer and how long it has run in hours and minutes (`0:42`).
Settings can add seconds (`0:42:10`).

The build is signed ad hoc ("Sign to Run Locally"), so each build is a new app as far as macOS
is concerned. After replacing the copy in `/Applications`, turn "Open MyTime at login" off and on
again, and choose the CSV folder again if Settings asks for it.

## Importing from aTimeLogger

Import… reads both CSV files aTimeLogger writes:

- `type,start,finish,comment,tags`: entries are imported at the times the file gives, read in
  this Mac's time zone.
- `Activity type,Duration,From,To,…`: has dates and durations but no clock times, so each day is
  laid out from 9:00 and its entries are marked approximate.

Use the first when you can. Each type in the preview has a checkbox to leave it out, and Settings
can undo an import.

## Where the data is

`~/Library/Containers/io.github.aaroncoplan.MyTime/Data/Library/Application Support/MyTime/`

- `mytime.sqlite`: the database (SQLite, write-ahead log).
- `Backups/mytime-YYYY-MM-DD.sqlite`: one backup per day, the newest 14 kept (30 or 90 in Settings).

Settings can also keep a `mytime.csv` copy up to date in a folder you choose.

## Layout

- `MyTime/`: the app target, a thin shell that calls into the package.
- `MyTimeKit/`: a local Swift package.
  - `MyTimeCore`: model, the SQLite store, CSV formats, the aTimeLogger importer, totals. No UI.
  - `MyTimeUI`: SwiftUI screens and the AppKit shell (menu bar item, panel, windows, shortcuts).
  - `MyTimeSnapshots`: a development tool that draws every screen to PNG files from sample data.

## Development

```
cd MyTimeKit
swift test                                   # all tests
swift run MyTimeSnapshots /tmp/mytime-shots  # every screen, light and dark, as PNG
```

To run the app without touching real data, give it a profile. Each profile has its own database
and preferences:

```
build/DerivedData/Build/Products/Debug/MyTime.app/Contents/MacOS/MyTime \
  -MyTimeProfile dev -MyTimeSeedSampleData YES -MyTimeOpen history
```

- `-MyTimeProfile <name>`: use `Application Support/MyTime-<name>/` and separate preferences. One copy
  runs per data directory; a second one started on the same profile brings the first forward and quits.
- `-MyTimeSeedSampleData YES`: fill an empty database with made-up entries. Only together with
  `-MyTimeProfile`; without a profile it does nothing, so it never reaches real data.
- `-MyTimeOpen panel|history|reports|types|settings`: open that at launch.
- `-MyTimeImport <path>`: open the import sheet for a file inside the app's container.
- `-MyTimeDebugLog YES`: print what the app shell is doing to standard error.

## License

MIT. See [LICENSE](LICENSE).
