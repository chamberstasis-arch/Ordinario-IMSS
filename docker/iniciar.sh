#!/usr/bin/env bash
# Punto de entrada del contenedor (lo indica compose.yaml). Arranca PostgreSQL 18 con el entrypoint de la imagen
# oficial y, si la base «imss» no existe (primer arranque, o uno anterior que no terminó), la restaura desde /respaldo
# (la carpeta respaldo/ del repositorio, montada de solo lectura).
#
# Se restaura con el nombre «imss_restaurando» y solo al final se renombra a «imss»: nadie ve una base a medias, y si
# algo falla el siguiente arranque empieza de nuevo. Los mensajes propios empiezan con «[IMSS]»; los demás son de
# PostgreSQL. Si algo falla, un recuadro dice la causa y qué hacer (docker compose logs bd).
set -Eeuo pipefail

BASE=imss
TEMPORAL=imss_restaurando
TABLAS=40
FILAS=38184456
OCUPA_GB=7                    # lo que ocupa la base ya restaurada
LIBRE_GB=9                    # mínimo libre para restaurar: la base, el registro de transacciones y nota_medica unida
SUMAS=/docker/respaldo.sha256 # sha256 de cada archivo de respaldo/
UNIDO=4523.dat.gz             # datos de nota_medica: GitHub no admite archivos de más de 100 MB, vienen en 3 partes
COPIA=/tmp/respaldo           # copia de respaldo/ con las partes ya unidas (/respaldo es de solo lectura)
DIARIO=/var/lib/postgresql/restauracion.log   # salida completa de pg_restore, dentro del volumen
REGISTRO=/tmp/servidor.log    # copia de los mensajes de PostgreSQL, para reconocer la causa si algo falla

imss() { printf '[IMSS] %s\n' "$*"; }
raya() { imss '════════════════════════════════════════════════════════════════════════'; }

# Recuadro de error con la causa y qué hacer: docker compose up -d --wait solo dice «exited (1)»
fallar() {
    local causa=$1 linea
    shift
    {
        raya
        imss "✗ No se pudo dejar lista la base «$BASE»."
        imss "  Causa: $causa"
        for linea in "$@"; do imss "  $linea"; done
        imss '  (Si estás viendo esto con «docker compose logs -f bd», sal con Ctrl+C.)'
        raya
    } >&2
}
DE_NUEVO=('Después vuelve a correr, en la carpeta del repositorio (una línea a la vez):'
          '    docker compose down -v'
          '    docker compose up -d'
          '    docker compose logs -f bd')

# Núcleos y memoria que Docker le da al contenedor (en Windows y Mac, los de la máquina virtual de Docker Desktop)
NUCLEOS=$(nproc)
MEMORIA_MB=$(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo)
if [ -r /sys/fs/cgroup/memory.max ] && [ "$(cat /sys/fs/cgroup/memory.max)" != max ]; then
    limite=$(( $(cat /sys/fs/cgroup/memory.max) / 1048576 ))
    if [ "$limite" -lt "$MEMORIA_MB" ]; then MEMORIA_MB=$limite; fi
fi
PROCESOS=$NUCLEOS             # procesos de pg_restore: hasta 4, menos si hay poca memoria
if [ "$PROCESOS" -gt 4 ]; then PROCESOS=4; fi
if [ "$MEMORIA_MB" -lt 3072 ] && [ "$PROCESOS" -gt 2 ]; then PROCESOS=2; fi
if [ "$MEMORIA_MB" -lt 1536 ]; then PROCESOS=1; fi

: > "$REGISTRO"
docker-entrypoint.sh "$@" > >(tee -a "$REGISTRO") 2>&1 &
servidor=$!
restauracion=
# Apaga PostgreSQL rápido y limpio (SIGINT). Si en un minuto no termina (puede atorarse si lo apagan mientras se
# recupera de una caída), lo apaga de inmediato (SIGQUIT) y, al último, a la fuerza
apagar() {
    local senal i
    for senal in INT QUIT KILL; do
        kill -"$senal" "$servidor" 2> /dev/null || break
        for i in $(seq 60); do
            if ! kill -0 "$servidor" 2> /dev/null; then break 2; fi
            sleep 1
        done
    done
    wait "$servidor" 2> /dev/null || true
}
# docker compose stop manda SIGTERM: se corta la restauración, si la hay, y PostgreSQL se apaga
detener() {
    if [ -n "$restauracion" ]; then kill -TERM "$restauracion" 2> /dev/null || true; fi
    apagar
    exit 0
}
trap detener INT TERM

