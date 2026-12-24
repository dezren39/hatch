#!/bin/bash
# No systemd or network access. Exercise the warm hook in an isolated root.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" LOG="$tmp/log" active=yes state=enabled
src=$tmp/hatch-personal/scripts/fleet-units
dst=$tmp/system
mkdir -p "$src" "$dst/timers.target.wants"
sed -n '/^refresh_fetch_units() (/,/^refresh_fetch_units 2>/p' init-ensure.sh |
  sed "s|/etc/systemd/system|$dst|g;s|/home/hatch/hatch-personal|$tmp/hatch-personal|g" > "$tmp/hook"
cat > "$tmp/systemctl" <<'MOCK'
#!/bin/bash
case "$1" in
  is-active) test "$active" = yes ;;
  is-enabled) echo "$state" ;;
  show) echo no ;;
  *) echo "$*" >>"$LOG" ;;
esac
MOCK
chmod +x "$tmp/systemctl"
touch "$LOG" "$src/check-fetch-d1.sh"
svc=fleet-fetch.service
timer=fleet-fetch.timer
printf 'ExecStartPre=/bin/bash %s/check-fetch-d1.sh\nEnvironment=PATH=/bin:/home/hatch/tools\n' "$src" > "$src/$svc"
echo timer > "$src/$timer"
ln -s "$dst/$timer" "$dst/timers.target.wants/$timer"
active=no bash "$tmp/hook"
test ! -e "$dst/$timer"
bash "$tmp/hook"
cmp "$src/$svc" "$dst/$svc"
cmp "$src/$timer" "$dst/$timer"
bash "$tmp/hook"
echo custom > "$dst/$svc"
bash "$tmp/hook"
grep -qx custom "$dst/$svc"
rm "$dst/$svc"
state=disabled bash "$tmp/hook"
state=masked bash "$tmp/hook"
test ! -e "$dst/$svc"
test "$(cat "$LOG")" = daemon-reload
