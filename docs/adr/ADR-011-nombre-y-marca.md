# ADR-011 — Nombre Vaelik, marca Hesperia Labs y apertura del código sin decidir

- **Estado:** aceptado (2026-12-31). Son decisiones del propietario, tomadas el 2026-12-30 y el 2026-12-31.
- **Fecha:** 2026-12-31.
- **Alcance:** nombre del producto, marca que lo publica, titular, identificadores, repositorio y lo que se dice sobre abrir el código. Corrige [ADR-007](ADR-007-licencias-y-contribuciones.md).

## Contexto

Hasta la 0.4.0-beta.10 el producto se llamaba OpenWard. Tres cosas no encajaban:

- **El nombre.** Ya lo usaban otros y su dominio no estaba libre. Además, «Open» anuncia un código abierto que no está decidido.
- **El titular.** La licencia y las aplicaciones deben identificar al titular de Vaelik y a su marca editorial, Hesperia Labs.
- **La promesa.** Las revisiones de noviembre de ADR-007 daban por hecho que el cliente saldría con GPL-3.0 al lanzar la Community, y la documentación lo repetía como un compromiso.

El cambio se hace antes de la primera versión estable, cuando afecta a menos gente. Después costaría más: un nombre acaba en la carpeta de datos, en el llavero del sistema, en las tiendas y dentro de los archivos.

## Decisión

1. **El producto se llama Vaelik.** Las versiones publicadas hasta la 0.4.0-beta.10 siguen siendo OpenWard, y los ADR, las notas y los planes anteriores conservan ese nombre. Donde un ADR anterior dice OpenWard, vale para Vaelik.
2. **La marca que lo publica es Hesperia Labs.** El titular de los derechos es la misma persona de antes y se escribe «José Manuel Cotarelo Linares (Hesperia Labs)» en [LICENSE](../../LICENSE), en [NOTICE](../../NOTICE) y en los datos de las apps.
3. **Identificador `com.hesperialabs.vaelik` en todas las plataformas.** En Windows la carpeta de datos no sale del identificador, sino del fabricante y el producto que declara el ejecutable: `%APPDATA%\Hesperia Labs\Vaelik`. Publicada la primera versión, nada de esto cambia: la app dejaría de encontrar los datos y las claves de la gente, y en las tiendas sería otra app.
4. **El repositorio es `hesperialabs/vaelik`.** La dirección anterior redirige mientras nadie cree otro repositorio con ese nombre.
5. **Los formatos de los datos llevan también el nombre nuevo.** Vaelik no abre lo que cifró la 0.4; la 0.5 lee sus copias en JSON. El detalle está en [spec](../../spec/README.md).
6. **Abrir el código no está decidido, y se deja de prometer.** Todos los derechos siguen reservados, como dice LICENSE. Si se abre algo, qué parte, cuándo y con qué licencia se decidirá aparte.

De ADR-007 y sus revisiones:

| Punto | Qué pasa con él |
|---|---|
| Todos los derechos reservados | Sigue, sin fecha de fin |
| Cliente con GPL-3.0 y `spec/` y `docs/` con CC-BY-4.0 al lanzar | Deja de ser un compromiso |
| Contribuciones de código de fuera | Siguen sin aceptarse. Si algún día se aceptan, con CLA |
| GPL y AGPL prohibidas en las dependencias del cliente | Sigue: obligarían a publicar el cliente entero con la misma licencia |
| Lista «Siempre gratis» | Sigue igual. Dice qué no se cobra, no que el código sea abierto |
| Registrar la marca antes del lanzamiento | Sigue, y la marca es «Vaelik» |

## Alternativas

| Alternativa | Ventaja | Por qué no |
|---|---|---|
| Seguir con OpenWard | No hay nada que migrar | Un nombre que ya usan otros es difícil de registrar y de encontrar |
| Cambiar solo el nombre visible | Los datos de la 0.4 se abrirían sin hacer nada | El nombre viejo quedaría para siempre en los identificadores, el llavero y los archivos, o habría que cambiarlo después con más usuarios |
| Mantener la promesa de GPL-3.0 hasta decidir | Firma gratis en Windows y F-Droid | Prometer algo que quizá no se cumpla es peor que no prometerlo |
| Decidir ya que el código será cerrado | Un mensaje sin matices | No hace falta para lanzar, y abrir después siempre se puede |

## Consecuencias

- **Vaelik es otra app para el sistema.** Se instala junto a OpenWard, con su propia carpeta de datos, y no lee ni borra la de OpenWard.
- **La firma de Windows habrá que pagarla.** SignPath solo firma gratis software con licencia OSI.
- **F-Droid queda fuera** mientras el cliente no sea software libre.
- **La confianza no se puede apoyar en que el cliente sea open source**, como hacía la [revisión del 2026-11-13 de ADR-006](ADR-006-servidor-open-core.md#revisión-del-2026-11-13). Se apoya en los formatos documentados, en el [modelo de amenazas](../THREAT_MODEL.md) y en la auditoría externa prevista antes de lanzar la sincronización.
- **El logotipo nuevo** va en su propio cambio y está en [assets/brand/vaelik](../../assets/brand/vaelik/README.md).
- **En Homebrew, Vaelik sale en el tap de Hesperia Labs,** `hesperialabs/tap` (decidido el 2027-01-01). El cask histórico de OpenWard quedó en la 0.4.0-beta.10.
- **Queda por decidir** la licencia y publicación del servidor, que [ADR-010](ADR-010-monorepo-go-supabase.md) dejó pendientes.

## Validación y revisión

- `check_old_name.py` impide en la CI que el nombre antiguo vuelva al código, y `test_identity.py`, que cambien el titular o la carpeta de datos de Windows sin querer.
- Con la primera versión de Vaelik, comprobar en un Windows que la carpeta creada es la del punto 3.
- Revisar el punto 6 antes de lanzar la Community, junto con la licencia del servidor.
