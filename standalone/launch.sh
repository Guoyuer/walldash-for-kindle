#!/bin/sh
# Standalone WallDash launcher for the Kindle Paperwhite 4.
set -eu
if [ "$#" -ne 0 ]; then
    echo 'Usage: sh launch.sh' >&2
    exit 1
fi
export LD_LIBRARY_PATH=
ROOT=$(CDPATH= cd "$(dirname "$0")" && pwd)
cd "$ROOT/runtime"
mkdir -p "$ROOT/cache" || true
LOCK=/tmp/walldash-owner
LOG="$ROOT/run.log"
guardian=
restore() {
    trap - EXIT INT TERM HUP
    if [ -f "$LOCK/child" ]; then
        child=$(cat "$LOCK/child")
        if [ -n "$child" ] && [ "$(readlink "/proc/$child/cwd")" = "$ROOT/runtime" ]; then
            kill -KILL "$child" 2>/dev/null || true
        fi
    fi
    printf unlock >/proc/touch || true
    timeout 4 lipc-set-prop -i com.lab126.powerd preventScreenSaver "$screensaver" || true
    if [ -n "$wifi" ]; then timeout 4 lipc-set-prop -i com.lab126.cmd wirelessEnable "$wifi" || true; fi
    if [ -n "$brightness" ]; then printf '%s' "$brightness" > /sys/class/backlight/bl/brightness || true; fi
    if [ -n "$pm_trace" ]; then printf '%s' "$pm_trace" > /sys/power/pm_print_times || true; fi
    # Leave a pending alarm available to the owner that set it.
    if [ -n "$rtc0_wakeup" ] && rtc0_alarm=$(cat /sys/class/rtc/rtc0/wakealarm 2>/dev/null) && [ -z "$rtc0_alarm" ]; then
        printf '%s\n' "$rtc0_wakeup" > /sys/class/rtc/rtc0/device/power/wakeup || true
    fi
    if [ -f "$LOCK/frame" ]; then cat "$LOCK/frame" > /dev/fb0 || true; fi
    kill -CONT "$wm" 2>/dev/null || true
    if [ -n "$volumd" ]; then kill -CONT "$volumd" 2>/dev/null || true; fi
    if [ -n "$statusbar" ]; then timeout 4 start statusbar || true; fi
    timeout 4 lipc-set-prop com.lab126.pillow disableEnablePillow enable || true
    timeout 4 lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home || true
}

release() {
    rm -f "$LOCK/frame" "$LOCK/pid" "$LOCK/child" "$LOCK/lease" "$LOCK/output" "$LOCK/taken"
    rmdir "$LOCK" || true
}

close_launcher() {
    if [ -n "$guardian" ]; then
        exec 9>&-
        wait "$guardian" || true
    fi
    if [ -f "$LOCK/taken" ]; then restore; fi
    [ ! -d "$LOCK" ] || release
}
case "$(cut -c4-6 /proc/usid)" in
    0PP|0T[1-7]|0T[J-N]|102|103|16[Q-V]) ;;
    *) echo 'WallDash: this launcher supports the Paperwhite 4' >&2; exit 1 ;;
esac
# Refuse to compete with the reader for the framebuffer or power devices.
if pgrep -f '[l]uajit ./reader.lua' >/dev/null; then
    echo 'WallDash: exit KOReader before opening the standalone app' >&2
    exit 1
fi
# The kernel releases this lock when the launcher and guardian are gone.
# Leave the file in place so simultaneous launches always lock the same inode.
exec 8>>"$LOCK.flock"
flock -n 8 || exit 1
if [ -d "$LOCK" ]; then
    # An older launcher used only the directory lock.
    old=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [ -n "$old" ] && tr '\000' '\n' 2>/dev/null <"/proc/$old/cmdline" | grep -Fxq "$ROOT/launch.sh"; then
        exit 1
    fi
    release
fi
mkdir "$LOCK"
trap close_launcher EXIT
trap 'exit 143' INT TERM HUP
printf '%s\n' "$$" > "$LOCK/pid"
if [ -s "$LOG" ]; then mv -f "$LOG" "$LOG.1" || true; fi
mkfifo "$LOCK/output"
exec 6<>"$LOCK/output"
(
    exec 5<"$LOCK/output"
    exec 6>&- 8>&-
    exec ./luajit app/runlog.lua "$LOG" <&5
) &
trap '' PIPE
exec >"$LOCK/output" 2>&1
exec 6>&-
wifi=$(timeout 4 lipc-get-prop com.lab126.cmd wirelessEnable)
screensaver=$(timeout 4 lipc-get-prop com.lab126.powerd preventScreenSaver)
brightness=$(cat /sys/class/backlight/bl/brightness)
pm_trace=$(cat /sys/power/pm_print_times 2>/dev/null || true)
rtc0_wakeup=$(cat /sys/class/rtc/rtc0/device/power/wakeup 2>/dev/null || true)
if ! cat /dev/fb0 > "$LOCK/frame"; then rm -f "$LOCK/frame"; fi
statusbar=
if status statusbar | grep -q 'start/running'; then statusbar=1; fi
wm=$(pgrep -o -x awesome)
volumd=$(pgrep -o -x volumd || true)

# Open both ends first so the guardian can always finish opening its read end,
# even if the parent dies before it runs. App processes inherit neither lock.
mkfifo "$LOCK/lease"
exec 9<>"$LOCK/lease"
(
    trap '' HUP
    exec 7<"$LOCK/lease"
    exec 9>&-
    IFS= read -r unused <&7 || true
    if [ -f "$LOCK/taken" ]; then restore; fi
    release
) &
guardian=$!

: >"$LOCK/taken"
timeout -s KILL 4 lipc-set-prop com.lab126.pillow disableEnablePillow disable
if [ -n "$statusbar" ]; then timeout -s KILL 4 stop statusbar; fi
kill -STOP "$wm"
if [ -n "$volumd" ]; then kill -STOP "$volumd"; fi
if [ -f /mnt/us/kdev/sshd.sh ]; then sh /mnt/us/kdev/sshd.sh 8>&- 9>&- || true; fi
sh -ec 'printf "%s\n" "$$" > "$1/child"; exec ./luajit app/main.lua' sh "$LOCK" 8>&- 9>&- &
child=$!
if wait "$child"; then status=0; else status=$?; fi
if [ "$status" != 0 ]; then printf 'WallDash: app exited with status %s\n' "$status"; fi
exit "$status"
