#!/bin/sh
# ============================================================================
# NAC UNCHAINED - 06 AA Proxy Cluster Map - cluster-run.sh
# Started by the units of this feature:
#   sh cluster-run.sh decoder   (nacu06-decoder.service) the decoder of the
#        phone's cluster picture: libnacu06dec.so inside /usr/bin/dbus-send (a
#        NAC program that has libpthread, which the hardware decoder's library
#        needs). It listens on /tmp/nacu06-cluster.sock for the video our
#        library in the Android Auto service sends, and publishes the newest
#        frame in /tmp/nacu06-cluster-frame. Sessions come and go, it stays.
#   sh cluster-run.sh display   (nacu06-clustermap.service) the display program:
#        waits until the NAC window manager runs, then shows the decoder's
#        frames on the instrument cluster with ./config until the NAC stops.
#   sh cluster-run.sh cpdecoder (nacu06-cpdecoder.service, only with CARPLAY=1
#        in the config) the decoder of the CarPlay cluster picture,
#        nacu06-cpdec: it listens on /tmp/nacu06-cp.sock for the pictures our
#        library in the CarPlay service sends and, for the time of a CarPlay
#        session, puts its own frame file under the name
#        /tmp/nacu06-cluster-frame (the display program is the same one).
#        Since its version 6 (13.12) that file holds the pictures themselves;
#        the display program (v1.9) draws them with the processor.
# If a program ends, systemd starts this script again a few seconds later.
# NACU_TMP is only for tests on a PC (empty on the NAC).
# ============================================================================
D=$(cd "$(dirname "$0")" && pwd)
T=${NACU_TMP:-/tmp}
HOST=${NACU_DECHOST:-/usr/bin/dbus-send}
PRELOAD=${NACU_PRELOAD_VAR:-LD_PRELOAD}     # the mock test only: the PC's own runtime would load a fake library itself
# switched off: also on the boot that switches it off (the start of the units
# may already be planned before the boot hook removed them)
[ -e "$D/DISABLED" ] && exit 0

# FULL_HEIGHT of the config: an even number 16...480 - at most three digits,
# no zero in front (the shells do not agree on what such a number is).
# The same lines are in feature-apply.sh (its --status says what is taken).
full_height_ok() {
    case "$1" in ''|0*|*[!0-9]*|????*) return 1 ;; esac
    case "$1" in *[02468]) ;; *) return 1 ;; esac
    [ "$1" -ge 16 ] && [ "$1" -le 480 ]
}

case "$1" in
decoder)
    [ -f "$D/libnacu06dec.so" ] || { echo "cluster-run: $D/libnacu06dec.so is missing" >&2; sleep 30; exit 1; }
    # the log of the run before stays once (why did it end?)
    [ -f "$T/nacu06-dec.log" ] && mv -f "$T/nacu06-dec.log" "$T/nacu06-dec.log.1"
    exec env "$PRELOAD=$D/libnacu06dec.so" NACU06_DEC_LISTEN="$T/nacu06-cluster.sock" \
        NACU06_DEC_OUT="$T/nacu06-cluster-frame" NACU06_DEC_SECONDS=0 "$HOST" > "$T/nacu06-dec.log" 2>&1
    ;;
display)
    SRC_FULL=0,62,800,354; SRC_WINDOW=120,80,560,342; ONLY_OFF_SCREEN=0; HIDE_UNMAPPED=1; EXTRA=""; START_PAUSE=10
    FULL_HEIGHT=354
    [ -r "$D/config" ] && . "$D/config"
    while [ ! -e "$T/window_manager_started" ]; do
        usleep 200000
    done
    # START_PAUSE (23.11): about a second after the window manager says "started"
    # the NAC navigation makes its window on the cluster, and the kernel then gives
    # the cluster's frame buffer new memory at another place. A program that took
    # the frame buffer before that drew into memory that was no longer the
    # cluster's (the hangs and restarts of 23.11). Since v1.7 the program asks
    # where the frame buffer is before every frame; the pause keeps it out of that
    # moment altogether. A phone session cannot begin this early anyway.
    case "$START_PAUSE" in ''|*[!0-9]*) START_PAUSE=10 ;; esac
    p=0
    while [ "$p" -lt "$START_PAUSE" ]; do sleep 1; p=$((p + 1)); done
    set -- --seconds 0 --frame-file "$T/nacu06-cluster-frame" --log "$T/nacu06-clustermap.log"
    [ -n "$SRC_FULL" ] && set -- "$@" --src "$SRC_FULL"
    [ -n "$SRC_WINDOW" ] && set -- "$@" --src-window "$SRC_WINDOW"
    # FULL_HEIGHT (13.12, the display program v1.9): the rows of the cluster's
    # frame the full view takes. 354 is what the program takes by itself, so
    # nothing is added then; a value that is not an even number 16...480 is
    # taken as 354 too (the program would refuse it and never start).
    full_height_ok "$FULL_HEIGHT" || FULL_HEIGHT=354
    [ "$FULL_HEIGHT" -eq 354 ] || set -- "$@" --full-height "$FULL_HEIGHT"
    [ "$ONLY_OFF_SCREEN" = 1 ] && set -- "$@" --away
    # the flag the navigation hook reads: "1" while our picture is on the cluster
    rm -f "$T/nacu06-nomap"
    [ "$HIDE_UNMAPPED" = 1 ] && set -- "$@" --nomap-flag "$T/nacu06-nomap"
    # shellcheck disable=SC2086
    exec "$D/nacu06-clustermap" "$@" $EXTRA
    ;;
cpdecoder)
    [ -f "$D/nacu06-cpdec" ] || { echo "cluster-run: $D/nacu06-cpdec is missing" >&2; sleep 30; exit 1; }
    # the log of the run before stays once (why did it end?)
    [ -f "$T/nacu06-cpdec.log" ] && mv -f "$T/nacu06-cpdec.log" "$T/nacu06-cpdec.log.1"
    exec "$D/nacu06-cpdec" --listen "$T/nacu06-cp.sock" --frame "$T/nacu06-cluster-frame" > "$T/nacu06-cpdec.log" 2>&1
    ;;
*)
    echo "usage: sh $0 decoder | display | cpdecoder" >&2
    exit 2
    ;;
esac