# Al crear el volumen, la imagen oficial levanta un servidor provisional que solo escucha por socket; el definitivo
# escucha también por TCP
imss 'Arrancando PostgreSQL 18…'
until pg_isready -q -h 127.0.0.1 -p 5432 -U "$POSTGRES_USER" -d postgres; do
    if ! kill -0 "$servidor" 2> /dev/null; then
        estado=0
        wait "$servidor" || estado=$?
        fallar 'PostgreSQL no pudo arrancar (su error está justo arriba de este recuadro).' "${DE_NUEVO[@]}"
        exit "$(( estado == 0 ? 1 : estado ))"
    fi
    sleep 1
done

export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER="$POSTGRES_USER" PGOPTIONS='-c client_min_messages=warning'
consulta() { psql -XAtq -v ON_ERROR_STOP=1 -d "${2:-postgres}" -c "$1"; }
libre_gb() { df -Pk /var/lib/postgresql | awk 'NR == 2 {printf "%.1f", $4 / 1048576}'; }

autovacuum_normal() {
    consulta 'ALTER SYSTEM RESET autovacuum' > /dev/null
    consulta 'SELECT pg_reload_conf()' > /dev/null
}

listo() {
    raya
    imss "✓ Base «$BASE» lista. Conéctate desde DBeaver, pgAdmin, DataGrip o psql:"
    imss "    servidor localhost · puerto ${IMSS_PUERTO:-5433} · base $BASE · usuario $POSTGRES_USER · contraseña $POSTGRES_PASSWORD"
    imss '  Si estás viendo esto con «docker compose logs -f bd», ya puedes salir con Ctrl+C: la base sigue encendida.'
    raya
}

# Paso 1: que estén todos los archivos de respaldo/ tal como están en el repositorio
revisar_respaldo() {
    local salida malos
    if [ ! -e /respaldo/toc.dat ]; then
        fallar 'Docker no ve los archivos de la carpeta respaldo/.' \
               'Qué hacer: corre los comandos dentro de la carpeta Ordinario-IMSS (la que trae compose.yaml y respaldo/).' \
               'En Windows, si la carpeta está en otro disco o en OneDrive, cópiala a C:\Users\<tu usuario>\.' \
               "${DE_NUEVO[@]}"
        return 1
    fi
    if salida=$(cd /respaldo && sha256sum --quiet -c <(tr -d '\r' < "$SUMAS") 2>&1); then return 0; fi
    mapfile -t malos < <(printf '%s\n' "$salida" | grep -vE '^sha256sum:|WARNING' | head -n 8 | sed 's/^/    /')
    fallar 'faltan archivos de respaldo/ o están dañados (descarga incompleta o modificada):' "${malos[@]}" \
           'Qué hacer: borra la carpeta Ordinario-IMSS y vuelve a clonar el repositorio con git clone.' "${DE_NUEVO[@]}"
    return 1
}

