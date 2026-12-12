# Ordinario-IMSS

Base de datos final **`imss`** del proyecto IMSS (PostgreSQL 18, datos ficticios): 40 tablas, 38,184,456 filas y
1,079,371 derechohabientes, con sus llaves, índices, restricciones y disparadores.

Se instala con Docker y sin nada más: clonar, levantar y conectarse.

## Instalación (Windows, Linux o Mac)

**Necesitas:** [Git](https://git-scm.com/downloads), [Docker Desktop](https://www.docker.com/products/docker-desktop/)
(en Linux basta Docker Engine con el plugin compose) y unos 10 GB libres.

1. Abre Docker Desktop y espera a que diga que está corriendo.
2. En una terminal (PowerShell, CMD o la de Linux/Mac):

   ```
   git clone https://github.com/chamberstasis-arch/Ordinario-IMSS.git
   cd Ordinario-IMSS
   docker compose up -d --wait
   ```

   La primera vez descarga PostgreSQL 18 y restaura la base: **de 5 a 30 minutos**, según la computadora. La terminal
   se queda esperando hasta que la base esté lista. Para ver el avance, en otra terminal en la misma carpeta:
   `docker compose logs -f`.

3. Cuando termine, conéctate:

   | Dato | Valor |
   |---|---|
   | Servidor | `localhost` |
   | Puerto | `5433` |
   | Base | `imss` |
   | Usuario | `imss` |
   | Contraseña | `imss` |

   En DBeaver: *Nueva conexión → PostgreSQL*, llena los datos de la tabla, *Probar conexión* y *Finalizar*. Las tablas
   están en `imss → Esquemas → public → Tablas`. Prueba rápida: `SELECT count(*) FROM derechohabiente;` da `1079371`.

   Desde la terminal, sin instalar nada: `docker compose exec bd psql -U imss -d imss`.

## Uso diario

| Para | Comando (en la carpeta del repositorio) |
|---|---|
| Apagar la base | `docker compose stop` |
| Volver a encenderla (al instante, ya no restaura) | `docker compose start` |
| Ver los mensajes del servidor | `docker compose logs -f` |
| Borrar la base y empezar de cero | `docker compose down -v` y luego `docker compose up -d --wait` |
| Traer una versión nueva del repositorio | `git pull`, `docker compose down -v` y `docker compose up -d --wait` |

`docker compose down -v` borra la base del contenedor y lo que le hayas cambiado; `respaldo/` no se toca.

## Si algo sale mal

- **`docker` no se reconoce, o «Cannot connect to the Docker daemon»:** Docker Desktop no está instalado o no está
  abierto. Ábrelo, espera a que diga que está corriendo y repite el comando.
- **«port is already allocated» o «address already in use»:** el puerto 5433 está ocupado. Usa otro, por ejemplo el
  5434, y conéctate a ese:
  - PowerShell: `$env:IMSS_PUERTO="5434"; docker compose up -d --wait`
  - CMD: `set IMSS_PUERTO=5434` y luego `docker compose up -d --wait`
  - Linux o Mac: `IMSS_PUERTO=5434 docker compose up -d --wait`
- **Se cortó a medias** (apagaste la computadora, cerraste Docker o falló la restauración): vuelve a correr
  `docker compose up -d --wait`. La base se restaura con otro nombre y solo al final se llama `imss`, así que nunca
  queda una a medias: el arranque siguiente empieza otra vez. Si sigue fallando, `docker compose down -v` y de nuevo.
- **«container is unhealthy»** o el comando se queda esperando: mira el error con `docker compose logs`.
- **Poco espacio:** la base ocupa unos 7 GB dentro de Docker. `docker system df` muestra cuánto usa Docker.

## Qué hay en el repositorio

| Archivo | Para qué |
|---|---|
| `respaldo/` | La base: `pg_dump` en formato directorio. Los datos de `nota_medica` vienen en tres partes (`4523.dat.gz.parte1` a `parte3`) porque GitHub no admite archivos de más de 100 MB. |
| `compose.yaml` | Levanta PostgreSQL 18 (imagen oficial `postgres:18`) con `respaldo/` montado. |
| `docker/iniciar.sh` | Al arrancar el contenedor, si la base `imss` no existe: une las partes, la restaura con `pg_restore` y comprueba que estén las 40 tablas y las 38,184,456 filas. |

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
