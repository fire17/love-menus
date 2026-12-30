# Love Menus

Watch CPU, memory and network activity from the menu bar and inspect a point in time.

[Love Apps](https://github.com/fire17/love-apps) · [Love language and SDK](https://github.com/fire17/Love/tree/love/love)

## Try it

Follow a sample from the native telemetry adapter into a meter. Run the tests without installing a login agent.

From this checkout, with the prerequisites below in place, run

```sh
./build.command test
```

macOS 14+. Machine readings may include process names and network addresses. Forecasts use an optional external service.

Build with Xcode Command Line Tools, LLVM 20 and the matching Love SDK. Set LOVE_COMPILER to the compiler path. Run `./build.command` after the test. The separate, optional install script replaces an existing Love Menus installation and registers a per-user login agent. Review it first. The source checkout makes no startup changes.

A native Apple silicon menu bar monitor for this Mac. Its application code uses the Love Lens compiler, the Love XO graph, and the compiler’s current `.blood` file format. It runs as a single native executable with AppKit and system frameworks. No interpreter, web view, admin service or account is required.

## Using it

The small graph shows CPU activity, the ring shows memory use, and the two arrow rows show upload and download rates. Click each to open its own menu. Option-click opens the overview. Right-click opens a list of every panel, settings, pause and quit. Opening the running app in Finder also brings up the overview.

- Use the icons across the top or the left and right arrows to switch panels. Scroll for details. Use the pin to keep the panel open. Click the same meter again to close it. Escape requires keyboard focus and was inconsistent under automated focus changes.
- Hover over a graph to inspect a point. Change the range below it. The 1-minute and 10-minute views use readings from this session. Longer charts show saved minute averages with a current point. Empty regions indicate missing history. Time away from the machine may leave gaps.
- Click the CPU core rings to show numbers. Click the GPU section to expand its graph. Version 1.2 includes a process explorer. Start the executable with `--monitor` to inspect CPU, memory and activity across processes. Keep exported process reports private. CPU usage for a process can exceed 100% across cores.
- In Disks, click a mounted volume to open it in Finder. In Network, click an address to copy it. Automatic network status reflects path availability. The manual Cloudflare test measures the duration of an HTTPS request.
- Use the gear to choose individual items, change their order, switch between combined and separate items, change appearance, temperature units, sampling frequency and process counts. Click a style label to cycle through options. The combined menu can shrink if it meets the camera cutout. The installed preferences use miniature CPU and memory items so all three fit.
- Use the bell to configure rules. Click a threshold or the delay to cycle through choices. Notifications require macOS approval when you enable a rule. After firing, a sustained rule must clear before it can fire again. The delay does not apply to a change of power source or IP.
- Choose a date to inspect events. Connect Calendars requests EventKit access. Event names stay in memory. Use the plus button to add a world clock. Click an existing clock to rename, change or remove it.
- Choose a city in Weather or Settings. Click the hourly strip to advance in six-hour steps. Click the city to change or remove it. Astronomy includes approximate lunar phase and a sky estimate based on nighttime cloud cover, visibility and wind.

## Startup and privacy

The optional per-user installation lives at `~/Applications/Love Menus.app`. The login agent is `~/Library/LaunchAgents/com.fire17.LoveMenus.plist`. It loads in your graphical login session and restarts after an abnormal exit. A deliberate Quit stops it for the rest of the session unless reopened. While asleep, shut down or logged out, this Mac does not collect readings. Use `remove.command` to move the installed app and login agent to the Trash. Quit any manually opened copy first.

Preferences are in the `com.fire17.LoveMenus` defaults domain. The data folder is `~/Library/Application Support/Love Menus`. The numeric history file is a circular buffer of 40,320 slots, approximately 3.55 MB at maximum. It excludes IPs, process names, event names and city names. Removal leaves history and preferences in place.

Optional city searches and forecasts use [Open-Meteo](https://open-meteo.com/) geocoding and forecast data under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). A city search sends the entered query. Once selected, city coordinates are used twice an hour. No location is preselected. Manual public IP lookup and the IP-change rule use [ipify](https://www.ipify.org/). The rule checks every ten minutes. The latency test contacts Cloudflare only when activated. These services receive your IP when contacted. There are no analytics or account sign-ins.

## Scope

This is an independent implementation based on [the iStat Menus feature overview](https://bjango.com/mac/istatmenus/) and the owner's preferred process counts. It includes no Bjango binaries, licensed services, settings files or artwork. It has no paywall. No changes are made to an existing iStat Menus installation.

Fan speeds and temperatures are read-only. macOS controls cooling. Manual fan speeds and automatic fan curves are absent. Other differences include manual weather location, a single provider, fewer rule combinations and visual formats, English labels and estimates for observing conditions. No claim of precise astronomical seeing or complete feature or appearance parity is made.

Hardware readings are tuned to the M3 Max and macOS 14.4. IOReport frequencies are residency-weighted estimates. SMC temperature group labels represent sensor clusters. The pressure gauge uses the inverse system free percentage and the accompanying status uses macOS pressure levels. Disk activity is aggregated across storage drivers. SMART details cover disk0. Network totals count primary physical interfaces to reduce VPN double counting. Per-process rates use accessible processes and are approximate. Network process sampling runs only when viewing that page. Accessory levels depend on what macOS reports for connected devices. Private Apple read interfaces can change with macOS releases.

## Memory in 1.1

On this M3 Max, 1.0 repeatedly jumped above 600 MiB while a menu refreshed. The system charged 526 MiB to graphics in one snapshot. Sixteen 32 MiB graphics regions accounted for most of that cost. The process resident size (RSS) stayed near 108 MiB during those jumps. The measurements show transient allocations. They do not establish a persistent leak.

Version 1.1 draws the panel directly into a display surface. It clears the layer and thumbnail cache when the panel closes, reads long-range charts from disk in small batches, and reuses process counters. The normal two-second sampling interval and existing minute history are preserved.

| Measurement on this Mac | Physical footprint |
| --- | ---: |
| 1.0 running session, peak recorded by macOS | 777.3 MiB |
| 1.1 menu bar before opening a panel | 14.9–15.1 MiB |
| 1.1 menu bar after closing the CPU panel, sampled for 62 seconds | 18.3–18.6 MiB |
| 1.1 CPU and memory panels during the installed build stress test | 26.4–36.0 MiB |
| 1.1 peak during that stress test across all twelve panels | 46.8 MiB |

These measurements cover different sessions and durations. The peak for the earlier session includes more time in use. Physical footprint includes memory charged to the process for graphics. RSS can also include shared and reclaimable pages. After closing the CPU panel, RSS was about 50 MiB. All figures are observations on this Mac.

### Repeating the test

Run the installed executable in a separate test process. The test exercises four passes through all twelve panels, revisits CPU and memory, and draws 224 frames behind the desktop. It includes scrolling and graph inspection. The test uses its own defaults and leaves saved history alone.

```sh
"$HOME/Applications/Love Menus.app/Contents/MacOS/LoveMenus" --memory-test
```

The output reports current physical footprint and the process lifetime peak in bytes from `proc_pid_rusage`. Divide by 1,048,576 for MiB. Exit code 5 means the peak was unavailable or exceeded the 96 MiB regression threshold. This threshold applies only to the test. The test log contains the readings from the installed build.

To inspect the live process during use, open a panel, let it refresh a few times and run the following commands. The second command shows a breakdown of current memory. The third includes the lifetime peak, so brief spikes between samples remain visible.

```sh
pid=$(launchctl print "gui/$(id -u)/com.fire17.LoveMenus" | awk '/pid =/{print $3;exit}')
footprint -p "$pid"
vmmap -summary "$pid" | grep 'Physical footprint'
```

## Build and test

`menus/main.blood` owns navigation, sampling and the application loop. The other Love files implement the meter, formatting, graphs, layouts, preferences, rules and astronomy. `core` contains the local Love graph and tests. The Objective-C files in `mac` implement AppKit rendering and events, hardware, storage and system service bindings. The compiler-generated Love map ships with the executable.

Use the Love Lens kit from the Love project, its matching standard store, Apple Command Line Tools and LLVM 20. Set `LOVE_COMPILER` to the absolute path of its `love` launcher. The Clang wrapper targets Sonoma. Use an empty build directory for a clean link after altering native sources.

```sh
./build.command test
./build.command
../Love\ Menus.app/Contents/MacOS/LoveMenus --version
```

The build defaults to ad hoc signing. Set `SIGN_ID` to your chosen Developer ID Application signing identity to enable hardened runtime signing with a secure timestamp. The install script expects the app next to the source directory. Run `./install.command` to install or replace this build for the current user.

Run the executable with `--smoke` from a fresh scratch directory. It samples locally, checks hit targets and renders all twelve panels as PNGs there. Optional `--smoke --forecast` uses London for one test request without changing preferences. Captures can include local network addresses and process names. Keep them private.

Love core and runtime notices accompany this folder. The original native icon can be regenerated by compiling `make-icon.m` with AppKit and ARC, passing an empty iconset directory and running iconutil.

## For agents

Start with the example above. Read the relevant source and tests before changing anything. Use a scratch directory for generated outputs and report the revision, platform and observed result. Ask before accessing personal data, using paid services or enabling persistent integrations.
