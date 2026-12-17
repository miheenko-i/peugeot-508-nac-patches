#!/bin/sh
# ============================================================================
# NAC UNCHAINED - 06 AA Proxy Cluster Map - installer (version 4, 13.12: the
# base - the look of the picture on the cluster, Base-Cirocco or Base-Visteon -
# is asked for or named; version 3, 04.12: the
# map of the iPhone on the cluster with CarPlay - libnacu06cpalt.so, the
# decoder nacu06-cpdec and the setting CARPLAY; version 2, 03.12: the
# maneuver hook libnacu06nav.so and the setting TURNS; version 1, 22.11)
# Run as root ON THE NAC, from the copied NAC_UNCHAINED folder:
#     sh 06_AA_Proxy_Cluster_Map/install.sh [base=NAME] [--reset] [--no-reboot]
# What it does: the phone draws a picture of its own for the instrument
# cluster (the navigation app's map with its maneuver card), and that picture
# goes on the cluster while Android Auto runs - on the cable, and with feature
# 02 also over Wi-Fi. Android Auto on the main screen stays as it is.
# The phone's maneuvers (arrow, distance, road; with Google Maps also lanes and
# the arrival line) go to the cluster's own navigation widget - TURNS in the
# config: 17 (the default), 15 or 0 (no maneuvers).
# With CarPlay the iPhone draws a second screen for the cluster (Apple Maps
# puts its map there), and that picture goes on the cluster the same way -
# CARPLAY in the config: 1 (the default) or 0 (CarPlay stays stock). A small
# library of ours in the CarPlay service offers the iPhone that screen and
# hands the pictures to a decoder of ours; CarPlay on the main screen stays as
# it is.
# How: a library of ours in the Android Auto service stands between the service
# and the phone (two protected sessions instead of one) and adds the cluster
# display to what the NAC offers the phone; a decoder and a display program of
# ours show what the phone sends. Nothing of the car's own certificate or key
# is read, copied or written; the keys made here are our own.
# Safe to run again (update / repair). Keeps your edited config
# (/opt/nac-unchained/features/06-aa-cluster-map/config) and the keys made at
# the first installation unless --reset.
# The base (a ready config of the folder bases/): run from a terminal the
# installer asks which - 1 = Base-Cirocco (the CIROCCO cluster: the picture in
# the upper 354 rows of the cluster's frame), 2 = Base-Visteon (a cluster that
# shows all 480 rows), just Enter = the config that is installed stays (the
# first time: Base-Cirocco). Without a terminal it does not ask and does as
# with just Enter (the folder bases/ is needed only when a base is asked for
# or named). base=NAME (or --base NAME) names the base and nothing is
# asked: cirocco, visteon, 1, 2, or a file name of bases/ without ".config"
# (base1, base2, base3 - the older looks). install-all.sh asks the question
# itself and hands the answer over in NACU_FEATURE_ANSWER. A base that is chosen
# REPLACES the installed config; a config that is none of the package's bases
# as they are (edited by hand) is kept next to it as config.before-base.
# Independent of every other NAC UNCHAINED feature - except 04: 04 and 06 both
# draw on the cluster, so only one of them can be installed (the user's
# decision, 21.11). Uninstall 04 first.
# Needs a reboot at the end (--no-reboot: do not ask): our library gets into
# the Android Auto service - the hook into the navigation, the CarPlay
# library into the CarPlay service - only when those services start.
# NACU_ROOT / NACU_TMP are only for tests on a PC (empty on the NAC);
# NACU06_ASK_BASE=1 makes the installer ask without a terminal (the tests).
# ============================================================================
R=${NACU_ROOT:-}
T=${NACU_TMP:-/tmp}
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
FEAT=$R/opt/nac-unchained/features/06-aa-cluster-map
BINS="libnacu06usb.so libnacu06dec.so nacu06-clustermap libnacu06nomap.so libnacu06nav.so libnacu06cpalt.so nacu06-cpdec"
RESET=0; ASK=1; PICK=""; PICKED=0; WANT=0
for a in "$@"; do
    if [ "$WANT" = 1 ]; then PICK=$a; PICKED=1; WANT=0; continue; fi
    case "$a" in
        --reset) RESET=1 ;;
        --no-reboot) ASK=0 ;;
        --base) WANT=1 ;;
        --base=*|base=*) PICK=${a#*=}; PICKED=1 ;;
    esac
done

say() { echo "[NAC UNCHAINED/06] $*"; }
die() { echo "[NAC UNCHAINED/06] ERROR: $*" >&2; exit 1; }
findcmd() {     # NAME -> its full path; $PATH first, then the NAC's own PATH ("command -v" does not exist in the NAC's shell)
    findcmd_ifs=$IFS; IFS=:
    for findcmd_dir in $PATH /bin /usr/bin /sbin /usr/sbin; do
        if [ -n "$findcmd_dir" ] && [ -f "$findcmd_dir/$1" ] && [ -x "$findcmd_dir/$1" ]; then
            IFS=$findcmd_ifs; echo "$findcmd_dir/$1"; return 0
        fi
    done
    IFS=$findcmd_ifs
    return 1
}
base_file() {   # NAME as it was typed (1, 2, cirocco, Base-Visteon, base3) -> the file of that base in the package; 1 = there is no such base
    bf_n=$(printf '%s\n' "$1" | sed 's/[^!-~]//g' | tr 'A-Z' 'a-z')
    case "$bf_n" in
        1) bf_n=cirocco ;;
        2) bf_n=visteon ;;
    esac
    case "$bf_n" in ""|*[!a-z0-9-]*) return 1 ;; esac       # letters, digits and "-" only: a name, never a path
    for bf_f in "$HERE/bases/$bf_n.config" "$HERE/bases/base-$bf_n.config"; do
        if [ -f "$bf_f" ]; then echo "$bf_f"; return 0; fi
    done
    return 1
}
makekeys() {    # DIR: our own authority and the key for our certificate, with the NAC's openssl command
    mk_d=$1
    OSSL=$(findcmd openssl) || { say "!! there is no openssl command here - the keys cannot be made"; return 1; }
    mk_tmp=$T/nacu06-install.$$
    rm -rf "$mk_tmp"; mkdir -p "$mk_tmp" || return 1
    # the certificate of the authority must say that it is one, or OpenSSL does not accept what it signs
    printf '[req]\ndistinguished_name = dn\nprompt = no\n[dn]\nO = NAC UNCHAINED\nCN = 06 link authority\n[v3_ca]\nbasicConstraints = critical,CA:TRUE\nsubjectKeyIdentifier = hash\n' > "$mk_tmp/cnf" || return 1
    say "making our own keys with $OSSL (two 2048-bit keys - up to half a minute)..."
    RANDFILE=$mk_tmp/rnd "$OSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -config "$mk_tmp/cnf" -extensions v3_ca \
        -keyout "$mk_tmp/nacu06-ca.key" -out "$mk_tmp/nacu06-ca.crt" > "$mk_tmp/out" 2>&1 &&
    RANDFILE=$mk_tmp/rnd "$OSSL" genrsa -out "$mk_tmp/nacu06-leaf.key" 2048 >> "$mk_tmp/out" 2>&1
    mk_rc=$?
    if [ "$mk_rc" != 0 ] || [ ! -s "$mk_tmp/nacu06-ca.crt" ] || [ ! -s "$mk_tmp/nacu06-ca.key" ] || [ ! -s "$mk_tmp/nacu06-leaf.key" ]; then
        say "!! the openssl command could not make the keys:"
        tail -n 6 "$mk_tmp/out" 2>/dev/null | sed 's/^/   /'
        rm -rf "$mk_tmp"
        return 1
    fi
    mkdir -p "$mk_d" && cp "$mk_tmp/nacu06-ca.crt" "$mk_tmp/nacu06-ca.key" "$mk_tmp/nacu06-leaf.key" "$mk_d/" || { rm -rf "$mk_tmp"; return 1; }
    rm -rf "$mk_tmp"
    # the Android Auto service does not run as root and must read them; they are keys of this feature only
    chmod 755 "$mk_d" && chmod 644 "$mk_d/nacu06-ca.crt" "$mk_d/nacu06-ca.key" "$mk_d/nacu06-leaf.key"
    say "our keys are in $mk_d ($("$OSSL" version 2>&1 | head -n 1))"
    return 0
}

