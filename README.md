# Ordinario-IMSS

Base de datos final **`imss`** del proyecto IMSS (PostgreSQL 18, datos ficticios): 40 tablas, 38,184,456 filas y
1,079,371 derechohabientes, con sus llaves, índices, restricciones y disparadores.

Se instala solo con Docker: clonar, arrancar y conectarse.

## Antes de empezar

- **Git:** <https://git-scm.com/downloads>
- **Docker Desktop:** <https://www.docker.com/products/docker-desktop/> (en Linux basta Docker Engine con el plugin
  compose). Ábrelo y espera a que abajo a la izquierda diga **Engine running**.
- **10 GB libres** en el disco (en Windows, en `C:`): la base ocupa unos 7 GB dentro de Docker.

## Instalación

Abre una terminal: en Windows, **PowerShell** (menú Inicio → «PowerShell»); en Linux o Mac, la terminal. Copia y pega
**una línea a la vez**, presionando Enter después de cada una:

**1. Descarga el repositorio** (unos 700 MB):

```
git clone https://github.com/chamberstasis-arch/Ordinario-IMSS.git
```

**2. Entra a la carpeta.** Todos los comandos de `docker compose` se corren dentro de ella; fuera de ella dicen
`no configuration file provided: not found`.

```
cd Ordinario-IMSS
```

**3. Arranca la base** en segundo plano. Regresa en unos segundos:

```
docker compose up -d
```

**4. Mira el avance.** La primera vez restaura la base: **de 5 a 30 minutos**, según la computadora. Las líneas que
empiezan con `[IMSS]` dicen en qué paso va, y cada minuto cuánto lleva:

```
docker compose logs -f bd
```

Termina cuando aparece este recuadro. Entonces presiona **Ctrl+C** para salir de los mensajes: la base sigue
encendida.

```
[IMSS] ✓ Base «imss» lista. Conéctate desde DBeaver, pgAdmin, DataGrip o psql:
[IMSS]     servidor localhost · puerto 5433 · base imss · usuario imss · contraseña imss
```

