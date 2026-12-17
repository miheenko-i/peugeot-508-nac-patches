#!/bin/sh
# ============================================================================
# NAC UNCHAINED - install / refresh the shared framework (version 2, 21.11:
# + preload-sync.sh, the shared LD_PRELOAD list)
# Called by every feature's install.sh (run as root on the NAC):
#   /opt/nac-unchained/boot-apply.sh + nac-unchained.service (basic.target)
#   /opt/nac-unchained/preload-sync.sh
# The framework knows nothing about individual features: it only runs every
# /opt/nac-unchained/features/*/feature-apply.sh at boot, and writes the
# shared LD_PRELOAD drop-ins from the parts the features keep in their own
# folders. Installing it again (from any feature) is harmless. It is removed
# by uninstall-framework.sh only when the last feature is gone.
# NACU_ROOT is only for tests on a PC (empty on the NAC).
# ============================================================================
R=${NACU_ROOT:-}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BASE=$R/opt/nac-unchained
SYSD=$R/etc/systemd/system

mount -o remount,rw / || { echo "[NAC UNCHAINED] ERROR: cannot remount / read-write" >&2; exit 1; }
mkdir -p "$BASE/features" "$BASE/backup" "$SYSD/basic.target.wants" || exit 1
cp "$ROOT/_framework/boot-apply.sh" "$BASE/boot-apply.sh" || exit 1
cp "$ROOT/_framework/preload-sync.sh" "$BASE/preload-sync.sh.new" && mv -f "$BASE/preload-sync.sh.new" "$BASE/preload-sync.sh" || exit 1
cp "$ROOT/_framework/nac-unchained.service" "$SYSD/nac-unchained.service" || exit 1
sed -i 's/\r$//' "$BASE/boot-apply.sh" "$BASE/preload-sync.sh" "$SYSD/nac-unchained.service"
chmod 755 "$BASE/boot-apply.sh" "$BASE/preload-sync.sh"
chmod 644 "$SYSD/nac-unchained.service"
ln -sf ../nac-unchained.service "$SYSD/basic.target.wants/nac-unchained.service"
echo "[NAC UNCHAINED] framework installed ($BASE, nac-unchained.service, preload-sync.sh)"
exit 0
