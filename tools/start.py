#!/usr/bin/env python3
"""Desktop launcher for ONE verified Peugeot 508 package. Python 3.9+, standard library."""
import argparse
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
from datetime import datetime

# SHA256SUMS covers the full NAC payload, including its own README and run.sh.
# The desktop launcher itself is shipped next to it and never runs on the NAC.
MANIFESTS = {
    '06-cluster': '966b57cd7d7a95586de61749d5b6fb30db89e47e4424c6ae5a0acae5f94a6184',
    'mini-map': '8317429f071038f628796f3e8104a6e4988bde7fdaea7d9480a808dcacc20203',
    'drag': '3c5beff9943fd88bed89bddb30a8c172c0bc400e2d6fd0680cb62a45e68625c2',
    'pinch': 'ff626c08c8c130b7e5e7d1f3228bee761d71d0c93bd53c79093616ecb13cd09a',
}
NAMES = {
    '06-cluster': '06 · Навигация на щитке CIROCCO',
    'mini-map': 'Мини-карта в режиме «Персональный»',
    'drag': 'Перемещение карты одним пальцем в CarPlay',
    'pinch': 'Масштаб двумя пальцами в CarPlay 1920×720',
}
TOUCH = {
    'drag': ('usr/lib/ovip/Conn/libCarPlayAL.so.1.0.0', (
        'd413022b0a324ac14c890c90892cc3ba246786a1d2e7e36a366f03d4d7c18377',
        'bee05b72532eb83ebbb4a2a0097b5dc3705608d344df0ef757fead05923c9491')),
    'pinch': ('usr/bin/conn_DigitalIPodOut', (
        '69d412d314ab87daff427d3762b5f2eee8dd79769ed720070b70b877e6a65b85',)),
}
LINK = 'etc/systemd/system/basic.target.wants/nac-unchained.service'
EXTRA_06 = (
    'opt/nac-unchained/boot-apply.sh', 'opt/nac-unchained/preload-sync.sh',
    'etc/systemd/system/nac-unchained.service', LINK,
    'etc/systemd/system/oip-pi-androidauto.service.d/zz-nacu-preload.conf',
    'etc/systemd/system/oip-pi-dipo.service.d/zz-nacu-preload.conf',
    'etc/systemd/system/navapp.service.d/nacu06-nomap.conf',
)
# The standalone ZIPs also need this check before the first SSH transfer.
FIRMWARE = r"""# BEGIN NAC firmware check (tools/start.py). Treat os-release only as data.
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
# END NAC firmware check"""
GUARD = """set -eu
[ "$(id -u)" = 0 ] && [ "$(uname -m)" = armv7l ] &&
grep -q '^tmpfs /tmp tmpfs rw,' /proc/mounts || { echo 'STOP NAC / tmpfs' >&2; exit 10; }
""" + FIRMWARE + """
check_firmware || exit 10
"""
STAGE = r"""
d=$(mktemp -d /tmp/p508pc.XXXXXX)
case "$d" in /tmp/p508pc.??????) ;; *) exit 11;; esac
trap 'cd / && rm -rf "$d"' EXIT
cd "$d"
umask 022
tar -xf -
actual=$(sha256sum SHA256SUMS) || exit 12
[ "${actual%% *}" = '{pin}' ] || { echo 'STOP SHA256SUMS' >&2; exit 12; }
sha256sum -c SHA256SUMS >/dev/null
"""

