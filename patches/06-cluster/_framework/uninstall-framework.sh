#!/bin/sh
# ============================================================================
# NAC UNCHAINED - remove the shared framework, but ONLY when no feature is
# installed any more (/opt/nac-unchained/features is empty).
# Called by every feature's uninstall.sh after it removed its own folder.
# Backups in /opt/nac-unchained/backup are always kept; the backup folder and
# /opt/nac-unchained themselves go only when they are empty (20.11: before,
# two empty folders stayed after a feature without backups, like 04).
# Version 2 (21.11): before going, preload-sync.sh runs once more - with no
# feature left it removes any shared LD_PRELOAD drop-in it wrote - and then
# goes too (with its folder of markers, when that is empty).
# NACU_ROOT is only for tests on a PC (empty on the NAC).
# ============================================================================
R=${NACU_ROOT:-}
BASE=$R/opt/nac-unchained

if [ -n "$(ls -A "$BASE/features" 2>/dev/null)" ]; then
    echo "[NAC UNCHAINED] framework kept: still installed -> $(ls "$BASE/features" | tr '\n' ' ')"
    exit 0
fi
mount -o remount,rw / 2>/dev/null
rc=0
if [ -f "$BASE/preload-sync.sh" ]; then
    sh "$BASE/preload-sync.sh" || rc=1
fi
if [ "$rc" != 0 ]; then
    echo "[NAC UNCHAINED] !! a shared LD_PRELOAD drop-in could not be removed (the line with !! above) - the framework stays,"
    echo "[NAC UNCHAINED] !! so that the next boot tries again; running this uninstaller again finishes the job"
    exit 1
fi
rm -f "$R/etc/systemd/system/basic.target.wants/nac-unchained.service"
rm -f "$R/etc/systemd/system/nac-unchained.service"
rm -f "$BASE/boot-apply.sh" "$BASE/preload-sync.sh"
# markers of drop-in folders preload-sync.sh made: a folder still there holds files of
# someone else now (it was removed when it became empty), so it is not ours to remove
rm -f "$BASE/preload-made"/* 2>/dev/null
rmdir "$BASE/preload-made" 2>/dev/null
rmdir "$BASE/features" 2>/dev/null
rmdir "$BASE/backup" 2>/dev/null        # only when empty: backups stay
rmdir "$BASE" 2>/dev/null               # only when empty
systemctl daemon-reload 2>/dev/null
if [ -d "$BASE/backup" ]; then
    echo "[NAC UNCHAINED] no feature left - framework removed (backups kept in $BASE/backup)"
else
    echo "[NAC UNCHAINED] no feature left - framework removed, nothing of NAC UNCHAINED left in /opt"
fi
exit 0
