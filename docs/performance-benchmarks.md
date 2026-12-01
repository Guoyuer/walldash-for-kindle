# PW4 power and latency testing

Use the [optional SSH setup](../CONTRIBUTING.md#optional-kindle-development-tools) on a Kindle Paperwhite 4. Record the firmware and WallDash build, orientation, power source, frontlight, and Wi-Fi state. Compare runs with the same conditions and keep charger-powered latency tests separate from battery tests.

## Latency

Open WallDash while connected to a wall charger. Run from the repository root:

```sh
python tools/kctl.py command 'bench on'
python tools/kctl.py command refresh
python tools/kctl.py command 'page 2'
python tools/kctl.py command 'page 4'
python tools/kctl.py command 'page 1'
python tools/benchmark.py
python tools/kctl.py command 'bench off'
```

`command` measures UI dispatch, paint submission, and e-ink refresh wait after the dashboard receives the command. `weather` includes Wi-Fi connection and the network requests. To test a forced suspend cycle, use `python tools/kctl.py command sleep` on the home page, then wait for wake and Wi-Fi before reading the results. This command can suspend even on external power.

`tools/benchmark.py` reads `/tmp/deskdash_bench.tsv` over SSH or accepts a saved TSV. It reports p95 when a group has at least 20 samples.

## Battery

Unplug the charger with the home page open. Let WallDash wake naturally for several hours, including a full night window when comparing night behavior. Reconnect power to collect results:

```sh
python tools/power.py
python tools/power.py --metrics
```

The tools read the hourly power and timing logs from `/mnt/us/deskdash_power.csv` and `/mnt/us/deskdash_metrics.csv`. Compare average discharge current, awake fraction, weather retries, and Wi-Fi time. Compare daytime and the 02:00–05:00 night window separately. Missing hourly samples are worth checking against the device log before calculating an average.

The current estimate uses the BD71827 gauge's raw coulomb counter when available. Awake time comes from the monotonic clock and can include up to about a second of RTC rounding per wake. The runtime estimate uses a 1,503 mAh reference capacity, so measure your device's full discharge for a battery-life figure.

In a November 2026 test on one PW4 with firmware 5.18.1, Wi-Fi off and touch unlocked, bare `rtcwake` suspend drew about 3.1 mA and stock `powerd` suspend about 2.5 mA (±0.3 mA). These estimates cover suspend alone. The running dashboard also wakes to refresh the screen and fetch weather. The stock suspend trial required a power-button wake. See the [original measurements and procedure](https://github.com/Guoyuer/walldash-for-kindle/commit/e400b4d).

The [November 30 PW4 experiment report](https://github.com/Guoyuer/walldash-for-kindle/blob/5245716/docs/pw4-power-experiments-2026-11-30.md) covers the standalone runtime, stock suspend, clock output, SDIO pulls and board power domains. A subsequent battery test scheduled interleaved 996 and 396 MHz CPU caps with 20- and 65-second RTC sleeps. The device became unreachable and the power button did not wake the display. A manual restart was required. The samples were stored in volatile memory and no complete series was retrieved. Keep the stock frequency policy. A frequency-specific cause has not been established.

## Unexpected reboots

WallDash brackets each `mem` cycle with `walldash: mem` markers in the kernel log and enables device callback logging for that cycle. The PW4 firmware saves the previous boot's kernel ring buffer under `/var/local/printklogs`. After an unexpected reboot, reconnect Wi-Fi and start SSH if needed, then run `python tools/kctl.py resume-logs` to save the kernel and WallDash logs to `tools/inbox`. The last begin marker without a matching return narrows the search to the callbacks and other kernel events that follow it. The kernel ring is bounded, so it contains only recent messages and can be incomplete after a reset.
