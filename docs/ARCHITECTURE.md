# Arquitectura y stack de Vaelik

**Estado:** documento vivo: lo hecho y lo que falta van marcados donde importa (la columna «Estado» de los crates, las listas de seguridad y distribución) · **Revisado:** 2027-01-02 (§0 a §5, §9, §11 a §14, §16 y §17, contra el código); antes, 2026-11-14 ([ADR-010](adr/ADR-010-monorepo-go-supabase.md): monorepo, Go mínimo, Supabase gestionado y beta de pago); antes, 2026-11-13 (§1.1, §6.2, §7, §12, §13 y §15: toda la sync, de pago y alojada, y el servidor, privado); antes, 2026-11-10 (§4.2, §5 y §6.1, con S4, S6 y D0); el nombre y las licencias (§0, §1.3, §3.7, §12 y §13), el 2026-12-31 ([ADR-011](adr/ADR-011-nombre-y-marca.md)) · [ADRs](adr/)

Vaelik es un cliente SSH para Windows, macOS, Linux, iOS y Android. Es local-first y su vault de hosts y credenciales tiene formato documentado. La edición gratuita, la Community, es el cliente completo funcionando en local y sin cuenta. La sincronización está cifrada de extremo a extremo (E2EE) y es el servicio de pago: va con una cuenta, en el servicio alojado de Vaelik. No hay sincronización con el almacenamiento del usuario ni servidor autoalojable ([ADR-006](adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)). El dinero sale de servicios con coste real en el servidor: sincronización, equipos y funciones enterprise. Todos los derechos están reservados y abrir el código no está decidido (§12). El [estado verificable](plan/estado.md) distingue implementación integrada y objetivos pendientes.

---

## 0. Decisiones en una tabla

| Área | Decisión | ADR |
|---|---|---|
| Reparto | **Núcleo Rust** compartido por todos los clientes, **UI Flutter** para las 5 plataformas y **servidor Go**. Es el mismo patrón que Arveil. | [ADR-001](adr/ADR-001-rust-core-flutter-go.md) |
| Terminal | Estado VT nativo y render propio en Flutter (atlas de glifos). **`libghostty-vt`**, fijado a un commit: el único que pasa la puerta de memoria y el que trae los codificadores de entrada ([informe S1](spikes/S1-terminal-resultados.md)). `xterm.dart` está descartado: sin versión desde febrero de 2024. | [ADR-002](adr/ADR-002-motor-de-terminal.md) |
| SSH | `russh` + `russh-sftp`, con un trait `Signer` para claves en software, agente, Secure Enclave, Keystore, TPM y FIDO2 | [ADR-003](adr/ADR-003-ssh-russh-y-firmantes.md) |
| Vault | **Aceptado.** Cifrado por ítem (XChaCha20-Poly1305) sobre SQLite. Jerarquía de claves con HPKE (X-Wing, `hpke-rs` y libcrux) y kit de recuperación, obligatorio con contraseña. | [ADR-004](adr/ADR-004-vault-y-jerarquia-de-claves.md) |
| Sync | **Aceptado, revisado el 2026-11-13** (la segunda parte de S4 puede reabrirlo). Registros inmutables por dispositivo, firmados y cifrados, con merge por relojes de campo. Su único backend es el relay del servicio alojado; no hay backends de almacenamiento propio. | [ADR-005](adr/ADR-005-sync-por-registros-de-dispositivo.md) |
| Servidor | **Decisión vigente:** Go mínimo en el monorepo con Flutter/Rust, Supabase gestionado para Auth/datos y un proyecto de producción por ahora. Edge Functions secundaria. Sync alojada: 4,99 €/mes o 49 €/año, 14 días sin tarjeta. El servicio Go sigue sin desplegarse. | [ADR-010](adr/ADR-010-monorepo-go-supabase.md) |
| Licencias | **Revisado el 2026-12-31.** Todos los derechos reservados en todo el repositorio. Abrir el código del cliente, que las revisiones de noviembre daban por hecho al lanzar la Community, no está decidido. La licencia/publicación del Go en monorepo requiere conciliación antes de publicar código ([ADR-010](adr/ADR-010-monorepo-go-supabase.md)); no cambia LICENSE. | [ADR-007](adr/ADR-007-licencias-y-contribuciones.md) y [ADR-011](adr/ADR-011-nombre-y-marca.md) |
| Nombre y marca | El producto se llama **Vaelik** y la marca que lo publica es **Hesperia Labs**. Identificador `com.hesperialabs.vaelik` en todas las plataformas. | [ADR-011](adr/ADR-011-nombre-y-marca.md) |
| IA | Servidor MCP local ("el agente usa SSH, pero nunca ve la clave") y modelos BYOK o locales. No pagamos inferencia. | [ADR-008](adr/ADR-008-ia-mcp-y-byok.md) |
| Mosh | Implementación clean-room en Rust: no se enlaza mosh porque es GPLv3. Hasta entonces, en escritorio se puede usar el `mosh-client` que tenga instalado la persona, como programa aparte; si no, SSH + tmux con reconexión automática. | [ADR-009](adr/ADR-009-mosh-clean-room.md) |

---

## 1. Requisitos

### 1.1 Funcionales (por fase; detalle en §15)

- **Funciones base de un cliente SSH moderno:** hosts, grupos con herencia, tags, keychain, identidades, known hosts, terminal con pestañas, división y difusión, SFTP de doble panel, port forwarding (local, remoto y dinámico), jump hosts, proxy (HTTP/SOCKS5 y ProxyCommand), snippets, terminal local, serial, temas y paleta de comandos.
- **Importadores:** `~/.ssh/config`, Termius, PuTTY, MobaXterm, SecureCRT y CSV. **Exportación completa** a un formato abierto documentado.
- **Vault cifrado** con desbloqueo por contraseña, biometría o PIN y **recuperación sin pérdida de datos**.
- **Sync E2EE:** con una cuenta, en el servicio alojado y en tiempo real. Es de pago, con un periodo de prueba; no hay sync con almacenamiento propio ni relay autoalojado.
- **Equipos:** vaults compartidos, roles, invitaciones, OIDC y auditoría básica.
- **Enterprise:** SAML, SCIM, políticas gestionadas, grabación de sesiones en modo cumplimiento, envío a SIEM e integraciones con Vault, OpenBao, step-ca, Teleport y Cloudflare.
- **Integraciones de red:** Tailscale (descubrimiento de hosts del tailnet y Tailscale SSH) e inventario cloud.
- **IA:** servidor MCP, asistente BYOK o local y "modo agente" en móvil (dictado, subida de archivos, teclas rápidas, tmux).
- **Agente SSH y CLI**, para que `ssh`, git y VS Code Remote usen las claves del vault.

### 1.2 No funcionales (objetivos que hay que medir, no promesas)

| Atributo | Objetivo inicial |
|---|---|
| Arranque en frío (escritorio) | < 1,5 s hasta la lista de hosts |
| Latencia de tecla añadida (sin contar el RTT) | < 5 ms desde la pulsación hasta el envío; eco pintado en < 1 refresco + 4 ms en p95 ([S1](spikes/S1-terminal.md)) |
| Throughput | `cat` de 100 MB sin bloquear la UI (el render agrupa cuadros) |
| Memoria | < 300 MB con 10 pestañas × 10.000 líneas × 120 columnas de scrollback (S1: 98–104 MB con `libghostty-vt`). Por defecto son 10.000 líneas; 40.000 serían viables gracias a la compresión del historial en reposo ([S1](spikes/S1-terminal-resultados.md)) |
| Desbloqueo | < 300 ms con 10.000 ítems |
| Propagación de sync (relay) | < 2 s p95 |
| Privacidad | Sin cuenta obligatoria y sin telemetría por defecto. El servidor nunca ve hosts, usuarios, claves ni comandos. |
| Disponibilidad | El cliente funciona al 100 % sin red ni servidor (local-first) |
| Seguridad | Ningún secreto cruza a Dart. Secretos con `zeroize`. Builds firmadas, SBOM y auditoría externa antes de 1.0. |

### 1.3 Supuestos y restricciones

