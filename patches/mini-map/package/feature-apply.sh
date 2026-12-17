#!/bin/sh
# Peugeot 508 personal map. Independent extension of NAC Unchained v1.1.
# Any mismatch or a DISABLED marker leaves the installed display stack alone.
set -eu
d=/opt/nac-unchained/features/508-personal-map
base=/opt/nac-unchained/features/06-aa-cluster-map
[ ! -e "$d/DISABLED" ] && [ ! -e "$base/DISABLED" ] || exit 0
[ ! -e /run/prohibit_service_start ] || exit 0
grep -Fxq 'BUILD_ID="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"' /etc/os-release || exit 0
grep -q WAVE_W4_NAC /etc/os-release || exit 0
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
