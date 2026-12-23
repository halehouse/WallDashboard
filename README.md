# Wall Dashboard

A Mac menu bar app that turns an idle Mac into a wall display: a big clock, the weather, your Google Calendar,
a month view and (optionally) stocks and Tesla battery levels, floating over your desktop picture. Touch the mouse or keyboard and it goes away.

![Wall Dashboard](docs/screenshot.png)

- Shows after a set time with no input (default 10 minutes); turns the display off after 24 hours idle.
- Drag and resize widgets in **Edit Layout…**, or pick a preset.
- Night dimming, 12/24-hour clock, °F/°C.
- Google Calendar through a small private Apps Script in your own Google account (the setup assistant walks you through it), plus any iCal links.
- Tesla widget: battery %, charging and estimated range for each car, through your [Tessie](https://tessie.com) account (token kept only on your Mac).
- Updates itself in one click (**Update Available…** > **Install and Relaunch**); updates are signed, see [Security](#security).

## Widgets and layouts

Mix and match: Clock, Weather, Today and tomorrow, Month, Stocks and Tesla. Each widget picks the best look for the size you give it.
*(Screenshots use sample data.)*

| | |
|---|---|
| ![Every widget](docs/everything.png) **Everything:** clock, weather, agenda, stocks and Tesla | ![Tesla and stocks](docs/tesla-stocks.png) **Tesla and stocks:** both cars side by side, sparklines on the stocks |
| ![Calendar focus](docs/calendar-focus.png) **Calendar focus** preset | ![Big clock](docs/big-clock.png) **Big clock** preset |

**Edit Layout…** (menu bar) puts the dashboard in edit mode: drag widgets to move them, drag the corner to resize,
**×** to remove, **+ Add widget** to add one, or pick a preset.

![Edit mode](docs/edit-mode.png)

- **Stocks:** any Yahoo Finance symbols (indexes like ^GSPC, stocks, ETFs, crypto). Click the change pill in edit mode to switch between % and points.
- **Tesla:** battery %, a bar with your charge-limit mark (amber below 40%, red below 20%), charging and "full by" time, and range estimated from your recent driving. Needs a [Tessie](https://tessie.com) access token (Settings > Tesla); it doesn't wake the cars.

**Install:** download `Wall.Dashboard.zip` from [Releases](https://github.com/halehouse/WallDashboard/releases/latest),
unzip, drag **Wall Dashboard** into Applications and open it. The app isn't notarized, so the first time macOS blocks it:
go to System Settings > Privacy & Security and click **Open Anyway**. macOS 13 or newer, Apple silicon or Intel.

**Update:** menu bar TV icon > **Update Available…** > **Install and Relaunch**. Settings are kept. (Versions before 1.3.0 update by hand once.)

## Security

- **Signed updates.** Each release zip is signed with a private key that never leaves the developer's Mac. The app checks the
  signature against the public key built into it (`Sources/Updater.swift`) and refuses anything that doesn't match, so a
  compromised GitHub account can't push code to installed copies.
- **Locked-down page.** The dashboard page only runs scripts shipped inside the app (Content Security Policy) and can't navigate
  to web addresses. Calendar, weather, stock and Tesla data are shown as text, never run.
- **Your data stays on your Mac.** Settings, calendar link and key, Tessie token and cache live in
  `~/Library/Application Support/WallDashboard`; the token file is readable only by your account. Nothing is sent anywhere
  except the data sources you set up.
- No third-party packages are downloaded at build time; the few bundled files (ical.js, fonts) are in `web/vendor`.

## Building

Build: `./build.sh` → `build/Wall Dashboard.app` (universal, ad-hoc signed, macOS 13+).
Install: `./build.sh install` → copies to /Applications and opens it.
Share: `./build.sh dist` → `dist/Wall Dashboard.zip` (app + `Read Me First.txt`) to AirDrop.
Release: put the new number in `VERSION`, then `./build.sh release "What's new"`. This signs the zip with
`~/.walldashboard-release-key` (`tools/release-sign.swift`), commits, pushes and publishes the zip and its signature as a GitHub release. Installed copies check https://github.com/halehouse/WallDashboard daily and show
"Update Available: x.y.z…" in the menu (or use Check for Updates…). Settings live outside the app, so replacing it keeps them.

- Menu bar app (TV icon): Show Dashboard Now, Settings…, Troubleshooting (Pretend Idle, Refresh, Show Files), Quit.
- Files: `~/Library/Application Support/WallDashboard/` (settings.json, cache.json, wallpaper/, wall-dashboard.log).
- First launch: offers to import `~/WallDashboard` settings and turn off the old launchd/Chrome version.

Test flags (run the binary directly; also `--assistant-step N` and `--snapshot-ui PATH` for the setup assistant):
`WALLDASH_HOME=/some/folder "build/Wall Dashboard.app/Contents/MacOS/WallDashboard" --no-migrate --no-login-item --show --snapshot out.png`

Sources: `main.swift` (menu, migration prompt), `Controller.swift` (idle, keep-awake, display off),
`Dashboard.swift` (full-screen WKWebView windows, wall:// scheme), `DataStore.swift` (weather + calendars, cache),
`Updater.swift` (GitHub release check, signed self-update), `Tesla.swift` (Tessie), `Wallpaper.swift`, `Migration.swift`, `SettingsView.swift`, `SetupAssistant.swift`, `Stocks.swift`, `Settings.swift`.
Page: `web/index.html` + `web/app.js` (widgets in the `TYPES` table; `?layout=` previews a layout in a browser), presets: `web/layouts.js`, Apps Script template: `Resources/google-apps-script.js`.
