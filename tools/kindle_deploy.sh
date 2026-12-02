#!/bin/sh
# Install a checked WallDash bundle on a wall-powered PW4.
set -eu
stage=$1
root=/mnt/us/walldash
entry=/mnt/us/documents/WallDash.sh
owner=/tmp/walldash-owner
backup="$stage/previous"
previous="$root/.previous-release"
ac=/sys/class/power_supply/bd71827_ac/online
moved=
entry_moved=
verify_id=0
committed=

wait_stopped() {
    n=0
    until [ ! -d "$owner" ] && flock -n "$owner.flock" true; do
        if [ -d "$owner" ] && [ ! -e "$owner/taken" ] && flock -n "$owner.flock" true &&
            ! pgrep -f '[l]uajit app/main.lua|[s]h /mnt/us/walldash/launch.sh' >/dev/null; then
            return 0
        fi
        n=$((n+1))
        [ "$n" -lt 30 ] || return 1
        sleep 1
    done
}

stop_app() {
    if [ -d "$owner" ]; then
        printf 'quit\n' >/tmp/deskdash_cmd || return 1
        wait_stopped || return 1
        rm -f /tmp/deskdash_cmd
    fi
}

launch_app() {
    verify_id=$((verify_id+1))
    launcher_log="$stage/launcher.$verify_id.log"
    setsid sh "$entry" >"$launcher_log" 2>&1 </dev/null 8>&- &
    launcher_pid=$!
    token=$(printf '%x%x%x' "$$" "$(date +%s)" "$verify_id")
    n=0
    while [ ! -s "$owner/child" ]; do
        n=$((n+1))
        if [ "$n" -ge 20 ] || ! kill -0 "$launcher_pid" 2>/dev/null; then
            echo "Launcher $verify_id did not start."
            cat "$launcher_log"
            return 1
        fi
        sleep 1
    done
    install_child=$(cat "$owner/child") || return 1
    [ "$(readlink -f "/proc/$install_child/exe")" = "$root/runtime/luajit" ] || {
        # The launcher writes its PID immediately before exec.
        sleep 1
        [ "$(readlink -f "/proc/$install_child/exe")" = "$root/runtime/luajit" ] || return 1
    }
    printf '@%s page 1\n' "$token" >"/tmp/deskdash_cmd.$token" || return 1
    mv "/tmp/deskdash_cmd.$token" /tmp/deskdash_cmd || return 1
    n=0
    until [ "$(cat /tmp/deskdash_ack 2>/dev/null || true)" = "$token ok" ]; do
        n=$((n+1))
        if [ "$n" -ge 30 ] || [ "$(cat "$owner/child" 2>/dev/null || true)" != "$install_child" ] ||
            ! kill -0 "$install_child" 2>/dev/null; then
            echo "Launcher $verify_id did not acknowledge first paint."
            tail -12 "$root/run.log"
            return 1
        fi
        sleep 1
    done
}

finish() {
    rc=$?
    trap - EXIT
    if [ -n "$committed" ]; then
        printf 'ok\n' >"$stage/result"
        exit 0
    fi
    set +e
    if [ -n "$moved" ] || [ -n "$entry_moved" ]; then
        echo "Startup verification failed. Rolling back."
        if ! stop_app; then
            launcher=$(cat "$owner/pid" 2>/dev/null)
            if [ -n "$launcher" ] &&
                tr '\000' '\n' <"/proc/$launcher/cmdline" | grep -Fxq "$root/launch.sh"; then
                kill -TERM "$launcher"
            fi
            wait_stopped
        fi
        if ! wait_stopped; then
            echo "The launcher still owns the display. Backup is in $backup."
            printf 'recovery-needed\n' >"$stage/result"
            exit 1
        fi
        for name in $moved; do
            if [ -e "$root/$name" ]; then mv "$root/$name" "$stage/walldash/$name"; fi
            if [ -e "$backup/$name" ]; then mv "$backup/$name" "$root/$name"; fi
        done
        if [ -n "$entry_moved" ]; then
            if [ -e "$entry" ]; then mv "$entry" "$stage/documents/WallDash.sh"; fi
            if [ -f "$backup/WallDash.sh" ]; then mv "$backup/WallDash.sh" "$entry"; fi
        fi
        if [ -f "$entry" ] && launch_app; then
            echo "ROLLBACK_VERIFIED"
            printf 'rolled-back\n' >"$stage/result"
            exit 1
        elif [ -e "$backup/had-release" ]; then
            echo "The previous release did not verify. Backup is in $backup."
            printf 'recovery-needed\n' >"$stage/result"
            exit 1
        fi
    fi
    printf 'failed\n' >"$stage/result"
    exit "$rc"
}

trap finish EXIT
[ "$(cat "$ac")" = 1 ]
exec 8>>/tmp/walldash-deploy.flock
flock -n 8
mkdir -p "$root" "$(dirname "$entry")" "$backup" "$stage/render"
if [ -e "$previous" ]; then [ -f "$previous/had-release" ]; fi
tar xzf "$stage/bundle.tar.gz" -C "$stage"
(cd "$stage" && sha256sum -c walldash/SHA256SUMS >/dev/null)
(
    cd "$stage/walldash/runtime"
    LD_LIBRARY_PATH= WALLDASH_OFFSCREEN=1 ./luajit app/main.lua --check "$stage/render.lua" "$stage/render"
)
if [ -f "$stage/expected-frames.sha256" ]; then
    diff -u "$stage/expected-frames.sha256" "$stage/render/frames.sha256"
fi

[ "$(cat "$ac")" = 1 ]
stop_app
stock_saver=$(lipc-get-prop com.lab126.powerd preventScreenSaver)
stock_wifi=$(lipc-get-prop com.lab126.cmd wirelessEnable)
stock_statusbar=$(status statusbar | awk '{print $2}')
if [ -d "$root/runtime" ]; then : >"$backup/had-release"; fi
for name in runtime launch.sh LICENSE THIRD_PARTY SHA256SUMS; do
    if [ -e "$root/$name" ]; then mv "$root/$name" "$backup/$name"; fi
    moved="$moved $name"
    mv "$stage/walldash/$name" "$root/$name"
done
if [ -f "$entry" ]; then mv "$entry" "$backup/WallDash.sh"; fi
entry_moved=1
mv "$stage/documents/WallDash.sh" "$entry"
launch_app
if [ -f "$stage/recovery.sh" ]; then
    . "$stage/recovery.sh"
    verify_recovery
fi
if [ -d "$previous" ]; then mv "$previous" "$stage/older-release"; fi
if [ -f "$backup/had-release" ]; then mv "$backup" "$previous"; fi
echo DEPLOYMENT_VERIFIED
committed=1
