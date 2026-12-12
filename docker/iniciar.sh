#!/usr/bin/env bash
# Punto de entrada del contenedor. Arranca PostgreSQL 18 con el entrypoint de la imagen oficial y, si la base «imss»
# no existe (primer arranque, o uno anterior que no terminó), la restaura desde /respaldo (la carpeta respaldo/ del
# repositorio). Se restaura con el nombre «imss_restaurando» y se renombra al final: nadie ve una base a medias, y si
# algo falla no queda una «imss» incompleta (el siguiente arranque vuelve a empezar).
set -Eeuo pipefail

BASE=imss
TEMPORAL=imss_restaurando
TABLAS=40
FILAS=38184456
NUCLEOS=$(nproc); [ "$NUCLEOS" -gt 4 ] && NUCLEOS=4

docker-entrypoint.sh "$@" &
servidor=$!
restauracion=
# docker compose stop manda SIGTERM: se corta la restauración, si la hay, y PostgreSQL se apaga limpio
detener() {
    if [ -n "$restauracion" ]; then kill -TERM "$restauracion" 2> /dev/null || true; fi
    kill -INT "$servidor" 2> /dev/null || true
    wait "$servidor" || true
    exit 0
}
trap detener INT TERM

# Al crear el volumen, la imagen oficial levanta un servidor provisional que solo escucha por socket; el definitivo
# escucha también por TCP
until pg_isready -q -h 127.0.0.1 -p 5432 -U "$POSTGRES_USER" -d postgres; do
    if ! kill -0 "$servidor" 2> /dev/null; then wait "$servidor"; exit; fi
    sleep 1
done

export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER="$POSTGRES_USER" PGOPTIONS='-c client_min_messages=warning'
consulta() { psql -XAtq -v ON_ERROR_STOP=1 -d "${2:-postgres}" -c "$1"; }

restaurar() {
    set -Eeuo pipefail
    local inicio=$SECONDS
    echo "→ Restaurando la base «$BASE» desde respaldo/ con $NUCLEOS procesos (de 5 a 30 minutos según la computadora)…"
    # GitHub no admite archivos de más de 100 MB: los datos de nota_medica vienen en partes (.parte1, .parte2…).
    # /respaldo es de solo lectura: se arma una copia con enlaces a los archivos y las partes unidas.
    rm -rf /tmp/respaldo
    mkdir /tmp/respaldo
    for f in /respaldo/*; do
        case "$f" in *.parte[0-9]) continue ;; esac
        [ -e "$f.parte1" ] && continue                  # ya unido a mano: se vuelve a unir de sus partes
        ln -s "$f" /tmp/respaldo/
    done
    for primera in /respaldo/*.parte1; do
        [ -e "$primera" ] || continue
        cat "${primera%.parte1}".parte[0-9] > "/tmp/respaldo/$(basename "${primera%.parte1}")"
    done
    consulta "DROP DATABASE IF EXISTS $TEMPORAL" > /dev/null
    consulta "CREATE DATABASE $TEMPORAL ENCODING 'UTF8' TEMPLATE template0" > /dev/null
    pg_restore -d "$TEMPORAL" -j "$NUCLEOS" --no-owner --no-privileges /tmp/respaldo
    rm -rf /tmp/respaldo
    echo "→ Comprobando que llegaron todas las filas…"
    local tablas filas
    tablas=$(consulta "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'" "$TEMPORAL")
    filas=$(consulta "SELECT sum((xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM public.%I', tablename),
                                                                    false, true, '')))[1]::text::bigint)
                        FROM pg_tables WHERE schemaname = 'public'" "$TEMPORAL")
    if [ "$tablas" != "$TABLAS" ] || [ "$filas" != "$FILAS" ]; then
        echo "✗ La base quedó incompleta: $tablas tablas y $filas filas (se esperaban $TABLAS y $FILAS)." >&2
        return 1
    fi
    echo "  $tablas tablas, $filas filas: completa ($(( (SECONDS - inicio) / 60 )) min)"
    consulta "ALTER DATABASE $TEMPORAL RENAME TO $BASE" > /dev/null
}

if [ "$(consulta "SELECT 1 FROM pg_database WHERE datname = '$BASE'")" = 1 ]; then
    echo "La base «$BASE» ya está restaurada."
else
    # en segundo plano para que docker compose stop no tenga que esperar a que termine
    restaurar &
    restauracion=$!
    if wait "$restauracion"; then
        restauracion=
    else
        echo "✗ No se pudo restaurar la base «$BASE»: el detalle está arriba. Para empezar de cero:" \
             "docker compose down -v && docker compose up -d --wait" >&2
        kill -INT "$servidor"
        wait "$servidor" || true
        exit 1
    fi
fi

cat << FIN
✓ Base «$BASE» lista. Conéctate desde DBeaver, pgAdmin, DataGrip o psql:
    servidor localhost · puerto ${IMSS_PUERTO:-5433} · base $BASE · usuario $POSTGRES_USER · contraseña $POSTGRES_PASSWORD
FIN

wait "$servidor"
