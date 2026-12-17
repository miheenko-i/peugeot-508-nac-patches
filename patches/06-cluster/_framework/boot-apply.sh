#!/bin/sh
# ============================================================================
# NAC UNCHAINED - framework boot hook (version 2, 21.11: + the shared
# LD_PRELOAD list)
#
# Runs once at every boot (nac-unchained.service). Calls the
# feature-apply.sh of every installed feature in
# /opt/nac-unchained/features/*/ . Each feature-apply.sh is idempotent,
# never blocks boot, and handles its own on/off state: a file named
# DISABLED next to it means "remove my hooks from /etc".
# At the end preload-sync.sh makes the shared LD_PRELOAD drop-ins match the
# parts of the features (it changes nothing when they already match).
# ============================================================================
BASE=${NACU_ROOT:-}/opt/nac-unchained
LOG=${NACU_TMP:-/tmp}/nac-unchained.log
MAXLOG=131072

[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt "$MAXLOG" ] && : > "$LOG"
log() { echo "$(date '+%F %T') [boot-apply] $*" >> "$LOG"; }

log "=== start ==="
for f in "$BASE"/features/*/feature-apply.sh; do
    [ -r "$f" ] || continue
    name=$(basename "$(dirname "$f")")
    log "apply $name"
    /bin/sh "$f" >> "$LOG" 2>&1 || log "  $name -> rc=$? (continuing)"
done
if [ -r "$BASE/preload-sync.sh" ]; then
    log "preload-sync"
    /bin/sh "$BASE/preload-sync.sh" >> "$LOG" 2>&1 || log "  preload-sync -> rc=$? (continuing)"
fi
log "=== done ==="
exit 0