- **Equipo de 1 a 3 personas**, con experiencia demostrada en Rust, Flutter (con `flutter_rust_bridge`) y Go (Arveil). El stack prioriza lo que ya se domina y lo que tiene una sola implementación por capa.
- **Salida vigente:** beta con pago activo cuando se cierre #67/#42, incluida validación móvil. La secuencia anterior escritorio → móvil → cobro es historia; la base Android/iOS ya está integrada por #69, sin firma/tiendas ni validación física completas.
- **Presupuesto fijo** para firma y distribución: Apple US$99/año, firma para Windows (de pago, como Azure Trusted Signing: SignPath solo firma gratis código abierto) y dominios.
- **Calidad de ejecución como prioridad:** móvil desde el principio, builds firmadas, auditoría externa, integraciones e importadores.

---

## 2. Vista general

```mermaid
flowchart TB
  subgraph DEV[Dispositivo — de confianza si está intacto]
    UI[App Flutter<br/>Win · macOS · Linux · iOS · Android] -->|flutter_rust_bridge<br/>handles + streams| CORE[Núcleo Rust]
    CORE --> DB[(SQLite<br/>ítems cifrados)]
    CORE --> KS[Almacén del SO<br/>Keychain · Keystore · TPM · libsecret]
    CORE --> HW[Firmantes hardware<br/>Secure Enclave · StrongBox · FIDO2]
    CLI[CLI · agente SSH · MCP<br/>sin hacer] -.-> CORE
  end

  CORE ==>|SSH / SFTP / túneles| HOSTS[Servidores]
  CORE -.->|ProxyCommand / tsh / cloudflared| ACC[Teleport · Cloudflare · AWS SSM]
  CORE -.->|certificados de corta duración| CA[Vault · OpenBao · step-ca]
  CORE -.->|LocalAPI| TS[Tailscale]
  CORE -.->|BYOK / local| LLM[OpenAI · Anthropic · Ollama]

  CORE <-->|HTTPS + WebSocket<br/>registros cifrados| SRV

  subgraph SRV[Servidor Vaelik — no fiable para el contenido]
    API[Go mínimo: autorización, relay, entitlement] --> SDB[(Supabase gestionado: datos)]
    API --> AUTH[Supabase Auth gestionado]
    API --> OBJ[(Disco o S3: segmentos y grabaciones cifradas)]
    EE[ee/: SAML · SCIM · políticas · auditoría · grabaciones · SIEM]
    PUSH[Pasarela push APNs/FCM]
  end
```

El diagrama es el objetivo. Hoy existen la app, el núcleo, la base de datos, el almacén de claves del sistema, los firmantes de Secure Enclave y FIDO2, y las conexiones SSH, SFTP, túneles y ProxyCommand. El servidor, la sync, Tailscale, los certificados de corta duración, la IA y los firmantes de StrongBox y TPM están por hacer.

**La frontera de confianza es el dispositivo.** El servidor guarda blobs cifrados, metadatos mínimos y listas de control de acceso, nada más. La UI Flutter muestra datos y recoge entradas. El núcleo Rust es la única autoridad para cifrar, verificar firmas, decidir la confianza en un host y usar claves.

---

## 3. Cliente

### 3.1 Capas

```
┌────────────────────────────── Flutter (Dart) ─────────────────────────────┐
│ Funciones: hosts · tabs · terminal · sftp · tunnels · keys · snippets…    │
│ Repositorios: uno por entidad del vault, y VaultChanges para sus cambios  │
│ Base: ui → core → l10n                                                    │
│ Riverpod · Navigator y pestañas propias · es/en                           │
└───────────────────────────────────────────────────────────────────────────┘
        ▲ eventos y streams                      │ órdenes (async)
        │                                        ▼
┌───────────────────── vaelik-ffi (flutter_rust_bridge) ────────────────────┐
│ API con handles opacos. No devuelve secretos guardados.                   │
└───────────────────────────────────────────────────────────────────────────┘
        ▲                                        │
        │                                        ▼
┌─────────────────────────── Núcleo Rust (tokio) ───────────────────────────┐
│ app                                                                       │
│ vault · crypto · ssh · sftp · import · term · ghostty                     │
│ pty · telnet · serial · fido · limits · proto                             │
└───────────────────────────────────────────────────────────────────────────┘
```

`sync`, `mosh`, `integrations`, `ai`, `agent` y la CLI no existen todavía; el estado de cada crate, en §3.2.

En la app (`app/lib`):

- **La base son tres carpetas**, y cada una solo importa de las siguientes: `ui` (piezas y temas), `core` (ajustes, errores, acceso al núcleo) y `l10n` (textos). Ninguna importa de las funciones, que van encima.
- **Un repositorio por entidad:** las pantallas de hosts, identidades, claves, snippets, túneles y espacios de trabajo no llaman al puente, sino a su repositorio. Seguridad, registros, pestañas y otras partes aún lo llaman directamente.
- **Un solo aviso de cambios del vault:** `VaultChanges` es el único que escucha al núcleo. Lo que enseña datos del vault se vuelve a leer cuando él avisa.
- **Los paneles grandes van en piezas** con su propio estado: ninguna clase `State` pasa de 1000 líneas.

Lo comprueba `app/test/architecture_test.dart`. También lleva la lista de las carpetas de funciones que todavía se importan entre sí y la cuenta de quién llama al núcleo: las dos solo pueden bajar.

### 3.2 Crates del núcleo (`core/crates/`)

| Crate | Responsabilidad | Dependencias clave | Estado |
|---|---|---|---|
| `vaelik-proto` | Tipos de datos del vault y su CBOR: el cuerpo de un ítem y el sobre sin cifrar (`v: 0`). El sobre cifrado es de `vaelik-crypto` | `serde`, `ciborium` | Hecho |
| `vaelik-crypto` | Sobre cifrado, jerarquía de claves, HPKE, contraseña, kit de recuperación, copias y datos locales ([spec/](../spec/README.md)) | RustCrypto (`chacha20poly1305`, `argon2`), `ed25519-dalek`, `hpke-rs` con libcrux, `zeroize` | Hecho; sin auditoría externa |
| `vaelik-vault` | Almacén local SQLite, CRUD de ítems, índice en memoria, herencia de configuración, bloqueo | `rusqlite` | Hecho; cifrado, si se elige |
| `vaelik-sync` | Motor de sync (registros por dispositivo, merge y compactación), el cliente del relay y un backend de pruebas | Cliente HTTPS y WebSocket del relay | Pendiente (fase 2) |
| `vaelik-ssh` | Sesiones, autenticación, trait `Signer`, cadenas de saltos, proxy, ProxyCommand, servidor SOCKS5 propio para forwarding dinámico, known hosts y keepalive. Un solo tipo de error (`Error`) para todo el camino. La reconexión es de `vaelik-app` | `russh` (copia con cambios propios en `vendor/russh-0.64.1`), `ssh-key` | Hecho |
| `vaelik-sftp` | Navegador remoto, transferencias con cola, reanudación y permisos | `russh-sftp` | Hecho |
| `vaelik-term` | Trait `TermEngine` y formato de frames (*damage* por filas) entre el motor y la UI | — | Hecho |
| `vaelik-ghostty` | El motor: estado VT, scrollback comprimible, búsqueda, codificación de entrada y respuestas. Con `unsafe`, por la FFI (abajo, la lista entera) | `libghostty-vt` (commit fijado, Zig 0.17.1, bindings con `bindgen`) | Hecho |
| `vaelik-pty` | Terminal local en escritorio | `portable-pty` 0.9.0 fijado (probado en S1.5; sin versión desde febrero de 2025, fork si hace falta) | Hecho |
| `vaelik-telnet` | Telnet para un terminal, sin E/S: negociación de opciones (RFC 1143), tamaño de ventana (NAWS), tipo de terminal (TTYPE), eco y binario. El transporte es el de SSH (TCP, proxy, ProxyCommand o un salto) | — | Hecho |
| `vaelik-serial` | Puertos serie en escritorio (Android con USB en una fase posterior; iOS no tiene): la lista de los del equipo y uno abierto en exclusiva, con su lector y su escritor | `serialport` 4.10.1 fijado, sin libudev (MPL-2.0; busca mantenedores) | Hecho |
| `vaelik-fido` | Llaves de seguridad FIDO2 para SSH (`sk-ssh-ed25519`, `sk-ecdsa-sha2-nistp256`): crearlas y firmar con ellas, con su PIN (que con `verify-required` exige la propia llave) y el toque. Detrás de un trait `Authenticator`: USB HID en escritorio y uno por software para las pruebas | `ctap-hid-fido2` 3.6.1 fijado, con `aws-lc-rs` (MIT/Apache; HIDAPI, BSD) | Hecho |
| `vaelik-mosh` | Cliente Mosh clean-room (fase 4) | — | Fase 4 |
| `vaelik-import` | Importar ssh_config, Termius (sus datos del equipo: IndexedDB de Chromium sobre LevelDB, campos cifrados con secretbox y la clave del llavero), PuTTY y KiTTY (.reg y carpetas de sesiones), MobaXterm (.mxtsessions), Tabby (config.yaml), SecureCRT (XML y .ini) y CSV (la plantilla de Termius o columnas reconocidas por la cabecera) | — | Hecho |
| `vaelik-limits` | Cuántos archivos puede tener abiertos la app: en macOS sube al arrancar los 256 que da el Finder, sin pasar del límite duro, y devuelve los de siempre a los programas que la app lanza para la persona (el shell local, GNU Screen, un ProxyCommand) | `rustix` | Hecho |
| `vaelik-measure` | Cuenta lo que reserva en memoria un trozo de código (cuántas veces, bytes y máximo, por hilo), para las pruebas del núcleo. Solo dependencia de desarrollo: no se distribuye | — | Hecho |
| `vaelik-integrations` | Tailscale, Vault/OpenBao, step-ca, Teleport, Cloudflare, inventario cloud | `reqwest` | Pendiente |
| `vaelik-ai` | Proveedores BYOK y locales, redacción de secretos, servidor MCP | `rmcp` | Fase 3 |
| `vaelik-agent` | Agente SSH (socket Unix o named pipe) respaldado por el vault | `ssh-agent-lib` | Pendiente |
| `vaelik-app` | Casos de uso y ciclo de vida, sin nada de cómo se dibuja (el equivalente de `arveil-app`). `App` reúne el vault y el runtime. Aparte van las reglas de crear y editar (`library`), el plan de conexión (`plan`), conectar y autenticar (`connect`), la sesión hasta su final, con la reconexión (`session` y `reconnect`), SFTP, túneles, registros, el bloqueo (`security`) y la carpeta de datos, que solo abre su dueño (`data_dir`) | Los crates de arriba, `tokio` | Hecho |
| `vaelik-ffi` | Superficie para Flutter | `flutter_rust_bridge` | Hecho |
| `vaelik-cli` | Binario de línea de órdenes: conectar, listar, agente, MCP, importar y exportar, pruebas sin UI | `clap` | Pendiente |

