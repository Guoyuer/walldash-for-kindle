# Standalone WallDash for PW4

This build starts from a Kindle book-library scriptlet. The runtime includes the four WallDash pages and PW4 sleep support. Its package contains a pinned set of LuaJIT, framebuffer, text, font, and JSON components. The launch path has no dependency on an installed KOReader.

## Build and try

```sh
python tools/package_standalone.py koreader-kindlehf-v2026.07.1.zip walldash-pw4.tar.gz
```

The input is the official [KOReader kindlehf release archive](https://github.com/koreader/koreader/releases/tag/v2026.07.1). The builder verifies its SHA-256 and extracts a fixed component list.

On a jailbroken PW4, exit KOReader and unpack the tarball at the root of the Kindle drive. Eject USB storage before opening **WallDash** from the library. To import the plugin's display and battery settings on the first installation, run `sh /mnt/us/walldash/launch.sh --import /mnt/us/koreader/settings.reader.lua` over SSH before opening it. The gear menu also includes the battery-mode switch.

Long-press to return to the Kindle library. A separate recovery process waits on a pipe without polling. It restores the foreground services and hardware settings when the launcher exits. The kernel releases the launch lock after a crash. The next launch can reclaim leftover startup files. The Kindle library entry starts the standalone runtime.

WallDash keeps the previous settings if saving fails. The activity log and power CSV rotate at 256 KiB each, and the metrics CSV rotates at 2 MiB. Each keeps one previous file. Power and metrics writes pause below 16 MiB of free space on the Kindle drive.

## Release checks

Confirm a library launch, portrait and landscape touch, wake on battery and on the power button, charge transitions, and display ownership across several clock and weather refreshes. Compare battery runs under the same settings after power-management changes. The device kernel retains suspend diagnostics across reboot.
