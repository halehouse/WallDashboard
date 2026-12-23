# Wall Dashboard (native Mac app)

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
`Updater.swift` (GitHub release check), `Wallpaper.swift`, `Migration.swift`, `SettingsView.swift`, `SetupAssistant.swift`, `Stocks.swift`, `Settings.swift`.
Page: `web/index.html` (widgets in the `TYPES` table), presets: `web/layouts.js`, Apps Script template: `Resources/google-apps-script.js`.
