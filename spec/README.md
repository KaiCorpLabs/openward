# Especificaciones

Aquí se documentarán los formatos públicos de Vaelik, para que cualquiera pueda leer, exportar o sincronizar sus datos sin depender de nuestro código:

| Documento | Contenido | Fase |
|---|---|---|
| `term-frame-v1.md` | Frames de damage entre el núcleo y la UI (hoy documentado en [`core/crates/vaelik-term/src/frame.rs`](../core/crates/vaelik-term/src/frame.rs)) | 0 |
| `vault-format.md` | Ítems, sobres cifrados y jerarquía de claves ([ADR-004](../docs/adr/ADR-004-vault-y-jerarquia-de-claves.md)) | 2 |
| `sync-protocol.md` | Registros por dispositivo, instantáneas y backends ([ADR-005](../docs/adr/ADR-005-sync-por-registros-de-dispositivo.md)) | 2 |
| `server-api.md` | API del servidor de sincronización | 2 |
| `export-format.md` | Exportación completa | 1 |

## Los nombres de la 0.4

Hasta la 0.4.0-beta.10, Vaelik se llamaba OpenWard, y ese nombre iba también dentro de los datos. En la 0.5 cambiaron todos a la vez. Lo demás de los formatos sigue igual, también sus números de versión:

| Qué | Hasta la 0.4 | Desde la 0.5 |
|---|---|---|
| Cabeceras de los registros, y el texto del kit | `OWVH`, `OWKB`, `OWLD`…, `OWRK1` | `VKVH`, `VKKB`, `VKLD`…, `VKRK1` |
| Textos del cifrado y de las firmas | `openward vault backup v1`… | `vaelik vault backup v1`… |
| Extensión de una copia cifrada | `.owvault` | `.vaelik` |
| `format` de una copia en JSON | `openward-vault` | `vaelik-vault` |
| Claves en el llavero del sistema | `dev.openward.….v1` | `com.hesperialabs.vaelik.….v1` |
| Sesiones de tmux y archivos a medias | `ow-…`, `.ow-…` | `vk-…`, `.vk-…` |

- **Lo que cifró la 0.4 no se abre:** ni el vault, ni sus copias, ni el historial o las grabaciones. Al dar con un vault o una copia de entonces, Vaelik dice de quién son y no los cambia. Un historial o una grabación que queden junto a un vault nuevo se [apartan](protected-local-v1.md#files-set-aside) como están.
- **Durante una versión, la 0.5, se leen las copias en JSON de la 0.4.** Es la forma de traer un vault cifrado: se exporta desde OpenWard (si no tiene contraseña, hay que ponérsela antes) y se restaura en Vaelik, que lo guarda ya con los nombres nuevos. También se aceptan los nombres de las sesiones de tmux que quedaron en un servidor, y se limpia la copia de una clave que un corte dejara a medias (`.ow-new`).
- **Un vault sin cifrar no lleva ninguno de esos nombres** y se abre como está.
- **Una clave del Secure Enclave creada por OpenWard se queda en el llavero de ese Mac.** Vaelik no la ve: su referencia se trata como la de otro equipo, y borrarla en Vaelik no borra la clave.

Donde estas especificaciones dicen «hasta la 0.4.0-beta.5» hablan de cómo son los registros de una versión, que no ha cambiado.

Licencia: la del resto del repositorio, con todos los derechos reservados ([LICENSE](../LICENSE)).