[ -n "$R" ] || [ "$(id -u)" = 0 ] || die "run as root"
[ -f "$HERE/payload/feature-apply.sh" ] && [ -f "$HERE/payload/cluster-run.sh" ] || die "payload/ not found next to install.sh"
for b in $BINS; do
    [ -f "$HERE/bin/$b" ] || die "bin/$b missing"
done
[ "$WANT" = 0 ] || die "--base needs a name after it (cirocco or visteon) - nothing was changed"
[ -f "$ROOT/_framework/install-framework.sh" ] && [ -f "$ROOT/_framework/preload-sync.sh" ] ||
    die "_framework/ (with preload-sync.sh) not found - copy the whole NAC_UNCHAINED folder"
grep -q 'preload-order' "$ROOT/_framework/preload-sync.sh" ||
    die "_framework/preload-sync.sh is older than its version 2 (no order of the parts) - copy the whole current NAC_UNCHAINED folder"
[ -f "$R/usr/bin/conn_AndroidAutoProjection.out" ] && [ -f "$R/etc/systemd/system/oip-pi-androidauto.service" ] ||
    die "Android Auto service not found on this NAC"
# 04 and 06 are alternatives for the cluster (user's decision 21.11): both draw on it,
# so only one of them may be installed - the one exception to the independence rule
for f4 in "$R"/opt/nac-unchained/features/04-*; do
    [ -d "$f4" ] || continue
    say "!! feature 04 (${f4##*/}) is installed: 04 and 06 both draw on the cluster, only one of them can be installed."
    say "!! Uninstall 04 first (sh 04_Cluster_Nav_From_Phone/uninstall.sh) if you want 06 instead - nothing was changed."
    exit 1
