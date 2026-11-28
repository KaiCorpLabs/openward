# Estado y backlog verificable

Actualizado el **27 de noviembre de 2026**. Este índice relaciona el código,
las PR y las puertas del roadmap; las estimaciones antiguas no son fechas
comprometidas.

## Foto vigente y niveles de evidencia

Revisión contra **`main 1e435e24680cffa209a6e04e0e173f57cb59bd15`** (candidata `0.4.0-beta.1+31` en `app/pubspec.yaml`). Tras [#69](https://github.com/KaiCorpLabs/openward/pull/69) móvil y [#70](https://github.com/KaiCorpLabs/openward/pull/70) fixes, se fusionaron [#71](https://github.com/KaiCorpLabs/openward/pull/71) (reconciliación del roadmap con monorepo Go y Supabase) y [#77](https://github.com/KaiCorpLabs/openward/pull/77) (dependencias #72–#74 y #76, excepción `RUSTSEC-2026-0543` y migración de `libghostty-vt` a ABI 1.0 y Zig 0.17.1). El recuento remoto previo sobre `553ab147` registraba **14 issues abiertos** (#33, #37–42 y #62–68), ninguna release pública y **28 borradores de release** (sin consulta remota nueva en esta revisión). Estos recuentos son una foto de la revisión, no un compromiso inmutable.

| Nivel | Qué está acreditado / qué no |
|---|---|
| **Integrado en main** | Cliente local/vault v0.4 (`0.4.0-beta.1+31`), base Android/iOS (#69), fixes de #70, conciliación documental (#71), actualizaciones de dependencias + `libghostty-vt` ABI 1.0 / Zig 0.17.1 (#77) y migración SwiftPM de `openward_ffi`. Última CI referenciada sobre `553ab147` ([CI de 553ab147](https://github.com/KaiCorpLabs/openward/actions/runs/43541166915): 19 trabajos correctos y release omitida). La matriz SSH sigue en Linux; macOS/Windows ejecutan smoke tests de integración (`ffi_test`, `ui_test`/`a11y_test` en macOS) y galería visual. No contiene el Go ni el motor de sync de las copias locales. |
| **Probado localmente, sin publicar** | Motor, Go, lógica de suscripciones y UX de cuenta/sync, recorrido entre dos vaults y ensayos móviles. Conexión Go real de lectura a Supabase con TLS verificado. Hay CI completa de una revisión local anterior; falta sobre el último árbol y su conciliación con main actual. No prueba runtime el proveedor de alojamiento ni checkout real. |
| **Aplicado en Supabase** | `openward-production` existe y está activo; 11 tablas privadas con RLS habilitada/forzada y sin SELECT para `anon`/`authenticated`, login backend limitado sin superusuario/BYPASSRLS y helper privado de sesión. Verificación de catálogo de solo lectura el 2026-11-14. No se ha abierto una API ni demostrado aislamiento frente a backend comprometido. |
| **Pendiente / último bloqueo** | Auth sintético y custodia segura; registro/login, logout/revocación alojados con JWT vigente. El último intento encontró el Mac bloqueado y Dashboard sin sesión utilizable; esta revisión no repite el ensayo. API cerrada `design_pending`. Posesión/enrolamiento, recuperación remota y exclusión criptográfica siguen sin resolver/validar. |
| **Puertas de salida** | Onboarding alojado, checkout/ciclo real de pago, operación/restauración, firma/distribución, uso personal y dispositivos físicos, revisión legal y auditoría externa pendientes. Los flujos locales del vault ya integrados no acreditan estas puertas. |

Dirección confirmada: **monorepo Flutter escritorio/móvil + Rust + Go mínimo; Supabase gestionado para Auth/datos; un proyecto de producción por ahora; Edge Functions secundaria**. el proveedor de alojamiento previsto sin desplegar. Precio **4,99 €/mes o 49 €/año; 14 días sin tarjeta**. [ADR-010](../adr/ADR-010-monorepo-go-supabase.md) y [#67](https://github.com/KaiCorpLabs/openward/issues/67) sustituyen el backend separado, identidad autoalojada y precios pendientes. Objetivo: beta con pago activo desde salida, condicionada a evidencia y go/no-go.

La evidencia local se ha consultado para esta conciliación sin publicar código, logs privados o credenciales. La configuración alojada no vive aún como implementación integrada en main. No se extrapola una suite anterior al último commit ni un mock al proveedor real.

## Evidencia histórica del cliente

Las revisiones y paquetes de esta tabla conservan su fecha/alcance; la foto vigente está arriba.

| Área | Estado y evidencia |
|---|---|
| Post-v0.4 (#71, #77) | [#71](https://github.com/KaiCorpLabs/openward/pull/71) (20-11-2026) reconcilia el roadmap con el monorepo Go mínimo y Supabase gestionado ([ADR-010](../adr/ADR-010-monorepo-go-supabase.md)). [#77](https://github.com/KaiCorpLabs/openward/pull/77) (22-11-2026) integra [#72](https://github.com/KaiCorpLabs/openward/pull/72)–[#74](https://github.com/KaiCorpLabs/openward/pull/74) y [#76](https://github.com/KaiCorpLabs/openward/pull/76) (`rand`, `nix`, `rusqlite`), añade excepción `RUSTSEC-2026-0543` en `core/deny.toml` y migra `libghostty-vt` a ABI 1.0 (`9ad3c422`) y Zig 0.17.1. |
| Integración | D3: [#45](https://github.com/KaiCorpLabs/openward/pull/45) y [#52](https://github.com/KaiCorpLabs/openward/pull/52); D4: [#53](https://github.com/KaiCorpLabs/openward/pull/53); D5: [#54](https://github.com/KaiCorpLabs/openward/pull/54); D6: [#55](https://github.com/KaiCorpLabs/openward/pull/55); D7: [#56](https://github.com/KaiCorpLabs/openward/pull/56); D8: [#57](https://github.com/KaiCorpLabs/openward/pull/57); KDF: [#58](https://github.com/KaiCorpLabs/openward/pull/58), fusionadas. [CI de `main a9bc431`](https://github.com/KaiCorpLabs/openward/actions/runs/43397490475): 19 trabajos correctos y borrador de release omitido. Cada fusión posterior exige revisión exacta probada y actualización local por avance rápido. |
| Dependencias (13-11-2026) | Integración conjunta de [#46](https://github.com/KaiCorpLabs/openward/pull/46)–[#51](https://github.com/KaiCorpLabs/openward/pull/51) sobre `main a9bc431`, conservando sus commits: encoding_rs, flate2, uuid, libc/serde_json del benchmark y Riverpod 3.5.0. Lockfile de Flutter corregido al SDK fijado (`test_api 0.7.12`); CI, CI local y empaquetado Linux exigen `--enforce-lockfile`. Fusión sujeta a CI completa del árbol combinado. |
| CI de Mosh | [#26](https://github.com/KaiCorpLabs/openward/pull/26) fusionada con 19 trabajos correctos. La CI posterior encontró un aviso transitorio durante conexiones válidas; [#44](https://github.com/KaiCorpLabs/openward/pull/44) lo reproduce por PTY y cambia el fallback al diagnóstico final de fallo de handshake. Once casos focalizados y las conexiones UDP/SSH reales forman la puerta. |
| Beta | D8 prepara `0.4.0-beta.1+31` con [notas](../notas/v0.4.md), [pruebas](prueba-v0.4.md) y [medición local](../evidence/v0.4-beta1.md); sin publicación ni cask. Beta anterior: [#27](https://github.com/KaiCorpLabs/openward/pull/27) fusionada con 19 trabajos correctos: `0.3.4-beta.4+30` y notas preparadas. Etiqueta `v0.3.4-beta.4` fijada en `5736b7c`; borrador privado con cuatro paquetes, checksums y procedencia verificados. Publicación pendiente en #42. |
| Distribución | La etiqueta `v0.3.4-beta.4` incluye S2 y la corrección final de Mosh; D3 queda fuera de esa beta. No hay release pública; el [cask](https://github.com/KaiCorpLabs/homebrew-tap/blob/main/Casks/openward.rb) sigue en `0.3.4-beta.3`, por detrás de la etiqueta/borrador y del código candidato 0.4. |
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
| D8: beta y validación | [#37](https://github.com/KaiCorpLabs/openward/issues/37) | Implementación y candidata `0.4.0-beta.1+31` preparadas; [notas](../notas/v0.4.md), [guía](prueba-v0.4.md). Calibración KDF corregida con regresión de Windows y prueba release estricta de 500–1000 ms ([evidencia](../evidence/kdf-calibration-v0.4.md)); CI completa en los tres sistemas como puerta de fusión. Semana de uso, migraciones personales y hardware pendientes. |

El [plan v0.4](v0.4.md) conserva el contrato aceptado. D8 exige proteger el
vault antes de Home, por contraseña+kit o «Más tarde» con una clave del llavero
y aviso permanente. El cifrado migra datos y rechaza el acceso al legado mientras
se prepara; una falta del llavero no permite entrar en claro. Los vaults cifrados
arrancan bloqueados. D5–D7 completan recuperación, secretos y copias. La beta
0.3.4 etiquetada y su borrador anterior se conservan por separado; la candidata
0.4 no se publica ni actualiza el cask en esta preparación.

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

#33 y #37 siguen abiertos con las puertas de la sección v0.4. La lista anterior, junto con #38–42, cubre los 14 issues abiertos verificados; ninguna casilla se cierra al conciliar documentos.

Publicar una release, comprar dominio/certificados o activar servicios públicos
mantiene sus decisiones específicas. Los nuevos issues son trabajo de producto;
los reportes de vulnerabilidades usan el canal privado de [SECURITY.md](../../SECURITY.md).

Los 63 puntos del informe de seguridad y los 128 de la auditoría anterior son
inventarios históricos, no el número actual de vulnerabilidades o tareas
abiertas. Los casos pendientes de plataforma conservan su evidencia solicitada;
no se dan por cerrados por haber pasado la CI.