Reglas heredadas de Arveil:

- **`unsafe_code = "forbid"`** en todos los crates salvo cuatro:
  - `vaelik-ghostty`, por la FFI con el motor;
  - `vaelik-ffi`, en el código que genera el puente y en la entrada de la JVM de Android;
  - `vaelik-pty`, para tomar prestado el descriptor del PTY y, en Windows, el handle del programa y esperar a que termine;
  - `vaelik-measure`, en el asignador de memoria que cuenta, solo en las pruebas.
- **Lockfiles fijados.**
- **`cargo-deny`** (licencias y avisos de seguridad, lo que haría `cargo-audit`) en la CI de GitHub Actions. `tool/ci.sh` la reproduce en un Mac.
- **Las licencias de lo que se distribuye** las escribe `tool/licenses.sh` para la app, y la CI comprueba que están al día.

### 3.3 Contrato FFI

- **Nunca cruza a Dart:** claves privadas, passphrases guardadas ni la clave del vault. El kit de recuperación sí, porque hay que enseñarlo. Dart recibe handles y vistas sin secretos. Los campos de contraseña envían el texto al núcleo y Dart lo descarta enseguida.
- **Terminal:** un stream por sesión avisa de que hay algo nuevo que pintar, y la UI pide entonces el *damage* binario (filas modificadas codificadas como tramos de estilo) con `poll`, una vez por refresco de la pantalla. Un terminal quieto no pide nada. El teclado, el ratón y el pegado van al núcleo como eventos, y él los codifica (modos de teclado, bracketed paste).
- **Preguntas a mitad de operación:** cada sesión tiene un stream de eventos (progreso, preguntas con id, conectada, cerrada con un fallo tipado). La UI responde con `answer(id, …)`. Así se piden la confianza en una clave de host nueva, la frase de una clave, la contraseña y el 2FA. Las respuestas con secretos se borran de memoria en cuanto se usan.
- **Cancelación y ciclo de vida:** cerrar la sesión cancela la conexión en curso, y cada transferencia se pausa o se cancela por su cuenta. Al bloquear el vault se borran de memoria sus claves y su índice y se cancelan las preguntas pendientes. Las sesiones, las transferencias y los túneles abiertos siguen; lo que se corte espera al desbloqueo para reconectar ([sesión](../spec/vault-session-v1.md)).
- **Errores** tipados sin secretos. El de `vaelik-ssh` se convierte en un `Failure` de `vaelik-app` (`AuthFailed`, `HostKeyChanged`, `Network`…), y la interfaz lo dice con sus palabras. El texto técnico, en inglés, queda para los detalles.

### 3.4 Motor de terminal

El terminal es la pieza que más se nota. Los clientes de escritorio basados en Electron suelen usar xterm.js. Proponemos (detalles en [ADR-002](adr/ADR-002-motor-de-terminal.md)):

- **Estado y parser nativos: `libghostty-vt`** (MIT), detrás de un adaptador `TermEngine`. Gestiona grid, scrollback comprimible, modos, alternate screen, grafemas y OSC 8. El portapapeles remoto (OSC 52) se ignora ([modelo de amenazas](THREAT_MODEL.md)); sixel y kitty graphics llegarán en fases posteriores. También hace el *damage tracking*. Así el mismo estado alimenta la UI, la grabación y la búsqueda, y servirá para la CLI. Su API aún cambia: se fija un commit, se compila con Zig 0.17.1 y se actualiza a propósito, pasando antes las pruebas de conformidad (`make conformance`, a mano).
- **Render en Flutter:**
  - un `CustomPainter` con un `Picture` en caché por fila y un atlas de glifos;
  - celdas ajustadas a píxeles físicos;
  - cajas, bloques y Powerline dibujados como geometría;
  - el frame se codifica dentro del tick de vsync.
  
  Las ligaduras están por hacer; serían opcionales.
- **Entrada:**
  - teclado, ratón y pegado con los codificadores de Ghostty (xterm y protocolo kitty);
  - IME/composición (CJK) en el cursor con un `TextInputClient` propio;
  - barra de teclas en móvil (Esc, Ctrl, Alt, Tab, flechas, `|`, `~`);
  - gestos de scroll y selección;
  - copiar y pegar, con confirmación al pegar varias líneas.
- **Spike S1 (fase 0):** comparó `alacritty_terminal` y `libghostty-vt` en throughput, latencia, `vttest`, apps reales, IME y memoria. Ganó Ghostty ([informe](spikes/S1-terminal-resultados.md)). Queda como condición probarlo en dispositivos móviles, también con su lector de pantalla. Windows y Linux se compilan y se prueban en la CI. **`xterm.dart` no es plan B** (sin versión desde febrero de 2024 y con issues de IME y rendimiento abiertos); solo sirve como referencia de código para el render.

### 3.5 SSH

- **Autenticación:** contraseña, keyboard-interactive (2FA), clave pública (Ed25519, ECDSA, RSA con `rsa-sha2-*`), certificados OpenSSH, agente del sistema (el de `SSH_AUTH_SOCK` en macOS y Linux, el de OpenSSH en Windows; Pageant no se detecta) u otro por la ruta de su socket, como el de 1Password o gpg-agent, y **firmantes de plataforma** mediante el trait `Signer`:

  | Firmante | Plataforma | Algoritmo | Fase |
  |---|---|---|---|
  | Software (descifrado del vault) | todas | Ed25519/ECDSA/RSA | 1 |
  | Agente externo | escritorio | lo que ofrezca el agente, con sus certificados y los de archivo | 1 |
  | Secure Enclave | macOS implementado; iOS con el mismo código, sin validar en un iPhone ([plan móvil](plan/movil.md)) | `ecdsa-sha2-nistp256` | D4: [contrato y límites](../spec/secure-enclave-ssh-v1.md); validación física en #33 |
  | Android Keystore / StrongBox | Android (el desbloqueo del vault ya lo usa por JNI; el firmante SSH, pendiente) | `ecdsa-sha2-nistp256` | 2 |
  | TPM (CNG / tpm2) | Windows / Linux | `ecdsa-sha2-nistp256` | 4 |
  | FIDO2 (`sk-*`) | escritorio, por USB (hecho); luego móvil | `sk-ssh-ed25519`, `sk-ecdsa` | Móvil: 4 |
  | Certificado de corta duración | todas | envuelve cualquiera de los anteriores | 3–4 |

