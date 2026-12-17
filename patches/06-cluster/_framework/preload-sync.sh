#!/bin/sh
# ============================================================================
# NAC UNCHAINED - the shared LD_PRELOAD list (framework, version 2, 22.11:
# + the order of the parts; version 1: 21.11)
#
# Several features load a library of their own into the SAME stock service
# (02, 04 and 06: the Android Auto service). systemd takes only the LAST
# LD_PRELOAD of all the drop-ins of a unit, so two features with a drop-in
# each would silently switch each other off. Instead, every such feature
# keeps a small "part" in its own folder:
#     /opt/nac-unchained/features/<ID>/preload/<unit>        one library a line
# and, only if its libraries must come before (or after) the others:
#     /opt/nac-unchained/features/<ID>/preload-order/<unit>  one number 0-99
# (lower goes first, 50 without that file; 06 has 10: its USB link must be
# loaded before the transport of 02). The parts go into the list by that
# number, then by feature ID; the libraries of one part keep their order.
# (A folder of its own, not a file in preload/: version 1 of this script takes
# every file in preload/ for the name of a unit. Version 1 ignores the order.)
# This script writes ONE drop-in per unit with the libraries of all parts:
#     /etc/systemd/system/<unit>.d/zz-nacu-preload.conf
# ("zz": read after the stock drop-ins). Rules:
#  - a feature with a DISABLED file is left out; a library that is not there
#    is left out and reported (the loader would only complain about it);
#  - an order that is not a number 0-99 is reported, and 50 is used;
#  - libraries that another drop-in of the unit (or the unit file) preloads -
#    a stock one, or an older feature version with a drop-in of its own - stay
#    in front, so nothing that was loaded before is lost;
#  - a unit without parts gets no drop-in: ours is removed; a drop-in folder
#    this script made (the stock NAC has them) goes when it is empty.
# Run by every feature-apply.sh that has a part, after it changed it; by
# boot-apply.sh once after all features; by uninstall-framework.sh.
#     sh preload-sync.sh            make the drop-ins match the parts
#     sh preload-sync.sh --status   only report, change nothing
# Idempotent: /etc is written only when a drop-in has to change. A changed
# list takes effect when the service starts (a reboot).
# Exit code: 0 when every drop-in matches, 1 otherwise (lines with !!).
# NACU_ROOT / NACU_TMP are only for tests on a PC (empty on the NAC).
# ============================================================================
R=${NACU_ROOT:-}
BASE=$R/opt/nac-unchained
SYSD=$R/etc/systemd/system
LIBD=$R/lib/systemd/system
NAME=zz-nacu-preload.conf
MADE=$BASE/preload-made             # <unit>: we made that unit's drop-in folder
TMPW=${NACU_TMP:-/tmp}/nacu-preload.$$.w
TMPP=${NACU_TMP:-/tmp}/nacu-preload.$$.p
TMPO=${NACU_TMP:-/tmp}/nacu-preload.$$.o   # the orders the parts of a unit set: "SET feature n" / "BAD feature text"
changed=0; FAILS=0; FROM=""; KEPT=""

say()  { echo "preload: $*"; }
fail() { echo "preload: !! $*"; FAILS=$((FAILS + 1)); }
rw()   { [ "$changed" = 1 ] || mount -o remount,rw / 2>/dev/null; changed=1; }