# Only used for install/undo of 06 and the two CarPlay gestures.
# Never interpret an SSH disconnect as proof that a reboot succeeded.
AUTO = r"""
[ -f /sbin/reboot ] && [ -x /sbin/reboot ] || { echo 'STOP /sbin/reboot' >&2; exit 30; }
if result=$(sh ./run.sh {op}); then
    printf '%s\n' "$result" | sed '/^Restart the NAC manually while parked[.]$/d'
else
    printf '%s\n' "$result"
    exit 31
fi
if ! printf '%s\n' "$result" | grep -Eq '^OK {op} (06|[a-f0-9]{64})$'; then
    exit 0
fi
if printf '%s\n' "$result" | grep -Eq '(^STOP|!!|NOT INSTALLED COMPLETELY)'; then exit 32; fi
state=$(sh ./run.sh check) || { echo "$state"; exit 33; }
printf '%s\n' "$state" | grep -q '^{state} ' || exit 34
[ ! -e /run/prohibit_service_start ] && [ ! -d /sys/class/net/usb1 ] || exit 35
if [ -s /run/framerate-reduction.txt ] && grep -Eq '^(rvc|avr-hd|aap-hd)$' /run/framerate-reduction.txt; then exit 36; fi
bus=com.contiautomotive.cedc
usb=$(/usr/bin/dbus-send --system --print-reply --reply-timeout=1800 --dest="$bus" /com/contiautomotive/cedc "$bus.ServiceControl.getCEDeviceList") || exit 37
echo "$usb" | grep -Eq '^[[:space:]]*int32 [01][[:space:]]*$' &&
[ "$(echo "$usb" | grep -c string)" = 0 ] &&
echo "$usb" | grep -Eq '^[[:space:]]*uint16 0[[:space:]]*$' || exit 38
[ ! -e /tmp/p508-package.lock ] || exit 39
sync
grep -q '^ubi0_51 / ubifs ro,' /proc/mounts &&
grep -q '^/dev/mmcblk1p2 /mnt/mmc_ovip ext4 ro,' /proc/mounts || exit 40
[ -f /sbin/reboot ] && [ -x /sbin/reboot ] || exit 41
echo P508_REBOOT_REQUEST
/sbin/reboot || exit 42
echo P508_REBOOT_ACCEPTED
"""


def stage_script(module, action):
    require(action in ('check', 'install', 'undo'), 'Неизвестная операция')
    if module == 'mini-map' or action == 'check':
        body = 'sh ./run.sh ' + action
    else:
        after = 'INSTALLED' if action == 'install' else 'READY'
        body = AUTO.replace('{op}', action).replace('{state}', after)
    return STAGE.replace('{pin}', MANIFESTS[module]) + body + '\n'

def require(ok, why):
    if not ok:
        raise ValueError(why)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def manifest(data):
    rows = {}
    for line in data.decode('ascii').splitlines():
        digest, name = line.split('  ', 1)
        require(re.fullmatch('[0-9a-f]{64}', digest) and name not in rows
                and all(re.fullmatch('[A-Za-z0-9_][A-Za-z0-9_.-]*', s)
                        for s in name.split('/')), 'Ошибочная опись')
        rows[name] = digest
    return rows


def load_package(folder, choice=None):
    sums = (folder / 'SHA256SUMS').read_bytes()
    module = next((k for k, v in MANIFESTS.items() if v == sha(sums)), None)
    require(module and (choice is None or module == choice), 'Неизвестная версия пакета')
    files = {'SHA256SUMS': sums}
    for name, expected in manifest(sums).items():
        path = folder / name
        require(path.resolve() == path and path.is_file(), 'Проверьте путь ' + name)
        data = path.read_bytes()
        require(sha(data) == expected, 'Неверная сумма ' + name)
        files[name] = data
    return module, files


