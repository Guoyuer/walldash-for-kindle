#!/bin/sh
# Build, verify and install the standalone WallDash release.
set -eu
cd "$(dirname "$0")/.."
components=${1:-ref/koreader-kindlehf-v2026.07.1.zip}
host=${KINDLE_SSH:-kindle}
python=python
if ! "$python" -c 'import sys; assert sys.version_info >= (3, 11)' >/dev/null 2>&1; then python=python3; fi

sh tools/check.sh
mkdir -p tools/inbox
bundle=tools/inbox/walldash-pw4.tar.gz
"$python" tools/package_standalone.py "$components" "$bundle"
stage=$(ssh -o BatchMode=yes -o ConnectTimeout=5 "$host" \
    'test "$(cat /sys/class/power_supply/bd71827_ac/online)" = 1 && mktemp -d /mnt/us/.walldash-deploy.XXXXXX') || {
    echo "Connect the Kindle to a wall charger and check SSH." >&2
    exit 1
}
case "$stage" in
    /mnt/us/.walldash-deploy.[a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9][a-zA-Z0-9]) ;;
    *) echo "Unexpected device staging path: $stage" >&2; exit 1 ;;
esac
scp -q -o BatchMode=yes "$bundle" "$host:$stage/bundle.tar.gz"
scp -q -o BatchMode=yes tools/kindle_deploy.sh tests/render.lua tests/recovery.sh "$host:$stage/"
if [ -f tests/expected-frames.sha256 ]; then
    scp -q -o BatchMode=yes tests/expected-frames.sha256 "$host:$stage/"
fi
ssh -o BatchMode=yes "$host" \
    "setsid sh '$stage/kindle_deploy.sh' '$stage' >'$stage/install.log' 2>&1 </dev/null &"
n=0
while :; do
    result=$(ssh -o BatchMode=yes -o ConnectTimeout=4 "$host" "cat '$stage/result' 2>/dev/null" || true)
    [ -z "$result" ] || break
    n=$((n+1))
    if [ "$n" -ge 50 ]; then
        echo "No terminal result. Inspect $stage/install.log on the Kindle." >&2
        exit 1
    fi
    sleep 2
done
ssh -o BatchMode=yes "$host" "cat '$stage/install.log'"
scp -q -o BatchMode=yes "$host:$stage/install.log" tools/inbox/walldash-deploy.log
if [ "$result" = ok ]; then
    scp -q -o BatchMode=yes "$host:$stage/render/frames.sha256" tools/inbox/walldash-frames.sha256
fi
case "$result" in
ok|rolled-back|failed)
    ssh -o BatchMode=yes "$host" "rm -r -- '$stage'"
    ;;
esac
[ "$result" = ok ]
