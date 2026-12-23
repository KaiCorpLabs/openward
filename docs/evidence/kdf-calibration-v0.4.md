# Calibración KDF · v0.4

## Memoria antes que pasadas (23 de diciembre de 2026)

[SG-107](../plan/auditoria-0.4-hallazgos.md#sg-107), hito Q2. Sustituye al algoritmo
de noviembre, que se conserva más abajo.

**Qué cambia.** Antes se agotaban las 16 pasadas de 64 MiB para empezar a doblar la
memoria, y este equipo acababa en 128 MiB × 16. Con la misma espera caben 256 MiB × 8,
que cuestan a quien ataca el doble de memoria por intento. Ahora se toma la mayor
memoria cuya única pasada cabe en 1 s (tope de 256 MiB, 128 en móvil) y después se
ajustan las pasadas a 500–1000 ms, con objetivo 750. El suelo sigue en 64 MiB.

**Coste de cada configuración**, mediana de 5, Apple M5, macOS 27.2, Rust 1.99.0,
release (`cost_of_each_memory`):

| Pasadas | 64 MiB | 128 MiB | 256 MiB |
|---|---|---|---|
| 1 | 31 ms | 94 ms | 375 ms |
| 2 | 79 ms | 256 ms | 408 ms |
| 4 | 422 ms | 368 ms | 644 ms |
| 8 | 623 ms | 678 ms | 1262 ms |
| 16 | 854 ms | 1573 ms | sin medir: pasa de 2 GiB de trabajo |

**Límite de esta tabla:** el Mac estaba en uso, con un 66–69 % de CPU libre y otras
compilaciones y un emulador en marcha. El ruido se ve (64 MiB × 4 sale más caro que
128 MiB × 4), así que sirve para el orden de magnitud, no para comparar celdas vecinas.

**Lo que enseñó el ruido.** Ese día, una de cinco calibraciones se quedó en 256 MiB × 1,
373 ms, fuera del objetivo: una medida lenta descartaba para siempre todo lo que había
por encima. La carga solo puede alargar una medida, así que la que descarta algo por
lenta se hace ahora dos veces y vale la menor
(`one_slow_moment_does_not_rule_out_what_the_machine_can_do`). Después, **10 de 10
calibraciones** en el mismo Mac en uso (60–75 % libre) dieron 256 MiB, entre 3 y 7
pasadas y entre 500 y 979 ms.

**Vigencia.** Los parámetros ya no se quedan para siempre: tras desbloquear con
contraseña, y como mucho una vez por ejecución, si lo que ha tardado dice que el equipo
da para más se calibra en segundo plano y se vuelve a cerrar la misma caja, nunca con
menos memoria. Las reglas están en [keys-v1](../../spec/keys-v1.md).

**Sin medir:** Windows y Linux con este algoritmo, que mide la CI en cada PR, y ningún
teléfono.

## Corrección de noviembre

13 de noviembre de 2026. Seguimiento: [D8 #37](https://github.com/KaiCorpLabs/openward/issues/37).

### Regresión confirmada

La [CI de D8](https://github.com/KaiCorpLabs/openward/actions/runs/43323082739)
midió Windows en **1006,1 ms**, con 128 MiB y 16 pasadas. La calibración anterior
aceptaba cualquier medida >=500 ms, sin comprobar el extremo superior de 1 s.
Al agotar las pasadas de 64 MiB también duplicaba la memoria manteniendo las
pasadas, por lo que podía saltarse todo el intervalo buscado.

### Corrección

La calibración compartida por Windows, macOS y Linux busca una medida real
entre 500 y 1000 ms, con objetivo 750 ms. Los resultados rápidos y lentos acotan
las pasadas posibles de cada nivel de memoria. Se recalculan las pasadas
al aumentar memoria y se vuelve a medir; un exceso de tiempo reduce las
pasadas y se mide de nuevo. Nunca se devuelve una estimación como medida.

Se mantienen Argon2id v19, una lane, mínimo 64 MiB, máximo 256 MiB, 1–16 pasadas
y memoria×pasadas <= 2 GiB. La búsqueda no repite configuraciones y termina
tras un máximo de 12 medidas. Ante tiempos inestables o hardware que no pueda
cumplir con estos límites, devuelve su resultado medido más cercano al objetivo;
los errores de reserva/derivación se propagan. No reduce el suelo de seguridad
para hacer caber un equipo lento en el intervalo.

Esto afecta a nuevas altas y cambios de contraseña que llaman a `calibrate()`.
Los vaults existentes conservan los parámetros con los que se crearon; no hay
migración de formato ni modificación automática de sus credenciales.
Cambios de carga pueden alterar el tiempo de desbloqueo posterior.

### Pruebas y evidencia

Siete pruebas deterministas, sin esperas ni dependencias de la velocidad del
runner, cubren el salto de memoria de Windows, excesos de tiempo en ambos
niveles, extremos inclusivos, hardware lento/rápido, reloj de resolución nula,
ruido, agotamiento de las 12 medidas y propagación de errores.

La prueba release `calibrated_password_measurement` **falla** si el resultado
real queda fuera de 500–1000 ms. La CI la ejecuta en los tres sistemas, además
de las pruebas criptográficas, de vault, de app y de carga de 10.000 ítems.

Medición local de entonces, Apple M5 arm64/macOS 27.2, Rust 1.99.0:
**706,205375 ms, 128 MiB, 16 pasadas**. Es una medición de este equipo; no sustituye
la evidencia de Windows. Los resultados del commit final y el enlace de CI se
registran en #37 antes de cerrar su puerta KDF.

```sh
# Desde core/
cargo test --locked -p openward-crypto password::calibration::tests
cargo test --release --locked -p openward-crypto calibrated_password_measurement -- --ignored --nocapture
```

Las puertas de migración personal, recuperación independiente, semana de uso
y autenticación física siguen abiertas. Esta corrección no publica una release.
