#!/bin/sh
# Check the standalone runtime and its scripts, then run offline tests.
# Usage: sh tools/check.sh      (deploy_dash.sh runs it first and stops if it fails)
cd "$(dirname "$0")/.." || exit 1
LJ=$(command -v luajit)
if [ -z "$LJ" ] && [ -n "$LOCALAPPDATA" ] && [ -x "$LOCALAPPDATA/Programs/LuaJIT/bin/luajit.exe" ]; then
  LJ="$LOCALAPPDATA/Programs/LuaJIT/bin/luajit.exe"
fi
[ -n "$LJ" ] || { echo "LuaJIT 2.1 not found. See CONTRIBUTING.md."; exit 1; }

# Lua builtins and the settings hook required by the bundled widgets.
OK="arg assert error getmetatable ipairs io loadfile math next os package pairs pcall print rawget rawset require select setfenv setmetatable
string table tonumber tostring type unpack xpcall G_reader_settings"
fail=0
for f in standalone/*.lua; do
  out=$("$LJ" -bl "$f" 2>&1) || { echo "SYNTAX ERROR: $out"; fail=1; continue; }
  printf '%s\n' "$out" | awk -F '"' -v allowed="$OK" -v file="$f" '
    BEGIN {
      count = split(allowed, names, /[[:space:]]+/)
      for (i = 1; i <= count; i++) known[names[i]] = 1
    }
    $2 && $1 ~ /^[[:digit:]]+[[:space:]]+G(GET|SET)[[:space:]]/ && !known[$2] && !seen[$2]++ {
      printf "%s: unknown global %s (missing local?)\n", file, $2
      failed = 1
    }
    END { exit failed }
  ' || fail=1
done
for script in standalone/*.sh tools/*.sh kdev/*.sh documents/*.sh tests/*.sh; do
  [ -f "$script" ] || continue
  sh -n "$script" || fail=1
done
"$LJ" -bl tests/render.lua >/dev/null || fail=1
"$LJ" tests/run.lua || fail=1
exit $fail
