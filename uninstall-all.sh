#!/bin/sh
set -eu
unset CDPATH
[ "$#" -eq 0 ] || { echo 'Запустите без аргументов.' >&2; exit 1; }
cd "$(dirname "$0")"
exec sh ./install-all.sh --undo
