# Weather sources and model selection

## Fixed location

Exit WallDash and open `walldash/settings.lua`. Add these entries inside the settings table, replacing the example coordinates with your own. The city name is optional. When both coordinates are set, WallDash skips IP geolocation.

```lua
["deskdash_lat"] = 48.8584,
["deskdash_lon"] = 2.2945,
["deskdash_city"] = "Paris",
```

## Data sources

| Display | Source |
| --- | --- |
| Current condition text and icon | Recent US National Weather Service station observation when available. Falls back to the Open-Meteo model if the station report is older than two hours or its condition is unavailable. |
| Current temperature, wind, and humidity | Open-Meteo `best_match` model estimates. |
| Hourly and seven-day forecasts | Open-Meteo's NOAA National Blend of Models (`ncep_nbm_conus`) when the forecast fields are available. Falls back to `best_match` for both pages together. |
| Near-term rain and snow | Open-Meteo `best_match` 15-minute precipitation and snowfall. Falls back to the hourly precipitation summary when there is no near-term notice. |
| UV, sunrise, sunset, and air quality | Open-Meteo forecast and air-quality APIs. AQI is a model estimate. |
| US weather alerts | National Weather Service. |

## Forecast comparison

One seven-day comparison in New York City, ending November 5, 2026, compared day-ahead forecasts from the Open-Meteo Previous Runs API with hourly observations from two NWS stations.

| Station | Matched hours | NBM temperature MAE | `best_match` temperature MAE |
| --- | ---: | ---: | ---: |
| LaGuardia (KLGA) | 95 | 1.10 °C | 2.69 °C |
| Central Park (KNYC) | 142 | 0.92 °C | 2.37 °C |

The temperature results informed the preference for NBM where available. The comparison covers a single city and week, with only one hour of measured precipitation. It does not establish accuracy for other regions, current conditions, or the 15-minute nowcast.

Run `python tools/verify_forecast.py` from the repository root to repeat the comparison for the latest seven days. It uses public weather endpoints and takes a fresh sample each time.

## BLE delivery on the Paperwhite 4

### What the device exposed

The November 30, 2026 probe used a PW4 on firmware 5.18.1. The stock Bluetooth daemon `btd` launched Broadcom's `bsa_server` on `/dev/ttymxc2` with a BCM4343A1 controller patch from `/opt/brcm_4343w`. That controller family supports LE advertising and scanning. `/sys/class/bluetooth` stayed empty with the stock Bluetooth stack running. The stock userspace interface is the practical starting point for this firmware. [CYW4343W datasheet](https://www.infineon.com/assets/row/public/documents/non-assigned/49/infineon-cyw4334wkubgt-datasheet-en.pdf#page=33)

The firmware ships `libbtcli` and a native `btui` test program. The ordinary Bluetooth source (`BTenable 1:1`) brought up `btd`, and the test program could open its BLE session after selecting the BLE provisioning source (`BTenable 1:4`). Under that source, `btui` accepted `BLE_MODE 0` and `createGattServer`, reported `Service Added`, and returned a handle from `startbeacon`. In this build, `startbeaconScanResp` and the inner `scan` command are stubs.

Windows found the Kindle advertisement after the scan also matched the native test program's fixed beacon data. The Kindle then logged both the BLE link opening and closing. The Windows client timed out during connection and service enumeration, before it could write the test payload. The radio test ran with Wi-Fi enabled and restored the original Bluetooth-off state.

### Routes to try

| Route | Design | What to prove first |
| --- | --- | --- |
| Kindle as a GATT peripheral | Use the stock vendor interface for a brief, connectable advertisement after a scheduled wake. A mains-powered gateway connects and writes one versioned weather snapshot, then the Kindle closes the session. | Complete service enumeration and verify one characteristic write on the Kindle. The advertisement and link have both been observed. |
| Kindle as a GATT client | A mains-powered gateway exposes the cached snapshot. The Kindle wakes, discovers the gateway, and reads it over LE. The shipped `libbsa` exports client registration, connect, and read calls that can be evaluated with its matching ABI. | Make a bounded LE scan and read one known characteristic. The inner `btui` scan command cannot validate this path. |
| Broadcast a compact summary | A gateway repeatedly advertises a compact record with the current temperature, time, age, and a few flags. A short receive window on the Kindle is enough if the stock stack exposes scanning. | Verify scan callbacks and measure how long discovery takes. A full four-page forecast is a better fit for a GATT transfer. |

Try the stock GATT peripheral path first because this firmware registered the test service and opened a BLE link to the Windows client. A separate BlueZ port would need ownership of the controller transport and its power sequencing. The community `kindlebt` library targets later models, including the PW5, and its compatibility notes exclude the PW4. [Infineon BSA client examples](https://community.infineon.com/t5/Knowledge-Base-Articles/BSA-Sample-Client-Applications-for-i-MX6/ta-p/247665) · [KindleBT supported devices](https://github.com/Sighery/kindlebt/blob/master/manual/limitations.md) · [Bluetooth LE primer](https://www.bluetooth.com/bluetooth-le-primer/)

### Verification before enabling BLE in WallDash

1. Send a small fixture from the gateway and verify its contents on the Kindle with Wi-Fi off. Run the experiment with a bounded window and automatic radio restoration so the device can recover SSH.
2. Pass a complete versioned weather snapshot to the existing renderer. Preserve its timestamps and keep the previous valid snapshot if the gateway is unavailable. Keep the clock local to the Kindle.
3. Close the BLE session and check that the Bluetooth radio powers down before `mem`. Verify timed wake and recovery with the existing kernel logs.
4. Compare charge per completed sync, the cost of a missed sync, and the battery-side suspend current against the Wi-Fi version. Use the same screen, refresh cadence, and frontlight settings. The existing PW4 suspend measurement already had Wi-Fi off. [Power test procedure](performance-benchmarks.md#battery)
