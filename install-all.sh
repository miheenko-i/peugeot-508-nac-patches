#!/bin/sh
# Terminal menu for a single verified 508 package at a time.
set -eu
unset CDPATH
cd "$(dirname "$0")"
root=$(pwd -P)
die(){ printf 'STOP · %s\n' "$*" >&2; exit 1; }
choose(){
    case "$1" in
        1) id=06-cluster; title='Карта телефона в «Навигации» · 06 CIROCCO'
           pin=e8e3d9a41c3886f755ef5599e8089940113950f0bffee9c977680b51e57b6aaf ;;
        2) id=mini-map; title='Мини-карта в «Персональном» · нужен 06'
           pin=0c2c5edfcbb5d88643774580912b415cc82029a165d38974cea2188e026787a9 ;;
        3) id=drag; title='CarPlay · перемещение одним пальцем'
           pin=d0dfe4fcb0587b14f37ee074111d754f26c55986160a2b0d975a3ecfe39243d7 ;;
        4) id=pinch; title='CarPlay · щипок · нужны 1920×720 и перетаскивание'
           pin=30dc31e34e79be7198fff3906a2a95d99d959b24ed16af60940cfd648d4d3782 ;;
        *) die 'Выберите один номер от 1 до 4.' ;;
    esac
    src=$root/patches/$id
}

# Check the pinned digest directly. Some NAC shells have no command builtin.
check_manifest(){
    actual=$(sha256sum "$1") || return 1
    [ "${actual%% *}" = "$pin" ]
}

# Pin both the file list and its contents. Do not source scripts from a transfer.
verify_files() (
    set -eu
    [ -d "$1" ] && [ ! -L "$1" ] || exit 1
    cd "$1" || exit 1
    [ -f SHA256SUMS ] && [ ! -L SHA256SUMS ] || exit 1
    check_manifest SHA256SUMS || exit 1
    links=$(find . -type l -print) || exit 1
    [ -z "$links" ] || exit 1
    sha256sum -c SHA256SUMS >/dev/null || exit 1
)

inspect(){
    info=
    if ! info=$(sh "$src/run.sh" check 2>&1); then
        state=blocked
        label='недоступен'
        return
    fi
    case "$info" in
        *NO_LOCAL_BACKUP*) state=nobackup; label='установлен, нет копии для отката' ;;
        *'INSTALLED '*) state=installed; label='установлен' ;;
        *'READY '*) state=ready; label='готов к установке' ;;
        *) state=blocked; label='неизвестный ответ' ;;
    esac
}

read_line(){
    line=
    IFS= read -r line || exit 0
    cr=$(printf '\r')
    line=${line%"$cr"}
}

