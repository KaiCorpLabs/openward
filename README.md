# Vaelik

**Cliente SSH con SFTP, túneles y terminales persistentes. Funciona en local y sin cuenta.**

## Beta de escritorio 0.4.0-beta.10

La [build 40](docs/notas/v0.4.md) corrige fallos y no trae funciones nuevas. El más importante es de seguridad y está en todas las anteriores: con un byte que no fuera UTF-8 en `known_hosts`, la clave cambiada de un servidor podía pasar por la de uno nuevo. Mira [si te afectaba y qué hacer](docs/notas/v0.4.md#si-vienes-de-la-beta-9). Se puede volver a la beta 9. Si vienes de la beta 8, mira también [qué cambió en la beta 9](docs/notas/v0.4.md#si-vienes-de-la-beta-8): tus propias reglas de resaltado las lee ahora otro motor, y un registro de 8 MB o más ya no se copia como texto: la app ofrece exportarlo a un archivo. Si vienes de la beta 7 o de una anterior, mira también [qué cambió en la beta 8](docs/notas/v0.4.md#si-vienes-de-la-beta-7): una clave RSA puede dejar de entrar en un servidor antiguo, y las claves de llave de seguridad que piden el PIN hay que hacerlas de nuevo. [No se puede volver a la beta 5](docs/notas/v0.4.md#no-se-puede-volver-a-la-beta-5): un vault que protejas con esta versión, o al que le crees o cambies aquí la contraseña, no se abre con ella ni con las anteriores. Si usaste la beta 4 o una anterior, [revisa tus túneles](docs/notas/v0.4.md#revisa-tus-túneles): editar uno importado podía abrirlo a la red, y actualizar no corrige los que ya quedaron así. Consulta la [guía de prueba](docs/plan/prueba-v0.4.md) antes de migrar un perfil.

| Plataforma | Disponibilidad al 31 de diciembre de 2026 |
|---|---|
| macOS | [Tap de Homebrew](https://github.com/KaiCorpLabs/homebrew-tap), o el DMG de la [release](https://github.com/hesperialabs/vaelik/releases/tag/v0.4.0-beta.10). Vale para Apple Silicon e Intel. Va firmada ad hoc: macOS bloquea la primera apertura de cada versión. |
| Linux y Windows | En la [release](https://github.com/hesperialabs/vaelik/releases/tag/v0.4.0-beta.10): `.tar.gz` para Linux (x86_64 y arm64) y `.zip` para Windows x64. No llevan firma de desarrollador; se comprueban con `SHA256SUMS`. En Linux también se pueden compilar con `make package-linux`. |
| Android e iOS | El [cliente móvil](docs/plan/movil.md) está integrado. Faltan pruebas en dispositivos físicos, firma y distribución en tiendas. |

Vaelik se llamaba OpenWard hasta la 0.4.0-beta.10: las versiones publicadas llevan ese nombre y guardan los datos en otra carpeta, así que una copia compilada desde aquí no ve los de la app instalada.

> [!WARNING]
> Si eliges **Continuar sin cifrar**, quien tenga acceso al perfil podrá leer los datos. Puedes activar el cifrado después en **Ajustes → Seguridad**. Los perfiles cifrados conservan su método de desbloqueo.

> [!IMPORTANT]
> **Todos los derechos reservados.** El código es público para su lectura. Consulta [LICENSE](LICENSE) para conocer los permisos actuales y [LICENSING.md](LICENSING.md) para los planes de la edición Community.

## Principios

- **Uso local gratuito.** Puedes gestionar conexiones y trabajar sin registrarte en Vaelik.
- **Copias y recuperación.** El vault cifrado admite [copias portables](spec/vault-backup-v1.md). Guarda el kit de recuperación y una copia de los datos por separado. Las claves privadas de hardware permanecen en el dispositivo.
- **Sincronización entre equipos.** El servicio alojado con cifrado de extremo a extremo sigue en desarrollo. El precio acordado es de **4,99 €/mes o 49 €/año**, con **14 días de prueba sin tarjeta**. Los cobros siguen desactivados.
- **Sin telemetría por defecto.**

## Estado y hoja de ruta

| Fase | Contenido | Estado |
|---|---|---|
| 0 · Prototipos | Terminal, SSH, firma y sincronización | [Terminal](docs/spikes/S1-terminal.md), [SSH](docs/spikes/S2-ssh.md) y [algoritmo de sincronización](docs/spikes/S4-sync.md) probados en escritorio. Quedan pruebas móviles. |
| 1 · Cliente local | Escritorio sin cuenta | [Funciones implementadas](docs/plan/community.md#etapa-1--lo-básico-completo). Faltan pruebas manuales de hardware y uso prolongado. |
| 2 · Vault y sync | Cifrado, recuperación, sincronización de pago y móvil | El vault y la base móvil están integrados. Quedan la validación personal y la integración de cuentas, sincronización y pagos. [Plan de lanzamiento](docs/plan/lanzamiento.md) |
| 3 · Equipos e IA | Vaults compartidos, OIDC, servidor MCP, IA con tu propia clave o modelo local | — |
| 4 · Enterprise | SAML, SCIM, auditoría, grabación de sesiones, integraciones | — |

Detalle en [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

Estado actual, PR y criterios de cierre en el [backlog del proyecto](docs/plan/estado.md).

## Siempre gratis (borrador)

Al lanzar la Community está previsto ofrecer gratis y con código abierto el cliente local en todas las plataformas, el cifrado, la recuperación, las copias y la exportación. La lista solo podrá crecer.

El servicio de pago será la sincronización alojada. No se prevé almacenamiento propio ni un servidor autoalojable ([ADR-006](docs/adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)).

## Estructura

La [licencia actual](LICENSE) rige el repositorio. La última columna recoge las licencias propuestas para el lanzamiento de la Community.

| Ruta | Contenido actual | Licencia prevista |
|---|---|---|
| [`core/`](core/) | Núcleo Rust de terminal, conexiones y vault | GPL-3.0-only |
| [`app/`](app/) | App Flutter de escritorio, Android e iOS | GPL-3.0-only |
| [`spec/`](spec/) | Formatos del vault, sesiones, claves, copias y recuperación | CC-BY-4.0 |
| [`spikes/`](spikes/) | Prototipos de la fase 0; no es código de producto | GPL-3.0-only |
| [`docs/`](docs/) | Arquitectura, decisiones, planes y pruebas | CC-BY-4.0 |

El [ADR-010](docs/adr/ADR-010-monorepo-go-supabase.md) prevé incorporar a este repositorio un servidor mínimo en Go con Supabase gestionado. Su integración y las condiciones de publicación del servidor siguen pendientes.

## Desarrollo

Desde un clon recién hecho, `make setup` instala lo que el proyecto fija y dice qué más falta en la máquina:

- **Rust:** la versión de [`core/rust-toolchain.toml`](core/rust-toolchain.toml), con `rustup`.
- **Flutter:** la versión de [`.fvmrc`](.fvmrc), con [FVM](https://fvm.app) (`brew install fvm`); se usa como `fvm flutter …`.
- **Zig 0.17.1**, para el motor del terminal (`libghostty-vt`), que `make setup` compila la primera vez: `brew install zig`.
- **jq**, **podman** (o docker, para los servidores SSH de prueba) y, en macOS, **Xcode**.
- `cargo-deny`, `cargo-about` y `flutter_rust_bridge_codegen`, que instala `make setup` en sus versiones.

```bash
make setup    # las herramientas y libghostty-vt
make test     # pruebas del núcleo
make lint     # rustfmt + clippy en modo estricto
make ci       # opcional en macOS, para reproducir la CI en tu equipo
```

La app y sus pruebas, en [`app/README.md`](app/README.md).

## Contribuir y seguridad

- [CONTRIBUTING.md](CONTRIBUTING.md): cómo proponer cambios (DCO).
- [SECURITY.md](SECURITY.md): cómo reportar vulnerabilidades en privado.