done
# a bench test of 06 that is still running would fight with the installed feature until the reboot
for td in "$R/run/systemd/system/oip-pi-androidauto.service.d/zz-nacu06-usb.conf" "$R/run/systemd/system/oip-pi-androidauto.service.d/zz-nacu06-gate.conf" \
          "$R/run/systemd/system/oip-pi-androidauto.service.d/zz-nacu06-probe.conf" "$R/run/systemd/system/navapp.service.d/zz-nacu06-nomap-test.conf"; do
    [ -f "$td" ] || continue
    say "!! a bench test of 06 is running (${td##*/}) - stop it first (cable-try.sh stop / link-try.sh stop / probe.sh stop / nomap-try.sh stop). Nothing was changed."
    exit 1
done
# ... and so would the bench probe of the CarPlay map: its drop-in in /run comes after the shared list
# (the CarPlay service would load the probe's copy of the library), its decoder holds the socket ours needs
for td in "$R/run/systemd/system/oip-pi-dipo.service.d/zzz-nacu06-cpalt.conf" "$T/nacu06-cpdec.on"; do
    [ -f "$td" ] || continue
    say "!! the bench probe of the CarPlay map is running (${td##*/}) - stop it first (cpalt-try.sh stop, then cpdec-try.sh stop; iPhone unplugged). Nothing was changed."
    exit 1
done

# Which base becomes the config: the one named on the command line; else the answer install-all.sh
# hands over; else the question here (with a terminal; NACU06_ASK_BASE=1: without one too, for the
# tests); else none - the installed config stays (the first time: the package's config = Base-Cirocco)
BASEFILE=""
if [ "$PICKED" = 1 ]; then
    BASEFILE=$(base_file "$PICK") ||
        die "there is no base \"$PICK\" in $HERE/bases (cirocco, visteon, or a file name there without .config) - nothing was changed"
elif [ -n "${NACU_FEATURE_ANSWER:-}" ]; then
    BASEFILE=$(base_file "$NACU_FEATURE_ANSWER") ||
        die "there is no base \"$NACU_FEATURE_ANSWER\" (the answer handed over in NACU_FEATURE_ANSWER) in $HERE/bases - nothing was changed"
elif [ -t 0 ] || [ "${NACU06_ASK_BASE:-0}" = 1 ]; then
    [ -f "$HERE/bases/base-cirocco.config" ] && [ -f "$HERE/bases/base-visteon.config" ] ||
        die "bases/ (with base-cirocco.config and base-visteon.config) not found next to install.sh - copy the whole folder. Nothing was changed."
    KEEP=0
    [ "$RESET" = 0 ] && [ -f "$FEAT/config" ] && grep -q '^CONFIG_VERSION=2' "$FEAT/config" && KEEP=1
    echo
    say "Which instrument cluster does the car have? It decides the look of the picture on it (the base):"
    say "  1 = CIROCCO - the picture takes the upper 354 rows of the cluster's frame (Base-Cirocco)"
    say "  2 = Visteon - the picture takes all 480 rows (Base-Visteon; not tried on a car yet)"
    if [ "$KEEP" = 1 ]; then
        say "  just Enter = the settings that are installed now stay ($FEAT/config)"
        say "  (1 or 2 puts that base in place of them)"
    else
        say "  just Enter = 1"
    fi
    while :; do
        printf '[NAC UNCHAINED/06] 1, 2 or just Enter: '
        ans=""
        if read -r ans || [ -n "$ans" ]; then
            ans=$(printf '%s\n' "$ans" | sed 's/[^!-~]//g')      # over telnet the answer may arrive with a carriage return
        else
            echo                                                 # the end of the input: as just Enter
        fi
        case "$ans" in
            "") break ;;
            1|2) BASEFILE=$(base_file "$ans") || die "the base $ans is not in $HERE/bases - nothing was changed"
                 break ;;
            *) say "not 1, 2 or just Enter: $ans" ;;
        esac
    done
fi

sh "$ROOT/_framework/install-framework.sh" || die "framework install failed"

