# Ordinario-IMSS

Base de datos final `imss` (PostgreSQL, datos ficticios): 40 tablas, 38,184,456 filas, 1,079,371 derechohabientes.
`respaldo/` es un `pg_dump` en formato directorio; se restaura con PostgreSQL 17 o más.

GitHub no admite archivos de más de 100 MB, así que los datos de `nota_medica` vienen en tres partes. Antes de
restaurar hay que unirlas:

- Linux o Mac: `cat respaldo/4523.dat.gz.parte1 respaldo/4523.dat.gz.parte2 respaldo/4523.dat.gz.parte3 > respaldo/4523.dat.gz`
- Windows (cmd): `copy /b respaldo\4523.dat.gz.parte1 + respaldo\4523.dat.gz.parte2 + respaldo\4523.dat.gz.parte3 respaldo\4523.dat.gz`

Restaurar:

```
createdb -E UTF8 -T template0 imss
pg_restore -d imss -j 4 --no-owner --no-privileges respaldo
```
