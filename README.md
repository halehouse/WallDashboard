# Wall Dashboard

A Mac menu bar app that turns an idle Mac into a wall display: a big clock, the weather, your Google Calendar,
a month view and (optionally) stocks and Tesla battery levels, floating over your desktop picture. Touch the mouse or keyboard and it goes away.

![Wall Dashboard](docs/screenshot.png)

- Shows after a set time with no input (default 10 minutes); turns the display off after 24 hours idle.
- Drag and resize widgets in **Edit Layout…**, or pick a preset.
- Night dimming, 12/24-hour clock, °F/°C.
- Google Calendar through a small private Apps Script in your own Google account (the setup assistant walks you through it), plus any iCal links.
- Tesla widget: battery %, charging and estimated range for each car, through your [Tessie](https://tessie.com) account (token kept only on your Mac).
- Checks this page for new versions once a day.

**Install:** download `Wall.Dashboard.zip` from [Releases](https://github.com/halehouse/WallDashboard/releases/latest),
unzip, drag **Wall Dashboard** into Applications and open it. The app isn't notarized, so the first time macOS blocks it:
go to System Settings > Privacy & Security and click **Open Anyway**. macOS 13 or newer, Apple silicon or Intel.

**Update:** menu bar TV icon > **Update Available…** > Download, quit the app, drag the new one over the old one. Settings are kept.

## Building

Build: `./build.sh` → `build/Wall Dashboard.app` (universal, ad-hoc signed, macOS 13+).
Install: `./build.sh install` → copies to /Applications and opens it.
Share: `./build.sh dist` → `dist/Wall Dashboard.zip` (app + `Read Me First.txt`) to AirDrop.
Release: put the new number in `VERSION`, then `./build.sh release "What's new"`. This commits, pushes and
publishes the zip as a GitHub release. Installed copies check https://github.com/halehouse/WallDashboard daily and show
"Update Available: x.y.z…" in the menu (or use Check for Updates…). Settings live outside the app, so replacing it keeps them.

- Menu bar app (TV icon): Show Dashboard Now, Settings…, Troubleshooting (Pretend Idle, Refresh, Show Files), Quit.
- Files: `~/Library/Application Support/WallDashboard/` (settings.json, cache.json, wallpaper/, wall-dashboard.log).
- First launch: offers to import `~/WallDashboard` settings and turn off the old launchd/Chrome version.

Test flags (run the binary directly; also `--assistant-step N` and `--snapshot-ui PATH` for the setup assistant):
`WALLDASH_HOME=/some/folder "build/Wall Dashboard.app/Contents/MacOS/WallDashboard" --no-migrate --no-login-item --show --snapshot out.png`

Sources: `main.swift` (menu, migration prompt), `Controller.swift` (idle, keep-awake, display off),
`Dashboard.swift` (full-screen WKWebView windows, wall:// scheme), `DataStore.swift` (weather + calendars, cache),
`Updater.swift` (GitHub release check), `Tesla.swift` (Tessie), `Wallpaper.swift`, `Migration.swift`, `SettingsView.swift`, `SetupAssistant.swift`, `Stocks.swift`, `Settings.swift`.
Page: `web/index.html` (widgets in the `TYPES` table), presets: `web/layouts.js`, Apps Script template: `Resources/google-apps-script.js`.
