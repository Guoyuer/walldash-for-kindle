# WallDash for Kindle

[简体中文](README.md)

Give an old Kindle Paperwhite 4 a place on the wall as a glanceable e-ink clock and weather display. WallDash runs directly from the library on a jailbroken Kindle. Swipe through current conditions, a 24-hour temperature and precipitation chart, a seven-day forecast, and details such as wind, UV, air quality, and moon phase.

<img src="docs/dashboard.png" width="320" alt="WallDash showing the time, current temperature, and an upcoming rain notice">

## Compatibility

WallDash supports the **Kindle Paperwhite 4 (10th generation, 2018)**. The tested firmware version is **5.18.1**.

## Install

1. Download the [pinned component archive](https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kindlehf-v2026.07.1.zip) and build the standalone bundle with the command below.
2. On a jailbroken PW4 with library scriptlet support, unpack the archive to the root of the Kindle drive. Confirm that `walldash/launch.sh` and `documents/WallDash.sh` are present.
3. Safely eject the Kindle, connect it to Wi-Fi, and open **WallDash** from the Kindle library.

```sh
python tools/package_standalone.py koreader-kindlehf-v2026.07.1.zip walldash-pw4.tar.gz
```

See the [standalone notes](standalone/README.md) for updating and importing settings.

## Use

- Swipe left or right to change pages, tap to refresh the weather, or long-press to return to the Kindle library. Forecast pages return to the clock after about two minutes of inactivity.
- The gear on pages 2–4 controls language, clock format, units, and orientation.
- Battery mode is on by default. On battery, the idle clock page wakes and updates once a minute, or every 10 minutes from 2 to 5 a.m. local time. Press the power button for roughly a minute of interaction. Scheduled weather updates usually run hourly on battery and every 15 minutes on external power. They pause from 2 to 5 a.m. on either power source.
- Use the gear on pages 2–4 to switch battery mode.

## Weather data and privacy

By default, [ip-api](https://ip-api.com/docs/api:json) infers an approximate location from your public IP over HTTP. WallDash processes and displays forecast, nowcast, and air-quality data from [Open-Meteo](https://open-meteo.com/). US station observations and alerts come from the [National Weather Service](https://www.weather.gov/documentation/services-web-api). Requests to the weather providers include latitude and longitude.

You can [set a fixed location](docs/weather-accuracy.md#fixed-location) to skip the IP lookup.

Open-Meteo data is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). WallDash uses its free hosted endpoint, which is available for non-commercial use under the [Open-Meteo terms](https://open-meteo.com/en/terms).

See [CONTRIBUTING.md](CONTRIBUTING.md) for offline checks, device tests, and deployment. The project source is licensed under [GNU AGPL v3](LICENSE).
