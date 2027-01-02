# Android e iOS

- **Estado del 15 de diciembre de 2026** · La [PR #69](https://github.com/KaiCorpLabs/openward/pull/69) incorporó la base móvil a `main`. [#68](https://github.com/KaiCorpLabs/openward/issues/68) sigue abierta por las pruebas físicas, firma, distribución y validación de cuenta, sincronización y pago.
- **Base:** [ADR-001](../adr/ADR-001-rust-core-flutter-go.md), [ADR-010 vigente](../adr/ADR-010-monorepo-go-supabase.md), [ARCHITECTURE §3.7](../ARCHITECTURE.md#37-móvil) y [decisiones](community.md#decisiones-del-2026-11-13). La misma app Flutter y núcleo Rust en las cinco plataformas; Go mínimo en el monorepo y Supabase gestionado para Auth/datos.
- **Seguimiento:** #68, contrato [#62](https://github.com/KaiCorpLabs/openward/issues/62), motor #38, backend #39, UX #64, pago #63, seguridad #65, distribución #41 y aceptación #42. El [plan maestro #67](https://github.com/KaiCorpLabs/openward/issues/67) exige móvil validado para la beta con pago desde salida; la antigua secuencia escritorio → móvil → cobro queda como historia.

## Alcance de la evidencia

**Código integrado.** Los resultados de simulador y emulador proceden de #69. La [CI del 13 de diciembre](https://github.com/KaiCorpLabs/openward/actions/runs/49135295502) sobre [`dd7bca9`](https://github.com/KaiCorpLabs/openward/commit/dd7bca9432b5377f5e78405d655582df17d37bb2) generó un APK de depuración y realizó una comprobación parcial del núcleo para iOS. Ninguno de estos resultados acredita una prueba física.

**Servicio alojado.** El [estado del proyecto](estado.md#trabajo-pendiente-de-integración) separa los ensayos locales anteriores del trabajo pendiente de integración. El inicio de sesión, la recuperación y la revocación de dispositivos con el servicio real siguen pendientes.

**Salida pendiente.** S1.2, S2, S3 y S5, biometría y firma en dispositivos reales, cuenta y recuperación, revisión de seguridad, pagos y tiendas. El kit y las opciones de cifrado del vault local se prueban por separado de la recuperación remota.

## Qué hay

**La app es la de `app/`, no una copia.** Se añaden `app/android/` y `app/ios/`, y lo que cambia en un teléfono se decide en un solo sitio, `lib/core/platform.dart` (`Device`): lo que no existe allí se oculta en vez de fallar.

**Núcleo (Rust).**
- Compila para `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `aarch64-linux-android` y `x86_64-linux-android`. libghostty-vt se construye para los cuatro con `build-libghostty.sh`.
- `libc` 0.2.191: la 0.2.190 dejó `_dyld_*` solo en macOS y rompía `backtrace` (de `flutter_rust_bridge`) en iOS.
- Solo de escritorio, sin backend en el teléfono: las llaves FIDO2 por USB HID (`openward-fido` sin `hid`: el autenticador responde «el sistema no deja hablar con la llave») y los puertos serie (`openward-serial` sin `serialport`: en iOS enlazaba símbolos de IOKit de macOS).
- **iOS:** el Keychain y el Secure Enclave usan el mismo código que macOS (`security-framework`), con `use_protected_keychain` y sin `ignore_legacy_keychains`, que en iOS no existe.
- **Android:** el Keystore, a través de `VaultKeystore.kt`, al que el núcleo llama por JNI. `MainActivity` carga la librería con `System.loadLibrary` antes que Flutter, y `JNI_OnLoad` (`openward-ffi/src/android.rs`) le pasa la VM y la clase. La clave de 32 bytes vuelve a Rust y nunca pasa por Dart. Desbloqueo biométrico con BiometricPrompt y `CryptoObject` en cada uso (AES-256-GCM, StrongBox si lo hay, invalidada al cambiar las huellas); «Más tarde» con una clave del Keystore sin biometría.
- Nuevo `NativeProtection.biometric`: Face ID o Touch ID en iOS, huella o rostro en Android.
- **Carpetas de datos y del vault:** en el teléfono no se comprueba quién es el dueño de cada carpeta padre (AM-3), porque el contenedor de la app es del sistema (`/data/user/0` es de `system`, 0771). La carpeta sigue siendo 0700 y del usuario de la app.
- **Android:** `HOME` y `TMPDIR` apuntan a las carpetas de la app antes de cargar el núcleo; sin ellas, `~/.ssh`, `known_hosts` y los temporales no tenían dónde ir.

**Interfaz.**
- **Teléfono** (lado corto de menos de 600 en Android o iOS, también girado):
  - una barra superior: menú, el título de la pestaña (un toque lista todas, con «Inicio»), buscar, número de pestañas y un menú de acciones;
  - la barra lateral entera en un cajón;
  - debajo de una sesión, la **barra de teclas** (`terminal/key_bar.dart`): Esc, Tab, Ctrl y Alt fijos (un toque, la siguiente tecla; dos, hasta soltarlos), flechas que se repiten, `| ~ / - _ $ * :`, Inicio, Fin, RePág, AvPág, pegar y el teclado. Las teclas miden 44 y la fila se desplaza;
  - **girado**, lo que no es imprescindible deja su sitio: al escribir en una sesión se van la barra superior y la de estado, el SFTP esconde el filtro, los títulos y su barra, la cola se abre encima, y en Hosts y Registros la cabecera se desplaza con la lista.
- Las tabletas (lado corto de 600 o más) conservan la ventana de escritorio con los mismos cambios táctiles y la barra de teclas.
- **Táctil, en todas partes:**
  - lo que se toca mide 44 por lo menos (`OwSize.touch`), y `test/touch_size_test.dart` lo mide pantalla a pantalla;
  - un toque conecta un host (en escritorio, doble clic) y abre una carpeta del SFTP;
  - mantener pulsado es el clic derecho (menús de hosts, archivos y terminal);
  - arrastrar desplaza la lista: se desactivan los arrastres de filas y pestañas, que competían con el desplazamiento.
- **Terminal:**
  - un toque abre el teclado; sobre un enlace, una hoja con la dirección entera antes de abrirla;
  - mantener pulsado empieza una selección, que el dedo extiende, y al soltar sale el menú de copiar y pegar;
  - pellizcar cambia el tamaño de letra;
  - en Android el teclado del sistema va como «contraseña visible», para que no componga palabras enteras antes de entregarlas (ver limitaciones);
  - en iOS el campo de texto del motor conserva el coreano mientras se escribe, porque su teclado forma las sílabas borrando y reescribiendo la última letra. Se vacía con cualquier otra cosa: un espacio, un símbolo, Intro o una tecla de la barra.
- **SFTP:**
  - un lado cada vez, con un selector;
  - el lado local es la carpeta de la app: «En mi iPhone › OpenWard» en Archivos (iOS) y «OpenWard» en el selector y en la app Archivos de Android (`FilesProvider.kt`, que solo enseña esa carpeta);
  - «Importar archivos del teléfono…» y «Guardar en…» pasan por los selectores del sistema; importar un nombre que ya está guarda los dos;
  - no hay «Abrir» ni «Abrir con», porque no hay programas a los que pasar el archivo.
- **«Guardar como»:** el kit de recuperación, las copias del vault, exportar un registro y exportar una clave escriben en una carpeta temporal de la app y la entregan al selector del sistema (`core/save_file.dart` y el canal `openward/files`). La copia temporal se borra se guarde o no.
- **Claves:** elegir un archivo de clave en un teléfono la importa al vault, porque el sistema solo da una copia temporal. Ocultos en móvil:
  - generar llaves de seguridad;
  - el agente del sistema;
  - ProxyCommand y Mosh, salvo si ya vienen de un escritorio;
  - serie, terminal local, el pegado con clic derecho y la carpeta de registros.
- **Textos de teléfono:** «este teléfono» en vez de «esta cuenta del sistema», y la bienvenida no menciona `~/.ssh/config`.
- **Iconos:** `tool/make_icons.dart` genera también el AppIcon de iOS y el icono adaptativo de Android (con monocromo), a partir de los [SVG de la marca](../../assets/brand/vaelik/README.md).

**Nativo.**
- `openward/security`: el vault se bloquea al apagarse la pantalla (Android) o al bloquearse el dispositivo (iOS, si tiene código), igual que con el bloqueo del sistema en escritorio. En iOS, la captura del selector de apps muestra una portada negra. iOS no avisa del bloqueo a una app ya suspendida: al volver, la portada sigue puesta hasta que el núcleo comprueba si se cumplió el tiempo sin uso («resume») y el resultado está en la pantalla; si se cumplió, lo primero que se ve es ya la pantalla de bloqueo. Se pregunta al activarse la app, no al entrar en primer plano, porque hasta entonces Flutter no tiene dónde dibujar. Con el bloqueo automático en «Nunca», o si vuelve antes de ese tiempo, el vault sigue abierto.
- `openward/sessions`: mientras haya algo en marcha (sesiones, copias del SFTP o túneles), Android mantiene un servicio en primer plano con una notificación que lo dice, de tipo `specialUse`, y Atrás en la ventana principal deja la app en segundo plano en vez de cerrarla; en iOS se pide el tiempo que el sistema da en segundo plano. Después, la reconexión automática y tmux reanudan.
- `openward/files`: el selector de documentos de cada sistema.
- Android no hace copia de seguridad ni migración a otro teléfono de los datos de la app (`allowBackup=false` y `data_extraction_rules.xml`), porque el vault viajaría sin la clave del Keystore que lo abre con «Más tarde».

## Paridad con el escritorio

| Función | Android | iOS | Nota |
|---|---|---|---|
| Hosts, grupos, etiquetas, herencia, entornos, favoritos, recientes | Sí | Sí | |
| SSH: contraseña, 2FA, claves, certificados, saltos, proxy HTTP/SOCKS | Sí | Sí | Probado contra los servidores S2 desde el simulador y el emulador |
| Kex poscuántico | Sí | Sí | Se ve «post-quantum» en la barra de la sesión |
| Telnet | Sí | Sí | |
| Túneles L/R/D | Sí | Sí | Escuchan en el teléfono; mueren con la app en segundo plano en iOS |
| SFTP | Sí | Sí | Un lado cada vez; los archivos entran y salen por el selector del sistema |
| Snippets, historial, paleta, workspaces, known hosts, identidades | Sí | Sí | |
| Registros de sesión y visor | Sí | Sí | Exportar pasa por el selector del sistema |
| Paneles divididos y broadcast | Sí | Sí | Sin arrastrar paneles: se dividen desde los menús |
| Vault cifrado, kit y copias | Sí | Sí | #69 probó el cifrado con el llavero, antes llamado «Más tarde». La [configuración actual](../../spec/vault-onboarding-v1.md) permite también continuar sin cifrar. |
| Desbloqueo biométrico | BiometricPrompt | Face ID / Touch ID | Sin probar en dispositivo (el emulador no tiene huella enrolada) |
| Claves en hardware para SSH | No (Keystore pendiente) | Secure Enclave (sin probar en dispositivo) | ARCHITECTURE §3.5 |
| Llaves FIDO2 | No | No | Por NFC o USB, en una fase posterior |
| Terminal local | No | No | Sin shell del teléfono |
| Puertos serie | No | No | USB en Android, en una fase posterior; iOS no tiene |
| ProxyCommand, Mosh (`mosh-client`), agente del sistema | No | No | Sin programas del teléfono; Mosh volverá con el cliente clean-room ([ADR-009](../adr/ADR-009-mosh-clean-room.md)) |
| Importar de PuTTY, MobaXterm, SecureCRT y CSV desde un archivo | Sí | Sí | |
| Importar de programas instalados, Termius incluido, y `~/.ssh/config` | No | No | No hay otros programas en el teléfono |
| Abrir un archivo remoto con una app del equipo | No | No | |
| Atajos de teclado | Con teclado físico | Con teclado físico (iPad) | Las teclas de atajo no se dibujan en un teléfono |
| Cuenta, sync y cobro | Pendiente en main | Pendiente en main | Trabajo local sin publicar; contrato #62, motor #38, backend #39, UX #64 y pago #63. Auth alojado aún sin validar |

## Cómo se prueba

```sh
cd app
# Compila el núcleo para el destino y lo empaqueta
fvm flutter build apk --debug --target-platform android-arm64
# La de release pasa por R8, que quita lo que solo llama el núcleo si no se le dice
fvm flutter build apk --release --target-platform android-arm64
../.github/scripts/check-android-release.sh build/app/outputs/flutter-apk/app-release.apk
fvm flutter build ios --simulator --debug

# Con los servidores S2 (spikes/s2-ssh/servers/up.sh)
S2=$HOME/Library/Caches/vaelik/s2-fixtures
fvm flutter test integration_test/mobile_test.dart -d <simulador iOS> \
  --dart-define=S2_FIXTURES=$S2
fvm flutter test integration_test/mobile_test.dart -d emulator-5554 \
  --dart-define=S2_HOST=10.0.2.2 --dart-define=S2_KEY_B64=$(base64 < $S2/id_ed25519 | tr -d '\n')
```

`mobile_test.dart` prueba cuatro cosas:
- la estructura de teléfono: cajón, un toque conecta, lista de pestañas, «Inicio», barra de teclas y menú al mantener pulsado;
- la misma estructura a 800×360, con la barra de teclas entera a la vista;
- una sesión SSH real tecleada con la barra, con Ctrl fijo + C que interrumpe un `sleep` y Ctrl + ] que llega como `^]`;
- el vault protegido con el llavero del teléfono: bloquearlo y volver a abrirlo, que solo se prueba en iOS y Android.

En macOS prueba la estructura de teléfono con `Device.debugMobile`; está en `tool/ci.sh` junto a las builds de Android e iOS.

Resultado registrado en #69 el 2026-11-13 (simulador/emulador; no dispositivo físico): 3 de 3 en el iPhone 17 Pro (iOS 26.5, simulador), 3 de 3 en un emulador Android 15 arm64 y 2 de 2 en macOS (el caso del llavero se salta allí). A mano, en el emulador: onboarding con «Más tarde», reinicio y desbloqueo con el Keystore, conexión rápida con confirmación de la clave del host, contraseña, comandos y permiso de notificaciones.

Con los cambios del hito Q2, el 2026-12-23: 4 de 4 en el simulador de iPhone (iOS 26.5) y en un emulador Android 15.

### Cobertura de la CI

- en Actions, el núcleo completo para Android con el NDK del runner y el APK de release, y que `VaultKeystore` sigue en él después de R8. iOS, sin Xcode, solo con lo que no compila C;
- en local, `tool/ci.sh` comprueba el núcleo completo para los cuatro destinos y construye las dos apps en el modo completo.

## Limitaciones conocidas

- **Teclado en Android:** sin composición. El japonés, el chino y el coreano escriben su alfabeto latino. Volver a permitir la composición sin retrasar el eco (Tab, `less`) es trabajo de S5.
- **Vietnamita en iOS:** Telex no compone (`aa` llega como `aa`, no como `â`). Su teclado reescribe letras como el coreano, pero son latinas, y con palabras latinas en el campo iOS aplica sus sustituciones de texto (`omw` y un espacio pasa a «On my way!») aunque la autocorrección esté desactivada.
- **Segundo plano en iOS:** sin conexión pasados unos 30 s; el reenganche a tmux recupera la sesión si el host lo tiene activado. Las transferencias largas del SFTP se cortan igual.
- **Biometría al activarla en Android:** se pide una vez para cifrar la clave y no se vuelve a leer en el momento, porque pediría el dedo dos veces. Su lectura se prueba en el primer desbloqueo. En macOS sí se lee de vuelta.
- **La ruta del archivo de datos se muestra** en el error de arranque. En el teléfono es una ruta del contenedor, sin botón para abrirla.
- **Tabletas anchas:** la ventana de escritorio sin hover. El menú de pestañas y algunos botones que salen al pasar el ratón solo se alcanzan manteniendo pulsado. No hay una estructura propia de iPad.
- **Diálogos de anchura fija:** se ajustan al ancho del teléfono porque Flutter limita su `SizedBox`. Puede quedar alguno con una fila que no quepa; ya se corrigieron los paneles de conexión.
- **Firma:** las builds de release se firman con la clave de depuración en Android y no hay equipo de firma en iOS.

## Revisar después

**Puertas pendientes de [#68](https://github.com/KaiCorpLabs/openward/issues/68):**
- [ ] S1.2: rendimiento y eco del terminal en un Android de gama media y en un iPhone reales, y VoiceOver y TalkBack fila a fila ([ADR-002](../adr/ADR-002-motor-de-terminal.md#validación-y-revisión)). Si falla, se reabre ADR-002.
- [ ] S2 móvil: la matriz de interoperabilidad desde un dispositivo y la elección `aws-lc-rs` / `ring` ([ADR-003](../adr/ADR-003-ssh-russh-y-firmantes.md)). Hoy se usa aws-lc-rs, igual que en escritorio.
- [ ] S3: el firmante SSH con Android Keystore / StrongBox, por JNI como el desbloqueo.
- [ ] S5: el IME en Android: composición, Gboard y CJK.
- [ ] Face ID o Touch ID y BiometricPrompt reales: activar, desbloquear, cancelar, cambiar las huellas (la clave debe invalidarse) y bloqueo por intentos. En Android, con `androidx.biometric` 1.4.0, que cambia el aspecto del aviso y no se ha visto en un teléfono.
- [ ] Secure Enclave en un iPhone: crear, firmar, borrar y comprobar que no se exporta (`spec/secure-enclave-ssh-v1.md`).

**Seguridad ([THREAT_MODEL §8](../THREAT_MODEL.md#8-lo-que-llega-después)):**
- [ ] Revisar que la excepción a AM-3 en el teléfono es correcta (`create_private_dir` y `openward-vault::migration::path`). El sandbox sustituye a la comprobación de los padres.
- [ ] Las copias temporales de «Guardar como», que incluyen una clave privada o un JSON en claro si el usuario los exporta: están en la caché de la app y se borran al terminar, pero un cierre a mitad las deja hasta que el sistema limpia la caché.
- [ ] iOS: el vault en «Application Support» entra en las copias, y la clave del llavero, la del modo sin contraseña, puede ir con él en una copia cifrada, porque no lleva `ThisDeviceOnly`. Decidir si el vault se excluye de la copia (`isExcludedFromBackup`), como en Android, o si la clave se queda en el teléfono: en los dos casos, restaurar la copia en otro teléfono deja de recuperar un vault sin contraseña.
- [ ] Capturas de pantalla: en escritorio no se impiden. Valorar `FLAG_SECURE` en Android y la portada de iOS al grabar la pantalla.
- [ ] `PROPERTY_SPECIAL_USE_FGS_SUBTYPE` y el permiso de notificaciones, para la revisión de Google Play.

**Producto e interfaz:**
- [ ] Una estructura propia de tableta (iPad y Android grandes), con barra lateral y paneles pensados para el dedo.
- [ ] Acciones de las filas visibles sin hover en las listas de hosts, o una pista de «mantén pulsado».
- [ ] Ajustes de teclado físico en móvil (Option como Alt y perfil de atajos), probados con un iPad y un teclado.
- [ ] Botones de la barra de teclas configurables, y gestos de dos dedos para el scroll local y de tmux.
- [x] Los permisos de Face ID y red local de iOS tienen textos en [español](../../app/ios/Runner/es.lproj/InfoPlist.strings) e [inglés](../../app/ios/Runner/en.lproj/InfoPlist.strings). Al probar en un iPhone, comprobar los avisos en ambos idiomas.
- [ ] Modo agente, `tmux -CC` y avisos push (fase 3, [ARCHITECTURE §3.7](../ARCHITECTURE.md#37-móvil)).

**Distribución y cuentas (con aprobación aparte; sin gasto ni publicación en esta PR):**
- [x] Identificadores finales antes de subir nada: `com.hesperialabs.vaelik` en Android y en iOS, el mismo que macOS ([ADR-011](../adr/ADR-011-nombre-y-marca.md)). No se pueden cambiar después.
- [ ] Cuentas de Apple Developer y de Google Play (gasto), firma de release, TestFlight y la prueba interna de Google Play. El APK en GitHub, en #41; F-Droid pide código abierto, y abrirlo no está decidido.
- [ ] Declaraciones de las tiendas: cifrado para la exportación (`ITSAppUsesNonExemptEncryption`), etiquetas de privacidad y seguridad de los datos.
- [ ] La CI de iOS en Actions con un runner de macOS, y las pruebas en un dispositivo real.

**Cuenta, sync y cobro:**
- [ ] Supabase Auth gestionado con callbacks móviles (App Links y Universal Links y protecciones del flujo elegido, PKCE cuando corresponda) según #62; no copiar el loopback de escritorio. Verificar login/logout/revocación alojados con JWT aún vigente.
- [ ] Sync de #38 con el mismo vault, UX de #64 y posesión/enrolamiento/recuperación de #62. Revocación de acceso y exclusión criptográfica son puertas distintas de #65.
- [ ] StoreKit y Play Billing o la ruta que decida #63.
- [ ] La matriz escritorio↔móvil de #42.