mkdir -p "$FEAT" || die "cannot make $FEAT"
for f in "$HERE"/payload/*; do
    n=$(basename "$f")
    [ "$n" = config ] && [ -n "$BASEFILE" ] && continue      # a base was chosen: it becomes the config, below
    if [ "$n" = config ] && [ -f "$FEAT/config" ] && [ "$RESET" = 0 ]; then
        if grep -q '^CONFIG_VERSION=2' "$FEAT/config"; then
            say "keeping your existing $FEAT/config (use --reset to overwrite)"; continue
        fi
        say "your $FEAT/config is from another version - replacing it"
    fi
    cp "$f" "$FEAT/$n" || die "cannot copy $n"
    sed -i 's/\r$//' "$FEAT/$n"      # Windows line endings break shell scripts and units
done
if [ -n "$BASEFILE" ]; then
    # the chosen base becomes the config. A config that is none of the package's bases as they are
    # (edited by hand, or of an older package) is kept next to it first
    cp "$BASEFILE" "$FEAT/config.new" && sed -i 's/\r$//' "$FEAT/config.new" || die "cannot copy ${BASEFILE##*/}"
    if [ -f "$FEAT/config" ] && ! cmp -s "$FEAT/config" "$FEAT/config.new"; then
        OURS=0
        for b in "$HERE"/bases/*.config; do
            cmp -s "$b" "$FEAT/config" && OURS=1
        done
        if [ "$OURS" = 0 ]; then
            cp "$FEAT/config" "$FEAT/config.before-base" || die "cannot keep your config as config.before-base"
            say "your settings so far are kept as $FEAT/config.before-base"
        fi
    fi
    mv -f "$FEAT/config.new" "$FEAT/config" || die "cannot write $FEAT/config"
    say "the settings are now the base ${BASEFILE##*/} of the package ($FEAT/config)"
fi
for b in $BINS; do
    cp "$HERE/bin/$b" "$FEAT/$b.new" && mv -f "$FEAT/$b.new" "$FEAT/$b" || die "cannot copy $b"
done
# the Android Auto service (user conaap) must read our library, the navigation
# (user stdOVIPuser) its hook and the CarPlay service (user concedc) its library;
# the programs run from here
chmod 755 "$FEAT" "$FEAT/feature-apply.sh" "$FEAT/cluster-run.sh" "$FEAT/libnacu06usb.so" "$FEAT/libnacu06dec.so" \
    "$FEAT/nacu06-clustermap" "$FEAT/libnacu06nomap.so" "$FEAT/libnacu06nav.so" "$FEAT/libnacu06cpalt.so" "$FEAT/nacu06-cpdec"
# the drop-in for the navigation is written by feature-apply.sh since its version 4: the file of version 1 is not used
rm -f "$FEAT/nacu06-nomap.conf"
rm -f "$FEAT/DISABLED"
say "feature files copied to $FEAT"

if [ "$RESET" = 1 ] || [ ! -s "$FEAT/keys/nacu06-ca.crt" ] || [ ! -s "$FEAT/keys/nacu06-ca.key" ] || [ ! -s "$FEAT/keys/nacu06-leaf.key" ]; then
    makekeys "$FEAT/keys" || say "!! without our keys Android Auto works as stock, with no cluster picture"
else
    say "keeping the keys made at an earlier installation ($FEAT/keys; --reset makes new ones)"
fi

sh "$FEAT/feature-apply.sh"; rc=$?
systemctl daemon-reload
sync
sh "$FEAT/feature-apply.sh" --status

if [ "$rc" != 0 ]; then
    say "!! NOT INSTALLED COMPLETELY - see the lines with !! above."
    say "!! Send this whole output. Undo the rest: sh 06_AA_Proxy_Cluster_Map/uninstall.sh"
    exit 1
fi
say "done. A REBOOT is needed: our library gets into the Android Auto service when it starts,"
say "and the hooks (no \"Area not mapped\" over our picture; the maneuvers) into the navigation when it starts,"
say "and the CarPlay library into the CarPlay service when it starts (CARPLAY in the config: 1 or 0)."
say "after the reboot: connect the phone, start Android Auto and a route in a navigation app:"
say "its picture for the cluster goes on the instrument cluster (in a view with a map),"
say "its maneuvers on the cluster's own navigation widget (TURNS in the config: 17, 15 or 0)."
say "With an iPhone: start CarPlay and Apple Maps - its map goes on the instrument cluster the same way."
say "Logs: /tmp/nacu06-usb.log, /tmp/nacu06-dec.log, /tmp/nacu06-clustermap.log, /tmp/nacu06-nav.log,"
say "      /tmp/nacu06-cpalt.log, /tmp/nacu06-cpdec.log (CarPlay); settings: $FEAT/config"
say "undo: sh 06_AA_Proxy_Cluster_Map/uninstall.sh"
[ "$ASK" = 1 ] || exit 0
printf "[NAC UNCHAINED/06] Reboot the NAC now? [y/N] "
read -r a
# over telnet the answer may arrive as "y" + carriage return: anything that starts with y counts
case "$a" in [yY]*) say "rebooting..."; sync; reboot ;; esac
exit 0
