#!/bin/sh
# Peugeot 508 personal map. Independent extension of NAC Unchained v1.1.
# Any mismatch or a DISABLED marker leaves the installed display stack alone.
set -eu
d=/opt/nac-unchained/features/508-personal-map
base=/opt/nac-unchained/features/06-aa-cluster-map
[ ! -e "$d/DISABLED" ] && [ ! -e "$base/DISABLED" ] || exit 0
[ ! -e /run/prohibit_service_start ] || exit 0
# BEGIN NAC firmware check (tools/start.py). Treat os-release only as data.
check_firmware(){
    if [ ! -f /etc/os-release ] || [ ! -r /etc/os-release ] || [ ! -s /etc/os-release ]; then
        echo 'STOP FW_READ · /etc/os-release пуст или недоступен.' >&2
        return 1
    fi
    status=$(LC_ALL=C awk '
    BEGIN { id="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"; sq=sprintf("%c",39) }
    {
        sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "")
        if ($0 == "" || /^#/) next
        lines++
        if (/^BUILD_ID([ \t=]|$)/) {
            ids++
            if (!sub(/^BUILD_ID[ \t]*=[ \t]*/, "")) next
            if ($0 == id || $0 == "\"" id "\"" || $0 == sq id sq) exact=1
            next
        }
        sub(/[ \t]+#.*/, "")
        if (/(^|[^A-Za-z0-9_])WAVE_W4_NAC([^A-Za-z0-9_]|$)/ &&
            (/^(NAME|PRETTY_NAME|ID|ID_LIKE|VERSION|VERSION_ID|VARIANT|VARIANT_ID|MACHINE)[ \t]*=/ ||
             /^WAVE_W4_NAC([ \t"]|$)/)) wave=1
        gsub(/WAVE_W4_NAC/, "")
        if (/WAVE_W[0-9]+_NAC/) other=1
    }
    END {
        if (!ids) print "FW_ID · В /etc/os-release нет BUILD_ID."
        else if (ids > 1) print "FW_DUP · Найдено несколько строк BUILD_ID."
        else if (lines == 1) print "FW_ONE · В /etc/os-release только BUILD_ID. Проверьте оригинал файла."
        else if (!exact) print "FW_BUILD · Не подтверждена сборка 44.07.33.32_NAC#1-230821."
        else if (other) print "FW_MODEL · Указано другое поколение NAC."
        else if (!wave) print "FW_WAVE · Нет подтверждения Wave 4 (WAVE_W4_NAC)."
        else print "OK"
    }' /etc/os-release) || status=
    [ "$status" = OK ] && return 0
    [ -n "$status" ] || status='FW_READ · Ошибка чтения /etc/os-release или запуска awk.'
    printf 'STOP %s\n' "$status" >&2
    return 1
}
# END NAC firmware check
check_firmware 2>/dev/null || exit 0
grep -q '^tmpfs /tmp tmpfs rw,' /proc/mounts || exit 0
check_508_file() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    [ "$(sha256sum "$1" | cut -d ' ' -f1)" = "$2" ]
}
check_508_file "$d/map508" "efce684201ee5d33c85381e47dbc43b4a40a8bf98e8fb5738fa7129890ec33f7" || exit 0
check_508_file "$base/nacu06-clustermap" "7404d07d50155e0ba0b49ebb7a9faf80e7ccc9a20a1105d87ea84fd6d8140e25" || exit 0
check_508_file "$base/config" "37442347da4ed64fee3a522a271f7dc745fa381e367feebca4b471782c4ce455" || exit 0
check_508_file "$base/cluster-run.sh" "addc4df8436c394e749e5af418f872af2ea2910b712bf87b5888d9c0382829fc" || exit 0
# The framework is a oneshot with RemainAfterExit=yes. No restart of 06.
umask 077
/bin/nice -n 12 "$d/map508" </dev/null >/dev/null 2>&1 &
exit 0