# (shell variables are global: every helper below uses names of its own)
units() {       # every unit that has a part, or still has our drop-in
    for un_p in "$BASE"/features/*/preload/*; do
        [ -f "$un_p" ] && echo "${un_p##*/}"
    done
    for un_f in "$SYSD"/*.d/"$NAME"; do
        [ -f "$un_f" ] || continue
        un_u=${un_f%/*}; un_u=${un_u##*/}; echo "${un_u%.d}"
    done
}
pre_of() {      # FILE -> the LD_PRELOAD it sets (its last one), empty if none
    sed -n -e 's/^[[:space:]]*Environment=.*"LD_PRELOAD=\([^"]*\)".*$/\1/p' \
           -e 's/^[[:space:]]*Environment=\(.* \)\{0,1\}LD_PRELOAD=\([^" ]*\).*$/\2/p' "$1" 2>/dev/null | tail -n 1
}
others() {      # UNIT -> what is preloaded without us, one library a line: the last
                # LD_PRELOAD of the unit file and its drop-ins, in the order systemd
                # reads them (a drop-in in /etc replaces one of the same name in /lib)
    ot_last=""
    if [ -f "$SYSD/$1" ]; then ot_v=$(pre_of "$SYSD/$1"); else ot_v=$(pre_of "$LIBD/$1"); fi
    [ -n "$ot_v" ] && ot_last=$ot_v
    for ot_f in $( { for ot_g in "$LIBD/$1.d"/*.conf "$SYSD/$1.d"/*.conf; do [ -f "$ot_g" ] && echo "${ot_g##*/} $ot_g"; done; } |
                   awk '{ p[$1] = $2 } END { for (n in p) print n " " p[n] }' | sort | cut -d' ' -f2); do
        [ "${ot_f##*/}" = "$NAME" ] && continue
        ot_v=$(pre_of "$ot_f"); [ -n "$ot_v" ] && ot_last=$ot_v
    done
    echo "$ot_last" | tr ' :' '\n\n' | grep -v '^$'
}
order_of() {    # FEATURE-FOLDER UNIT -> the order of its part, two digits (50 without a file);
                # notes a set order in $TMPO as "SET feature n", an unusable one as "BAD feature text"
    or_f=$1/preload-order/$2
    if [ ! -f "$or_f" ]; then echo 50; return; fi
    or_v=$(sed -e 's/#.*$//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' "$or_f" | grep -v '^$' | head -n 1)
    case "$or_v" in
        [0-9]) echo "SET ${1##*/} $or_v" >> "$TMPO"; echo "0$or_v" ;;
        [0-9][0-9]) echo "SET ${1##*/} $or_v" >> "$TMPO"; echo "$or_v" ;;
        *) echo "BAD ${1##*/} $or_v" >> "$TMPO"; echo 50 ;;
    esac
}
parts() {       # UNIT -> "FEATURE LIBRARY" for every part of a feature that is not DISABLED:
                # lowest order first, then by feature ID (byte order, as the folders sort);
                # the lines of one part keep their order (the sort key carries their number)
    : > "$TMPO"
    for pa_p in "$BASE"/features/*/preload/"$1"; do
        [ -f "$pa_p" ] || continue
        pa_d=${pa_p%/preload/*}
        [ -e "$pa_d/DISABLED" ] && continue
        pa_o=$(order_of "$pa_d" "$1")
        sed -e 's/#.*$//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' "$pa_p" | grep -v '^$' |
            awk -v o="$pa_o" -v f="${pa_d##*/}" '{ printf "%s %s %05d %s\n", o, f, NR, $0 }'
    done | LC_ALL=C sort | sed 's/^[0-9]* \([^ ]*\) [0-9]* /\1 /'
}
want() {        # UNIT -> $TMPL: the libraries for our drop-in, one a line (the kept ones
                # first, no line twice); sets FROM (the features) and KEPT. Not in $(...):
                # FROM and KEPT must reach the caller.
    others "$1" > "$TMPW"
    KEPT=$(tr '\n' ' ' < "$TMPW" | sed 's/ *$//')
    parts "$1" | while read -r wa_feat wa_lib; do
        case "$wa_lib" in
            /*) ;;
            *) echo "BAD $wa_feat $wa_lib"; continue ;;
        esac
        case "$wa_lib" in
            *[!A-Za-z0-9._/@+-]*) echo "BAD $wa_feat $wa_lib"; continue ;;
        esac
        if [ -f "$R$wa_lib" ]; then echo "OK $wa_feat $wa_lib"; else echo "MISSING $wa_feat $wa_lib"; fi
    done > "$TMPP"
    FROM=$(awk '$1 == "OK" { print $2 }' "$TMPP" | awk '!s[$0]++' | tr '\n' ' ' | sed 's/ *$//')
    { cat "$TMPW"; awk '$1 == "OK" { print $3 }' "$TMPP"; } | awk '!s[$0]++' > "$TMPL"
}
body() {        # UNIT LIBS... -> the text of our drop-in
    bo_u=$1; shift
    echo "# NAC UNCHAINED - the shared LD_PRELOAD list of $bo_u"
    echo "# Written by /opt/nac-unchained/preload-sync.sh from the parts of: $FROM"
    [ -n "$KEPT" ] && echo "# Kept in front, preloaded by another drop-in of this unit: $KEPT"
    echo "# Do not edit: it is written again whenever a feature changes its part."
    echo "# Takes effect when the service starts (a reboot)."
    echo "[Service]"
    echo "Environment=\"LD_PRELOAD=$*\""
}
TMPL=${NACU_TMP:-/tmp}/nacu-preload.$$.l

STATUS=0; [ "$1" = "--status" ] && STATUS=1
ALL=$(units | sort -u)
[ -z "$ALL" ] && [ "$STATUS" = 1 ] && say "no feature preloads a library into a service"

for u in $ALL; do
    dir=$SYSD/$u.d
    dst=$dir/$NAME
    want "$u"
    libs=$(tr '\n' ' ' < "$TMPL" | sed 's/ *$//')
    while read -r kind feat lib; do
        case "$kind" in
            BAD) fail "$u: the part of $feat names \"$lib\" - not a plain absolute path, left out" ;;
            MISSING) fail "$u: the part of $feat names $lib, which is not there - left out" ;;
        esac
    done < "$TMPP"
    while read -r kind feat val; do
        [ "$kind" = BAD ] && fail "$u: the order of $feat (preload-order/$u) is \"$val\" - not a number 0-99, 50 is used"
    done < "$TMPO"
    if [ -n "$FROM" ] && [ ! -f "$SYSD/$u" ] && [ ! -f "$LIBD/$u" ]; then
        fail "$u: no such service on this NAC - the parts of $FROM are left out"
        FROM=""
    fi
    if [ -z "$FROM" ]; then
        # no part (any more): our drop-in goes, a folder we made goes when it is empty
        if [ "$STATUS" = 1 ]; then
            if [ -e "$dst" ]; then say "$u: no part - but our drop-in is STILL there: $dst (sh preload-sync.sh removes it)"
            else say "$u: no part, no drop-in of ours"; fi
            continue
        fi
        if [ -e "$dst" ]; then
            rw; rm -f "$dst"
            if [ -e "$dst" ]; then fail "$u: cannot remove $dst"; else say "$u: no part left - removed $dst"; fi
        fi
        if [ -e "$MADE/$u" ]; then
            if [ ! -d "$dir" ]; then rm -f "$MADE/$u"
            elif [ -z "$(ls -A "$dir" 2>/dev/null)" ]; then
                rw; rmdir "$dir" && rm -f "$MADE/$u" && say "$u: removed $dir (made by the framework, now empty)"
            fi
        fi
        continue
    fi
    # shellcheck disable=SC2086
    text=$(body "$u" $libs)
    if [ "$STATUS" = 1 ]; then
        if [ -f "$dst" ] && [ "$(cat "$dst")" = "$text" ]; then s="up to date"
        elif [ -e "$dst" ]; then s="DIFFERENT from the parts (sh preload-sync.sh puts it right)"
        else s="MISSING (sh preload-sync.sh writes it)"; fi
        say "$u: $dst - $s"
        say "  LD_PRELOAD=$libs"
        say "  from the parts of: $FROM"
        ord=$(awk '$1 == "SET" { printf "%s%s %s", s, $2, $3; s = ", " }' "$TMPO")
        [ -n "$ord" ] && say "  order (lower first, 50 when not set): $ord"
        [ -n "$KEPT" ] && say "  kept in front (another drop-in of the unit preloads them): $KEPT"
        continue
    fi
    [ -f "$dst" ] && [ "$(cat "$dst")" = "$text" ] && continue
    rw
    if [ ! -d "$dir" ]; then
        if mkdir -p "$dir" && mkdir -p "$MADE" && : > "$MADE/$u"; then :; else fail "$u: cannot make $dir"; continue; fi
    fi
    if echo "$text" > "$dst.new" && chmod 644 "$dst.new" && mv -f "$dst.new" "$dst"; then
        say "$u: wrote $dst - LD_PRELOAD=$libs (takes effect when the service starts)"
    else
        rm -f "$dst.new"
        fail "$u: cannot write $dst"
    fi
done
rm -f "$TMPW" "$TMPP" "$TMPL" "$TMPO"
if [ "$changed" = 1 ]; then
    sync
    systemctl daemon-reload 2>/dev/null
fi
[ "$FAILS" = 0 ]