- **Transporte:** directo, proxy HTTP CONNECT o SOCKS5, **ProxyCommand** (solo en escritorio; necesario para `cloudflared`, `tsh proxy ssh` y `aws ssm`), cadenas de saltos anidadas (cada salto abre `direct-tcpip` y el siguiente SSH viaja por ese canal) y red Tailscale.
- **Known hosts:** almacén propio dentro del vault (se sincronizará con él), lectura opcional de `~/.ssh/known_hosts`, `@cert-authority` (CA de hosts), y políticas *strict*, TOFU o preguntar. La rotación de claves que anuncia el servidor (`hostkeys-00@openssh.com`) está por hacer: una clave que cambia se rechaza hasta que la persona la acepta.
- **Sesión:** PTY con `TERM` configurable, variables de entorno, snippet de arranque, agent forwarding (apagado por defecto; la confirmación por uso está por hacer), keepalive, **reconexión automática** y la opción de **sesión persistente** (`tmux new -A -s vk-<id>`) para que reconectar sea retomar. La conexión se comprueba en cada keepalive (10 s por defecto) y en cuanto se escribe sin respuesta: «no responde» a los 5 s y perdida, con reconexión, a los dos keepalives (`vaelik-app::alive`). Se reintenta durante horas mientras no se llega al servidor, y ocho veces si contesta (`vaelik-app::reconnect`). Cerrar la pestaña cierra también la sesión de tmux; sin conexión, queda apuntada y se cierra en el servidor la próxima vez que una terminal o el explorador de archivos conectan con ese host.
- **Una conexión o varias:** cada panel tiene la suya, salvo en los hosts que preguntan algo a la persona al entrar (contraseña, código, frase, PIN o toque), donde los paneles comparten una, al abrir y al volver de un corte. El SFTP y los túneles van por la que haya abierta. Si el servidor no admite más sesiones en una conexión (`MaxSessions`), se abre otra.
- **Criptografía poscuántica:** `russh` 0.64 ya negocia `mlkem768x25519-sha256` por defecto, comprobado con OpenSSH 10.0 y Dropbear 2025.88 en S2. Con OpenSSH 9.0–9.8 cae a `curve25519`, porque esos servidores solo ofrecen `sntrup761`. La UI muestra en cada sesión si el intercambio de claves fue poscuántico.
- **FIDO2:** `russh` acepta firmas `sk-*` a través de un `Signer` externo, pero `ssh-key` no sabe firmar `sk`. Por eso la firma se hace en `vaelik-fido`, que habla con la llave mediante `ctap-hid-fido2` en escritorio.

### 3.6 Agente SSH y CLI

Sin hacer todavía: esto es lo previsto.

- `vaelik-agent` publica un socket (`SSH_AUTH_SOCK` o el named pipe `\\.\pipe\openssh-ssh-agent`). Cada uso de clave puede pedir aprobación o biometría. Así `ssh`, `git`, `scp` y VS Code Remote firman con claves del vault, incluidas las de Secure Enclave, sin exportarlas.
- La CLI podrá conectar, listar, importar, exportar, sincronizar y hacer de agente y de servidor MCP. Hablará con la app por IPC local si está abierta y, si no, abrirá el vault ella misma.
- Generación opcional de un bloque `Include` para `~/.ssh/config` con un `ProxyCommand` que llame a la CLI, para usar la configuración del vault desde OpenSSH.

### 3.7 Móvil

Primera implementación en #68: la misma app y el mismo núcleo, con la interfaz de teléfono, la barra de teclas, el Keychain y el Keystore. Paridad con el escritorio, límites y lo que queda por revisar en el [plan móvil](plan/movil.md).


- **Segundo plano:** iOS suspende los sockets, así que la continuidad se consigue con **reconexión y reenganche automático a tmux** (fase 3) y después con **Mosh** (fase 4). En Android se usa un servicio en primer plano mientras haya sesiones activas.
- **Modo agente** (para Claude Code o Codex por SSH, fase 3):
  - dictado a stdin con el reconocimiento de voz del SO;
  - adjuntar imagen o archivo: se sube por SFTP a `~/.vaelik/uploads/` y se inserta la ruta;
  - botones de respuesta rápida;
  - **tmux control mode** (`tmux -CC`): los paneles se renderizan de forma nativa y el scroll es local (resuelve las quejas de scroll con tmux);
  - avisos opcionales mediante un *hook* en el servidor que envía un evento E2EE al relay y de ahí una notificación push.
- **Distribución Android:** Google Play y APK en GitHub. F-Droid solo publica código abierto, así que depende de abrir el cliente (con UnifiedPush en lugar de FCM).

---

## 4. Modelo de datos

### 4.1 Entidades (dentro del texto cifrado)

```
Vault ─┬─ Group (parent_id, settings parciales)
       ├─ Host (address, port, group_id, tags, protocol=ssh|telnet|serial|mosh,
       │        settings parciales, identity_ref | inline creds, jump_chain[], proxy_ref,
       │        forward_refs[], startup_snippet_ref, theme, env, charset, os_hint,
       │        source=manual|import|inventory:<provider>)
       ├─ Identity (username, password?, key_ref?, cert_ref?)
       ├─ Key (type, private material | hardware ref, public, passphrase?, comment)
       ├─ Certificate (key_ref, cert blob, principals, valid_before)
       ├─ Snippet (label, script, package, variables[], targets[])
       ├─ PortForward (type L|R|D, bind, local_port, host_ref, dest_host, dest_port, autostart)
       ├─ KnownHost (host pattern, key type, key, marker cert-authority|revoked)
       ├─ Workspace (name, tabs[]: árbol de paneles con host_ref | dirección | local,
       │             división y proporción, o un SFTP; panel activo, pestaña delante)
       ├─ Proxy (type http|socks5|command, …)
       ├─ AiProvider (kind, endpoint, api_key)          ← BYOK, sincronizado E2EE
       └─ VaultSettings (temas por defecto, políticas de equipo)
```