# Put only the selected and checked files in the private temp directory expected by run.sh.
stage_package(){
    grep -q '^tmpfs /tmp tmpfs rw,' /proc/mounts || die '/tmp недоступен.'
    work=$(mktemp -d /tmp/p508menu.XXXXXX) || die 'Не удалось создать временную папку.'
    case "$work" in /tmp/p508menu.??????) ;; *) die 'Неожиданный временный путь.' ;; esac
    trap 'cd / && rm -rf "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    cp "$src/SHA256SUMS" "$work/"
    check_manifest "$work/SHA256SUMS" || die 'Опись изменилась.'
    while read -r hash name; do
        case "$name" in */*) mkdir -p "$work/${name%/*}" ;; esac
        cp "$src/$name" "$work/$name"
    done < "$work/SHA256SUMS"
    verify_files "$work" || die 'Не удалось сверить временные файлы.'
    src=$work
}

# Keep a private recovery copy on the NAC, outside the boot-time feature scan.
# Never collect keys, accounts or logs. Do not copy the three unmodified 06 libraries.
backup() (
    set -eu
    umask 077
    grep -Eq '^[^ ]+ /opt ubifs rw,' /proc/mounts || die 'Раздел /opt недоступен для копии.'
    df -k /opt | awk 'END{exit !($4+0>12288)}' || die 'Мало места в /opt. Установка отменена.'
    parent=/opt/peugeot-508-backups
    [ ! -L "$parent" ] || die 'Папка копий является ссылкой.'
    if [ ! -d "$parent" ]; then mkdir "$parent"; fi
    # The Wave 4 image provides numeric ls output but no stat utility.
    meta=$(LC_ALL=C ls -ldn "$parent") || die 'Не удалось прочитать права папки копий.'
    printf '%s\n' "$meta" | awk 'END {exit !(NR == 1 && $1 == "drwx------" && $3 == "0")}' ||
        die 'Проверьте права папки копий.'
    b=$(mktemp -d "$parent/$id.XXXXXX")
    printf 'Копия на NAC · %s\n' "$b"
    cd /
    case "$id" in
        drag) set -- usr/lib/ovip/Conn/libCarPlayAL.so.1.0.0 ;;
        pinch) set -- usr/bin/conn_DigitalIPodOut ;;
        mini-map) set -- opt/nac-unchained/features/06-aa-cluster-map/config \
                          opt/nac-unchained/features/06-aa-cluster-map/cluster-run.sh \
                          opt/nac-unchained/features/06-aa-cluster-map/nacu06-clustermap ;;
        06-cluster)
            set --
            while read -r hash name; do
                case "$name" in etc/systemd/system/*) set -- "$@" "$name" ;; esac
            done < "$src/required.sha256"
            [ "$#" = 8 ] || die 'Список служб не совпал.'
            for name in opt/nac-unchained/boot-apply.sh opt/nac-unchained/preload-sync.sh \
                etc/systemd/system/nac-unchained.service \
                etc/systemd/system/oip-pi-androidauto.service.d/zz-nacu-preload.conf \
                etc/systemd/system/oip-pi-dipo.service.d/zz-nacu-preload.conf \
                etc/systemd/system/navapp.service.d/nacu06-nomap.conf; do
                if [ -e "$name" ] || [ -L "$name" ]; then
                    set -- "$@" "$name"
                else
                    printf 'ABSENT %s\n' "$name" >> "$b/state.txt"
                fi
            done
            link=etc/systemd/system/basic.target.wants/nac-unchained.service
            if [ -L "$link" ]; then
                [ "$(readlink "$link")" = ../nac-unchained.service ] || die 'Неизвестная ссылка службы.'
                printf 'LINK %s ../nac-unchained.service\n' "$link" >> "$b/state.txt"
            else
                [ ! -e "$link" ] || die 'Неизвестный путь службы.'
                printf 'ABSENT %s\n' "$link" >> "$b/state.txt"
            fi ;;
        *) exit 1 ;;
    esac
    for name in "$@"; do
        [ -f "$name" ] && [ ! -L "$name" ] || die "Проверьте файл $name."
        mkdir -p "$b/files/${name%/*}"
        sha256sum "$name" >> "$b/SHA256SUMS"
        cp -p "$name" "$b/files/$name"
    done
    sync
    (cd "$b/files" && sha256sum -c ../SHA256SUMS >/dev/null) || die 'Не удалось прочитать копию.'
    sha256sum -c "$b/SHA256SUMS" >/dev/null || die 'Оригиналы изменились.'
    printf 'Копия проверена.\n'
)

# Apply the same idle checks before the backup and after the wrapper has exited.
idle(){
    [ ! -e /run/prohibit_service_start ] && [ ! -d /sys/class/net/usb1 ] || return 1
    if [ -s /run/framerate-reduction.txt ] && grep -Eq '^(rvc|avr-hd|aap-hd)$' /run/framerate-reduction.txt; then return 1; fi
    bus=com.contiautomotive.cedc
    usb=$(/usr/bin/dbus-send --system --print-reply --reply-timeout=1800 --dest="$bus" /com/contiautomotive/cedc "$bus.ServiceControl.getCEDeviceList") || return 1
    echo "$usb" | grep -Eq '^[[:space:]]*int32 [01][[:space:]]*$' &&
    [ "$(echo "$usb" | grep -c string)" = 0 ] &&
    echo "$usb" | grep -Eq '^[[:space:]]*uint16 0[[:space:]]*$' || return 1
    [ ! -e /tmp/p508-package.lock ] || return 1
    grep -q '^ubi0_51 / ubifs ro,' /proc/mounts &&
    grep -q '^/dev/mmcblk1p2 /mnt/mmc_ovip ext4 ro,' /proc/mounts || return 1
}
can_restart(){
    [ -f /sbin/reboot ] && [ -x /sbin/reboot ]
}
restart_if_idle(){
    sync || return 1
    idle || return 1
    can_restart || return 1
    printf 'Запрашиваю перезапуск NAC. Дождитесь загрузки, затем проверьте экран.\n'
    /sbin/reboot
}

action=install
[ "$#" -le 1 ] || die 'Укажите одно действие.'
case "${1:-}" in
    '') ;;
    --undo) action=undo ;;
    --check) action=check ;;
    --verify) action=verify ;;
    *) die 'Доступны --check, --verify и --undo. Без параметров открывается меню.' ;;
esac
empty=$(sha256sum /dev/null) || die 'Не удалось запустить sha256sum. Проверьте, что вы в терминале NAC.'
[ "${empty%% *}" = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 ] ||
    die 'Ошибка самопроверки sha256sum. Установка остановлена.'
[ ! -L "$root/patches" ] || die 'Проверьте папку patches.'
for i in 1 2 3 4; do
    choose "$i"
    verify_files "$src" || die "Не совпали файлы $id. Заново скопируйте комплект в двоичном режиме."
done
echo 'NAC_508 v1.2.1'
echo 'Peugeot 508 · все четыре пакета проверены'
[ "$action" != verify ] || exit 0
[ "$(id -u)" = 0 ] && [ "$(uname -m)" = armv7l ] || die 'Меню запускают в терминале NAC с правами администратора.'
grep -Fxq 'BUILD_ID="NAC_SOC_SYS_44.07.33.32_NAC#1-230821"' /etc/os-release &&
grep -q WAVE_W4_NAC /etc/os-release || die 'Ожидается NAC Wave 4 с 44.07.33.32_NAC#1-230821.'
case "$action" in install) echo 'УСТАНОВКА' ;; undo) echo 'ОТКАТ' ;; check) echo 'ПРОВЕРКА' ;; esac
for i in 1 2 3 4; do
    choose "$i"
    inspect
    printf ' %s   %s  [%s]\n' "$i" "$title" "$label"
    if [ "$state" = blocked ]; then printf '%s\n' "$info" | tail -n 2; fi
done
[ "$action" != check ] || exit 0
echo ' 0   Выход      R   Откат      I   Установка'
printf 'Выберите один номер или действие > '
read_line
case "$line" in
    ''|0) exit 0 ;;
    r|R) exec sh "$root/install-all.sh" --undo ;;
    i|I) exec sh "$root/install-all.sh" ;;
    1|2|3|4) choose "$line" ;;
    *) die 'Выберите один номер. Массовой записи нет.' ;;
esac
inspect
case "$action/$state" in
    install/ready|undo/installed) ;;
    install/installed|install/nobackup) echo 'Уже установлен. Изменений нет.'; exit 0 ;;
    undo/ready) echo 'Пакет не установлен. Изменений нет.'; exit 0 ;;
    undo/nobackup) die 'Копия оригинала рядом с файлом отсутствует.' ;;
    *) printf '%s\n' "$info"; die 'Условия не выполнены. Проверьте требования пакета.' ;;
esac
case "$action/$id" in
    undo/06-cluster)
        [ ! -e /opt/nac-unchained/features/508-personal-map ] || die 'Сначала откатите мини-карту (2).'
        echo 'При удалении 06 стираются его настройки и локальные ключи.' ;;
    undo/drag)
        choose 4; inspect
        case "$state" in installed|nobackup) die 'Сначала откатите щипок (4).' ;; esac
        choose 3 ;;
esac
printf '\n%s · %s\n' "$action" "$title"
expected=P
case "$action/$id" in
    install/06-cluster)
        expected='P CIROCCO'
        echo 'Подтвердите тип CIROCCO по документации или диагностике.'
        echo '06 изменит службы навигации и проекций. Ключи Android Auto доступны другим программам NAC.' ;;
    install/mini-map)
        expected='P CIROCCO'
        echo 'Нужны CIROCCO и уже проверенная карта 06. Оставьте на щитке «Навигацию».' ;;
    install/pinch)
        expected='P 1920'
        echo 'Убедитесь, что сам CarPlay уже работает в 1920×720 и карта двигается одним пальцем.' ;;
esac
echo 'Нужны P, стояночный тормоз, стабильное питание, закрытый обзор и пустой USB машины.'
if [ "$id" != mini-map ]; then
    echo 'После изменения NAC перезапустится. Экран и связанные функции ненадолго отключатся.'
fi
printf 'Для подтверждения введите «%s» латиницей. Enter отменяет > ' "$expected"
read_line
[ "$line" = "$expected" ] || { echo 'Отменено.'; exit 0; }
idle || die 'Проверьте USB, обзор, занятость NAC и режим чтения разделов.'
if [ "$id" != mini-map ]; then
    can_restart || die 'Нет штатной команды перезапуска.'
fi
stage_package
inspect
case "$action/$state" in
    install/ready) backup ;;
    undo/installed) ;;
    *) die 'Состояние изменилось. Повторите проверку.' ;;
esac
printf 'Не отключайте питание. Выполняется %s.\n' "$action"
if result=$(sh "$src/run.sh" "$action" 2>&1); then
    printf '%s\n' "$result" | sed '/^Restart the NAC manually while parked[.]$/d'
else
    printf '%s\n' "$result" >&2
    die 'Операция прервана. Сохраните вывод. Не повторяйте запись вслепую.'
fi
if printf '%s\n' "$result" | grep -Eq '(^STOP|!!|NOT INSTALLED COMPLETELY)'; then
    die 'Проверьте предупреждение. Автоперезапуск отменён.'
fi
case "$id/$action" in
    mini-map/install) match='^OK mini-map$' ;;
    mini-map/undo) match='^OK undo ' ;;
    06-cluster/*) match="^OK $action 06$" ;;
    *) match="^OK $action [a-f0-9]{64}$" ;;
esac
printf '%s\n' "$result" | grep -Eq "$match" || die 'Изменение не подтверждено. Перезапуска не будет.'
inspect
case "$action/$state" in
    install/installed|undo/ready) ;;
    *) printf '%s\n' "$info"; die 'Повторная проверка не пройдена. Перезапуска не будет.' ;;
esac
if [ "$id" = mini-map ]; then
    echo 'Готово. Перезапуск не нужен. Проверьте переключение карты на щитке.'
else
    restart_if_idle || die 'Файлы изменены. Перезапуск не подтверждён. Проверьте состояние NAC.'
fi