# Paso 2: la copia de trabajo, con los archivos de respaldo/ y las partes de nota_medica unidas. Se copian, no se
# enlazan: pg_restore 18.7 rechaza un toc.dat que sea enlace simbólico («is not a regular file»)
armar_copia() {
    local f copiado=1
    rm -rf "$COPIA" && mkdir "$COPIA" || return 1
    for f in /respaldo/*; do
        case "$f" in *.parte[0-9]) continue ;; esac
        if [ "$(basename "$f")" = "$UNIDO" ]; then continue; fi    # uno unido a mano: se usa el de las partes
        if ! cp "$f" "$COPIA/"; then copiado=; break; fi
    done
    if [ -z "$copiado" ] || ! cat /respaldo/"$UNIDO".parte[0-9] > "$COPIA/$UNIDO"; then
        fallar 'no se pudo copiar respaldo/ dentro de Docker (casi siempre es falta de espacio en disco).' \
               'Qué hacer: libera espacio en el disco (en Windows, en C:).' "${DE_NUEVO[@]}"
        return 1
    fi
}

# Avance de pg_restore -v: una línea por tabla, una al empezar los índices, y los errores tal cual
avance() {
    local linea tabla n=0 indices=
    while IFS= read -r linea; do
        case "$linea" in
            *'processing data for table "public.'*)
                n=$(( n + 1 ))
                tabla=${linea#*\"public.}
                imss "  datos de ${tabla%\"*} ($n de $TABLAS)" ;;
            *'creating INDEX'* | *'creating CONSTRAINT'* | *'creating FK CONSTRAINT'* | *'creating TRIGGER'*)
                if [ -z "$indices" ]; then
                    indices=1
                    imss '  creando índices, llaves, restricciones y disparadores…'
                fi ;;
            *error:* | *ERROR:* | *FATAL:* | *PANIC:* | *warning:* | *DETAIL:* | *HINT:* | *'Command was:'*)
                printf '%.300s\n' "$linea" ;;
        esac
    done
}

# Una línea por minuto mientras restaura, para que se vea que sigue trabajando
latido() {
    local inicio=$SECONDS gb
    while sleep 60; do
        gb=$(consulta "SELECT round(pg_database_size('$TEMPORAL') / 1073741824.0, 1)" 2> /dev/null) || continue
        imss "  … $(( (SECONDS - inicio) / 60 )) min; la base ya ocupa $gb GB de unos $OCUPA_GB GB"
    done
}

# Paso 3: crea la base temporal y le restaura respaldo/ con $1 procesos. Se detiene en el primer error: el respaldo
# restaura sin ninguno, y así un disco lleno se avisa en ese momento y no tras media hora de errores en cadena
cargar() {
    local pulso estado=0
    : > "$DIARIO"
    consulta "DROP DATABASE IF EXISTS $TEMPORAL" > /dev/null &&
        consulta "CREATE DATABASE $TEMPORAL ENCODING 'UTF8' TEMPLATE template0" > /dev/null || return 1
    latido &
    pulso=$!
    pg_restore -v -d "$TEMPORAL" -j "$1" --no-owner --no-privileges --exit-on-error "$COPIA" 2>&1 |
        tee -a "$DIARIO" | avance ||
        estado=$?
    kill "$pulso" 2> /dev/null || true
    wait "$pulso" 2> /dev/null || true
    return "$estado"
}

# Tras una caída de PostgreSQL (por ejemplo, por falta de memoria) se reinicia solo: hay que esperarlo
esperar_servidor() {
    local i
    for i in $(seq 300); do
        if pg_isready -q -d postgres; then return 0; fi
        if ! kill -0 "$servidor" 2> /dev/null; then return 1; fi
        sleep 1
    done
    return 1
}

# La causa, por los mensajes de pg_restore y de PostgreSQL. En Docker Desktop, si se llena el disco de Windows, dentro
# se ve como error de entrada/salida o disco de solo lectura, no como disco lleno
sin_espacio() {
    grep -qsiE 'no space left|could not extend|disk quota|read-only file system|input/output error' "$DIARIO" "$REGISTRO" ||
        [ "$(df -Pk /var/lib/postgresql | awk 'NR == 2 {print $4}')" -lt 1048576 ]
}
sin_memoria() { grep -qsiE 'out of memory|terminated by signal 9|killed' "$DIARIO" "$REGISTRO"; }

restaurar() {
    set -Eeuo pipefail
    local inicio=$SECONDS libre tablas filas
    libre=$(libre_gb)
    imss "La base «$BASE» todavía no existe: se restaura desde respaldo/ (solo pasa la primera vez)."
    imss "  Docker le da a la base $NUCLEOS núcleos, $(awk -v m="$MEMORIA_MB" 'BEGIN {printf "%.1f", m / 1024}') GB de memoria y $libre GB libres de disco."

    imss 'Paso 1 de 4: revisando que respaldo/ esté completo…'
    revisar_respaldo || return 1
    if [ "${libre%.*}" -lt "$LIBRE_GB" ]; then
        fallar "Docker solo tiene $libre GB libres y para restaurar necesita unos $LIBRE_GB GB." \
               'Qué hacer: libera espacio en el disco (en Windows, en C:): borra archivos que no necesites, o en Docker' \
               'Desktop las imágenes y volúmenes que ya no uses (pestañas Images y Volumes).' "${DE_NUEVO[@]}"
        return 1
    fi

    imss 'Paso 2 de 4: copiando respaldo/ dentro de Docker y uniendo las 3 partes de nota_medica…'
    armar_copia || return 1
    # sin autovacuum mientras restaura: compite por el disco y sus «canceling autovacuum task» parecen errores
    consulta 'ALTER SYSTEM SET autovacuum = off' > /dev/null
    consulta 'SELECT pg_reload_conf()' > /dev/null

    imss "Paso 3 de 4: restaurando con $PROCESOS procesos; tarda de 5 a 30 minutos según la computadora…"
    if ! cargar "$PROCESOS"; then
        if sin_espacio && ! sin_memoria; then
            fallar 'Docker se quedó sin espacio en disco a media restauración.' \
                   "Qué hacer: libera al menos $LIBRE_GB GB en el disco (en Windows, en C:)." "${DE_NUEVO[@]}"
            return 1
        fi
        imss 'La restauración falló (el error está arriba). Se intenta otra vez con 1 proceso, que usa menos memoria…'
        : > "$REGISTRO"
        if ! esperar_servidor || ! cargar 1; then
            if sin_memoria; then
                fallar 'PostgreSQL se quedó sin memoria.' \
                       'Qué hacer: cierra otros programas, o en Docker Desktop → Settings → Resources sube la memoria a 4 GB o más.' \
                       "${DE_NUEVO[@]}"
            elif sin_espacio; then
                fallar 'Docker se quedó sin espacio en disco a media restauración.' \
                       "Qué hacer: libera al menos $LIBRE_GB GB en el disco (en Windows, en C:)." "${DE_NUEVO[@]}"
            else
                fallar 'pg_restore marcó errores; están arriba, en las líneas con «error:».' \
                       'Qué hacer: manda la salida de «docker compose logs bd» a quien te pasó la base.' "${DE_NUEVO[@]}"
            fi
            return 1
        fi
    fi
    rm -rf "$COPIA"

    imss "Paso 4 de 4: contando las filas de las $TABLAS tablas (deben ser 38,184,456; uno o dos minutos)…"
    tablas=$(consulta "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'" "$TEMPORAL")
    filas=$(consulta "SELECT sum((xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM public.%I', tablename),
                                                                    false, true, '')))[1]::text::bigint)
                        FROM pg_tables WHERE schemaname = 'public'" "$TEMPORAL")
    if [ "$tablas" != "$TABLAS" ] || [ "$filas" != "$FILAS" ]; then
        fallar "la base quedó incompleta: $tablas tablas y $filas filas (debían ser $TABLAS y $FILAS)." \
               'Qué hacer: manda la salida de «docker compose logs bd» a quien te pasó la base.' "${DE_NUEVO[@]}"
        return 1
    fi
    consulta "ALTER DATABASE $TEMPORAL RENAME TO $BASE" > /dev/null
    autovacuum_normal
    imss "  $tablas tablas y $filas filas: completa en $(( (SECONDS - inicio + 59) / 60 )) min."
}

if ! existe=$(consulta "SELECT 1 FROM pg_database WHERE datname = '$BASE'"); then
    fallar 'PostgreSQL arrancó pero no responde (el error está arriba).' "${DE_NUEVO[@]}"
    apagar
    exit 1
fi
if [ "$existe" = 1 ]; then
    imss "La base «$BASE» ya estaba restaurada."
    autovacuum_normal
else
    # en segundo plano para que docker compose stop no tenga que esperar a que termine
    restaurar &
    restauracion=$!
    if wait "$restauracion"; then
        restauracion=
    else
        apagar
        exit 1
    fi
fi
listo

wait "$servidor"