Si en vez de eso aparece un recuadro con **✗ No se pudo dejar lista la base**, ese recuadro dice la causa y qué hacer
(ve también [Si algo sale mal](#si-algo-sale-mal)).

Los demás mensajes son de PostgreSQL y no hay que hacer nada con ellos. Si cierras esa ventana, la restauración sigue
por su cuenta; para volver a ver el avance corre otra vez `docker compose logs -f bd` dentro de la carpeta.

## Conectarse

| Dato | Valor |
|---|---|
| Servidor | `localhost` |
| Puerto | `5433` |
| Base | `imss` |
| Usuario | `imss` |
| Contraseña | `imss` |

- **DBeaver:** *Nueva conexión → PostgreSQL*, llena los datos de la tabla, *Probar conexión* y *Finalizar*. Las tablas
  están en `imss → Esquemas → public → Tablas`.
- **Desde la terminal, sin instalar nada:** `docker compose exec bd psql -U imss -d imss`.
- **Prueba rápida:** `SELECT count(*) FROM derechohabiente;` da `1079371`.

## Uso diario

Siempre dentro de la carpeta `Ordinario-IMSS`:

| Para | Comando |
|---|---|
| Apagar la base | `docker compose stop` |
| Volver a encenderla (al instante: ya no restaura) | `docker compose start` |
| Ver si está encendida | `docker compose ps` (dice `healthy` cuando está lista) |
| Ver los mensajes | `docker compose logs -f bd` (Ctrl+C para salir) |
| Borrar la base y empezar de cero | `docker compose down -v`, luego `docker compose up -d` |
| Traer una versión nueva del repositorio | `git pull`, `docker compose down -v`, luego `docker compose up -d` |

`docker compose down -v` borra la base de Docker y lo que le hayas cambiado; la carpeta `respaldo/` no se toca.
Después de reiniciar la computadora, abre Docker Desktop y corre `docker compose start`.

Si prefieres un solo comando que espere hasta que la base esté lista, sin ver el avance:
`docker compose up -d --wait`. Termina con `Healthy` si todo salió bien; si dice `exited (1)` o `unhealthy`, la causa
se ve con `docker compose logs bd`.

## Si algo sale mal

Lo primero es ver los mensajes: `docker compose logs bd`. Si hay un recuadro **✗ No se pudo dejar lista la base**, dice
la causa y qué hacer. Las causas más comunes:

- **`docker` no se reconoce, o «Cannot connect to the Docker daemon» / «error during connect»:** Docker Desktop no está
  instalado o no está abierto. Ábrelo, espera a que diga *Engine running* y repite el comando.
- **`no configuration file provided: not found`:** no estás en la carpeta. Corre `cd Ordinario-IMSS` y repite.
- **«port is already allocated» o «address already in use»:** el puerto 5433 está ocupado. Usa otro, por ejemplo el
  5434 (y conéctate a ese puerto):
  - PowerShell: `$env:IMSS_PUERTO="5434"`, luego `docker compose up -d`
  - CMD: `set IMSS_PUERTO=5434`, luego `docker compose up -d`
  - Linux o Mac: `IMSS_PUERTO=5434 docker compose up -d`
- **Sin espacio en disco:** libera al menos 10 GB en `C:` (o en el disco de Docker) y empieza de cero con
  `docker compose down -v` y `docker compose up -d`.
- **Sin memoria:** cierra otros programas, o en Docker Desktop → *Settings → Resources* sube la memoria a 4 GB o más.
  El script ya reintenta solo con menos memoria antes de rendirse.
- **Archivos de `respaldo/` dañados o incompletos:** borra la carpeta `Ordinario-IMSS`, vuelve a clonar y empieza de
  nuevo.
- **Se cortó a medias** (apagaste la computadora o cerraste Docker): corre `docker compose up -d` otra vez. La base se
  restaura con otro nombre y solo al final se llama `imss`, así que nunca queda una a medias: empieza de nuevo.

Si nada de eso lo resuelve, manda la salida completa de `docker compose logs bd` a quien te pasó la base.

## Qué hay en el repositorio

| Archivo | Para qué |
|---|---|
| `respaldo/` | La base: `pg_dump` en formato directorio. Los datos de `nota_medica` vienen en tres partes (`4523.dat.gz.parte1` a `parte3`) porque GitHub no admite archivos de más de 100 MB. |
| `compose.yaml` | Arranca PostgreSQL 18.7 (imagen oficial `postgres:18.7`) con `respaldo/` montado. |
| `docker/iniciar.sh` | Al arrancar, si la base `imss` no existe: revisa `respaldo/` contra `docker/respaldo.sha256`, lo copia dentro de Docker uniendo las partes, restaura con `pg_restore` y comprueba las 40 tablas y las 38,184,456 filas. |
| `docker/respaldo.sha256` | Huella sha256 de cada archivo de `respaldo/`, para detectar una descarga incompleta o dañada. |

## Sin Docker (con un PostgreSQL 17 o más ya instalado)

Une las partes de `nota_medica` y restaura con `pg_restore` (de la misma versión del servidor o más nueva):

- Linux o Mac:

  ```
  cat respaldo/4523.dat.gz.parte1 respaldo/4523.dat.gz.parte2 respaldo/4523.dat.gz.parte3 > respaldo/4523.dat.gz
  createdb -U postgres -E UTF8 -T template0 imss
  pg_restore -U postgres -d imss -j 4 --no-owner --no-privileges respaldo
  ```

- Windows (CMD, con la carpeta `bin` de PostgreSQL en el PATH):

  ```
  copy /b respaldo\4523.dat.gz.parte1 + respaldo\4523.dat.gz.parte2 + respaldo\4523.dat.gz.parte3 respaldo\4523.dat.gz
  createdb -U postgres -E UTF8 -T template0 imss
  pg_restore -U postgres -d imss -j 4 --no-owner --no-privileges respaldo
  ```

El archivo unido (`respaldo/4523.dat.gz`) queda fuera de git (`.gitignore`).