- **Lo que existe hoy:** `Group`, `Host`, `Identity`, `KnownHost`, `PortForward`, `Snippet`, `Workspace` y `Secret`, que guarda una clave privada, una contraseña, una passphrase o la referencia a una clave del Secure Enclave (nunca la clave). El proxy es un ajuste del host o del grupo, y el certificado, un archivo. `AiProvider` y `VaultSettings` están por hacer.
- **Herencia:** `defaults ← ajustes de este equipo ← Group raíz ← … ← Group ← Identity ← Host`. Se resuelve en el núcleo (`vaelik-vault`, `inherit.rs`), que dice también de dónde viene cada campo (para la UI).
- **Identificadores:** UUIDv7 por ítem. Las referencias entre ítems usan el ID y solo pueden apuntar dentro del mismo vault; las referencias a otro vault se copian.
- **Datos que no son del vault** (historial de comandos, conexiones recientes, registros de sesión, grabaciones locales y scrollback guardado): cifrados con una clave del vault desde la v0.4 ([D0-2](THREAT_MODEL.md#11-decisiones-que-salen-de-d0)); no se sincronizan salvo que se pida. Las preferencias de UI (`settings.json`) siguen en claro, porque no nombran hosts. Si se elige no cifrar, lo demás también va en claro, como el vault.
- **Claves:** por defecto, archivos de `~/.ssh` que el vault nombra por ruta. El keychain de la app las lista, las crea, las importa y sube la pública a un servidor. Con el vault cifrado, el material privado puede guardarse dentro si se pide ([protected-local-v1](../spec/protected-local-v1.md)).

### 4.2 Almacenamiento local

- SQLite con dos tablas, `meta(key, value)` e `items(vault_id, item_id, head_rev, envelope BLOB)` ([formato](../spec/vault-sqlite-v2.md)); las de la sync llegarán con ella. **No hace falta SQLCipher**: lo que se guarda ya es el sobre cifrado del ítem, que es el mismo formato que se sincroniza.
- Al desbloquear, los ítems se descifran en memoria y se crea un índice de búsqueda. [S4](spikes/S4-sync.md) lo midió: con 10.000 hosts, de 92 a 146 ms en la CI de los tres sistemas. Las firmas no se comprueban al desbloquear (lo llevarían a unos 600 ms), sino al recibir cada sobre por la sync.
- Formato del sobre (`v: 1`, [especificación](../spec/envelope-v1.md); se eligió en [S4 §5](spikes/S4-sync.md#5-el-sobre-v1)): `{v, vault, item, device, key_gen, parents, nonce, ct, sig}` en CBOR canónico; se rechaza cualquier codificación que no lo sea. La revisión no es un campo: es el SHA-256 del sobre sin la firma. **Tipo, nombres, direcciones, marcas de tiempo y los relojes de campo van dentro de `ct`.**
- **Sin cifrar:** el sobre es `{v: 0, body}`, con el cuerpo del ítem en claro. Cifrar escribe un archivo nuevo entero con sobres `v: 1`, lo verifica y sustituye al anterior ([migración](../spec/vault-sqlite-v2.md#install-and-recovery)). El cuerpo (`vaelik-proto`) es el mismo en los dos. Los campos solo se añaden; los desconocidos se conservan al reescribir, y un tipo de ítem desconocido se deja intacto.

---

## 5. Criptografía y jerarquía de claves

```mermaid
flowchart TB
  PW[Contraseña maestra] -->|Argon2id| KEK[KEK]
  BIO[Biometría / PIN<br/>clave del almacén del SO] --> AK
  RK[Kit de recuperación<br/>clave de 256 bits impresa] --> AK
  KEK --> AK[Clave de cuenta<br/>Ed25519 firma + X-Wing KEM]
  KEK -->|HKDF| PK[Paquete de la cuenta<br/>lo que sube la v0.6]
  RK -->|HKDF, secreto del kit| PK
  PK --> AK
  AK -->|firma| DC[Certificados de dispositivo]
  AK -->|HPKE| VK1[Clave de vault personal<br/>generación n]
  M[Manifiesto del vault de equipo<br/>cadena firmada de altas, bajas y rotaciones] -->|HPKE por miembro| VK2[Clave de vault de equipo<br/>generación n]
  VK1 -->|XChaCha20-Poly1305| IT1[Ítems]
  VK2 -->|XChaCha20-Poly1305| IT2[Ítems]
```

- **Primitivas:** XChaCha20-Poly1305 (nonces aleatorios; AAD = la cabecera del sobre en CBOR canónico: `v`, `vault`, `item`, `device`, `key_gen`, `parents`), Ed25519, Argon2id con parámetros calibrados por dispositivo (mínimo 64 MiB), SHA-256 para direccionar contenido y HPKE (RFC 9180) para envolver claves.
- **Poscuántico desde el día 1 en el envoltorio de claves:** los blobs sincronizados duran años en servidores ajenos ("guarda ahora, descifra después"). Se usa el KEM híbrido **X-Wing (X25519 + ML-KEM-768)** con **`hpke-rs` 0.8.0 y libcrux** (MPL-2.0), que tiene las primitivas verificadas formalmente; la capa HPKE no lo está. Lo eligió [S6](spikes/S6-hpke.md), y `hpke` (rozbb) queda como alternativa que pone los mismos bytes. X-Wing sigue siendo un draft del IETF, así que `kem_id` registra la versión del draft y queda prevista la migración a la RFC final. La alternativa es DHKEM(X25519).
- **Recuperación primero** (un reinicio de contraseña nunca puede borrar datos en silencio): con contraseña maestra, el alta exige guardar el kit de recuperación. Un vault sin cifrar, o cifrado solo con la clave del llavero del sistema, no tiene kit ([opciones al empezar](../spec/vault-onboarding-v1.md)). Para cambiar la contraseña hace falta la actual, el kit u otro dispositivo aprobado. En equipos, la **recuperación de cuenta por la organización** es una política opcional (la clave de la cuenta se envuelve también con la clave de recuperación de la org) y se avisa al usuario de forma visible.
- **El paquete de la clave de cuenta**, que la v0.6 sube para dar de alta otros equipos, va envuelto con una clave que sale de la contraseña y de un secreto del kit, combinados con HKDF ([D0-1](THREAT_MODEL.md#11-decisiones-que-salen-de-d0)). Con el paquete solo no se pueden probar contraseñas, y un equipo nuevo entra con el kit o con la aprobación de otro.
- **Equipos (sin MLS):** un vault compartido necesita que los miembros nuevos lean el historial, y MLS optimiza lo contrario (secreto hacia delante en mensajería). Por eso se usa un **manifiesto firmado**, una cadena tipo Arveil con el génesis firmado por el creador. Cada entrada la firma un administrador: `add_member(account_pk, role)`, `remove_member`, `rotate(key_gen+1, wraps[])` o `set_role`.
  - **Alta:** el invitado publica su clave. Un cliente administrador comprueba la huella (manual o, en enterprise, por atestación SSO del servidor; queda documentado como confianza en el servidor) y añade la clave del vault envuelta para ese miembro.
  - **Baja:** se rota la clave del vault. Los ítems nuevos usan la generación nueva y los antiguos se vuelven a cifrar de forma perezosa. **La baja no borra lo que el exmiembro ya vio**, así que la UI recomienda rotar credenciales y empuja hacia certificados de corta duración (§8).
  - **Permisos:** la lectura se controla por criptografía (tener la clave del vault). La escritura se controla dos veces: los clientes rechazan commits de dispositivos sin rol de edición en esa posición del manifiesto, y el servidor también los rechaza.

---

## 6. Sincronización

### 6.1 Modelo

Cada dispositivo **solo añade** a su propio registro:

```
vaults/<vault_id>/
  manifest/            entradas del manifiesto (firmadas)
  logs/<device_id>/    <seq>.seg  — lotes de sobres de ítems, firmados por el dispositivo
  snaps/<device_id>/   <epoch>.snap — instantánea compacta de cabezas
  acks/<device_id>     cursores leídos (para poder podar)
```

- **Pide muy poco al almacenamiento:** escribir un objeto nuevo y listar un prefijo. Nadie sobrescribe archivos de otro, así que no hacen falta bloqueos ni operaciones *compare-and-swap*, y el servidor queda simple. El modelo valdría también para una carpeta, S3 o WebDAV, pero esos backends no se ofrecen ([§6.2](#62-backends)).
- **Merge por relojes de campo** ([ADR-005](adr/ADR-005-sync-por-registros-de-dispositivo.md), medido en [S4](spikes/S4-sync.md)): cada revisión lleva, para cada campo, el reloj lógico híbrido de la escritura que lo puso (dentro del texto cifrado). Si hay dos cabezas, el núcleo se queda, campo a campo, con el reloj más reciente. No necesita el historial, así que podar es seguro; el merge a tres bandas desde el ancestro común perdía escrituras y quedó descartado. Las revisiones siguen formando un DAG por ítem (`parents`), para el historial y para los avisos: si dos equipos escribieron el mismo campo, la versión perdedora queda en el historial con un aviso en la UI. Borrar es escribir el campo `deleted`, que gana o pierde como cualquier otro.
- **Compactación:** instantáneas periódicas; los segmentos se podan cuando todos los dispositivos activos han confirmado lectura o pasa la ventana de retención.
- **Pruebas de convergencia** con `proptest`: ediciones concurrentes aleatorias deben converger al mismo estado en todos los dispositivos, sin perder ninguna escritura que nadie más vio.

### 6.2 Backends

Desde el 2026-11-13 hay un solo backend, y es de pago ([ADR-005](adr/ADR-005-sync-por-registros-de-dispositivo.md#revisión-del-2026-11-13), [ADR-006](adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)):

| Backend | Plan | Notas |
|---|---|---|
| Vaelik Cloud (el relay del servicio alojado) | **De pago**, con una cuenta gratuita y un periodo de prueba | Tiempo real por WebSocket, equipos, historial, recuperación y push |
| Carpeta local o de red, S3 / R2 / MinIO / B2, WebDAV y Git | Descartados | El modelo los admite, pero no se ofrecen |
| Relay Vaelik autoalojado | Descartado | No se ofrece servidor autoalojable |

El backend será un trait (`put_object`, `list(prefix, after)`, `get_object`, `watch?`). El relay añadirá `watch` (notificación) y el control de acceso. Las pruebas del núcleo usarán un backend en memoria o en un directorio, que la app no ofrecerá; hoy solo existe el prototipo de S4 (`spikes/s4-sync`).

---

## 7. Servidor (Go)

### 7.1 Monolito modular

Vaelik usa **Supabase Auth y datos gestionados en un proyecto propio de Vaelik bajo Hesperia Labs**. La aplicación local funciona sin cuenta. El alta, el inicio de sesión, la verificación y la recuperación de la cuenta pertenecen a Vaelik. La autorización de dispositivos y Sync corresponde al servidor Go del monorepo. La apertura del vault sigue siendo local e independiente de la cuenta y del pago. El [ADR-010](adr/ADR-010-monorepo-go-supabase.md) fija esta separación. El contrato y los retornos del navegador siguen abiertos en #62. La API permanece en `design_pending`. [Estado y límites](plan/estado.md).

La tabla conserva el inventario modular de horizonte del diseño anterior, no módulos desplegados ni alcance obligatorio del Go de la beta. Equipos/Enterprise quedan para fases posteriores.

| Módulo | Responsabilidad | Edición |
|---|---|---|
| `identity` | Integración con Supabase Auth, autorización/posesión y sesiones de dispositivo; contrato pendiente en #62/#39 | Base |
| `vaults` | Manifiestos, espejo de la ACL para aplicar permisos, invitaciones | Base |
| `objects` | Segmentos, instantáneas, cuotas, retención; disco o S3 | Base |
| `realtime` | WebSocket con aviso de cambios por vault | Base |
| `push` | Cliente de la pasarela APNs/FCM con carga opaca | Base |
| `admin` | Gestión básica de la instancia | Base |
| `ee/sso` | SAML 2.0 y vinculación de identidad a la organización | EE |
| `ee/scim` | Aprovisionamiento y desaprovisionamiento (provoca rotación de claves en los clientes) | EE |
| `ee/policy` | Políticas firmadas que el cliente aplica: IA sí/no, proveedores permitidos, exportación, grabación obligatoria, tiempos de bloqueo | EE |
| `ee/audit` | Eventos visibles para el servidor + eventos de auditoría firmados que envían los clientes; exportación a SIEM (syslog, HTTP, S3) | EE |
| `ee/recordings` | Grabaciones de sesión cifradas con la clave de grabación de la org, retención y visor | EE |
| `ee/console` | Consola web de la organización (miembros, dispositivos, políticas, auditoría): Go + templ + htmx dentro del binario | EE |

Facturación, autorización de entitlement y webhooks que requieran servidor se preparan en el mismo monorepo (#63), sin proveedor/rutas de tienda dados por cerrados. Edge Functions es alternativa secundaria. El trabajo Go/sync/cobro local aún no está en main ni desplegado; su publicación/licencia requiere conciliación.

### 7.2 Almacenamiento y API

- **Sin autoalojamiento** (decidido el 2026-11-13, [ADR-006](adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)): el servidor solo corre como servicio alojado.
- **Servicio alojado:** Supabase gestionado para Auth/datos; el despliegue del servicio Go está pendiente. Un proyecto de producción por ahora; aislamiento de ensayos, backups/restauración y topología pendientes en #40. No se presupone otra base de identidad ni proyecto alojado de staging.
- **Capa de persistencia:** interfaz `Store` sobre Postgres, con `sqlc` y migraciones probadas en CI. La implementación en SQLite, pensada para autoalojar con un único binario, deja de ser un requisito; C1 del [camino a la Community](plan/community.md#etapa-4--v06-servidor-y-cuentas-de-vaelik) decide si se conserva para las pruebas.
- **API objetivo:** HTTPS y notificaciones del relay, con contrato/fixtures versionados aún pendientes en #62. No se declara implementado un contrato de producción por existir un spike o un adaptador local. La API permanece cerrada `design_pending`. El servidor **no enlaza el núcleo Rust**.

### 7.3 Capacidad estimada (servicio alojado)

| Supuesto | Valor |
|---|---|
| Usuarios con sync | 50.000 |
| Ítems por usuario × tamaño | 500 × ~1,5 KB, unos 37 GB; ~110 GB con historial |
| Conexiones WebSocket simultáneas | ~30.000, con 2–3 nodos Go detrás de un balanceador |
| Grabaciones (enterprise) | 1.000 puestos × 2 h/día × ~50 KB/min ≈ 6 GB/día; 90 días son ~540 GB en S3 |

Es un servicio barato de operar. El cuello de botella no será el cómputo, sino el soporte y la seguridad operativa.

---

## 8. Integraciones

Sin hacer todavía: esto es lo previsto. `vaelik-integrations` tendrá dos interfaces:

- **`InventoryProvider`:** lista hosts y los crea como ítems *vinculados* (de solo lectura, refrescados). Tailscale (LocalAPI en escritorio, API con OAuth en móvil), AWS EC2, GCP, Azure, DigitalOcean, Hetzner y Proxmox. **Se ejecutan en el cliente con credenciales del vault**, así que el servidor sigue sin ver nada. Para equipos grandes hay un conector opcional autoalojado.
- **`CredentialBroker`:** consigue credenciales de corta duración antes de conectar.

| Plataforma | Mecanismo | Plataformas cliente | Fase |
|---|---|---|---|
| Tailscale SSH | Red del tailnet + autenticación "none" bien gestionada + descubrimiento de hosts | todas (en móvil vía la VPN del SO) | 3 |
| Vault / OpenBao | Login OIDC y firma de la clave pública con un rol del motor SSH, dando un certificado de minutos | todas | 4 |
| step-ca | Aprovisionador OIDC que emite un certificado SSH | todas | 4 |
| Teleport | `tsh` en el PATH (ProxyCommand y certificados) o VNet. Los binarios de Teleport no se empaquetan (licencia CE). | escritorio | 4 |
| Cloudflare Access | `cloudflared access ssh` como ProxyCommand | escritorio | 4 |
| AWS SSM | `aws ssm start-session` como ProxyCommand | escritorio | 4 |

**Pipeline de conexión:** `resolver configuración → broker (cert) → transporte (directo | proxy | ProxyCommand | cadena de saltos) → autenticación → sesión`. Cada etapa emite eventos para la UI ("obteniendo certificado de Vault…").

---

## 9. IA

Sin hacer todavía (fase 3): esto es lo previsto.

- **Servidor MCP local** (por stdio, o HTTP en localhost con token): herramientas `list_hosts`, `describe_host`, `run_command`, `open_session`, `sftp_get`, `sftp_put` y `start_forward`.
  - Cada herramienta pide **aprobación en la app** salvo que esté en una lista permitida por host o comando.
  - **El agente nunca recibe claves ni contraseñas**: el núcleo ejecuta y devuelve stdout y stderr.
  - Cada acción queda en un registro local.
- **Asistente en la app:** comando a partir de lenguaje natural, explicación de errores sobre la salida seleccionada, generación de snippets y resumen de la sesión.
  - **Proveedores:** cualquier endpoint compatible con OpenAI, Anthropic o Gemini, más Ollama o LM Studio. Las claves se guardan en el vault (E2EE).
  - **Antes de enviar** se redactan los secretos (claves, tokens, `password=`) y solo se envía lo seleccionado.
- **Desactivado por defecto** y sin telemetría. Una política de organización puede desactivarlo o limitar los proveedores.
- **No ofrecemos inferencia alojada** ([ADR-008](adr/ADR-008-ia-mcp-y-byok.md)). Si algún día se ofrece, será un extra medido, nunca necesario.

---

## 10. Registros, auditoría y grabación

| Capacidad | Dónde | Plan |
|---|---|---|
| Historial de sesiones local (cuándo, host, duración) y reproducción asciicast v2 | Cliente, cifrado con una clave del vault desde la v0.4 ([D0-2](THREAT_MODEL.md#11-decisiones-que-salen-de-d0)) | Gratis |
| Historial de comandos (shell history) por host | Cliente, sincronizable en el vault | Gratis en local; sincronizarlo, con el plan de pago |
| Auditoría de equipo (quién accedió a qué vault, altas y bajas, exportaciones) | Servidor y eventos firmados de los clientes | Team (básica) / Enterprise (SIEM) |
| **Grabación en modo cumplimiento** | El cliente graba por política, cifra para la org, sube por partes encadenadas con hash y el servidor retiene | Enterprise |
| Grabación **imposible de eludir** | Requiere un proxy o bastión: integrar Teleport, Tailscale o Boundary, o una pasarela propia en el futuro | Enterprise / revisión futura |

Hay que ser honestos con el cliente: la grabación hecha en el cliente es una atestación, no un control. Un usuario con un cliente modificado puede evitarla. La documentación lo dirá y recomendará la integración con la plataforma de acceso cuando el requisito sea normativo.

---

## 11. Seguridad y cadena de suministro

- **Modelo de amenazas** (documento aparte, [`THREAT_MODEL.md`](THREAT_MODEL.md)):
  - Atacantes considerados: el servidor (comprometido o curioso), la red, otro miembro del equipo malicioso, el robo del dispositivo (bloqueado o desbloqueado), las dependencias y builds troyanizadas (instaladores falsos de clientes SSH distribuidos con anuncios patrocinados) y los agentes de IA.
  - Fuera de alcance: un dispositivo comprometido mientras está desbloqueado.
- **En código** (hecho, salvo lo marcado):
  - `zeroize` para los secretos;
  - bloqueo automático y elección de la protección al empezar. No hay acción de copiar secretos guardados o kit; caducidad y exclusión del historial se exigen antes de añadirla;
  - pruebas de propiedades (`proptest`) en lo que llega de fuera: los importadores, con los decodificadores de Termius, `known_hosts`, los archivos de clave, el sobre cifrado, las copias del vault y Telnet; `cargo-fuzz` en CBOR y VT, pendiente;
  - vectores criptográficos: RFC 9180, HPKE con X-Wing, RFC 9106 y los propios del sobre, las contraseñas, el kit y el paquete de cuenta;
  - interoperabilidad en la CI contra OpenSSH y Dropbear en contenedores (S2) y contra el OpenSSH de Windows; Tailscale SSH y Teleport, pendientes.
- **En builds** (pendiente; la firma y la notarización, antes del lanzamiento):
  - firma en todas las plataformas;
  - notarización en macOS;
  - SBOM (CycloneDX) y procedencia SLSA;
  - firmas Sigstore de los artefactos;
  - builds reproducibles del núcleo;
  - feed de actualizaciones firmado con Ed25519.
- **Auditoría externa** del núcleo criptográfico y del protocolo de sync **antes de lanzar Vaelik Cloud**, y otra del servidor EE antes de vender Enterprise.
- **Privacidad:** sin telemetría; informes de fallos solo con consentimiento y sin datos de sesión. Todavía no se comprueba si hay actualizaciones; cuando se haga, se podrá desactivar.

---

## 12. Repositorio y licencias

Todo el repositorio tiene todos los derechos reservados ([LICENSE](../LICENSE)), a nombre de José Manuel Cotarelo Linares (Hesperia Labs).

```
vaelik/
├── core/         Rust (workspace)
├── app/          Flutter
├── spec/         Formatos del vault, las claves y las copias
├── spikes/       Prototipos de la fase 0 (no es producto) y los servidores SSH de prueba
├── vendor/       Dependencias con cambios propios (russh)
├── tool/         Preparar el equipo, CI en local y licencias
├── assets/       Marca
└── docs/         Arquitectura, ADRs, amenazas, operación
```

- **Servidor previsto en el mismo monorepo:** su código local aún no está integrado en main. La licencia/publicación se debe conciliar antes de publicar código ([ADR-010](adr/ADR-010-monorepo-go-supabase.md)); esta decisión no cambia LICENSE. El árbol de arriba enumera las rutas presentes en main.
- **Abrir el código del cliente no está decidido** ([ADR-011](adr/ADR-011-nombre-y-marca.md)). El plan de noviembre era publicarlo con GPL-3.0 al lanzar la Community ([ADR-007](adr/ADR-007-licencias-y-contribuciones.md#revisión-del-2026-11-13)). Mientras no se abra, no valen los canales que lo exigen: la firma gratis de SignPath en Windows y F-Droid.
- **Contribuciones de fuera:** no se aceptan. Si algún día se aceptan, con CLA en todo el repositorio, para poder ofrecer el cliente con la licencia que haga falta.
- **Lista pública de "siempre gratis"**, en borrador desde la v0.1, cambiada el 2026-11-13 y en vigor desde el lanzamiento: el cliente completo en local y sin cuenta, con el vault cifrado, su recuperación y sus copias de seguridad, y la exportación completa. La sync no está en la lista. Desde el lanzamiento no se recortará: recortar lo que ya era gratis es lo que rompe la confianza. Que sea gratis no significa que su código sea abierto.

---

## 13. Distribución y actualizaciones

| Plataforma | Canales | Actualización | Estado |
|---|---|---|---|
| macOS | DMG notarizado, cask de Homebrew | Sparkle (feed firmado) | DMG firmado ad hoc y cask de Homebrew (tap propio); notarización y Sparkle, pendientes |
| Windows | MSIX/MSI firmados, winget, Scoop | WinSparkle o MSIX App Installer | Un zip sin firmar en cada release; lo demás, pendiente |
| Linux | Flatpak (Flathub), AppImage, .deb y .rpm | Del propio gestor de paquetes / AppImageUpdate | Un tar.gz en cada release, para x86_64 y arm64, con un instalador para el usuario que lo añade al menú. La CI lo comprueba en el sistema que fija `app/tool/linux/check-package.sh`; la versión mínima está por decidir. Lo demás, pendiente |
| iOS | App Store, TestFlight | App Store | Builds de depuración para el simulador; firma y tiendas, pendientes ([plan móvil](plan/movil.md)) |
| Android | Google Play y APK en GitHub (F-Droid, solo si se abre el código) | Tienda | APK de prueba, con la clave de depuración (CI); firma y tiendas, pendientes ([plan móvil](plan/movil.md)) |
| Servidor | No se distribuye: solo corre como servicio alojado (2026-11-13) | Migraciones automáticas con copia de seguridad previa | Pendiente |

Se reutilizan los documentos de Arveil `CLIENT_RELEASES.md`, `CLIENT_UPDATES.md` y ADR-010.

---

## 14. Estrategia de pruebas (resumen)

Lo que ejecuta GitHub Actions (`.github/workflows/ci.yml`) y lo que no:

| Nivel | Se ejecuta en la CI | No se ejecuta en la CI |
|---|---|---|
| Núcleo | En los tres sistemas: unitarias, `proptest` (§11), vectores criptográficos, y vaults y datos locales de versiones publicadas. Además, compila entero para Android y en parte para iOS | `cargo-fuzz`, sin usar. Las propiedades del merge solo se prueban en el prototipo de S4, hasta que haya sync |
| Interoperabilidad | En Linux, los servidores de S2: OpenSSH 8.9, 9.2 y 10.0, y Dropbear. En Windows, su propio OpenSSH: shell, archivos y un túnel | Tailscale SSH y Teleport |
| Terminal | Pruebas del motor y del render | `vttest`, los anchos Unicode y los programas reales, a mano con `make conformance`; `esctest`, sin usar |
| App | En los tres sistemas: análisis, unitarias y de widgets, el puente con el núcleo (`ffi_test`) y la galería de pantallas. En Linux y macOS, las de ventana y accesibilidad (`ui_test` y `a11y_test`). En Linux, la interfaz de teléfono (`mobile_test`). El APK de Android se compila | Dispositivos reales; las de ventana y accesibilidad en Windows; la app de iOS, que se compila con `tool/ci.sh` en un Mac |
| Paquetes | En Linux, el paquete se abre, se instala y se desinstala en un sistema limpio, al cambiar `app/linux` o los scripts que lo empaquetan, y en cada etiqueta de versión. En Windows, la ventana del paquete se prueba fuera de las PR | La instalación en equipos reales |
| Servidor y sync | — | Todo: no están en `main` |

Una PR que solo cambia documentos se queda en Linux. Los prototipos de `spikes/` tienen su propio workflow.

---

## 15. Hoja de ruta con puertas

La tabla conserva la visión arquitectónica original. Para el orden y las versiones
vigentes prevalecen el [plan Community](plan/community.md) y el
[estado verificable](plan/estado.md), reconciliados el 2026-11-14: v0.4 vault,
v0.5 motor de sync, v0.6 servidor/cuentas y v0.7 operación pública. Desde el
2026-11-13 toda la sync se plantea de pago y alojada, sin backends de
almacenamiento propio ni servidor autoalojable ([ADR-006](adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)).
La beta con pago desde salida de #67 exige móvil validado; su base ya está integrada por #69. La secuencia anterior de publicaciones de la tabla es historia.
Equipos/IA y Enterprise quedan después, sin versión comprometida.
Serie, FIDO2 y Mosh mediante `mosh-client` ya tienen soporte básico de escritorio
en la etapa 1; el cliente Mosh clean-room para Windows y móvil sigue pendiente.

| Fase | Contenido | Puerta de salida |
|---|---|---|
| **0 · Spikes** (4–6 sem.) | S1 terminal (`alacritty_terminal` vs `libghostty-vt`, ambos con render propio en Flutter); S2 interop de `russh` + build en iOS/Android (`aws-lc-rs` vs `ring`); S3 `flutter_rust_bridge` con streams + firmante Secure Enclave y Keystore; S4 formato de sync sobre carpeta y S3 con `proptest`; S5 teclado e IME en Android y escritorio; S6 selección de HPKE/X-Wing (`hpke-rs` + libcrux vs `hpke`) | ADR-002, ADR-003 y ADR-004 aceptados con números medidos |
| **1 · MVP local** (v0.1–0.3) | Escritorio. Hosts, grupos y tags con herencia; keychain (generar e importar); identidades; known hosts; terminal con pestañas, división y difusión; SFTP; port forwarding L/R/D; saltos; proxy y ProxyCommand; snippets; terminal local; importadores (ssh_config, PuTTY, MobaXterm, Termius); temas; paleta; historial local. **Sin cuenta.** | Usable a diario por el equipo; importadores probados con exportaciones reales |
| **2 · Vault y sync** (v0.4–0.6) | Cifrado, desbloqueo biométrico, kit de recuperación; el motor de sync y el servidor con cuentas, que es su único backend; claves Secure Enclave y Keystore; agente SSH y CLI; firma y notarización antes de publicar; **lanzamiento de la Community de escritorio** (el cliente completo, en local); **apps de Android e iOS**, después de ese lanzamiento y antes de cobrar (decidido el 2026-11-13); **lanzamiento de Vaelik Cloud Sync**, de pago | Auditoría externa del núcleo y el sync superada; convergencia probada |
| **3 · Equipos e IA** (v0.7–0.9) | Vaults de equipo con manifiesto, roles, invitaciones y OIDC; auditoría básica; **plan Team alojado**; Tailscale; MCP; IA BYOK o local; modo agente móvil (dictado, adjuntos, teclas, `tmux -CC`, reenganche) | 3 equipos piloto pagando |
| **4 · Enterprise** (1.x) | SAML, SCIM, políticas, grabación en modo cumplimiento, SIEM, consola EE, Vault, OpenBao, step-ca, Teleport, Cloudflare, SSM, inventario cloud, FIDO2, TPM, **Mosh**, serial; autoalojar para empresas, por decidir entonces ([ADR-006](adr/ADR-006-servidor-open-core.md#revisión-del-2026-11-13)) | Primer contrato enterprise y segunda auditoría |

---

## 16. Riesgos y qué revisar al crecer

| Riesgo | Mitigación |
|---|---|
| Calidad del terminal en Flutter (IME, rendimiento, accesibilidad) | S1 pasó en macOS (60 fps, eco p95 16,5 ms); falta probarlo en dispositivos móviles, también con su lector de pantalla. En el peor caso, vistas nativas por plataforma solo para el terminal. Ya no hay un plan B en Dart puro mantenido. |
| Huecos de `russh` (firma `sk-*`, móvil sin CI, `ssh-key` en RC) | CTAP2 propio; nuestro CI en iOS y Android; contribuir upstream; fork temporal si hace falta |
| Dependencias con poco mantenimiento (`portable-pty`, `serialport`) | Fijar versiones; fork si hace falta |
| Experiencia de distribución de claves en equipos sin servidor de confianza | Atestación SSO opcional; huellas visibles; documentar el modelo de confianza |
| Complejidad del sync por registros | Pruebas de propiedades desde la fase 0; formato en `spec/` con versión |
| Límites de segundo plano en iOS | tmux y reenganche primero; Mosh después |
| Alcance excesivo para un equipo pequeño | Fases con puerta; nada de la fase 4 antes de tener clientes Team |
| Mercado con alternativas consolidadas y nuevas | Ejecución: móvil, auditoría, integraciones e importadores |
| Responsabilidad legal por custodiar credenciales y la Ley de Ciberresiliencia de la UE | Analizar la CRA antes de la fase 2; política de divulgación de vulnerabilidades desde la v0.1 |

**Qué revisar si crecemos:**
- pasar de Postgres único a particiones por tenant y de `LISTEN/NOTIFY` a NATS;
- una pasarela SSH propia para grabación que no se pueda eludir;
- un sistema de plugins WASM (Extism) para integraciones de la comunidad;
- un **cliente web** (el núcleo compilado a WASM, sobre un relay con túnel);
- módulo criptográfico FIPS (`aws-lc-rs`) para el sector público.

---

## 17. Versiones y verificación

Comprobado el 2026-10-08 en crates.io, pub.dev, go.dev, el canal estable de Rust y los repositorios. Son **candidatos iniciales**: se fijan con lockfiles al crear el repositorio y se revisan en cada fase. Las versiones en uso son las de los lockfiles; esta tabla conserva la comparación de octubre, con alguna nota posterior. No se adopta "la última versión" sin pasar los spikes.

| Componente | Versión (fecha) | Licencia | Estado / nota |
|---|---|---|---|
| Rust | 1.99.0 (2026-10-01) | MIT/Apache | — |
| Go | 1.27.2 (2026-10-08) | BSD-3 | La línea 1.26.x sigue soportada |
| Flutter / Dart | 3.47.6 / 3.13.5 (2026-10-01) | BSD-3 | — |
| `flutter_rust_bridge` | 2.13.0 (2026-08-23) | MIT | La misma que usa Arveil; 2.14 en beta |
| `russh` | 0.64.1 (2026-10-05) | Apache-2.0 | **Elegido para escritorio** (S2: 83 de 83 en la matriz de interoperabilidad); sin CI móvil propia |
| `russh-sftp` | 3.0.1 (2026-09-28) | Apache-2.0 | Activo |
| `ssh-key` | 0.7.0-rc.11 (fijada por `russh`); estable 0.6.7 | Apache/MIT | Verifica `sk-*` pero no firma. #620 resuelto por #623, aún sin versión publicada con el arreglo a 2026-11-11; lectura local de escalares cortos con mínimo de 24 bytes de magnitud (ADR-003) |
| `alacritty_terminal` | 0.26.0 (2026-04-06) | Apache-2.0 | **Descartado** como motor (S1); solo referencia de pruebas |
| `libghostty-vt` | Commit `9ad3c422` de Ghostty (`main`, 2026-11-20; API 1.0) | MIT | **Elegido** (ADR-002). Zig 0.17.1 |
| `xterm` (Dart) | 4.0.0 (2024-02-27) | MIT | **Descartado:** sin versiones desde 2024 |
| `hpke-rs` | 0.8.0 (2026-10-07) | MPL-2.0 | Dentro de libcrux (verificado formalmente); X-Wing draft-06 |
| `hpke` (rozbb) | 0.14.1 (2026-09-06) | MIT/Apache | X-Wing draft-10; sin auditar |
| `ml-kem` / `x-wing` | 0.3.2 / 0.1.1 | MIT/Apache | Sin auditar |
| `rmcp` (SDK MCP oficial) | 3.5.1 (2026-10-05) | Apache-2.0 | Especificación MCP 2026-07-28 |
| `portable-pty` | 0.9.0 (2025-02-11) | MIT | Sin publicar desde hace unos 20 meses |
| `serialport` | 4.10.1 (2026-09-08) | MPL-2.0 | Busca mantenedores; sin iOS |
| mosh | 1.4.0 (2022-10-27) | GPL-3.0+ (excepción OpenSSL) | **No se enlaza** ([ADR-009](adr/ADR-009-mosh-clean-room.md)) |
| Eternal Terminal | 7.0.0 (2026-07-07) | Apache-2.0 | Transporte opcional futuro |
| Tauri (alternativa descartada) | 2.12.1 (2026-09-30) | MIT/Apache | 51 issues abiertos de iOS y 91 de Android |
