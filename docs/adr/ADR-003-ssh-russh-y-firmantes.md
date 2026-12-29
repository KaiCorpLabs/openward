# ADR-003 — SSH con `russh` y firmantes intercambiables

- **Estado:** **aceptado para escritorio** (2026-10-13), con los números del [spike S2](../spikes/S2-ssh.md#9-resultados-s26). Los firmantes de plataforma (S3) y la ejecución en móvil siguen pendientes.
- **Fecha:** 2026-10-08 (propuesto); 2026-10-13 (escritorio aceptado).
- **Alcance:** transporte y autenticación SSH, SFTP y origen de las firmas.

## Contexto

Necesitamos un cliente SSH embebible en Rust que funcione en las 5 plataformas, con agent forwarding, túneles, saltos, certificados y, después, llaves hardware. Las claves pueden vivir en sitios muy distintos: el vault, un agente externo, Secure Enclave, Android Keystore, TPM, una llave FIDO2 o un certificado de corta duración emitido por Vault o step-ca. La UI no debe saber de dónde viene cada firma.

## Decisión

- **`russh`** como cliente SSH y **`russh-sftp`** para SFTP. **`ssh-key`** (RustCrypto) para parsear claves y certificados OpenSSH.
- Trait **`Signer`** (`public_key()`, `algorithms()`, `async sign(data)`) con estas implementaciones: software (vault), agente externo, Secure Enclave, Android Keystore, TPM, FIDO2 y un envoltorio de certificado. En Apple y Windows se llama a las APIs nativas desde Rust; en Android se hace una devolución de llamada a Kotlin a través del bridge.
- **El transporte es un stream genérico:** TCP directo, proxy HTTP o SOCKS5, ProxyCommand (escritorio) o un canal `direct-tcpip` de otra sesión (cadenas de saltos). Así todas las combinaciones se componen.
- **Known hosts** y su política viven en el núcleo, no en la UI.

**Lo que ya está verificado (2026-10-08, `russh` 0.64.1, Apache-2.0, muy activo):**

- **Kex poscuántico:** `mlkem768x25519-sha256` implementado y preferido por defecto; `sntrup761` no está.
- **Certificados de cliente:** con clave propia o con firmante externo.
- **Trait `auth::Signer`** (`auth_sign`), que podemos implementar para Secure Enclave, Keystore o una devolución de llamada.
- **Agent forwarding.**
- **Forwarding:** local (`direct-tcpip`), remoto (`tcpip_forward`) y de sockets Unix.
- **RSA:** `rsa-sha2-256/512`.
- **Otros:** Terrapin strict-kex, `hostkeys-prove`, formato PPK, keyboard-interactive y GSSAPI. Backend criptográfico `aws-lc-rs` (por defecto) o `ring`.

**Lo que tenemos que construir o validar nosotros:**

- **Forwarding dinámico (SOCKS):** no viene incluido; se implementa un servidor SOCKS5 local sobre `direct-tcpip`.
- **FIDO2/`sk-*`:** `russh` acepta la firma por un `Signer` externo o por un agente (PR #701, v0.61.1). Pero `ssh-key` solo verifica `sk`, no firma, así que la parte CTAP2 la ponemos nosotros (`libfido2` o `ctap-hid-fido2` en escritorio). [#219](https://github.com/Eugeny/russh/issues/219)
- **Móvil:** el CI de `russh` no prueba iOS ni Android (solo `wasm32-wasip1`). Nuestro CI compilará y ejecutará en ambos, y elegiremos entre `aws-lc-rs` y `ring` para móvil en el spike.
- **Aviso RUSTSEC-2023-0071 (Marvin) en `rsa`:** sin versión corregida. Afecta a las operaciones con clave privada RSA, que en un cliente son solo la firma al autenticarse con una clave RSA propia; la verificación de claves de host usa la pública y no se ve afectada. Recuperar la clave exige muchísimas firmas cronometradas, y aquí hay una por inicio de sesión. Queda ignorado en `cargo-deny` con esta justificación; la app recomienda Ed25519 al generar claves y se revisa cuando `rsa` publique una versión de tiempo constante.
- **`ssh-key` 0.7 sigue en RC** (`0.7.0-rc.11`) y `russh` la fija con `=`. Habrá cambios al publicarse la 0.7.0. Esta versión rechaza una de cada 512 claves P-256 de `ssh-keygen`, las que tienen el escalar en 31 bytes. [RustCrypto/SSH#620](https://github.com/RustCrypto/SSH/issues/620) se cerró como resuelto el 2026-11-10 con la [PR #623](https://github.com/RustCrypto/SSH/pull/623): permite escalares cortos, manteniendo un mínimo de **24 bytes de magnitud**, sin contar los ceros iniciales. La propuesta del informe de eliminar el mínimo fue rechazada.
  - **Comprobado el 2026-11-11 en [crates.io](https://crates.io/crates/ssh-key/versions):** la última publicada es `0.7.0-rc.12`, del 2026-11-09, anterior al arreglo. Tanto `russh` 0.64.1 como la última [0.65.1](https://docs.rs/crate/russh/0.65.1/source/Cargo.toml) fijan `=0.7.0-rc.11`; `openward-app` y `openward-fido` también la fijan directamente. Todavía no se puede incorporar el arreglo mediante una actualización de versiones publicadas.
  - **Mientras tanto:** `openward-ssh::keyfile` rellena el escalar corto y exige ese mínimo de 24 bytes. También comprueba las claves que la biblioteca ya leía y las descifradas: rellenarlas con ceros no permite saltarse el límite. Conservamos las dependencias publicadas y sus versiones actuales. Cuando `russh` admita una versión corregida, se actualizarán también las dependencias directas de `openward-app` y `openward-fido` y se retirará el relleno local conservando las pruebas.

**Puerta del spike S2:** interoperabilidad con OpenSSH 8.x–10.x, Dropbear, Windows OpenSSH y Tailscale SSH (autenticación, certificados, L/R/D, saltos anidados, 2FA y kex poscuántico negociado), compilando y ejecutando en iOS y Android.

**Resultado de S2 en escritorio (2026-10-13):**
- **Matriz:** 83 de 83 pruebas en verde con OpenSSH 8.9, 9.2 y 10.0 y Dropbear 2025.88. Cubre autenticación (incluidos 2FA y certificados de usuario y de host), agente y su reenvío, L/R/D, saltos dobles, ProxyCommand y keepalive.
- **Kex poscuántico** negociado con OpenSSH 10.0 y con Dropbear.
- **Rendimiento:** 266–386 MiB/s por canal, a la par que OpenSSH.
- **Terminal completo por SSH:** eco p95 de 19,1 ms, dentro de la puerta de S1.
- **Builds:** compila para iOS y enlaza para Android.
- **Pendiente:**
  - Windows OpenSSH y Tailscale SSH, a mano antes de la v0.1;
  - ejecución en móvil (fase 2).
- **Hueco encontrado:** con OpenSSH 9.0–9.8 no hay kex poscuántico, porque esos servidores ofrecen `sntrup761`, que `russh` no tiene.

**Puerta del spike S3:** firma con Secure Enclave (macOS) y Keystore (Android) a través del trait, sin exportar la clave.

## Alternativas

| Alternativa | Ventaja | Por qué no |
|---|---|---|
| `libssh2` / `libssh` vía FFI | Madurez, uso masivo | C sin seguridad de memoria; agent forwarding y extensibilidad de firmantes limitados; builds móviles más incómodas |
| `ssh2-rs` (bindings de libssh2) | API conocida | Hereda los límites de libssh2 |
| Ejecutar el binario `ssh` de OpenSSH | Máxima compatibilidad | No existe en iOS ni Android; poco control para la UI, los firmantes y el SFTP integrado |
| `golang.org/x/crypto/ssh` vía gomobile | Muy maduro | Mete Go en el cliente; dos runtimes en móvil |

## Consecuencias

Dependemos de un proyecto open source con un mantenedor principal (unas 1.900 estrellas). Hay que presupuestar contribuciones upstream (firma `sk-*` en `ssh-key`, CI móvil, casos raros de servidores) y tener una matriz de interoperabilidad en CI. Las alertas de seguridad corregidas en la 0.64.0 y la 0.64.1 obligan a vigilar los avisos de seguridad (`cargo-audit`) y a actualizar con rapidez. Los firmantes de plataforma necesitan código `unsafe` o FFI aislado en crates aparte y revisado.

## Revisión del 2026-11-06: llaves FIDO2 en escritorio

Con P3 del [camino a la Community](../plan/community.md#p3--llaves-fido2-y-certificados):

- **La firma `sk-*`** la hace el crate `openward-fido`. Pide a la llave una aserción CTAP2 para la aplicación `ssh:` sobre `SHA-256` de los datos, y monta con ella la firma de OpenSSH: la de la llave, sus flags y su contador (`PROTOCOL.u2f`). `ssh-key` la verifica, así que las pruebas la comprueban como lo hace el servidor.
- **La llave** se habla por un trait `Authenticator`:
  - en escritorio, `ctap-hid-fido2` por USB HID, con `aws-lc-rs` y sin `libfido2`;
  - en las pruebas, uno por software que firma igual.
- **`russh`** recibe la firma por una función (`auth_signed`, sobre su `Signer`), que corre fuera del runtime porque espera el toque.
- **Linux:** compilar pide `libudev-dev` (`hidapi`), y la app usa `libudev.so.1`, que traen todas las distribuciones con systemd. La licencia de HIDAPI (la opción BSD) va en las licencias de la app.
- **Windows** no deja hablar con una llave FIDO a un programa sin permisos de administrador. Ahí la llave va por el agente de OpenSSH de Windows, que usa WebAuthn, y la app lo dice.
- **`verify-required` es de la credencial** (2026-12-28, [CX-106](../plan/auditoria-0.4-hallazgos.md#cx-106)). Se crea con la extensión credProtect en su nivel más alto (`userVerificationRequired`), y se comprueba en la respuesta de la llave. Antes solo se marcaba en los flags del archivo, que cualquiera puede cambiar. Una llave sin PIN o sin credProtect no hace esas claves.
- Continuación D4 (2026-11-13): [firma SSH Secure Enclave v1](../../spec/secure-enclave-ssh-v1.md) implementada en macOS con P-256/Touch ID, sin exportar la clave privada; la validación física con el bundle real sigue en #33. Keystore/Android y la validación completa de S3 siguen pendientes.

## Revisión del 2026-12-28: agente, certificados y claves cifradas

Con el bloque de autenticación de Q4 de la [auditoría de la 0.4](../plan/auditoria-0.4.md#q4--conexión-terminal-y-registros-43-jornadas):

- **El agente ofrece identidades, no solo claves.** Un certificado se puede ofrecer con una identidad y firmar con otra: el que está en un archivo lo firma la clave que tiene el agente. Las identidades se agrupan por clave, y cada una va primero con sus certificados. Los certificados de las claves que el host no nombra esperan al final, o al primer archivo que tenga que pedir su frase de paso o su PIN: así no gastan los intentos (`MaxAuthTries`, 6 por defecto) de las claves que sí nombra ni dos para la contraseña: la guardada puede haber caducado. Los que no caben no se ofrecen. `ssh` los ofrece en el orden del agente, y con muchos se queda sin intentos.
- **El parche de `russh`** ([`OPENWARD_PATCH.md`](../../vendor/russh-0.64.1/OPENWARD_PATCH.md)) deja fuera una identidad del agente que no se sabe leer, en vez de quedarse sin ninguna. También borra de la memoria sus copias de cada clave OpenSSH, PEM o PKCS#8 que lee; las de PuTTY las lee `ssh-key`, que no borra las suyas.
- **Los certificados RSA** se firman aquí con el algoritmo con el que se ofrecen (`rsa-sha2-512` o `rsa-sha2-256`, según lo que admita el servidor). `russh` ofrecía `ssh-rsa-cert-v01` y firmaba con SHA-512.
- **Las claves cifradas en PEM antiguo y PKCS#8 se descifran en `openward-ssh::keyfile`,** y `russh` lee el resultado como una clave sin frase de paso. De las primeras solo sabía AES-128 con RSA, y no distinguía entre «falta la frase», «no es esa» y «no se admite». Se añaden como dependencias directas `pkcs8`, `md5` y `signature`, que ya estaban en el árbol, con 3DES y SHA-1 solo para leer claves antiguas.
- **Lo que cuesta abrir una clave lo dice su archivo,** y tiene un tope: 1 GiB de memoria, 10 millones de rondas de PBKDF2, 10 000 de bcrypt en las de OpenSSH (`ssh-keygen -a`) y, en las de PuTTY, 16 GiB entre memoria y pasadas de Argon2. Por encima no se intenta.
- **DES, PBES1 y los cifrados de PKCS#12** quedan fuera, y se dice por su nombre. DES también lo dejó fuera OpenSSL 3, salvo con su proveedor `legacy`.
- **Las claves RSA del usuario no firman con SHA-1** (2026-12-29, [CX-126](../plan/auditoria-0.4-hallazgos.md#cx-126)), salvo en los hosts con `legacy_host_keys`, que hasta ahora solo valía para la clave del servidor. La firma sale de lo que el servidor anuncia en `server-sig-algs`. Si no anuncia nada, se prueba una sola vez, con `rsa-sha2-256`: cada rechazo cuenta para el `MaxAuthTries` del servidor. `ssh`, desde la 8.8, en ese caso ni la ofrece. Tampoco se ofrece a Paramiko anterior a la 2.9 ni a libssh anterior a la 0.8.3, que en vez de rechazar una firma que no conocen cortan o callan. El parche de `russh` da la lista entera, porque su función responde lo mismo a quien no anuncia nada y a quien no admite RSA.

## Validación y revisión

Aceptado para escritorio con la matriz de S2 en verde, que corre en la CI de Linux en cada push contra servidores reales. La parte de firmantes se acepta con S3 funcionando en dos plataformas. Reabrir si `russh` deja de mantenerse más de 6 meses o si hay un fallo de seguridad sin corregir en el transporte.
