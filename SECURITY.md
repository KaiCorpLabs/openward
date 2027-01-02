# Política de seguridad

Vaelik gestiona credenciales SSH, así que nos tomamos en serio cualquier vulnerabilidad, incluso en esta fase temprana.

## Cómo reportar

**No abras un issue público.** Usa el [reporte privado de vulnerabilidades de GitHub](https://docs.github.com/es/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability) de este repositorio (pestaña *Security* → *Report a vulnerability*).

Incluye, si puedes:
- la versión o el commit afectado;
- los pasos para reproducirlo;
- el impacto que esperas (lectura de secretos, ejecución de código, suplantación de un host…).

## Qué puedes esperar

- Acuse de recibo en un plazo de **3 días laborables**.
- Una primera evaluación en **10 días laborables**.
- Coordinación de la divulgación: publicamos el aviso cuando hay una corrección disponible, o a los 90 días si no la hay, salvo acuerdo distinto.
- Te mencionamos en el aviso si quieres.

**Si ya se está aprovechando, o crees que alguien ha alterado Vaelik o sus descargas, dilo en la primera línea.** Esos casos se miran en cuanto se leen y no esperan a los plazos de arriba: avisamos a los usuarios aunque no haya corrección y, si procede, a las autoridades ([procedimiento](docs/dev/avisos-de-vulnerabilidades.md)).

## Versiones con soporte

| Versión | Correcciones de seguridad |
|---|---|
| La última beta publicada (hoy, 0.5.0-beta.1.1) | Sí, en la beta siguiente |
| Las anteriores, incluidas las series 0.3 y 0.4 | No: [pasa a esta](docs/notas/v0.5.md#pasa-tus-datos) |

No hay versiones estables todavía, y las correcciones no se llevan a betas anteriores. Vaelik se llamaba OpenWard hasta la 0.4.0-beta.10: esta política cubre también esas versiones.

## Estado actual

Vaelik está en **beta** (0.5.0-beta.1.1) y **no tiene auditoría externa**. La arquitectura prevé una del núcleo criptográfico antes de lanzar la sincronización, que aún no existe: ningún dato sale del equipo hacia un servidor de Vaelik. El [modelo de amenazas](docs/THREAT_MODEL.md) dice qué protege Vaelik, de quién y con qué condiciones.

**El cifrado lo eliges tú.** Al crear un perfil, o al abrir uno de la 0.3, hay tres opciones ([contrato](spec/vault-onboarding-v1.md)):

| Opción | Qué protege |
|---|---|
| Contraseña maestra y kit de recuperación | Una copia del disco no basta para leer el vault. Lo abren la contraseña o el kit y, si lo activas, el desbloqueo del sistema. En Linux, el llavero puede hacerlo sin preguntar |
| Clave en el llavero del sistema | Una copia del disco tampoco basta, pero sí tu sesión del sistema abierta. Sin kit, perder el llavero es perder el vault |
| **Continuar sin cifrar** | Nada: quien pueda leer el perfil lo lee entero. Se puede cifrar después en **Ajustes → Seguridad** |

**Qué se cifra**, si eliges una de las dos primeras:

- El vault: hosts, grupos, identidades, claves de host de confianza, túneles, snippets y espacios de trabajo, además de los secretos ([formato](spec/vault-sqlite-v2.md), [claves](spec/keys-v1.md)).
- El historial de órdenes, las conexiones recientes y los registros y grabaciones de sesión ([formato](spec/protected-local-v1.md)).

**Qué no hace cambiar la contraseña o el kit.** No cambia las claves del vault: quien tenga una copia antigua, y la contraseña o el kit de entonces, puede leer también una reciente. Si crees que alguien ha entrado, empieza con un vault nuevo desde **Ajustes → Seguridad** y cambia en los servidores las claves y contraseñas que guardaba.

**Si algo está dañado.** Un registro del vault o un archivo local cifrado que no supera la comprobación se aparta: no se usa, no se borra y no se cambia, y lo demás se abre. Mientras haya registros apartados, Vaelik pregunta antes de confiar en una clave de host que no esté aceptada en la app, y las copias se hacen sin ellos y lo dicen. Una cabecera dañada sigue cerrando el vault ([registros](spec/vault-sqlite-v2.md#rows-set-aside), [archivos](spec/protected-local-v1.md#files-set-aside)).

**Qué secretos guarda.** Claves privadas SSH, contraseñas y frases de paso, solo cuando lo pides y solo en un vault cifrado: uno sin cifrar los rechaza. Por defecto las claves se usan desde su archivo y las contraseñas se preguntan. Los PIN y los códigos de un solo uso no se guardan nunca. De una clave de Secure Enclave o de una llave FIDO2 solo hay una referencia ([Secure Enclave](spec/secure-enclave-ssh-v1.md)).

**Qué queda fuera:**

- Los archivos de `~/.ssh`, que siguen con la protección que tengan, y `settings.json`, que no nombra hosts.
- Las copias temporales de los archivos remotos que abres, las descargas y lo que exportes en claro (JSON, claves, `.txt` y `.cast`). Las copias portables `.vaelik` sí van cifradas, y son tan fuertes como la contraseña: quien consiga una puede probar contraseñas sin conexión. Para lo que salga del equipo hay copias que solo abre el kit ([formato](spec/vault-backup-v1.md)).
- Las copias en claro que ya existieran del perfil: activar el cifrado no las alcanza.
- Las sesiones abiertas: bloquear oculta la app y olvida las claves del vault, pero las conexiones, transferencias y grabaciones en marcha continúan. También siguen en la memoria de la app, sin verse, lo ya leído para dibujarla (nombres, direcciones, usuarios, etiquetas, túneles y snippets con sus órdenes), el contenido de los terminales abiertos y lo que se estuviera editando. Lo que enseña o pide un secreto se cierra ([bloqueo](spec/vault-session-v1.md)).
- Un equipo comprometido, u otro programa con tus permisos mientras el vault está abierto.

**Sin validar en equipos reales.** Touch ID, Windows Hello y la firma con Secure Enclave están implementados y pendientes de su prueba física. La base para Android e iOS está en el repositorio y se prueba en emulador y simulador, no en teléfonos: no hay versión móvil publicada.
