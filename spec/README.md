# Especificaciones

Aquí están los formatos de Vaelik, para que se puedan leer y revisar sin depender de nuestro código. Una prueba de la CI comprueba que los nombres que citan (los textos del cifrado y de las firmas, las cabeceras y los servicios del llavero) son los del código.

| Documento | Contenido |
|---|---|
| [envelope-v1.md](envelope-v1.md) | El sobre cifrado y firmado de cada ítem, y su texto en claro |
| [keys-v1.md](keys-v1.md) | Jerarquía de claves, registros binarios, contraseña, y qué usa cada clave |
| [vault-sqlite-v2.md](vault-sqlite-v2.md) | El archivo del vault: formatos 2, 3 y 4, migración y filas apartadas |
| [vault-session-v1.md](vault-session-v1.md) | Desbloqueo, bloqueo y factores del sistema |
| [vault-onboarding-v1.md](vault-onboarding-v1.md) | Las tres opciones al empezar y el modo con clave del llavero |
| [recovery-v1.md](recovery-v1.md) | Kit de recuperación, cambio de contraseña y paquete de cuenta |
| [protected-local-v1.md](protected-local-v1.md) | Secretos, historial, recientes y grabaciones cifrados |
| [vault-backup-v1.md](vault-backup-v1.md) | Copias `.vaelik` y JSON |
| [secure-enclave-ssh-v1.md](secure-enclave-ssh-v1.md) | Claves SSH del Secure Enclave |

Sin escribir todavía: los campos de cada tipo de ítem, que hoy solo están en [`vaelik-proto`](../core/crates/vaelik-proto/src/lib.rs); y el protocolo de sincronización y la API del servidor, que se acuerdan en [#62](https://github.com/hesperialabs/vaelik/issues/62). Los frames entre el núcleo y la interfaz no son un formato público; los describe [`frame.rs`](../core/crates/vaelik-term/src/frame.rs).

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