def pack(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as t:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mode = 0o755 if name.endswith('.sh') or name == 'package/map508' else 0o644
            t.addfile(info, io.BytesIO(data))
    return buf.getvalue()


def connection(host):
    require(re.fullmatch(r'(?:root@)?[a-zA-Z0-9][a-zA-Z0-9._-]{0,252}', host),
            'Нужен один настроенный SSH-алиас или root@адрес без опций')
    ssh = (Path(os.environ['SystemRoot']) / 'System32/OpenSSH/ssh.exe'
           if os.name == 'nt' else Path('/usr/bin/ssh'))
    require(ssh.is_file(), 'Не найден системный OpenSSH')
    opts = ['BatchMode=yes', 'StrictHostKeyChecking=yes', 'UpdateHostKeys=no',
            'ClearAllForwardings=yes', 'ForwardAgent=no', 'ForwardX11=no',
            'ConnectTimeout=10', 'ConnectionAttempts=1', 'ControlPath=none']
    argv = [str(ssh), '-T'] + [s for opt in opts for s in ('-o', opt)] + [host]

    def send(script, data=b''):
        # No write timeout or retry. A lost connection can leave state unknown.
        result = subprocess.run(argv + [GUARD + script], input=data, stdout=subprocess.PIPE)
        if result.returncode:
            if data and result.returncode == 255 and b'P508_REBOOT_ACCEPTED' in result.stdout.splitlines():
                return result.stdout
            if data and b'P508_REBOOT_REQUEST' in result.stdout.splitlines():
                raise RuntimeError('Запрос перезапуска отправлен, подтверждения нет. Не повторяйте запись. '
                                   'Дождитесь экрана и проверьте check.')
            if data and result.returncode in range(32, 43):
                print(result.stdout.decode('utf-8', errors='replace').strip())
                raise RuntimeError('Изменение записано, но автоперезапуск остановлен. Код %s. '
                                   'Сохраните вывод и проверьте состояние. Не повторяйте запись.' % result.returncode)
            if data:
                print(result.stdout.decode('utf-8', errors='replace').strip())
            raise RuntimeError('SSH или команда NAC завершилась с кодом %s. '
                               'Если шла запись, не повторяйте её вслепую.' % result.returncode)
        return result.stdout
    return send


def targets(module, files):
    if module in TOUCH:
        path, hashes = TOUCH[module]
        return {path: hashes}, ()
    required = {name: (digest,) for name, digest in manifest(files['required.sha256']).items()}
    return required, EXTRA_06 if module == '06-cluster' else ()


def read_backup(send, module, files):
    """Fetch only known application and service files. Never collect profiles or keys."""
    required, extra = targets(module, files)
    names = list(required) + list(extra)
    paths = ' '.join(names)
    listing = send('cd /\nfor f in ' + paths + r'''; do
  if [ -L "$f" ]; then
    [ "$f" = "etc/systemd/system/basic.target.wants/nac-unchained.service" ] &&
      [ "$(readlink "$f")" = "../nac-unchained.service" ] || exit 21
    echo "LINK  $f"
  elif [ -f "$f" ]; then sha256sum "$f"
  elif [ -e "$f" ]; then exit 22
  else echo "ABSENT  $f"; fi
done''')
    rows = [line.split('  ', 1) for line in listing.decode('ascii').splitlines()]
    require([row[-1] for row in rows] == names, 'Неполная опись копии')
    expect = {}
    for digest, name in rows:
        if name in required:
            require(digest in required[name], 'Изменился исходный файл ' + name)
        if digest != 'ABSENT':
            require((name == LINK and digest == 'LINK') or re.fullmatch('[0-9a-f]{64}', digest),
                    'Неизвестный формат копии')
            expect[name] = digest
    data = send('cd / && tar -cf - ' + ' '.join(expect))
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:') as t:
        require(t.getnames() == list(expect), 'Состав копии не совпадает с описью')
        for item in t:
            if item.name == LINK:
                require(item.issym() and item.linkname == '../nac-unchained.service',
                        'Неожиданная ссылка службы')
            else:
                require(item.isfile() and sha(t.extractfile(item).read()) == expect[item.name],
                        'Контрольная сумма копии не совпадает для ' + item.name)
    return data, listing


def save_backup(send, module, files, home):
    data, listing = read_backup(send, module, files)
    base = home / 'Peugeot-508-backups'
    require(not base.is_symlink(), 'Папка копий не должна быть ссылкой')
    base.mkdir(mode=0o700, exist_ok=True)
    prefix = datetime.now().strftime('%Y%m%d-%H%M%S-') + module + '-'
    folder = Path(tempfile.mkdtemp(prefix=prefix, dir=base))
    for name, raw in [('before.tar', data), ('files.txt', listing),
                      ('SHA256SUMS', (sha(data) + '  before.tar\n' + sha(listing) + '  files.txt\n').encode())]:
        path = folder / name
        with path.open('xb') as output:
            output.write(raw)
            output.flush()
            os.fsync(output.fileno())
        require(path.read_bytes() == raw, 'Не удалось проверить копию на диске')
    print('Копия проверена и сохранена в', folder)
    return folder


def invoke(send, module, archive, action):
    require(action in ('check', 'install', 'undo'), 'Неизвестная операция')
    reply = send(stage_script(module, action), archive)
    lines = reply.decode('utf-8', errors='replace').splitlines()
    print('\n'.join(lines))
    require(not any(line.startswith('STOP') for line in lines), 'Операция остановлена')
    states = {line.split()[0] for line in lines if line.startswith(('READY ', 'INSTALLED '))}
    if action != 'check':
        prefix = ('OK mini-map' if module == 'mini-map' and action == 'install'
                  else 'OK ' + action)
        if any(line == prefix or line.startswith(prefix + ' ') for line in lines):
            if module != 'mini-map':
                require('P508_REBOOT_ACCEPTED' in lines, 'Нет подтверждения запроса перезапуска. Проверьте состояние.')
            return 'OK'
    else:
        require(not any(line.startswith('OK ') for line in lines), 'Неожиданный ответ на check')
    require(len(states) == 1, 'Не удалось однозначно определить результат')
    return states.pop()


def handle(module, files, action, host, send, home, ask=input):
    payload = pack(files)
    if action in ('check', 'install'):
        state = invoke(send, module, payload, 'check')
        if action == 'check' or state == 'INSTALLED':
            if state == 'INSTALLED' and module != 'mini-map':
                print('Файлы уже установлены. Если после установки NAC ещё не перезапускали, сделайте это на стоянке.')
            print('ПРОВЕРКА · Эта проверка не требует перезапуска.')
            return
    require(action in ('install', 'undo'), 'Неизвестная операция')
    word = 'P'
    if action == 'install' and module in ('06-cluster', 'mini-map'):
        word = 'P CIROCCO'
        print('Убедитесь по документации или диагностике, что щиток CIROCCO.')
        if module == '06-cluster':
            print('06 работает со службами навигации и проекций. Локальные ключи Android Auto '
                  'могут читаться другими программами NAC. Проверьте резервные копии других модулей.')
    if action == 'install' and module == 'pinch':
        word = 'P 1920'
        print('Подтвердите действующий CarPlay 1920×720 и перетаскивание одним пальцем.')
    label = 'Установка' if action == 'install' else 'Откат'
    print(label, NAMES[module], 'на', host)
    print('Проверьте P, стояночный тормоз, стабильное питание, закрытый обзор и свободный USB. '
          'При обрыве питания может понадобиться сервис.')
    if module != 'mini-map':
        print('После изменения NAC автоматически перезапустится. Экран и связанные функции временно отключатся.')
    if ask('Для подтверждения введите «' + word + '» латиницей. Enter отменяет. ').strip() != word:
        print('Отменено. Запись не начата.')
        return
    if action == 'install':
        save_backup(send, module, files, home)
    print('Не отключайте питание и связь до завершения.', flush=True)
    state = invoke(send, module, payload, action)
    if state != 'OK':
        require((action, state) in (('undo', 'READY'), ('install', 'INSTALLED')),
                'Нет подтверждения операции. Проверьте состояние.')
        print('Целевое состояние уже было достигнуто.')
    elif module == 'mini-map':
        print('ГОТОВО · Перезагрузка не нужна. Проверьте переключение карты на стоянке.')
    else:
        print('ПЕРЕЗАПУСК NAC ЗАПРОШЕН · Дождитесь экрана, восстановите Wi-Fi и повторите check.')


def main():
    p = argparse.ArgumentParser(description='Peugeot 508 · один пакет за раз')
    p.add_argument('action', choices=['offline', 'check', 'install', 'undo'], nargs='?')
    p.add_argument('--package', choices=MANIFESTS, help='только для запуска из репозитория')
    args = p.parse_args()
    folder = Path(__file__).resolve().parent
    if args.package:
        folder = (folder.parent / 'patches' / args.package).resolve()
    module, files = load_package(folder, args.package)
    print(NAMES[module], '· файлы проверены')
    action = args.action
    if action is None:
        print('1  Проверить NAC\n2  Установить с копией\n3  Откатить\n0  Выйти')
        action = {'1': 'check', '2': 'install', '3': 'undo'}.get(input('Выбор > ').strip())
    if not action or action == 'offline':
        return
    host = input('SSH-алиас своей магнитолы или root@адрес > ').strip()
    handle(module, files, action, host, connection(host), Path.home())


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, ValueError, EOFError, tarfile.TarError, KeyboardInterrupt) as exc:
        print('STOP', str(exc) or 'Операция прервана. Проверьте состояние.', file=sys.stderr)
        sys.exit(1)
