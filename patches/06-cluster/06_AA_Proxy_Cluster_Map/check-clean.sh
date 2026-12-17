#!/bin/sh
# ============================================================================
# NAC UNCHAINED - 06 AA Proxy Cluster Map - check-clean.sh (version 2, 04.12: also the
# CarPlay part; version 1, 22.11)
# READ-ONLY: does feature 06 (or one of its bench tests: cable-try.sh,
# link-try.sh, probe.sh, nomap-try.sh, nacu06-showtest.sh, cpalt-try.sh,
# cpdec-try.sh) leave anything on
# this NAC? Run as root after uninstall.sh and a reboot (or any time - it only
# reports):
#     sh 06_AA_Proxy_Cluster_Map/check-clean.sh
# - files: our library in the shared LD_PRELOAD list of the Android Auto
#   service, the stock unit of that service and its stock restrict.conf (md5
#   against the 44.07.33.32 dump), our two units and their links, the feature
#   folder, our drop-in for the navigation (the stock navapp.service and its
#   two stock drop-ins: md5), our library in the shared LD_PRELOAD list of the
#   CarPlay service (the stock oip-pi-dipo.service and its two stock drop-ins:
#   md5), test drop-ins in /run, any file with our names in
#   /bin /sbin /lib /usr /etc /opt /var /home/root;
# - running now: the display program, the decoders, our libraries in the
#   Android Auto service and in the CarPlay service, LD_PRELOAD in their
#   environments, the hook in the navigation, systemd, our files in /tmp (RAM);
# - 06 changes no stock file and keeps no backups.
# Lines: OK / LEFT (a trace of 06) / INFO.
# Report: nacu-check6-<time>.txt next to this script.
# ============================================================================
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$(cd "$HERE/.." && pwd)        # the copied NAC_UNCHAINED folder (installers, tools, bench files - not on the NAC "for good")
STAMP=$(date +%Y%m%d-%H%M%S)
OUT=/tmp/nacu-check6-$STAMP.txt
SYSD=/etc/systemd/system
AAUNIT=$SYSD/oip-pi-androidauto.service
AAUNIT_MD5=f511829d2313a4e804b60b4d29ea5801         # stock, 44.07.33.32 dump
DROPDIR=$SYSD/oip-pi-androidauto.service.d
RESTRICT_MD5=9b51fb95f4f6c95beaf5f8abedbd81a7       # its stock restrict.conf
NAVUNIT=$SYSD/navapp.service
NAVUNIT_MD5=0a3080e0526bf4e66d3b1e73592051c6        # stock, 44.07.33.32 dump
NAVDROPDIR=$SYSD/navapp.service.d
NAVPATCH_MD5=374f690232230d62c0ddb9a58ea4b8b6       # its stock navapp-patch.conf
NAVRESTRICT_MD5=64759ca025190850c197c2b502100b7d    # its stock restrict.conf
CPUNIT=$SYSD/oip-pi-dipo.service
CPUNIT_MD5=c666104b87701878aa2cdfd425204a7e         # stock, 44.07.33.32 dump (the CarPlay service)
CPDROPDIR=$SYSD/oip-pi-dipo.service.d
CPCGROUP_MD5=77fff5b38d46496e5878ca1fa980de04       # its stock oip-pi-dipo-cgroup.conf
CPRESTRICT_MD5=4632a3b8c26a85df40a60576a3ef5162     # its stock restrict.conf
LEFT=0
ok()   { echo "  OK    $*"; }
left() { echo "  LEFT  $*"; LEFT=$((LEFT + 1)); }
info() { echo "  INFO  $*"; }
md5()  { md5sum "$1" 2>/dev/null | cut -c1-32; }
absent() {   # absent <path> <what it is>
    if [ -e "$1" ] || [ -L "$1" ]; then left "$1 is still there ($2)"; else ok "$1 absent ($2)"; fi
}

