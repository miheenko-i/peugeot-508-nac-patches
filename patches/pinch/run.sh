#!/bin/sh
# Packaging checks only. Run from a new, private directory on the target NAC.
set -eu
cd "$(dirname "$0")"
dir=$(pwd -P)
die(){ echo "STOP $*" >&2; exit 1; }
absent(){ [ ! -e "$1" ] && [ ! -L "$1" ]; }
ok(){ [ -f "$1" ] && [ ! -L "$1" ] && h=$(sha256sum "$1") && [ "${h%% *}" = "$2" ]; }
ro(){ grep -q '^ubi0_51 / ubifs ro,' /proc/mounts; }
seal(){
    sync
    ro || mount -t ubifs -o remount,ro,relatime ubi0_51 / || { sleep 1; sync; mount -t ubifs -o remount,ro,relatime ubi0_51 / || :; }
    ro || die 'ROOT_NOT_READ_ONLY'
}
verify(){
    (cd / && sha256sum -c "$dir/$1") || die "$1"
}
op=${1:-check}
[ "$#" -le 1 ] || die 'check | install | undo'
case "$op" in check|install|undo) ;; *) die 'check | install | undo';; esac
[ "$(id -u)" = 0 ] && [ "$(uname -m)" = armv7l ] || die 'NAC ARM / root'
grep -Fxq 'BUILD_ID="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"' /etc/os-release &&
grep -q WAVE_W4_NAC /etc/os-release || die 'firmware'
case "$(cat /sys/class/graphics/fb0/mode)" in U:1920x720p-*) ;; *) die 'physical display';; esac
ro && grep -q '^tmpfs /tmp tmpfs rw,' /proc/mounts || die 'mounts'
sha256sum -c SHA256SUMS >/dev/null || die 'package checksum'
lock=/tmp/p508-package.lock
absent "$lock" || die 'busy'
begin(){
    [ "$op" != check ] || die 'read only'
    case "$dir" in /tmp/*) ;; *) die 'unpack under /tmp';; esac
    [ ! -e /run/prohibit_service_start ] && [ ! -d /sys/class/net/usb1 ] || die 'busy'
    if [ -s /run/framerate-reduction.txt ] && grep -Eq '^(rvc|avr-hd|aap-hd)$' /run/framerate-reduction.txt; then die 'close active view'; fi
    bus=com.contiautomotive.cedc
    devs=$(/usr/bin/dbus-send --system --print-reply --reply-timeout=1800 --dest="$bus" /com/contiautomotive/cedc "$bus.ServiceControl.getCEDeviceList") || die 'USB state'
    echo "$devs" | grep -Eq '^[[:space:]]*int32 [01][[:space:]]*$' &&
    [ "$(echo "$devs" | grep -c string)" = 0 ] &&
    echo "$devs" | grep -Eq '^[[:space:]]*uint16 0[[:space:]]*$' || die 'disconnect phone or adapter'
    df -k / | awk 'END {exit !($4+0>12288)}' || die 'space'
    mkdir "$lock" || die 'busy'
    trap 'rmdir "$lock"' EXIT
    trap 'exit 1' HUP INT TERM
}

file=/usr/bin/conn_DigitalIPodOut
ext=zoom508
base=69d412d314ab87daff427d3762b5f2eee8dd79769ed720070b70b877e6a65b85
after=876602814dac43fd24d1314fca6cbc00f429fc0b56c91144c738d775b1da86f9
if [ "$op" != undo ]; then
    verify required.sha256
fi

apply_delta(){
    dd if=gesture.delta of="$next" bs=1 skip=0 seek=32 count=4 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=4 seek=48 count=2 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=6 seek=164 count=8 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=14 seek=200 count=4 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=18 seek=154780 count=8 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=26 seek=573392 count=12 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=38 seek=573424 count=20 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=58 seek=608348 count=1948 conv=notrunc 2>/dev/null
    dd if="$file" of="$next" bs=1 skip=689952 seek=690264 count=310 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=2006 seek=690574 count=38 conv=notrunc 2>/dev/null
    dd if="$file" of="$next" bs=1 skip=690264 seek=690612 count=1320 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=2044 seek=691908 count=8 conv=notrunc 2>/dev/null
    dd if=gesture.delta of="$next" bs=1 skip=2052 seek=691932 count=120 conv=notrunc 2>/dev/null
}

# NAC has no stat. Require one regular root-owned file and retain all mode bits.
file_attrs(){
    meta=$(LC_ALL=C ls -ldn "$1") || return 1
    printf '%s\n' "$meta" | awk 'END {
        if (NR != 1 || $1 !~ /^-[r-][w-][xsS-][r-][w-][xsS-][r-][w-][xtT-]$/ ||
            $3 != "0" || $4 !~ /^[0-9]+$/) exit 1
        print $1, $3, $4
    }'
}

# Only the previously verified input file is replaced. Keep its original inode.
save=$file.$ext-before
next=$file.$ext-next
absent "$next" || die 'staging file exists'
[ "$(readlink -f "$file")" = "$file" ] || die 'unexpected target'
original_attrs=$(file_attrs "$file") || die 'unexpected target owner or mode'
if awk -v f="$file" '$2!="/" && ($2==f || index(f,$2 "/")==1){hit=1} END{exit !hit}' /proc/mounts; then die 'overlay'; fi
absent "$save" || ok "$save" "$base" || die 'backup mismatch'
if ok "$file" "$after"; then
    echo "INSTALLED $file"
    if absent "$save"; then echo 'NO_LOCAL_BACKUP'; fi
    [ "$op" = undo ] || exit 0
    ok "$save" "$base" || die 'no local backup'
    old=$after
    new=$base
else
    ok "$file" "$base" || die 'unknown target'
    echo "READY $file"
    [ "$op" = install ] || exit 0
    old=$base
    new=$after
fi
umask 077
begin
cleanup(){
    result=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [ -f "$next" ] && [ ! -L "$next" ]; then rm -f "$next" || result=1; fi
    rmdir "$lock" || result=1
    seal
    exit "$result"
}
trap cleanup EXIT
ok "$file" "$old" && absent "$next" || die 'target changed'
mount -t ubifs -o remount,rw,relatime ubi0_51 /
grep -q '^ubi0_51 / ubifs rw,' /proc/mounts || die 'mount'
if [ "$op" = install ]; then
    if absent "$save"; then ln "$file" "$save"; fi
    ok "$save" "$base" || die 'backup'
    cp -p "$file" "$next"
    apply_delta
else
    ok "$save" "$base" || die 'backup'
    cp -p "$save" "$next"
fi
ok "$next" "$new" && ok "$save" "$base" && ok "$file" "$old" || die 'pre-commit checksum'
current_attrs=$(file_attrs "$file") || die 'target attributes'
next_attrs=$(file_attrs "$next") || die 'staging attributes'
[ "$current_attrs" = "$original_attrs" ] && [ "$next_attrs" = "$original_attrs" ] || die 'attributes'
sync
mv -f "$next" "$file"
sync
ok "$file" "$new" && ok "$save" "$base" || die 'post-commit checksum'
seal
echo "OK $op $new"
echo 'Restart the NAC manually while parked.'
