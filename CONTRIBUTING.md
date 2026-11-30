# Contributing to WallDash

Report the Kindle model, firmware and WallDash build, power source, language, orientation, and steps to reproduce. For display bugs, include the affected page and a screenshot. Review logs and screenshots for personal information before attaching them.

## Offline checks

Use LuaJIT 2.1 and a POSIX shell. On Ubuntu, install LuaJIT with `sudo apt-get install luajit`. On Windows, use Git for Windows and `winget install DEVCOM.LuaJIT` or use WSL.

```sh
sh tools/check.sh
```

The script compiles the standalone Lua modules, checks shell syntax, and runs offline tests. GitHub Actions also verifies that the pinned input archive produces identical bundles and that every file matches the bundle manifest.

## UI and hardware testing

The standalone deploy helper renders four pages and the settings panel in both orientations and languages and checks the offline clock. It drives the real Kindle bundle with a fixed clock and sample forecast. The 21 framebuffer hashes in `tests/expected-frames.sha256` come from the verified layout on a PW4. For an intentional visual change, review the new render and then update the baseline.

Use a Paperwhite 4 to verify real input, e-ink waits, charging transitions, suspend and wake. The release checks also kill the UI and launcher separately to confirm stock services recover before another launch.

## Optional Kindle development tools

For SSH deployment, install [Jobman](https://github.com/KindleTweaks/jobman) via KPM. On the computer, generate an Ed25519 key (or use an existing key pair):

```sh
ssh-keygen -t ed25519 -f ~/.ssh/kindle_ed25519
```

Via USB, copy `kdev/sshd.sh` to `kdev/sshd.sh` on the Kindle drive and your **public** key to `kdev/authorized_keys`. The key stays local to your setup. Copy `documents/SSH_Start.sh` to the Kindle's `documents/` folder, eject the drive, and run **SSH - Start** from the library. WallDash also runs the helper at startup if it is installed. The helper starts root SSH with public-key authentication and permits port 22 on the Wi-Fi interface from `192.168.0.0/16`. Adjust both subnet rules in your local copy of the helper if your network uses a different range.

In the computer's `~/.ssh/config`, replace `<kindle-wifi-ip>` with the device's Wi-Fi IP:

```sshconfig
Host kindle
    HostName <kindle-wifi-ip>
    User root
    IdentityFile ~/.ssh/kindle_ed25519
    IdentitiesOnly yes
```

Connect the Kindle to a wall charger while developing. Battery mode makes SSH intermittently unavailable, and USB mass storage unmounts the files the server needs. Use Python 3 and install Pillow for screenshots and the deploy helper.

```sh
python -m pip install Pillow
ssh kindle
python tools/kctl.py shot
python tools/kctl.py dash next
sh tools/deploy_dash.sh --shots
```

The deploy helper uses the pinned component ZIP from `ref/` by default. Pass another path to that archive as the first argument. It checks the bundle before installation, verifies the normal library entry draws and acknowledges a repaint, and restores the previous release if startup or recovery checks fail. Send dashboard commands one at a time.

See [power and latency testing](docs/performance-benchmarks.md) for hardware benchmarks and [weather sources](docs/weather-accuracy.md) for provider selection and fallbacks.
