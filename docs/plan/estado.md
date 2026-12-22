# Estado y backlog verificable

Revisión del **15 de diciembre de 2026** sobre [`dd7bca9`](https://github.com/KaiCorpLabs/openward/commit/dd7bca9432b5377f5e78405d655582df17d37bb2) de `main`. La beta de escritorio es **[0.4.0-beta.4+34](../../app/pubspec.yaml#L4)**. [Notas](../notas/v0.4.md) · [Guía de prueba](prueba-v0.4.md) · [Issues abiertas](https://github.com/KaiCorpLabs/openward/issues?q=is%3Aissue+is%3Aopen).

## Qué se puede probar

| Área | Evidencia y límites |
|---|---|
| Escritorio | Cliente local y vault, recuperación de sesiones [#85](https://github.com/KaiCorpLabs/openward/pull/85), elección del cifrado [#87](https://github.com/KaiCorpLabs/openward/pull/87) y reconexión con GNU Screen [#88](https://github.com/KaiCorpLabs/openward/pull/88). Quedan las pruebas personales y físicas de #37 y #33. |
| Android e iOS | [#69](https://github.com/KaiCorpLabs/openward/pull/69) incorporó la base móvil. La [matriz por plataforma](movil.md) recoge los resultados en simulador y emulador. Faltan pruebas en dispositivos reales, firma y distribución. |
| Integración continua | La [CI del 13 de diciembre](https://github.com/KaiCorpLabs/openward/actions/runs/49135295502) pasó 19 trabajos sobre [`dd7bca9`](https://github.com/KaiCorpLabs/openward/commit/dd7bca9432b5377f5e78405d655582df17d37bb2). Se omitió la creación del borrador de release. La [ejecución programada del día 14](https://github.com/KaiCorpLabs/openward/actions/runs/49401653753) registró en su primer intento una descarga incompleta del NDK y cinco cancelaciones por falta de capacidad en macOS. |
| Servicio alojado | El motor de sincronización, el servidor Go, la interfaz de cuenta y el cobro siguen fuera de `main`. Las pruebas locales anteriores se detallan abajo. |

## Procedencia de la beta 4

- **macOS.** El [tap de Homebrew](https://github.com/KaiCorpLabs/homebrew-tap/releases/tag/openward-v0.4.0-beta.4) distribuye un DMG compilado desde [`d547cc7`](https://github.com/KaiCorpLabs/openward/commit/d547cc7ef9d11d6bc878238059324008552087a1) con [esta ejecución de CI](https://github.com/KaiCorpLabs/openward/actions/runs/48721405337). El SHA-256 del paquete local coincide con el adjunto publicado y con el [cask](https://github.com/KaiCorpLabs/homebrew-tap/blob/main/Casks/openward.rb).
- **Etiqueta.** [`v0.4.0-beta.4`](https://github.com/KaiCorpLabs/openward/tree/v0.4.0-beta.4) apunta hoy a [`f154aae`](https://github.com/KaiCorpLabs/openward/commit/f154aae93c3ed4d3bc5b015c880eec2afe922f45). Al comparar ambos árboles solo cambian siete archivos bajo `docs/`. El commit del DMG sigue siendo `d547cc7`. Entre la etiqueta actual y [`dd7bca9`](https://github.com/KaiCorpLabs/openward/commit/dd7bca9432b5377f5e78405d655582df17d37bb2) solo cambió la CI de Android en [#89](https://github.com/KaiCorpLabs/openward/pull/89).
- **Paquetes de prueba.** Cada CI de `main`, también la de los lunes, deja paquetes de Linux, Windows y macOS durante 14 días. Los más recientes están en la [última ejecución correcta](https://github.com/KaiCorpLabs/openward/actions/workflows/ci.yml?query=branch%3Amain+is%3Asuccess) y hace falta una sesión de GitHub para bajarlos. En [Releases de OpenWard](https://github.com/KaiCorpLabs/openward/releases) los 28 registros revisados son borradores de las series 0.2 y 0.3. El paquete público de macOS se aloja en el repositorio del tap.

## Trabajo pendiente de integración

El [ADR-010](../adr/ADR-010-monorepo-go-supabase.md) recoge las decisiones sobre Go y Supabase gestionado. El precio acordado es de 4,99 €/mes o 49 €/año, con 14 días sin tarjeta. El servicio de pago sigue sin abrirse.

La revisión de noviembre documentó pruebas en copias aisladas del motor, el servidor, las suscripciones y la interfaz, incluida una conexión de lectura a Supabase con TLS. También registró 11 tablas privadas con RLS y un helper de sesión. El último ensayo de autenticación se detuvo antes de validar el ciclo de sesión. En diciembre no se repitieron esas pruebas ni se verificó el entorno alojado.

El primer paso de [#62](https://github.com/KaiCorpLabs/openward/issues/62) es acordar el contrato de cuenta, alta de dispositivos, recuperación y revocación. Después hay que integrar motor y servidor, probar la separación entre cuentas, el cobro y la restauración del servicio, y reunir la evidencia que pide el [plan de lanzamiento](lanzamiento.md).

## Evidencia histórica del cliente

Los resultados de noviembre corresponden a los commits y paquetes de cada prueba. Para la beta 4, véase la [procedencia actual](#procedencia-de-la-beta-4).

| Área | Estado y evidencia |
|---|---|
| Post-v0.4 (#71, #77) | [#71](https://github.com/KaiCorpLabs/openward/pull/71) (20-11-2026) reconcilia el roadmap con el monorepo Go mínimo y Supabase gestionado ([ADR-010](../adr/ADR-010-monorepo-go-supabase.md)). [#77](https://github.com/KaiCorpLabs/openward/pull/77) (22-11-2026) integra [#72](https://github.com/KaiCorpLabs/openward/pull/72)–[#74](https://github.com/KaiCorpLabs/openward/pull/74) y [#76](https://github.com/KaiCorpLabs/openward/pull/76) (`rand`, `nix`, `rusqlite`), añade excepción `RUSTSEC-2026-0543` en `core/deny.toml` y migra `libghostty-vt` a ABI 1.0 (`9ad3c422`) y Zig 0.17.1. |
| Integración | D3: [#45](https://github.com/KaiCorpLabs/openward/pull/45) y [#52](https://github.com/KaiCorpLabs/openward/pull/52); D4: [#53](https://github.com/KaiCorpLabs/openward/pull/53); D5: [#54](https://github.com/KaiCorpLabs/openward/pull/54); D6: [#55](https://github.com/KaiCorpLabs/openward/pull/55); D7: [#56](https://github.com/KaiCorpLabs/openward/pull/56); D8: [#57](https://github.com/KaiCorpLabs/openward/pull/57); KDF: [#58](https://github.com/KaiCorpLabs/openward/pull/58), fusionadas. [CI de `main a9bc431`](https://github.com/KaiCorpLabs/openward/actions/runs/43397490475): 19 trabajos correctos y borrador de release omitido. Cada fusión posterior exige revisión exacta probada y actualización local por avance rápido. |
| Dependencias (13-11-2026) | Integración conjunta de [#46](https://github.com/KaiCorpLabs/openward/pull/46)–[#51](https://github.com/KaiCorpLabs/openward/pull/51) sobre `main a9bc431`, conservando sus commits: encoding_rs, flate2, uuid, libc/serde_json del benchmark y Riverpod 3.5.0. Lockfile de Flutter corregido al SDK fijado (`test_api 0.7.12`); CI, CI local y empaquetado Linux exigen `--enforce-lockfile`. Fusión sujeta a CI completa del árbol combinado. |
| CI de Mosh | [#26](https://github.com/KaiCorpLabs/openward/pull/26) fusionada con 19 trabajos correctos. La CI posterior encontró un aviso transitorio durante conexiones válidas; [#44](https://github.com/KaiCorpLabs/openward/pull/44) lo reproduce por PTY y cambia el fallback al diagnóstico final de fallo de handshake. Once casos focalizados y las conexiones UDP/SSH reales forman la puerta. |
| Beta de noviembre | D8 preparó `0.4.0-beta.1+31` con su [medición local](../evidence/v0.4-beta1.md). La beta anterior, `0.3.4-beta.4+30`, se preparó en [#27](https://github.com/KaiCorpLabs/openward/pull/27) y quedó en borrador con cuatro paquetes, sumas de verificación y procedencia. |
| Distribución en noviembre | La etiqueta `v0.3.4-beta.4` incluía S2 y la corrección final de Mosh. El borrador era anterior a D3 y el cask seguía entonces en `0.3.4-beta.3`. |
| Seguridad | S0/S1 integrados. Cuatro correcciones de S2, con sus puertas de CI y fusión, en [#28](https://github.com/KaiCorpLabs/openward/pull/28), [#29](https://github.com/KaiCorpLabs/openward/pull/29), [#30](https://github.com/KaiCorpLabs/openward/pull/30) y [#31](https://github.com/KaiCorpLabs/openward/pull/31). [Seguimiento y límites](seguridad-0.3.3.md#seguimiento-de-s2). |
| v0.4 | D0–D2 completados y ADR-004/005 aceptados. D3 implementa sobres, jerarquía/Argon2id y migración del backend Rust, con pruebas de recuperación y formato documentado. [#43](https://github.com/KaiCorpLabs/openward/pull/43), [#45](https://github.com/KaiCorpLabs/openward/pull/45) y #32 conservan la evidencia. D4 añade alta optativa, desbloqueo y bloqueo ([#53](https://github.com/KaiCorpLabs/openward/pull/53)). D5 completa el kit con QR/PDF, la regeneración, el cambio de contraseña y el paquete de cuenta protegido por contraseña+kit ([#54](https://github.com/KaiCorpLabs/openward/pull/54)); D6 añade secretos optativos y datos locales cifrados ([contrato y pruebas](../../spec/protected-local-v1.md)); D7 implementa las copias portables y la restauración segura ([formato y guía](../../spec/vault-backup-v1.md)); D8 prepara onboarding obligatorio/«Más tarde», Ajustes y `0.4.0-beta.1+31` ([guía](prueba-v0.4.md)); #37 conserva las puertas humanas y #33 las físicas/visuales. |
| Móvil | Base Android/iOS integrada por [#69](https://github.com/KaiCorpLabs/openward/pull/69) para [#68](https://github.com/KaiCorpLabs/openward/issues/68): la misma app, el núcleo para los cuatro destinos móviles, Keychain/Keystore, interfaz de teléfono y pruebas en simulador y emulador ([plan, paridad y límites](movil.md)). Puertas S1.2/S2/S3/S5 en dispositivos reales, firma y tiendas pendientes. |
| Uso real | Etapa 1 implementada; pruebas con hardware y dos semanas de uso pendientes. CI no las sustituye. |

## Hito v0.4

[Milestone v0.4](https://github.com/KaiCorpLabs/openward/milestone/1).
Cada issue contiene una lista comprobable y depende de los anteriores cuando
corresponde. Cerrar una PR parcial no cierra automáticamente su hito.

| Trabajo | Seguimiento | Puerta principal |
|---|---|---|
| D3: núcleo y migración | [#32](https://github.com/KaiCorpLabs/openward/issues/32) | Implementado: sobres v1, vectores/interoperabilidad, jerarquía/KDF y migración verificada; [formato y pruebas](../../spec/vault-sqlite-v2.md). |
| D4: desbloqueo/bloqueo | [#33](https://github.com/KaiCorpLabs/openward/issues/33) | Sesión/FFI/alta optativa implementadas y validadas en los tres sistemas en #53; [evidencia y límites](../../spec/vault-session-v1.md). Firma SSH P-256 no exportable implementada: alta con prueba de firma, referencia pública en el vault, bloqueo/cancelación y rechazo de exportación ([contrato y pruebas](../../spec/secure-enclave-ssh-v1.md)). Maquetas y autenticación física con el bundle real pendientes. |
| D5: recuperación | [#34](https://github.com/KaiCorpLabs/openward/issues/34) | Implementado en #54: kit obligatorio al cifrar, QR/PDF, regeneración y cambio de contraseña con autorización, paquete de cuenta D0-1 y recuperación de la misma copia cifrada en Linux/macOS/Windows; [contrato, pruebas y límites](../../spec/recovery-v1.md). |
| D6: secretos y sesiones | [#35](https://github.com/KaiCorpLabs/openward/issues/35) | Implementado: claves privadas y credenciales con consentimiento; historial, recientes y grabaciones cifrados, migración y bloqueo, clave por grabación y formato3 contra regresión a texto claro. [Pruebas y límites](../../spec/protected-local-v1.md); CI completa como puerta de fusión. |
| D7: copias | [#36](https://github.com/KaiCorpLabs/openward/issues/36) | Implementado: `.owvault` por contraseña/kit y JSON con autorización; restauración atómica en vault cifrado vacío con identidad propia, sin reemplazar datos. [Formato, pruebas y guía](../../spec/vault-backup-v1.md); CI completa como puerta de fusión. |
| D8 · Beta y validación | [#37](https://github.com/KaiCorpLabs/openward/issues/37) | Ajustes y configuración inicial integrados. La [calibración KDF](../evidence/kdf-calibration-v0.4.md) se validó en los tres sistemas en la beta 1. Para la beta 4 quedan migraciones personales, una semana de uso cifrado y recuperación independiente. |

En la beta 4, al crear un perfil o abrir uno antiguo en claro, se puede elegir contraseña maestra con kit, cifrado con el llavero del dispositivo o **Continuar sin cifrar**. Esta última opción mantiene los datos en claro tras reiniciar. Se puede activar el cifrado después en **Ajustes → Seguridad**. Los perfiles cifrados conservan su método de desbloqueo. Véase el [contrato de configuración inicial](../../spec/vault-onboarding-v1.md).

## Puertas Community y beta de pago

[Milestone Community](https://github.com/KaiCorpLabs/openward/milestone/2).

| Trabajo | Seguimiento | Evidencia necesaria |
|---|---|---|
| v0.5: motor de sync | [#38](https://github.com/KaiCorpLabs/openward/issues/38) | Convergencia, equipos y recuperación/reintento contra un backend de pruebas; sin backends de almacenamiento propio. |
| v0.6: servidor y cuentas | [#39](https://github.com/KaiCorpLabs/openward/issues/39) | Contrato #62 y Go mínimo/Supabase gestionado integrados y probados; el tailnet es historia, el proveedor de alojamiento previsto sin desplegar. |
| v0.7: operación pública | [#40](https://github.com/KaiCorpLabs/openward/issues/40) | Copias/restauración, monitorización, borrado y puerta pública aprobada. |
| Firma, actualización y descargas | [#41](https://github.com/KaiCorpLabs/openward/issues/41) | Instalación/actualización reales y artefactos trazables. |
| Pruebas manuales, decisiones y lanzamiento | [#42](https://github.com/KaiCorpLabs/openward/issues/42) | Hardware, uso prolongado, decisiones pendientes y revisión legal. |
| Contrato/decisiones y fixtures | [#62](https://github.com/KaiCorpLabs/openward/issues/62) | Callbacks, posesión, recuperación y contrato versionado; registrar decisiones no cierra el contrato. |
| Trial y suscripciones | [#63](https://github.com/KaiCorpLabs/openward/issues/63) | Checkout/webhooks/ciclo de pago reales; precio y duración confirmados, activación pendiente. |
| Cuenta, dispositivos y sync en Flutter | [#64](https://github.com/KaiCorpLabs/openward/issues/64) | Onboarding alojado y recorrido real; el trabajo local aún requiere integración. |
| Seguridad integrada | [#65](https://github.com/KaiCorpLabs/openward/issues/65) | Logout/revocación alojados, aislamiento, recuperación/posesión, exclusión criptográfica y auditoría externa con retest. |
| Presentación, soporte y legal | [#66](https://github.com/KaiCorpLabs/openward/issues/66) | Mensajes, licencia/CLA, términos, privacidad y soporte fieles a candidata. |
| Plan maestro de beta de pago | [#67](https://github.com/KaiCorpLabs/openward/issues/67) | Dependencias reunidas y go/no-go explícito; no es una fecha. |
| Android/iOS | [#68](https://github.com/KaiCorpLabs/openward/issues/68) | #69 integrada; dispositivos físicos/S1.2/S2/S3/S5, cuenta/sync/pago, firma y tiendas pendientes. |

El 15 de diciembre se revisaron 14 issues. En GitHub, [P0](https://github.com/KaiCorpLabs/openward/issues?q=is%3Aissue+is%3Aopen+label%3AP0) identifica el contrato, el motor y el servidor. [P1](https://github.com/KaiCorpLabs/openward/issues?q=is%3Aissue+is%3Aopen+label%3AP1) reúne el trabajo paralelo prioritario y las validaciones. [P2](https://github.com/KaiCorpLabs/openward/issues?q=is%3Aissue+is%3Aopen+label%3AP2) agrupa operación, documentación y coordinación. Las dependencias indican requisitos para cerrar cada issue. Se puede avanzar en las pruebas físicas de #33 y el uso personal de #37 mientras se acuerda #62.

La publicación en este repositorio, la compra de certificados o dominios y la activación del servicio requieren decisiones específicas. Los informes de vulnerabilidades se envían por el canal privado de [SECURITY.md](../../SECURITY.md).

Los 63 puntos del informe de seguridad y los 128 de la auditoría anterior son
inventarios históricos, no el número actual de vulnerabilidades o tareas
abiertas. Los casos pendientes de plataforma conservan su evidencia solicitada;
no se dan por cerrados por haber pasado la CI.
