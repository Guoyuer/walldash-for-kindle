#!/bin/sh
# Sourced by the device installer when running release recovery checks.
verify_recovery() {
    for target in child pid; do
        process=$(cat "$owner/$target") || return 1
        case "$target" in
            child) [ "$(readlink -f "/proc/$process/exe")" = "$root/runtime/luajit" ] || return 1 ;;
            pid) tr '\000' '\n' <"/proc/$process/cmdline" | grep -Fxq "$root/launch.sh" || return 1 ;;
        esac
        kill -KILL "$process" || return 1
        wait_stopped || return 1
        wm=$(pgrep -o -x awesome) || return 1
        awk '/^State:/ { if ($2=="T" || $2=="t") exit 1 }' "/proc/$wm/status" || return 1
        [ "$(lipc-get-prop com.lab126.powerd preventScreenSaver)" = "$stock_saver" ] || return 1
        [ "$(lipc-get-prop com.lab126.cmd wirelessEnable)" = "$stock_wifi" ] || return 1
        [ "$(status statusbar | awk '{print $2}')" = "$stock_statusbar" ] || return 1
        if pgrep -f '[l]uajit app/main.lua' >/dev/null; then return 1; fi
        echo "Recovered from SIGKILL of $target"
        launch_app || return 1
    done
}