[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
{
echo "NAC UNCHAINED / 06 - traces of feature 06 on this NAC, $(date '+%Y-%m-%d %H:%M:%S') (read-only)"
echo "== files"
SHARED=$DROPDIR/zz-nacu-preload.conf
if [ ! -e "$SHARED" ]; then
    ok "$SHARED absent (the shared LD_PRELOAD list: no feature preloads into the Android Auto service)"
elif grep -q -e '06-aa-cluster-map' -e 'libnacu06' "$SHARED"; then
    left "$SHARED still lists the library of 06 ($(grep '^Environment' "$SHARED")) - sh /opt/nac-unchained/preload-sync.sh writes it again"
else
    info "$SHARED is there without anything of 06 - the shared list of other features: $(sed -n 's/^Environment="LD_PRELOAD=\(.*\)"$/\1/p' "$SHARED")"
fi
if [ "$(md5 "$AAUNIT")" = "$AAUNIT_MD5" ]; then ok "$AAUNIT = stock (06 never changes it)"
else info "$AAUNIT differs from the 44.07.33.32 dump (06 never changes it)"; fi
if [ "$(md5 "$DROPDIR/restrict.conf")" = "$RESTRICT_MD5" ]; then ok "$DROPDIR/restrict.conf = stock (06 never changes it)"
else info "$DROPDIR/restrict.conf differs from the 44.07.33.32 dump or is missing (06 never changes it)"; fi
other=$(ls -A "$DROPDIR" 2>/dev/null | grep -v -e '^restrict.conf$' -e '^zz-nacu-preload.conf$' | tr '\n' ' ')
if [ -z "$other" ]; then ok "$DROPDIR: nothing else in it but the stock restrict.conf (and the shared list reported above)"
else info "$DROPDIR holds more: $other- not from 06"; fi
absent $NAVDROPDIR/nacu06-nomap.conf "our drop-in: the hooks for the navigation (no \"Area not mapped\" over our picture; the maneuvers)"
if [ "$(md5 "$NAVUNIT")" = "$NAVUNIT_MD5" ] && [ "$(md5 "$NAVDROPDIR/navapp-patch.conf")" = "$NAVPATCH_MD5" ] &&
   [ "$(md5 "$NAVDROPDIR/restrict.conf")" = "$NAVRESTRICT_MD5" ]; then
    ok "$NAVUNIT and its drop-ins navapp-patch.conf, restrict.conf = stock (06 never changes them)"
else
    info "$NAVUNIT or its stock drop-ins differ from the 44.07.33.32 dump (06 never changes them)"
fi
other=$(ls -A "$NAVDROPDIR" 2>/dev/null | grep -v -e '^navapp-patch.conf$' -e '^restrict.conf$' -e '^nacu06-nomap.conf$' | tr '\n' ' ')
if [ -z "$other" ]; then ok "$NAVDROPDIR: nothing else in it but the two stock files (and our drop-in, if reported above)"
else info "$NAVDROPDIR holds more: $other- not from 06"; fi
CPSHARED=$CPDROPDIR/zz-nacu-preload.conf
if [ ! -e "$CPSHARED" ]; then
    ok "$CPSHARED absent (the shared LD_PRELOAD list: no feature preloads into the CarPlay service)"
elif grep -q -e '06-aa-cluster-map' -e 'libnacu06' "$CPSHARED"; then
    left "$CPSHARED still lists the library of 06 ($(grep '^Environment' "$CPSHARED")) - sh /opt/nac-unchained/preload-sync.sh writes it again"
else
    info "$CPSHARED is there without anything of 06 - the shared list of other features: $(sed -n 's/^Environment="LD_PRELOAD=\(.*\)"$/\1/p' "$CPSHARED")"
fi
if [ "$(md5 "$CPUNIT")" = "$CPUNIT_MD5" ] && [ "$(md5 "$CPDROPDIR/oip-pi-dipo-cgroup.conf")" = "$CPCGROUP_MD5" ] &&
   [ "$(md5 "$CPDROPDIR/restrict.conf")" = "$CPRESTRICT_MD5" ]; then
    ok "$CPUNIT and its drop-ins oip-pi-dipo-cgroup.conf, restrict.conf = stock (06 never changes them)"
else
    info "$CPUNIT or its stock drop-ins differ from the 44.07.33.32 dump (06 never changes them)"
fi
other=$(ls -A "$CPDROPDIR" 2>/dev/null | grep -v -e '^oip-pi-dipo-cgroup.conf$' -e '^restrict.conf$' -e '^zz-nacu-preload.conf$' | tr '\n' ' ')
if [ -z "$other" ]; then ok "$CPDROPDIR: nothing else in it but the two stock files (and the shared list reported above)"
else info "$CPDROPDIR holds more: $other- not from 06"; fi
for u in nacu06-decoder.service nacu06-clustermap.service nacu06-cpdecoder.service; do
    absent $SYSD/$u "our unit"
    absent $SYSD/multi-user.target.wants/$u "the link that starts it"
done
absent /opt/nac-unchained/features/06-aa-cluster-map "the feature folder (with our keys)"
for td in oip-pi-androidauto.service.d/zz-nacu06-usb.conf oip-pi-androidauto.service.d/zz-nacu06-gate.conf \
          oip-pi-androidauto.service.d/zz-nacu06-probe.conf navapp.service.d/zz-nacu06-nomap-test.conf \
          oip-pi-dipo.service.d/zzz-nacu06-cpalt.conf; do
    absent /run/systemd/system/$td "a test drop-in of a bench script of 06 (gone with a reboot or its \"stop\")"
done
# (not the copied NAC_UNCHAINED folder this script runs from - it may lie in /var)
found=$(find /bin /sbin /lib /usr /etc /opt /var /home/root 2>/dev/null | grep -v "^$PKG/" |
        grep -E 'nacu06|06-aa-cluster-map|nacu-check6' |
        grep -v -e "^$NAVDROPDIR/nacu06-nomap.conf$" -e "^$SYSD/nacu06-decoder.service$" -e "^$SYSD/nacu06-clustermap.service$" \
                -e "^$SYSD/multi-user.target.wants/nacu06-decoder.service$" -e "^$SYSD/multi-user.target.wants/nacu06-clustermap.service$" \
                -e "^$SYSD/nacu06-cpdecoder.service$" -e "^$SYSD/multi-user.target.wants/nacu06-cpdecoder.service$" \
                -e '^/opt/nac-unchained/features/06-aa-cluster-map')
if [ -z "$found" ]; then
    ok "no other file with our names in /bin /sbin /lib /usr /etc /opt /var /home/root"
else
    for f in $found; do left "a file with our name: $f"; done
fi

echo "== running now"
p=$(pidof nacu06-clustermap 2>/dev/null)
if [ -z "$p" ]; then ok "no nacu06-clustermap process (the display program)"
else left "nacu06-clustermap is running (pid $p)"; fi
dec=""
for d in /proc/[0-9]*; do
    grep -q libnacu06dec "$d/maps" 2>/dev/null && dec="$dec${d##*/} "
done
if [ -z "$dec" ]; then ok "no decoder of 06 running (no process has libnacu06dec.so)"
else left "the decoder of 06 is running (pid $dec)"; fi
a=""
for d in /proc/[0-9]*; do
    read -r c < "$d/comm" 2>/dev/null || continue
    [ "$c" = conn_AndroidAut ] && a=${d##*/}
done
if [ -z "$a" ]; then
    info "the Android Auto service does not run now - its libraries not checked"
else
    libs=$(grep -o -E 'libnacu06[0-9a-z_-]*\.so' "/proc/$a/maps" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ -z "$libs" ]; then ok "the Android Auto service (pid $a) has none of the libraries of 06"
    else left "the Android Auto service (pid $a) still has: $libs- gone after the reboot (without /tmp/nacu06-mode it leaves the phone alone)"; fi
    olibs=$(grep -o -E 'libnacu[0-9a-z_-]*\.so' "/proc/$a/maps" 2>/dev/null | grep -v -e '^libnacu06' | sort -u | tr '\n' ' ')
    [ -n "$olibs" ] && info "the Android Auto service has libraries of other features: $olibs- not from 06"
    pre=$(tr '\0' '\n' < "/proc/$a/environ" 2>/dev/null | grep '^LD_PRELOAD=')
    if [ -z "$pre" ]; then
        ok "the Android Auto service runs without LD_PRELOAD"
    elif echo "$pre" | grep -q -e '06-aa-cluster-map' -e 'libnacu06'; then
        left "the Android Auto service still runs with $pre - gone after the reboot"
    else
        info "the Android Auto service runs with $pre - other features, not 06"
    fi
fi
p=$(pidof nacu06-cpdec 2>/dev/null)
if [ -z "$p" ]; then ok "no nacu06-cpdec process (the decoder of the CarPlay cluster picture)"
else left "nacu06-cpdec is running (pid $p)"; fi
c=""
for d in /proc/[0-9]*; do
    cc=""; { read -r cc < "$d/comm"; } 2>/dev/null
    [ "$cc" = conn_DigitalIPo ] && c=${d##*/}
done
if [ -z "$c" ]; then
    info "the CarPlay service does not run now - its libraries not checked"
else
    libs=$(grep -o -E 'libnacu06[0-9a-z_-]*\.so' "/proc/$c/maps" 2>/dev/null | sort -u | tr '\n' ' ')
    if [ -z "$libs" ]; then ok "the CarPlay service (pid $c) has none of the libraries of 06"
    else left "the CarPlay service (pid $c) still has: $libs- gone after the reboot (without its decoder the iPhone's pictures for the cluster are only counted)"; fi
    pre=$(tr '\0' '\n' < "/proc/$c/environ" 2>/dev/null | grep '^LD_PRELOAD=')
    if [ -z "$pre" ]; then
        ok "the CarPlay service runs without LD_PRELOAD"
    elif echo "$pre" | grep -q -e '06-aa-cluster-map' -e 'libnacu06'; then
        left "the CarPlay service still runs with $pre - gone after the reboot"
    else
        info "the CarPlay service runs with $pre - other features, not 06"
    fi
fi
n=$(pidof NavigationApp 2>/dev/null | cut -d' ' -f1)
if [ -z "$n" ]; then
    info "the navigation does not run now - its libraries not checked"
elif grep -q -e libnacu06nomap -e libnacu06nav "/proc/$n/maps" 2>/dev/null; then
    left "the navigation (pid $n) still has our hooks: $(grep -o -E 'libnacu06[0-9a-z_-]*\.so' "/proc/$n/maps" 2>/dev/null | sort -u | tr '\n' ' ')(without the flag and the link's command file they change nothing) - gone after the reboot"
else
    ok "the navigation (pid $n) runs without our hooks"
fi
for u in nacu06-decoder.service nacu06-clustermap.service nacu06-cpdecoder.service; do
    s=$(systemctl show -p LoadState "$u" 2>/dev/null)
    case "$s" in
        *=loaded*) left "systemd still has $u loaded ($s) - gone after a reboot" ;;
        *) ok "systemd: $u not loaded (${s:-no answer})" ;;
    esac
done
t=$(ls /tmp 2>/dev/null | grep -E 'nacu06|nacu-check6|libnacu06' | grep -v "^${OUT##*/}$" | tr '\n' ' ')
[ -z "$t" ] || info "in /tmp (RAM, gone after a reboot): $t"

echo "== other NAC UNCHAINED features"
f=$(ls /opt/nac-unchained/features 2>/dev/null | tr '\n' ' ')
if [ -n "$f" ]; then
    info "installed: $f- the shared framework (/opt/nac-unchained, nac-unchained.service) stays for them"
elif [ -e $SYSD/nac-unchained.service ] || [ -e /opt/nac-unchained/boot-apply.sh ]; then
    left "no feature installed, but the shared framework is still there"
else
    ok "no feature installed and no framework"
fi

echo
if [ "$LEFT" = 0 ]; then echo "RESULT: no trace of feature 06 (it changes no stock file and keeps no backups)"
else echo "RESULT: $LEFT trace(s) of feature 06 - see the LEFT lines"; fi
} > "$OUT" 2>&1
cat "$OUT"
if cp "$OUT" "$HERE/" 2>/dev/null; then
    sync; echo "[NAC UNCHAINED/06] report saved next to this script: $HERE/${OUT##*/}"
else
    echo "[NAC UNCHAINED/06] report stays in $OUT"
fi
