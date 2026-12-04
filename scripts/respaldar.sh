#!/bin/bash
# Respaldo de la base y de los reportes subidos (media/) en ~/respaldos.
# Guarda los de los últimos DIAS_RESPALDO días (30 por defecto) y borra los más antiguos.
# Lo corre cada noche repositorio-respaldo.timer (ver docs/guia-de-despliegue.md);
# también se puede correr a mano como el usuario repositorio.
set -euo pipefail
umask 077

cd "$(dirname "$0")/.."
DESTINO="${DESTINO_RESPALDO:-$HOME/respaldos}"
DIAS="${DIAS_RESPALDO:-30}"
FECHA="$(date +%F)"
mkdir -p "$DESTINO"
chmod 700 "$DESTINO"

# Los datos de conexión salen del mismo .env que usa la página.
eval "$(.venv/bin/python - <<'PY'
import shlex
from dotenv import dotenv_values
valores = dotenv_values('.env')
for variable, pg in [('DB_NAME', 'PGDATABASE'), ('DB_USER', 'PGUSER'), ('DB_PASSWORD', 'PGPASSWORD'),
                     ('DB_HOST', 'PGHOST'), ('DB_PORT', 'PGPORT')]:
    if valores.get(variable):
        print(f'export {pg}={shlex.quote(valores[variable])}')
PY
)"

if [ -n "${PGDATABASE:-}" ]; then
    pg_dump --format=custom --file="$DESTINO/base-$FECHA.dump"
else
    # sqlite3.backup saca una copia consistente aunque la página esté en uso.
    .venv/bin/python - "$DESTINO/base-$FECHA.sqlite3" <<'PY'
import sqlite3, sys
origen, destino = sqlite3.connect('db.sqlite3'), sqlite3.connect(sys.argv[1])
origen.backup(destino)
destino.close()
origen.close()
PY
fi

mkdir -p media
tar czf "$DESTINO/media-$FECHA.tar.gz" media

find "$DESTINO" -maxdepth 1 -type f \( -name 'base-*' -o -name 'media-*.tar.gz' \) -mtime +"$DIAS" -delete
echo "Respaldo listo en $DESTINO: base-$FECHA y media-$FECHA.tar.gz"
