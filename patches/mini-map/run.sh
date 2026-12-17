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

features=/opt/nac-unchained/features
target=$features/508-personal-map
base=$features/06-aa-cluster-map
[ "$(readlink -f "$features")" = "$features" ] && [ -d "$features" ] || die 'install 06 first'
[ "$(readlink -f "$base")" = "$base" ] && [ -d "$base" ] || die '06 directory'
if [ "$op" != undo ]; then
    absent "$base/DISABLED" || die '06 disabled'
    verify required.sha256
    systemctl is-active nacu06-clustermap.service >/dev/null || die 'start 06 first'
fi
verify_pair(){ (cd "$1" && sha256sum -c "$dir/package/SHA256SUMS") || die 'map508 files'; }
if absent "$target"; then
    echo 'READY mini-map'
    [ "$op" = install ] || exit 0
    pidof map508 >/dev/null 2>&1 && die 'already running'
    begin
    stage=$(mktemp -d /opt/nac-unchained/.map508.XXXXXX)
    cp package/map508 package/feature-apply.sh "$stage/"
    verify_pair "$stage"
    chown 0:0 "$stage" "$stage/map508" "$stage/feature-apply.sh"
    chmod 755 "$stage" "$stage/map508" "$stage/feature-apply.sh"
    absent "$target" || die 'destination changed'
    mv "$stage" "$target"
    sync
    verify_pair "$target"
    sh "$target/feature-apply.sh"
    sleep 2
    pidof map508 >/dev/null 2>&1 || die 'installed but not running, inspect /tmp/map508.status'
    echo 'OK mini-map'
else
    [ -d "$target" ] && [ ! -L "$target" ] && [ ! -L "$target/map508" ] && [ ! -L "$target/feature-apply.sh" ] || die 'unexpected path'
    verify_pair "$target"
    if [ "$op" != undo ]; then
        absent "$target/DISABLED" || die 'disabled'
        pidof map508 >/dev/null 2>&1 || die 'installed but inactive'
        echo 'INSTALLED mini-map'
        exit 0
    fi
    begin
    if absent "$target/DISABLED"; then
        ( set -C; : > "$target/DISABLED" )
    else
        [ -f "$target/DISABLED" ] && [ ! -L "$target/DISABLED" ] && [ ! -s "$target/DISABLED" ] || die 'unexpected marker'
    fi
    sync
    for t in 1 2 3 4 5; do
        pidof map508 >/dev/null 2>&1 || break
        sleep 1
    done
    if pidof map508 >/dev/null 2>&1; then die 'map508 still running'; fi
    archive=$(mktemp -d /opt/nac-unchained/.map508-off.XXXXXX)
    mv "$target" "$archive/508-personal-map"
    sync
    verify_pair "$archive/508-personal-map"
    echo "OK undo $archive"
fi
