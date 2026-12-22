# Auditoría de la 0.4.0-beta.4: fichas de los hallazgos

Anexo de la [auditoría de la 0.4.0-beta.4](auditoria-0.4.md), que tiene el resumen, los hitos y el índice. Aquí está la ficha de cada uno de los 378 hallazgos, sobre `83ddb2d` de `main` (2026-12-22).

**Cómo leer una ficha:**
- **Cabecera:** ID · gravedad (A, alto · M, medio · B, bajo) · esfuerzo (S, horas · M, de uno a tres días · L, una semana o más) · hito.
- **Dónde:** archivo y línea, sin el prefijo `core/crates/` ni `app/lib/`. Las líneas son las de `83ddb2d`. «captura …» es una captura de la CI de ese commit, no un archivo del repositorio.
- **Arreglo:** una propuesta, no un diseño cerrado. Cada arreglo empieza por una prueba que reproduce el hallazgo.
- **Notas:** si pasó la segunda lectura (solo los que llegaron como altos), si hay que comprobarlo ejecutando o midiendo, y con qué entrada de la [auditoría de la 0.3](auditoria-0.3.md) o del [informe de seguridad de la 0.3.3](seguridad-0.3.3.md) se relaciona.

Las fichas no se editan al arreglar: el estado de cada hallazgo vive en la issue de su hito.

## BR · Build, CI, release y dependencias

<a id="br-101"></a>
**BR-101 · M · esfuerzo M · Q7.** russh vendorizado con parche propio: sin diff verificable, fuera de Dependabot, sin criterio de salida y atado a versiones candidatas de ssh-key, rsa y pkcs1.

openward-ssh usa una copia de russh 0.64.1 en vendor/ como dependencia de ruta; el parche (guarda de la firma KEX y respuestas en Zeroizing) solo está descrito en prosa, entró ya aplicado en un commit de 87 archivos y nada en la CI comprueba que el árbol sea el paquete de crates.io más ese parche. Ni cargo update ni Dependabot avisan de versiones nuevas (el ADR-003 ya citaba 0.65.1), queda por comprobar si cargo deny cruza avisos RustSec con un crate sin origen de registro, y la fijación obliga a mantener ssh-key =0.7.0-rc.11, rsa 0.10.0-rc.18 y pkcs1 0.8.0-rc.4 habiendo estables.

- **Dónde:** `vendor/russh-0.64.1/OPENWARD_PATCH.md:1-34`, `openward-ssh/Cargo.toml:12-13`, `docs/adr/ADR-003-ssh-russh-y-firmantes.md:35`
- **Arreglo:** Guardar el parche como archivo y añadir a la CI un paso que descargue russh 0.64.1, verifique el SHA-256 anotado, aplique el parche y compare con vendor/; vigilar versiones y avisos con un trabajo programado (comprobando antes si cargo-deny evalúa el crate de ruta), proponer la guarda KEX upstream y escribir en OPENWARD_PATCH.md y el ADR-003 el criterio de salida (versión que la incluya y use ssh-key estable), quitando entonces los pines rc de openward-app y openward-fido.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-102"></a>
**BR-102 · M · esfuerzo M · Q0.** El borrador de release no se crea al empujar un tag: las betas 0.4.0 no tienen release y sus paquetes caducan a los 14 días.

El trabajo release solo corre con workflow_dispatch sobre un tag y systems=all, regla heredada de cuando el repositorio era privado; hoy el push del tag construye los tres paquetes (unos 38 min) y los descarta, así que v0.4.0-beta.1 a beta.4 no tienen release ni borrador y solo existe el .dmg del tap. Además el Linux que se adjuntaría es el tar.gz de ubuntu-latest y no el del contenedor (linux-packages.yml, manual y sin aarch64), y los comentarios de ci.yml y release-tap.sh siguen hablando de repositorio privado.

- **Dónde:** `.github/workflows/ci.yml:554-560`, `.github/workflows/linux-packages.yml:3-10`, `app/tool/release-tap.sh:8-10`
- **Arreglo:** Cambiar la condición del trabajo release a cualquier tag v* con la matriz completa (push de tag en repositorio público o dispatch con all), adjuntar los paquetes de contenedor llamando a linux-packages.yml con workflow_call, añadir SHA256SUMS y actualizar los comentarios.

<a id="br-103"></a>
**BR-103 · M · esfuerzo S · Q0.** Sin alertas de Dependabot: no hay avisos de seguridad para pub, Gradle, CocoaPods ni Actions, y quizá tampoco para russh.

La única puerta de avisos es cargo deny sobre core/; con las alertas de Dependabot desactivadas en el repositorio, un aviso contra un plugin de Flutter (url_launcher, file_selector), una dependencia de Gradle o una acción no llega a nadie y la app se sigue distribuyendo con la versión afectada. El estado del ajuste del repositorio no se pudo comprobar sin red; el caso de russh por ruta se trata en el hallazgo del russh vendorizado.

- **Dónde:** `.github/workflows/ci.yml:540-552`, `.github/dependabot.yml:24-33`
- **Arreglo:** Activar Dependabot alerts y security updates en los ajustes del repositorio (gratis en repositorios públicos) y, si cargo-deny no evalúa russh por ruta, añadir al trabajo deny una consulta a RustSec para russh =0.64.1.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-104"></a>
**BR-104 · M · esfuerzo S · Q0.** main no tiene protección de rama ni comprobaciones obligatorias.

En un repositorio público, main admite push directo, fusiones con la CI en rojo o sin CI y force-push; con las PR en rojo por falta de runners se puede fusionar a ojo la que rompe de verdad o saltarse cargo deny sin que nada lo impida ni lo registre. Es configuración del repositorio (no visible en el código): decisión del propietario.

- **Dónde:** `.github/workflows/ci.yml:13-18`, `.github/pull_request_template.md:1`
- **Arreglo:** Crear un ruleset para main que exija PR o al menos las comprobaciones de Linux (núcleo, app, móvil y deny), bloquee force-push y borrado, deje macOS y Windows como informativas hasta resolver la cola de runners, y activar sha_pinning_required.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-105"></a>
**BR-105 · M · esfuerzo S · Q0.** Los trabajos de macOS se quedan sin runner: cada run lanza 5 y una ráfaga de PR de Dependabot los deja todos en rojo.

ci.yml no tiene concurrency y da las tres plataformas a toda PR; cinco trabajos usan esa matriz (core, ssh, hpke, sync, app), así que seis PR de Dependabot abiertas a la vez piden 30 trabajos de macOS, que esperan en cola y GitHub cancela sin ejecutar: las PR sanas quedan en rojo igual que la que rompe (#94). docs/plan/estado.md:11 ya recoge cinco cancelaciones por capacidad de macOS; los ids de run, tiempos y el error de #94 no se pudieron verificar sin red.

- **Dónde:** `.github/workflows/ci.yml:13-26`, `.github/workflows/ci.yml:46-51`, `.github/dependabot.yml:8-16`
- **Arreglo:** Atacar la causa agrupando las PR en dependabot.yml y sacando los spikes S2/S4/S6 de la matriz de macOS en PR (de 5 a 2 trabajos, manteniendo macOS en core y app); añadir concurrency con cancel-in-progress por ref como complemento y relanzar de una en una las PR falladas.
- **Notas:** segunda lectura: confirmado en parte, redactado según la corrección; a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-106"></a>
**BR-106 · M · esfuerzo S · Q0.** Los spikes S1, S2, S4 y S6 corren en cada push y PR en las tres plataformas, sin filtro por rutas.

10 de los 19 trabajos de cada run son prototipos ya cerrados (termbench, sshprobe x3, hpkebench x3, syncsim x3) y ocupan 3 de los 5 huecos de macOS, el recurso que se agota; un commit solo de documentación lanza la matriz entera (run de 20-38 min) y un tag empujado junto a main lanza dos runs sobre el mismo commit.

- **Dónde:** `.github/workflows/ci.yml:214-231`, `.github/workflows/ci.yml:233-271`, `.github/workflows/ci.yml:306-341`
- **Arreglo:** Mover los cuatro spikes a un spikes.yml con paths limitados a spikes/** y a los crates que usan, más el cron semanal y solo en ubuntu-latest salvo el semanal; añadir paths-ignore para docs/** y *.md y evitar el run doble de main y tag.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-107"></a>
**BR-107 · M · esfuerzo S · Q0.** dependabot.yml genera PR sueltas y condenadas y deja ecosistemas sin vigilar.

Solo hay dos grupos (rustcrypto y tokio), así que cada semana salen de 5 a 7 PR individuales con 19 trabajos cada una; los crates fijados con "=" a propósito (windows, ssh-key, russh-sftp, serialport, hpke-rs/libcrux) no están en ignore y provocan saltos que no compilan como #94. Vigila los Cargo.lock de los spikes s1 y s2, que tool/ci.sh reescribe, pero no los de s4 y s6, ni Gradle de app/android ni el pub de cargokit.

- **Dónde:** `.github/dependabot.yml:3-33`, `openward-app/Cargo.toml:58`, `tool/ci.sh:68-73`
- **Arreglo:** Añadir un grupo minor-patch por ecosistema (conservando rustcrypto y tokio) con open-pull-requests-limit de 2 o 3, ignore de versiones mayores/menores para los crates fijados (no un ignore total), quitar o completar los directorios de spikes y añadir el ecosistema gradle para /app/android.

<a id="br-108"></a>
**BR-108 · M · esfuerzo S · Q0.** Puertas que solo existen en tool/ci.sh: formato Dart, licencias distribuidas, clippy con alacritty, toolchain de cargokit y pruebas móviles.

tool/ci.sh se presenta como ayuda opcional, pero es el único que ejecuta dart format --set-exit-if-changed, tool/licenses.sh --check, clippy de openward-term con --features alacritty, la comprobación de toolchain de cargokit, mobile_test.dart y el check y build de iOS; además clippy y test de la CI van sin --locked y nada comprueba que el código de flutter_rust_bridge esté al día. Una PR de dependencias fusionada por Actions puede dejar app/assets/licenses/core.json desfasado respecto a lo que se distribuye.

- **Dónde:** `tool/ci.sh:86-93`, `tool/ci.sh:127`, `tool/ci.sh:161`
- **Arreglo:** Llevar a ci.yml en Linux el formato Dart, licenses.sh --check (en el trabajo deny), el clippy con alacritty, la comprobación de toolchain de cargokit, --locked en clippy y test, y mobile_test en el paso de integración; documentar que iOS solo se valida en ci.sh o añadir un trabajo semanal en macOS.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-109"></a>
**BR-109 · M · esfuerzo M · Q7.** El paquete de Linux se compila sobre Ubuntu 24.04 y puede exigir glibc 2.39: no arrancaría en LTS anteriores.

Tanto el contenedor de package-linux.sh como el runner de la CI enlazan contra la glibc 2.39 de Ubuntu 24.04 y no hay requisito de distribución declarado; si el binario pide símbolos GLIBC_2.38/2.39, en Ubuntu 22.04 (2.35), Debian 12 (2.36) o RHEL 9 (2.34) falla al arrancar con «version GLIBC_2.38 not found». Falta medir los símbolos reales del bundle.

- **Dónde:** `app/tool/linux/Containerfile:4`, `app/tool/package-linux.sh:61-69`, `.github/workflows/ci.yml:515-518`
- **Arreglo:** Medir con objdump -T la versión máxima de GLIBC que pide el bundle; si supera 2.35, compilar sobre la base más antigua soportada (ubuntu:22.04 o debian:12), hacer que el script falle si sube y documentar el mínimo.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-110"></a>
**BR-110 · M · esfuerzo M · Q7.** Sin instancia única en Linux ni Windows: dos procesos comparten el mismo directorio de datos.

El runner de Linux crea la GApplication con G_APPLICATION_NON_UNIQUE y el de Windows no tiene mutex ni busca una ventana previa, y no hay bloqueo de archivo en el núcleo: un segundo lanzamiento (clic en la barra de tareas con la app tapada) abre otro proceso que pisa settings.json (gana el último que escribe) y, según el test de registros, da por cerradas bruscamente las sesiones de registro vivas de la primera. Falta reproducirlo.

- **Dónde:** `app/linux/runner/my_application.cc:223-225`, `app/windows/runner/main.cpp:8-33`, `openward-app/src/logs/tests.rs:331-332`
- **Arreglo:** Linux: quitar NON_UNIQUE y presentar la ventana existente en activate; Windows: CreateMutex por usuario y, si existe, FindWindow + SetForegroundWindow y salir; en ambos distinguir por OPENWARD_DATA para no romper las pruebas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-111"></a>
**BR-111 · M · esfuerzo S · Q2.** Linux: el bloqueo de pantalla solo se detecta por ScreenSaver.ActiveChanged; con logind (sway, Hyprland, loginctl lock-session) el vault no se bloquea.

El runner escucha ActiveChanged de los ScreenSaver de freedesktop, GNOME y Cinnamon y PrepareForSleep de login1, pero no la señal Lock de org.freedesktop.login1.Session ni LockedHint; en compositores wlroots con swaylock o hyprlock el bloqueo de sesión no llega a la app, que sigue con el vault abierto y sin portada, cuando en GNOME, macOS o Windows se habría bloqueado. Sin probar en esos escritorios.

- **Dónde:** `app/linux/runner/my_application.cc:132-140`
- **Arreglo:** Suscribirse en el bus del sistema a la señal Lock y a PropertiesChanged de LockedHint de la sesión propia (/org/freedesktop/login1/session/auto) llamando a redact_for_system_lock, y documentar que sin logind ni ScreenSaver solo queda el autobloqueo por inactividad.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-112"></a>
**BR-112 · M · esfuerzo S · Q7.** El paquete de Linux no trae .desktop ni instala el icono: sin lanzador y con icono genérico en el dock.

No hay .desktop ni metainfo en el repositorio y el openward.png que genera make_icons.dart no lo usa nadie, aunque el runner fija el prgname dev.openward.OpenWard para casar con un .desktop inexistente. Al descomprimir el tar.gz la app no aparece en el menú de aplicaciones, hay que lanzarla desde una terminal, sale con el engranaje genérico y no se puede anclar.

- **Dónde:** `app/tool/package-linux.sh:67-69`, `app/linux/runner/my_application.cc:221-225`, `app/tool/make_icons.dart:259`
- **Arreglo:** Añadir app/linux/dev.openward.OpenWard.desktop (con StartupWMClass) y los PNG en hicolor, incluirlos en el tar.gz con un install.sh que los copie a ~/.local/share (o pasar a .deb/AppImage en #41) y fijar el icono de ventana con gtk_window_set_default_icon_name.

<a id="br-113"></a>
**BR-113 · M · esfuerzo M · Q0.** La caché de Actions supera los 10 GB y el trabajo App compila el núcleo Rust desde cero en cada run.

Con 10,56 GB de caché frente al límite de 10 GB, GitHub desaloja entradas (tres SDK de Flutter ocupan 5,6 GB, los spikes 8 cachés y las PR también guardan); a la vez el trabajo App, camino crítico de 19-33 min, no usa rust-cache y cargokit compila el núcleo en debug y otra vez en release con lto thin y codegen-units = 1, en macOS para dos arquitecturas. Las cifras de caché vienen de Actions y no se verificaron sin red.

- **Dónde:** `.github/workflows/ci.yml:343-394`, `.github/workflows/ci.yml:100-102`, `core/Cargo.toml:41-44`
- **Arreglo:** Añadir Swatinem/rust-cache al trabajo App apuntando al target de cargokit y medir, poner save-if solo en main en todos los rust-cache, liberar las cachés de los spikes al sacarlos de ci.yml y valorar un perfil de CI sin codegen-units = 1 para lo que no sea tag.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-114"></a>
**BR-114 · M · esfuerzo M · Q7.** Saltos de dependencias pendientes: windows 0.101 rompe la compilación y hay 95 paquetes de Cargo y 28 de pub atrasados, sin rutina de refresco del lock.

Hay saltos mayores abiertos con riesgo desigual (windows 0.62.2 -> 0.101.0 rompe openward-app en Windows; russh-sftp 3 -> 4, keyring 3 -> 4, rusqlite 0.43 -> 0.44, desktop_drop 0.8 -> 0.9) y cargo update movería 95 entradas del lock (aws-lc-rs, tokio, zbus, sha2). Como las PR de Dependabot no pasan en verde el lock envejece, y un aviso en una transitiva obligará a saltar muchas versiones de golpe; los recuentos y los números de PR no se verificaron sin red.

- **Dónde:** `openward-app/Cargo.toml:58`, `openward-sftp/Cargo.toml:12-13`, `app/pubspec.yaml:26`
- **Arreglo:** Con la CI arreglada, fusionar las de bajo riesgo, instaurar una PR mensual de cargo update más flutter pub upgrade (o el grupo minor-patch de Dependabot), y abrir tareas propias para windows 0.101 (HSTRING en el almacén de Windows, prueba manual de Windows Hello), russh-sftp 4 junto a la salida del russh vendorizado y desktop_drop 0.9 con prueba de arrastre en los tres escritorios.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-115"></a>
**BR-115 · M · esfuerzo M · Q5.** Sin presupuesto de tamaño del binario: varias pilas criptográficas enlazadas y nada en la CI vigila el tamaño.

Cargo.lock tiene 499 paquetes: russh y ctap-hid-fido2 arrastran aws-lc-rs/aws-lc-sys (C y ensamblador) junto a RustCrypto y a hpke-rs/libcrux, y ninguna puerta mide la biblioteca, que se paga en cada descarga y por ABI en móvil (estimación sin medir: 2-4 MiB de aws-lc por arquitectura). Ojo: la segunda copia de libcrux del lock (kem 0.0.11, ml-kem 0.0.12, etc.) parece venir solo de la dev-dependency libcrux-kem =0.0.11 de openward-crypto, así que probablemente no entra en el binario de release; hay que confirmarlo con cargo tree -e normal.

- **Dónde:** `core/Cargo.toml:41-44`, `openward-crypto/Cargo.toml:31`, `vendor/russh-0.64.1/Cargo.toml:39-47`
- **Arreglo:** Medir con cargo bloat --release --crates -p openward-ffi y cargo tree -d -e normal; según el resultado, valorar el backend ring de russh o compartir aws-lc, y añadir a la CI un tope de tamaño de la biblioteca por plataforma (fallo si crece más de un 5 %).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-116"></a>
**BR-116 · B · esfuerzo S · Q7.** Windows: la ventana nace en (10,10) con 1280x720 escalados, se sale de la pantalla al 150 % y no recuerda tamaño ni posición (tampoco en Linux).

Origen y tamaño se multiplican por la escala del monitor sin ajustarse al área de trabajo: en un portátil 1920x1080 al 150 % la ventana pide 1920x1080 px en (15,15) y la barra de estado queda fuera o bajo la barra de tareas hasta maximizar, en cada arranque. macOS recuerda el marco; Windows y Linux arrancan siempre con el tamaño por defecto.

- **Dónde:** `app/windows/runner/main.cpp:28-30`, `app/windows/runner/win32_window.cpp:132-141`, `app/linux/runner/my_application.cc:96`
- **Arreglo:** En Win32Window::Create recortar al rcWork de GetMonitorInfo y centrar, persistir y restaurar GetWindowPlacement/SetWindowPlacement, y en Linux guardar tamaño y estado maximizado en settings.json y aplicarlo con gtk_window_set_default_size.

<a id="br-117"></a>
**BR-117 · B · esfuerzo S · Q0.** Excepciones de deny.toml sin caducidad que obligue a revisarlas y 43 duplicados solo como aviso.

Las tres excepciones (RUSTSEC-2026-0173, RUSTSEC-2023-0071 y RUSTSEC-2026-0543) están justificadas y fechadas el 2026-11-28, pero nada hace fallar la CI cuando la revisión envejece, y multiple-versions = "warn" deja pasar 43 duplicados (dos generaciones de RustCrypto, nix en cuatro versiones, windows-sys en tres, y la pila libcrux duplicada por la dev-dependency libcrux-kem). Si rsa o russh-sftp publican la corrección, la excepción sigue sin que nadie se entere.

- **Dónde:** `core/deny.toml:9-26`, `core/deny.toml:51-52`, `openward-crypto/Cargo.toml:31`
- **Arreglo:** Añadir al trabajo deny un paso que falle si la fecha «reviewed» tiene más de 90 días, alinear la dev-dependency libcrux-kem con la versión de hpke-rs-libcrux (0.0.10) y pasar multiple-versions a deny con una lista skip explícita de los duplicados aceptados.

<a id="br-118"></a>
**BR-118 · B · esfuerzo S · Q0.** Siete trabajos de la CI sin timeout-minutes: un cuelgue o una cola ocupa el run hasta 6 horas.

Solo mobile-check y app declaran timeout-minutes: 60; core (que levanta contenedores SSH y pruebas de reconexión), termbench, ssh, hpke, sync, deny y release heredan los 360 minutos por defecto, así que una prueba colgada bloquea el resultado de la PR durante horas y, sin concurrency, se acumula con los siguientes pushes.

- **Dónde:** `.github/workflows/ci.yml:59-66`, `.github/workflows/ci.yml:233-240`, `.github/workflows/ci.yml:540-542`
- **Arreglo:** Añadir timeout-minutes a cada trabajo con margen sobre lo medido: core 40, spikes 15, deny 10, release 10.

<a id="br-119"></a>
**BR-119 · B · esfuerzo S · Q0.** Zig se descarga sin reintentos en cada trabajo, aunque libghostty ya esté en caché.

Siete trabajos por run (core x3, app x3 y mobile-check) descargan Zig de ziglang.org con un solo intento de curl antes de saber si la caché de libghostty-vt ha acertado; un 503 puntual tumba el trabajo y obliga a relanzar unos 20 minutos, cuando apt-install.sh sí tiene reintentos y espejo. Falta confirmar que build-libghostty.sh no necesita Zig con acierto de caché.

- **Dónde:** `.github/scripts/install-zig.sh:28`, `.github/workflows/ci.yml:83-92`, `.github/workflows/ci.yml:366-377`
- **Arreglo:** Añadir --retry 5 --retry-all-errors --connect-timeout 20 al curl y condicionar «Install Zig» a que la caché de libghostty no haya acertado, si el script lo permite.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="br-120"></a>
**BR-120 · B · esfuerzo S · Q0.** Las compilaciones de depuración llevan el núcleo sin optimizar: Argon2, bcrypt y el camino de frames van mucho más lentos al desarrollar y en las pruebas.

El workspace solo define [profile.release] y cargokit compila sin --release cuando Flutter está en debug, así que con flutter run y cargo test la criptografía (Argon2id, bcrypt-pbkdf, ML-KEM, gzip) y el codificador de frames corren con opt-level 0 (estimación sin medir: 10-50 veces más lento). Quien prueba en debug espera segundos en cada desbloqueo y ve un terminal que no representa al producto.

- **Dónde:** `core/Cargo.toml:41-44`, `app/rust_builder/cargokit/build_tool/lib/src/builder.dart:171`
- **Arreglo:** Añadir a core/Cargo.toml [profile.dev.package."*"] opt-level = 2 (y opcionalmente 1 para openward-term y openward-ghostty) y medir antes y después cargo test y el desbloqueo en debug (objetivo: menos de 1 s).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

## CX · Conexión: SSH, Mosh, saltos y túneles

<a id="cx-101"></a>
**CX-101 · A · esfuerzo M · Q1.** La reconexión se rinde si el vault está bloqueado: tras suspender el equipo, las sesiones se cierran en vez de volver.

El bucle de reconexión (terminal y SFTP) recalcula el plan desde el vault en cada intento; con el vault bloqueado obtiene `NotFound` y cierra la sesión con un error en inglés con un UUID, en contra de docs/plan/v0.4.md:48. Es seguro cuando el corte llega con la app ya bloqueada (15 min sin uso o suspensión larga); si se desbloquea antes del primer reintento de 1 s, la reconexión funciona, y el nombre de tmux se conserva para reconectar a mano.

- **Dónde:** `openward-app/src/lib.rs:331-338`, `openward-app/src/sftp.rs:240-247`, `openward-app/src/connect.rs:209-218`
- **Arreglo:** Antes de planificar, si el vault está bloqueado no gastar intento ni cerrar: emitir un estado «a la espera de desbloqueo», esperar la señal de `VaultSession` y seguir; tipar el `NotFound` con el vault abierto (host borrado) y fijarlo con una prueba en tests/servers.rs.
- **Notas:** segunda lectura: confirmado.

<a id="cx-102"></a>
**CX-102 · M · esfuerzo M · Q4.** Cerrar una pestaña persistente sin conexión borra el marcador y deja la sesión tmux huérfana en el servidor.

`_dispose` borra siempre el marcador de tmux y llama a `endPersistentSsh()`, pero el `tmux kill-session` solo sale si sigue viva la conexión original (`Weak<Live>`, límite de 3 s, resultado sin mirar). Reconectando o tras un fallo, la sesión `ow-…` queda en el servidor con sus procesos, la app la olvida y se acumulan; la tarjeta de reconexión promete que la sesión se encontrará al volver y docs/plan/v0.3.md:126 dice que cerrar la pestaña la cierra en el servidor.

- **Dónde:** `tabs/tabs.dart:485-493`, `openward-app/src/terminal.rs:610-622`, `openward-app/src/lib.rs:1429-1442`
- **Arreglo:** Borrar el marcador solo si `end_persistent_ssh` confirma el kill; si no hay conexión, guardar (host, nombre) como «por cerrar» en el documento local y matarlo en la siguiente conexión a ese host, o preguntar al cerrar si se conserva.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con CX-1 de las auditorías anteriores.

<a id="cx-103"></a>
**CX-103 · M · esfuerzo M · Q4.** La reconexión se agota en unos dos minutos y no se entera de cuándo vuelve la red.

Hay 8 intentos con esperas de 1, 2, 4, 8, 16, 30, 30 y 30 s (121 s) y ninguna señal de red o de despertar que los adelante o reinicie. Si el router tarda 3 min en volver, todas las pestañas y navegadores SFTP quedan cerrados y hay que reconectar cada panel a mano.

- **Dónde:** `openward-app/src/lib.rs:1112`, `openward-app/src/lib.rs:1149-1151`, `openward-app/src/sftp.rs:253-268`
- **Arreglo:** Mientras la causa sea `Unreachable` o `NotFound`, reintentar cada 30 s sin el tope de 8 (o con uno de horas), y añadir desde el nativo una señal de «red cambiada / equipo despierto» que despierte los bucles; con tmux, quedar «en espera» en vez de cerrar.

<a id="cx-104"></a>
**CX-104 · M · esfuerzo M · Q4.** Los túneles no vuelven tras un corte: quedan en «Perdido» salvo los de autoarranque con un terminal o SFTP abierto.

Los túneles no tienen bucle de reconexión: `watch` los pasa a `Failed { Lost }` y solo vuelven los de «abrir al conectar» cuando un terminal o SFTP del mismo host reconecta. Un túnel abierto a mano (por ejemplo a una base de datos, sin terminal) queda caído al cambiar de red hasta reabrirlo con contraseña o 2FA; además la reapertura por autoarranque depende de que el sondeo de 1 s retire antes la entrada antigua, margen sin medir.

- **Dónde:** `openward-app/src/tunnels.rs:320-350`, `openward-app/src/tunnels.rs:214-218`, `openward-app/src/lib.rs:522-581`
- **Arreglo:** Guardar por túnel la intención «debe estar abierto» y reintentar con la política de los terminales (sumándose a la reconexión del host), mostrar «reconectando» en la página de Túneles y retirar en `autostart` las entradas con `live.is_closed()`.

<a id="cx-105"></a>
**CX-105 · M · esfuerzo M · Q4.** Con la clave en el agente, su certificado no se ofrece nunca y los certificados del agente se descartan.

`Agent::keys()` solo conserva las identidades `PublicKey`, y el archivo de identidad cuya clave ya se ofreció por el agente se salta antes de llegar a `certificate_for`. En un servidor que solo admite certificados de usuario, con la clave cargada en el agente del sistema (valor por defecto), el inicio de sesión falla aunque `ssh` entra; si el agente solo guarda la identidad con certificado, no se ofrece nada.

- **Dónde:** `openward-app/src/connect.rs:697-700`, `openward-app/src/connect.rs:783-788`, `openward-ssh/src/client.rs:1129-1141`
- **Arreglo:** Devolver de `Agent::keys()` clave y certificado, ofrecer primero el certificado en vigor firmando con el agente (`authenticate_certificate_with`) y después la clave sola; como mínimo no saltar un archivo que tiene certificado, con un caso en servers.rs con `test_agent` y la CA de pruebas.

<a id="cx-106"></a>
**CX-106 · M · esfuerzo S · Q4.** Claves FIDO `verify-required`: la exigencia de PIN solo está en el archivo, no en la credencial.

`HidKeys::make` crea la credencial sin credProtect y `verify` solo marca el flag del archivo: quien tenga la llave y el archivo de `~/.ssh` obtiene la firma con un toque, sin PIN, si el servidor no exige `verify-required`. Con `verify` y PIN vacío la credencial se crea sin PIN y luego falla al usarla con un error genérico; el reto de creación es fijo.

- **Dónde:** `openward-fido/src/hid.rs:119-131`, `openward-fido/src/lib.rs:174-181`, `openward-app/src/keychain.rs:470-472`
- **Arreglo:** Al crear con `verify`, pedir credProtect con verificación obligatoria y rechazar si la llave no lo admite o no hay PIN, usar un reto aleatorio y traducir `PIN_NOT_SET`; comprobar antes que `ctap-hid-fido2` expone credProtect y probar con llave física (#33), avisando de regenerar las claves ya creadas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-107"></a>
**CX-107 · M · esfuerzo S · Q4.** Un corte entre la autenticación y el shell se clasifica mal: la sesión se cierra sin reintentar o queda sin tmux.

Si la conexión cae al abrir el canal, el fallo es `Failure::Other("opening the shell: …")` y el bucle envía `Closed` aunque queden intentos; y si el sondeo `tmux_state` no concluye en 5 s, se toma por `NoTmux` y se abre un shell normal con el cartel de «sin tmux». Se nota en redes inestables o con el servidor cargado: la pestaña deja de reintentar o el trabajo se pierde en el siguiente corte.

- **Dónde:** `openward-app/src/lib.rs:1126-1138`, `openward-app/src/lib.rs:1381-1389`, `openward-app/src/lib.rs:1422-1427`
- **Arreglo:** En `tmux_state`, tratar «no concluyente por tiempo o canal» como pérdida que se reintenta y solo el estado inesperado como `NoTmux`; al fallar la apertura del shell con la sesión cerrada (`is_closed()`), devolver `Failure::network` para que el bucle reintente.

<a id="cx-108"></a>
**CX-108 · M · esfuerzo M · Q4.** Cada pestaña o panel abre su propia conexión SSH al mismo host: N inicios de sesión y N preguntas a la vez tras un corte.

Pestañas y paneles hacia un host ya conectado llaman a `connect` con `reuse = false`, y en la reconexión nunca se reutiliza (`reuse && attempt == 0`) ni se dispersan los tiempos. Con cuatro paneles a un host con contraseña y TOTP hay cuatro inicios y cuatro códigos a la vez, y donde el TOTP no se acepta dos veces, 30 s de espera por panel; es una decisión escrita (docs/plan/community.md:287) y lo que se informa es su coste.

- **Dónde:** `tabs/tabs.dart:234-256`, `openward-app/src/lib.rs:348`, `openward-app/src/lib.rs:1216`
- **Arreglo:** Decidirlo como producto: abrir canal sobre la conexión viva (con ajuste por host para aislar) y un único intento de reconexión por perfil al que se suman los paneles; si se mantiene el diseño, al menos dispersar los reintentos y encadenar las preguntas del mismo host.

<a id="cx-109"></a>
**CX-109 · M · esfuerzo S · Q4.** Mosh envía los paquetes a la primera dirección que resuelve el nombre, no a la que usó SSH.

`mosh_session` vuelve a resolver el nombre y pasa a `mosh-client` la primera dirección, mientras SSH probó todas y `-s` ata el servidor a la de entrada; también pasa `-s` con ProxyCommand o proxy. Con nombres en rotación o IPv6 que no llega no entra UDP y, tras 15-30 s, la sesión cae a SSH: en un nombre con tres nodos Mosh funcionaría una de cada tres veces.

- **Dónde:** `openward-app/src/lib.rs:1276`, `openward-app/src/lib.rs:1294-1300`, `openward-ssh/src/client.rs:625`
- **Arreglo:** Guardar el `peer_addr()` real de la conexión SSH en `Info` (o leer `SSH_CONNECTION` al arrancar `mosh-server`) y pasarlo a `mosh-client`; no pasar `-s` cuando el primer salto usa ProxyCommand o proxy.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-110"></a>
**CX-110 · M · esfuerzo S · Q4.** Cancelar la apertura de un túnel no cancela la conexión que estaba en marcha.

`open_tunnel` lanza la conexión con `runtime.spawn` sin guardar el `JoinHandle` y `close()` solo adelanta el ticket: la tarea sigue autenticando. Si después necesita una pregunta (contraseña, 2FA, clave de host), la envía a un stream ya cancelado y queda aparcada con las sesiones de los saltos abiertas hasta bloquear el vault o cerrar la app; reabrir el túnel arranca una segunda conexión en paralelo.

- **Dónde:** `openward-app/src/lib.rs:537-579`, `openward-app/src/tunnels.rs:255-263`, `openward-app/src/events.rs:575-593`
- **Arreglo:** Guardar un `AbortHandle` por ticket en `State` y abortarlo en `close()` y `forget()`, y de paso compartir la conexión en curso entre dos aperturas del mismo host.
- **Notas:** relacionado con CX-20 de las auditorías anteriores.

<a id="cx-111"></a>
**CX-111 · M · esfuerzo S · Q4.** «Ejecutar en hosts» admite hosts Telnet y escribe el comando en el inicio de sesión.

La lista de destinos solo excluye los puertos serie, y en Telnet el evento `connected` sale al abrirse el flujo, antes de que el servidor pida usuario. El comando (quizá con una variable sensible) entra como nombre de usuario en `login:` y queda en los registros del equipo; el snippet al conectar de un host Telnet usa el mismo camino.

- **Dónde:** `snippets/run_on_hosts.dart:107-113`, `terminal/controller.dart:316-349`, `openward-app/src/lib.rs:1159-1186`
- **Arreglo:** Excluir los hosts Telnet en `_hosts` explicándolo en el diálogo, y revisar con el mismo criterio el snippet al conectar en Telnet.

<a id="cx-112"></a>
**CX-112 · M · esfuerzo M · Q4.** Claves cifradas en PEM antiguo, PKCS#8 o PPK: no se pide la frase o se rechaza la correcta.

`load_key` solo reconoce una clave como cifrada en formato OpenSSH o PEM antiguo con AES-128-CBC. Con PKCS#8 cifrado, PPK con frase o PEM con AES-256/3DES la clave se salta en silencio y nunca se pregunta la frase; con una ECDSA en PEM antiguo se pide la frase y se rechaza tres veces aunque sea la buena. El llavero sí las importa y las muestra como cifradas.

- **Dónde:** `openward-ssh/src/client.rs:926-937`, `openward-app/src/connect.rs:943-947`, `openward-app/src/keychain.rs:496-501`
- **Arreglo:** En `keyfile::decode_secret_key`, reconocer por cabecera los tres formatos cifrados y devolver `KeyIsEncrypted` (o un error propio si el cifrado no se soporta), probar SEC1 tras descifrar PKCS#5, anotar en `Why` las claves saltadas y añadir fixtures por formato.

<a id="cx-113"></a>
**CX-113 · M · esfuerzo S · Q4.** Cerrar un túnel remoto no corta las conexiones que ya pasan por él.

Las conexiones entrantes de un túnel remoto (-R) se atienden con `tokio::spawn` sueltos en el handler de russh y `Running::drop` solo cancela la escucha en el servidor. Si el túnel comparte la conexión SSH con un terminal o SFTP (lo habitual), al cerrarlo o borrarlo la app lo muestra cerrado pero un cliente con una conexión larga sigue llegando al servicio local hasta cerrar la pestaña; además el contador `active` de los remotos no avisa a `changes` y la cifra de la interfaz no se refresca.

- **Dónde:** `openward-ssh/src/client.rs:323-354`, `openward-ssh/src/client.rs:1554-1557`, `openward-app/src/tunnels.rs:112-123`
- **Arreglo:** Guardar un `JoinSet` o token de cancelación por entrada de `remote_forwards` y abortarlo en `cancel_remote_forward`, contar con el `Count` que avisa a `changes`, abrir el socket local antes de `reply.accept()` y añadir a servers.rs el gemelo remoto de `closing_a_tunnel_cuts_its_connections`.
- **Notas:** relacionado con CX-9 de las auditorías anteriores.

<a id="cx-114"></a>
**CX-114 · M · esfuerzo M · Q4.** Un único límite para todas las direcciones: con IPv6 sin salida no se llega a probar IPv4.

La conexión directa (y la del proxy) delega en `TcpStream::connect` con el nombre, que prueba las direcciones en serie bajo un solo `connect_timeout` de 15 s. En una red que anuncia IPv6 pero no lo enruta, cada intento y cada reconexión agota los 15 s en la AAAA y da «sin respuesta» aunque por IPv4 el servidor contesta al instante.

- **Dónde:** `openward-ssh/src/client.rs:625`, `openward-ssh/src/client.rs:664`, `openward-ssh/src/proxy.rs:67`
- **Arreglo:** Resolver con `tokio::net::lookup_host` y conectar desde OpenWard alternando familias con arranque escalonado (unos 250 ms) o, como mínimo, un tope por dirección, pasando el socket a `client::connect_stream`; aplicarlo también al proxy.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-115"></a>
**CX-115 · M · esfuerzo S · Q4.** Los trabajos SFTP terminados o fallidos mantienen abierta la conexión SSH tras cerrar la pestaña.

Cada `Job` conserva un `Arc<Link>` con la sesión SFTP y el `Arc<Live>`, y `finish` no lo suelta ni vacía `items`/`ahead`. Mientras quede una fila en la cola (hecha, fallida o cancelada; «Limpiar terminados» no quita las fallidas), la conexión de una pestaña ya cerrada sigue autenticada en el servidor, sin keepalive ni indicador.

- **Dónde:** `openward-sftp/src/transfer.rs:670-675`, `openward-sftp/src/transfer.rs:271`, `openward-app/src/sftp.rs:309-312`
- **Arreglo:** Soltar el enlace, `items` y `ahead` al pasar a Done o Cancelled; en Failed y Paused guardar una referencia débil más el perfil y volver a pedir el enlace al reanudar; vaciar el `Link` cuando se queda sin navegador ni trabajos activos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-116"></a>
**CX-116 · B · esfuerzo S · Q4.** Una sesión SSH que muere por una señal se trata como salida limpia y su pestaña se cierra sola.

El núcleo descarta `exit-signal` y deja la sesión terminada sin código; la app cuenta «sin código» como 0 y, con el ajuste por defecto, cierra la pestaña en el siguiente frame. Si el administrador mata la sesión o el shell cae por memoria, la pestaña desaparece sin mensaje ni la última pantalla.

- **Dónde:** `tabs/tabs.dart:212-220`, `openward-app/src/terminal.rs:1124-1128`, `openward-app/src/terminal.rs:1148`
- **Arreglo:** Conservar la señal en el núcleo (campo propio o código 128+n), que `_closeOnExit` no la trate como limpia y mostrar «terminado por la señal X», manteniendo el cierre para equipos que no envían código.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-117"></a>
**CX-117 · B · esfuerzo S · Q4.** El autoarranque de túneles corre dentro de la tarea de la sesión: retrasa el shell, no tiene límite y un aborto lo deja en «Abriendo».

`session()` y SFTP esperan a `ctx.autostart(...)`, que abre los túneles en serie y sin timeout en `tcpip-forward`. Si la tarea se aborta en esa espera (cerrar pestaña, «Cancelar»), el estado queda en `Opening` y `begin()` ya no abre ese túnel hasta cerrarlo a mano; con un servidor que no contesta, la conexión entera se queda en «Conectando».

- **Dónde:** `openward-app/src/lib.rs:1227`, `openward-app/src/tunnels.rs:214-224`, `openward-app/src/tunnels.rs:307-317`
- **Arreglo:** Lanzar el autoarranque en una tarea aparte (como `learn_systems`) con límite por túnel y un guard que, al soltarse sin terminar, pase el ticket a `Failed` o `Closed`.

<a id="cx-118"></a>
**CX-118 · B · esfuerzo S · Q4.** Firma sk-ed25519 tomada por DER cuando empieza por 0x30 (una de cada 256).

`HidKeys::assert` decide que la firma es ECDSA en DER mirando solo el primer byte; una firma Ed25519 de 64 bytes empieza por 0x30 una de cada 256 veces y entonces la conversión falla. El inicio de sesión con una llave `sk-ssh-ed25519` falla de forma esporádica e irreproducible, y al reintentar funciona.

- **Dónde:** `openward-fido/src/hid.rs:99-103`, `openward-fido/src/lib.rs:98-104`, `openward-fido/src/lib.rs:157-168`
- **Arreglo:** Pasar el tipo de clave a `Authenticator::assert` (o convertir en `sign` según `algorithm`) y convertir de DER solo para ECDSA, con una prueba de firma Ed25519 que empieza por 0x30.

<a id="cx-119"></a>
**CX-119 · B · esfuerzo S · Q4.** Un túnel cuyo destino falla no deja rastro: sigue «Abierto» y el cliente solo ve un cierre.

Si el servidor rechaza `direct-tcpip` (destino apagado, puerto equivocado, reenvío prohibido) o falla el destino local de un túnel remoto, se cierra el socket sin guardar motivo ni contar el fallo. El cliente ve «connection reset» y la página de Túneles sigue en verde.

- **Dónde:** `openward-app/src/tunnels.rs:537-554`, `openward-ssh/src/client.rs:344-352`
- **Arreglo:** Guardar por túnel el último error de conexión con su hora y un contador de rechazos, y mostrarlo en la fila del túnel.

<a id="cx-120"></a>
**CX-120 · B · esfuerzo S · Q5.** El descifrado de la clave privada (bcrypt-pbkdf) se hace en un worker del runtime de red, que solo tiene dos.

`load_key` llama a `load_material` en línea, así que leer y descifrar la clave con frase ocupa uno de los 2 workers de tokio por los que pasan sesiones, pings y túneles. Con seis paneles reconectando a la vez y claves de muchas rondas (`ssh-keygen -a 100`) puede retrasar segundos la salida y los pings de sesiones sanas; el coste real está sin medir.

- **Dónde:** `openward-app/src/connect.rs:910-931`, `openward-app/src/connect.rs:941-969`, `openward-app/src/lib.rs:132-136`
- **Arreglo:** Envolver `load_material` en `tokio::task::spawn_blocking` con ruta y frase por valor (frase en `Zeroizing`) y medir con claves de 16 y 100 rondas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con CX-12 de las auditorías anteriores.

<a id="cx-121"></a>
**CX-121 · B · esfuerzo S · Q4.** El canal del agente se acepta en cualquier momento si el host tiene reenvío, lo pida o no una sesión.

`server_channel_open_agent_forward` acepta y conecta al agente local siempre que la conexión se abrió con `agent_forward`, opción que también reciben las conexiones que solo llevan SFTP o túneles. Un servidor comprometido puede pedir firmas al agente aunque ningún terminal haya solicitado el reenvío; es CO-7, aún sin contrato decidido.

- **Dónde:** `openward-ssh/src/client.rs:356-373`, `openward-app/src/connect.rs:437-441`, `openward-ssh/src/client.rs:1463-1465`
- **Arreglo:** Anotar en `Shared` que una sesión envió la petición de reenvío y aceptar el canal solo entonces, no pasar `agent_forward` a las conexiones de SFTP y túneles, y cerrar CO-7 en docs/plan/seguridad-0.3.3.md con una prueba.
- **Notas:** relacionado con CO-7 de las auditorías anteriores.

<a id="cx-122"></a>
**CX-122 · B · esfuerzo S · Q4.** Los canales que abre el servidor sin pedirlos (session, x11, direct-tcpip, streamlocal) se aceptan.

El `Handler` solo redefine los canales forwarded-tcpip y de agente; para el resto, russh 0.64.1 confirma el canal por defecto y lo registra en la sesión. Un servidor hostil puede abrir miles de canales (ventana anunciada de 16 MiB cada uno) y hacer crecer la memoria del cliente sin tope; CO-9 los daba por descartados.

- **Dónde:** `openward-ssh/src/client.rs:231-374`, `vendor/russh-0.64.1/src/client/mod.rs:2940-2950`, `vendor/russh-0.64.1/src/client/mod.rs:2959-2973`
- **Arreglo:** Redefinir `server_channel_open_session`, `_x11`, `_direct_tcpip`, `_direct_streamlocal` y `_forwarded_streamlocal` para soltar `reply` sin aceptar, poner un tope de canales abiertos por el servidor en los dos tipos aceptados y corregir la frase de CO-9.
- **Notas:** relacionado con CO-9 de las auditorías anteriores.

<a id="cx-123"></a>
**CX-123 · B · esfuerzo S · Q4.** Certificados de host: no se miran las opciones críticas ni los comodines en los principals.

`check_certificate` acepta un certificado de host con opciones críticas y compara los principals por igualdad exacta. Con una CA que emite `*.prod.ejemplo.com` responde `NotForHost` y pregunta por una clave desconocida en cada host, justo lo que la CA debía evitar.

- **Dónde:** `openward-ssh/src/known_hosts.rs:361-414`, `openward-ssh/src/known_hosts.rs:406-409`
- **Arreglo:** Devolver `BadCertificate` con un `CertProblem` nuevo si hay opciones críticas y comparar los principals con el emparejador de patrones de known_hosts, con dos pruebas de certificados generados en la propia prueba.
- **Notas:** relacionado con CO-9 de las auditorías anteriores.

<a id="cx-124"></a>
**CX-124 · B · esfuerzo S · Q4.** CONNECT del proxy HTTP: el host se interpola sin validar y quedan copias de la contraseña sin borrar.

`http_connect` compone la petición con `format!` a partir de una dirección que nadie valida contra espacios ni CR/LF, así que un host importado puede inyectar cabeceras o una segunda petición en la conexión que lleva las credenciales del proxy. Además la contraseña se copia en `String`/`Vec` normales (`user:password`, su base64, la petición y el paquete SOCKS5).

- **Dónde:** `openward-ssh/src/proxy.rs:91-99`, `openward-ssh/src/proxy.rs:156-160`, `openward-ssh/src/proxy.rs:26-27`
- **Arreglo:** Rechazar al construir el plan (y en `proxy::connect`) las direcciones con caracteres de control o espacios y construir la petición y el paquete SOCKS en buffers `Zeroizing`, con una prueba de CR/LF en tests/proxy.rs.
- **Notas:** relacionado con CO-9, CX-11 de las auditorías anteriores.

<a id="cx-125"></a>
**CX-125 · B · esfuerzo S · Q4.** El núcleo deja que el hook convierta en aprendida una clave de host revocada o cambiada.

En `check_server_key`, un `true` de `on_untrusted` pasa el veredicto a `Verdict::Learned` también para `Changed` y `Revoked`. Hoy no ocurre solo porque el hook de la app devuelve `false` en esos casos; otro llamador o una simplificación del `match` aceptaría una clave revocada sin más barrera.

- **Dónde:** `openward-ssh/src/client.rs:276-299`, `openward-app/src/connect.rs:488-499`
- **Arreglo:** Llamar al hook solo para `Unknown` y `OtherType` (o ignorar su `true` en los demás veredictos) y fijarlo con una prueba unitaria con un hook que siempre acepta.

<a id="cx-126"></a>
**CX-126 · B · esfuerzo S · Q4.** Claves RSA: firma SHA-1 sin avisar si el servidor no anuncia `server-sig-algs`, y un segundo de espera por clave.

`auth_key` y `auth_agent` firman con `ssh-rsa` (SHA-1) cuando el servidor no envía la extensión, sin que ningún ajuste lo permita (para claves de host sí hace falta `legacy_host_keys`), y cada clave RSA espera hasta 1 s a esa extensión. Con un servidor antiguo y tres claves RSA el inicio de sesión tarda 3 s más.

- **Dónde:** `openward-ssh/src/client.rs:1224-1228`, `openward-ssh/src/client.rs:1262-1266`, `vendor/russh-0.64.1/src/client/mod.rs:754-764`
- **Arreglo:** Consultar el hash una vez por sesión y guardarlo; sin `server-sig-algs`, probar `rsa-sha2-256` y dejar `ssh-rsa` solo con el modo heredado del host, diciéndolo en el motivo del fallo.

<a id="cx-127"></a>
**CX-127 · B · esfuerzo S · Q4.** Sin límite de tiempo después de autenticar: abrir canales y listar el agente pueden esperar para siempre.

`Session::sftp`, `shell_with`, `command_with` y los túneles locales/SOCKS esperan la apertura de canal sin límite, y `Agent::connect`/`Agent::keys` tampoco lo tienen (la firma sí, 120 s). Con un servidor que contesta al keepalive pero no a la apertura, o con `SSH_AUTH_SOCK` apuntando a un agente detenido, la pestaña se queda abriendo o autenticando indefinidamente.

- **Dónde:** `openward-ssh/src/client.rs:1510-1522`, `openward-ssh/src/client.rs:1120-1134`, `openward-app/src/tunnels.rs:544-548`
- **Arreglo:** Envolver las aperturas de canal y la petición de subsistema, shell o comando con `self.limit` vía `Session::answer` (devolviendo `NoAnswer`) y poner un límite corto a `Agent::connect` más `keys()`, siguiendo con los archivos si vence.
- **Notas:** relacionado con CX-6 de las auditorías anteriores.

<a id="cx-128"></a>
**CX-128 · B · esfuerzo S · Q4.** El PATH del shell de login se queda en «no hay» si la primera consulta tarda más de 3 s.

`login_path` guarda en un `OnceCell` también el fallo: si la primera consulta vence (perfil de shell lento tras arrancar el Mac), todos los ProxyCommand y `find_program` usan el PATH de launchd hasta reiniciar la app. La consulta usa `-l -c`, así que tampoco ve lo que se añade en `.zshrc`.

- **Dónde:** `openward-ssh/src/client.rs:415-441`, `openward-ssh/src/client.rs:403-408`, `openward-ssh/src/client.rs:448`
- **Arreglo:** Guardar solo los aciertos y reintentar en la siguiente llamada, subir el tope y lanzar la consulta en segundo plano al arrancar; valorar pedir también el PATH del modo interactivo.
- **Notas:** relacionado con CX-7 de las auditorías anteriores.

<a id="cx-129"></a>
**CX-129 · B · esfuerzo S · Q4.** ProxyCommand en Windows: las comillas del comando se rompen al pasar por `cmd /C`.

`shell_command` pasa la línea con `.arg(command)`, que la entrecomilla con las reglas de argv de C que `cmd.exe` no entiende. Un ProxyCommand con comillas (ruta en «Program Files») falla con el error del intérprete; sin comillas funciona.

- **Dónde:** `openward-ssh/src/client.rs:392-402`
- **Arreglo:** En la rama de Windows pasar la línea con `raw_arg`, envuelta en comillas exteriores para `cmd /S /C`, y añadir a la CI de Windows una prueba de ProxyCommand con comillas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-130"></a>
**CX-130 · B · esfuerzo M · Q4.** El aviso del servidor antes de autenticar (USERAUTH_BANNER) se descarta.

El `Handler` no redefine `auth_banner` y la implementación por defecto de russh no hace nada: el texto ni se muestra ni llega al registro. Cuando el servidor explica por ahí el rechazo (cuenta caducada, bloqueo, mantenimiento) o exige un aviso legal, el usuario solo ve «autenticación fallida».

- **Dónde:** `openward-ssh/src/client.rs:231-374`, `vendor/russh-0.64.1/src/client/encrypted.rs:137-142`, `vendor/russh-0.64.1/src/client/mod.rs:2726-2732`
- **Arreglo:** Implementar `auth_banner` guardando el texto en `Shared.info` con tope de tamaño y sin caracteres de control, emitir un evento para mostrarlo en la tarjeta de conexión como texto del servidor e incluirlo en el fallo de autenticación.

<a id="cx-131"></a>
**CX-131 · B · esfuerzo M · Q4.** Si el límite vence durante el intercambio de claves, la tarea de russh y su socket quedan huérfanos.

`within_limit` suelta el futuro de `client::connect_stream` cuando russh ya lanzó la tarea de sesión, que durante el intercambio inicial no atiende su canal de mensajes ni tiene `inactivity_timeout`. Contra un servidor que envía la identificación y calla, cada intento y cada reintento automático (15 s) deja una tarea y un descriptor abiertos hasta salir de la app.

- **Dónde:** `openward-ssh/src/client.rs:664`, `openward-ssh/src/client.rs:583-593`, `vendor/russh-0.64.1/src/client/mod.rs:1234-1236`
- **Arreglo:** Conectar el socket en OpenWard y envolverlo en un flujo que devuelva fin de datos al soltar una guarda que conserva `open`, con una prueba de servidor falso que comprueba que el socket se cierra (comparte la base con el arreglo de direcciones múltiples).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="cx-132"></a>
**CX-132 · B · esfuerzo M · Q5.** El núcleo sondea en reposo: cada grabación despierta cuatro veces por segundo y cada túnel y SFTP, una.

El escritor de cada grabación espera con `wait_timeout_while` de 250 ms aunque no haya nada que volcar, y cada enlace SFTP y cada túnel duermen 1 s para mirar `live.is_closed()`, además del temporizador de bloqueo de 1 s. Con 6 pestañas grabando, 3 túneles y un SFTP en reposo son unos 30 despertares por segundo indefinidos, que impiden el reposo profundo del proceso en un portátil con batería.

- **Dónde:** `openward-app/src/logs/recorder.rs:249-252`, `openward-app/src/sftp.rs:315-319`, `openward-app/src/tunnels.rs:324-328`
- **Arreglo:** En la grabadora esperar sin límite (`Condvar::wait_while`) salvo cuando esté `dirty`, y exponer en `Live` un `closed().await` sobre `watch` o `Notify` que sustituya los `sleep` de sftp.rs y tunnels.rs; medir con `powermetrics --samplers tasks` con objetivo de menos de 5 despertares por segundo.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con conexion#13 de las auditorías anteriores.

## SG · Seguridad: vault cifrado, cripto y secretos

<a id="sg-101"></a>
**SG-101 · A · esfuerzo M · Q1.** El editor de túneles abre a toda la red los túneles con dirección de escucha explícita.

La interfaz trata cualquier `listenAddress` no vacío como «toda la red local», mientras que el núcleo distingue loopback de una interfaz concreta: la lista pinta `*:puerto` y el editor, al guardar cualquier cambio, escribe `0.0.0.0`. Se nota con un `LocalForward 127.0.0.1:5433 db:5432` importado de ssh_config (también `localhost` y `::1`): basta editar el nombre para que pase a escuchar en toda la red. El caso de una IP concreta depende de que esa importación no pase por `hold_back`, sin comprobar; el origen es siempre una importación.

- **Dónde:** `tunnels/tunnel_editor.dart:59`, `tunnels/tunnels_page.dart:24`, `openward-app/src/tunnels.rs:156`
- **Arreglo:** Que el núcleo exponga el alcance en `TunnelView` (este equipo / toda la red / dirección concreta) con su función `loopback`, que el editor conserve la dirección original si no se toca el selector y que la lista pinte la dirección real; pruebas con `127.0.0.1`, `localhost`, `::1`, `*` y una IP.
- **Notas:** segunda lectura: confirmado.

<a id="sg-102"></a>
**SG-102 · A · esfuerzo M · Q1.** Un archivo local derivado ilegible impide desbloquear el vault y la app no dice cuál ni ofrece salida.

Tras abrir las claves, `finish_auth` autentica historial, recientes, sesiones y la clave y metadatos de cada grabación; un solo fallo vuelve a bloquear el vault con cualquier factor, con un texto fijo sin nombre de archivo y sin la acción de reintentar/restaurar que la spec promete (el cierre total es decisión escrita en spec/protected-local-v1.md:66-69). El caso más realista es un `<id>.json` de registro mal formado: en claro se salta, tras cifrar aborta cada desbloqueo; el de un vault.db borrado a mano parte de una acción fuera de la app.

- **Dónde:** `openward-app/src/security.rs:350`, `openward-app/src/logs/mod.rs:398`, `openward-app/src/protected.rs:154`
- **Arreglo:** Si las claves abren, desbloquear siempre: apartar en cuarentena (sin descifrar ni borrar) el documento o la grabación que no autentica, informar con ruta y número de afectados y ofrecer reintentar, mostrar carpeta y descartar; igualar el cargador cifrado al de claro para metadatos mal formados y actualizar la spec.
- **Notas:** segunda lectura: confirmado.

<a id="sg-103"></a>
**SG-103 · M · esfuerzo S · Q1.** Una contraseña o un kit incorrectos se muestran como «datos locales dañados».

El fallo de autenticación (`Error::Authentication`) sube como `Error::Crypto` y la FFI lo clasifica como `VaultErrorKind::Storage`, así que la pantalla de bloqueo muestra `vaultLocalDataError` («restaura desde una copia») en vez de `vaultAuthError`; un kit mal formado sigue el mismo camino. Es el error más frecuente de esa pantalla; reintentar funciona y no se pierde nada, pero empuja a restaurar datos sanos, y las pruebas no lo ven porque el doble lanza `StateError`. Sin comprobar si ocurre igual con una clave nativa que ya no vale.

- **Dónde:** `openward-ffi/src/api/vault.rs:65`, `security/unlock.dart:132`, `app/test/vault_security_test.dart:83`, `openward-vault/src/lib.rs:38`
- **Arreglo:** Añadir `VaultErrorKind::Authentication` para `Crypto(Authentication)` y los errores de `RecoveryKit::parse`, dejar `Storage` para Io y Sql, elegir el texto por ese tipo en unlock.dart y hacer que las pruebas lancen `VaultError` reales y comprueben el tipo.
- **Notas:** segunda lectura: confirmado; relacionado con DT-5 de las auditorías anteriores.

<a id="sg-104"></a>
**SG-104 · M · esfuerzo M · Q2.** Orden de bloqueos invertido y temporizador de inactividad que pide escritura cada segundo: posible cuelgue o tirones de la interfaz.

`change_password`, la confirmación del kit y `restore_vault_backup` toman el mutex del vault, derivan Argon2id (2-4 s) y después piden `gate.read()`, al revés que el resto del código; `enforce_idle_at` llama cada segundo a `close_when`, que toma el candado de escritura antes de mirar el plazo y cierra el paso a lectores nuevos. Si en esos segundos una sesión reconecta o la interfaz llama a `hosts()`, puede formarse un ciclo que cuelga la app; sin ciclo, las llamadas síncronas se congelan, igual que con el terminal local persistente (hasta 2+2 s con `gate.read()` cogido). El ciclo no se ha reproducido.

- **Dónde:** `openward-app/src/security.rs:748`, `openward-app/src/security.rs:847`, `openward-app/src/local_sessions.rs:289`
- **Arreglo:** En `enforce_idle_at` comprobar el vencimiento sin candado y tomar el de escritura solo si venció; fijar un único orden puerta -> vault sacando Argon2id del mutex (preparar, soltar, `gate.read()`, aplicar); en local_sessions.rs soltar el permiso antes del trabajo lento y revalidar; prueba de regresión con tres hilos y tiempo límite.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-3 de las auditorías anteriores.

<a id="sg-105"></a>
**SG-105 · M · esfuerzo S · Q2.** El bloqueo por inactividad usa un reloj monotónico que no cuenta el tiempo en suspensión.

La última actividad y el vencimiento se miden con `std::time::Instant`, que en macOS, Linux y Android no avanza mientras el equipo duerme; si la señal de suspensión no llega (caso que la spec admite y cubre con este respaldo), la cuenta se reanuda donde estaba. Con autobloqueo a 15 min y la tapa cerrada a los 2 min, quien la abra ocho horas después tiene el vault abierto otros 13 minutos. Falta comprobarlo por plataforma.

- **Dónde:** `openward-app/src/security.rs:306`, `openward-app/src/security.rs:844`, `spec/vault-session-v1.md:53`
- **Arreglo:** Guardar también la hora de pared (`SystemTime`) de la última actividad y bloquear cuando cualquiera de los dos relojes supere el plazo, tratando un tic muy retrasado como reanudación; prueba con reloj inyectado.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="sg-106"></a>
**SG-106 · M · esfuerzo M · Q2.** La copia .owvault lleva el envoltorio que solo depende de la contraseña, contra lo que dicen ADR-004 y keys-v1.

Cada .owvault incluye la cabecera OWVH completa con la caja OWKB, que se abre solo con la contraseña, aunque ADR-004 afirma que la KEK «no sale del equipo» y keys-v1 que OWVH/OWKB son locales. Quien consiga una copia guardada en la nube o enviada por correo puede probar contraseñas sin conexión y sin el kit (Argon2id desde 64 MiB x 1 pasada; política mínima de 12 caracteres y zxcvbn 3).

- **Dónde:** `openward-crypto/src/backup.rs:34`, `docs/adr/ADR-004-vault-y-jerarquia-de-claves.md:18`, `spec/keys-v1.md:76`
- **Arreglo:** Decidirlo y escribirlo: corregir ADR-004, keys-v1 y el modelo de amenazas, avisar al exportar de que la copia es tan fuerte como la contraseña y valorar una copia «solo kit» (formato v2 sin OWKB) como opción o valor por defecto.

<a id="sg-107"></a>
**SG-107 · M · esfuerzo M · Q2.** La calibración de Argon2id sube pasadas antes que memoria y los parámetros no se revisan nunca.

`calibrate_with` parte de 64 MiB y solo duplica la memoria cuando 16 pasadas tardan menos de 500 ms, al revés de lo que recomienda RFC 9106; el equipo de la evidencia queda en 128 MiB x 16 (706 ms) cuando 256 MiB x 8 costaría lo mismo al usuario y el doble de memoria por intento al atacante. Los parámetros solo cambian al cambiar la contraseña, así que una medida con el equipo cargado se queda para siempre. Las cifras alternativas están sin medir.

- **Dónde:** `openward-crypto/src/password/calibration.rs:47`, `openward-crypto/src/password.rs:45`, `docs/evidence/kdf-calibration-v0.4.md:44`
- **Arreglo:** Buscar primero la mayor memoria que quepa en 1 s (tope 256 MiB en escritorio, menor en móvil, suelo de 64 MiB) y después ajustar pasadas; al desbloquear con contraseña, reenvolver OWKB si los parámetros guardados quedan por debajo de la calibración actual; actualizar spec y evidencia.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="sg-108"></a>
**SG-108 · M · esfuerzo S · Q1.** Borrar un registro elimina la clave de la grabación aunque el archivo cifrado no se haya podido borrar, y eso bloquea el vault.

`remove_files` sigue tras un fallo y borra `<id>.key` aunque no haya podido borrar `<id>.cast.gz`; en el siguiente desbloqueo `unlock_private` encuentra la grabación cifrada huérfana y devuelve «encrypted recording key is missing», lo que deja el vault inaccesible hasta borrar el archivo a mano. El disparador supuesto (Windows con el archivo abierto por un antivirus u otro proceso) no se ha reproducido.

- **Dónde:** `openward-app/src/logs/mod.rs:697`, `openward-app/src/logs/mod.rs:353`, `openward-app/src/logs/mod.rs:331`
- **Arreglo:** En `remove_files`, borrar `<id>.key` solo si los demás archivos del registro se borraron, con una prueba que simule el fallo de borrado de la grabación.
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="sg-109"></a>
**SG-109 · M · esfuerzo M · Q2.** Un fallo al confirmar el kit consume la preparación: hay que repetirlo todo y queda un PDF de un kit que nunca valió.

`complete_setup_using` saca la preparación antes de comparar los grupos 3 y 12 (campos ocultos de 4 caracteres) y también la pierde si falla `before_encrypt` por haber sesiones con registro abiertas, condición que solo se comprueba al final. El diálogo se queda en la confirmación con un error genérico que se repite en cada reintento, y el PDF ya guardado, sin fecha ni identificador, es de un kit que no se activará. Visto desde la interfaz: un error al teclear los grupos del kit deja el alta del cifrado sin salida.

- **Dónde:** `openward-app/src/security.rs:524`, `security/settings.dart:343`, `openward-app/src/security/recovery_document.rs:36`, `security/settings.dart:323`
- **Arreglo:** Comprobar las precondiciones en `prepare_setup`, no consumir la preparación si los grupos no coinciden (reintentos con tope), distinguir en el diálogo «grupos incorrectos», «cierra las sesiones» y «preparación caducada» volviendo al paso 1 cuando ya no hay preparación, e imprimir fecha y huella corta del kit en la hoja.

<a id="sg-110"></a>
**SG-110 · M · esfuerzo L · Q2.** Cambiar la contraseña o regenerar el kit no rota claves, la rotación no existe y la app no lo dice.

Ambas operaciones reenvuelven las mismas semillas y la misma clave del vault en la misma generación; la spec remite a una «rotación» que el código no tiene, y la interfaz solo dice «Contraseña cambiada. El kit sigue siendo válido». Quien sospeche de una filtración y cambie la contraseña sigue expuesto: con la contraseña antigua y una copia antigua de vault.db o de un .owvault se obtiene la clave actual.

- **Dónde:** `openward-vault/src/recovery.rs:123`, `spec/recovery-v1.md:37`, `l10n/app_es.arb:4684`
- **Arreglo:** A corto plazo (S), decirlo en los diálogos de contraseña y kit y en THREAT_MODEL, con un flujo guiado «vault nuevo + restaurar»; a medio plazo (L), una operación «Rotar claves» que cree una generación nueva y vuelva a cifrar los ítems en una transacción.

<a id="sg-111"></a>
**SG-111 · M · esfuerzo M · Q2.** La contraseña maestra se usa byte a byte, sin normalización Unicode.

La spec fija «sin normalización implícita» y el código pasa a Argon2id los bytes UTF-8 tal como llegan, de modo que una tilde o una eñe precompuesta y su forma descompuesta dan claves distintas. Se notaría al restaurar el .owvault en otro sistema o en el móvil con un teclado que emita la otra forma: el desbloqueo falla con la contraseña «correcta» y solo queda el kit; corregirlo más tarde exige cambio de versión. Falta probar con teclados reales.

- **Dónde:** `spec/keys-v1.md:68`, `openward-crypto/src/password.rs:40`, `openward-app/src/security.rs:469`
- **Arreglo:** Normalizar a NFC antes de Argon2id bajo una versión o marca explícita en OWKB y OWRP, probando en los vaults actuales la forma tecleada y su NFC, con vectores no ASCII; como mínimo inmediato, avisar al crear o cambiar la contraseña si no está en NFC.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="sg-112"></a>
**SG-112 · B · esfuerzo S · Q4.** Las imágenes del protocolo gráfico siguen con los valores por defecto de la biblioteca, sin límite propio.

El motor se crea sin fijar el límite de almacenamiento de imágenes, los tres medios de carga (archivo, temporal, memoria compartida) ni el tamaño máximo de APC, aunque la interfaz no pinta imágenes. La salida remota puede ocupar memoria fuera del tope de 256 MiB del historial y, si el medio «archivo» viene activado, hacer que el cliente abra rutas locales; los valores por defecto reales están sin leer.

- **Dónde:** `openward-ghostty/src/engine.rs:376`, `openward-ghostty/src/engine.rs:437`, `openward-ghostty/build-libghostty.sh:67`
- **Arreglo:** Al crear el motor, poner el almacenamiento de imágenes a 0, los tres medios a falso y un tope pequeño de APC, precedido de una prueba que lea los valores por defecto y otra que envíe una imagen y compruebe que `primary_image_bytes` sigue en 0.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TE-4 de las auditorías anteriores.

<a id="sg-113"></a>
**SG-113 · B · esfuerzo M · Q3.** El aviso de Termius se salta al arrastrar la carpeta y promete un permiso del sistema que en Windows y Linux no existe.

El diálogo «Leer los datos de Termius» solo sale por el botón; al arrastrar la carpeta, la detección pide la clave al llavero sin ese aviso (IM-7 sigue abierta). Además el texto promete un permiso del sistema que solo existe en macOS: en Windows y en Linux con el llavero abierto la clave se entrega sin preguntar.

- **Dónde:** `import/programs.dart:38`, `openward-import/src/detect.rs:142`, captura `Linux/51-import-termius.png`
- **Arreglo:** Separar detección y lectura para que la FFI devuelva «es Termius, falta confirmar» antes de tocar el llavero y la app muestre el mismo diálogo, con la introducción redactada por plataforma.
- **Notas:** relacionado con IM-7 de las auditorías anteriores.

<a id="sg-114"></a>
**SG-114 · B · esfuerzo S · Q3.** Nombres que pone el servidor se enseñan sin marcar caracteres invisibles en varios diálogos de SFTP.

El arreglo de AM-2 marca bidi y ancho cero en la lista y en dos diálogos de «Abrir», pero el mismo nombre sale tal cual en renombrar, eliminar, permisos, la tabla de conflictos, la cola, la barra de edición y el aviso de «cambió en el servidor». Un `factura` + U+202E + `fdp.exe` se ve marcado en la lista y como `facturaexe.pdf` en «¿Eliminar…?» y en la cola.

- **Dónde:** `sftp/sftp_view.dart:393`, `sftp/dialogs.dart:208`, `sftp/queue_view.dart:203`
- **Arreglo:** Pasar por `visibleName` todo nombre que venga del servidor mediante un getter (`FileEntry.shownName`, `TransferJob.shownName`) y ampliar la prueba existente a un diálogo y a la cola.
- **Notas:** relacionado con AM-2 de las auditorías anteriores.

<a id="sg-115"></a>
**SG-115 · B · esfuerzo S · Q4.** Pegado con caracteres ocultos: el botón por defecto sigue siendo «Pegar».

Cuando el texto trae controles o bidi el diálogo cambia el título, pero el foco inicial sigue en «Pegar», así que el Intro reflejo de quien iba a ejecutar la orden confirma sin leer el aviso.

- **Dónde:** `terminal/paste.dart:29`, `terminal/paste.dart:52`
- **Arreglo:** Con `hasHidden(text)`, poner el foco inicial en «Cancelar» y «Pegar» como botón de aviso, con un caso más en `paste_test.dart`.
- **Notas:** relacionado con TM-14, DS-12 de las auditorías anteriores.

<a id="sg-116"></a>
**SG-116 · B · esfuerzo S · Q4.** Caracteres invisibles que la revisión de pegado no marca.

`visibleForm` marca C0, DEL, C1 y 19 puntos bidi o de ancho cero, pero deja fuera U+00AD, U+180E, U+2061-2064, los rellenos U+115F, U+1160 y U+3164, U+FFF9-FFFB y los caracteres de etiqueta U+E0001 y U+E0020-E007F. Con ellos `hasHidden` da falso y un pegado de una línea ni siquiera pregunta.

- **Dónde:** `terminal/visible_text.dart:8`, `terminal/visible_text.dart:34`
- **Arreglo:** Añadir esos puntos y rangos a la tabla (nombre corto o `⟨U+XXXX⟩`) y sus casos a la prueba.
- **Notas:** relacionado con TM-14 de las auditorías anteriores.

<a id="sg-117"></a>
**SG-117 · B · esfuerzo S · Q2.** Clave guardada en `~/.ssh` al importar: en Windows no se fija ningún permiso y no se avisa si queda sin cifrar.

La casilla promete un archivo «que solo podrás leer tú»: en Unix se cumple (0600 y carpeta 0700), pero fuera de Unix el modo se ignora y el archivo hereda los permisos de la carpeta. Además una clave que en Termius no tenía frase de paso pasa a un archivo en claro sin que la vista previa lo diga. Falta comprobar la ACL real en Windows con perfil normal y redirigido.

- **Dónde:** `openward-app/src/programs.rs:957`, `l10n/app_es.arb:3112`, captura `Linux/52-import-preview.png`
- **Arreglo:** En Windows, crear el archivo con una ACL solo para el usuario o comprobarla y avisar, no afirmar «solo podrás leer tú» sin garantía, y añadir a `KeyMatch` si la clave tiene frase para avisar «quedará sin cifrar».
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DA-6 de las auditorías anteriores.

<a id="sg-118"></a>
**SG-118 · B · esfuerzo S · Q2.** Exportar una clave sigue aplicando `chmod 600` después de copiar y sin mirar si funcionó.

El archivo se copia y después se lanza `chmod 600` sin comprobar el código de salida (en Windows no se hace nada), y se anuncia el éxito; es la tarjeta DA-6, sin cambios. Al exportar a un volumen sin permisos POSIX la clave queda con los permisos del destino y la app dice «exportada».

- **Dónde:** `keys/key_actions.dart:60`, `keys/key_actions.dart:65`
- **Arreglo:** Crear el destino ya privado desde el núcleo, como hace `exportVaultKey`, y comprobar el resultado antes de anunciar el éxito.
- **Notas:** relacionado con DA-6 de las auditorías anteriores.

<a id="sg-119"></a>
**SG-119 · B · esfuerzo S · Q2.** El campo de clave privada pegada no desactiva sugerencias ni aprendizaje del teclado, y el archivo elegido se lee sin límite.

El `TextField` multilínea donde se pega la clave privada no fija `autocorrect: false`, `enableSuggestions: false` ni `enableIMEPersonalizedLearning: false`, a diferencia de los campos de frase del mismo diálogo, así que en Android e iOS el teclado la trata como texto normal. Además `File(file.path).readAsString()` carga entero cualquier archivo: elegir por error una imagen de varios GB deja la app sin responder.

- **Dónde:** `keys/key_dialogs.dart:514`, `keys/key_dialogs.dart:625`
- **Arreglo:** Añadir los tres indicadores al campo y rechazar archivos de más de 1 MiB antes de leerlos.

<a id="sg-120"></a>
**SG-120 · B · esfuerzo S · Q2.** Kit de recuperación: copias parciales sin borrar, texto no canónico aceptado y propósito sin comprobar en la copia.

`RecoveryKit::text()` y `parse()` hacen crecer cadenas cuyas reasignaciones dejan trozos del kit en memoria sin borrar; `parse()` usa `from_str_radix`, que acepta un «+» inicial (varios textos para el mismo kit, p. ej. «OWRK1-+A+B-…»); y `backup::seal` dice exigir un envoltorio de kit pero acepta también el propósito nativo, que hoy solo evita el llamador.

- **Dónde:** `openward-crypto/src/unlock.rs:155`, `openward-crypto/src/unlock.rs:186`, `openward-crypto/src/backup.rs:32`
- **Arreglo:** Usar `String::with_capacity` en `text()` y `parse()`, rechazar grupos que no sean todo `is_ascii_hexdigit` y exigir el propósito Recovery dentro de `backup::seal`, con casos con «+» en las pruebas.

<a id="sg-121"></a>
**SG-121 · B · esfuerzo S · Q2.** La calibración de Argon2id falla ante un error de reserva aunque ya tenga una configuración medida válida.

`measure(params)?` propaga cualquier error, también cuando una medida anterior ya dio un resultado válido (está documentado y fijado por una prueba). En un equipo rápido con memoria comprometible limitada (paginación agotada en Windows, RLIMIT_AS o overcommit=2 en Linux) fallar al reservar 128 MiB impide crear el vault o cambiar la contraseña cuando 64 MiB funcionaba; sin reproducir. Es requisito previo si se adopta la búsqueda con memoria primero.

- **Dónde:** `openward-crypto/src/password/calibration.rs:32`, `openward-crypto/src/password/calibration.rs:213`, `spec/keys-v1.md:59`
- **Arreglo:** Si la medida falla con `Error::Memory` y ya hay un resultado, dejar de subir memoria y devolver el mejor; propagar solo si falla la primera medida, ajustando la prueba y la spec.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="sg-122"></a>
**SG-122 · B · esfuerzo S · Q2.** Un error después de `phase(Changing)` en `install_legacy` deja la sesión en «cambiando» hasta reiniciar.

Tras poner la fase en Changing, tres `?` (`Vault::open_in_memory()`, `is_device_only()`, `has_recovery()`) pueden salir sin restaurar la fase ni avisar, y las pantallas de bloqueo y de alta desactivan sus controles en esa fase. Un error de SQLite justo tras instalar el vault cifrado deja la app en «Autenticando…» sin poder teclear hasta cerrarla.

- **Dónde:** `openward-app/src/security.rs:662`, `openward-app/src/security.rs:686`, `security/unlock.dart:165`
- **Arreglo:** Un guard de ámbito que al salir con error deje la fase en Locked (o Legacy según `is_encrypted()`) y llame a `notify()`, calculando los dos indicadores sin `?`.

<a id="sg-123"></a>
**SG-123 · B · esfuerzo S · Q1.** Un vault.security.json ilegible impide arrancar la app.

Si el archivo del plazo de autobloqueo existe y mide 32 bytes o menos, se lee con `read_to_string(...)?`: un contenido no UTF-8 o sin permiso de lectura hace fallar `VaultSession::open` y la app muestra el error de arranque con el vault intacto, mientras que un número inválido sí cae a los 900 s por defecto.

- **Dónde:** `openward-app/src/security.rs:158`, `openward-app/src/lib.rs:117`
- **Arreglo:** Tratar el error de lectura como valor ausente (900 s) y reescribir el archivo al guardar el ajuste, con una prueba con contenido no UTF-8.

<a id="sg-124"></a>
**SG-124 · B · esfuerzo S · Q5.** El cambio de contraseña hace cuatro derivaciones Argon2id con el vault retenido, además de la calibración.

`change_password` calibra y después, con el mutex del vault tomado, deriva cuatro veces (comprobar la actual, sellar la cabecera, sellar el paquete de cuenta y reabrirlo para verificarlo): unos 3 s a 750 ms por derivación, sin medir, durante los que cualquier otra lectura del vault espera. Una de las cuatro es evitable sin cambiar el formato.

- **Dónde:** `openward-app/src/security.rs:747`, `openward-vault/src/recovery.rs:163`, `openward-vault/src/recovery.rs:175`
- **Arreglo:** Verificar el paquete de cuenta con la clave recién derivada al sellarlo, sin repetir Argon2id; hacerlo junto al cambio de orden de bloqueos, que saca la derivación del mutex.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

## DT · Datos: vault, claves, SFTP e importadores

<a id="dt-101"></a>
**DT-101 · A · esfuerzo M · Q1.** Un solo elemento inválido hace fallar toda la importación de otro programa, con un mensaje genérico.

Ningún importador filtra hosts sin dirección ni túneles sin destino; la vista previa los marca todos y `vault.create_all` es todo o nada, así que una sola sesión de PuTTY sin «Host Name» entre 40 hace que no entre ninguna. El aviso no nombra el ítem y la lectura se libera, por lo que hay que empezar de cero.

- **Dónde:** `openward-import/src/putty.rs:215`, `openward-app/src/programs.rs:841-843`, `import/programs.dart:67-81`
- **Arreglo:** Añadir un paso común `Bundle::normalize` (desde `detect::read`) que marque como no importables los hosts sin dirección y descarte con aviso `BadValue` los túneles sin destino o con puerto 0, hacer que el error del vault nombre el ítem y que la vista previa no se cierre al fallar; dentro del mismo arreglo, comprobar el caso sin verificar del `ProxyJump` a sí mismo (ssh_config.rs:797-801, que va por import.rs:170).
- **Notas:** segunda lectura: confirmado.

<a id="dt-102"></a>
**DT-102 · A · esfuerzo S · Q1.** Renombrar o cambiar la frase de una clave del vault puede sobrescribir otra clave distinta.

`rename_secret` y `change_phrase` no actualizan por id: pasan por `save_secret`, que hace upsert sobre el primer secreto con ese (kind, binding), el más antiguo. Con dos claves guardadas desde la misma ruta (exige haber renombrado la primera y que el archivo haya cambiado), renombrar o cambiar la frase de la nueva escribe su material privado encima de la antigua, sin aviso.

- **Dónde:** `openward-vault/src/secrets.rs:80-87`, `openward-vault/src/secrets.rs:139-143`, `openward-app/src/vault_keys.rs:245-254`
- **Arreglo:** Actualizar por id en `rename_secret` y `change_phrase`, dar a cada clave de `store_file` un binding único, validar la unicidad de (kind, binding) en el vault y añadir la prueba de regresión con dos claves del mismo origen.
- **Notas:** segunda lectura: confirmado.

<a id="dt-103"></a>
**DT-103 · A · esfuerzo M · Q1.** Una subida «en sitio» interrumpida deja el archivo remoto truncado y el reintento con «solo si es más nuevo» lo da por omitido.

Si el destino existe con otro dueño o grupo (p. ej. deploy:www-data), la subida no usa `.part`: `upload_in_place` trunca el nombre real y no deja rastro en el trabajo. Si se corta, al reanudar con «solo si es más nuevo» (u «Omitir») `keep_existing` ve el destino truncado como más reciente y el trabajo acaba «Hecho» con un omitido y medio archivo en el servidor; con «Reemplazar» el reintento lo reescribe entero.

- **Dónde:** `openward-sftp/src/transfer.rs:1283-1292`, `openward-sftp/src/transfer.rs:1177-1183`, `openward-sftp/src/transfer.rs:1322-1337`
- **Arreglo:** Recordar por elemento que hay una escritura en sitio empezada y saltarse `keep_existing` al reintentar, dejar un error propio que nombre el destino incompleto si se cancela o falla, y cuando solo difiera el grupo escribir en `.part` con el gid del destino y renombrar.
- **Notas:** segunda lectura: confirmado; relacionado con DT-8 de las auditorías anteriores.

<a id="dt-104"></a>
**DT-104 · A · esfuerzo M · Q1.** Un solo elemento problemático hace fallar la carpeta entera y «Reanudar» tropieza siempre en el mismo.

No existe «omitir y seguir»: un enlace roto o que sale de la carpeta elegida aborta la subida antes de copiar nada, y al bajar basta una subcarpeta ilegible, un enlace a un dispositivo o, en Windows, un nombre con `:` (subir un proyecto con un venv de Python o bajar /etc falla siempre). Es una decisión vigente y probada (SF-5), así que el arreglo es un cambio de diseño.

- **Dónde:** `openward-sftp/src/transfer_local.rs:229`, `openward-sftp/src/remote.rs:519-526`, `openward-sftp/src/transfer.rs:828`
- **Arreglo:** Separar errores de elemento de errores de trabajo y terminar «Hecho, con N sin copiar» con el detalle a la vista, manteniendo que un enlace que escapa nunca se copia y actualizando las dos pruebas de tests/servers.rs que hoy exigen el fallo.
- **Notas:** segunda lectura: confirmado; relacionado con SF-5 de las auditorías anteriores.

<a id="dt-105"></a>
**DT-105 · M · esfuerzo M · Q3.** Tras recuperar la conexión las transferencias SFTP no se reanudan solas, y con la pestaña cerrada no pueden reanudarse.

El navegador reconecta, pero nadie vuelve a encolar los trabajos que fallaron con `Lost`: una bajada de 80 GB cortada de madrugada sigue parada al 23 % por la mañana hasta pulsar «Reanudar» fila por fila, y si la pestaña SFTP se cerró «Reanudar» falla de inmediato. docs/plan/v0.2.md:314 dice que la cola reanuda al reconectar y que anota lo incompleto al cerrar, pero la cola vive solo en memoria.

- **Dónde:** `openward-app/src/sftp.rs:228-272`, `openward-sftp/src/transfer.rs:720`, `sftp/queue_view.dart:411-417`
- **Arreglo:** Al reponer la sesión tras una reconexión, reencolar los trabajos de ese enlace con error `Lost` (tope de reintentos y espera creciente, sin tocar los pausados a mano), dar salida a los enlaces sin navegador («abre el host para seguir») y guardar un registro mínimo de incompletos o corregir el documento.

<a id="dt-106"></a>
**DT-106 · M · esfuerzo S · Q2.** La lista de identidades marca como «falta» las claves guardadas en el vault.

`inspect_identity` solo trata aparte las referencias `enclave:`; una `vault:<id>` se resuelve como ruta bajo ~/.ssh y sale `KeyState::Missing`. Tras guardar una clave en el vault, la página Identidades y el selector del editor de hosts dicen que la clave falta aunque la conexión funciona, mientras que el editor de la identidad (que usa la `key_info` de la FFI) dice que está.

- **Dónde:** `openward-ffi/src/api/identities.rs:235-251`, `openward-app/src/keys.rs:108-111`, `identities/identities_page.dart:186-188`
- **Arreglo:** Un único resolvedor de referencias (archivo, `vault:`, `enclave:`) compartido por `inspect_identity` y `key_info`, listando las claves del vault una vez por llamada, con prueba de `vault:<id>` existente y borrado.

<a id="dt-107"></a>
**DT-107 · M · esfuerzo S · Q3.** Al reimportar, los túneles nuevos de hosts ya importados se anuncian pero nunca entran.

La vista previa cuenta como nuevos los túneles que no están en el vault y pone «trae N túnel» junto a hosts ya importados, pero esos hosts no se pueden marcar y `apply` solo crea túneles de hosts elegidos. El botón queda como «Importar 0 hosts» y al pulsarlo no entra ningún túnel, pese a que el informe promete que al reimportar «solo entra lo nuevo».

- **Dónde:** `openward-app/src/programs.rs:772-780`, `import/program_preview.dart:358-363`, captura `Linux/53-import-report.png`
- **Arreglo:** En `apply`, traer también los túneles nuevos de hosts ya importados (`have.host(&t.host).is_some()`), o que la vista previa cuente solo lo que entrará con la selección actual; añadir prueba de reimportación con un túnel nuevo en un host existente.

<a id="dt-108"></a>
**DT-108 · M · esfuerzo S · Q3.** ssh_config con BOM o con un byte que no es UTF-8 se importa mal o no se importa.

El importador de `~/.ssh/config` es el único que lee con `files::read_to_string` (UTF-8 estricto, sin quitar el BOM). Con BOM y `Host` en la primera línea, ese host desaparece y sus opciones pasan a ser globales, de modo que todos los demás heredan su `HostName`, usuario y puerto; con un solo byte en Latin-1 (un comentario con tilde) no sale ningún host.

- **Dónde:** `openward-import/src/ssh_config.rs:382-391`, `openward-import/src/files.rs:35-38`, `openward-import/src/text.rs:5-15`
- **Arreglo:** Leer con `files::read` y decodificar quitando el BOM y sin fallar por bytes sueltos, con pruebas de BOM en la primera línea `Host` y de un comentario en Latin-1.

<a id="dt-109"></a>
**DT-109 · M · esfuerzo S · Q3.** Cualquier carpeta con un `.ini` se toma por SecureCRT y cada `.ini` se convierte en un host.

Al arrastrar una carpeta basta un `.ini` en cualquier nivel para leerla como SecureCRT, y cada `.ini` pasa a ser una sesión sin comprobar que lo sea; para PuTTY solo se mira el primer archivo por orden alfabético. Una carpeta de sesiones de PuTTY con un `desktop.ini` da un único host «desktop», la carpeta `Config` de SecureCRT da hosts «Global» y «SSH2» sin dirección, y `~/.putty` no se reconoce porque el primero es `randomseed`.

- **Dónde:** `openward-import/src/detect.rs:188-209`, `openward-import/src/securecrt.rs:182-190`, `openward-import/src/securecrt.rs:67-69`
- **Arreglo:** Aceptar un `.ini` solo si trae `S:"Hostname"` o `D:"Is Session"` y decidir SecureCRT cuando al menos uno lo cumpla; para PuTTY, muestrear archivos hasta dar con uno con `HostName`/`Protocol` e ignorar los que no sean sesiones.

<a id="dt-110"></a>
**DT-110 · M · esfuerzo S · Q3.** Dos sesiones de PuTTY o KiTTY con el mismo nombre dan «duplicate item id» y no se importa nada.

El id de un host de PuTTY/KiTTY es el nombre de la sesión y el lector no comprueba repetidos, así que `apply` crea dos ítems con el mismo `ItemId` y el vault rechaza el lote entero. Ocurre con un `.reg` que trae a la vez los árboles de PuTTY y KiTTY, o con KiTTY portátil y dos sesiones homónimas en subcarpetas distintas.

- **Dónde:** `openward-import/src/putty.rs:92-97`, `openward-app/src/programs.rs:706-713`, `openward-vault/src/lib.rs:514-518`
- **Arreglo:** Garantizar ids únicos al salir de cada importador (en el mismo `Bundle::normalize` del hallazgo de elementos inválidos): quedarse con la última repetida avisando, y en KiTTY usar carpeta más nombre como id manteniendo el antiguo como alternativa.

<a id="dt-111"></a>
**DT-111 · M · esfuerzo M · Q3.** Termius: se promete «nada a medias», pero los registros que no se entienden se saltan y el resto se importa.

El aviso previo y la cabecera del módulo dicen que si algo no se entiende no se importa nada, pero un registro ilegible solo suma a un contador y un `content` que no descifra queda en `None`. El host cuyo `ssh_config` se saltó entra con puerto 22, sin usuario ni clave, y al reimportar figura como existente, así que no se corrige nunca.

- **Dónde:** `openward-import/src/termius/idb.rs:153-156`, `openward-import/src/termius/model.rs:83-87`, `l10n/app_es.arb:4105`
- **Arreglo:** Decidir y alinear: rechazar cuando haya registros ilegibles en los almacenes que usa el modelo, o marcar en la vista previa los hosts afectados y permitir volver a traerlos; ajustar el texto del aviso y el comentario del módulo a lo elegido.

<a id="dt-112"></a>
**DT-112 · M · esfuerzo S · Q2.** Con el vault bloqueado la cola de transferencias se ve vacía y deja de actualizarse; la edición remota en curso falla.

`transfers()` devuelve lista vacía con la puerta bloqueada y Dart lo toma por «no hay trabajos»: vacía la cola, para el temporizador y la oculta, y tras desbloquear nada vuelve a sondear. Una subida de 40 min con bloqueo a los 15 deja al usuario sin barra de «Transferencias», y una copia de edición remota que espera lanza «the copy stopped» aunque siga. Falta reproducirlo en vivo.

- **Dónde:** `openward-ffi/src/api/app.rs:899-911`, `sftp/transfers.dart:42-50`, `sftp/remote_edit.dart:194-200`
- **Arreglo:** Que `transfers()` distinga «bloqueado» de «vacío», que `TransferQueue` conserve la última lista y sondee al desbloquear, y que `RemoteEdits._transfer` trate el nulo con el vault bloqueado como «esperar».
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-113"></a>
**DT-113 · M · esfuerzo S · Q5.** Generar, importar o cambiar la frase de una clave del vault retiene el mutex del vault durante RSA y bcrypt.

`vault_keys::generate`, `change_phrase`, `import` y `store_file` hacen el trabajo caro con el candado del vault tomado. Al crear una clave RSA «En el vault», las lecturas `#[frb(sync)]` de la interfaz (hosts, grupos, búsqueda) esperan el mutex en el hilo de la UI durante segundos y la ventana no responde; las reconexiones y el temporizador de bloqueo ocupan los 2 workers del runtime. Es la clase de DT-3, arreglada solo para claves en archivo.

- **Dónde:** `openward-ffi/src/api/keychain.rs:247-259`, `openward-app/src/vault_keys.rs:133-161`, `openward-app/src/vault_keys.rs:280-298`
- **Arreglo:** Generar y cifrar fuera del candado y tomar el vault solo para `new_label` y guardar; en `change_phrase` leer, soltar, derivar y volver a tomar comprobando la revisión; en `store_file` e `import` leer y normalizar antes de tomarlo.
- **Notas:** relacionado con DT-3 de las auditorías anteriores.

<a id="dt-114"></a>
**DT-114 · M · esfuerzo S · Q5.** Historial, recientes y sesiones se cifran y se sincronizan a disco en el hilo de la interfaz.

`read_local_document`, `write_local_document` y `erase_local_document` son `#[frb(sync)]`: cada guardado serializa el documento entero (hasta 2000 comandos), lo cifra y hace dos sincronizaciones a disco en el hilo de Dart. El historial se guarda medio segundo después de cada Intro, lo que puede notarse como tirones en la salida del terminal, más con antivirus en Windows o en móvil; el coste está sin medir.

- **Dónde:** `openward-ffi/src/api/local_data.rs:19-47`, `openward-app/src/protected.rs:102-119`, `history/history.dart:191-212`
- **Arreglo:** Medir `writeLocalDocument` con 2000 entradas en macOS, Windows y Android y, si se confirma, hacer asíncronas las tres funciones con una cola por documento que fusione escrituras, dejando un vaciado síncrono solo al bloquear y al salir.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-4 de las auditorías anteriores.

<a id="dt-115"></a>
**DT-115 · M · esfuerzo M · Q3.** La navegación SFTP comparte canal con las transferencias y cada petición espera detrás de unos 2 s de datos en vuelo.

Navegador y cola usan la misma sesión SFTP; `pipe` mantiene en vuelo unos 2 s de datos por archivo (hasta 32 MiB) con hasta 2 trabajos, y el servidor contesta en orden. Durante una subida grande, abrir otra carpeta (al menos cuatro idas y vueltas de 2 a 4 s) puede tardar del orden de 10 s; la cifra está deducida, no medida.

- **Dónde:** `openward-sftp/src/pipe.rs:25-36`, `openward-app/src/sftp.rs:89-91`, `openward-sftp/src/transfer.rs:720`
- **Arreglo:** Abrir un segundo canal sftp sobre la misma conexión SSH para las transferencias (o para el navegador); alternativa menor, reducir la ventana mientras haya peticiones interactivas pendientes.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-116"></a>
**DT-116 · M · esfuerzo S · Q3.** Las carpetas copiadas pierden el setgid heredado del padre y su contenido cambia de grupo.

La carpeta recién creada recibe un chmod 0700 exacto y al terminar `modo & permitido & 0o777`, lo que borra el setgid heredado. Al subir `informes/` a un /srv/proyecto 2775 root:equipo, la carpeta queda 0755 sin g+s y su contenido con el grupo primario del usuario, así que los compañeros no pueden escribir; igual al bajar a un árbol local con setgid en Linux. Sin reproducir.

- **Dónde:** `openward-sftp/src/remote.rs:257-266`, `openward-sftp/src/transfer.rs:963`, `openward-sftp/src/transfer_local.rs:293`
- **Arreglo:** Leer el modo tras `mkdir` y conservar `modo & 0o2000` en el chmod privado y en el final, limitando la verificación a los bits rwx; añadir a la matriz un caso con padre g+s.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con SF-3 de las auditorías anteriores.

<a id="dt-117"></a>
**DT-117 · M · esfuerzo M · Q3.** Termius: la unión de identidades es cuadrática y agota el presupuesto, así que los inventarios grandes se rechazan.

El presupuesto de trabajo es de 1.000.000 de unidades y por cada host o grupo sin identidad directa se recorre entera la tabla de unión cobrando una unidad por fila; además se decodifican todos los almacenes. Con unos 1.400 hosts enlazados por esa tabla el recorrido solo ya consume el presupuesto y la importación se rechaza como «No se ha podido leer el archivo»; el umbral está calculado, no medido.

- **Dónde:** `openward-import/src/termius/budget.rs:21-25`, `openward-import/src/termius/model.rs:390-400`, `openward-import/src/termius/idb.rs:140-157`
- **Arreglo:** Indexar `config_identities` una sola vez en un `HashMap`, decodificar solo los almacenes que consulta `model.rs`, medir el consumo con fixtures de 1.000 y 2.000 hosts y dar un motivo propio en lugar de `Unreadable`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con IM-5 de las auditorías anteriores.

<a id="dt-118"></a>
**DT-118 · M · esfuerzo S · Q3.** Un listado remoto con muchos enlaces no se muestra hasta resolverlos todos, a dos idas y vueltas por enlace.

`list` espera a `follow_links` antes de devolver nada, y cada enlace hace `readlink` y luego `stat` en serie con 16 tareas a la vez. A 80 ms de latencia, /usr/lib/x86_64-linux-gnu (unos 1500 enlaces) tarda del orden de 15 s y /etc/ssl/certs (unos 300) unos 3 s con el panel cargando.

- **Dónde:** `openward-sftp/src/remote.rs:112-116`, `openward-sftp/src/remote.rs:160-176`, `openward-sftp/src/remote.rs:21`
- **Arreglo:** Lanzar `readlink` y `stat` a la vez y subir el tope a 32-64, o mejor devolver primero el listado y rellenar el destino de los enlaces en una segunda entrega.
- **Notas:** relacionado con DT-15 de las auditorías anteriores.

<a id="dt-119"></a>
**DT-119 · M · esfuerzo M · Q3.** Carpetas remotas enormes: el listado se acumula entero, no se entrega por partes ni se puede cancelar.

`read_dir` lee todos los `readdir` en serie y acumula un `Vec<Entry>` completo (con dos `String` de dueño y grupo por entrada) que cruza la FFI de una vez, sin tope ni cancelación. Entrar por error en un directorio con 300 000 archivos deja minutos de «cargando» y el canal ocupado aunque se salga de la carpeta; sin medir.

- **Dónde:** `openward-sftp/src/remote.rs:120-146`, `openward-app/src/sftp.rs:94-105`, `openward-ffi/src/api/sftp.rs:258`
- **Arreglo:** Entregar el listado por lotes hacia Dart con cancelación al cambiar de carpeta, compartir las cadenas de dueño y grupo y avisar o cortar a partir de cierto número de entradas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-120"></a>
**DT-120 · M · esfuerzo S · Q3.** Linux: si falta `secret-tool`, importar de Termius dice «elige Permitir» y no ofrece detalles.

En Linux la clave de Termius se pide ejecutando `secret-tool`; si no está instalado, el fallo de arranque se trata como «el llavero dijo que no» y el usuario lee que reintente y elija «Permitir», sin botón de detalles. Reintentar no sirve y nada indica que falta un paquete; queda por comprobar en qué distribuciones falta de serie.

- **Dónde:** `openward-import/src/termius/keychain.rs:87-97`, `import/programs.dart:147-149`, `l10n/app_es.arb:3270`
- **Arreglo:** Distinguir `ErrorKind::NotFound` con un motivo y texto propios que digan qué instalar (o leer el Secret Service por D-Bus) y añadir «Detalles» a los fallos del llavero.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-121"></a>
**DT-121 · M · esfuerzo S · Q3.** SecureCRT (XML): una clave autocerrada `<key .../>` se apila y nunca se retira.

El lector trata igual `Event::Start` y `Event::Empty` para `<key>` pero solo desapila en `Event::End`, que un elemento autocerrado no emite. Una carpeta vacía `<key name="Antiguos"/>` hace que las sesiones siguientes cuelguen de ella y cambien de id; con dos antes de `Sessions` no se importa ninguna. Falta confirmar que las exportaciones reales escriben claves autocerradas.

- **Dónde:** `openward-import/src/securecrt.rs:44`, `openward-import/src/securecrt.rs:54-62`, `openward-import/src/securecrt.rs:63-78`
- **Arreglo:** Separar el caso `Event::Empty` de `key` (no apilar, o apilar y retirar en el mismo paso) y añadir prueba con una carpeta vacía autocerrada antes y dentro de `Sessions`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-122"></a>
**DT-122 · M · esfuerzo M · Q1.** En un vault cifrado, una sola fila dañada impide desbloquear y exportar todo.

Al cargar el índice, cualquier error de `store.body` en una fila (AEAD que no autentica, sobre mal codificado) se propaga y `finish_unlock` vuelve a bloquear el vault entero; `snapshot_json` hace lo mismo al exportar. Un byte cambiado en una ficha entre 3.000 deja las otras 2.999 sin ver ni exportar, sin modo de rescate ni copia automática.

- **Dónde:** `openward-vault/src/lib.rs:234`, `openward-vault/src/store.rs:251`, `openward-vault/src/backup.rs:185`
- **Arreglo:** Mantener el cierre total para cabecera y metadatos privados y poner la fila dañada en cuarentena (no cargarla ni reescribirla, contarla y enseñarla), permitir exportar el resto diciendo cuántas quedan fuera y dejar la decisión escrita en spec/vault-sqlite-v2.md.

<a id="dt-123"></a>
**DT-123 · M · esfuerzo S · Q2.** En macOS e iOS las escrituras del vault no fuerzan el volcado a disco (falta `fullfsync`).

`configure` solo pone `journal_mode=WAL` y `synchronous=FULL`; en plataformas Apple `fsync()` no vacía la caché del disco y nada activa `PRAGMA fullfsync`. Tras un corte de luz justo después de guardar se pueden perder las últimas fichas o quedar una página inconsistente, que con el hallazgo de la fila dañada bloquea el vault entero.

- **Dónde:** `openward-vault/src/store.rs:90`, `openward-vault/src/migration.rs:472`, `openward-app/src/security.rs:554`
- **Arreglo:** Activar `PRAGMA fullfsync=ON` y `checkpoint_fullfsync=ON` bajo `cfg(target_vendor = "apple")`, también en la conexión temporal de la migración, anotarlo en la especificación y medir una importación grande antes y después.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-124"></a>
**DT-124 · M · esfuerzo S · Q2.** La restauración de una copia falla entera si una sola ficha antigua no cumple las reglas de hoy.

`prepare_restore` valida cada ficha y devuelve el primer error, pero exportar no valida y las reglas se han endurecido (p. ej. `KnownHost::is_well_formed` desde la 0.3.2). Una copia `.owvault` con una clave de host de forma antigua se exporta sin problema y luego no se puede restaurar: no entra ninguna ficha.

- **Dónde:** `openward-vault/src/backup.rs:286`, `openward-vault/src/lib.rs:1120`, `openward-vault/src/lib.rs:930`
- **Arreglo:** En la restauración, abortar solo por reglas de integridad (referencias, ciclos, tamaños) e importar o saltar con recuento las fichas que fallan reglas de forma, y avisar al exportar de las que hoy no pasarían.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-125"></a>
**DT-125 · M · esfuerzo S · Q2.** Tras «Continuar sin cifrado» y activar después el cifrado, restaurar una copia se rechaza siempre aunque el vault esté vacío.

La migración copia la marca `plaintext_opt_in_v1` a los metadatos privados y `empty_for_restore` exige que sean exactamente el paquete vacío, así que ese vault nunca cuenta como vacío. En un equipo nuevo, quien entra sin cifrado y luego lo activa para restaurar su copia recibe «Este vault no está vacío» con cero fichas y sin salida desde la app.

- **Dónde:** `openward-vault/src/migration.rs:193`, `openward-vault/src/backup.rs:271`, `openward-vault/src/lib.rs:142`
- **Arreglo:** No copiar `plaintext_opt_in_v1` a los metadatos privados al migrar y hacer que `empty_for_restore` ignore las claves internas conocidas, con una prueba que recorra abrir en claro, optar, migrar y restaurar.

<a id="dt-126"></a>
**DT-126 · M · esfuerzo M · Q3.** Las comprobaciones estrictas de permisos harían fallar las subidas en servidores que rechazan o ignoran SETSTAT.

`upload` exige que `set_attrs` sobre el `.part` tenga éxito antes de renombrar, y las carpetas exigen 0700 exacto tras el chmod y el modo exacto al finalizar; un servidor sin chmod no podría recibir carpetas ni, si rechaza SETSTAT, archivos. Contra OpenSSH sobre un sistema de archivos POSIX no falla y el impacto real no está medido: probar antes OpenSSH de Windows, un destino exFAT/vfat o CIFS y una pasarela sobre almacenamiento de objetos; si fallan, vuelve a A.

- **Dónde:** `openward-sftp/src/transfer.rs:1312`, `openward-sftp/src/remote.rs:257-266`, `openward-sftp/src/transfer.rs:963-974`
- **Arreglo:** Tras medirlo, tratar los metadatos como mejor esfuerzo con aviso en el trabajo y detectar una vez por sesión si el servidor aplica chmod, manteniendo la carpeta privada 0700 donde sí se aplica.
- **Notas:** segunda lectura: confirmado en parte, redactado según la corrección; a comprobar ejecutando o midiendo antes de arreglar; relacionado con SF-3 de las auditorías anteriores.

<a id="dt-127"></a>
**DT-127 · M · esfuerzo M · Q3.** Bajar a un disco que no aplica permisos Unix (FAT, exFAT, algunos recursos de red) falla o no reanuda.

El lado local da por hecho que chmod funciona: `mkdir` aplica 0700 con error duro, `finish` verifica el modo exacto y `open_part` recrea el `.part` si su modo tiene bits de más, así que en un volumen 0777 nunca se reanuda. Bajar 20 GB a un disco exFAT terminaría «Ha fallado» con todo ya copiado y «Reanudar» repetiría el fallo.

- **Dónde:** `openward-sftp/src/transfer_local.rs:293`, `openward-sftp/src/transfer_local.rs:364-372`, `openward-sftp/src/transfer.rs:1407-1411`
- **Arreglo:** Sondear al adquirir el destino local si el volumen aplica chmod y, si no, saltarse el modo privado, la verificación exacta y el reinicio del `.part` con un aviso en el trabajo; tratar `set_modified` y `set_local_mode` como aviso.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con SF-3 de las auditorías anteriores.

<a id="dt-128"></a>
**DT-128 · M · esfuerzo M · Q3.** Una carpeta subida a medias y cancelada queda en 0700 para siempre y volver a subirla la da por buena.

Las carpetas se crean privadas y solo reciben su modo real en `finalize_directories`; si el trabajo se cancela o la app se cierra, se quedan en 0700 y un trabajo nuevo las ve existentes y no les corrige el modo. Subir public_html/, cancelar y relanzar termina «Hecho» pero el servidor web devuelve 403.

- **Dónde:** `openward-sftp/src/transfer.rs:941-980`, `openward-sftp/src/transfer.rs:370-378`, `openward-sftp/src/remote.rs:242-254`
- **Arreglo:** Al cancelar o quitar un trabajo, aplicar a las carpetas registradas la misma finalización (o borrarlas si quedaron vacías) y avisar cuando se fusiona en una carpeta existente en 0700 cuyo origen es más abierto.
- **Notas:** relacionado con SF-3 de las auditorías anteriores.

<a id="dt-129"></a>
**DT-129 · M · esfuerzo S · Q3.** Los enlaces a carpetas y los archivos especiales se omiten sin decirlo y el trabajo termina «Hecho».

Al expandir una carpeta no se siguen los enlaces a carpetas y se descartan los archivos especiales, pero ni se cuentan ni se anotan. Al bajar /var/www/app con `current -> releases/…`, `current` no existe en la copia y nada lo dice.

- **Dónde:** `openward-sftp/src/remote.rs:539-540`, `openward-sftp/src/transfer_local.rs:229-232`, `openward-sftp/src/transfer.rs:1022-1026`
- **Arreglo:** Contar por tipo lo dejado fuera durante la expansión, con las primeras rutas, y mostrarlo en la fila y en el detalle del trabajo (misma lista de «sin copiar» que el arreglo de la carpeta que falla entera).

<a id="dt-130"></a>
**DT-130 · M · esfuerzo S · Q3.** Cada trabajo fallido o en pausa retiene un descriptor local y «Limpiar terminados» no quita los fallidos.

La autoridad local (directorio o archivo abierto) se conserva a través de fallo y pausa y solo se suelta en Done o Cancelled, y `clear_finished` no incluye los fallidos. Subir 400 archivos seleccionados a una carpeta de solo lectura deja 400 filas y 400 descriptores abiertos, que con un límite de 256 por proceso haría fallar aperturas y conexiones nuevas.

- **Dónde:** `openward-sftp/src/transfer.rs:676-679`, `openward-sftp/src/transfer.rs:723-743`, `openward-sftp/src/transfer.rs:594-596`
- **Arreglo:** Soltar `j.local` al fallar guardando dev/ino para revalidar al reanudar, y añadir «Quitar fallidos» o incluirlos en «Limpiar».
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-131"></a>
**DT-131 · M · esfuerzo M · Q3.** El solape fijo de 16 MiB al reanudar subidas reenvía de más y es menor que la ventana máxima en vuelo (32 MiB).

Cada reanudación de una subida retrocede 16 MiB (los archivos menores reempiezan de cero; casi 3 min a 100 KiB/s), mientras las descargas reanudan en el byte exacto. Además `pipe::upload` puede tener hasta 32 MiB sin confirmar: en un servidor que aplique escrituras desordenadas, un corte podría dejar un hueco más allá del solape que no se reescribe, lo que está por comprobar.

- **Dónde:** `openward-sftp/src/transfer.rs:49`, `openward-sftp/src/transfer.rs:1270-1273`, `openward-sftp/src/pipe.rs:55-69`
- **Arreglo:** Llevar en `pipe::upload` la marca contigua confirmada y reanudar desde ella dentro de la misma ejecución; para un `.part` de una ejecución anterior, usar como solape el máximo de `MAX_WINDOW` y `RESUME_OVERLAP`, con una aserción que ate las dos constantes.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-132"></a>
**DT-132 · M · esfuerzo M · Q3.** Seleccionar muchos archivos es varias veces más lento que copiar la carpeta que los contiene.

La interfaz crea un trabajo por origen: `conflicts()` pregunta por cada uno en serie y luego solo corren 2 trabajos a la vez, cada uno repitiendo `dest_exists`. Con 500 archivos pequeños y 80 ms de ida y vuelta son unos 40 s sin progreso y luego 2 a 3 minutos, frente a 28 s como carpeta, con 500 filas en la cola.

- **Dónde:** `openward-sftp/src/transfer.rs:169-196`, `openward-sftp/src/transfer.rs:45`, `sftp/sftp_controller.dart:101-125`
- **Arreglo:** Aceptar en el núcleo una petición con varios orígenes de la misma carpeta expandida en un solo trabajo con `FILES_AT_ONCE`, resolver los conflictos con un único listado del destino y preguntar `dest_exists` solo cuando la opción lo necesite.
- **Notas:** relacionado con DT-7 de las auditorías anteriores.

<a id="dt-133"></a>
**DT-133 · M · esfuerzo M · Q5.** La cola de transferencias copia todos los trabajos por la FFI síncrona y reconstruye la vista cuatro veces por segundo, cambie algo o no.

Mientras algo se mueve, un Timer de 250 ms llama a `app.transfers()` (`frb(sync)`), que clona y serializa la vista de todos los trabajos, terminados incluidos, y notifica sin comparar. Con 3.000 trabajos (un trabajo por archivo seleccionado) se estiman 3-15 ms por tick en el hilo de la interfaz, sin medir.

- **Dónde:** `sftp/transfers.dart:32-50`, `openward-ffi/src/api/app.rs:899-910`, `openward-sftp/src/transfer.rs:484-500`
- **Arreglo:** Exponer un número de versión de la cola o un stream `watch_transfers`, sondear solo un resumen más los trabajos en curso y no notificar en Dart si nada cambió; objetivo medido: `_poll` por debajo de 1 ms con 3.000 trabajos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-134"></a>
**DT-134 · M · esfuerzo M · Q3.** Cola global de dos trabajos sin reparto por servidor ni prioridad: un host lento bloquea a los demás y a la edición remota.

`pump` arranca trabajos por orden de llegada hasta 2 en total, sean del host que sean, y la edición remota usa esa misma cola. Con dos descargas de 5 GB de un NAS lento, un doble clic sobre nginx.conf en otro servidor no abre el archivo hasta que acabe una, sin que nada lo explique.

- **Dónde:** `openward-sftp/src/transfer.rs:637-659`, `openward-sftp/src/transfer.rs:45`, `sftp/remote_edit.dart:186-193`
- **Arreglo:** Límite por enlace y uno global más alto con turnos entre enlaces, una clase interactiva para las copias de la edición remota que no cuente contra el límite, y decir en la fila en cola a qué espera.

<a id="dt-135"></a>
**DT-135 · M · esfuerzo M · Q3.** Borrar y cambiar permisos en carpetas remotas grandes va elemento a elemento, sin progreso ni cancelación.

`Remote::remove` hace un lstat redundante y un borrado por entrada, en serie, y `chmod_entry` tres peticiones por entrada; la tarea no informa de avance, no se puede cancelar y sigue aunque se cierre la pestaña. Borrar un node_modules de 30.000 entradas con 80 ms de ida y vuelta son unas 60.000 peticiones, más de una hora. La interfaz tampoco muestra progreso ni deja cancelar al eliminar una carpeta.

- **Dónde:** `openward-sftp/src/remote.rs:350-365`, `openward-sftp/src/remote.rs:387-439`, `openward-app/src/sftp.rs:94-105`, `sftp/sftp_view.dart:418-431`
- **Arreglo:** Usar el tipo que ya trae `read_dir`, lanzar borrados y chmod de 8 a 16 a la vez con carpetas en posorden, devolver el avance por un contador y aceptar una cancelación ligada a la pestaña.
- **Notas:** relacionado con DT-7 de las auditorías anteriores.

<a id="dt-136"></a>
**DT-136 · B · esfuerzo S · Q2.** Instalar una clave reescribe authorized_keys pasando por UTF-8 con pérdida.

`with_authorized` convierte el archivo remoto con `String::from_utf8_lossy` e `install_public_key` lo sustituye entero con ese texto. Una línea ajena con bytes no UTF-8 queda alterada con U+FFFD: cosmético en un comentario en Latin-1, pero en una opción `command="..."` cambia el comando forzado de la clave de otra persona.

- **Dónde:** `openward-app/src/keychain.rs:628`, `openward-app/src/keychain.rs:636-642`, `openward-app/src/sftp.rs:182-204`
- **Arreglo:** Trabajar con bytes: buscar la clave partiendo por `b'\n'` y añadir la línea al contenido original sin tocarlo, con prueba de una línea no UTF-8.

<a id="dt-137"></a>
**DT-137 · B · esfuerzo S · Q2.** Las claves de ~/.ssh se crean y se sustituyen sin fsync.

`write_new` escribe sin `sync_all` y `change_passphrase` renombra el temporal `.ow-new` encima de la clave sin sincronizar archivo ni carpeta, pese a que su comentario promete que nunca queda a medias. Un apagón justo después de cambiar la frase puede dejar la clave vacía, y si la app muere antes del rename queda un `<clave>.ow-new` que `looks_like_key` lista como una clave más.

- **Dónde:** `openward-app/src/keychain.rs:375-406`, `openward-app/src/keychain.rs:548-559`, `openward-app/src/keychain.rs:114-128`
- **Arreglo:** `sync_all` en `write_new`, fsync de la carpeta tras el rename en Unix y que `looks_like_key` ignore `*.ow-new` (o limpiarlos al listar).
- **Notas:** relacionado con DT-18 de las auditorías anteriores.

<a id="dt-138"></a>
**DT-138 · B · esfuerzo S · Q3.** Si no se puede colocar una clave guardada, la importación da error con el vault ya escrito.

Las claves se colocan con `hard_link` después de `create_all`; si el enlace falla (`~/.ssh` en exFAT o un recurso de red sin enlaces duros), `apply` devuelve error con los hosts ya en el vault apuntando a un archivo que no existe. El usuario ve «No se ha podido importar», se pierde el informe y al repetir los hosts figuran como ya importados.

- **Dónde:** `openward-app/src/programs.rs:841-847`, `openward-app/src/programs.rs:924-941`
- **Arreglo:** Si `hard_link` no está soportado, copiar con `create_new` y borrar el temporal; un fallo al colocar no devuelve `Err`: anotar el host en `without_key`, seguir con las demás y devolver el informe.
- **Notas:** relacionado con DT-18 de las auditorías anteriores.

<a id="dt-139"></a>
**DT-139 · B · esfuerzo S · Q3.** Pequeñas pérdidas de fidelidad sin aviso en los importadores de PuTTY, MobaXterm, SecureCRT y CSV.

Cinco casos sueltos: PuTTY deja `usuario@` dentro de la dirección si además hay `UserName` (el host no conecta) y descarta en silencio reenvíos con puerto por nombre; MobaXterm pasa un puerto inválido a 22 sin `BadValue`; SecureCRT convierte en dinámico un reenvío cuyo destino empieza por «socks»; CSV guarda la clave privada de una fila repetida antes de descartarla y queda huérfana en «Claves».

- **Dónde:** `openward-import/src/putty.rs:216-222`, `openward-import/src/securecrt.rs:426-427`, `openward-import/src/csv.rs:226-236`
- **Arreglo:** Separar siempre `usuario@` de la dirección, emitir `WarningKind::BadValue` con el valor original en PuTTY y MobaXterm (mobaxterm.rs:114), tratar como dinámico solo el marcador exacto de SecureCRT y comprobar la fila repetida antes de guardar la clave; una prueba por caso.

<a id="dt-140"></a>
**DT-140 · B · esfuerzo S · Q3.** Errores de transferencia atribuidos al archivo equivocado: fallo local como «cambió» el .part remoto y disco lleno como error genérico en inglés.

En `pipe::upload` cualquier error al leer el archivo local se convierte en `Error::Changed` con la ruta remota del `.part`; en `pipe::download` un fallo al escribir en local sale como `Error::Other` con la ruta remota. Al llenarse el disco bajando 30 GB se lee «Algo ha fallado con el archivo» y en Detalles `/srv/backup.tar: No space left on device`, que apunta al servidor.

- **Dónde:** `openward-sftp/src/pipe.rs:48-59`, `openward-sftp/src/pipe.rs:150-153`, `sftp/dialogs.dart:777-786`
- **Arreglo:** Pasar a `pipe` la ruta local y usar `Error::local`, con variantes localizadas para «sin espacio», «solo lectura» y «cuota».

<a id="dt-141"></a>
**DT-141 · B · esfuerzo S · Q2.** Renombrar una clave del vault acepta nombres vacíos o repetidos, y borrar por vault:<id> no mira el tipo de secreto.

`rename_key` llama directamente a `rename_secret`, que solo comprueba la longitud, sin la validación de `new_label` que sí se aplica al crear: se puede dejar una clave sin nombre o con el de otra, y quedan filas vacías o idénticas en Claves y en el selector. `delete_key` borra cualquier id de secreto, sea o no una clave privada.

- **Dónde:** `openward-ffi/src/api/keychain.rs:385-397`, `openward-ffi/src/api/keychain.rs:356-361`, `openward-vault/src/secrets.rs:132-138`
- **Arreglo:** Una función `vault_keys::rename` que valide con `new_label` y exija `SecretKind::PrivateKey`, y la misma comprobación de tipo al borrar; encaja con el arreglo de sobrescritura al renombrar (actualizar por id).

<a id="dt-142"></a>
**DT-142 · B · esfuerzo S · Q2.** Importar una clave en archivo acepta cualquier texto que contenga «ENCRYPTED».

`keychain::import` da por válida la entrada si contiene la palabra ENCRYPTED en cualquier sitio. Un PEM cifrado recortado o un texto cualquiera se escribe en ~/.ssh/<nombre> con 0600 y se anuncia como importado, pero la lista no lo muestra y el nombre queda ocupado: solo se puede quitar a mano.

- **Dónde:** `openward-app/src/keychain.rs:495-504`, `openward-app/src/keychain.rs:114-128`, `openward-app/src/keychain.rs:246-249`
- **Arreglo:** Exigir la misma forma que `looks_like_key` (empieza por «-----BEGIN» y la cabecera contiene «PRIVATE KEY») además de ENCRYPTED, con prueba de texto que no es clave.

<a id="dt-143"></a>
**DT-143 · B · esfuerzo S · Q3.** La ventana de transferencia usa la media desde el inicio: una caída fuerte de velocidad acaba en un falso «se cortó la conexión».

`window()` divide bytes totales entre tiempo total, así que tras minutos rápidos la ventana sigue cerca de 32 MiB aunque el enlace caiga. Con 10 min a 20 MiB/s y un límite posterior de 300 KiB/s, lo que hay en vuelo tarda unos 110 s, supera los 60 s de plazo por petición y el trabajo falla como `Lost` con la sesión viva; deducido del código, sin reproducir.

- **Dónde:** `openward-sftp/src/pipe.rs:30-36`, `openward-sftp/src/transfer.rs:862-865`, `openward-sftp/src/remote.rs:35`
- **Arreglo:** Medir la velocidad con media móvil de los últimos segundos, reducir la ventana a la mitad cuando una respuesta tarde varios segundos y distinguir el vencimiento de una petición con la conexión viva (reintentar el bloque) de la pérdida real.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-144"></a>
**DT-144 · B · esfuerzo S · Q3.** Renombrar cambiando solo mayúsculas falla en sistemas de archivos que no las distinguen.

Antes de renombrar se comprueba que el destino no exista; en APFS por defecto, NTFS o un servidor equivalente, readme.md y README.md son el mismo archivo y se devuelve `Exists`. En el panel «Este equipo» de un Mac, F2 sobre readme.md y escribir README.md da «Ya existe».

- **Dónde:** `openward-sftp/src/local.rs:56-61`, `openward-sftp/src/remote.rs:315-320`
- **Arreglo:** Si origen y destino son el mismo objeto (mismo dev/ino en local; en remoto, nombres iguales sin distinguir mayúsculas y mismo `lstat`), renombrar directamente.

<a id="dt-145"></a>
**DT-145 · B · esfuerzo S · Q3.** Termius abierto: una tabla recién volcada puede quedar fuera de la lectura sin aviso.

La lista de `.ldb` y `.log` se toma del directorio antes de leer `CURRENT` y el MANIFEST y no se comprueba que estén todas las tablas vivas. Si Termius rota su registro entre ambos pasos, los cambios más recientes desaparecen de la importación sin error; al revés, una tabla compactada da un «archivo no encontrado» que se arregla al repetir.

- **Dónde:** `openward-import/src/termius/leveldb.rs:89-107`, `openward-import/src/termius/leveldb.rs:110-127`, `openward-import/src/termius/leveldb.rs:38-39`
- **Arreglo:** Construir la lista de tablas a partir de `version.files` y, si falta alguna o una lectura da `NotFound`, reiniciar la lectura (dos o tres intentos) antes de fallar.

<a id="dt-146"></a>
**DT-146 · B · esfuerzo S · Q2.** Las claves del vault muestran el tipo y el comentario de otra forma que las de archivo.

Una clave en archivo muestra «Ed25519» o «RSA 4096» y descarta el comentario vacío; la misma clave en el vault muestra el nombre de protocolo («ssh-ed25519», «ssh-rsa» sin bits) y un comentario siempre `Some`, que deja una línea en blanco bajo el nombre. Lo heredan el selector de claves y las identidades.

- **Dónde:** `openward-app/src/vault_keys.rs:52-54`, `keys/keys_page.dart:207-209`, captura `Linux/71-keys.png`
- **Arreglo:** Usar `keys::algorithm(public.key_data())` y filtrar el comentario vacío en `vault_keys::info`.

<a id="dt-147"></a>
**DT-147 · B · esfuerzo S · Q5.** key_comment sigue siendo síncrona y lanza el programa hostname desde el hilo de la interfaz.

Tras DT-4 `key_comment` pregunta a `hostname` una sola vez, pero sigue siendo `#[frb(sync)]`: la primera apertura de «Nueva clave» crea un proceso y espera en el hilo de la UI. En Windows siempre se lanza hostname.exe sin `CREATE_NO_WINDOW`, lo que puede hacer parpadear una consola (sin comprobar), y en iOS el comentario queda en «usuario@openward».

- **Dónde:** `openward-ffi/src/api/keychain.rs:477-503`, `keys/key_dialogs.dart:74-76`
- **Arreglo:** Leer el nombre del equipo sin proceso (`gethostname` en Unix, `COMPUTERNAME` en Windows) y dejar la llamada sin disco ni procesos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-4 de las auditorías anteriores.

<a id="dt-148"></a>
**DT-148 · B · esfuerzo S · Q2.** Borrar una clave guardada en el vault o en Secure Enclave deja su referencia en hosts, grupos e identidades.

`delete_secret` no toca los `identity_files` que apuntan a `vault:<id>` o `enclave:<id>`. Al conectar, una referencia `enclave:` huérfana cortaría la autenticación antes de probar las demás claves, con el mensaje de «vault bloqueado» porque `descriptor` convierte «no existe» en `Locked`; una `vault:` huérfana se salta en silencio.

- **Dónde:** `openward-vault/src/secrets.rs:132`, `openward-vault/src/lib.rs:657`, `openward-app/src/enclave/mod.rs:76`
- **Arreglo:** Quitar la referencia de `identity_files` en la misma escritura que borra el secreto, o al menos distinguir «no existe» de «bloqueado» en `enclave::descriptor` y seguir con el resto de métodos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-149"></a>
**DT-149 · B · esfuerzo S · Q3.** Sin posix-rename, «Reemplazar» un archivo sobre una carpeta del mismo nombre la aparta como .ow-….old y termina bien.

En servidores sin esa extensión, `rename` aparta el destino, coloca el nuevo y borra el apartado con `remove_file` ignorando el resultado: si el destino era una carpeta, queda renombrada con todo su contenido y el trabajo figura «Hecho». Si la tarea se aborta entre los dos renombrados, el nombre real queda vacío.

- **Dónde:** `openward-sftp/src/remote.rs:321-337`, `openward-sftp/src/transfer.rs:1313`
- **Arreglo:** Negarse antes de apartar si el tipo del destino no coincide con el del origen, no ignorar el fallo al borrar el apartado y hacer los dos renombrados en una tarea que no se aborte a mitad.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-150"></a>
**DT-150 · B · esfuerzo S · Q3.** En Windows, colocar una descarga borra primero el destino y después renombra.

`install` elimina el archivo existente antes de renombrar el `.part`; si el renombrado falla (un antivirus o un visor tiene abierto el `.part`), el archivo anterior ya no existe y el nuevo no está en su sitio. El disparador no está comprobado en Windows.

- **Dónde:** `openward-sftp/src/transfer_local.rs:398-404`
- **Arreglo:** Usar un renombrado que sustituya sin borrar antes o apartar el antiguo y restaurarlo si falla, como ya hace `Remote::rename`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dt-151"></a>
**DT-151 · B · esfuerzo S · Q3.** Si el origen cambia entre intentos, el .part anterior del propio trabajo queda huérfano.

El nombre del `.part` depende de ruta, tamaño y fecha del origen; si el archivo cambia entre un intento y la reanudación se calcula otro nombre y el viejo ya no lo conoce nadie ni se borra. Al bajar un log que crece y reanudar tras un corte, el primer `.part` (p. ej. 6 GB) se queda en Descargas para siempre.

- **Dónde:** `openward-sftp/src/transfer.rs:1399`, `openward-sftp/src/transfer.rs:1271-1272`, `openward-sftp/src/transfer.rs:568-581`
- **Arreglo:** Guardar por elemento todos los `.part` creados por el trabajo, borrar los anteriores al crear uno nuevo y borrarlos todos al terminar o cancelar.
- **Notas:** relacionado con DT-2 de las auditorías anteriores.

<a id="dt-152"></a>
**DT-152 · B · esfuerzo S · Q3.** Los archivos cuyo tamaño declarado es 0 (p. ej. /proc, /sys) se descargan vacíos y se dan por copiados.

La descarga lee exactamente los bytes que dice el fstat; los archivos virtuales declaran 0 aunque tengan contenido, así que bajar /proc/cpuinfo deja un archivo de 0 bytes con el trabajo «Hecho».

- **Dónde:** `openward-sftp/src/transfer.rs:1397`, `openward-sftp/src/transfer.rs:1459-1461`, `openward-sftp/src/pipe.rs:125`
- **Arreglo:** Hacer una lectura final que deba devolver EOF y, si trae datos, seguir leyendo hasta EOF ajustando el total y el progreso.

<a id="dt-153"></a>
**DT-153 · B · esfuerzo S · Q3.** La subida no cierra el identificador remoto cuando se pausa, se cancela o falla un paso intermedio.

Las descargas envuelven el identificador en `SourceHandle`, que lo cierra al soltarse, pero las subidas y `read_dir` lo llevan como cadena y nunca envían CLOSE si la tarea se aborta. Tras muchas pausas o fallos los descriptores se acumulan en el servidor hasta que toda apertura falla y hay que reconectar.

- **Dónde:** `openward-sftp/src/transfer.rs:1280-1307`, `openward-sftp/src/transfer.rs:1330-1334`, `openward-sftp/src/remote.rs:122-144`
- **Arreglo:** Un guardián para los identificadores de escritura y de directorio cuyo `Drop` llame a `close_later`, usado en `upload`, `upload_in_place` y `read_dir`.

<a id="dt-154"></a>
**DT-154 · B · esfuerzo M · Q3.** Nombres locales que no son UTF-8 se convierten con pérdida y después no se encuentran.

En Linux la expansión y el listado pasan los nombres por `to_string_lossy`, que sustituye los bytes no válidos por U+FFFD: la ruta ya no es la del archivo. Subir una carpeta con un archivo antiguo en Latin-1 falla en ese archivo (y con él la carpeta), y en el panel local no se puede abrir, renombrar ni borrar.

- **Dónde:** `openward-sftp/src/transfer.rs:1116-1120`, `openward-sftp/src/transfer_local.rs:231`, `openward-sftp/src/local.rs:20`
- **Arreglo:** Llevar las rutas locales como `PathBuf` hasta el final, separadas del nombre remoto, decidir de forma explícita el nombre en el servidor y marcar la entrada como «nombre no representable» en el listado.

<a id="dt-155"></a>
**DT-155 · B · esfuerzo S · Q2.** Los temporales de una instalación de cifrado interrumpida no se limpian nunca.

La copia cifrada se prepara en `.openward-encrypted-*.tmp` y, si el proceso muere antes del `rename`, se queda; la especificación lo admite pero nada lo recoge después. Queda para siempre una copia completa del vault cifrada con una contraseña que el usuario cree descartada.

- **Dónde:** `openward-vault/src/migration.rs:361`, `spec/vault-sqlite-v2.md:71`
- **Arreglo:** Al abrir el vault, con el candado de proceso tomado, borrar los `.openward-encrypted-*.tmp` (y sus `-wal`/`-shm`) que sean archivos regulares del usuario, y actualizar la prueba de corte por fases y la especificación.

<a id="dt-156"></a>
**DT-156 · B · esfuerzo S · Q3.** Los nombres cercanos al máximo del sistema de archivos no caben con el sufijo .ow-xxxxxxxx.part.

El `.part` añade 17 bytes al nombre final, así que un nombre legal de más de 238 bytes (unos 80 caracteres en japonés o chino) no se puede subir ni bajar, y dentro de una carpeta la hace fallar entera.

- **Dónde:** `openward-sftp/src/transfer.rs:69`, `openward-sftp/src/transfer.rs:1271`, `openward-sftp/src/transfer.rs:1398-1400`
- **Arreglo:** Si el nombre más 17 bytes supera 255, usar un `.part` de nombre corto en la misma carpeta, con el destino incluido en el hash.

<a id="dt-157"></a>
**DT-157 · B · esfuerzo S · Q2.** `update_all` valida cada cambio contra el estado anterior al lote.

Cada cambio se valida con un mapa de entrantes vacío: dos grupos que se ponen como padre uno del otro en la misma llamada pasan la comprobación de ciclos y un id repetido escribe dos veces. Hoy no es alcanzable desde la interfaz (solo se usa para ordenar favoritos y renombrar una clave); lo sería con una edición masiva futura.

- **Dónde:** `openward-vault/src/lib.rs:560`
- **Arreglo:** Construir primero el mapa `id -> Data` del lote, rechazar ids repetidos y pasarlo a `validate`, como hace `create_and_update`, con una prueba de dos grupos cruzados.

<a id="dt-158"></a>
**DT-158 · B · esfuerzo S · Q3.** «Conservar ambos» parte el nombre por el último punto también en carpetas y en extensiones dobles.

`free_name` separa nombre y extensión por el último punto sin mirar el tipo: backup.tar.gz pasa a `backup.tar (1).gz` y la carpeta v1.2 a `v1 (1).2`.

- **Dónde:** `openward-sftp/src/transfer.rs:1163-1168`
- **Arreglo:** No partir el nombre si es una carpeta y tratar las extensiones compuestas conocidas (.tar.*) como una sola.

<a id="dt-159"></a>
**DT-159 · B · esfuerzo S · Q5.** Cada archivo remoto abierto para editar deja un sondeo de disco síncrono cada segundo en el hilo de la interfaz.

Un `Timer.periodic` de 1 s llama a `existsSync`, `lastModifiedSync` y `lengthSync` por cada copia abierta, sin caducidad ni pausa en segundo plano: cinco archivos abiertos todo el día son 15 llamadas síncronas por segundo, que pueden ser milisegundos en un volumen lento o con antivirus en Windows.

- **Dónde:** `sftp/remote_edit.dart:117`, `sftp/remote_edit.dart:131-137`
- **Arreglo:** Vigilar la carpeta de cada copia con `Directory.watch()` y dejar el sondeo como reserva, asíncrono (`await file.stat()`) y cada 5 s.

<a id="dt-160"></a>
**DT-160 · B · esfuerzo S · Q5.** Trabajo de más en `delete` y `use_identity` del vault.

Al borrar un grupo o una identidad se clona cada ficha del vault antes de mirar si está afectada (10.000 clones para no modificar ninguna), y `use_identity` hace un commit vacío y avisa a los oyentes aunque nada cambie, lo que recarga las listas de la interfaz.

- **Dónde:** `openward-vault/src/lib.rs:614`, `openward-vault/src/lib.rs:631`, `openward-vault/src/lib.rs:858`
- **Arreglo:** Comprobar por referencia si la ficha apunta al id borrado y clonar solo las afectadas, y devolver `Ok(0)` en `use_identity` si `changed` está vacío.

## TM · Terminal: motor, render y entrada

<a id="tm-101"></a>
**TM-101 · A · esfuerzo M · Q1.** Pegar o teclear en un terminal local escribe en el PTY con una llamada bloqueante desde el hilo de la interfaz.

`Terminal::send` hace `write_all` + `flush` sobre el PTY local con el mutex `io` cogido y desde llamadas `#[frb(sync)]` (key, text, paste, pointer, wheel, resize), mientras SSH, Telnet y serie solo encolan con `try_send`. Si el programa en primer plano no lee su entrada (`sleep 600`, `tail -f`, una compilación) y se pega texto, la ventana entera se congela con todas sus pestañas, no se puede cerrar el panel ni actúa el bloqueo automático del vault; el hilo lector escribe sus respuestas por el mismo camino, así que cabe un interbloqueo. Umbral a medir: se estima más de 1 KiB en macOS y cientos de KiB en Linux.

- **Dónde:** `openward-app/src/terminal.rs:685-688`, `openward-pty/src/lib.rs:117-121`, `openward-ffi/src/api/session.rs:1097-1136`
- **Arreglo:** Un hilo escritor por PTY con cola acotada, como `Io::Remote` e `Io::Serial`: `send()`, `resize()` y las respuestas del lector solo encolan, decidiendo qué pasa con la cola llena (avisar en vez de bloquear o descartar en silencio); antes, medir el umbral pegando en una pestaña local con `sleep 600`, y fijarlo con dos pruebas (pegado de 1 MiB que vuelve en milisegundos; programa que pregunta `ESC[6n` mientras se pega).
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-102"></a>
**TM-102 · M · esfuerzo M · Q5.** Una expresión de resaltado del usuario puede congelar la app: sin tope de coste y en el hilo de la UI.

`HighlightRule.valid` solo comprueba que la expresión compila y no casa con la cadena vacía; luego se ejecuta con `allMatches` sobre cada fila repintada dentro de `TerminalRenderer.apply`, sin presupuesto de tiempo. Una regla con cuantificadores anidados como `(\w+\s*)+:` ante una línea de 30 o más letras seguidas cuelga la ventana, y como queda guardada vuelve a colgarla al reabrir: la única salida es editar `settings.json` a mano.

- **Dónde:** `terminal/highlight.dart:95-102`, `terminal/highlight.dart:192-193`, `terminal/renderer.dart:192-195`
- **Arreglo:** Rechazar al guardar y al cargar los cuantificadores anidados evidentes, probar la regla en un isolate desechable contra filas adversas con un límite de unos 200 ms, y en ejecución medir cada regla y desactivarla con aviso si supera un presupuesto por frame.

<a id="tm-103"></a>
**TM-103 · M · esfuerzo S · Q4.** Al reconectar o reiniciar la shell, la nueva hereda los modos del programa que se cortó.

El motor sobrevive a la conexión, pero al abrir una shell nueva sobre él (reconexión SSH o Telnet fuera de tmux, reinicio de la shell local) nadie restablece el terminal; la limpieza solo existe para Mosh sin UDP (`end_program`) y tampoco apaga ratón ni teclado extendido. Si la red cae con un editor a pantalla completa, el prompt nuevo sale en la pantalla alternativa, el ratón escribe secuencias de escape, la rueda manda flechas, historial y sugerencias se apagan y hay que saber escribir `reset`.

- **Dónde:** `terminal/controller.dart:312`, `openward-app/src/lib.rs:1173`, `openward-app/src/terminal.rs:641`
- **Arreglo:** Una función `Terminal::new_shell()` que pase por `Terminal::output` (CAN, `?1049l`, DECSTR y apagado explícito de ratón, foco, pegado entre corchetes, 2026 y teclado extendido), llamada al abrir cada shell nueva sobre un motor ya usado y dentro de `end_program`, con prueba sobre `input_modes()`.

<a id="tm-104"></a>
**TM-104 · M · esfuerzo M · Q4.** En Windows nada detecta que el programa local terminó: la pestaña no se cierra y quedan el hilo lector y el proceso de consola.

En Unix el lector comprueba cada 250 ms si la shell murió; en Windows es el lector crudo de la tubería de ConPTY, que solo se cierra al soltar la pseudoconsola, y esta vive en el `Pty` que el propio hilo lector retiene con un `Arc`. Al escribir `exit` en PowerShell no llegaría `Event::Closed` y la pestaña seguiría «en marcha» sin tarjeta de reinicio; al cerrarla se acumularía un hilo y un proceso de consola por terminal hasta salir de la app. Es una deducción sobre ConPTY y portable-pty, sin ejecutar.

- **Dónde:** `openward-pty/src/lib.rs:104`, `openward-pty/src/lib.rs:165`, `openward-app/src/terminal.rs:380-394`
- **Arreglo:** Confirmarlo primero en Windows con la prueba automática del hallazgo de cobertura de ConPTY; si falla, un vigilante con `try_wait()` cada 250 ms que al morir el hijo suelte la pseudoconsola (`master` como `Option`) para que la lectura termine, y que `kill()` haga lo mismo.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-105"></a>
**TM-105 · M · esfuerzo S · Q4.** Las reglas de resaltado con `.*`, `\S+` o `$` no colorean nunca.

`apply` une la fila poniendo `\u0000` tras cada tramo y descarta cualquier acierto que toque ese separador; en Dart `.` y `\S` casan con `\u0000` y `$` solo casa al final de la cadena, que siempre es un separador. Reglas como «ERROR.*» o «failed$» se guardan, figuran activas en Ajustes y no pintan ninguna línea, sin aviso.

- **Dónde:** `terminal/highlight.dart:184-186`, `terminal/highlight.dart:193-202`, `app/test/highlight_test.dart:58-80`
- **Arreglo:** Casar por racha de tramos contiguos como cadena propia (o recortar el acierto en el separador en vez de descartarlo) y añadir pruebas con `ERROR.*`, `failed$` y un acierto que llega al final de la fila.

<a id="tm-106"></a>
**TM-106 · M · esfuerzo S · Q4.** Teclado numérico con Bloq Num apagado: las teclas de movimiento no llegan.

En Windows y Linux, con Bloq Num apagado las teclas del bloque numérico llegan sin carácter y con su código físico; `isFunctionalKey` solo cuenta su Intro (0x58) y la tecla se deja al método de entrada, que no entrega nada. Inicio, Fin, flechas, RePág, AvPág, Insert y Supr del bloque numérico no hacen nada en el shell ni en un editor; la auditoría anterior lo anotó como diferencia sin tarea.

- **Dónde:** `terminal/terminal_pane.dart:517-525`, `terminal/keys.dart:101-119`, `docs/plan/auditoria-0.3.md:288`
- **Arreglo:** En `_onKey`, enviar al codificador la tecla del bloque numérico que llega sin carácter como la tecla de movimiento que indica su `logicalKey`, con un caso nuevo en `keys_test.dart`.
- **Notas:** relacionado con TM-23 de las auditorías anteriores.

<a id="tm-107"></a>
**TM-107 · M · esfuerzo S · Q4.** El historial no se puede desplazar con el teclado.

`_onKey` no tiene rama para desplazar el historial: Mayús+RePág/AvPág van al programa como teclas de función, y los nodos de semántica tampoco ofrecen acciones de desplazamiento. Tras un `make` largo, quien trabaja solo con teclado o con lector de pantalla no puede subir al primer error: la pulsación escribe una secuencia de escape en el shell.

- **Dónde:** `terminal/terminal_pane.dart:449-525`, `terminal/terminal_pane.dart:1196-1209`, `terminal/renderer.dart:634-660`
- **Arreglo:** Fuera de la pantalla alternativa, Mayús+RePág/AvPág desplazan una página y Mayús+Inicio/Fin van a los extremos con `scrollHistory` (cualquier tecla que escriba vuelve al final); añadirlos a la hoja de atajos y exponer `scrollUp`/`scrollDown` en la semántica.

<a id="tm-108"></a>
**TM-108 · M · esfuerzo S · Q4.** La rejilla no se ajusta a píxeles de dispositivo: el texto se remuestrea según dónde caiga el panel.

Las celdas se ajustan a píxeles enteros, pero el origen de la rejilla no: depende de bordes, cabeceras y del reparto `total * split.ratio`, sin redondear, y `drawRawAtlas` con filtro bilineal reparte cada glifo entre píxeles vecinos. Con dos paneles lado a lado o en broadcast a escala 1,25 o 1,5, el mismo prompt se ve más blando en un panel que en otro y cambia al mover el divisor.

- **Dónde:** `tabs/session_view.dart:186-187`, `terminal/renderer.dart:252-256`, captura `Linux/17-broadcast.png`
- **Arreglo:** Un `RenderObject` fino alrededor de `TerminalGrid` que desplace al hijo el resto fraccionario hasta el píxel de dispositivo, redondear `first` del reparto a múltiplos de `1/dpr`, y una prueba golden que compare origen fraccionario y entero.

<a id="tm-109"></a>
**TM-109 · M · esfuerzo S · Q5.** El renderer de Dart trocea en grafemas cada tramo dos veces por frame y crea una cadena por celda en cada pasada.

`apply()` llama a `_atlasGlyphs(s)` para reservar glifos y `_record()` la repite para pintarlos; cada llamada devuelve una `List<String>` con una cadena por celda que además es la clave del atlas, y se suman `_hasColorGlyph` y `_lineText`: cuatro pasadas sobre el mismo texto. Con `cat` de un registro o htop en 200x60 (unas 12.000 celdas) son unas 24.000 cadenas y búsquedas por frame; estimación sin medir de 1-3 ms de los 8,3 ms de un frame a 120 Hz, más presión de GC.

- **Dónde:** `terminal/renderer.dart:178-190`, `terminal/renderer.dart:310-341`, `terminal/renderer.dart:525-535`
- **Arreglo:** Calcular los glifos una vez por span en `apply()` y pasarlos a `_record`, con una vía rápida para spans ASCII (code unit más estilo como clave entera del atlas); medir antes y después con los microsegundos que ya devuelve `apply()`, objetivo < 1 ms por frame completo de 200x60.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-110"></a>
**TM-110 · M · esfuerzo M · Q5.** El mutex `state` del terminal no es justo: el análisis de la salida y la compresión del historial pueden dejar esperando a la interfaz.

`Terminal::output` retiene `state` durante todo `engine.feed` de un bloque de hasta 64 KiB, y `compress_history` lo suelta y lo vuelve a coger en un bucle cerrado; `poll`, `key`, `pointer`, `wheel`, `select_*` y `resize` son `frb(sync)` y piden ese mismo `std::sync::Mutex` desde el hilo de la UI, que puede perder la carrera varias veces seguidas. Se notaría al pulsar Ctrl-C o desplazar durante un `cat` grande, o al teclear justo cuando salta la compresión de un historial largo; estimación sin medir de 0,3-2 ms por espera y frames perdidos si hay inanición.

- **Dónde:** `openward-app/src/terminal.rs:286-299`, `openward-app/src/terminal.rs:731`, `openward-ffi/src/api/session.rs:919-921`
- **Arreglo:** Medir primero (histograma de `session.poll()` durante un `cat` de 1 GiB, umbral p99 < 2 ms, y duración de comprimir 100.000 líneas); si se supera, alimentar el motor en trozos de 8-16 KiB soltando el candado y usar una marca atómica «la UI espera» que haga ceder al lector y a la compresión (`thread::yield_now`).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TM-10 de las auditorías anteriores.

<a id="tm-111"></a>
**TM-111 · M · esfuerzo S · Q5.** Con la accesibilidad activa, cada frame con texto nuevo rehace la semántica de todas las filas.

`textVersion` sube en cuanto cambia el texto de una fila, `_tellScreen` incrementa `screen` y se crea un `_TerminalPainter` cuyo `shouldRebuildSemantics` devuelve true; mientras hay salida esto ocurre en todos los frames. Con VoiceOver u otra utilidad que active la accesibilidad, una compilación o un `tail -f` reconstruyen un nodo por fila hasta 60-120 veces por segundo (60 filas x 60 fps), con saltos en el terminal y el lector saturado; impacto sin medir.

- **Dónde:** `terminal/renderer.dart:91-100`, `terminal/renderer.dart:199-203`, `terminal/renderer.dart:597-606`
- **Arreglo:** Agrupar los `screen.value++` por cambio de texto con un temporizador de 150-250 ms (cursor y foco siguen inmediatos) y calcular `_lineText` de forma perezosa en `rowText()`; medir con VoiceOver y `yes` 10 s, objetivo < 4 ms de UI por frame.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-112"></a>
**TM-112 · M · esfuerzo M · Q6.** La salida nueva no se anuncia al lector de pantalla.

La semántica expone un nodo por fila y la fila del cursor como campo de texto, pero nada marca la salida nueva como región viva ni la anuncia. Con VoiceOver, tras `ls` e Intro se oye lo tecleado y como mucho el prompt siguiente; el listado solo se lee navegando hacia arriba fila por fila.

- **Dónde:** `terminal/renderer.dart:634-660`, `terminal/renderer.dart:86-100`
- **Arreglo:** Anunciar las filas nuevas por encima del cursor cuando la salida se calma (agrupadas, con tope de líneas, nunca en pantalla alternativa ni mientras se teclea) con un ajuste para apagarlo, validándolo en la prueba en dispositivo real que movil.md ya tiene pendiente.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TM-8 de las auditorías anteriores.

<a id="tm-113"></a>
**TM-113 · M · esfuerzo M · Q4.** El desplazamiento con el dedo y con el trackpad no tiene inercia.

`_touchMove` desplaza exactamente el delta, `_touchUp` no mira la velocidad y del trackpad solo se escucha `onPointerPanZoomUpdate`, sin fin de gesto ni simulación. En el teléfono, subir por 40.000 líneas de historial son decenas de gestos de una pantalla; en un Mac el gesto de dos dedos se corta en seco al soltar (a comprobar que el motor de Flutter no entrega la inercia del sistema).

- **Dónde:** `terminal/terminal_pane.dart:993-1027`, `terminal/terminal_pane.dart:1191-1194`, `terminal/terminal_pane.dart:1246-1253`
- **Arreglo:** Un `VelocityTracker` para el dedo y la velocidad de `PointerPanZoomEndEvent` para el trackpad, con una `ClampingScrollSimulation` movida por el Ticker existente que se corte con el siguiente toque, tecla o salida nueva, y sin aplicarla cuando la rueda va al programa.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-114"></a>
**TM-114 · B · esfuerzo S · Q4.** Una salida sincronizada (modo 2026) que no se cierra deja la pantalla vieja hasta el siguiente evento.

Durante la retención (hasta 1 s, `HOLD_MAX`) `encode_damage` no actualiza el estado de pintado, pero `poll()` ya puso `dirty = false` y nadie despierta a la interfaz cuando caduca; además `selected_rows()`, `screen_cells()` y `cursor_cell()` rompen la retención al llamar a `update_render_state()`. Con `printf '\033[?2026h'; echo hola` o un programa que muere a mitad de frame, el texto y el prompt no aparecen hasta pulsar una tecla, y con una selección activa vuelve el parpadeo que TM-9 quitó.

- **Dónde:** `openward-ghostty/src/engine.rs:1208`, `openward-app/src/terminal.rs:701`, `openward-ghostty/src/engine/select.rs:395`
- **Arreglo:** Exponer `holding()` en el motor y dejar `dirty = true` en `poll()` mientras haya retención (o devolver los milisegundos restantes para que Dart programe un `_wake`), y no actualizar el estado de pintado en las lecturas durante la retención; prueba que espera 1,1 s sin más salida.
- **Notas:** relacionado con TM-9 de las auditorías anteriores.

<a id="tm-115"></a>
**TM-115 · B · esfuerzo S · Q5.** Para saber si hay selección se formatea y se copia toda la selección, dos veces y en el hilo de la interfaz.

El menú contextual y el toque táctil llaman a `selectionText()` solo para saber si hay algo seleccionado; `selection_text()` recorre la selección dos veces, la copia a un `String` y la cruza por la FFI en síncrono, aunque el motor ya tiene `has_selection()` de coste constante. Con 100.000 líneas de historial, ⌘A y clic derecho formatean varios MB antes de abrir el menú y otra vez al copiar; la pausa está sin medir.

- **Dónde:** `terminal/terminal_pane.dart:553`, `openward-ghostty/src/engine/select.rs:367`, `openward-ffi/src/api/session.rs:1069`
- **Arreglo:** Exponer `has_selection()` como llamada síncrona para el menú y el toque, formatear una sola vez con `ghostty_formatter_format_alloc` y hacer asíncrona la copia; medir antes con 10.000 y 100.000 líneas seleccionadas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="tm-116"></a>
**TM-116 · B · esfuerzo S · Q4.** El camino de Paragraph no coloca por celda: un símbolo de una fuente de reserva desplaza el resto del tramo.

Si un tramo contiene un carácter de U+2600-27BF (✓ ✗ ⚠ ➜ ❯), se dibuja entero como un único `Paragraph` y el espaciado solo corrige el avance de la fuente principal. Con `echo '⚠ aviso: disco al 91 %'` y una fuente sin ⚠, el texto posterior queda corrido unos píxeles y la selección y el cursor no caen sobre las letras.

- **Dónde:** `terminal/renderer.dart:247-250`, `terminal/renderer.dart:288-303`, `terminal/metrics.dart:89-113`
- **Arreglo:** Partir el tramo: lo normal por el atlas y cada grupo raro como `Paragraph` propio en su celda (la segunda mitad del arreglo de TM-17).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TM-17 de las auditorías anteriores.

<a id="tm-117"></a>
**TM-117 · B · esfuerzo S · Q4.** Algunos emoji pasan al atlas y salen teñidos con el color del texto.

`_hasColorGlyph` solo aparta U+2600-27BF, U+1F000 en adelante, U+FE0F y U+200D; los emoji en color que quedan fuera (U+231A-231B, U+23E9-23EC, U+23F0, U+23F3, U+25FD-25FE, U+2B1B-2B1C, U+2B50, U+2B55) se rasterizan en el atlas y se multiplican por el color del texto (`BlendMode.modulate`). `printf '⭐ ⏳ ⌛ ⬛ ⭕\n'` sale casi negro en un tema claro y apagado o teñido en uno oscuro.

- **Dónde:** `terminal/renderer.dart:353-363`, `terminal/renderer.dart:275-283`, `terminal/glyph_atlas.dart:94-106`
- **Arreglo:** Ampliar la tabla a los rangos con Emoji_Presentation (una docena) y añadir el caso a `renderer_test.dart` (`paragraphFallbacks` sube con ⭐).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TM-17 de las auditorías anteriores.

<a id="tm-118"></a>
**TM-118 · B · esfuerzo S · Q4.** Subrayado doble, ondulado, punteado y discontinuo se pintan todos como uno simple.

El frame distingue cinco clases de subrayado, pero el renderer las reduce a `Attr.anyUnderline` y dibuja siempre un rectángulo de 1 px lógico (1,5 píxeles a escala 1,5, es decir, borroso). En Neovim los diagnósticos y la ortografía, que usan ondulado y estilos distintos para aviso y error, se ven todos como subrayado normal.

- **Dónde:** `terminal/renderer.dart:261-266`, `terminal/renderer.dart:288-291`, `terminal/frame.dart:20-34`
- **Arreglo:** Dibujar cada clase (dos líneas, onda, puntos, rayas) con grosor de un píxel de dispositivo entero en el camino del atlas y en el de `Paragraph` (`TextDecorationStyle`); el color propio del subrayado puede esperar.

<a id="tm-119"></a>
**TM-119 · B · esfuerzo S · Q4.** ⌘/Ctrl+clic sobre un enlace no hace nada si el ratón no se ha movido con la tecla pulsada.

El enlace bajo el puntero solo se calcula en `_updateLink`, que se llama al mover el ratón. Si el puntero ya está sobre la URL y se pulsa ⌘ o Ctrl sin moverlo, el clic inicia una selección en vez de abrir; al revés, al soltar la tecla sin mover el ratón el subrayado y el destino se quedan en pantalla.

- **Dónde:** `terminal/terminal_pane.dart:1072-1080`, `terminal/terminal_pane.dart:1088-1092`, `terminal/terminal_pane.dart:1135`
- **Arreglo:** Guardar la última posición del puntero y registrar un manejador en `HardwareKeyboard` que llame a `_updateLink` al cambiar el modificador, quitándolo en `dispose`.
- **Notas:** relacionado con TM-7 de las auditorías anteriores.

<a id="tm-120"></a>
**TM-120 · B · esfuerzo S · Q4.** El núcleo marca `file://` como enlace, pero la interfaz nunca lo abre.

La lista de esquemas del motor incluye `file://`, pero la interfaz solo abre `http`, `https`, `mailto` y `ftp`, como dice el modelo de amenazas. Una ruta `file:///…/index.html` se subraya y enseña su destino con ⌘/Ctrl, y al pulsarla solo sale el aviso de que no se abre; en una sesión remota la ruta ni siquiera es de este equipo.

- **Dónde:** `openward-ghostty/src/engine/find.rs:374`, `terminal/links.dart:16`
- **Arreglo:** Decidir una de dos: quitar `file://` de `SCHEMES` (una línea y una prueba), o abrirlo solo en terminales locales (`isLocal`) con la misma confirmación de destino y no subrayarlo en sesiones remotas.

<a id="tm-121"></a>
**TM-121 · B · esfuerzo S · Q4.** El texto en composición (IME, teclas muertas) crece con el tamaño de texto de la app y no con la rejilla.

`_ComposingText` usa un `Text` normal con `fontSize: m.fontSize`, que hereda el `textScaler` global (hasta 2), mientras la rejilla no lo aplica. Con el texto de la interfaz al 150 %, al escribir «á» con tecla muerta o con un IME la preedición sale un 50 % más grande que las celdas, recortada y tapando celdas vecinas.

- **Dónde:** `terminal/terminal_pane.dart:1308-1321`, `app.dart:56-58`
- **Arreglo:** `textScaler: TextScaler.noScaling` en ese `Text` y el mismo `letterSpacing` de las métricas para que cada carácter ocupe su celda.

<a id="tm-122"></a>
**TM-122 · B · esfuerzo S · Q4.** El zoom tiene pulsaciones muertas con fuentes grandes o pequeñas.

El zoom se acota a [-6, 24] y el tamaño efectivo, aparte, a [6, 48], así que con una fuente base lejos de la de fábrica el zoom guardado sigue creciendo cuando la fuente ya no cambia. Con fuente a 36 pt, tras ⌘+ doce veces (tope real en 48) hacen falta varias pulsaciones de ⌘- sin efecto antes de que el texto encoja; igual con el pellizco en el teléfono.

- **Dónde:** `terminal/controller.dart:461-464`, `terminal/terminal_pane.dart:199`, `core/settings.dart:457`
- **Arreglo:** Acotar el zoom al rango efectivo pasando la fuente base a `zoomBy`: `zoom = (base + zoom + step).clamp(6, 48) - base`.

<a id="tm-123"></a>
**TM-123 · B · esfuerzo S · Q4.** Esquemas importados: nombres no latinos comparten identificador y se pisan; «Importado» sin traducir.

El identificador sale del nombre del archivo dejando solo a-z y 0-9, así que un nombre en cirílico, chino o japonés queda en `custom:-` y un esquema con el mismo identificador sustituye al anterior sin avisar. Importar «Тёмная.itermcolors» y luego «明亮.itermcolors» reemplaza el primero y cambia los colores de los hosts que lo usaban; además el nombre de reserva es el literal `'Importado'`, fuera de las traducciones.

- **Dónde:** `terminal/scheme_import.dart:19-21`, `settings/appearance_page.dart:705-711`
- **Arreglo:** Conservar letras y dígitos Unicode en el identificador o añadir un hash corto del nombre cuando quede vacío o colisione con otro nombre, y pasar el nombre de reserva a l10n.

<a id="tm-124"></a>
**TM-124 · B · esfuerzo S · Q5.** El temporizador de parpadeo corre siempre en cada panel, y cuando parpadea repinta la rejilla entera.

`initState` crea un `Timer.periodic` de 530 ms que nunca se para, aunque el cursor no parpadee, el panel no tenga foco o la app esté en segundo plano; cuando parpadea, `setCursorOn` hace que `paint()` reproduzca el Picture de todas las filas para cambiar un rectángulo. Con cuatro paneles a la vista y la app sin usar son unos 8 despertares por segundo del isolate, y un repintado completo de la rejilla cada 530 ms en el panel enfocado.

- **Dónde:** `terminal/terminal_pane.dart:135-140`, `terminal/renderer.dart:133-137`, `terminal/renderer.dart:365-376`
- **Arreglo:** Arrancar y parar el temporizador según `_c.cursorBlinks && focusNode.hasFocus && !_stillMotion` y el ciclo de vida de la app, y pintar cursor y sugerencia en un `foregroundPainter` con su propio Listenable y `RepaintBoundary`.

<a id="tm-125"></a>
**TM-125 · B · esfuerzo S · Q5.** La vista previa del pegado maqueta todo el texto en un solo párrafo.

`PastePreview` es un único `Text.rich` con el texto completo dentro de un `SingleChildScrollView`, maquetado entero en el hilo de la UI aunque solo se vean 360 px, y `hasHidden(text)` recorre el texto tres veces por construcción del diálogo más una cuarta de `visibleText`. Al pegar una configuración de 10.000 líneas en la consola de un equipo de red (sin pegado entre corchetes, siempre pregunta) la ventana se pararía antes de mostrar el diálogo; duración sin medir.

- **Dónde:** `terminal/paste.dart:29`, `terminal/paste.dart:40-43`, `terminal/paste.dart:153-163`
- **Arreglo:** Mantener el texto completo pero virtualizado con `ListView.builder` por líneas o bloques con el mismo marcado, y calcular `hasHidden` una sola vez.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TE-1 de las auditorías anteriores.

<a id="tm-126"></a>
**TM-126 · B · esfuerzo S · Q5.** Un color de cursor o de fondo puesto por el programa rehace renderer, atlas y métricas.

Cada OSC 10/11/12 crea un `TermPalette` nuevo y `renderer()` compara la paleta por identidad: se destruye el renderer con su atlas, se vuelven a medir las celdas, se envía `setCellPixels` y se pide un frame completo. Un editor que cambia el color del cursor según el modo (OSC 12) vuelve a rasterizar todos los glifos en cada cambio; la medición previa daba hasta 51 ms en el primer frame de un atlas.

- **Dónde:** `terminal/controller.dart:175-195`, `terminal/controller.dart:380-405`
- **Arreglo:** Un `palette` asignable en `TerminalRenderer` que vacíe las filas grabadas y `_contrasted` y pida `redraw()`, conservando atlas y métricas (el atlas es blanco y no depende de la paleta).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con TM-13 de las auditorías anteriores.

<a id="tm-127"></a>
**TM-127 · B · esfuerzo S · Q5.** Cada frame cruza la FFI con tres copias del búfer y el título entero, haya cambiado o no.

`poll()` copia el búfer del codificador (`enc.bytes().to_vec()`), frb lo serializa otra vez y Dart lo copia a un `Uint8List`; en cada frame se pide además el título a libghostty y se crea un String que viaja solo para compararlo, y `selected_rows` recorre todas las filas si hay selección. Con salida continua en un terminal grande son 30-60 KiB copiados tres veces más 3-5 asignaciones por frame: decenas de microsegundos estimados, margen barato que no se nota por sí solo.

- **Dónde:** `openward-app/src/terminal.rs:709-726`, `openward-ffi/src/api/session.rs:920-963`, `terminal/controller.dart:497-505`
- **Arreglo:** Entregar el Vec del codificador con `std::mem::take` (`FrameEncoder::take_bytes`) reservando con la capacidad del frame anterior, y enviar el título como `Option<String>` solo cuando cambie; medir con las `FrameStats` existentes.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

## RG · Registros de sesión e historial

<a id="rg-101"></a>
**RG-101 · M · esfuerzo S · Q4.** Borrar desde el visor un registro que sigue grabando no borra nada y la app lo da por borrado.

`Logs::delete` devuelve `Ok(false)` para una sesión en curso, pero el visor solo mira si hubo excepción: tras confirmar cierra la pestaña y refresca como si se hubiera borrado. Quien borra porque ha salido un secreto por pantalla se queda con el secreto en disco y la sesión grabándose; tampoco hay acción para detener y descartar la grabación actual.

- **Dónde:** `logs/log_viewer.dart:716`, `logs/log_viewer.dart:745`, `openward-app/src/logs/mod.rs:625`
- **Arreglo:** Usar el bool devuelto: si es false con `entry.end == LogEnd.open`, no cerrar la pestaña y ofrecer «Detener y borrar» (operación nueva del núcleo que termina el recorder y borra sus archivos) o, como mínimo, desactivar «Borrar» con su motivo mientras graba; prueba de widget del camino en vivo.

<a id="rg-102"></a>
**RG-102 · M · esfuerzo S · Q4.** Con datos cifrados, una grabación cuyo escritor falló a mitad queda ilegible entera.

Si el escritor falla (disco lleno, E/S), `write_loop` sale sin la trama final y `Session::finish` marca la entrada `Closed` o `Lost` sin mirar `recorder.failed()`; el lector solo tolera un final cortado en entradas `Open` o `AppQuit`, así que rechaza el archivo entero y no se puede reproducir, buscar ni exportar lo grabado antes del fallo. Además `StreamWriter::frame` escribe longitud y cifrado en dos llamadas y no queda marcado como roto, por lo que puede añadir tramas detrás de una a medias. Sin cifrado el mismo archivo se lee hasta donde llegó.

- **Dónde:** `openward-app/src/logs/recorder.rs:294-322`, `openward-app/src/logs/mod.rs:1132-1147`, `openward-app/src/protected.rs:427-442`
- **Arreglo:** Guardar en la entrada (dentro del `.json` autenticado) que la grabación quedó cortada cuando `recorder.failed()` no es None y leerla con `partial = true` mostrando «registro incompleto»; marcar `StreamWriter` como roto tras un `write_all` fallido y escribir cada trama en una sola llamada; prueba con un escritor que falla en la trama N y cierre normal.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-103"></a>
**RG-103 · M · esfuerzo M · Q4.** El chip no avisa cuando la grabación se detiene sola: fallo de disco, tope de 1 GiB o salida omitida.

La interfaz solo relee `logState()` con eventos de la sesión y al pausar; un fallo del escritor a mitad no despierta a nadie y, cuando se ve, es un punto rojo de 7 px con el texto «Registro» intacto. El tope por sesión (`full`) y la salida omitida (`omitted`) no están en `LogState`, así que un `tail -f` que pasa de 1 GiB deja el chip en verde sin grabar nada; y si la grabación no puede empezar, `LogSink` cae en silencio a una entrada sin grabación. Contradice docs/plan/registros.md:47 y :254.

- **Dónde:** `terminal/controller.dart:410`, `logs/log_chip.dart:65`, `openward-app/src/logs/recorder.rs:144`
- **Arreglo:** Añadir `full` y `omitted` a `LogState`, despertar a la interfaz desde el escritor al fallar o llenarse, y pintar el chip en estado de aviso con texto propio («Registro detenido») y anuncio para lectores de pantalla, incluido el caso en que la grabación no pudo empezar; pruebas con escritor que falla y con el tope superado.
- **Notas:** relacionado con RG-9 de las auditorías anteriores.

<a id="rg-104"></a>
**RG-104 · M · esfuerzo S · Q2.** Tras desbloquear, Registros aparece vacío o desfasado hasta que otra sesión lo refresca.

`logsProvider` lee `app.logs()` una vez y luego solo con `watchLogs`; con datos cifrados `logs()` devuelve lista vacía mientras la app está bloqueada, y ni `lock_private` ni `unlock_private` llaman a `changed()`. Al abrir con bloqueo, la barra lateral crea el provider bajo `Offstage` y recibe `[]`: tras desbloquear, Registros, el contador y los últimos registros de Inicio siguen vacíos hasta que empieza o acaba alguna sesión.

- **Dónde:** `openward-app/src/logs/mod.rs:311`, `logs/logs.dart:23`, `security/boundary.dart:129`
- **Arreglo:** Llamar a `self.changed()` al final de `lock_private` y `unlock_private`, refrescar `logsProvider` e invalidar `logsConfigProvider` en boundary.dart en cada cambio de visibilidad, y hacer que `logsUsage`/`logsConfig` devuelvan vacío bloqueados; prueba abriendo bloqueado con un registro en disco.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-105"></a>
**RG-105 · M · esfuerzo L · Q4.** Las sesiones persistentes (tmux) no dejan texto buscable, marcas de comando, historial ni sugerencias, y nada lo avisa.

`tmux new-session -A` deja el terminal exterior en pantalla alterna toda la sesión; `TextFilter` descarta lo que llega así y `LineTracker.enterCommand(altScreen: true)` devuelve null, de modo que el `.txt.gz` queda vacío (búsqueda, vista previa y exportación de texto sin nada), hay 0 comandos y no funcionan historial ni sugerencias. No se pierde nada (la grabación y la reproducción siguen intactas) y es una opción por host, pero docs/plan/registros.md:53 solo nombra vim y htop y la interfaz no lo señala. Falta la comprobación en vivo y la de Mosh (core/crates/openward-app/src/lib.rs:1308-1317 no pone `MOSH_NO_TERM_INIT`).

- **Dónde:** `openward-app/src/lib.rs:1142-1146`, `openward-app/src/logs/text.rs:193-210`, `history/line_tracker.dart:174-175`
- **Arreglo:** En dos pasos: ahora (S), avisar en registros.md, en la ayuda del ajuste y en la fila y el visor de un registro con marca tmux de que no hay texto para buscar ni historial ni sugerencias; después (L), sacar el texto del motor en sesiones tmux y dejar que `LineTracker` siga la línea usando `#{alternate_on}` para distinguir programas a pantalla completa, con prueba de integración.
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-106"></a>
**RG-106 · M · esfuerzo M · Q4.** Pausar y reanudar no resincroniza el estado del terminal: texto buscable perdido y reproducción descolocada.

En pausa (y con salida omitida por cola llena) se descartan también las secuencias que cambian el estado del terminal. Si se pausa dentro de vim, se sale y se reanuda, `?1049l` no se graba: `TextFilter.alt` queda en true y el resto de la sesión no tiene texto buscable, y el visor lo reproduce dentro de la pantalla alterna; al revés, los redibujos acaban como basura en el texto.

- **Dónde:** `openward-app/src/logs/recorder.rs:140`, `openward-app/src/logs/recorder.rs:198`, `openward-app/src/logs/text.rs:193`
- **Arreglo:** Al reanudar y tras una marca `omitted`, inyectar en la grabación un resincronizado sintético tomado del motor (pantalla alterna real, atributos, redibujo de lo visible), reiniciar `Utf8Stream` y pasar a `TextFilter` el `alt` real; prueba con una pausa que cruza `?1049l` y `?1049h`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con RG-2 de las auditorías anteriores.

<a id="rg-107"></a>
**RG-107 · M · esfuerzo S · Q4.** En envío a varios paneles, solo la grabación del panel con foco recibe las marcas de comando.

En broadcast, `_track` se llama con `record` verdadero solo para el panel enfocado; la bandera existe para no duplicar el historial, pero el mismo `return` corta también `logCommand`, que es por sesión. Tras lanzar una orden a cinco servidores, los registros de los otros cuatro muestran 0 comandos y no permiten saltar a la orden.

- **Dónde:** `terminal/terminal_pane.dart:396`, `terminal/terminal_pane.dart:428`
- **Arreglo:** Llamar a `target.session.logCommand` para todos los destinos y dejar solo `history.add` bajo `record`; prueba de widget con dos paneles en broadcast.

<a id="rg-108"></a>
**RG-108 · M · esfuerzo S · Q4.** Cambiar «Borrar los registros pasados» o «Espacio máximo» borra al instante, sin decir cuánto ni pedir confirmación.

Elegir un valor en cualquiera de los dos desplegables llama a `set_config`, que poda en el acto sin avisar de cuántos registros caen ni permitir deshacerlo; «Borrar todos», en la misma sección, sí confirma. Elegir «A los 7 días» por probar o por error de puntería borra todo lo no guardado de más de 7 días, y volver a «30 días» no recupera nada.

- **Dónde:** `settings/settings_page.dart:770`, `settings/settings_page.dart:787`, `openward-app/src/logs/mod.rs:472`
- **Arreglo:** Antes de aplicar un límite más estricto, calcular en seco cuántos registros y cuánto espacio caerían y confirmar con esa cifra (`confirmDestructive`); si no cae ninguno, aplicar sin preguntar.
- **Notas:** relacionado con DS-11 de las auditorías anteriores.

<a id="rg-109"></a>
**RG-109 · M · esfuerzo S · Q4.** En el visor, Espacio y las flechas arriba/abajo siguen atados a la reproducción mientras se escribe en la barra de búsqueda.

El `CallbackShortcuts` del visor envuelve también la `FindBar`, así que con el foco en su campo Espacio arranca o para la reproducción en vez de escribirse y las flechas saltan de comando. Buscar «permission denied» con ⌘F deja «permissiondenied» sin resultados. Deducido del modelo de foco, sin ejecutarlo.

- **Dónde:** `logs/log_viewer.dart:339`, `logs/log_viewer.dart:389`, `tabs/find_bar.dart:75`
- **Arreglo:** Mover el `CallbackShortcuts` al `Focus` del terminal de reproducción o envolver la `FindBar` en un `Shortcuts` que mapee Espacio y las flechas a `DoNothingAndStopPropagationTextIntent`; añadir a la prueba de ventana una búsqueda con espacio (si no falla antes del arreglo, el hallazgo cae).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-110"></a>
**RG-110 · M · esfuerzo S · Q4.** Las entradas sin grabación no se pueden borrar una a una y la lista no tiene acciones por fila.

Cada sesión deja una entrada (host, dirección, usuario, horas) aunque el registro esté apagado, y el único borrado individual vive en el menú del visor, que una entrada sin grabación no puede abrir. Para quitar el rastro de una conexión concreta solo queda «Borrar todos» o esperar a la caducidad, que con «Siempre» no llega; las filas tampoco tienen menú para guardar, exportar o borrar sin abrir.

- **Dónde:** `logs/logs_page.dart:107`, `logs/logs_page.dart:412`, `logs/log_viewer.dart:745`
- **Arreglo:** Menú contextual y botón de más acciones en cada fila (Abrir, Guardar con nota, Exportar, Borrar con confirmación), también para entradas sin grabación, y Supr sobre la fila seleccionada; valorar no crear entrada para sesiones sin grabación cuando las recientes están apagadas.
- **Notas:** relacionado con RG-5 de las auditorías anteriores.

<a id="rg-111"></a>
**RG-111 · M · esfuerzo L · Q5.** Abrir, exportar y copiar cargan la grabación entera en memoria (hasta 1 GiB de salida por registro).

`export_cast` descomprime todo a un `Vec`, `read` construye la `Recording` completa que el `Player` conserva mientras la pestaña está abierta, `command_text` la relee entera para un solo comando y «Copiar el texto» cruza todo el texto por FFI al portapapeles. Abrir un registro lo reproduce además hasta el final sin indicador de progreso: con cientos de MB no pasa nada visible durante segundos y la memoria sube en el tamaño de la grabación; en móvil el sistema puede matar la app.

- **Dónde:** `openward-app/src/logs/mod.rs:829`, `openward-app/src/logs/mod.rs:781`, `logs/log_viewer.dart:665`
- **Arreglo:** Por fases: primero exportar `.cast` en streaming con `io::copy` y poner límite con aviso a «Copiar el texto»; después, indicador de progreso al abrir y `Player` sobre eventos indexados o leídos por tramos, con `command_text` leyendo solo su tramo.
- **Notas:** relacionado con RG-4 de las auditorías anteriores.

<a id="rg-112"></a>
**RG-112 · M · esfuerzo M · Q5.** Cada desbloqueo recorre todos los registros (clave y metadatos dos veces), y la primera vez los recifra enteros sin progreso.

`unlock_private` corre dentro de `finish_auth`, con el mutex del vault tomado: por cada grabación lee y abre su `.key` y autentica su `.json` dos veces y abre `.cast.gz` y `.txt.gz` para mirar la cabecera, y termina con `prune()`; se paga en cada desbloqueo (autobloqueo por defecto a 15 minutos). La primera vez tras activar el cifrado, `seal_file` recifra y relee cada grabación con dos sincronizaciones por archivo dentro de `completeVaultSetup`, mientras la pantalla solo dice «Autenticando...»: con 1,5 GiB pueden ser decenas de segundos. Cifras por medir con 1.000 y 5.000 grabaciones y con 2 GiB en las tres plataformas.

- **Dónde:** `openward-app/src/logs/mod.rs:329-420`, `openward-app/src/protected.rs:511-555`, `openward-app/src/security.rs:345-355`
- **Arreglo:** Barato: pasar del primer bucle al segundo la clave y el JSON ya abiertos y dar un texto propio a la migración inicial; de fondo: desbloquear primero y migrar e indexar en segundo plano con progreso, con un índice sellado único (OWLD) validado una vez por desbloqueo; prueba de carga con 2.000 grabaciones.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-113"></a>
**RG-113 · M · esfuerzo M · Q5.** Cerrar una sesión termina el registro (join del escritor, fsync y poda) en el hilo de la interfaz; empezar y acabar registros bloquea los workers de red.

`TerminalSession::close` es `#[frb(sync)]` y llega a `end_log` -> `Session::finish`, que espera con `join` al hilo escritor (hasta 32 MiB en cola, `MAX_QUEUED`), reescribe la entrada con `sync_all` y pasa `prune()`; la entrada existe para toda conexión, se grabe o no, así que cerrar un espacio con ocho paneles son ocho fsync seguidos en el hilo de Flutter. Además `LogSink::follow` hace `logs.begin()` y `session.finish()` con fsync dentro de las tareas async de sesión, en un runtime de 2 workers. Falta medir el cierre con la cola llena.

- **Dónde:** `openward-ffi/src/api/session.rs:1269-1273`, `openward-app/src/logs/mod.rs:1132-1148`, `openward-app/src/logs/sink.rs:75-78`
- **Arreglo:** Cortar la conexión en la llamada síncrona y entregar el final del registro a un hilo propio o `spawn_blocking`, haciendo que solo la salida de la app espere a los cierres pendientes (como `finishTerminalClosures`); en `LogSink`, `begin` y `finish` con `spawn_blocking`; medir antes y después.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-4, CX-12 de las auditorías anteriores.

<a id="rg-114"></a>
**RG-114 · M · esfuerzo M · Q5.** Visor: los saltos no se agrupan, bloquean el hilo de la interfaz y dejan el botón de reproducción en un estado falso.

Arrastrar la pista lanza un `seek` por cada evento del puntero, y cada salto atrás reinicia el terminal y reproduce desde el principio con el cerrojo tomado, mientras el tick de 100 ms llama a `position()` y `playing()` síncronos que esperan ese cerrojo. En un registro de una hora la ventana va a tirones y, al soltar, el terminal avanza con el reloj congelado y el icono de «Reproducir», porque el tick se canceló al ver la pausa del salto.

- **Dónde:** `logs/log_viewer.dart:1016`, `logs/log_viewer.dart:102`, `openward-app/src/logs/player.rs:92`
- **Arreglo:** Un solo salto en vuelo con «gana el último», parar el tick durante el salto y rearmarlo al reanudar, leer la posición de un atómico y añadir puntos de control del motor cada N segundos; prueba unitaria de `LogViewer` con un reproductor falso.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-115"></a>
**RG-115 · M · esfuerzo M · Q5.** Una búsqueda sustituida sigue recorriendo todos los registros, y cada archivo cifrado se descifra dos veces.

La búsqueda solo se entera de que nadie escucha al intentar entregar una coincidencia, así que cada pausa de 250 ms al teclear deja otra búsqueda completa solapada en el grupo de hilos de FFI; con cifrado cada archivo se recorre dos veces (autenticación y lectura). Con 2 GB de registros, teclear despacio deja varias búsquedas viejas descifrando todo el almacén y las demás llamadas asíncronas (abrir un registro, SFTP) esperan hilo. Por medir.

- **Dónde:** `openward-app/src/logs/mod.rs:806`, `openward-ffi/src/api/logs.rs:349`, `openward-app/src/protected.rs:497`
- **Arreglo:** Testigo de cancelación por búsqueda (contador de época en `Logs`) comprobado por archivo y cada N líneas, que una búsqueda nueva o `cancel_search` adelanta; autenticar y filtrar en la misma lectura descartando los aciertos si la autenticación falla al final; medir con 2 GB antes de decidir un índice.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-116"></a>
**RG-116 · M · esfuerzo M · Q5.** Cada comando relee y reenvía el índice entero por el hilo de la interfaz, y el índice crece sin tope ni paginación.

Cada marca de comando llama a `changed()` y Dart relee todas las entradas con `app.logs()` síncrono, reconstruyendo barra lateral, Inicio y Registros, cuya lista es un `ListView` no perezoso. Con retención «Siempre» y varios miles de entradas, cada Intro en un terminal grabado copia todas por FFI; aparte, el hilo escritor de cada sesión grabada despierta cuatro veces por segundo aunque no haya nada que escribir. Por medir con 5.000 entradas.

- **Dónde:** `openward-app/src/logs/mod.rs:980`, `logs/logs.dart:25`, `logs/logs_page.dart:446`
- **Arreglo:** Agrupar los avisos a un segundo o enviar solo la entrada cambiada, hacer `logs()` asíncrono o paginado por fecha, usar `ListView.builder` con cabeceras de día y, en el escritor, esperar sin límite de tiempo cuando no queda nada por volcar.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="rg-117"></a>
**RG-117 · M · esfuerzo S · Q5.** Cambiar la retención de los registros borra archivos en el hilo de la interfaz.

`set_logs_config` es `frb(sync)`: escribe la configuración y llama a `prune()`, que con el candado `files` retenido borra los archivos de todas las sesiones que sobran, dentro del `onChanged` del desplegable. Con unas 5.000 sesiones al bajar de 90 a 7 días la ventana se congela 1-4 s (estimación: 0,1-0,3 ms por archivo, tres por sesión) y cualquier sesión que empiece o acabe un registro espera al candado.

- **Dónde:** `openward-ffi/src/api/logs.rs:297-309`, `openward-app/src/logs/mod.rs:722-760`, `logs/logs.dart:59`
- **Arreglo:** Quitar `frb(sync)` de `set_logs_config` (`unawaited` en Dart con el estado optimista que ya se aplica) y podar en un hilo bloqueante soltando `files` entre lotes; medir con 5.000 registros sintéticos que no haya frames de más de 16 ms. Hacerlo en el mismo cambio que la confirmación de la poda (registros#7).

<a id="rg-118"></a>
**RG-118 · B · esfuerzo S · Q4.** Exportar texto vacía el archivo de destino antes de saber si puede leer el registro; exportar .cast ignora los errores de lectura.

`export_text` crea y trunca el destino antes de leer el registro: si la lectura falla (por ejemplo una grabación cifrada con escritor fallido), una exportación anterior en esa ruta queda a 0 bytes. `export_cast` descarta el resultado de la lectura, así que un error a mitad produce una exportación corta que se da por buena.

- **Dónde:** `openward-app/src/logs/mod.rs:843`, `openward-app/src/logs/mod.rs:835`
- **Arreglo:** Leer primero y escribir después, o escribir en un temporal junto al destino y renombrar al terminar; en `export_cast`, tolerar solo el corte esperado de una grabación incompleta y propagar el resto de errores.

<a id="rg-119"></a>
**RG-119 · B · esfuerzo S · Q2.** Al bloquear, el visor abierto y los resultados de búsqueda de registros siguen en memoria.

Al bloquear solo se redactan las sesiones de `tabsProvider`: un registro abierto conserva su reproductor con la grabación descifrada completa, la página conserva las líneas encontradas y `logsProvider` la lista de sesiones. No se ven, pero spec/protected-local-v1.md:105 dice que bloquear limpia el índice visible, y un volcado de memoria del proceso bloqueado contendría esa salida en claro.

- **Dónde:** `security/boundary.dart:131`, `logs/logs_page.dart:67`, `logs/logs.dart:38`
- **Arreglo:** Al pasar a no visible, cerrar la pestaña del visor y soltar su reproductor, vaciar la consulta y los resultados de la página y dejar `logsProvider` en lista vacía; al volver, refrescar (mismo cambio que arregla la lista vacía tras desbloquear).

<a id="rg-120"></a>
**RG-120 · B · esfuerzo S · Q5.** La lista de comandos del visor no sigue al comando actual y se reconstruye entera diez veces por segundo.

La lista es un `ListView` con todos los comandos como hijos y sin controlador de scroll: en un registro con 400 comandos el resaltado queda fuera de la vista al abrir y al reproducir hay que desplazarla a mano. Todo el visor se reconstruye con cada tick de 100 ms y con cada aviso del terminal, y `currentCommand` recorre todos los comandos cada vez.

- **Dónde:** `logs/log_viewer.dart:347`, `logs/log_viewer.dart:897`, `logs/log_viewer.dart:204`
- **Arreglo:** `ListView.builder` con `ScrollController` y desplazamiento al comando actual cuando cambia, escuchar por separado el terminal y el visor para no reconstruir la lista con cada trama, y búsqueda binaria en `currentCommand`.

<a id="rg-121"></a>
**RG-121 · B · esfuerzo S · Q5.** Vista previa: cada selección lee el texto y la grabación enteros, y cada clic en una coincidencia los vuelve a pedir para no usarlos.

`preview` recorre el texto completo para quedarse con las 10 últimas líneas y `markers` recorre la grabación entera para contar comandos; la clave del widget incluye la coincidencia elegida, así que cada clic en otra coincidencia relanza `logPreview` aunque en ese modo no se use. Con 20 coincidencias en un registro de 300 MB, cada clic son dos lecturas completas (cuatro con cifrado) descartadas.

- **Dónde:** `logs/logs_page.dart:173`, `logs/logs_page.dart:720`, `openward-app/src/logs/mod.rs:887`
- **Arreglo:** No pedir `logPreview` cuando hay coincidencia (o usar el registro como clave y pasar la coincidencia como dato) y guardar el recuento de comandos y el último comando en la entrada al cerrar la sesión.

<a id="rg-122"></a>
**RG-122 · B · esfuerzo S · Q4.** La insignia de las sesiones locales es siempre la de macOS, también en Linux y Windows.

Los tres sitios que pintan la insignia de un registro local pasan el código fijo `'mac'`, que `SystemBadge` dibuja con el símbolo de la tecla Comando. En Linux, la fila del terminal local en Registros y la cabecera del visor muestran ⌘.

- **Dónde:** `logs/logs_page.dart:508`, `logs/log_viewer.dart:447`, captura `Linux/100-logs.png`
- **Arreglo:** Un ayudante único que dé el código del equipo local según la plataforma (`mac`, `win`, `lnx`) o un icono neutro de terminal, usado en los tres sitios (logs_page.dart:508 y :756, log_viewer.dart:447).

<a id="rg-123"></a>
**RG-123 · B · esfuerzo S · Q4.** El nombre del archivo exportado pierde las letras no ASCII del nombre del host.

`exportName` sustituye por guion todo lo que no case con `\w.@-`, y en Dart `\w` sin modo Unicode solo cubre ASCII. «Producción Málaga» propone «Producci-n-M-laga 2026-11-20 1012.cast» y un nombre en otro alfabeto, solo un guion y la fecha.

- **Dónde:** `logs/log_viewer.dart:294`
- **Arreglo:** Quitar solo lo que no vale en un nombre de archivo (separadores de ruta, `: " * ? < > |` y caracteres de control) o usar una clase Unicode de letras y cifras con `unicode: true`; prueba con un nombre acentuado.

## UI · App Flutter: estado, flujos y ciclo de vida

<a id="ui-101"></a>
**UI-101 · A · esfuerzo S · Q1.** Edición remota: tras cancelar por conflicto, el siguiente guardado pisa el cambio del servidor sin preguntar.

Al cancelar la subida porque el archivo cambió en el servidor, se anota la fecha nueva del servidor como referencia (`e.remoteModified = there.modified`); el siguiente guardado ya no ve diferencia y sube encima. El texto del diálogo promete lo contrario y la prueba existente solo guarda una vez.

- **Dónde:** `sftp/remote_edit.dart:155-160`, `sftp/sftp_view.dart:343-354`, `l10n/app_es.arb:3304`
- **Arreglo:** Al cancelar, actualizar solo `e.seen` y no `e.remoteModified`; marcar la edición «en conflicto» en `_EditsBar` con «Subir el mío encima» y «Dejar de seguir», y prueba unitaria que cancele, guarde otra vez y espere la segunda pregunta.
- **Notas:** segunda lectura: confirmado.

<a id="ui-102"></a>
**UI-102 · A · esfuerzo M · Q1.** Cerrar la pestaña SFTP o salir con un guardado sin subir borra la copia local sin avisar.

Borrar las copias al cerrar es diseño documentado, pero ni `closeTabs` ni `confirmQuit` miran si queda una edición con la subida fallida o cancelada por conflicto: la copia con los cambios se borra sin preguntar (atenuante: el editor externo suele conservarla en memoria). Caso límite menor: guardar y cerrar en el mismo segundo, porque el vigilante mira cada 1 s.

- **Dónde:** `sftp/remote_edit.dart:207-223`, `sftp/sftp_controller.dart:158-167`, `tabs/close_guard.dart:113-148`
- **Arreglo:** Antes de cerrar o salir, hacer y esperar una última pasada de `_check()`; si queda una edición fallida, en conflicto o con copia más nueva que `seen`, preguntar (subir ahora, guardar la copia en otra carpeta, descartar), contar las ediciones en `confirmQuit` y añadir «Reintentar» con el motivo en la barra de edición.
- **Notas:** segunda lectura: confirmado; relacionado con UI-4 de las auditorías anteriores.

<a id="ui-103"></a>
**UI-103 · A · esfuerzo S · Q1.** Las teclas del panel SFTP se comen las de los campos de texto que contiene (filtro, tarjeta de contraseña).

`_onKey` no mira quién tiene el foco y devuelve `handled` para Retroceso, Supr, Intro y ⌘A: con el cursor en el filtro, Retroceso sube de carpeta en vez de borrar, Supr abre «Eliminar» e Intro copia el archivo seleccionado al otro lado; en la tarjeta de contraseña del panel remoto no se puede corregir ni enviar con Intro. El orden de entrega de teclas se deduce del modelo de foco de Flutter, sin ejecutarlo.

- **Dónde:** `sftp/sftp_view.dart:440-498`, `sftp/sftp_view.dart:698-700`, `sftp/sftp_view.dart:859-864`
- **Arreglo:** Empezar por la prueba de widget (Retroceso, Intro y ⌘A con el filtro y con la tarjeta de contraseña enfocados; si no falla, el hallazgo cae) y después, al principio de `_onKey`, devolver `ignored` cuando el foco primario es un descendiente y no `_focus`, salvo Esc y flechas arriba/abajo.
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-104"></a>
**UI-104 · A · esfuerzo S · Q1.** El panel SFTP activo vuelve a pedir el foco en cada repintado, también con un diálogo abierto encima.

En cada `build` el lado activo pide el foco si no lo tiene, sin comprobar que su ruta sea la actual, y el panel se repinta con cada aviso del controlador, incluido el de salud de cada keepalive contestado (10 s en el plan de pruebas; sin keepalive no hay eventos). Si un diálogo (renombrar, permisos, conflictos, «Abrir con…») sigue abierto al llegar el aviso, lo tecleado después va al panel de debajo: Retroceso sube de carpeta e Intro copia el archivo seleccionado. Deducido del comportamiento de Flutter, sin ejecutarlo.

- **Dónde:** `sftp/sftp_view.dart:624-632`, `sftp/sftp_view.dart:188-190`, `ui/keep_focus.dart:55-59`
- **Arreglo:** Fijarlo primero con una prueba (abrir `askName`, disparar un aviso del controlador y comprobar que el campo conserva el foco) y pedir el foco solo cuando cambia el lado activo, exigiendo además `ModalRoute.of(context)?.isCurrent == true` como hace `KeepFocus`.
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-105"></a>
**UI-105 · M · esfuerzo S · Q2.** Importar una clave al vault desde un archivo deja «Importar» desactivado para siempre.

Con «Guardar en el vault» activo, «Elegir archivo» vacía y desactiva el campo de texto a propósito, pero `ready` sigue exigiendo texto no vacío: el botón no se activa nunca y `importVaultKeyFile` es inalcanzable desde la interfaz. La única salida es apagar el interruptor y pegar la clave a mano.

- **Dónde:** `keys/key_dialogs.dart:514-520`, `keys/key_dialogs.dart:586`, `keys/key_dialogs.dart:628`
- **Arreglo:** `ready = nombre no vacío && (_selectedPath != null || texto no vacío)`, mostrar el archivo elegido con «Quitar» y añadir la prueba de widget del camino archivo → vault.

<a id="ui-106"></a>
**UI-106 · M · esfuerzo S · Q2.** El diálogo de progreso de importar puede cerrar la ruta principal si el vault se bloquea mientras lee.

`withProgress` cierra su diálogo con un `nav.pop()` incondicional; si entretanto el vault se bloquea, `VaultBoundary` ya lo quitó con `popUntil(isFirst)` y ese `pop()` se lleva `VaultHome`: la ventana queda vacía, con las sesiones inalcanzables hasta reiniciar. Hace falta una lectura larga (aviso del llavero pendiente) que cruce un bloqueo (15 min, suspensión o ⌘L); además `VaultError(locked)` sale sin capturar.

- **Dónde:** `import/programs.dart:95-121`, `security/boundary.dart:136`, `app.dart:65`
- **Arreglo:** Guardar el `DialogRoute` y cerrarlo con `removeRoute` solo si `route.isActive`, capturar el error de lectura con `showErrorNotice`, y prueba de widget que bloquee con el diálogo abierto y compruebe que Home sigue montado.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-107"></a>
**UI-107 · M · esfuerzo M · Q2.** Al bloquearse el vault se cierran todos los paneles y diálogos: lo que se estaba editando se pierde sin aviso.

`VaultBoundary` hace `popUntil(route.isFirst)`, que no consulta `PopScope`: un editor de host a medio rellenar desaparece con el bloqueo por inactividad (15 min), al bloquear la pantalla o, en Android, cada vez que se apaga. El comentario de `VaultHome` y spec/vault-session-v1.md dicen que el navegador se oculta, no que se cierra.

- **Dónde:** `security/boundary.dart:131-137`, `hosts/editors.dart:56-63`, `spec/vault-session-v1.md:37-39`
- **Arreglo:** Mantener las rutas ocultas bajo el `Offstage` como dice la spec y cerrar solo las sensibles (kit, peticiones de credenciales, exportaciones), o guardar el borrador del editor y reabrirlo al desbloquear; prueba de widget editor → bloqueo → desbloqueo.

<a id="ui-108"></a>
**UI-108 · M · esfuerzo M · Q3.** El reenvío del agente, SetEnv, TERM y los certificados de un host importado no se ven ni se pueden cambiar en el editor.

`SettingsSpec` lleva `agentForward`, `env`, `term`, `certificateFiles` e `identitiesOnly`, pero el editor no tiene fila para ninguno y `toSpec()` los copia del original. Un host traído de `~/.ssh/config` con `ForwardAgent yes` reenvía el agente en cada sesión sin que la app lo muestre; la única forma de quitarlo es borrar el host y recrearlo.

- **Dónde:** `hosts/editor/form.dart:446-467`, `openward-import/src/ssh_config.rs:333-338`, `openward-app/src/plan.rs:192-194`
- **Arreglo:** Fila heredable «Reenviar el agente» en «Avanzado» con su texto de riesgo; mostrar al menos en lectura con «quitar» las variables, `TERM` y los certificados; indicarlo en la información de la conexión y contar los hosts con `ForwardAgent yes` en el informe de importación.

<a id="ui-109"></a>
**UI-109 · M · esfuerzo S · Q6.** Intro conecta a un host guardado que solo se parece antes que a la dirección escrita.

Si lo escrito coincide con algún host, Intro abre el primero; en la barra «conectar a lo escrito» solo sale sin coincidencias, y `matchScore` puntúa igual «es igual» que «empieza por». Con «bd-prod» en 10.0.0.50, escribir `10.0.0.5` + ↩ abre una sesión contra 10.0.0.50; con «db-1» y «db-10», `db-1` puede abrir «db-10» si fue el último usado.

- **Dónde:** `hosts/sidebar.dart:92-99`, `core/match.dart:10-24`, captura `Linux/92-quick-hosts.png`
- **Arreglo:** Añadir un nivel «igual» (nombre o dirección idénticos) por delante del prefijo en `matchScore`/`HostMatcher` y, cuando lo escrito es una dirección completa que no es de ningún host, poner «Conectar a …» el primero también en la barra; casos en `match_test.dart`.

<a id="ui-110"></a>
**UI-110 · M · esfuerzo S · Q6.** Lo tecleado sin confirmar (etiqueta, salto, ruta de clave) se descarta al guardar, sin aviso.

En el editor de host las etiquetas solo entran con Intro o coma y los saltos con Intro o «+»; en el de identidades la ruta de clave solo con Intro o «+». «Guardar» usa las listas confirmadas: el host queda sin la etiqueta o con un salto menos (otro camino de red) y la identidad sin claves; un salto inválido tampoco dice por qué no entra.

- **Dónde:** `hosts/editor/rows.dart:561-570`, `hosts/editors.dart:161-170`, `identities/identity_editor.dart:112-138`
- **Arreglo:** Al guardar (y al perder el foco) confirmar lo pendiente o parar con el error en ese campo: en `_save` de identidades llamar a `_addTyped()`, y mostrar el error de la dirección de salto inválida; pruebas en `settings_form_test.dart` y de `TagsField`.

<a id="ui-111"></a>
**UI-111 · M · esfuerzo S · Q6.** «Guardar como host» desde `telnet://` o `serial://` pierde el protocolo y la línea serie.

El borrador que se pasa al editor solo lleva dirección, usuario y puerto, aunque `QuickTarget` conoce protocolo y serie. `telnet://sw-1.lan` queda como host SSH al puerto 22, y `serial:///dev/ttyUSB0:115200` como host SSH con dirección `/dev/ttyUSB0` y sin velocidad.

- **Dónde:** `home/start_page.dart:94-105`, `hosts/sidebar.dart:101-112`, captura `Linux/93-save-as-host.png`
- **Arreglo:** Una función `draftFromTarget(QuickTarget)` común a los dos sitios que añada `protocol` y `serial` cuando no es SSH, con prueba unitaria.

<a id="ui-112"></a>
**UI-112 · M · esfuerzo S · Q3.** La cola abierta desde el indicador de la barra de pestañas no se actualiza.

El indicador abre un `Dialog` con `QueuePanel`, un `StatelessWidget` que lee `queue.jobs` sin escuchar la cola: el progreso se queda como al abrir y pausar, cancelar o «Quitar las terminadas» no se reflejan hasta cerrar y reabrir.

- **Dónde:** `sftp/queue_view.dart:456-461`, `sftp/queue_view.dart:226-299`
- **Arreglo:** Envolver el contenido del diálogo en `ListenableBuilder(listenable: queue)` (o que `QueuePanel` escuche), añadir «Cerrar» y una prueba de widget que cambie la cola con el diálogo abierto.

<a id="ui-113"></a>
**UI-113 · M · esfuerzo S · Q6.** Direcciones rápidas: IPv6 sin corchetes se rechaza, `ssh://` se toma como parte del usuario y un nombre sin punto no se ofrece.

`2001:db8::1` da error de formato; `ssh://deploy@web:22` conecta con el usuario «ssh://deploy»; la barra y la paleta solo ofrecen conectar a lo escrito si hay `@`, `.` o `:` (`nas`, `localhost` no salen); y `usuario:clave@host` se acepta con la clave dentro del usuario, que queda en Recientes y en el historial.

- **Dónde:** `core/address.dart:73-120`, `hosts/sidebar.dart:83-84`, `palette/command_palette.dart:589-590`
- **Arreglo:** En `_plain`: aceptar `ssh://`, tratar como IPv6 lo que tenga más de un `:` sin corchetes (`InternetAddress.tryParse`), rechazar `:` en el usuario con mensaje propio y puerto solo con dígitos; quitar la puerta `[@.:]` cuando ningún host coincide; casos en `jump_address_test.dart`.

<a id="ui-114"></a>
**UI-114 · M · esfuerzo S · Q6.** El editor guarda `usuario@host:puerto` o `[::1]` tal cual en «Dirección»; el fallo sale al conectar.

El campo solo comprueba que no esté vacío, igual que el núcleo, y lo escrito va entero a `TcpStream::connect`. `admin@10.0.0.5:2222` se guarda sin aviso y falla después con error de resolución, usuario local y puerto 22; lo mismo con `[2001:db8::1]`, que en la conexión rápida sí funciona.

- **Dónde:** `hosts/editors.dart:185-196`, `hosts/editors.dart:300-313`, `openward-ssh/src/client.rs:750`
- **Arreglo:** Al salir del campo o al guardar, pasar la dirección por `QuickTarget.parse`: repartir usuario y puerto en sus campos, quitar corchetes y rechazar espacios y esquemas con el error en el campo; con prueba.

<a id="ui-115"></a>
**UI-115 · M · esfuerzo M · Q6.** Barra «a la vista» (peek): los menús y editores abiertos desde ella siguen usando un widget ya desmontado.

`HostActions` guarda el `context` y el `ref` de la barra y los usa tras cada `await`; `_Peek` cierra la barra 300 ms después de que el puntero «salga», y un menú o editor cuenta como salida. Elegir «Editar…» o «Eliminar…» medio segundo después corre con `context` y `ref` muertos: no se abre nada y sale el error interno; el mismo patrón sin `mounted` está en `toggleFavorite`, `moveToGroup` y `delete`.

- **Dónde:** `home.dart:727-732`, `hosts/host_actions.dart:142-164`, captura `Linux/86-peek.png`
- **Arreglo:** Que `HostActions` use el contenedor raíz (`ProviderScope.containerOf`) y el navegador raíz (`appNavigator`) como la paleta, y que `_Peek` no se cierre con una ruta encima; prueba de ventana peek → menú contextual → «Editar…».
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-116"></a>
**UI-116 · M · esfuerzo S · Q6.** Fuera de macOS, Ctrl+Mayús+flechas se lo queda siempre la ventana.

Los cuatro acordes se enlazan en el `CallbackShortcuts` raíz de Home y se consumen aunque `focusPane` no haga nada, y `isAppShortcut` los retiene en el terminal sin condiciones. En Linux y Windows no se puede seleccionar por palabras en los campos de texto ni llega la combinación a nano, micro o emacs, ni siquiera con un solo panel.

- **Dónde:** `home.dart:436-437`, `tabs/tabs.dart:740-744`, `terminal/keys.dart:164-173`
- **Arreglo:** Enlazarlos solo si la pestaña al frente está dividida y no consumirlos con el foco en un campo de texto (activador propio que mire `primaryFocus`), con la misma condición en `isAppShortcut`.

<a id="ui-117"></a>
**UI-117 · M · esfuerzo S · Q6.** Ctrl+Alt+L (bloquear el vault) se dispara con AltGr+L en Windows y choca con el bloqueo de pantalla de varios escritorios Linux.

El `SingleActivator(keyL, control, alt)` no distingue la Alt derecha, y en Windows AltGr llega como Ctrl+Alt: en distribuciones donde AltGr+L escribe una letra (polaco), teclearla bloquea el vault o la letra se pierde. En KDE, Cinnamon, XFCE y MATE el acorde es el bloqueo de pantalla del escritorio y nunca llega a la app.

- **Dónde:** `security/boundary.dart:148-158`, `terminal/keys.dart:147-151`, `window/shortcuts.dart:72`
- **Arreglo:** Activador propio que exija la Alt izquierda (como `TabDigitActivator`) y excluir la Alt derecha en `isAppShortcut`; valorar un acorde Ctrl+Mayús para Windows y Linux; prueba unitaria con AltGr.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-118"></a>
**UI-118 · M · esfuerzo M · Q3.** No se puede escribir una ruta en el SFTP, y el rastro oculta lo que hay por encima de la carpeta personal.

Solo se navega carpeta a carpeta: no hay campo de ruta ni atajo, y dentro de la carpeta personal el rastro empieza en `~`, sin `/`. Si el padre no se puede listar (hosting compartido con `/home` en 711) no hay forma de llegar a `/var/www/sitio` aunque haya permiso allí.

- **Dónde:** `sftp/files.dart:399-413`, `sftp/files.dart:292-305`, `sftp/sftp_view.dart:959-966`
- **Arreglo:** Rastro editable (clic en la zona libre o ⌘L / Ctrl+L) con la ruta completa, Intro hace `pane.open(ruta)` y admite `~`; raíz `/` siempre como primera miga y «Reintentar» (`goHome`) si falla el primer listado.

<a id="ui-119"></a>
**UI-119 · M · esfuerzo M · Q5.** La vista de tarjetas de Hosts monta todas las tarjetas de cada grupo a la vez.

En vista de tarjetas cada grupo es un solo elemento del `ListView.builder` con un `Wrap` que construye todas sus tarjetas; solo la lista es perezosa, aunque el comentario lo afirma para las dos. Con 1.000 hosts sin grupo, cada tecla del buscador o clic de selección monta y maqueta las 1.000 tarjetas; falta medirlo.

- **Dónde:** `hosts/hosts_page.dart:491-492`, `hosts/hosts_page.dart:497-532`, `hosts/hosts_page.dart:548-552`
- **Arreglo:** Partir cada sección en filas de `n` tarjetas como elementos del builder (o `SliverGrid` por sección) y añadir una prueba con 2.000 hosts que cuente los `_HostItem` montados en ambas vistas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con UI-12 de las auditorías anteriores.

<a id="ui-120"></a>
**UI-120 · M · esfuerzo M · Q3.** La vista previa de importación recalcula el árbol entero por fila en cada clic y no virtualiza.

En cada `build`, `_hidden` y `_depth` suben por los ancestros con búsquedas lineales en `_p.items`, `_under` recorre la lista entera por grupo y todas las filas van en un `Column`. Con unos 2.000 hosts en 100 grupos, cada casilla cuesta del orden de millones de comparaciones más 2.000 filas construidas; falta medirlo.

- **Dónde:** `import/program_preview.dart:81`, `import/program_preview.dart:136-149`, `import/program_preview.dart:252`, `openward-ffi/src/api/programs.rs:446-451`
- **Arreglo:** Precalcular una vez los mapas id → grupo, profundidad y hosts bajo cada grupo, y pasar las filas visibles aplanadas a un `ListView.builder`; medir con 2.000 y 5.000 elementos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-4 de las auditorías anteriores.

<a id="ui-121"></a>
**UI-121 · M · esfuerzo M · Q6.** Filtros de Hosts: una píldora por etiqueta, sin tope y fuera del scroll.

Los filtros son un `Wrap` con una píldora por etiqueta, entorno y sistema, sin límite, en la columna fija sobre la lista. Con unas 150 etiquetas distintas ocupan del orden de 15 a 20 filas y la lista, único `Expanded`, se queda casi sin sitio; cifra estimada, sin medir.

- **Dónde:** `hosts/hosts_page.dart:379`, `hosts/hosts_page.dart:412-423`, captura `Linux/97b-hosts-page.png`
- **Arreglo:** Mostrar las N etiquetas más usadas y un «+ N más» que abra un selector con búsqueda (o una fila con desplazamiento horizontal); como mínimo, meter los filtros dentro del scroll de la lista.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-122"></a>
**UI-122 · M · esfuerzo S · Q3.** SFTP: renombrar, crear carpeta, eliminar y abrir calculan la ruta después del diálogo.

Estas acciones esperan al diálogo y solo después componen la ruta con `_pane.pathOf(...)`, que usa la carpeta que el panel muestre en ese momento. En un enlace lento, doble clic en `logs` y Supr antes de que llegue el listado: al confirmar se pide borrar `…/logs/logs`; si existe, se borra otra cosa con todo su contenido, y si no, parece que se borró lo pedido.

- **Dónde:** `sftp/sftp_view.dart:380-403`, `sftp/sftp_view.dart:418-431`, `sftp/files.dart:253-286`
- **Arreglo:** Capturar la carpeta o las rutas completas antes del `await` del diálogo, refrescar solo si el panel sigue en esa carpeta, y añadir una prueba unitaria con un `fs` falso que cambie `path` con el diálogo abierto.

<a id="ui-123"></a>
**UI-123 · M · esfuerzo S · Q6.** Con un panel maximizado, moverse a otro panel con el teclado deja activo uno que no se ve.

`focusPane` marca activo al vecino sin mirar `maximized`: la vista sigue mostrando el panel maximizado, que conserva el teclado, pero cerrar (⌘W), los snippets, buscar, el tamaño de texto y «Abrir SFTP» actúan sobre el oculto. Con web-1 maximizado y db-prod al lado, un snippet o un cierre van a db-prod sin que se vea.

- **Dónde:** `tabs/tabs.dart:740-748`, `tabs/panes.dart:309-343`, `tabs/close_guard.dart:101-107`
- **Arreglo:** Mantener el invariante «lo activo es lo visible»: en `focusPane`, con un panel maximizado, no hacer nada o pasar el maximizado al vecino; reforzarlo en `Panes.focus` y cubrirlo en `panes_test`.

<a id="ui-124"></a>
**UI-124 · M · esfuerzo S · Q6.** «Ejecutar en varios hosts» ignora los valores por defecto del snippet y sustituye las variables vacías por nada.

El diálogo de un terminal precarga `spec.defaults` y omite las variables vacías (quedan como `{{nombre}}`); el de varios hosts crea los campos vacíos y envía también las cadenas vacías. `rm -rf /srv/{{carpeta}}/tmp` con valor por defecto «cache» sale como `rm -rf /srv//tmp` y, si se confirma sin leer la vista previa, va con Intro a hasta 16 hosts.

- **Dónde:** `snippets/run_on_hosts.dart:92-95`, `snippets/run_on_hosts.dart:153-164`, `snippets/snippets.dart:306-327`
- **Arreglo:** Una sola función para los dos diálogos que cree los campos con los valores por defecto y arme los valores omitiendo vacíos (o impida enviar con una variable sin valor), con prueba de widget del diálogo de varios hosts.

<a id="ui-125"></a>
**UI-125 · M · esfuerzo S · Q4.** Las tarjetas de conexión (pregunta, «Conectando», reconexión) se destruyen y se recrean en cada redibujado del panel.

La tarjeta va bajo `Delayed(key: ObjectKey((c, card.runtimeType)))`; `ObjectKey` compara con `identical` y el registro se crea nuevo en cada build, así que la clave cambia siempre. Se pierde lo tecleado en contraseña, passphrase o 2FA (basta ⌘B o un clic en otro panel con media contraseña escrita), «Conectando» reinicia su espera de 400 ms con cada evento `stage` y parpadea o no llega a verse, y `ReconnectCard` reinicia su animación.

- **Dónde:** `tabs/session_view.dart:602-606`, `tabs/prompt_card.dart:23-26`, `tabs/status_bar.dart:317-327`
- **Arreglo:** Usar una clave con igualdad por valor (`ValueKey((c, card.runtimeType))`) y dos pruebas de widget: el texto de la pregunta sobrevive a `controller.notify()` y `panes.focus(...)`, y `ConnectingCard` aparece a los 400 ms aunque lleguen eventos `stage`.

<a id="ui-126"></a>
**UI-126 · M · esfuerzo S · Q1.** Edición remota: la pregunta de conflicto queda atada a una vista ya desmontada y la subida falla en cada guardado.

`onChangedThere` se asigna una sola vez con `??=` al método de la primera vista SFTP y nada lo reasigna; si se cambió de pestaña desde que se abrió el archivo y este cambió de verdad en el servidor, el método lee `context` de un `State` desmontado, lanza, y el `catch` lo guarda como fallo de subida que se repite en cada guardado sin preguntar nunca. No se pierde nada por sí solo (la copia local queda y el servidor no se toca), pero se agrava si luego se cierra la pestaña.

- **Dónde:** `sftp/sftp_view.dart:291`, `sftp/sftp_view.dart:343-346`, `sftp/remote_edit.dart:173-176`
- **Arreglo:** No guardar un método de un `State` en `RemoteEdits`: preguntar por `appNavigator` o dejar la edición «en conflicto» hasta que la vista vuelva, comprobando `mounted`; hacerlo en el mismo cambio que el arreglo del conflicto cancelado (sftp-tuneles-snippets#2).
- **Notas:** segunda lectura: confirmado.

<a id="ui-127"></a>
**UI-127 · M · esfuerzo S · Q2.** Con el vault bloqueado y sesiones vivas, pedir la salida no hace nada visible: la confirmación se abre en el árbol oculto.

`onExitRequested` llama a `confirmQuit(context)` sin mirar si el vault está visible; bloqueado, el Navigator de la app queda bajo ExcludeFocus + IgnorePointer + Offstage y el `showDialog` no se ve ni recibe teclas. Con sesiones, transferencias o túneles vivos, ⌘Q o cerrar la ventana no responden y cada intento apila otro diálogo invisible; al desbloquear aparecen todos y ya se puede salir. Lo mismo afecta a «Detalles» de un aviso de error. Comprobado por lectura, sin ejecutar.

- **Dónde:** `home.dart:105-112`, `tabs/close_guard.dart:113-147`, `security/boundary.dart:171-178`
- **Arreglo:** Reproducirlo una vez en macOS (⌘Q y cierre de sesión del sistema) y mostrar la confirmación en el Navigator del desbloqueo o en `VaultUnlock` (no salir sin preguntar), con un indicador de pregunta pendiente y una prueba de integración que bloquee con una sesión conectada y pida la salida.
- **Notas:** segunda lectura: confirmado; a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-128"></a>
**UI-128 · M · esfuerzo S · Q6.** Reabrir la pestaña cerrada (Ctrl+Mayús+Alt+T) no funciona en Windows y Linux con el foco en un terminal.

`isAppShortcut` solo deja pasar Ctrl+Mayús+letra sin Alt, así que el terminal codifica el acorde, lo envía al programa remoto y devuelve `handled`; nunca llega al enlace de la ventana. `keys_test` fija ese comportamiento en contradicción con la hoja de atajos y el menú de la pestaña, que lo anuncian; solo funciona con el foco en una página o en la barra lateral.

- **Dónde:** `terminal/keys.dart:196-199`, `terminal/terminal_pane.dart:510-535`, `app/test/keys_test.dart:69-72`
- **Arreglo:** Caso explícito en `isAppShortcut` para la T con Ctrl+Mayús y la Alt izquierda (como `isTabDigit`, para no chocar con AltGr), corregir `keys_test` y añadir un caso de ventana con el terminal enfocado; o elegir un acorde sin Alt.

<a id="ui-129"></a>
**UI-129 · M · esfuerzo S · Q0.** Varios editores usan `setState` o `ref` tras un `await` sin comprobar `mounted`: el resultado real se cambia por «Error interno».

Si el diálogo se desmonta durante la llamada al núcleo (bloqueo automático, que cierra todas las rutas, o Esc), el `ref.read`/`ref.invalidate` posterior lanza con flutter_riverpod 3 y el `setState` del `catch` vuelve a lanzar: el snippet o el túnel se guardó, la lista no se refresca y sale «Error interno»; si lo que falló fue el guardado, el mensaje útil se pierde. El patrón se repite en los editores de snippets, túneles e identidades, hosts conocidos, copias y credenciales.

- **Dónde:** `snippets/snippet_editor.dart:112-118`, `tunnels/tunnel_editor.dart:137`, `identities/identity_editor.dart:121-125`
- **Arreglo:** Leer los notifiers antes del `await` y anteponer `if (!mounted) return;` a cada `setState` de `catch` y a cada uso de `ref` posterior (también en known_hosts_page.dart:149-155, security/backups.dart:147-148 y security/credentials.dart:87-90), con un mixin `SafeState` o la regla use_setstate_synchronously para que no vuelva.
- **Notas:** relacionado con sesion-vault#5 de las auditorías anteriores.

<a id="ui-130"></a>
**UI-130 · M · esfuerzo M · Q3.** SFTP: copiar muchos elementos no muestra nada durante la comprobación previa y deja lanzar la copia dos veces.

Antes de encolar, `copy` espera a `browser.conflicts`, que pregunta al servidor por cada origen en serie, sin indicador y con el botón de copiar e Intro activos. Con 2.000 archivos y 30 ms de latencia pasa cerca de un minuto sin cambios; un segundo clic lanza otra comprobación y deja dos trabajos por archivo hacia el mismo destino.

- **Dónde:** `sftp/sftp_view.dart:242-262`, `sftp/sftp_controller.dart:101-126`, `openward-sftp/src/transfer.rs:162-198`
- **Arreglo:** Estado «comprobando N…» cancelable en el controlador que apague copiar, Intro y arrastrar; en el núcleo, listar la carpeta destino una sola vez cuando hay muchos orígenes y no encolar un trabajo con el mismo origen y destino que otro sin terminar (medir antes y después con 2.000 orígenes).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-131"></a>
**UI-131 · M · esfuerzo M · Q3.** Edición remota: los fallos al abrir salen como «error interno» o no salen.

`_run` solo captura `FileError`: el `StateError` de la descarga previa y el `ProcessException` al lanzar el programa acaban en el aviso genérico. En Linux, escribir `subl` sin tenerlo instalado da «algo ha fallado dentro de OpenWard»; en macOS, un nombre de app inexistente no da ningún error y la barra dice que el archivo se subirá al guardar; y «Abrir con…» se parte por espacios, así que `/opt/My Editor/bin/edit` falla.

- **Dónde:** `sftp/sftp_view.dart:210-222`, `sftp/remote_edit.dart:181-205`, `sftp/remote_edit.dart:288-306`
- **Arreglo:** Errores con tipo en `RemoteEdits` (descarga fallida, programa no encontrado) con mensajes propios, `Process.run` con código de salida para `open -a`, separar programa y argumentos respetando comillas y quitar de la lista la edición cuyo programa no arrancó.

<a id="ui-132"></a>
**UI-132 · M · esfuerzo M · Q0.** Los errores del framework no tienen manejador: en release un fallo de build deja un hueco gris sin aviso ni registro.

Solo se instala `PlatformDispatcher.instance.onError`; no hay `FlutterError.onError` ni `ErrorWidget.builder`, y `reportUncaught` solo hace `debugPrint` y un SnackBar genérico sin agrupar repeticiones. Una excepción en build, layout o pintado deja un rectángulo gris sin «Detalles» ni nada que adjuntar al informe de problemas, y lo enviado a `FlutterError.reportError` (el fallo del snippet de arranque) tampoco llega al usuario.

- **Dónde:** `main.dart:37`, `core/errors.dart:188-198`, `terminal/controller.dart:332-339`
- **Arreglo:** Instalar `FlutterError.onError` (presentar y pasar a `reportUncaught`) y un `ErrorWidget.builder` propio con «Detalles»; guardar los últimos errores (tipo y pila, sin secretos) en memoria y en un archivo rotado ofrecido en «Informar de un problema», sin repetir el mismo aviso en pocos segundos.
- **Notas:** relacionado con seguridad-claves-dart#22 de las auditorías anteriores.

<a id="ui-133"></a>
**UI-133 · M · esfuerzo M · Q5.** Arranque: nada se pinta hasta que el núcleo termina de abrir, y un fallo al buscar la carpeta de datos queda fuera del try.

`main()` espera en serie a `getApplicationSupportDirectory`, `initRustLib` y `OpenWard.open` antes de `runApp`: la ventana queda en blanco mientras se migran documentos tras actualizar y, sin contraseña maestra, mientras `Logs::open_protected` lee un .json por sesión registrada (estimado 0,1-1 s con 5.000 entradas, sin medir). La primera espera está fuera del try/catch: si path_provider falla, la ventana queda vacía para siempre, justo lo que `StartupErrorApp` quería evitar.

- **Dónde:** `main.dart:26-36`, `openward-app/src/lib.rs:113-128`, `openward-app/src/logs/mod.rs:254-283`
- **Arreglo:** Meter la obtención del directorio en el try, hacer un `runApp` inmediato con una pantalla mínima de carga y cargar el índice de registros en segundo plano; medir con `flutter run --profile --trace-startup` con 0 y 5.000 registros sintéticos (objetivo: diferencia < 50 ms y primer frame < 400 ms).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con sesion-vault#10 de las auditorías anteriores.

<a id="ui-134"></a>
**UI-134 · M · esfuerzo S · Q6.** Listas con selección por teclado que no desplazan a la fila elegida: selector de panel nuevo y paleta de snippets.

El selector de un panel nuevo pinta como mucho 10 filas sin desplazamiento, pero el índice resaltado recorre la lista entera: con 25 hosts, doce flechas abajo e Intro conectan a un host que no se ve, y «Terminal local» (la última) no aparece con 10 o más hosts. La paleta de snippets (unas cinco filas visibles) tampoco trae a la vista la fila elegida: Intro ejecuta un snippet que no se está viendo.

- **Dónde:** `tabs/pane_header.dart:329-353`, `tabs/pane_header.dart:381`, `snippets/palette.dart:73-78`
- **Arreglo:** Lista desplazable con `ScrollController` y `Scrollable.ensureVisible` de la fila resaltada en ambos sitios (palette.dart:167-180), dejar «Terminal local» fuera del límite del selector y pruebas con 12 hosts y 20 snippets.

<a id="ui-135"></a>
**UI-135 · M · esfuerzo M · Q6.** Con muchas pestañas, la barra no lleva a la vista la pestaña activa ni se desplaza con la rueda.

Las pestañas (96-220 px, no encogen) van en un `SingleChildScrollView` horizontal sin controlador, sin `ensureVisible` al cambiar la activa, sin conversión de la rueda vertical y sin señal de que hay pestañas fuera. Con 15 pestañas a 1280 px, la pestaña nueva o la elegida con Ctrl+Tab queda fuera de la barra y con un ratón de rueda vertical solo se llega por «Abiertas».

- **Dónde:** `tabs/tab_strip.dart:255-288`, `tabs/tab_strip.dart:768`
- **Arreglo:** `Scrollable.ensureVisible` de la pestaña activa al cambiar, rueda vertical a horizontal sobre la barra, encoger hasta el mínimo antes de desplazar y un degradado o botón de «más» en los bordes.

<a id="ui-136"></a>
**UI-136 · M · esfuerzo M · Q3.** Importar: la vista previa no enseña los avisos; lo retirado o no entendido solo se sabe después de importar.

Los avisos del importador (ProxyCommand o reenvío de agente retirados, túneles cerrados a la red, puertos inválidos, elementos ilegibles) viajan en `ProgramPreview.warnings`, pero la vista previa no los usa: aparecen por primera vez en el informe, con todo ya en el vault. Además el informe copia los avisos de todo el archivo: elegir un host de cincuenta lista igualmente los de los otros cuarenta y nueve.

- **Dónde:** `import/program_preview.dart:305-315`, `openward-app/src/programs.rs:533-536`, captura `Linux/52-import-preview.png`
- **Arreglo:** Sección «Qué cambia al traerlo» en la vista previa con los avisos y una marca en la fila afectada (con `warningText`, que ya existe), y en `apply` dejar en el informe solo los avisos generales y los de lo que de verdad se importa.

<a id="ui-137"></a>
**UI-137 · M · esfuerzo M · Q3.** SFTP con carpetas grandes: cada fila y cada tecla recorren toda la selección o todo el listado.

Tras UI-3 quedan tres costes proporcionales al tamaño: cada fila seleccionada monta las rutas de toda la selección al construirse, cada letra del filtro vuelve a filtrar y ordenar el listado entero con `NaturalName`, y cada clic o flecha crea y recorre la lista de nombres. Con 10.000 entradas, ⌘A y flecha abajo suponen unas 300.000 `paths.join` por tecla (estimado, sin medir).

- **Dónde:** `sftp/sftp_view.dart:1132-1134`, `sftp/files.dart:175-203`, `sftp/files.dart:310-329`
- **Arreglo:** Calcular las rutas del arrastre al empezar el gesto, ordenar una vez por (listado, orden) y filtrar sobre ese resultado, índice nombre→posición para clics y flechas, y avisar en la cola solo si la lista cambió (transfers.dart:42-50); medir con 10.000 y 50.000 entradas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con UI-3 de las auditorías anteriores.

<a id="ui-138"></a>
**UI-138 · M · esfuerzo M · Q3.** Los paneles SFTP no se manejan enteros con teclado.

Tab siempre cambia de lado y el panel se queda la tecla, así que el foco nunca llega a los botones de cabecera, las cabeceras de orden, el botón de copiar del pie, la cola ni la barra de edición. Tampoco hay tecla para copiar una selección múltiple (Intro solo actúa con un elemento), abrir el menú contextual, ordenar o mostrar ocultos.

- **Dónde:** `sftp/sftp_view.dart:464-473`, `sftp/sftp_view.dart:820-841`, `sftp/sftp_view.dart:1201-1212`
- **Arreglo:** Intro con varios seleccionados copia la selección, tecla de menú y Mayús+F10 abren `_menu`, Tab cambia de lado solo desde la lista con Mayús+Tab o F6 para salir a cabecera, pie y cola, atajos para ocultos y orden, y semántica de fila «seleccionado».

<a id="ui-139"></a>
**UI-139 · M · esfuerzo S · Q0.** analysis_options solo añade unawaited_futures: los Future descartados en funciones no async no los caza nadie.

unawaited_futures solo mira cuerpos async, y ya hay Future tirados en manejadores síncronos: `app.lockVault();` en el botón «Bloquear», `session.compressHistory();` en un Timer y `serialPorts().then(...)` sin `catchError` en `initState`. Si fallan, salen como «Error interno» sin contexto: en un equipo sin permiso sobre los puertos serie, abrir «Puerto serie» lo muestra sin venir a cuento. Tampoco están cancel_subscriptions ni close_sinks.

- **Dónde:** `app/analysis_options.yaml:16-19`, `security/settings.dart:143-146`, `hosts/serial_dialog.dart:33-36`
- **Arreglo:** Añadir discarded_futures, cancel_subscriptions, close_sinks y only_throw_errors a `linter.rules` y arreglar lo que salga (una o dos decenas de sitios previsibles, incluido terminal/controller.dart:578-580) con `unawaited(...)` con captura o `runAction`.

<a id="ui-140"></a>
**UI-140 · B · esfuerzo S · Q2.** «Subir a un servidor» no se puede cancelar mientras escribe la clave.

El diálogo se abre con `barrierDismissible: false` y el paso `installing` solo tiene indicador y texto, sin botón ni Esc. Si `installPublicKey` no vuelve (conexión caída sin cierre limpio), el modal bloquea la ventana hasta cerrar la app; falta comprobar el tiempo de espera de las peticiones SFTP.

- **Dónde:** `keys/key_dialogs.dart:696`, `keys/key_dialogs.dart:906`, `keys/keys.dart:131`
- **Arreglo:** Botón «Cancelar» y Esc en `_working` que llamen a `install.cancel()` y cierren el diálogo.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-141"></a>
**UI-141 · B · esfuerzo S · Q4.** Un host con la sesión «sin respuesta» sale como inactivo en la barra, el raíl y la página de Hosts.

`tabStatus` devuelve `Status.warning` para una sesión colgada, pero `hostStatus` solo recoge conectado, conectando y fallido. Al caerse la VPN, la pestaña avisa de que no responde y el favorito aparece como si no tuviera sesión.

- **Dónde:** `hosts/sidebar.dart:1194-1212`, `hosts/rail.dart:280-284`, `hosts/hosts_page.dart:1186`
- **Arreglo:** Añadir `warning` a `hostStatus` (tras conectado y conectando, antes de fallido) con su texto en el tooltip y una prueba unitaria.

<a id="ui-142"></a>
**UI-142 · B · esfuerzo S · Q3.** Tras importar con claves, la lista de claves no se refresca: contador y selector desfasados.

Ni `importFromProgram` ni `_vaultChanged` invalidan `keysProvider`; solo la página Claves lo hace al abrirse. Las claves recién importadas no salen en «Añadir clave…» del editor ni en el contador de la barra hasta visitar esa página.

- **Dónde:** `import/programs.dart:82`, `home.dart:147`, `keys/key_picker.dart:22`
- **Arreglo:** Añadir `ref.invalidate(keysProvider)` a `_vaultChanged`, que ya recibe el aviso de cambio del vault.
- **Notas:** relacionado con UI-14 de las auditorías anteriores.

<a id="ui-143"></a>
**UI-143 · B · esfuerzo S · Q6.** `validate()` no mira el protocolo en vigor: un campo que ya no se ve puede bloquear el guardado.

La validación comprueba agente, ruta y proxy aunque sus filas solo se pintan con SSH, y cambiar de protocolo no los limpia: «Agente: otro socket» sin ruta y luego Telnet da un error al pie sin campo que corregir. Además solo `port`, `socket`, `command` y `proxy` tienen nodo de foco.

- **Dónde:** `hosts/editor/form.dart:393-428`, `hosts/editor/settings_fields.dart:102-113`, `hosts/editor/settings_fields.dart:682-684`
- **Arreglo:** Validar solo los campos del protocolo en vigor (la lista ya existe en `_advanced`) y, para todo campo con problema, abrir su sección y darle el foco.
- **Notas:** relacionado con DS-13 de las auditorías anteriores.

<a id="ui-144"></a>
**UI-144 · B · esfuerzo S · Q6.** Recientes: con dos sesiones al mismo destino, cerrar la primera lo da por terminado.

Hay una entrada por destino y `end` la marca como terminada sin saber cuántas sesiones quedan. Con dos pestañas a «web-1», cerrar la primera a los dos minutos deja el destino como terminado con esa duración, aunque la segunda siga una hora.

- **Dónde:** `home/recent.dart:141-158`, `home/recent.dart:172-185`
- **Arreglo:** Contar las sesiones abiertas por destino y poner el fin solo al cerrar la última; caso en `focus_test.dart`.

<a id="ui-145"></a>
**UI-145 · B · esfuerzo S · Q6.** El buscador de Hosts compara el sistema con la consulta entera, y solo esa página busca por sistema.

El sistema se mira aparte de `HostMatcher` y contra todo el texto: «debian» encuentra los Debian pero «debian web» ninguno, y en la barra, la paleta y el inicio el sistema no se busca, pese a que el campo lo promete.

- **Dónde:** `hosts/hosts_page.dart:127-135`, `core/match.dart:62-80`, `l10n/app_es.arb:1463`
- **Arreglo:** Meter el código y el nombre del sistema entre los campos de `HostMatcher._word` y quitar el caso aparte de la página; caso en `match_test.dart`.
- **Notas:** relacionado con UI-16 de las auditorías anteriores.

<a id="ui-146"></a>
**UI-146 · B · esfuerzo S · Q6.** Agrandar el texto (Ctrl+=) no se puede teclear con un teclado español fuera de macOS.

Fuera de macOS solo se enlaza Ctrl+«=» sin Mayús; en el teclado español «=» es Mayús+0 y la tecla «+» no está enlazada, y en el terminal `isAppShortcut` retiene la tecla sin mirar Mayús, así que no hace nada. Reducir y restablecer sí funcionan.

- **Dónde:** `home.dart:412-415`, `terminal/keys.dart:180-188`, `window/shortcuts.dart:110`
- **Arreglo:** Enlazar también Ctrl+Mayús+«=», Ctrl+«+» (`LogicalKeyboardKey.add`) y el «+» del teclado numérico, como ya se hizo para la hoja de atajos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-147"></a>
**UI-147 · B · esfuerzo S · Q3.** Importar no da señal de actividad mientras detecta programas ni mientras guarda la selección.

`showImport` espera a `installedPrograms()` y `previewSshConfig()` antes de abrir nada, e `importProgramSelection` corre sin indicador; `previewProgram` es FFI síncrona en el hilo de la interfaz. Tras confirmar una importación grande la ventana vuelve sin señal y se puede lanzar otra; falta medirlo con 2.000 hosts.

- **Dónde:** `import/import_dialog.dart:26-28`, `import/programs.dart:63-68`
- **Arreglo:** Abrir el diálogo de origen enseguida con un indicador mientras detecta y reutilizar `withProgress` (ya corregido) para `importProgramSelection`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-148"></a>
**UI-148 · B · esfuerzo M · Q5.** Cada cambio del vault relee toda la biblioteca en el hilo de la interfaz y reconstruye a todos sus consumidores.

Cada cambio del vault (también los del núcleo al conectar) relee todos los hosts y grupos con dos llamadas síncronas y reconstruye a todo el que vigila `Library` sin `select`; las acciones llaman además a `refresh()` a mano (doble lectura) y `Library.favorites` filtra y ordena en cada acceso. El coste con miles de hosts está sin medir (1.000, 5.000, 10.000).

- **Dónde:** `home.dart:147-156`, `core/providers.dart:83-89`, `openward-ffi/src/api/app.rs:258-295`
- **Arreglo:** `late final` para `favorites`, `select` en el raíl y en la entrada «Hosts», y quitar los `refresh()` manuales que el aviso del vault ya cubre; si la medida lo pide, `hosts()` asíncrona o por diferencias.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con UI-12 de las auditorías anteriores.

<a id="ui-149"></a>
**UI-149 · B · esfuerzo S · Q5.** El formulario del editor resuelve la herencia por FFI unas veinte veces en cada reconstrucción.

El getter `_protocol` llama a `_resolve()`, con una o dos llamadas síncronas a `app.inherited`, y `build` lo usa unas 17 veces; el formulario se reconstruye con cada cambio y con cada tecla en los campos del proxy. El coste real está sin medir.

- **Dónde:** `hosts/editor/settings_fields.dart:150-153`, `hosts/editor/settings_fields.dart:200-215`, `hosts/editors.dart:247-252`
- **Arreglo:** Resolver una vez por `build` (o al cambiar grupo o identidad) y guardar `_inherited` y el protocolo en variables locales.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-150"></a>
**UI-150 · B · esfuerzo S · Q2.** La sección Registros de Ajustes lanza una excepción en `build` al bloquearse el vault.

`_Logs.build` llama a `app.logsUsage()`, síncrona y con error si el vault está bloqueado; al bloquear se refresca `libraryProvider` y la sección oculta se reconstruye y lanza. Se recupera al desbloquear; además la fase se compara como texto (`phase.name == 'legacy'`) sin observar `securityProvider`.

- **Dónde:** `settings/settings_page.dart:716-721`, `settings/settings_page.dart:831`, `openward-ffi/src/api/logs.rs:267`
- **Arreglo:** Observar `securityProvider` en `_Logs`, no llamar al núcleo si el vault no es visible y comparar con `VaultPhase.legacy`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-151"></a>
**UI-151 · B · esfuerzo S · Q6.** Si los ajustes no se pueden guardar, la app no lo dice.

`SettingsNotifier.update` aplica el cambio en memoria y envuelve la escritura en `catch (_) {}`. Con el disco lleno o la carpeta sin permiso, los cambios valen durante la sesión y desaparecen al reiniciar sin aviso.

- **Dónde:** `core/settings.dart:561`, `core/settings.dart:571`
- **Arreglo:** Avisar una vez por sesión con `showErrorNotice` y reintentar la escritura en el siguiente cambio.

<a id="ui-152"></a>
**UI-152 · B · esfuerzo S · Q6.** El menú contextual de una pestaña actúa sobre el índice de antes de abrirse, y cerrar un panel ya desaparecido cierra la pestaña entera.

`_menu` captura `index`, espera a `showMenu` y las acciones lo usan tal cual: si mientras tanto se cierra sola una pestaña anterior, «Cerrar la pestaña» cierra la vecina o indexa fuera de la lista (UI-21 cubrió la espera del diálogo, no la del menú). Además `closePane` interpreta «no pude quitar el panel» como «era el único» y cierra la pestaña con el otro panel sin preguntar.

- **Dónde:** `tabs/tab_strip.dart:318-371`, `tabs/close_guard.dart:84-98`, `tabs/tabs.dart:612-614`
- **Arreglo:** Capturar el objeto `OpenTab` al abrir el menú y resolver su índice al ejecutar la acción (nada si ya no está), y en `closePane` comprobar antes que el panel sigue entre las hojas de la pestaña.
- **Notas:** relacionado con UI-21 de las auditorías anteriores.

<a id="ui-153"></a>
**UI-153 · B · esfuerzo S · Q6.** El comando pendiente de «ejecutar en varios hosts» no caduca ni se ve en el panel.

Cada panel guarda el comando aprobado en `sendWhenUp` y lo envía al primer `connected`; solo se borra al enviarse o al bloquear el vault. Si un host estaba caído y una hora después se pulsa «Reintentar ahora» en su panel, el comando se envía con Intro sin volver a preguntar y sin que nada lo anunciara.

- **Dónde:** `snippets/run_on_hosts.dart:50-53`, `terminal/controller.dart:316-322`, `tabs/connection_panels.dart:271-278`
- **Arreglo:** Mostrar en el panel que hay un comando en espera con opción de descartarlo, y descartarlo al cerrarse la sesión por fallo o pasado un plazo corto, pidiendo confirmación si se reintenta después.

<a id="ui-154"></a>
**UI-154 · B · esfuerzo M · Q6.** Borrar un snippet que algún host usa al conectar no avisa, y «Deshacer» no recupera el vínculo.

El borrado es inmediato y «Deshacer» recrea el snippet con otro id, así que los hosts que lo ejecutaban al conectar siguen apuntando al id viejo y dejan de ejecutarlo en silencio. Borrar por error «Preparar entorno» (diez hosts) y deshacer enseguida lo devuelve a la lista pero ya no se ejecuta en ninguno.

- **Dónde:** `snippets/snippet_editor.dart:123-156`, `snippets/snippets.dart:106-117`, `hosts/editor/settings_fields.dart:181-188`
- **Arreglo:** Contar en la confirmación los hosts y grupos que lo usan al conectar y hacer que «Deshacer» restaure con el mismo id (operación de restaurar en el núcleo) o vuelva a enlazarlos; sirve igual para túneles.
- **Notas:** relacionado con DS-11 de las auditorías anteriores.

<a id="ui-155"></a>
**UI-155 · B · esfuerzo S · Q6.** Los paneles no tienen un mínimo en píxeles: divisiones anidadas pueden dar anchos nulos o negativos.

El único límite es la proporción (0,15-0,85) de cada división; con varias anidadas en el mismo eje y arrastradas al mínimo en una ventana estrecha, el espacio interior baja de los 8 px del divisor, se pide un `SizedBox` de ancho negativo y el arrastre divide por `total` cero (aserción en depuración; panel roto o proporción no numérica en release). Sin reproducir.

- **Dónde:** `tabs/panes.dart:250-253`, `tabs/session_view.dart:186-194`, `tabs/session_view.dart:259-263`
- **Arreglo:** Acotar en píxeles al pintar (`max(0, ...)` y un mínimo por panel, por ejemplo 160 x 80), rechazar la división cuando el panel no da para dos y no arrastrar si `total <= 0`.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-156"></a>
**UI-156 · B · esfuerzo S · Q6.** La x de una pestaña en segundo plano primero la trae al frente, tarda unos 300 ms y con doble clic abre «Renombrar».

El botón de cierre vive dentro del `Listener` que selecciona al pulsar y del `GestureDetector` del doble clic: pulsar la x selecciona antes la pestaña, el toque espera a que venza el doble clic y dos clics rápidos para cerrar dos pestañas abren el diálogo de renombrar. Al cerrar la tercera desde la primera, queda al frente la cuarta y no la primera. A confirmar en la app.

- **Dónde:** `tabs/tab_strip.dart:757-766`, `tabs/tab_strip.dart:828-840`, `tabs/tab_strip.dart:276-280`
- **Arreglo:** Sacar el botón de cierre del detector de doble clic (hermano en un `Stack` o `Row`) y no seleccionar la pestaña cuando el puntero cae sobre él.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DS-19 de las auditorías anteriores.

<a id="ui-157"></a>
**UI-157 · B · esfuerzo S · Q6.** La cabecera de un panel y el aviso de difusión enseñan nombres desfasados o sin numerar.

La cabecera calcula los nombres fuera del `ListenableBuilder` que escucha al controlador, y `rename` no avisa al controlador ni a `Panes`: con dos terminales locales divididos, la barra de pestañas sigue el título del shell y las cabeceras se quedan en «Local 1» y «Local 2» hasta hacer clic en otro panel. El aviso de difusión usa `displayTitle` sin numerar («Local, Local»).

- **Dónde:** `tabs/pane_header.dart:63`, `tabs/tabs.dart:970-977`, captura `Linux/17-broadcast.png`
- **Arreglo:** Calcular los nombres dentro de un constructor que escuche a `Panes` y a sus controladores, llamar a `c.notify()` en `rename` y usar `paneNames` en el aviso de difusión (session_view.dart:426-429).

<a id="ui-158"></a>
**UI-158 · B · esfuerzo S · Q6.** El menú de macOS no actualiza «Maximizar panel / Restaurar paneles», y el maximizado sobrevive con un solo panel.

`toggleMaximize` solo avisa a `Panes` y la barra de menús se reconstruye con `tabsProvider`, así que la etiqueta queda con el valor anterior hasta el siguiente cambio de pestañas. `Panes.remove` solo limpia `maximized` si el panel quitado era el maximizado: al cerrar el otro, el menú ofrece «Restaurar paneles» sin nada que restaurar.

- **Dónde:** `tabs/tabs.dart:764-768`, `window/menu_bar.dart:86-87`, `tabs/panes.dart:137`
- **Arreglo:** Llamar a `_refresh()` en `toggleMaximize` y poner `maximized = null` en `Panes.remove` cuando queda una sola hoja.

<a id="ui-159"></a>
**UI-159 · B · esfuerzo S · Q3.** Importar: hosts de grupos con padres en ciclo no se ven en la vista previa pero van marcados y se importan.

Si dos grupos del archivo se tienen por padre el uno al otro, el árbol de Dart (que se construye desde las raíces) no los pinta, pero la selección inicial sale de la lista plana y los incluye. Con un `config.yaml` de Tabby dañado o preparado se ven tres hosts, el botón dice «Importar 8 hosts» y aparecen cinco más en un grupo no visto.

- **Dónde:** `openward-app/src/programs.rs:468-472`, `import/program_preview.dart:49-66`, `import/program_preview.dart:67-69`
- **Arreglo:** Romper el ciclo en el núcleo antes de la vista previa (dejar sin padre el primer grupo de cada ciclo y avisarlo) para que vista previa y `apply` vean el mismo árbol, y añadir el caso a las pruebas hostiles.

<a id="ui-160"></a>
**UI-160 · B · esfuerzo S · Q6.** Espacios de trabajo: se admiten nombres repetidos, que no se distinguen y comparten clave de widget.

Ni al guardar ni al renombrar se comprueba que el nombre exista: guardar dos veces «Despliegue» queriendo actualizarlo deja dos tarjetas y dos entradas de paleta idénticas, y sus tarjetas y botones usan la misma `ValueKey` dentro del mismo `ListView`.

- **Dónde:** `workspaces/workspaces_page.dart:20-37`, `workspaces/workspaces_page.dart:214-231`, `workspaces/workspaces_page.dart:322`
- **Arreglo:** Al guardar o renombrar con un nombre existente, ofrecer «Reemplazar» o pedir otro, y usar claves por `w.id`.

<a id="ui-161"></a>
**UI-161 · B · esfuerzo S · Q4.** Túneles: un puerto privilegiado se anuncia como «ocupado» y la comprobación se hace en `build()`.

El editor decide «ocupado ahora» intentando abrir el puerto en `127.0.0.1` dentro de `build`, por FFI síncrona, en cada repintado y pulsación. Un puerto por debajo de 1024 sin permisos falla igual que uno ocupado: escribir 80 en Linux dice «ocupado» aunque nada escuche, y el error al abrir el túnel repite el mismo diagnóstico equivocado.

- **Dónde:** `tunnels/tunnel_editor.dart:191-198`, `openward-app/src/tunnels.rs:557-561`, `openward-app/src/tunnels.rs:429-433`
- **Arreglo:** Error propio para `PermissionDenied` («el puerto N necesita permisos de administrador; usa uno por encima de 1023») con el mismo texto en el editor, y sacar la comprobación de `build`: al cambiar el campo, con retardo, guardando el resultado en el estado.

<a id="ui-162"></a>
**UI-162 · B · esfuerzo S · Q3.** SFTP: el menú anuncia ⌥⌘C para «Copiar la ruta» y ese atajo no existe.

El menú contextual pinta `⌥⌘C` en macOS, pero ni `_onKey` ni los atajos de la ventana lo manejan: pulsarlo no hace nada. Además, con varios elementos seleccionados la acción copia la ruta de la carpeta, no las de los elementos.

- **Dónde:** `sftp/sftp_view.dart:581`, `sftp/sftp_view.dart:433-436`, `sftp/sftp_view.dart:440-498`
- **Arreglo:** Añadir la rama en `_onKey` (⌥⌘C en macOS, Ctrl+Mayús+C en el resto, con su etiqueta) y copiar una ruta por línea con varios seleccionados; o quitar la etiqueta.
- **Notas:** relacionado con DS-10 de las auditorías anteriores.

<a id="ui-163"></a>
**UI-163 · B · esfuerzo S · Q6.** Un snippet que no llega a algún panel no lo dice.

Tras la revisión, los paneles cerrados o cuyo shell cambió se saltan (correcto) pero sin aviso: se aprueba «Enviar a 4 paneles», uno reconecta mientras se lee, llega a tres y nada lo indica.

- **Dónde:** `snippets/snippets.dart:185-191`
- **Arreglo:** Contar los saltados y mostrar un aviso con sus nombres («No se envió a db-2: su sesión cambió mientras revisabas») y la opción de repetir solo en esos.

<a id="ui-164"></a>
**UI-164 · B · esfuerzo S · Q4.** Al salir no hay cierre ordenado en Dart: el historial pendiente no se escribe y el código de `leavingApp` no corre en una salida real.

`onExitRequested` confirma y devuelve `exit` sin llamar a `historyProvider.flush()` (el historial se escribe 500 ms después de la última orden), y `dispose(leavingApp: true)` / `detachOnExit()` solo vive en el `onDispose` de `TabsNotifier`, que en la práctica solo ejecutan las pruebas. Una orden seguida de ⌘Q en menos de medio segundo no queda en el historial, y el cierre de sesiones y registros se fía a la muerte del proceso.

- **Dónde:** `home.dart:105-112`, `history/history.dart:189-194`, `tabs/tabs.dart:153-161`
- **Arreglo:** En `onExitRequested`, tras confirmar, llamar a `flush()` del historial y a un `tabs.leaveApp()` nuevo que recorra `_live` como el `onDispose`, y comprobar en la app que el último tramo de un registro en grabación queda en disco al salir.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-165"></a>
**UI-165 · B · esfuerzo S · Q5.** Con el vault bloqueado, toda la interfaz sigue montada y trabajando tras el Offstage.

Bloquear no desmonta nada: siguen corriendo el parpadeo del cursor (530 ms por panel), el banner de reconexión y la cola de transferencias (250 ms con `setState`), el tablero de túneles (1 s) y los Ticker de las animaciones de conexión. Un portátil con seis sesiones bloqueado toda la noche sigue reconstruyendo sin que se vea nada; consumo sin medir.

- **Dónde:** `security/boundary.dart:171-178`, `terminal/terminal_pane.dart:135-140`, `tabs/connection_panels.dart:199-202`
- **Arreglo:** Envolver el hijo en `TickerMode(enabled: visible, ...)`, marcar los paneles como no visibles al bloquear (`controller.visible = false`) y que los Timer de `setState` consulten `TickerMode.of(context)`; medir el consumo bloqueado antes y después.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ui-166"></a>
**UI-166 · B · esfuerzo S · Q5.** `OpenWardApp` observa los ajustes enteros: cualquier cambio reconstruye `MaterialApp`.

El build hace `ref.watch(settingsProvider)` completo para leer cuatro campos (theme, language, textScale, motion), así que plegar la barra con ⌘B o mover el margen del terminal reconstruye `MaterialApp` y su builder (MediaQuery y VaultBoundary), justo lo que `materialThemesProvider` evita con `select` en el mismo archivo.

- **Dónde:** `app.dart:37-40`, `app.dart:13-30`
- **Arreglo:** Sustituir por `ref.watch(settingsProvider.select((s) => (s.theme, s.language, s.textScale, s.motion)))` y usar ese registro en build y en el builder.

## DS · Diseño, UX, accesibilidad e idiomas

<a id="ds-101"></a>
**DS-101 · M · esfuerzo M · Q2.** Restaurar una copia solo funciona en un vault recién creado y la app lo dice al final, sin camino para lograrlo.

«Restaurar» está activo con el vault lleno; solo tras elegir archivo, escribir la credencial y pedir la vista previa sale «Este vault no está vacío. Usa una carpeta de datos nueva», que solo se consigue con la variable `OPENWARD_DATA`. Ni el alta del vault ni la guía de primer uso ofrecen restaurar, así que crear un host de prueba en un equipo nuevo ya lo impide.

- **Dónde:** `security/backups.dart:86`, `security/backups.dart:253`, `openward-vault/src/backup.rs:257`
- **Arreglo:** Preguntar al núcleo si el destino está vacío antes de abrir el selector y explicarlo junto al botón, ofrecer «Restaurar una copia» en el alta del vault y en la guía de primer uso, y un flujo guiado que cree un perfil nuevo cuando hay datos.

<a id="ds-102"></a>
**DS-102 · M · esfuerzo S · Q2.** Exportar una copia o el PDF del kit sobre un archivo existente falla siempre, tras aceptar «Reemplazar».

El nombre sugerido es fijo (`openward.owvault`, `openward.json`, `openward-recovery-kit.pdf`) y el núcleo escribe con `persist_noclobber`: el panel del sistema pregunta si se reemplaza, el usuario acepta y la app falla con `backupFailed`, que no menciona que el archivo ya existe. Pasa en la segunda copia a la misma carpeta y al regenerar el kit.

- **Dónde:** `security/backups.dart:24`, `openward-app/src/backups.rs:62`, `openward-app/src/security.rs:802`, `security/backups.dart:20`
- **Arreglo:** Sugerir un nombre con fecha y devolver desde el núcleo un error distinguible con el mensaje «ya existe un archivo con ese nombre: elige otro».

<a id="ds-103"></a>
**DS-103 · M · esfuerzo M · Q6.** Eliminar un host o un grupo no dice lo que arrastra (túneles, ajustes heredados) y no se puede deshacer.

Borrar un host borra sus túneles y borrar un grupo deja a sus hosts sin lo que heredaban (usuario, puerto, identidad, saltos, marca de entorno), pero los diálogos solo dicen «Desaparece de la lista» y «Lo que contiene pasa a su grupo padre». Borrar el grupo «prod» con 40 hosts los deja sin marca de producción ni salto, y no hay «Deshacer» como en snippets y túneles.

- **Dónde:** `hosts/host_actions.dart:142-164`, `l10n/app_es.arb:652`, `openward-vault/src/lib.rs:610-627`
- **Arreglo:** Decir en el diálogo lo que se va y lo que cambia («y sus 3 túneles», «40 hosts dejarán de heredar…») y añadir un aviso con «Deshacer» que recree el elemento a partir de lo leído antes de borrar.
- **Notas:** relacionado con DS-11 de las auditorías anteriores.

<a id="ds-104"></a>
**DS-104 · M · esfuerzo S · Q6.** Espacios de trabajo: «Cambiar por las pestañas abiertas» sobrescribe al primer clic, sin confirmar ni deshacer.

La primera opción del menú «…» de cada espacio, justo encima de «Renombrar», reemplaza lo guardado por las pestañas abiertas sin preguntar. Un clic errado convierte un espacio de 6 pestañas con paneles en «1 pestaña · 1 sesión»; «Eliminar», en el mismo menú, sí confirma.

- **Dónde:** `workspaces/workspaces_page.dart:196-212`, `workspaces/workspaces_page.dart:362-376`, `l10n/app_es.arb:4306`
- **Arreglo:** Aviso con «Deshacer» que vuelva a guardar el `spec` anterior (ya está en `w.spec`), o confirmación que diga lo que cambia («6 pestañas → 1»).

<a id="ds-105"></a>
**DS-105 · M · esfuerzo S · Q6.** Intro sobre la estrella o «Editar» de una fila conecta al host en vez de pulsar el botón.

El `CallbackShortcuts` de la fila (Intro → conectar) envuelve también sus botones interiores, de modo que con el foco en la estrella, SFTP o «Editar» la tecla ↩ abre una sesión (por ejemplo contra un host de producción) en lugar de activar el botón; con Espacio sí funciona. Deducido del modelo de foco de Flutter, sin ejecutar.

- **Dónde:** `hosts/hosts_page.dart:1047-1057`, `hosts/hosts_page.dart:1107-1124`, `hosts/sidebar.dart:570-576`
- **Arreglo:** Limitar los atajos de fila al nodo de foco de la propia fila y fijarlo con una prueba de widget (Tab, Tab, ↩ sobre la estrella cambia el favorito y no abre pestaña), escrita antes del arreglo.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-106"></a>
**DS-106 · M · esfuerzo M · Q6.** Página de Hosts: los atajos del pie (↩, E, F) no actúan sobre la fila seleccionada con el ratón y desde el buscador no se llega a la lista con el teclado.

El clic en una fila solo cambia `_selected` y no le da el foco, mientras los atajos viven en el `CallbackShortcuts` de cada fila; el buscador no tiene `onSubmitted` ni flechas y el menú de fila solo sale con clic derecho. Escribir «web» y pulsar ↩ no hace nada (en la barra lateral conecta al primero) y pulsar E sobre una fila resaltada no abre el editor.

- **Dónde:** `hosts/hosts_page.dart:1009-1026`, `hosts/hosts_page.dart:614-637`, captura `Linux/97b-hosts-page.png`
- **Arreglo:** Un modelo de selección único en la página: ↑/↓ desde el buscador mueven la selección, ↩ conecta la seleccionada o la primera, E/F/⌥↩ actúan desde un `CallbackShortcuts` de página, el clic da el foco y Mayús+F10 o un botón «…» abre el menú.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-107"></a>
**DS-107 · M · esfuerzo S · Q6.** Paleta: el tipo de resultado manda sobre la puntuación y una coincidencia floja queda por delante de una exacta.

Con texto, los resultados se ordenan primero por tipo (pestañas, recientes, hosts, snippets, historial, espacios, acciones) y solo dentro del tipo por puntuación, hasta 30 por tipo, al contrario de lo que dice el comentario del código. Al escribir «term» para «Abrir un terminal local», la acción queda detrás de hosts con t-e-r-m sueltas y de 30 líneas de historial, y ↩ abre otra cosa.

- **Dónde:** `palette/command_palette.dart:645-654`, `palette/command_palette.dart:707-724`, `palette/command_palette.dart:799`
- **Arreglo:** Ordenar por tramos de puntuación (igual/prefijo/palabra, contiene, letras sueltas) con el tipo como desempate, recortar las de letras sueltas cuando hay mejores, usar `Scrollable.ensureVisible` en `_reveal` y añadir casos a `palette_test.dart`.

<a id="ds-108"></a>
**DS-108 · M · esfuerzo M · Q2.** Alta, cambio de contraseña y copias dan un único mensaje genérico y el medidor de robustez no dice el mínimo que exige el núcleo.

Los tres diálogos capturan `on Object` y muestran una sola cadena (`vaultSetupError`, `vaultPasswordChangeError`, `backupFailed`) sin «Detalles»; el núcleo exige 12 caracteres y puntuación ≥ 3 de 4, pero la interfaz solo dice «al menos 12 caracteres», pinta una barra sin etiqueta ni umbral y deja el botón activo. Con 14 caracteres y puntuación 2 no se sabe si falló la robustez, la contraseña actual o el kit.

- **Dónde:** `security/settings.dart:323`, `security/backups.dart:167`, `openward-app/src/security.rs:491`
- **Arreglo:** Añadir tipos de error distinguibles en el núcleo y traducirlos en `core/errors.dart` con «Detalles»; etiquetar el medidor, marcar el mínimo y desactivar el botón hasta cumplir longitud y puntuación.

<a id="ds-109"></a>
**DS-109 · M · esfuerzo M · Q6.** «Ejecutar en hosts»: diálogo de tamaño fijo que deja sin sitio la lista y la revisión.

El contenido es una columna de 520×460 sin desplazamiento donde cada variable ocupa unos 60 px. Con cuatro variables y ocho hosts quedan unos 130 px para la lista y la revisión juntas (la revisión de 16 comandos, que es el consentimiento, se lee de dos en dos) y con siete variables ya no cabe.

- **Dónde:** `snippets/run_on_hosts.dart:170-174`, `snippets/run_on_hosts.dart:182-191`, `snippets/run_on_hosts.dart:224-272`
- **Arreglo:** Dos pasos en el mismo diálogo (variables y hosts; después la revisión a alto completo con el botón de enviar) o, como mínimo, alto según la ventana y variables en un área con desplazamiento.

<a id="ds-110"></a>
**DS-110 · M · esfuerzo M · Q6.** El host de salto y el grupo se eligen en desplegables con toda la biblioteca, sin búsqueda.

El salto se elige en un `DropdownButtonFormField` con un elemento por host SSH guardado y el grupo en otro con todos los grupos, sin filtro, y el editor recorre todos los hosts en cada `build`. Con 1.200 hosts el menú tiene 1.199 nombres; el coste real del desplegable con miles de elementos está sin medir.

- **Dónde:** `hosts/editor/rows.dart:510-523`, `hosts/editors.dart:337-341`, `hosts/editors.dart:317-327`
- **Arreglo:** Sustituirlos por un selector con búsqueda sobre `HostMatcher` y lista perezosa, midiendo antes el coste del desplegable actual con miles de elementos.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-111"></a>
**DS-111 · M · esfuerzo S · Q2.** Pantalla de bloqueo: tras una contraseña errónea el error no se anuncia y el campo se queda sin foco.

El campo usa `enabled: !busy`, pierde el foco al comprobar y nadie lo devuelve; el error es un `Text` rojo bajo los botones, sin `liveRegion` ni `announce`, y lo escrito se borra. Con teclado o lector de pantalla, tras fallar la contraseña las teclas no van a ningún campo y nada dice que ha fallado, en la primera pantalla de cada arranque.

- **Dónde:** `security/unlock.dart:244`, `security/unlock.dart:319-326`, `security/unlock.dart:112-158`
- **Arreglo:** Dar al campo un FocusNode y pedir el foco en el `finally` cuando falla, usar `readOnly: busy`, pasar el error como `errorText` con `announce`, y añadir el bloqueo con error a a11y_test.dart.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-112"></a>
**DS-112 · M · esfuerzo M · Q6.** Los menús contextuales solo se abren con el botón secundario: varias acciones no tienen camino de teclado.

Los menús de pestaña, host, grupo y archivo se abren con `onSecondaryTapDown` o pulsación larga; no hay tecla de menú ni Mayús+F10 en app/lib. Renombrar, duplicar y «cerrar las demás» en pestañas, «separar paneles», duplicar un host, «averiguar el sistema» y «nuevo subgrupo» no están en la paleta, los atajos ni la barra de menús, así que quien solo usa teclado no llega a ellas.

- **Dónde:** `tabs/tab_strip.dart:757-767`, `hosts/host_actions.dart:209-234`, `sftp/sftp_view.dart:1141`
- **Arreglo:** Añadir un atajo común (tecla de menú y Mayús+F10) que abra el menú anclado a la fila enfocada, y llevar renombrar, duplicar y cerrar las demás pestañas a la paleta y al menú «Pestaña» de menu_bar.dart.
- **Notas:** relacionado con pestanas#12 de las auditorías anteriores.

<a id="ds-113"></a>
**DS-113 · M · esfuerzo M · Q6.** El contorno de campos, casillas y botones (token control) no llega a 3:1 en 16 de 18 temas, y la prueba lo acepta con 1.3:1.

El borde de TextField, OutlinedButton, Checkbox sin marcar, KeyCap y menús sale de `c.control`, que da 1.43-2.67 contra `raised` y 1.47-2.93 contra `surface` en todos los temas menos Alto contraste; la prueba solo exige control/window >= 1.3 frente al 3:1 de WCAG 1.4.11. En Grafito (oscuro por defecto) los campos y la casilla de Favorito de «Nuevo host» apenas se distinguen del panel.

- **Dónde:** `ui/themes.dart:1047`, `app/test/theme_test.dart:99`, captura `macOS/gallery/grafito-oscuro-2-host-editor.png`
- **Arreglo:** Separar `border` (líneas finas) de `control` (límite de controles), subir `control` a >= 3:1 contra raised, surface, window y sunken en cada tema y exigir 3.0 en theme_test sobre esos cuatro fondos.

<a id="ds-114"></a>
**DS-114 · M · esfuerzo S · Q6.** Los avisos de error con «Detalles» desaparecen a los 4 segundos y no se pueden recuperar.

`showErrorNotice`, `runAction` y `reportUncaught` enseñan el fallo en un SnackBar sin `duration` (4 s por defecto) y sin registro posterior; «Detalles», única vía al texto del núcleo, se va con él. Quien lee despacio, usa lupa o miraba otra parte de la ventana pierde el aviso antes de leerlo o de llegar al botón con el teclado.

- **Dónde:** `core/errors.dart:136`, `ui/themes.dart:1203-1211`
- **Arreglo:** Dar a los avisos de error una duración larga (10 s o más, o hasta cerrar) con `showCloseIcon: true`, y guardar los últimos errores para reabrirlos desde «Informar de un problema».

<a id="ds-115"></a>
**DS-115 · M · esfuerzo S · Q6.** El estado de la sesión no está en el nombre accesible de pestañas y filas, y el punto de estado no tiene texto.

StatusDot es un CustomPaint de 7-8 px sin Semantics ni Tooltip, y pestañas y filas de «Abiertas» se nombran solo con título y entorno, así que el estado (conectando, conectada, sin respuesta, cortada) solo llega al lector en el instante del cambio. Además «aviso» y «fallo» comparten forma (cuadrado) y solo cambian de color: con seis pestañas no se encuentra la cortada sin distinguir ámbar de rojo.

- **Dónde:** `ui/widgets.dart:19-44`, `tabs/tab_strip.dart:751-755`, `hosts/sidebar.dart:918-930`
- **Arreglo:** Crear `statusLabel(l, Status)` y añadirlo al `label` de pestaña, fila de abiertas, riel y fila de host, envolver StatusDot en Tooltip, dar a «fallo» una forma propia y cubrirlo en a11y_test con una sesión cortada.

<a id="ds-116"></a>
**DS-116 · M · esfuerzo S · Q3.** Conflictos de SFTP: con la opción sugerida «Saltar», el botón principal «Seguir» y «No copiar este» hacen lo mismo.

Cuando el destino tiene igual fecha o es más nuevo la fila propone «Saltar», y entonces «Seguir» (principal) y «No copiar este» dan el mismo resultado: no se copia nada; la decisión real está en un desplegable de la tabla. Quien sube un archivo para sustituir el del servidor pulsa «Seguir», la cola dice «Todo terminado» y el archivo remoto sigue siendo el antiguo.

- **Dónde:** `sftp/dialogs.dart:41-49`, `sftp/dialogs.dart:314-324`, captura `Linux/20-sftp-conflict.png`
- **Arreglo:** Rotular el botón principal con lo que hará («Reemplazar 1», «Saltar 1»…), dejar un solo botón si todo está en «Saltar» y avisar al cerrar de lo que no se copió.

<a id="ds-117"></a>
**DS-117 · M · esfuerzo M · Q4.** La tarjeta de «conexión perdida» tapa el centro del terminal y no se puede apartar para leer o copiar la salida.

Al perderse la conexión aparece una tarjeta de 500 px centrada sobre el terminal atenuado, con solo «Cerrar la pestaña» y «Reintentar ahora»; no se puede plegar ni mover durante los reintentos (hasta 8). Si la red cae en mitad de un despliegue, las líneas centrales de la salida quedan tapadas justo cuando se quieren leer o copiar.

- **Dónde:** `tabs/connection_motion.dart:584-597`, `tabs/connection_panels.dart:28-53`, captura `Linux/82-lost.png`
- **Arreglo:** Convertir la tarjeta en una banda superior plegable o añadir «Ver el terminal» que la reduzca a una píldora con el contador, y no atenuar el texto mientras tanto.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-118"></a>
**DS-118 · M · esfuerzo S · Q6.** Texto onPrimary sobre el acento por debajo de 4.5:1 en Papel, Nativo oscuro y Berenjena.

Varios sitios pintan `onPrimary` sobre `accent`, y en los temas donde accent != primary el par da 3.84 (Papel), 3.65 (Nativo oscuro y Berenjena oscuro) y 4.34 (Berenjena claro); theme_test no cubre ese par ni las combinaciones de capas que ofrece Apariencia. Se ve en el número del paso actual del asistente inicial (12 px, tema por defecto en claro) y en el título de la pestaña activa con forma en bloque.

- **Dónde:** `welcome/first_run.dart:456`, `tabs/tab_strip.dart:717`, `app/test/theme_test.dart:39`
- **Arreglo:** Añadir a OwColors un getter `onAccent => _on(accent)`, usarlo donde el fondo es accent (first_run, tab_strip en TabStyle.block, revisar key_bar.dart:270) y probar 'onAccent/accent' y la pestaña activa para cada tema de colores x TabStyle.

<a id="ds-119"></a>
**DS-119 · M · esfuerzo S · Q6.** El tema no define el estado deshabilitado: casillas e interruptores apagados se pintan como activos y los botones quedan a 1.8-3.4:1.

checkboxTheme, switchTheme y radioTheme resuelven el color solo por `selected` y no miran `WidgetState.disabled`; los botones caen al 38 % de Material, que sobre surface da 1.84 en Catppuccin Latte y 1.86 en Tokyo Night Day frente a 3.39 en Contraste oscuro. El interruptor de sesiones locales persistentes, deshabilitado y encendido, se ve igual que uno activo y no responde.

- **Dónde:** `ui/themes.dart:1173`, `ui/themes.dart:1189`, `settings/settings_page.dart:592`
- **Arreglo:** Añadir a OwColors `disabledFill` y `onDisabled` a contraste fijo y resolver `disabled` primero en checkbox, switch, radio, segmented y los tres botones, con una prueba de widget que compare un Switch activo y uno deshabilitado.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-120"></a>
**DS-120 · M · esfuerzo S · Q6.** «Guardar y conectar» es un texto suelto en la esquina opuesta al botón principal del editor.

En el pie del editor de host y de túnel, «Guardar y conectar» / «Guardar y abrir» es un TextButton sin borde a la izquierda, donde va «Eliminar» al editar, mientras «Guardar» es el botón lleno a la derecha. Quien crea su primer host pulsa «Guardar», vuelve a la lista sin conectar y tiene que buscar el host para abrirlo.

- **Dónde:** `hosts/editor/frame.dart:239-258`, `tunnels/tunnel_editor.dart:218`, captura `Linux/5-host-editor.png`
- **Arreglo:** Agrupar las tres acciones a la derecha, con «Guardar y conectar» como principal en el alta y «Guardar» como principal al editar, y reservar la izquierda para «Eliminar».

<a id="ds-121"></a>
**DS-121 · M · esfuerzo M · Q6.** Apariencia: tres controles para elegir tema y no se ve qué ranura cambia al pulsar una tarjeta.

El tema se decide con un selector de modo, dos desplegables («En claro», «En oscuro») y una rejilla de 12 tarjetas que eligen lo mismo que los desplegables; la tarjeta no indica qué ranura cambia y las familias de un solo modo se ofrecen igual. Con la app en claro, pulsar «Monitor» (solo oscuro) no cambia nada visible o cambia la ranura que no se está viendo.

- **Dónde:** `settings/appearance_page.dart:263-296`, `settings/appearance_page.dart:302-312`, captura `Linux/10-settings.png`
- **Arreglo:** Dejar un solo control: la rejilla como selector con dos pestañas («Tema en claro» / «Tema en oscuro») que filtren las familias válidas, y quitar los desplegables.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-122"></a>
**DS-122 · M · esfuerzo S · Q6.** Los temas de esquinas rectas (Fósforo, Búnker, Monitor) salen con chips en píldora y fichas redondeadas.

Tres vías se saltan OwShape: los chips de filtro de Hosts usan StadiumBorder y `radius: 999` fijos, al menos 15 sitios escriben `ow.shape.radius + 2` (2 px con radio 0) y el tema fija `Radius.circular(4)` en la barra de desplazamiento; design_tokens_test solo caza `circular(` seguido de un dígito. En Fósforo o Búnker los filtros y las tarjetas de Hosts quedan redondeados y el tema parece a medio aplicar.

- **Dónde:** `hosts/hosts_page.dart:682`, `hosts/sidebar.dart:470`, captura `macOS/gallery/fosforo-oscuro-2b-hosts.png`
- **Arreglo:** Dar nombre a esos radios en OwShape (p. ej. `row`, 0 si `radius == 0`), usar `shape.round` en los chips y `shape.radiusSmall` en themes.dart:1170, y ampliar design_tokens_test con reglas para `StadiumBorder`, `999` y `shape.radius` con suma o resta.

<a id="ds-123"></a>
**DS-123 · M · esfuerzo M · Q6.** design_tokens_test deja fuera lo más numeroso: 571 separaciones con SizedBox, 309 tamaños de icono, 86 pesos de letra y todo lib/ui.

La prueba solo mira EdgeInsets, fontSize, radios, sombras y duraciones; quedan sin control 571 `SizedBox(width|height: N)` en 61 archivos con 19 valores (incluidos 5, 7, 9, 22 y 26), 309 `size: N` con 22 valores, 86 FontWeight y 486 anchos/altos fijos, y lib/ui está excluido entero con 28 fontSize y 14 EdgeInsets literales. Cambiar la densidad o el tamaño de los iconos obliga a tocar 61 archivos, y un PR puede meter `SizedBox(height: 7)` sin que la CI avise.

- **Dónde:** `app/test/design_tokens_test.dart:12`, `ui/tokens.dart:289`, `ui/widgets.dart:129`
- **Arreglo:** Añadir OwIcon y usar OwSpace en SizedBox (o un widget Gap), ampliar la prueba con esas reglas en modo trinquete (máximo por archivo que solo puede bajar) y quitar la exclusión de lib/ui salvo tokens.dart y themes.dart.

<a id="ds-124"></a>
**DS-124 · M · esfuerzo M · Q6.** Añadir o cambiar un tema cuesta 30 colores a mano y cinco sitios sin red: registro duplicado y combinaciones de capas sin probar.

themes.dart tiene 504 literales de color: cada tema escribe los 30 campos de OwColors, incluidos los derivables (*Soft, *Line, hover, selected), y hay que darlo de alta a mano en `all`, `families`, ThemePalettes, la lista de la galería y pubspec. Ninguna prueba comprueba que `all` y `families` coincidan (`familyOf` usa firstWhere sin orElse y lanza StateError) ni las 18x18 combinaciones de colores x forma; un tema olvidado en `all` no pasa por las pruebas de contraste ni por la galería.

- **Dónde:** `ui/themes.dart:802`, `ui/themes.dart:828`, `app/integration_test/gallery_test.dart:66`
- **Arreglo:** Calcular `all` y la lista de la galería desde `families`, añadir un constructor `OwColors.derive(...)` con ~14 colores base, y probar all == variantes de families, ids únicos y contraste de pestaña activa y chips para cada colores x forma.

<a id="ds-125"></a>
**DS-125 · M · esfuerzo S · Q3.** Edición remota: si la subida falla, el aviso no dice por qué ni ofrece «Detalles».

Al fallar la subida de un archivo editado se guarda `e.failure = '$error'` pero ese texto no se enseña: la barra solo pone `remoteEditFailed(nombre)` en rojo, y el error se rehace como `StateError`, con lo que se pierde el `FileError` y no puede pasar por `fileErrorText`. Quien guarda /etc/nginx/nginx.conf y recibe un rechazo (sin permiso, disco lleno) no sabe si reintentar, cambiar permisos o si se cortó la conexión.

- **Dónde:** `sftp/remote_edit.dart:173-174`, `sftp/remote_edit.dart:200`, `sftp/sftp_view.dart:1407-1418`
- **Arreglo:** Guardar el error del trabajo (`job.error`, un FileError) en vez de su texto, mostrar `fileErrorText(l, error)` junto al nombre con un DetailsButton como en sftp_view.dart:1002, y anunciarlo con `announce`; hacerlo en el mismo cambio que los arreglos de edición remota (sftp-tuneles-snippets#2 a #4).

<a id="ds-126"></a>
**DS-126 · M · esfuerzo M · Q2.** En el teléfono los controles conservan las medidas de escritorio (28–36 px) y nada lo mide.

El tema usa `VisualDensity.compact` y `minimumSize` de 36 (28 visibles) en todas las plataformas sin consultar `touchFirst`, y las filas y botones a medida tienen alturas fijas de escritorio (32 en sesiones abiertas, 28 en la cabecera de panel y `compactButtonStyle`, 36 en menús; también app/lib/hosts/sidebar.dart:936 y app/lib/ui/page.dart:364). En un iPhone con dos paneles, tocar «cerrar panel» (28 px) acierta al control de al lado o al terminal. Falta medirlo en dispositivo: Flutter amplía la zona de toque de los botones Material, pero no la de los InkWell a medida.

- **Dónde:** `ui/themes.dart:985`, `ui/themes.dart:1065`, `tabs/pane_header.dart:126-131`
- **Arreglo:** En `materialTheme`, con `touchFirst`, usar `VisualDensity.standard` y `MaterialTapTargetSize.padded`, y un token `OwSize.row`/`OwSize.control` que valga 44 en táctil y sustituya las alturas fijas de filas y botones a medida; fijarlo con la directriz de tamaño en mobile_test.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con terminal-dart#24 de las auditorías anteriores.

<a id="ds-127"></a>
**DS-127 · M · esfuerzo S · Q6.** Announcer solo sigue terminales y túneles: SFTP, las transferencias y el bloqueo del vault cambian de estado en silencio.

Announcer escucha `tabsProvider.sessions` (solo TerminalController) y el tablero de túneles; no se anuncia que una pestaña SFTP conecta, se corta o pide algo, ni que una transferencia termina o falla (el resumen de la cola es texto y un Tooltip, sin liveRegion), ni que el vault se bloquea solo. Quien usa lector de pantalla y sube 200 archivos mientras sigue en el terminal no se entera de que la cola terminó ni de que tres fallaron hasta que vuelve y recorre la cola. Falta confirmarlo con un lector de pantalla real.

- **Dónde:** `ui/announcer.dart:63-75`, `sftp/queue_view.dart:30`, `tabs/tabs.dart:99`
- **Arreglo:** Que Announcer siga también los controladores de las pestañas SFTP (misma tabla de fases) y la cola de transferencias, con un anuncio al vaciarse («Transferencias terminadas», «N con error») y uno por fallo, y que anuncie el bloqueo del vault.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con terminal-dart#12 de las auditorías anteriores.

<a id="ds-128"></a>
**DS-128 · B · esfuerzo S · Q2.** Una credencial guardada se borra con un clic, sin confirmar ni deshacer.

La papelera de cada credencial en Ajustes › Seguridad llama a `forgetCredential` directamente, sin confirmación, «Deshacer» ni aviso. Un clic de más borra una contraseña que el usuario solo tenía guardada ahí.

- **Dónde:** `security/credentials.dart:79`, `security/credentials.dart:89`
- **Arreglo:** Usar `confirmDestructive` con el nombre de la credencial o el aviso «Eliminada · Deshacer» que ya existe en otras páginas.
- **Notas:** relacionado con DS-11 de las auditorías anteriores.

<a id="ds-129"></a>
**DS-129 · B · esfuerzo S · Q6.** Un clic conecta en Inicio; en Hosts y en la barra un clic selecciona y hace falta doble clic.

Las tarjetas de favoritos y las filas de recientes del inicio abren sesión con un clic, mientras que en la página de Hosts y en la barra lateral un clic selecciona y conectan dos. Quien hace clic en la tarjeta «web-2 [prod]» para mirarla o arrastrarla abre una sesión de producción.

- **Dónde:** `home/start_page.dart:477-478`, `hosts/hosts_page.dart:1014-1025`, `hosts/sidebar.dart:619-630`
- **Arreglo:** Una sola regla en las tres vistas (seleccionar con un clic y conectar con doble clic o ↩), o mantener el clic único del inicio solo en un botón «Conectar» visible en la tarjeta.

<a id="ds-130"></a>
**DS-130 · B · esfuerzo S · Q6.** Soltar un host en otro grupo cambia lo que hereda y el aviso no ofrece «Deshacer».

Arrastrar un host sobre la cabecera de un grupo lo mueve al instante y el aviso solo informa; el grupo de origen no se guarda. Un arrastre fallido deja el host heredando usuario, identidad y marca de otro grupo y hay que recordar de dónde venía.

- **Dónde:** `hosts/host_actions.dart:96-128`, `hosts/hosts_page.dart:465-468`
- **Arreglo:** Añadir al aviso un `SnackBarAction` «Deshacer» que llame a `moveToGroup` con el grupo anterior.

<a id="ds-131"></a>
**DS-131 · B · esfuerzo S · Q2.** Textos que dejaron de ser ciertos con el vault cifrado de la 0.4.

Seis cadenas contradicen lo que la app hace hoy: Claves dice que las claves «se quedan» en ~/.ssh y el vault solo guarda qué clave usa cada host; Identidades, que no se guardan contraseñas ni frases; la importación al vault sigue mostrando «archivo nuevo en ~/.ssh»; Registros habla del vault cifrado en futuro; hay jerga («El núcleo leerá la clave») y el alta dice «Autenticando…» mientras prepara el kit. El usuario lo lee junto a «Guardar en el vault» y claves marcadas como guardadas en el vault.

- **Dónde:** `keys/keys_page.dart:111`, `identities/identities_page.dart:122`, `keys/key_dialogs.dart:620`
- **Arreglo:** Reescribir esas cadenas en los ARB español e inglés, condicionar la intro y el prefijo de importación a `_inVault`, enlazar la nota de Registros con Ajustes › Seguridad y usar un texto de ocupado por paso.

<a id="ds-132"></a>
**DS-132 · B · esfuerzo S · Q2.** La pantalla de alta del vault no presenta sus tres opciones como alternativas del mismo nivel.

«Cifrar este vault» y «Continuar sin cifrar» van pegados; debajo hay dos párrafos de advertencia sobre una opción aún no presentada («Protección temporal…»), una casilla con otra tipografía y, al final, la tercera opción como texto gris que parece desactivado. En el primer arranque en Linux se lee la advertencia como si describiera el botón de arriba.

- **Dónde:** `security/onboarding.dart:95`, `security/onboarding.dart:120`, captura `Linux/gallery/d8-1-onboarding.png`
- **Arreglo:** Tres bloques iguales (título, una línea de consecuencia y botón) con la opción recomendada destacada y la advertencia y la casilla de Linux dentro del bloque del llavero.

<a id="ds-133"></a>
**DS-133 · B · esfuerzo M · Q2.** Ajustes › Seguridad no usa las primitivas del resto de Ajustes.

General, Terminal y Registros usan etiqueta de sección y filas con título y ayuda a la izquierda y control a la derecha; Seguridad es una columna de párrafos con otros estilos de título, un desplegable de formulario a todo el ancho, botones sueltos y una frase haciendo de etiqueta de «Bloquear ahora». El bloqueo automático, un ajuste corriente, queda perdido entre párrafos.

- **Dónde:** `security/settings.dart:76`, `security/settings.dart:138`, captura `Linux/gallery/d8-3-security.png`
- **Arreglo:** Rehacer la sección con las mismas filas y etiquetas: estado del vault, bloqueo, desbloqueo del sistema, credenciales guardadas y copias.

<a id="ds-134"></a>
**DS-134 · B · esfuerzo S · Q2.** El aviso de clave ausente enseña la referencia interna y da un consejo imposible para claves del vault o de Secure Enclave.

`keyMissingWarning` recibe la ruta cruda, así que para una clave `enclave:<id>` o `vault:<id>` que ya no existe dice «enclave:… no está en este equipo. Cópiala o cambia la ruta», cuando una clave de Secure Enclave no se puede copiar. Se ve al restaurar una copia en otro Mac.

- **Dónde:** `identities/identities_page.dart:254`, `openward-ffi/src/api/identities.rs:253`, `keys/key_picker.dart:101`
- **Arreglo:** Texto propio para referencias `enclave:` y `vault:` («crea otra o elige una distinta») sin mostrar la referencia, como hace `SshKeyLabel`.

<a id="ds-135"></a>
**DS-135 · B · esfuerzo S · Q6.** «Novedades» acumula 36 entradas y marca como nueva solo la primera, a mano.

El diálogo lista todo lo añadido desde la 0.2 y la marca «Nuevo» es un `true` fijo en la primera entrada, no se calcula con `seenNews` como dice el comentario. Quien pasa de la 0.3.4 a la 0.4.0-beta.4 ve el vault cifrado, el kit y las copias sin marca entre 30 entradas antiguas.

- **Dónde:** `welcome/whats_new.dart:50`, `welcome/whats_new.dart:206`, captura `Linux/37-whats-new.png`
- **Arreglo:** Dar a cada entrada la versión en que llegó, marcar las posteriores a `seenNews`, mostrarlas primero y plegar el resto tras «Ver todo».

<a id="ds-136"></a>
**DS-136 · B · esfuerzo S · Q6.** En la revisión de un snippet con broadcast, dos paneles del mismo host no se distinguen.

La tabla de destinos usa `displayTitle` sin el número de panel: dos terminales locales salen como «Local» y «Local» y dos paneles de `db-primary` con la misma etiqueta y dirección. Con broadcast en tres de cuatro paneles no se sabe cuál queda fuera.

- **Dónde:** `snippets/snippets.dart:80-85`, captura `Linux/34-snippet-broadcast.png`
- **Arreglo:** Usar en la revisión el mismo nombre que la cabecera del panel (con su número) y, si se repite, añadir la posición («panel 2 de 4»).

<a id="ds-137"></a>
**DS-137 · B · esfuerzo S · Q4.** En la tarjeta de reconexión, la nota del nodo se corta en español («sin respue…»).

Cada nodo del camino mide 84 px y su nombre y su nota van en una línea con elipsis; «sin respuesta» en monoespaciada a 12 no cabe, y los nombres de host largos tampoco. Al perderse la conexión se corta justo el dato que explica el estado.

- **Dónde:** `tabs/connection_motion.dart:98-99`, `tabs/connection_motion.dart:160-166`, captura `Linux/82-lost.png`
- **Arreglo:** Permitir dos líneas centradas en la nota o ensanchar el nodo según el texto con un máximo, repasando los textos más largos de cada idioma.

<a id="ds-138"></a>
**DS-138 · B · esfuerzo S · Q6.** Editor de hosts: el origen de un valor heredado se corta («Sin valor: lo decide la con…») y no se puede leer entero.

En las filas heredadas el texto del origen va en una línea con elipsis y el tooltip muestra otro texto; «Sin valor: lo decide la conexión» se corta incluso a 1920 px y «Del grupo <nombre largo>» se cortará igual. Se ve en «Claves», «Colores del terminal» y «Snippet al conectar».

- **Dónde:** `hosts/editor/rows.dart:197-208`, `l10n/app_es.arb:1352`, captura `Linux/5b-host-editor-advanced.png`
- **Arreglo:** Dos líneas para el origen o un texto más corto («Lo decide la conexión»), con el origen completo en el tooltip.

<a id="ds-139"></a>
**DS-139 · B · esfuerzo S · Q6.** Barra lateral: el resumen de «Hosts» sale cortado en Linux y Windows porque el atajo tiene preferencia.

En la entrada «Hosts» el atajo se muestra siempre que cabe junto al título, sin contar el resumen, al revés de lo que dice el comentario del código. Con «Ctrl+Mayús+H» y la barra a su ancho de serie el resumen queda como «4 · 1 …»; en macOS («⌘⇧H») cabe.

- **Dónde:** `hosts/sidebar.dart:1090-1101`, `hosts/sidebar.dart:1112-1123`, captura `Linux/97b-hosts-page.png`
- **Arreglo:** Contar el ancho del resumen en `rest` (el atajo solo si caben los dos) o quitar el atajo de la fila, que ya está en el tooltip.

<a id="ds-140"></a>
**DS-140 · B · esfuerzo S · Q6.** La barra de búsqueda mide 380 px fijos y se corta en paneles estrechos.

La barra se coloca con `Positioned(top: 8, right: 12)` y ancho fijo de 380 px, así que en un panel de menos de unos 392 px sobresale por la izquierda y se recorta. Con tres paneles en columna de unos 280 px solo se ven el contador y las flechas, no el texto que se teclea.

- **Dónde:** `tabs/find_bar.dart:83`, `tabs/session_view.dart:582-583`, `tabs/session_view.dart:355`
- **Arreglo:** Dar también `left: 12` con `ConstrainedBox(maxWidth: 380)` alineado a la derecha y ocultar el contador por debajo de cierto ancho.

<a id="ds-141"></a>
**DS-141 · B · esfuerzo S · Q6.** Inicio: tarjetas de favoritos de distinta altura y pie de atajos fijo que en ventana pequeña deja «Recientes» sin sitio.

Solo las tarjetas con marca de entorno añaden la fila de la etiqueta, así que en el mismo `Wrap` unas quedan más bajas que otras (la página de Hosts sí reserva esa línea). El pie de atajos está fuera del scroll y en una ventana de 1170×780 ocupa tres líneas, dejando de «Recientes» la cabecera y media fila.

- **Dónde:** `home/start_page.dart:864`, `home/start_page.dart:696-716`, captura `Linux/91c-start-small.png`
- **Arreglo:** Reservar la línea de la marca en todas las tarjetas y, en ventanas bajas, dejar en el pie solo «todos los atajos» o meterlo dentro del scroll.

<a id="ds-142"></a>
**DS-142 · B · esfuerzo S · Q6.** Las marcas de entorno propias no se pueden reutilizar: hay que reescribirlas en cada host o grupo.

El selector de entorno ofrece «ninguno», las cuatro marcas de serie, la del propio elemento y «Otro…», pero no las marcas propias creadas en otros hosts o grupos. Repetir nombre, abreviatura y color a mano produce marcas casi iguales que el filtro de Hosts junta o separa solo por el nombre.

- **Dónde:** `hosts/editor/environment_fields.dart:27-37`, `hosts/editor/environment_fields.dart:111-122`, `hosts/hosts_page.dart:355-357`
- **Arreglo:** Añadir a las opciones las marcas propias ya existentes en la biblioteca y avisar al crear una con el nombre de otra y distinto color.

<a id="ds-143"></a>
**DS-143 · B · esfuerzo S · Q6.** Al arrastrar un divisor se iluminan todos los divisores de la pestaña.

El estado de redimensionado es un único booleano de la pestaña y cada divisor se resalta si está bajo el puntero o si ese booleano está activo. Con cuatro paneles en rejilla, arrastrar el divisor vertical enciende también los dos horizontales y no se distingue cuál se mueve.

- **Dónde:** `tabs/session_view.dart:243`, `tabs/panes.dart:74-75`, `tabs/panes.dart:228-232`
- **Arreglo:** Guardar qué división se arrastra (`PaneSplit? resizingSplit`) y resaltar solo esa.

<a id="ds-144"></a>
**DS-144 · B · esfuerzo S · Q6.** La pista del socket del agente en Identidades es la ruta de macOS en todos los sistemas.

El campo «otro socket» del editor de identidades lleva fija la pista `~/Library/Group Containers/…/agent.sock`, mientras el editor de hosts ya usa `agentSocketExample`, que cambia por sistema. En Windows o Linux sugiere una ruta que no puede existir.

- **Dónde:** `identities/identity_editor.dart:362`, `hosts/editor/form.dart:14`
- **Arreglo:** Usar `agentSocketExample` también en identity_editor.dart.
- **Notas:** relacionado con DS-22 de las auditorías anteriores.

<a id="ds-145"></a>
**DS-145 · B · esfuerzo M · Q6.** Mezcla de inglés y jerga en textos visibles: «vault», «Broadcast», «banner», «host chaining», «poscuántico».

La primera pantalla dice «Protege tu vault» y la de bloqueo «Vault bloqueado» sin explicar el término; el editor habla del «banner del servidor», la importación de «host chaining» y la barra de estado enseña «poscuántico» sin contexto. Destacan frente al español llano del resto, y quien no ha usado un gestor de secretos no sabe qué va a cifrar.

- **Dónde:** `l10n/app_es.arb:4065`, `l10n/app_es.arb:3028`, captura `macOS/gallery/d8-1-onboarding.png`
- **Arreglo:** Fijar un glosario y aplicarlo en el arb: definir o traducir «vault», «banner» → «mensaje de bienvenida del servidor», quitar «(host chaining)» y dar tooltip a «poscuántico»; decidir si «Broadcast» y «Snippets» son nombres de función.

<a id="ds-146"></a>
**DS-146 · B · esfuerzo S · Q6.** La misma acción se llama «Nuevo host», «Guardar un host nuevo» y «host nuevo» según la pantalla.

Los botones de Inicio, Hosts y la barra dicen «Nuevo host»; la paleta, el menú, «Para empezar» y la hoja de atajos dicen «Guardar un host nuevo», y el pie de Inicio «host nuevo». En la paleta el resultado suena a guardar una sesión abierta (existe además «Guardar como host») y se duda de si es lo mismo.

- **Dónde:** `palette/command_palette.dart:305`, `window/menu_bar.dart:179`, captura `Linux/72-palette.png`
- **Arreglo:** Usar «Nuevo host» en paleta, menú, atajos y «Para empezar», retirar `saveNewHost` y poner «nuevo host» en el pie de Inicio.

<a id="ds-147"></a>
**DS-147 · B · esfuerzo S · Q6.** Recién importados, la lista de Hosts son tres columnas de «—» y las tarjetas muestran «sin marca» y una raya sin etiqueta.

Tras el primer uso, Sistema, Entorno y Última conexión están vacíos en todos los hosts y se pintan como «—» (12 rayas en 4 filas, más de la mitad del ancho), sin explicar que se rellenan al conectar. En tarjetas aparece «sin marca» (jerga para «sin entorno») y una «—» suelta que es la última conexión.

- **Dónde:** `hosts/hosts_page.dart:1189-1192`, `hosts/hosts_page.dart:1332-1339`, captura `Linux/1-hosts.png`
- **Arreglo:** Ocultar Sistema y Entorno mientras ningún host tenga valor, escribir «nunca» en Última conexión y no pintar nada en la tarjeta si no hay entorno ni última conexión.

<a id="ds-148"></a>
**DS-148 · B · esfuerzo S · Q4.** Información de la conexión: falta el usuario, «Tiempo» no dice de qué y el título repite el destino.

El diálogo se titula con el nombre de la sesión y la fila «Destino» repite solo el host; no aparece con qué usuario se entró, y «Tiempo: 76 ms» es lo que tardó en conectar pero se lee como latencia actual. Quien tiene varias identidades no puede confirmar con qué usuario está en producción.

- **Dónde:** `tabs/connection_panels.dart:619-623`, `tabs/connection_panels.dart:697`, captura `Linux/7-connection-info.png`
- **Arreglo:** Mostrar «Destino» como usuario@host:puerto, renombrar la última fila a «Tardó en conectar» y poner la latencia, si se mide, en una fila aparte.

<a id="ds-149"></a>
**DS-149 · B · esfuerzo S · Q4.** Clave de host cambiada: el mismo aviso aparece a la vez en tres sitios y el de la barra de estado se corta.

Con el diálogo de revisión abierto, detrás asoma la tarjeta roja del panel con trozos de texto y de huella cortados, y la barra de estado repite el mensaje entero con la huella, truncado. Es ruido (fragmentos de otra huella a la vista) justo cuando hay que comparar huellas con cuidado.

- **Dónde:** `tabs/connection_panels.dart:383`, `tabs/connection_panels.dart:598-609`, captura `Linux/6-host-key-changed.png`
- **Arreglo:** Ocultar la tarjeta del panel mientras el diálogo está abierto y dejar en la barra de estado un texto corto sin huella («Clave de host cambiada · Revisar»).

<a id="ds-150"></a>
**DS-150 · B · esfuerzo S · Q4.** El aviso «no responde» tapa la primera línea del terminal y repite lo que ya dice la barra de estado.

Cuando el servidor deja de contestar aparece una píldora flotante arriba a la derecha sobre el texto del terminal, a la vez que la barra de estado dice «Sin respuesta · comprobando…» y la pestaña cambia de color. La píldora cubre el final de la primera fila mientras dura el corte y no se puede cerrar.

- **Dónde:** `tabs/connection_motion.dart:371-410`, captura `Linux/81-not-responding.png`
- **Arreglo:** Llevar el contador de segundos a la barra de estado y dejar sobre el terminal solo la línea fina superior (StalledBar), o sacar la píldora del área de texto y permitir cerrarla.

<a id="ds-151"></a>
**DS-151 · B · esfuerzo S · Q3.** SFTP: la ruta del panel se corta por el principio sin ninguna señal («mp / openward-ui-… / work»).

Las migas van en un desplazamiento horizontal invertido que enseña el final; cuando no caben, el principio queda recortado a media palabra, sin puntos suspensivos ni degradado, y nada indica que se puede desplazar. No se sabe si la carpeta es «mp» o «tmp» ni que hay más niveles por encima.

- **Dónde:** `sftp/sftp_view.dart:786-808`, captura `Linux/19-sftp.png`
- **Arreglo:** Cuando la ruta no quepa, sustituir los niveles iniciales por una miga «…» con menú de los ocultos (o un degradado a la izquierda) y dar a la fila un tooltip con la ruta completa.

<a id="ds-152"></a>
**DS-152 · B · esfuerzo S · Q6.** Hosts conocidos: el tercer segmento del filtro lleva la ruta entera del archivo y se parte en dos líneas.

El filtro es «Todas · 2 | OpenWard · 1 | <ruta del known_hosts> · 1»; con una ruta larga el tercer segmento salta a dos líneas, queda alineado a la izquierda y el control crece en altura. La ruta ya está escrita en la introducción de la página.

- **Dónde:** `known_hosts/known_hosts_page.dart:195-209`, captura `Linux/35-known-hosts.png`
- **Arreglo:** Rotular el segmento «Archivo del sistema · 1» (o «known_hosts · 1») y dejar la ruta completa en la introducción y en un tooltip.

<a id="ds-153"></a>
**DS-153 · B · esfuerzo S · Q4.** Registros: «Guardado» parece la acción principal del visor, y la cabecera de la lista queda descuadrada.

En el visor, un registro ya guardado muestra un botón lleno de acento «★ Guardado», más destacado que «Exportar…», que al pulsarlo abre la edición de la nota: un estado pintado como acción principal. En la lista, el contador se lee «1 · 723 B de 1,0 GB…» con un separador colgando y «Ajustes de registros» no llega al margen derecho.

- **Dónde:** `logs/log_viewer.dart:539-545`, `logs/logs_page.dart:211-230`, captura `Linux/102-log-viewer.png`
- **Arreglo:** Pintar el estado guardado como botón con borde o insignia y dejar «Editar la nota» como única vía de edición; en la cabecera, un solo texto «1 registro · 723 B de 1,0 GB · se guardan 30 días» y el botón alineado al margen.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-154"></a>
**DS-154 · B · esfuerzo S · Q6.** Los diálogos no comparten cabecera: unos con icono y título centrados, otros con título a la izquierda.

«Permisos de hola.txt» y «La clave ha cambiado» llevan icono grande y título centrado; «Ya existe en bastion», «Nueva clave», la importación y la información de conexión, título a la izquierda sin icono. El icono centrado no distingue gravedad: el diálogo rutinario de permisos se parece al aviso de posible ataque.

- **Dónde:** `tabs/connection_panels.dart:652`, captura `Linux/21-sftp-permissions.png`, captura `Linux/6-host-key-changed.png`
- **Arreglo:** Fijar la regla en el widget común de diálogo (título a la izquierda siempre; icono con color solo en avisos de peligro o seguridad) y aplicarla al diálogo de permisos.

<a id="ds-155"></a>
**DS-155 · B · esfuerzo S · Q6.** Pares de color que theme_test no cubre y que fallan en varios temas: danger y warn sobre fila elegida, sutil sobre accentSoft, acento sobre selected.

danger y warn se usan como texto de 12 px pero la prueba solo cubre danger sobre dangerSoft/raised y warn como marca a 3:1; danger/selected falla en 7 temas (Dracula 3.62), warn/selected en 4 (Berenjena claro 3.92), warn/sunken en Catppuccin Latte (4.29), textSubtle/accentSoft en Grafito (4.04) y accent/selected, el punto de «conectado» sobre fila elegida, en Berenjena oscuro (2.84). Falta confirmar qué pares se pintan de verdad en pantalla.

- **Dónde:** `app/test/theme_test.dart:28`, `ui/widgets.dart:36`, `hosts/editor/settings_fields.dart:597`
- **Arreglo:** Confirmar con un grep por pantalla qué pares se pintan, añadirlos a theme_test (danger y warn sobre selected, hover y sunken; accent/selected y accent/hover a 3:1) y ajustar los pocos temas que caen.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-156"></a>
**DS-156 · B · esfuerzo S · Q6.** En Búnker la tecla ↩ de las ayudas sale como un emoji azul: los temas con letra propia no tienen letra de respaldo.

KeyCap y monoStyle fijan solo `fontFamily`; Share Tech Mono (Búnker) no trae el glifo ↩ y, sin `fontFamilyFallback`, el motor cae en la letra de emoji del sistema. En macOS el pie de Hosts muestra un cuadro azul en lugar de la tecla Intro; falta mirar Linux y Windows, donde el respaldo es otro.

- **Dónde:** `ui/widgets.dart:208`, `ui/themes.dart:490`, captura `macOS/gallery/bunker-oscuro-2b-hosts.png`
- **Arreglo:** Dar a OwFonts una lista `monoFallback` (JetBrains Mono empaquetada y luego platformMono) y ponerla como `fontFamilyFallback` en KeyCap._style y monoStyle, y lo equivalente en ThemeData para la letra de interfaz.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-157"></a>
**DS-157 · B · esfuerzo S · Q6.** El botón compacto existe en lib/ui pero se rehace a mano en al menos ocho sitios, con tres alturas y dos tamaños de letra.

`compactButtonStyle` (28 px, letra de 12) solo se usa 5 veces en 2 archivos; el resto de botones de fila son `styleFrom` locales de 28, 30 y 38 px, unos con letra de 12 y otros de 13 (27 styleFrom en 20 archivos). En la misma ventana «Reintentar» de la cola SFTP mide 28 px y el botón de cabecera del panel 30.

- **Dónde:** `ui/page.dart:356`, `sftp/queue_view.dart:100`, `sftp/sftp_view.dart:1204`
- **Arreglo:** Crear un OwCompactButton (outlined, filled, accent) con una sola altura y letra, sustituir los ocho sitios y añadir a design_tokens_test una regla para `minimumSize: const Size(` fuera de lib/ui.

<a id="ds-158"></a>
**DS-158 · B · esfuerzo M · Q6.** Diálogos de una línea, buscadores y estados vacíos duplicados fuera de lib/ui, cada uno con su ancho y su borde.

`askText` ya pide una línea, pero `_RenameDialog` (espacios de trabajo) y `_NameDialog` (SFTP) son copias con anchos propios (360, 380, 400, 420) y solo el de SFTP valida: el de espacios acepta un nombre vacío con Intro. El buscador de la barra lateral rehace los bordes con `c.border` (1.1-1.7:1) en vez de `c.control` y su estado vacío repite OwEmptyState con otros tamaños; hay 36 AlertDialog directos frente a 23 llamadas a askText/confirmAction.

- **Dónde:** `ui/confirm.dart:90`, `workspaces/workspaces_page.dart:400`, `hosts/sidebar.dart:1214`
- **Arreglo:** Ampliar `askText` con `validate`, `selection` y `fieldKey` y borrar los dos diálogos copiados, fijar dos anchos de diálogo en lib/ui y dar variantes de barra a OwFilterField y compacta a OwEmptyState para usarlas en sidebar.dart.

<a id="ds-159"></a>
**DS-159 · B · esfuerzo S · Q6.** No hay componente de «ocupado»: 23 indicadores de progreso montados a mano y ningún botón con estado de carga.

Cada pantalla envuelve un CircularProgressIndicator en un SizedBox.square de 14 o 16 con strokeWidth 2 o 3 y decide por su cuenta si el botón se deshabilita, cambia de texto o ambas cosas. «Crear clave» muestra una rueda de 14 px dentro del botón, «Instalando clave» una de 16 en fila aparte y otras acciones largas nada.

- **Dónde:** `keys/key_dialogs.dart:451`, `keys/key_dialogs.dart:912`, `ui/widgets.dart:270`
- **Arreglo:** Añadir `OwSpinner({size})` con dos tamaños y un OwBusyButton que deshabilite, mantenga el ancho y anuncie el estado, y sustituir los usos al tocar cada pantalla.

<a id="ds-160"></a>
**DS-160 · B · esfuerzo S · Q6.** Huecos y contradicciones en los propios tokens: tamaños de texto sin nombre, dos esperas de tooltip y colores sueltos que duplican a los del tema.

OwText solo nombra 12, 13, 15 y 17 mientras el tema usa además 14, 16, 20 y 24; el tooltip por defecto espera 500 ms y `OwMotion.hint` dice 600; session_view recalcula la tinta sobre warn existiendo `c.onWarn`; el resaltado de búsqueda del terminal es ámbar fijo en todos los temas y `OwElevation.card` lleva un tinte cálido pensado para Papel. Quien añade un título de 20 px no tiene token y la prueba le rechaza el literal.

- **Dónde:** `ui/tokens.dart:314`, `ui/themes.dart:1165`, `terminal/renderer.dart:379`
- **Arreglo:** Completar OwText (14, 16, 20, 24) y usarlo en materialTheme, poner `OwMotion.hint` en themes.dart:1165, usar `c.onWarn` en session_view, llevar los colores de coincidencia de búsqueda al tema con prueba de contraste y derivar la sombra de card de `c.scrim`.

<a id="ds-161"></a>
**DS-161 · B · esfuerzo S · Q2.** El PDF del kit de recuperación trae el español sin tildes ni eñes.

El documento que el usuario imprime para recuperar su vault lleva el español en ASCII («Kit de recuperacion», «sin contrasena», «tambien», «codigo») y sale siempre en los dos idiomas, sea cual sea el de la app. Es el único papel que se conserva de OpenWard.

- **Dónde:** `openward-app/src/security/recovery_document.rs:36`, `openward-app/src/security/recovery_document.rs:104`, `openward-app/src/security/recovery_document.rs:146`
- **Arreglo:** Declarar la fuente con `/Encoding /WinAnsiEncoding` y escribir las cadenas en Latin-1 con escapes octales para á, é, í, ó, ú y ñ (sin incrustar fuente), y emitir solo el idioma de la interfaz, que la app pasa al núcleo.

<a id="ds-162"></a>
**DS-162 · B · esfuerzo S · Q6.** El ajuste de «aumentar contraste» del sistema no activa los temas de alto contraste que la app ya tiene.

Existen los temas `contraste-oscuro` y `contraste-claro`, pero MaterialApp no define `highContrastTheme` ni `highContrastDarkTheme` y nada lee `MediaQuery.highContrast`: hay que saber que existen y elegirlos a mano en Ajustes › Apariencia. Quien tiene el contraste alto activado en Windows o iOS abre la app en Grafito normal; falta comprobar en cada plataforma que el ajuste del sistema llega a Flutter.

- **Dónde:** `app.dart:41-48`, `ui/themes.dart:246`, `ui/themes.dart:285`
- **Arreglo:** Con el tema en «Sistema» o sin elección expresa, pasar `highContrastTheme: materialTheme(contraste-claro)` y `highContrastDarkTheme: materialTheme(contraste-oscuro)`, y decirlo en la página de apariencia.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-163"></a>
**DS-163 · B · esfuerzo S · Q6.** Los divisores de paneles y el borde de la barra lateral solo se mueven arrastrando.

El tamaño de un panel solo cambia con `onPanUpdate` sobre el divisor y el ancho de la barra lateral con `onHorizontalDragUpdate` sobre una franja de 5 px; con teclado solo existen «igualar» y «maximizar», y ningún tirador tiene Semantics. Quien no puede arrastrar no puede dar más sitio a un panel que al otro.

- **Dónde:** `tabs/session_view.dart:254-264`, `home.dart:652-657`
- **Arreglo:** Añadir las órdenes «Agrandar panel» y «Encoger panel» (paso del 5 %) en atajos, paleta y menú «Ver», que llamen a `panes.resize` sobre el divisor del panel activo, y `Semantics(slider: true, onIncrease/onDecrease)` en el divisor y en el borde de la barra.
- **Notas:** relacionado con pestanas#23 de las auditorías anteriores.

<a id="ds-164"></a>
**DS-164 · B · esfuerzo S · Q6.** macOS: el aviso de permiso de red local solo existe en inglés.

`NSLocalNetworkUsageDescription` está en Info.plist en inglés y en app/macos/Runner solo hay Base.lproj, sin InfoPlist.strings por idioma, mientras que iOS sí lo tiene en es.lproj y en.lproj. Con macOS en español, la primera conexión a un equipo de la red local muestra la pregunta del sistema en inglés, aunque la app remite luego a ese permiso en español (`netUnreachableMac`). Falta verlo en un macOS en español.

- **Dónde:** `app/macos/Runner/Info.plist:25-26`, `tabs/messages.dart:71`
- **Arreglo:** Añadir app/macos/Runner/es.lproj/InfoPlist.strings y en.lproj/InfoPlist.strings con esa clave, como en iOS, y registrarlos en el proyecto de Xcode.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ds-165"></a>
**DS-165 · B · esfuerzo S · Q6.** Fechas y horas con patrón fijo y sin región: el inglés sale con orden español y siempre en 24 h.

Las fechas se componen con patrones literales («d MMM», «EEEE d MMM y», «EEEE d») y la hora con `DateFormat.Hm` usando `l.localeName`, que solo es `es` o `en`, así que la región del sistema se pierde; una hora se formatea a mano con `padLeft` (app/lib/sftp/sftp_view.dart:1385-1387) y los decimales siguen el idioma y no la región. Con el sistema en en_US, Registros muestra «Monday 26» y «26 Oct, 16:05» en vez de «Monday, Oct 26» y «4:05 PM».

- **Dónde:** `sftp/format.dart:37-41`, `logs/logs.dart:121-130`, `app.dart:85-89`
- **Arreglo:** Usar esqueletos (`DateFormat.MMMd`, `.yMMMd`, `.MMMEd`, `.jm`) con el locale completo del sistema cuando su idioma coincide con el de la interfaz, a través de un único `formatLocale(context)`, y sustituir el `padLeft` de sftp_view por ese formateador.

<a id="ds-166"></a>
**DS-166 · B · esfuerzo S · Q6.** Algunas frases se montan pegando trozos traducidos y pasando a minúsculas a mano.

Unos pocos casos rompen la regla que cumple el resto de la app: «{texto} {nombre}» pegado con un espacio, dos mitades de frase unidas (`logsHits` + `logsHitsIn`) y `l.logsToday.toLowerCase()`, `l.close.toLowerCase()` o `l.open.toLowerCase()` para reutilizar una etiqueta dentro de otra frase (también en app/lib/logs/logs.dart:150-152, app/lib/snippets/palette.dart:200 y app/lib/palette/command_palette.dart:849 y :869). Funciona en español e inglés, pero un tercer idioma con otro orden o con mayúsculas con significado (alemán) no podría traducirlo bien.

- **Dónde:** `terminal/paste.dart:39`, `logs/logs_page.dart:273`, `palette/command_palette.dart:849`
- **Arreglo:** Una clave con placeholders por frase (`historyReviewTo(name)`, `logsHitsInSessions(total, sessions)`, `todayAtLower(time)`) y claves propias para las pistas de tecla, más una comprobación en test/l10n_test.dart que falle ante `l.x.toLowerCase()`.

## MV · Móvil: Android e iOS

<a id="mv-101"></a>
**MV-101 · A · esfuerzo S · Q1.** SessionKeeper solo existe en la estructura de teléfono: tabletas y teléfono en horizontal se quedan sin servicio en primer plano, y el aviso puede quedarse colgado.

El widget que comunica al sistema cuántas sesiones hay (canal openward/sessions) solo se monta en `_compact()` (ancho < 720): en tabletas, y en sesiones abiertas con el teléfono ya en horizontal, Android no arranca SessionService e iOS no recibe el recuento ni pide tiempo de fondo, así que las sesiones caen al cambiar de app. Al volver a vertical el estado nace con `_told = 0` y, si las sesiones se cerraron en horizontal, nunca se envía el 0: la notificación «N sesiones abiertas» sigue hasta matar la app. Cuánto tarda el sistema en congelar el proceso depende del dispositivo.

- **Dónde:** `home.dart:605`, `window/mobile_shell.dart:261-293`, `app/android/app/src/main/kotlin/dev/openward/openward/SessionService.kt:32-51`
- **Arreglo:** Subir SessionKeeper por encima de la bifurcación de estructuras (envolver Home cuando `Device.mobile`) para que su estado sobreviva a los giros, e inicializar `_told` a -1 para que siempre se envíe el primer valor y se corrija un servicio huérfano.
- **Notas:** segunda lectura: confirmado.

<a id="mv-102"></a>
**MV-102 · A · esfuerzo S · Q1.** iOS: el Retorno del teclado en pantalla puede enviar dos Intros (pendiente de probar en simulador).

Fuera de Android el cliente de texto se abre como `multiline` + `newline`; `performAction` envía `Hid.enter` y `updateEditingValue` envía lo tecleado sin filtrar saltos, que el núcleo convierte en otro Intro. Si el motor de Flutter en iOS avisa de la acción y además inserta el salto, cada Retorno son dos Intros y el segundo contesta por defecto a la siguiente pregunta (`apt`, `rm -i`); no está verificado: probar con `cat -A` en el simulador sin teclado físico y contar los `$`; si sale uno, el hallazgo se descarta.

- **Dónde:** `terminal/terminal_pane.dart:703-708`, `terminal/terminal_pane.dart:753-777`, `openward-ghostty/src/engine/input.rs:288-289`
- **Arreglo:** Tras confirmar en el simulador, dejar una sola vía (`TextInputAction.send`/`done` como en Android, o descartar «\n»/«\r» en `updateEditingValue`) y fijarlo con una prueba de widget que entregue el salto y `performAction(newline)` y cuente un único Intro.
- **Notas:** segunda lectura: no se puede confirmar sin ejecutar; a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-103"></a>
**MV-103 · M · esfuerzo S · Q2.** iOS: si el dispositivo se bloquea con la app ya suspendida, el vault puede seguir abierto al volver.

El bloqueo del vault en iOS depende solo de `protectedDataWillBecomeUnavailableNotification`, que una app suspendida no recibe, y al volver a primer plano no se comprueba nada; movil.md afirma que el vault se bloquea con el dispositivo (en Android SCREEN_OFF sí lo cubre). Quien abra después la app en el teléfono desbloqueado encuentra el vault abierto sin Face ID ni contraseña si el proceso seguía en memoria; falta verificarlo en un iPhone.

- **Dónde:** `app/ios/Runner/AppDelegate.swift:25-28`, `app/ios/Runner/AppDelegate.swift:78-81`, `app/ios/Runner/AppDelegate.swift:99-105`
- **Arreglo:** Guardar la hora al entrar en segundo plano y, al volver, enviar «suspend» antes de quitar la portada si pasó el intervalo de autobloqueo (o bloquear al pasar a segundo plano cuando no hay sesiones).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-104"></a>
**MV-104 · M · esfuerzo S · Q2.** En táctil, un toque abre el enlace sin enseñar antes adónde lleva.

En escritorio el destino real se ve antes de abrir (`LinkTarget` con ⌘/Ctrl), pero en táctil `_touchUp` llama a `linkAt` y abre directamente con `openTerminalLink`, sin mostrar la URL ni usar `linkMisleads`. Un enlace OSC 8 con texto «panel.empresa.com» que apunta a otro dominio se abre en el navegador con un toque que solo pretendía sacar el teclado.

- **Dónde:** `terminal/terminal_pane.dart:1011-1016`, `terminal/terminal_pane.dart:1072-1080`, `terminal/links.dart:13-36`
- **Arreglo:** En táctil, el toque sobre un enlace abre una hoja con la URL real (`visibleName` y aviso de `linkMisleads`) y botones Abrir y Copiar; añadir prueba de widget con un enlace OSC 8 engañoso.
- **Notas:** relacionado con TE-3, TM-7 de las auditorías anteriores.

<a id="mv-105"></a>
**MV-105 · M · esfuerzo S · Q2.** Android en release: R8 puede renombrar VaultKeystore y quitar sus métodos, a los que solo se llama por JNI, y no hay reglas keep.

El tipo release no declara minificación ni `proguardFiles` y no hay ningún `.pro` ni `@Keep`; `create`/`read`/`remove` solo se invocan por nombre desde Rust, así que en release `find_class` fallaría y el llavero y la huella darían «no disponible» (degradación tolerada por JNI_OnLoad, no necesariamente cuelgue). Es un bloqueante latente de la primera build de release (la CI solo construye `--debug`); que R8 actúe por defecto hay que comprobarlo con `flutter build apk --release` e inspección del dex.

- **Dónde:** `app/android/app/build.gradle.kts:37-43`, `app/android/app/src/main/kotlin/dev/openward/openward/VaultKeystore.kt:73-137`, `openward-app/src/security/android.rs:19`
- **Arreglo:** Añadir `proguard-rules.pro` con `-keep class dev.openward.openward.VaultKeystore { *; }` (o `@Keep`) referenciado en release, y un `flutter build apk --release` en la CI que compruebe que la clase y sus tres métodos siguen en el dex.
- **Notas:** segunda lectura: confirmado en parte, redactado según la corrección; a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-106"></a>
**MV-106 · M · esfuerzo M · Q2.** El servicio en primer plano cuenta pestañas de terminal, no trabajo vivo: ignora SFTP y túneles y sigue contando sesiones ya terminadas.

El número que se envía al sistema sale de `TabsState.sessions`, que solo recorre `SessionTab` sin mirar su fase y solo se recalcula al cambiar la lista de pestañas: con solo una pestaña SFTP subiendo un archivo grande no hay servicio en Android ni tiempo de fondo en iOS y la transferencia puede quedar a medias al cambiar de app. Al revés, una pestaña con «No se pudo conectar» o «conexión cerrada» mantiene el servicio y la notificación durante horas; queda por comprobar si los túneles viven sin pestaña de sesión.

- **Dónde:** `window/mobile_shell.dart:277-281`, `tabs/tabs.dart:98-100`, `app/ios/Runner/AppDelegate.swift:92-96`
- **Arreglo:** Calcular el «trabajo vivo» en un solo sitio (sesiones conectando, conectadas o reconectando + pestañas SFTP con transferencias en curso + túneles activos), recalcularlo al cambiar la fase de los controladores y usarlo aquí y en el aviso de cierre.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-107"></a>
**MV-107 · M · esfuerzo S · Q2.** Android 9 a 11: Atrás en la pantalla principal cierra la actividad y las sesiones sin aviso.

No hay `PopScope` en la pantalla principal y el aviso de salida vive en `onExitRequested`, que Android no invoca; en Android 12+ Atrás manda la tarea al fondo, pero en 9-11 (minSdk 28) termina la actividad, para SessionService y destruye el motor con sus sesiones. Con una sesión SSH abierta, dos pulsaciones de Atrás (una para el teclado, otra por costumbre) pierden la sesión sin pregunta; falta comprobarlo en un emulador de Android 10.

- **Dónde:** `app/android/app/src/main/kotlin/dev/openward/openward/MainActivity.kt:111-115`, `home.dart:105-112`, `app/android/app/build.gradle.kts:22`
- **Arreglo:** Envolver `_compact` en `PopScope(canPop: false)` cuando haya trabajo vivo y, en `onPopInvokedWithResult`, llamar a `moveTaskToBack(true)` mediante un método nuevo del canal openward/sessions.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-108"></a>
**MV-108 · M · esfuerzo S · Q2.** Un teléfono en horizontal pasa a la ventana de escritorio: sin barra de teclas, en unos 360 dp de alto.

`compactLayout` decide por el ancho (< 720) y ni el manifiesto ni Info.plist bloquean la orientación: al girar un teléfono (780-930 dp de ancho) se cambia a la estructura de escritorio, pensada para un mínimo de 760x480, en ~800x360, y desaparece la KeyBar, que solo se pinta en `_compact`. Quien gira para ver líneas más largas se queda con pocas filas de terminal y sin Esc, Tab, Ctrl ni flechas; movil.md solo prevé la ventana de escritorio para tabletas anchas.

- **Dónde:** `core/platform.dart:80-81`, `home.dart:627-628`, `app/ios/Runner/Info.plist:64-69`
- **Arreglo:** Decidir por el lado corto (`MediaQuery.sizeOf(context).shortestSide < 600`), mostrar la KeyBar siempre que `Device.mobile` tenga una sesión delante y añadir a mobile_test.dart un caso de 800x360.

<a id="mv-109"></a>
**MV-109 · M · esfuerzo S · Q2.** El Ctrl fijo de la barra de teclas se pierde con cualquier tecla que no sea una letra.

`_withSticky` gasta el modificador (`stickyMods.take()`) y solo sabe convertir a-z (`hidForChar`): con Ctrl y cualquier otro carácter se escribe el carácter suelto y el Ctrl se apaga sin hacer nada. En el teléfono no se puede enviar Ctrl+] (salir de telnet), Ctrl+\ (SIGQUIT), Ctrl+_ (deshacer en nano), Ctrl+espacio o Ctrl+@ (marca de Emacs, prefijo de tmux) ni Ctrl+[.

- **Dónde:** `terminal/terminal_pane.dart:896-916`, `terminal/terminal_pane.dart:755-758`, `terminal/keys.dart:133-137`
- **Arreglo:** Añadir la tabla de control clásica para `@ [ \ ] ^ _ ?`, espacio y dígitos equivalentes, no gastar el modificador si no hay traducción, y sacar `_withSticky` a una función pura con pruebas.

<a id="mv-110"></a>
**MV-110 · M · esfuerzo S · Q2.** Barra de teclas: la repetición de las flechas puede quedarse pegada y tarda unos 850 ms en arrancar.

La repetición es un bucle `while (_repeating && mounted)` que solo se apaga en `onLongPressEnd`: si el sistema cancela el toque con la pulsación larga ya reconocida (gesto desde el borde inferior, una llamada, cambio de app), sigue enviando la flecha cada 60 ms con vibración hasta otra pulsación larga o salir de la sesión. Además la primera flecha al mantener sale a los ~850 ms (500 de pulsación larga + 350 de espera); la cancelación está deducida del reconocedor, sin ejecutar.

- **Dónde:** `terminal/key_bar.dart:222-229`, `terminal/key_bar.dart:256-259`, `terminal/key_bar.dart:78-81`
- **Arreglo:** Hacer la repetición con un `Listener` (down, up y cancel) y un `Timer`: primera tecla al tocar, repetición tras 350-400 ms, parada en up, cancel, `dispose` y al pasar a segundo plano, vibrando solo en la primera.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-111"></a>
**MV-111 · M · esfuerzo S · Q2.** Android: «Guardar en…» copia el archivo en el hilo principal y puede dar ANR con archivos grandes.

El resultado de CreateDocument llega en el hilo principal y ahí mismo se copia el archivo entero al Uri elegido (puede ser un proveedor en la nube), y el SFTP usa este camino para cualquier archivo local: con una ISO o un backup de 1 GB la interfaz se congela y Android ofrece cerrar la app con las sesiones dentro. Si la actividad se recrea con el selector abierto, `exporting` se pierde y el Future de Dart no se completa nunca.

- **Dónde:** `app/android/app/src/main/kotlin/dev/openward/openward/MainActivity.kt:29-42`, `sftp/sftp_view.dart:572`
- **Arreglo:** Copiar en un hilo de fondo (Executor o `Dispatchers.IO`), responder al canal en el principal, borrar el documento a medias si falla y mostrar progreso indeterminado desde Dart.

<a id="mv-112"></a>
**MV-112 · M · esfuerzo S · Q2.** La carpeta local del SFTP en el teléfono no se ve donde el plan dice: no sale en Archivos de iOS ni es accesible en Android 11+.

Info.plist pone `UIFileSharingEnabled` a true pero `LSSupportsOpeningDocumentsInPlace` a false, así que Documents no aparece en Archivos (solo por Finder con cable), y en Android el lado local es `getExternalStorageDirectory()` (Android/data/…), inaccesible para gestores de archivos desde Android 11. Quien descarga un volcado al lado local no lo encuentra salvo con «Guardar en…» archivo a archivo; el código contradice a movil.md y al comentario de files.dart, y falta verlo en dispositivo.

- **Dónde:** `app/ios/Runner/Info.plist:29-32`, `sftp/files.dart:46-57`, `docs/plan/movil.md:54`
- **Arreglo:** iOS: poner `LSSupportsOpeningDocumentsInPlace` a true (el vault está en Application Support y no se expone); Android: exponer la carpeta con un DocumentsProvider o corregir el texto y hacer de «Guardar en…» la vía visible, con acción por lote.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-113"></a>
**MV-113 · M · esfuerzo S · Q2.** La tira de transferencias no cabe en un teléfono.

La vista SFTP tiene diseño compacto, pero la tira de la cola lleva en una sola fila icono, título, resumen, una barra de progreso de 200 px fijos, el trabajo en curso y el botón «Ver la cola». En un teléfono de 390 px con una subida en marcha, unos 350 px de contenido van en un hueco de unos 235 y la barra se pinta sobre el botón; falta la captura en el simulador.

- **Dónde:** `sftp/queue_view.dart:150-221`, `sftp/queue_view.dart:183-196`, `sftp/sftp_view.dart:69-112`
- **Arreglo:** En ancho compacto, dos líneas (título y botón arriba, barra flexible a todo el ancho debajo) y revisar `_JobRow` con el mismo criterio.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-114"></a>
**MV-114 · B · esfuerzo S · Q2.** «Importar archivos del teléfono…» pisa sin preguntar un archivo con el mismo nombre.

En móvil los archivos elegidos se copian a la carpeta de la app con `File.copy`, que reemplaza el destino si existe, sin el diálogo de conflictos de las copias entre lados y sin capturar errores del sistema de archivos. Importar un `notas.txt` desde Archivos borra sin aviso el `notas.txt` recién bajado del servidor, y con el almacenamiento lleno sale el error genérico.

- **Dónde:** `sftp/sftp_view.dart:369-378`, `sftp/sftp_view.dart:210-222`
- **Arreglo:** Si el destino existe, usar el diálogo de conflictos (o «mantener los dos» por defecto) y capturar `FileSystemException` mostrándola con `fileErrorText`.

<a id="mv-115"></a>
**MV-115 · B · esfuerzo S · Q2.** En el teléfono, la copia y el PDF del kit se dan por guardados aunque se cancele la hoja del sistema.

Al exportar una copia, el aviso «exportada» sale antes de que `to.finish()` abra la hoja «Guardar en…» y su resultado se ignora; `saveRecoveryPdf` también lo ignora, mientras que `exportKey` sí lo comprueba. Si el usuario cancela la hoja no se ha guardado nada y la app ya dijo que sí, y con el kit puede marcar «He guardado el kit» sin tener el PDF; falta verlo en dispositivo.

- **Dónde:** `security/backups.dart:45`, `security/backups.dart:160`, `security/recovery.dart:29`
- **Arreglo:** Mostrar el aviso de éxito después de `finish()` y solo si devuelve true (como hace `exportKey` en app/lib/keys/key_actions.dart:67), y avisar «No se guardó el PDF» si se cancela el kit.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-116"></a>
**MV-116 · B · esfuerzo S · Q2.** En el teléfono, el selector de panel ofrece «Terminal local», que el plan móvil declara inexistente.

La guarda `Device.localTerminal` solo está en `openLocal`: el selector de un panel nuevo añade siempre «Terminal local», y `fillPane` y `startSession` arrancan un shell local sin comprobarla. Al dividir un panel en el teléfono y tocar esa opción se intenta abrir un shell del dispositivo; el resultado (tarjeta de error o shell del entorno aislado de Android) está por comprobar.

- **Dónde:** `tabs/pane_header.dart:329-335`, `tabs/tabs.dart:669-679`, `tabs/tabs.dart:718-728`
- **Arreglo:** Condicionar la opción del selector a `Device.localTerminal` y poner la misma guarda en el punto común (`startSession` o `_controller` sin host ni dirección).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="mv-117"></a>
**MV-117 · B · esfuerzo S · Q2.** En el teléfono, cerrar una pestaña desde «Inicio» trae al frente la primera pestaña.

`close` asume que siempre hay una pestaña al frente: con «Inicio» mostrado (`active == -1`) el índice se acota a 0. Al cerrar una pestaña con su x desde la lista estando en «Inicio», deja de verse el inicio y aparece la primera pestaña que queda.

- **Dónde:** `tabs/tabs.dart:594-599`, `window/mobile_shell.dart:246-250`, `window/mobile_shell.dart:228`
- **Arreglo:** Conservar -1 cuando ya lo era (`state.active < 0 ? -1 : ...`) y añadir el caso a `tabs_test`.

<a id="mv-118"></a>
**MV-118 · B · esfuerzo S · Q2.** Barra de teclas: objetivos táctiles de 36 px y teclado del sistema siempre oscuro.

La barra mide 44 px con 4 px de margen arriba y abajo: las teclas quedan en 36 de alto y 40 de ancho mínimo, por debajo de los 44-48 de las guías, en teclas donde un fallo cuesta (se pulsa Ctrl al ir a Tab y queda fijo). Además el teclado se pide con `keyboardAppearance: Brightness.dark` fijo, así que con un tema claro en iOS aparece negro.

- **Dónde:** `terminal/key_bar.dart:95-96`, `terminal/key_bar.dart:243-246`, `terminal/terminal_pane.dart:714`
- **Arreglo:** Barra de 52 px con teclas de 44x44 mínimo (o ampliar solo la zona sensible) y `keyboardAppearance` según la luminancia de la paleta del terminal.

<a id="mv-119"></a>
**MV-119 · B · esfuerzo S · Q2.** Android: la notificación del servicio usa el icono adaptativo como icono pequeño y el manifiesto pide WAKE_LOCK sin usarlo.

`setSmallIcon` recibe `R.mipmap.ic_launcher`, un adaptive-icon con fondo opaco, y la barra de estado solo usa el canal alfa: se pinta una mancha blanca en lugar del logo. Aparte, el permiso WAKE_LOCK está declarado pero ningún código adquiere un WakeLock, un permiso de más que justificar en la revisión de la tienda.

- **Dónde:** `app/android/app/src/main/kotlin/dev/openward/openward/SessionService.kt:74`, `app/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml:3-7`, `app/android/app/src/main/AndroidManifest.xml:11`
- **Arreglo:** Generar en tool/make_icons.dart un `drawable/ic_stat_openward` (silueta blanca sobre transparente) para `setSmallIcon` con `setColor`, y quitar WAKE_LOCK salvo que las pruebas en dispositivo justifiquen adquirirlo de verdad.

## PR · Pruebas

<a id="pr-101"></a>
**PR-101 · M · esfuerzo S · Q3.** Tabby: la prueba de anidamiento profundo en bloque no anida y ese caso queda sin límite antes de cargar el YAML.

`deep_nesting_does_not_overflow` cubre `[` repetido, pero su segundo caso escribe líneas `- a` sangradas que en YAML son continuación de un escalar: profundidad real 1. El límite de nodos se comprueba después de analizar y no hay tope de profundidad, así que un `config.yaml` preparado con cien mil `- ` en una línea podría agotar la pila y cerrar la app; no está demostrado.

- **Dónde:** `openward-import/tests/hostile.rs:100-114`, `openward-import/src/tabby.rs:83-87`, `openward-import/src/tabby.rs:90-95`
- **Arreglo:** Añadir a la prueba `"profiles: " + "- ".repeat(100_000) + "a"` y la variante con mapas, ejecutarla en los tres sistemas y, si falla, rechazar antes de cargar los archivos cuya profundidad supere un tope (64).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar; relacionado con DT-13, DT-14 de las auditorías anteriores.

<a id="pr-102"></a>
**PR-102 · M · esfuerzo M · Q2.** Los vaults de prueba de versiones publicadas se quedan en la 0.3.1.

El arreglo de DT-12 pedía un vault real por cada versión que añada campos, pero 0.3.2, 0.3.3, 0.3.4 y 0.4.0 (`Data::Secret`, formatos 3 y 4) no tienen ninguno y el único cifrado es de formato 2. Renombrar `session_log` o cambiar la codificación de `SerialLine` pasaría todas las pruebas y quien migre desde la 0.3.4 perdería el ajuste en silencio.

- **Dónde:** `openward-vault/tests/released_vaults.rs:142`, `openward-vault/tests/fixtures/make.sh:7`
- **Arreglo:** Generar el vault de la 0.3.4 con todos los campos nuevos rellenos y vaults cifrados de formato 3 y 4 escritos por la 0.4.0-beta.4, comprobarlos campo a campo y añadir el paso a la lista de publicación.
- **Notas:** relacionado con DT-12 de las auditorías anteriores.

<a id="pr-103"></a>
**PR-103 · M · esfuerzo M · Q0.** El envoltorio de las pruebas de integración en Linux puede dar por bueno un run con pruebas que no corrieron.

Cuando `flutter test -d linux` sale con error, `once()` lo acepta si no hay ningún «❌» y las líneas «✅/⏭️» igualan o superan el número de `testWidgets(` del archivo; como los bucles generan varias pruebas por cada `testWidgets`, la cuenta puede cumplirse aunque la app se caiga a mitad, y además se reintenta una vez con solo un aviso. Ejemplo: caída tras la prueba 40 de 60 en un archivo con 35 `testWidgets` deja el paso en verde, y las pruebas completas de UI y accesibilidad solo corren en Linux. En `a11y_test.dart`, con una sola `testWidgets` dentro de un bucle de tres aspectos, basta un ✅: un fallo de contraste en el segundo o el tercero queda en verde.

- **Dónde:** `.github/workflows/ci.yml:452-469`, `.github/workflows/ci.yml:452-463`, `app/integration_test/a11y_test.dart:341-347`, `app/integration_test/a11y_test.dart:280`
- **Arreglo:** Usar un reporter legible por máquina (`flutter test --reporter json` o `--file-reporter`) y exigir `success` en el evento `done` o igualdad entre `testStart` y `testDone` correctos u omitidos, registrando los reintentos en el resumen del run.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="pr-104"></a>
**PR-104 · M · esfuerzo M · Q7.** Los fallos de esta área caen en lógica sin pruebas: visor y página en Dart, y almacén cifrado en Rust.

Las 913 líneas de logs/tests.rs ejercitan el almacén solo sin cifrar y el camino cifrado tiene una única prueba en protected.rs; en Dart no hay pruebas unitarias ni de widget de `LogViewer`, `LogsNotifier` o la página, y la prueba de ventana corre sin cifrado y no toca la búsqueda del visor. Por eso los hallazgos de esta área (lista vacía tras desbloquear, borrado en vivo, escritor fallido cifrado, pausa sobre pantalla alterna, Espacio en la búsqueda, marcas en broadcast) pasan la CI en verde y pueden volver.

- **Dónde:** `openward-app/src/logs/tests.rs:1`, `openward-app/src/protected.rs:607`, `app/integration_test/ui_test.dart:4504`
- **Arreglo:** En Rust, repetir el bloque central de tests.rs sobre un almacén cifrado (leer, buscar, exportar, vista previa, poda) más escritor que falla, pausa que cruza la pantalla alterna y cancelación de búsqueda; en Dart, pruebas de `LogViewer` con reproductor falso, de `LogsNotifier` ante bloqueo y desbloqueo y de widget para borrar en vivo y la barra de búsqueda.

<a id="pr-105"></a>
**PR-105 · M · esfuerzo M · Q6.** a11y_test no audita el bloqueo, el alta del vault, SFTP ni las tarjetas de conexión, y no prueba teclado ni móvil.

El recorrido cubre páginas y editores, pero no el bloqueo, el alta y la recuperación del vault, el primer arranque, la vista SFTP y sus diálogos, ni las tarjetas de contraseña, clave de host, reconexión y conexión perdida; las cinco directrices no comprueban orden de foco ni manejo con teclado, el umbral de 28×28 es de escritorio, mobile_test.dart no aplica ninguna directriz y el texto se prueba al 150 % cuando la app admite 200 %. Un cambio que deje sin nombre el botón de la tarjeta de contraseña o rompa el orden de foco del bloqueo pasa la CI en verde.

- **Dónde:** `app/integration_test/a11y_test.dart:84`, `app/integration_test/a11y_test.dart:279-294`, `app/integration_test/mobile_test.dart:115`
- **Arreglo:** Añadir al recorrido esas pantallas (la galería ya las monta: 3-host-key, 6-host-key-changed, 19-sftp, 20-sftp-conflict, 82-lost), un aspecto al 200 %, una pasada de Tab que compruebe que cada control con acción recibe foco y que el foco no sale del diálogo, y en mobile_test `androidTapTargetGuideline` e `iOSTapTargetGuideline`.

<a id="pr-106"></a>
**PR-106 · M · esfuerzo M · Q7.** En Windows no se ejecuta ninguna prueba de SSH, SFTP ni túneles, ni en el núcleo ni en la app.

Las 5.065 líneas de pruebas contra servidores se saltan con un `return` en macOS y Windows; en macOS las recupera `make ci`, en Windows no hay equivalente, y la app allí solo ejecuta ffi_test.dart, cuyo único caso de SSH también se salta. Un cambio en el código con `cfg(windows)` de openward-ssh o de openward-sftp (rutas, nombres, permisos locales) puede romper conectar o descargar con la CI en verde en los tres sistemas.

- **Dónde:** `.github/workflows/ci.yml:124`, `openward-app/tests/servers.rs:59-62`, `app/integration_test/ffi_test.dart:791-795`
- **Arreglo:** Añadir en el runner de Windows un humo mínimo contra el sshd de OpenSSH del propio sistema (conectar, shell, subir y bajar por SFTP, un túnel local) como subconjunto etiquetado de servers.rs, y mientras tanto imprimir cuántas pruebas se saltaron.

<a id="pr-107"></a>
**PR-107 · M · esfuerzo S · Q2.** Sin fixture congelada para los datos locales protegidos (OWLD1, OWLF1 y la clave derivada).

Historial, recientes, claves de grabación y el flujo OWLF solo tienen pruebas de ida y vuelta con el mismo código, a diferencia del sobre, la base cifrada y la copia .owvault, que sí tienen bytes congelados. Un cambio en la cadena de dominio, el orden de `vault_id || device_id` o el AAD pasa la CI y, al actualizar, los datos de los usuarios dejan de autenticar y el desbloqueo se cierra por completo.

- **Dónde:** `openward-crypto/tests/local.rs:1-30`, `openward-crypto/src/local.rs:23-29`, `openward-app/src/protected.rs:287`
- **Arreglo:** Añadir una fixture con clave de vault e identificadores fijos y los bytes sellados hoy (un documento OWLD, un envoltorio `.key` y un flujo OWLF con su trama final) que la prueba abra en los tres sistemas de la CI.

<a id="pr-108"></a>
**PR-108 · M · esfuerzo M · Q4.** Sin pruebas del núcleo para restaurar tras reiniciar, reconectar con el vault bloqueado ni los casos de túnel que fallan.

tests/servers.rs cubre el camino normal, pero `resume_ssh` no tiene ninguna prueba (nombre inválido, sesión que ya no existe, host que dejó de ser persistente), ninguna bloquea el vault con sesiones abiertas, y el cierre con conexiones vivas solo se prueba con un túnel local. Es el hueco por el que hoy la CI está en verde mientras la reconexión falla con el vault bloqueado.

- **Dónde:** `openward-app/src/lib.rs:216-231`, `openward-app/tests/servers.rs:1753-1818`, `openward-app/tests/servers.rs:2969`
- **Arreglo:** Añadir a tests/servers.rs: restaurar con `resume_ssh` (existe, no existe, nombre inválido), corte con el vault bloqueado y vuelta al desbloquear, cierre de un túnel remoto con conexión viva, aborto durante el autoarranque y cancelación de `open_tunnel` con pregunta pendiente.

<a id="pr-109"></a>
**PR-109 · M · esfuerzo M · Q3.** La matriz de pruebas de SFTP no cubre los casos donde hoy falla: metadatos no aplicables, enlaces rotos, corte en sitio, setgid, vault bloqueado.

Todas las pruebas contra servidores reales usan cuatro servidores Linux con sistema de archivos POSIX y solo se exigen en Linux. No hay casos para un servidor que rechaza SETSTAT, enlaces rotos en los dos sentidos, corte de una subida en sitio con «más nuevo», padre con setgid, nombres no UTF-8 ni cola con el vault bloqueado, así que endurecer una verificación puede romper las subidas a servidores que no son OpenSSH sin que nada lo vea.

- **Dónde:** `openward-sftp/tests/servers.rs:454`, `openward-sftp/tests/servers.rs:1338`, `openward-sftp/tests/servers.rs:1857`
- **Arreglo:** Extender el proxy de fallos con «SETSTAT rechazado», «atributos sin permisos» y «WRITE reordenado», y añadir pruebas de enlaces rotos y nombres no UTF-8 (solo Linux), un corte sobre /srv/shared, un padre g+s y una prueba de Dart de la cola con el vault bloqueado.
- **Notas:** relacionado con DT-13 de las auditorías anteriores.

<a id="pr-110"></a>
**PR-110 · M · esfuerzo L · Q7.** Unas 14.000 líneas de interfaz solo las cubre ui_test.dart, que entero solo corre en Linux con Xvfb y un reintento.

23 módulos de app/lib de más de 300 líneas (sftp_view 1433, editor/settings_fields 1309, appearance_page 1033, logs_page 941, home 749, security/unlock 352, entre otros) no los importa ninguna prueba; su única red es ui_test.dart (41 casos), que en Actions corre entero solo en Linux, con 2 de 41 casos en macOS y ninguno en Windows. Un cambio en la lógica del editor de hosts o del desbloqueo no lo toca `flutter test test/`, y si el fallo es específico de macOS o Windows no aparece.

- **Dónde:** `.github/workflows/ci.yml:470-472`, `.github/workflows/ci.yml:488-489`, `app/integration_test/ui_test.dart:338`
- **Arreglo:** Añadir pruebas de widget con FakeOpenWard, por riesgo, a security/unlock.dart, hosts/editor/settings_fields.dart y rows.dart, hosts/import_ssh_config.dart, welcome/first_run.dart y logs/logs_page.dart, y ampliar en macOS la lista `--plain-name` a los casos sin servidores.

<a id="pr-111"></a>
**PR-111 · M · esfuerzo M · Q3.** Faltan pruebas de SFTP, túneles y snippets justo donde están los fallos de la zona.

Las pruebas cubren bien el modelo (selección, orden, permisos, consentimiento), pero no la vigilancia de ediciones remotas, el teclado del panel, la cola fuera de la vista SFTP, el editor de túneles ni los valores de «Ejecutar en hosts». Los fallos de esta zona (segundo guardado tras cancelar, Retroceso en el filtro, `0.0.0.0` al guardar) pasan la CI y volverían a pasarla tras una regresión.

- **Dónde:** `app/test/sftp_test.dart`, `app/test/tunnels_test.dart`, `app/integration_test/ui_test.dart:3154`
- **Arreglo:** Entregar cada arreglo con su prueba: `RemoteEdits` con `browser` y cola falsos, teclas con el filtro enfocado, cola abierta desde el indicador, editor de túneles con varias direcciones de escucha, valores por defecto y Telnet en «Ejecutar en hosts» y paleta con veinte snippets.
- **Notas:** relacionado con UI-18 de las auditorías anteriores.

<a id="pr-112"></a>
**PR-112 · M · esfuerzo M · Q4.** El camino de entrada del terminal (teclas, IME, modificadores fijos, toques) no tiene pruebas.

La ruta de cada tecla (codificador o texto), AltGr en Windows, Opción como Alt, el teclado numérico, el marcador de dos espacios de `updateEditingValue`, `performAction`, los modificadores fijos y los gestos táctiles viven en métodos privados del `State` y ninguna prueba los ejercita. Los fallos de entrada de esta auditoría están en código que la CI no toca, y un cambio de Flutter en el protocolo de entrada de texto pasaría en verde.

- **Dónde:** `terminal/terminal_pane.dart:449-536`, `terminal/terminal_pane.dart:731-798`, `terminal/terminal_pane.dart:934-1027`
- **Arreglo:** Sacar a funciones puras la ruta de la tecla, la diferencia contra el marcador y `_withSticky` y probarlas por tabla y por plataforma, más una prueba de widget con `TestTextInput` (composición, borrado, Intro) y otra de gestos táctiles.
- **Notas:** relacionado con TM-24, TM-25 de las auditorías anteriores.

<a id="pr-113"></a>
**PR-113 · M · esfuerzo M · Q6.** Las operaciones de pestañas y paneles con más estado no tienen pruebas propias.

`tabs_test` tiene 5 pruebas para un notificador de 982 líneas; `dropPane`, `dropTab`, `detachPane`, `separate`, `closeOthers`, `bringTab`, `duplicate`, `swapPane`, `focusPane`, `dropHost`, `openHostAt` y `restoreSshSessions` no aparecen por nombre en ninguna prueba. Los fallos sobre tarjetas, maximizado, selector y atajos pasan la CI, y sus arreglos pueden volver a romperse sin aviso.

- **Dónde:** `app/test/tabs_test.dart:29-109`, `tabs/tabs.dart:740-748`, `tabs/tabs.dart:907-958`
- **Arreglo:** Con `FakeOpenWard`, añadir pruebas de `TabsNotifier` (soltar, separar, duplicar, cerrar las demás, reabrir), casos de `Panes` con maximizado y foco, y pruebas de widget de `PaneContent` y de `PanePicker` con más de 10 opciones.
- **Notas:** relacionado con UI-18 de las auditorías anteriores.

<a id="pr-114"></a>
**PR-114 · M · esfuerzo M · Q2.** Las rutas de fallo de los diálogos de seguridad y claves no tienen pruebas, y el doble del núcleo no se comporta como el núcleo.

El camino archivo → vault de «Importar clave» no tiene prueba de widget y el doble `RecoveryCore.completeVaultSetup` acepta reintentos que el núcleo real rechaza; tampoco hay prueba de `withProgress` con un bloqueo en medio ni de exportar sobre un archivo existente. Por este hueco ya pasaron la CI dos defectos de esta auditoría.

- **Dónde:** `app/test/vault_recovery_test.dart:43`, `app/integration_test/ui_test.dart:4081`, `import/programs.dart:90`
- **Arreglo:** Añadir pruebas de widget para importar al vault desde archivo, kit mal confirmado con reintento, bloqueo con el progreso de importación abierto y error tipado al exportar sobre un archivo existente, y hacer que el doble consuma el alta como el núcleo.

<a id="pr-115"></a>
**PR-115 · M · esfuerzo M · Q7.** Sin pruebas de propiedades en tres parsers de entrada ajena: Telnet, la copia .owvault y el lector de claves.

`Telnet::receive` procesa bytes de un servidor sin cifrar ni autenticar con 10 pruebas de ejemplo, `Snapshot::parse` lee un `.owvault` de cualquier origen con 3, y keyfile.rs reescribe a mano escalares ECDSA con 10. Un servidor Telnet hostil o averiado que envíe IAC/SB partidos, o una copia truncada, entran en caminos no probados que pueden acabar en pánico o bucle.

- **Dónde:** `openward-telnet/src/lib.rs:122`, `openward-vault/src/backup.rs:92`, `openward-ssh/src/keyfile.rs:304`
- **Arreglo:** Añadir tres propiedades con el patrón de tests/hostile.rs (Telnet troceado en cualquier punto sin pánico y con la misma salida; `Snapshot::parse`/`open` con bytes arbitrarios y mutaciones de la fixture; claves con escalares de longitud arbitraria), con proptest como dev-dependency de openward-telnet y openward-vault.

<a id="pr-116"></a>
**PR-116 · M · esfuerzo S · Q7.** La conformidad del terminal (vttest, anchos Unicode, programas reales) no corre en la CI ni en make ci.

ARCHITECTURE §14 da vttest, esctest y golden tests como nivel de pruebas del terminal, pero `make conformance` no lo llaman ni ci.yml ni tool/ci.sh; el trabajo «Spike S1» solo hace `make bench` y el motor queda con sus 44 pruebas unitarias. Al subir GHOSTTY_COMMIT puede cambiar el ancho de un emoji o una secuencia sin que nada lo detecte.

- **Dónde:** `Makefile:60-67`, `.github/workflows/ci.yml:231-232`, `docs/ARCHITECTURE.md:470`
- **Arreglo:** Ejecutar `make conformance` en el trabajo termbench de Linux reutilizando la caché de libghostty-vt y fallar si un informe empeora respecto al commiteado, al menos cuando cambie GHOSTTY_COMMIT.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="pr-117"></a>
**PR-117 · M · esfuerzo S · Q0.** mobile_test.dart no se ejecuta en Actions: la disposición de teléfono solo se prueba si alguien lanza make ci en un Mac.

CONTRIBUTING fija la CI de Actions como puerta de integración, pero mobile_test.dart (cajón, pestañas en lista, barra de teclas; 3 casos) solo está en el bucle de tool/ci.sh en modo completo y en macOS. Una PR de escritorio que toque home.dart o las pestañas puede romper la disposición de teléfono y pasar la CI.

- **Dónde:** `tool/ci.sh:173`, `.github/workflows/ci.yml:470-472`, `app/integration_test/mobile_test.dart:140`
- **Arreglo:** Añadir `itest integration_test/mobile_test.dart` al paso «Integration tests» de Linux o, si `Device.debugMobile` solo funciona en macOS, al bloque de macOS de las pruebas de humo de escritorio.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="pr-118"></a>
**PR-118 · B · esfuerzo S · Q7.** El terminal local de Windows no tiene ninguna prueba automática.

Los dos módulos de pruebas del PTY son `#[cfg(all(test, unix))]`, las de `openward-app` que abren una shell local están bajo `#[cfg(unix)]` y la prueba de integración «a local shell» se salta en Windows. Un cambio que rompa ConPTY (arrancar, escribir, redimensionar, terminar, cerrar) deja la CI en verde y solo se descubre probando el paquete a mano.

- **Dónde:** `openward-pty/src/lib.rs:326`, `app/integration_test/ffi_test.dart:771`, `.github/workflows/ci.yml:492`
- **Arreglo:** Una prueba de `openward-pty` para Windows que arranque `cmd.exe /c "echo ok & exit 3"`, lea hasta el final con tope de tiempo y compruebe el código 3, otra de `kill()`, y una variante con PowerShell de «a local shell» en `ffi_test.dart`.

<a id="pr-119"></a>
**PR-119 · B · esfuerzo M · Q6.** Sin pruebas unitarias ni de widget para la página de Hosts, el Intro de la barra, las sugerencias del inicio y el estado de un host.

La página de Hosts (filtros, secciones, tarjetas, teclado), `_submit`, `_suggest`, `hostStatus`, `HostActions`, `TagsField` y la cadena de saltos solo los recorre la prueba de ventana, que no pulsa teclas sobre las filas, no prueba IPv6 sin corchetes y trabaja con cuatro hosts. Los fallos de esta área pasan la CI y la seguirían pasando tras cualquier cambio.

- **Dónde:** `app/test/jump_address_test.dart:6-31`, `app/test/palette_test.dart:28-40`, `app/integration_test/ui_test.dart:369-395`
- **Arreglo:** Añadir pruebas de widget con `fakes.dart` para el orden y los empates de `HostMatcher` y `_suggest`, `_submit`, el teclado de las filas, `hostStatus`, `TagsField` y los saltos al guardar, más una de escala con 2.000 hosts que cuente los widgets montados.
- **Notas:** relacionado con UI-18 de las auditorías anteriores.

<a id="pr-120"></a>
**PR-120 · B · esfuerzo S · Q0.** Algunas pruebas dependen de un margen de tiempo fijo y pueden fallar en runners cargados.

Quedan sleeps fijos seguidos de una aserción: `a_sudden_exit_keeps_what_was_flushed` duerme 2,6 s confiando en un volcado cada 2 s (0,6 s de margen), en SFTP se afirma el estado del `.part` 100 ms después de pausar, y en openward-pty se dan 300 ms a un `sh` para instalar su `trap`. En un runner saturado fallan sin que haya cambiado nada y restan confianza al rojo.

- **Dónde:** `openward-app/src/logs/tests.rs:342`, `openward-sftp/tests/servers.rs:1944`, `openward-pty/src/lib.rs:400`
- **Arreglo:** Sustituir cada sleep por el sondeo con plazo que ya usa el resto del archivo (esperar a `bytes > 0`, a la pausa con el tamaño del `.part`, a una marca escrita tras el `trap`).
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

## DC · Documentación y specs

<a id="dc-101"></a>
**DC-101 · M · esfuerzo S · Q0.** SECURITY.md describe la 0.3: dice que el vault va sin cifrar y que no guarda claves ni contraseñas.

El apartado «Estado actual» sigue en la beta 0.3 de solo escritorio: vault sin cifrar, cifrado «en curso», claves usadas desde su archivo y contraseñas pedidas al conectar. La app publicada es 0.4.0-beta.4, con D4–D8 integrados, un vault que guarda `SecretKind::PrivateKey`, `Password` y `Passphrase`, y base Android e iOS; quien evalúa reportar un fallo o confiar sus claves valora mal el impacto.

- **Dónde:** `SECURITY.md:23`, `openward-proto/src/lib.rs:122-130`, `docs/plan/estado.md:56`
- **Arreglo:** Reescribir el párrafo para la 0.4.0-beta.4 (qué se cifra y con qué opciones, qué secretos guarda el vault, qué queda fuera, base móvil sin validar en dispositivo, enlaces a THREAT_MODEL y spec/), añadir «versiones con soporte» e incluir SECURITY.md en la lista de archivos que tool/bump-version.sh obliga a revisar.

<a id="dc-102"></a>
**DC-102 · M · esfuerzo M · Q7.** Las specs no bastan para reimplementar ni auditar: falta la del sobre v1 y varias constantes solo están en el código.

spec/ promete formatos legibles sin depender del código, pero el sobre v1 de los ítems no tiene spec (solo un spike, el README del crate y una fixture), y el resumen de contexto de OWLU, el dominio de la suma del kit, los dominios de firma y revisión, la memoria múltiplo de 4 y la cadena del KDF de Windows Hello solo existen en el código. La revisión criptográfica externa prevista tendría que leer unlock.rs y envelope.rs, y una segunda implementación no puede hacerse desde la spec.

- **Dónde:** `spec/README.md:3`, `openward-crypto/src/envelope.rs:15-16`, `spec/vault-session-v1.md:67-73`
- **Arreglo:** Escribir spec/envelope-v1.md (esquema CBOR, orden de campos, dominios, AAD, cálculo de la revisión, límites), añadir a las specs existentes las cadenas exactas y el orden de entrada de cada resumen con una tabla «clave → usos», y una prueba que busque en el código cada cadena citada en las specs.

<a id="dc-103"></a>
**DC-103 · B · esfuerzo S · Q7.** Documentación de spec/, del crate de criptografía y del modelo de amenazas desfasada o contradictoria.

El índice de spec/ lista cinco documentos que no existen y ninguno de los ocho reales, y declara «Licencia: CC-BY-4.0» cuando LICENSE reserva todos los derechos. El README de openward-crypto dice que el cifrado no está activo y que no hay API Dart, keys-v1 habla de D4 y D5 en futuro, ADR-004 describe la biometría de Windows distinto que la spec, y el modelo de amenazas se declara revisado para 0.4.0-beta.1 y solo escritorio.

- **Dónde:** `spec/README.md:3-13`, `openward-crypto/README.md:5`, `docs/THREAT_MODEL.md:3-5`
- **Arreglo:** Reescribir el índice de spec/ con los ocho archivos reales y la licencia como «prevista para el lanzamiento», actualizar el README del crate y la cabecera de keys-v1, anotar Windows Hello en ADR-004 y revisar la cabecera del modelo de amenazas (versión y alcance móvil, enlazando docs/plan/movil.md).

<a id="dc-104"></a>
**DC-104 · B · esfuerzo S · Q7.** ARCHITECTURE.md se declara «documento vivo» pero su tabla de crates y varias secciones contradicen al código.

`openward-crypto` figura como «Fase 2» y `openward-vault` como «sin cifrar hasta la fase 2» con el cifrado ya publicado; `openward-ghostty` aparece como único crate con `unsafe` cuando también lo permiten openward-ffi y openward-pty; dice Zig 0.16 frente al 0.17.1 exigido, CI «en local» frente a CONTRIBUTING, y deja para la «fase 2» unos vectores criptográficos que ya existen. Quien prepare una auditoría externa con la tabla de §3.2 concluye que la criptografía no está implementada.

- **Dónde:** `docs/ARCHITECTURE.md:120-126`, `docs/ARCHITECTURE.md:140`, `docs/ARCHITECTURE.md:415`
- **Arreglo:** Una pasada sobre §3.2, §4.2, §11 y §14: estados reales por crate, enumerar los tres crates con unsafe, Zig 0.17.1, la frase de la CI igual que CONTRIBUTING y separar en §14 lo que se ejecuta de verdad (proptest, vectores, matriz S2) de lo que no (cargo-fuzz, vttest en CI, dispositivos).

<a id="dc-105"></a>
**DC-105 · B · esfuerzo S · Q7.** La especificación del almacén no describe el formato 4 y quedan dos textos obsoletos en el crate del vault.

spec/vault-sqlite-v2.md dice que los lectores aceptan los formatos 2 y 3 y que la migración deja formato 2, pero el código acepta de 2 a 4 e instala el 4 en vaults solo-dispositivo (solo contado en spec/vault-onboarding-v1.md); otro lector hecho desde la spec rechazaría un vault válido. Además Cargo.toml sigue diciendo «phase 1, not encrypted yet» y el comentario de `port_forward(id)` es de otra función.

- **Dónde:** `spec/vault-sqlite-v2.md:101`, `openward-vault/src/store.rs:161`, `openward-vault/Cargo.toml:3`
- **Arreglo:** Añadir a spec/vault-sqlite-v2.md una sección del formato 4 (qué marca, quién lo escribe, que no se baja de versión) con enlace a la spec de la bienvenida, y corregir la descripción de Cargo.toml y el comentario de core/crates/openward-vault/src/lib.rs:409.

<a id="dc-106"></a>
**DC-106 · B · esfuerzo S · Q3.** El aviso de importación de Termius y las cabeceras de tres importadores contradicen al código.

El aviso de Termius lista «Hosts de Telnet o serie» entre lo que no se trae, pero el modelo importa como Telnet los hosts con `telnet_config`: el usuario se los encuentra importados. Las cabeceras de PuTTY, Tabby y SecureCRT dicen que los reenvíos «se abren al conectar», y desde IM-1 `hold_back` les quita el arranque automático.

- **Dónde:** `l10n/app_es.arb:4102`, `openward-import/src/termius/model.rs:452-463`, captura `Linux/51-import-termius.png`
- **Arreglo:** Corregir la cadena del aviso en español e inglés (Telnet se trae; serie, según lo que haga el modelo) y actualizar las cabeceras de putty.rs:12, tabby.rs:6-7 y securecrt.rs:10 para decir que los reenvíos llegan sin arranque automático.
- **Notas:** relacionado con IM-1 de las auditorías anteriores.

<a id="dc-107"></a>
**DC-107 · B · esfuerzo S · Q0.** La única descarga de Linux y Windows que da el README es un artefacto de CI que caduca el 27 de diciembre.

La tabla de disponibilidad remite, para Linux y Windows, a los artefactos de una ejecución concreta de Actions con `retention-days: 14`; desde el 27 de diciembre de 2026 la fila apunta a paquetes inexistentes y no hay otra vía documentada, porque las Releases son borradores. Falta confirmar el estado real de las Releases y la fecha de la ejecución enlazada.

- **Dónde:** `README.md:10`, `docs/plan/estado.md:18`, `.github/workflows/ci.yml:521`
- **Arreglo:** Publicar el borrador de la beta 4 como prerelease con el tar.gz y el zip y enlazarlo desde el README, o cambiar la fila a «se generan bajo petición con Run workflow» sin enlace caducable.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="dc-108"></a>
**DC-108 · B · esfuerzo S · Q7.** Planes históricos cuya cabecera «Estado» sigue hablando en presente de trabajo ya cerrado.

auditoria-0.3.md dice «R2 hecho, sin publicar… R3 a R6, propuesta» aunque su cuerpo los sitúa en 0.3.2-beta.3 a beta.6; v0.3.md, v0.2.md y alfa-escritorio.md siguen «en prueba», y S2-ssh.md dice que la CI de Linux y Windows aún no se ha ejecutado. Quien llega por enlace directo entiende que cuatro hitos de remediación siguen sin hacer en la 0.4.

- **Dónde:** `docs/plan/auditoria-0.3.md:3`, `docs/plan/v0.3.md:3`, `docs/spikes/S2-ssh.md:3`
- **Arreglo:** Añadir a cada uno (también docs/plan/v0.2.md:3 y docs/plan/alfa-escritorio.md:3) una primera línea uniforme «Histórico: cerrado en <versión> el <fecha>; estado vigente en plan/estado.md», actualizar el campo Estado y separar la tabla de docs/README.md:26 en «vigentes» e «históricos».

<a id="dc-109"></a>
**DC-109 · B · esfuerzo S · Q7.** El índice docs/README.md omite documentos existentes y anuncia un PROTOCOL.md que no cuadra con spec/.

El índice no lista docs/spikes/S1-terminal-resultados.md (el que decide ADR-002), ni docs/evidence/ (calibración del KDF, v0.4-beta1), ni las ocho especificaciones de spec/, y cierra con «Pendiente: `PROTOCOL.md`», nombre ausente de los pendientes de spec/README. Además THREAT_MODEL.md:181 cita `openward-ffi/api/keychain.rs`, ruta que no existe (es core/crates/openward-ffi/src/api/keychain.rs).

- **Dónde:** `docs/README.md:33`, `docs/README.md:9`, `docs/THREAT_MODEL.md:181`
- **Arreglo:** Añadir filas para S1-terminal-resultados.md, evidence/ y spec/, sustituir la línea de PROTOCOL.md por un enlace a los pendientes de spec/README, corregir la ruta de THREAT_MODEL:181 y dejar una comprobación de enlaces y rutas en tool/ci.sh --check.

## AR · Arquitectura y mantenibilidad

<a id="ar-101"></a>
**AR-101 · M · esfuerzo M · Q7.** La interfaz se entera de los cambios del vault con 66 `refresh()` a mano y una lista de proveedores escrita en home.dart.

El núcleo ya emite un aviso único (watchVault), pero lo escucha el State de la pantalla principal, que enumera a mano qué refrescar (library, tabs, tunnelBoard, snippets, identities, workspaces, knownHostCount); además hay 66 llamadas `.refresh()` en 26 archivos y un segundo canal propio (hostsChanged). Claves y registros no están en la lista: un cambio que no provoque una pantalla (o una pantalla nueva, como la del móvil) deja datos viejos hasta reiniciar.

- **Dónde:** `home.dart:114`, `home.dart:147`, `core/providers.dart:83`
- **Arreglo:** Crear un `vaultChangesProvider` en app/lib/core (stream de watchVault con el coalescido de 30 ms) que cada Notifier respaldado por el vault escuche en su `build()`, y retirar por tandas el listener de home.dart, el canal hostsChanged y los `refresh()` manuales; comprobar antes si keysProvider y logs dependen del vault.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ar-102"></a>
**AR-102 · M · esfuerzo L · Q7.** 48 archivos de interfaz llaman al núcleo directamente y 21 carpetas importan los tipos generados del puente.

No hay capa entre los widgets y el objeto OpenWard: `openWardProvider` aparece 124 veces en 48 archivos (diálogos, editores, páginas) y hay 132 imports de src/rust/api en 21 de 23 carpetas; 99 de las 221 funciones expuestas son `frb(sync)` y corren en el hilo de la interfaz. Cualquier cambio de forma de una operación (asíncrona, con fallo de red, con un campo nuevo) hay que hacerlo diálogo a diálogo, y una llamada síncrona que espere al cerrojo del vault congela la ventana.

- **Dónde:** `core/providers.dart:11`, `hosts/editors.dart`, `tunnels/tunnel_editor.dart`
- **Arreglo:** Introducir por entidad un repositorio fino en Dart (HostsRepository, IdentitiesRepository, TunnelsRepository...) como único punto que toca openWardProvider, empezando por hosts y grupos, y medir cuáles de las 99 llamadas síncronas toman el cerrojo del vault para pasarlas a asíncronas.
- **Notas:** a comprobar ejecutando o midiendo antes de arreglar.

<a id="ar-103"></a>
**AR-103 · M · esfuerzo L · Q7.** El alta y la edición de todo el vault (hosts, grupos, identidades, snippets, túneles, workspaces) viven en la capa FFI, no en openward-app.

Las reglas de dominio (apply_host, orden de favoritos, update_host con su fusión a tres bandas, SettingsSpec::apply de 120 líneas) están en el crate de enlace con Dart: 14 escrituras de alta y edición en openward-ffi frente a 7 en openward-app, alcanzables solo con tipos `*Spec` y cubiertas por 14 pruebas. Cualquier otro consumidor en Rust (pruebas de integración, importación, una CLI) tendrá que reescribirlas y quedarán dos versiones que divergen.

- **Dónde:** `openward-ffi/src/api/app.rs:65`, `openward-ffi/src/api/vault.rs:579`, `openward-ffi/src/api/identities.rs:313`
- **Arreglo:** Mover a openward-app un módulo `library` con tipos neutros (`HostEdit`/`SettingsEdit` con `apply`, `merge`, `set_favorite`, `order_favorites` y equivalentes por entidad), dejando la FFI en conversión `*Spec <-> *Edit`; entidad por entidad, empezando por host y grupo y llevando las pruebas de vault.rs:1081-1236.

<a id="ar-104"></a>
**AR-104 · M · esfuerzo M · Q7.** El núcleo recupera el tipo de error de openward-ssh a base de downcast sobre anyhow en nueve sitios.

openward-ssh usa anyhow en 70 puntos y declara solo 2 tipos de error; openward-app decide qué hacer (credenciales del proxy, pregunta por la clave del host, agente rechazado, clasificación de red) con `downcast_ref`. Si una capa intermedia convierte el error a texto todo compila, pero el caso cae en Failure::Other y, por ejemplo, ante un host desconocido sale «no se ha podido conectar» en vez de la pregunta de primera conexión.

- **Dónde:** `openward-app/src/connect.rs:411`, `openward-app/src/connect.rs:543`, `openward-app/src/events.rs:423`
- **Arreglo:** Dar a openward-ssh un `enum ConnectError` (UntrustedHost, ProxyAuthRequired, AgentRefused, NoAnswer, ProxyCommandSaid, Io, Protocol, Other) para `connect` y `authenticate` y sustituir los nueve downcast por un `match` exhaustivo.

<a id="ar-105"></a>
**AR-105 · M · esfuerzo M · Q6.** Los atajos se definen en cuatro tablas que se mantienen a mano y ya se han desincronizado.

Cada atajo vive en el enlace de Home, la barra de menús de macOS, la hoja de atajos y `isAppShortcut` (lo que el terminal deja pasar), y los menús de pestaña y panel componen sus etiquetas a mano; DS-10 unificó las etiquetas, no el comportamiento. Si se añade un atajo en Home y se olvida `isAppShortcut`, funciona en las páginas y falla con el terminal enfocado sin que ninguna prueba lo detecte (ya ha pasado con reabrir pestaña, Ctrl+Alt+L y Ctrl+Mayús+flechas).

- **Dónde:** `home.dart:225-441`, `window/menu_bar.dart:109-422`, `terminal/keys.dart:146-200`
- **Arreglo:** Un registro único de atajos (acción, activador por perfil, etiqueta, si pasa por el terminal) del que salgan los enlaces de Home, los menús, la hoja y `isAppShortcut`; mientras tanto, una prueba que recorra los enlaces de Home y exija `isAppShortcut == true` para cada uno en el perfil de PC.
- **Notas:** relacionado con DS-10 de las auditorías anteriores.

<a id="ar-106"></a>
**AR-106 · M · esfuerzo M · Q7.** openward-app hace de cajón: App tiene unas 60 funciones públicas y lib.rs y connect.rs mezclan orquestación, tmux, carpetas privadas, confianza de claves y autenticación.

openward-app son 21.530 líneas en 25 módulos; `impl App` (lib.rs:108-996) expone unas 60 funciones y el mismo archivo contiene el bucle de sesión, los auxiliares de tmux y la carpeta privada con sus pruebas, mientras connect.rs (1.795 líneas) junta confianza de claves, autenticación y 592 líneas de pruebas; en la FFI, vault.rs (1.236) y session.rs (1.372) mezclan tipos, conversión y lógica. Toda función nueva del núcleo toca lib.rs, y dos ramas largas en paralelo chocan ahí y en connect.rs.

- **Dónde:** `openward-app/src/lib.rs:108`, `openward-app/src/connect.rs:596`, `openward-ffi/src/api/session.rs:883`
- **Arreglo:** Cortes sin cambio de API: lib.rs en session.rs, tmux.rs, data_dir.rs y `impl App` repartido por archivos; connect.rs en connect/trust.rs, connect/auth.rs y connect/mod.rs; en la FFI session/{views,terminal}.rs y vault/{error,spec}.rs; a medio plazo, extraer logs/ a un crate propio.

<a id="ar-107"></a>
**AR-107 · M · esfuerzo M · Q7.** 40 pares de carpetas de app/lib se importan mutuamente; core y ui dependen de features y hay utilidades varadas en archivos de página.

De 23 carpetas, 40 pares dependen en los dos sentidos, y las dos que deberían ser base importan features (core importa sftp/dialogs.dart, security/state.dart y terminal/*; ui importa tabs/, terminal/ y tunnels/). Funciones de uso general (agoText, durationText, forwardText, hostStatus, tabStatus, FilterPill, fileErrorText) viven en archivos de página, así que una pantalla propia del móvil arrastra la barra lateral de escritorio (1.603 líneas) y la paleta por una función de texto.

- **Dónde:** `core/errors.dart:11`, `ui/announcer.dart:7`, `hosts/sidebar.dart:1194`
- **Arreglo:** Tres movimientos mecánicos: un app/lib/core/format.dart con los formatos de tamaño, fecha y duración; sacar de sidebar.dart hosts/status.dart y hosts/library_entries.dart (y fileErrorText a core/errors.dart, FilterPill a ui/); mover los datos de color de terminal/ a ui/ o core/; después, una prueba que falle si core/ o ui/ importan una carpeta de feature.

<a id="ar-108"></a>
**AR-108 · M · esfuerzo L · Q7.** Cuatro widgets de Flutter concentran estado, entrada y pintado en clases de más de mil líneas.

TerminalPaneState ocupa 1.228 líneas (sugerencias, teclado, cliente IME, barra de teclas del móvil, gestos táctiles, ratón y enlaces), _FilePaneViewState 1.107, sidebar.dart 1.603 y hosts_page.dart 1.356 con un State de 580. El trabajo de móvil cae justo en la entrada del terminal: cada ajuste táctil se hace en la misma clase que el ratón y los atajos de escritorio, con riesgo de regresión cruzada y sin poder probar una parte sin montar el panel entero.

- **Dónde:** `terminal/terminal_pane.dart:66`, `sftp/sftp_view.dart:152`, `hosts/sidebar.dart:61`
- **Arreglo:** Cortes por responsabilidad sin cambiar comportamiento: terminal/input/{ime,touch,pointer,keys}.dart y terminal/ghost.dart; sftp/file_pane_actions.dart, file_pane_rows.dart y status_bars.dart; hosts/open_tabs.dart, library_panel.dart, status.dart, host_row.dart, group_header.dart y filters.dart.

<a id="ar-109"></a>
**AR-109 · B · esfuerzo S · Q6.** Los fallos de validación al guardar ajustes o un workspace salen como «error interno» en vez de «no válido».

Las validaciones de SettingsSpec::apply y de los workspaces se lanzan con anyhow sin tipo, y `From<anyhow::Error> for VaultError` solo reconoce vault::Error y ForgetError, así que caen en VaultErrorKind::Other (errInternal). Solo se nota en un camino que no pase por el formulario de escritorio, que valida lo mismo antes: un proxy sin host o un entorno sin nombre se muestra como «error interno».

- **Dónde:** `openward-ffi/src/api/vault.rs:633`, `openward-ffi/src/api/workspaces.rs:140`, `core/errors.dart:35`
- **Arreglo:** Devolver `openward_app::vault::Error::Invalid("...")` en esos cuatro puntos (vault.rs:633, :641, :678 y workspaces.rs:140), como ya hace `id()`, y añadir un caso por cada uno a vault_errors_go_by_kind.

<a id="ar-110"></a>
**AR-110 · B · esfuerzo S · Q6.** La notación `usuario@host:puerto` se interpreta dos veces, en Dart y en Rust, con reglas distintas.

QuickTarget._plain (Dart) y parse_jump (Rust) no coinciden: Rust acepta `ssh://` y el puerto 0 y parte por el primer `:`; Dart no acepta `ssh://`, exige 1-65535 y parte por el último; el rango de puerto se comprueba además en cuatro sitios de Dart. Pegar `ssh://ops@bastion:2222` en la conexión rápida se descarta aunque la misma cadena se importa bien desde ~/.ssh/config, y un `ProxyJump bastion:0` importado crea un salto que el editor no dejaría escribir.

- **Dónde:** `core/address.dart:98`, `openward-import/src/ssh_config.rs:623`, `hosts/editor/form.dart:397`
- **Arreglo:** Una sola `parse_target` en el núcleo (openward-proto) usada por parse_jump y expuesta por la FFI para QuickTarget.parse, más un único `parsePort` en Dart; como paso barato, aceptar `ssh://` en address.dart y rechazar el puerto 0 en parse_jump.

<a id="ar-111"></a>
**AR-111 · B · esfuerzo S · Q0.** El motor alacritty descartado sigue dentro de openward-term y se compila y prueba en cada CI.

La feature `alacritty` (el motor que perdió el spike S1) son 411 de las 1.007 líneas de openward-term y fija `alacritty_terminal = "=0.26.0"`; su único consumidor es el spike termbench, pero la CI pasa clippy y pruebas con ella en cada cambio. Un cambio en el trait del motor obliga a mantener compilando un motor que no se distribuye, y una alerta sobre esa versión fijada bloquearía la CI del producto.

- **Dónde:** `openward-term/Cargo.toml:16`, `tool/ci.sh:93`, `.github/workflows/ci.yml:128`
- **Arreglo:** Mover alacritty.rs al crate del spike (spikes/s1-terminal/termbench), quitar la feature y la dependencia de openward-term y borrar las líneas de CI (tool/ci.sh:93 y :154, ci.yml:127-128).

<a id="ar-112"></a>
**AR-112 · B · esfuerzo S · Q7.** La carpeta spikes/ se declara desechable pero las pruebas del producto dependen de ella y la CI la compila en cada cambio.

El README de spikes/ dice que puede borrarse cuando sus ADR estén aceptados (ya lo están), pero los servidores SSH contra los que se prueba el núcleo viven en spikes/s2-ssh/servers y la CI mantiene dos trabajos propios (termbench y la matriz de sshprobe), con un apaño en tool/ci.sh:68-78 para restaurar los Cargo.lock que ensucia. Quien siga el README y borre la carpeta rompe las pruebas de integración SSH.

- **Dónde:** `spikes/README.md:3`, `tool/ci.sh:149`, `.github/workflows/ci.yml:117`
- **Arreglo:** Mover spikes/s2-ssh/servers a core/tests/servers (o tool/servers) actualizando ci.yml, tool/ci.sh y docs/plan/movil.md; convertir sshprobe en prueba de interoperabilidad del núcleo o archivarlo, y sacar s1, s4 y s6 de la CI junto con el apaño de los lock.
