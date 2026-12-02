# WallDash development notes

Use the [README](README.md) for installation and the [contribution guide](CONTRIBUTING.md) for testing and deployment.

## Code and checks

- Keep changes small. Reuse the existing KOReader widgets and test pure logic in `tests/run.lua`.
- Run `sh tools/check.sh` before deployment. Use LF line endings and BusyBox-compatible shell syntax on the Kindle. Use PowerShell-native syntax on Windows.
- Preserve unrelated work. Read-only investigations leave files and devices alone. Verify the result at the feature's normal entry point.
- Keep private keys, device configuration, and raw captures out of Git. `ref/` and `tools/inbox/` are local directories.

## Standalone runtime

- `standalone/main.lua` starts the runtime from the Kindle library entry. `settings.lua` owns settings persistence.
- `deskdash_dashboard.lua` builds the four pages and dispatches actions. `schedule.lua` owns clock, weather and suspend timing, and `pw4_power.lua` handles hardware operations. Check affected pages in both orientations and languages.
- `deskdash_weather.lua` parses and selects data. `deskdash_weather_job.lua` runs the Wi-Fi wait and requests in a background process. Keep network I/O off the UI thread. Clear `LD_LIBRARY_PATH` when running Kindle system curl.
- Format forecast wall times with `os.date("!...")`. Use `os.time()` for elapsed wall time and the monotonic clock for awake time.

## PW4 power and deployment

- Keep Kindle-specific hardware operations scoped to the PW4. It prefers the BD71827 RTC0 for timed wake and falls back to idle RTC1 when RTC0 is unavailable. It uses `/proc/touch` for touch power and the BD71827 power supply paths. Use the deterministic offscreen check for UI and a PW4 to check suspend, wake, and current draw.
- Wait for e-ink refresh and in-flight weather before suspending. Monotonic timers pause in suspend. Keep one suspend owner, preserve the minute tick on wake, and restore Wi-Fi, touch, and frontlight on interactive wake or close.
- Use a wall charger during SSH development. USB mass-storage mode unmounts `/mnt/us`, and a suspended device cannot answer SSH. Send dashboard commands serially and wait for repaint acknowledgment before capturing the framebuffer.
- Use `sh tools/deploy_dash.sh` for the standalone release. It verifies rendered frames, first paint and process recovery, and restores the previous release on startup failure.
