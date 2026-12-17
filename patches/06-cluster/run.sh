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

unset NACU_ROOT NACU_TMP
m=06_AA_Proxy_Cluster_Map
tree=/opt/nac-unchained
feat=$tree/features
six=$feat/06-aa-cluster-map
units=/etc/systemd/system
link=$units/basic.target.wants/nac-unchained.service
sha256sum -c upstream.sha256 >/dev/null || die 'NAC Unchained v1.1'
[ "$(find "$m" _framework -type f | wc -l | tr -d ' ')" = 31 ] &&
[ -z "$(find "$m" _framework -type l -print)" ] || die 'unexpected files'
verify required.sha256
for n in "$tree" "$feat" "$six" "$units" "$units/basic.target.wants"; do
    absent "$n" || { [ -d "$n" ] && [ "$(readlink -f "$n")" = "$n" ]; } || die "$n"
done
if absent "$six"; then
    for n in "$feat"/04-* "$feat"/06-* "$feat"/508-personal-map "$units"/nacu06-* "$units"/multi-user.target.wants/nacu06-*; do
        absent "$n" || die "$n"
    done
    for n in "$tree/boot-apply.sh" "$tree/preload-sync.sh" "$units/nac-unchained.service"; do
        if ! absent "$n"; then
            h0=$(sha256sum "_framework/${n##*/}")
            ok "$n" "${h0%% *}" || die 'different framework'
        fi
    done
    absent "$link" || [ "$(readlink "$link")" = ../nac-unchained.service ] || die 'framework link'
    [ -f /usr/bin/conn_AndroidAutoProjection.out ] || die 'Android Auto missing'
    # Match the system locations supported by the upstream installer.
    for bin in /usr/bin/openssl /bin/openssl /usr/sbin/openssl /sbin/openssl; do
        if [ -f "$bin" ] && [ -x "$bin" ]; then break; fi
    done
    [ -f "$bin" ] && [ -x "$bin" ] || die 'OpenSSL missing'
    echo 'READY 06 / verify CIROCCO manually'
    [ "$op" = install ] || exit 0
else
    verify installed.sha256
    [ ! -L "$six/feature-apply.sh" ] || die 'unexpected feature path'
    if [ "$op" != undo ]; then
        absent "$six/DISABLED" || die '06 disabled'
        echo 'INSTALLED 06'
        exit 0
    fi
    absent "$feat/508-personal-map" || die 'undo mini-map first'
fi
begin
trap 'rc=$?; trap - EXIT; trap "" HUP INT TERM; rmdir "$lock" || rc=1; seal; exit "$rc"' EXIT
if [ "$op" = install ]; then
    absent "$six" || die 'state changed'
    sh "$m/install.sh" base=cirocco --no-reboot
    verify installed.sha256
else
    sh "$m/uninstall.sh" --no-reboot
    absent "$six" || die 'check 06 removal'
fi
seal
echo "OK $op 06"
echo 'Restart the NAC manually while parked.'
