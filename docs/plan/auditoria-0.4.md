# Auditoría de la 0.4.0-beta.4 y plan de remediación

- **Estado:** en curso. Cada hito empezado dice en su sección qué deja hecho y en qué se aparta del plan; los demás siguen siendo una propuesta.
- **Fecha:** 2026-12-22.
- **Base:** 0.4.0-beta.4+34 (`83ddb2d` de `main`), con la [CI programada del 21 de diciembre](https://github.com/KaiCorpLabs/openward/actions/runs/50800563070) en verde sobre ese commit. Los hitos se llaman Q0–Q7 para no confundirlos con los de otros planes (A, B, C, D, F, L, P, R, S). Los hallazgos se numeran desde 101 (`DT-101`) para no chocar con los de la [auditoría de la 0.3](auditoria-0.3.md).
- **Tamaño:** 378 hallazgos: ningún crítico, 14 altos, 198 medios y 166 bajos. Arreglar altos y medios suma unas 290 jornadas nominales; el reparto está en [Hitos](#hitos).
- **Fichas:** cada hallazgo tiene la suya (qué pasa, dónde, arreglo y notas) en [auditoria-0.4-hallazgos.md](auditoria-0.4-hallazgos.md). Las tablas del final de este documento son el índice.

## Objetivo

La v0.4 cambió el formato del vault y añadió el cifrado, la recuperación, las copias, los registros cifrados y la base de Android e iOS. Antes de construir la sincronización encima (#38) y de abrir la beta de pago, conviene saber qué hay debajo. Esta auditoría recorre el producto (unas 75.000 líneas de Rust en 14 crates y 56.000 de Dart) buscando fallos, pérdidas de datos y problemas de seguridad, de rendimiento, de diseño, de accesibilidad, de pruebas y de arquitectura, y propone en qué orden arreglarlos.

Queda fuera lo que no está en `main`: el motor de sincronización, el servidor, las cuentas y el cobro.

**Cómo se hizo:**
- **Primera ronda, por áreas.** Quince revisiones de solo lectura, cada una dedicada a una zona del código: conexión, núcleo de la app, sesión del vault, almacén del vault, criptografía, SSH, SFTP, importadores, motor del terminal y registros; y en Flutter, seguridad y claves, SFTP con túneles y snippets, pestañas y paneles, terminal y hosts. 288 hallazgos en bruto.
- **Segunda ronda, por lentes.** Nueve revisiones transversales y más cortas (14 hallazgos como máximo cada una): flujos de uso, sistema de diseño, accesibilidad e idiomas, arquitectura de Flutter, rendimiento, plataformas (los cinco runners nativos y el empaquetado), build y dependencias, pruebas y documentación, y arquitectura. Las de diseño miraron unas 40 de las 656 capturas que deja la CI: la galería de temas en macOS, Linux y Windows y el recorrido de pantallas en Linux. 111 hallazgos en bruto.
- **Segunda lectura de los graves.** Los 23 hallazgos que llegaron como altos pasaron a otro revisor con el encargo de refutarlos: 19 confirmados, 3 confirmados en parte, 1 que no se puede decidir sin ejecutar y ninguno refutado; 8 bajaron a medio. De los 14 altos que quedan, 10 se han releído además a mano en el código.
- **Consolidación.** De 399 hallazgos en bruto quedan 378 al unir duplicados. 83 enlazan con una entrada de la auditoría de la 0.3 o del [informe de seguridad de la 0.3.3](seguridad-0.3.3.md): misma zona, con un problema nuevo o con un resto del anterior.
- **Herramientas.** No se compiló ni se ejecutó la app. Se consultó la CI con `gh` y se ejecutaron `cargo deny check`, `cargo tree -d`, `cargo update --dry-run` y `flutter pub outdated`; lo que dieron está en los hallazgos BR.

**Límites, para leer los números con cuidado:**
- **Solo los altos tienen segunda lectura.** Medios y bajos llevan la confianza del revisor que los encontró. 130 (un tercio) van marcados «(a comprobar)»: dependen de algo que no se ve leyendo, como un tiempo o el comportamiento de un sistema, de Flutter o de un servidor.
- **La primera ronda se interrumpió** con 15 de las 33 revisiones previstas terminadas. El resto del alcance lo cubrieron las lentes, que leen por muestreo. Lo que no entraba en esas quince zonas (entre otras, ajustes y apariencia y la paleta de comandos) no está leído línea a línea.
- **Sin ronda de cobertura ni de regresión.** No hubo un repaso final de «qué falta», ni se comprobó una a una que las 128 entradas de la 0.3 y las 63 fichas de seguridad siguen cerradas.
- **Sin medir.** Los hallazgos de rendimiento dicen dónde hay trabajo de más, no cuánto cuesta. Por eso Q5 empieza midiendo.
- **Sin capturas de móvil.** La CI solo deja capturas del escritorio; lo de Android e iOS sale de leer el código.

**Puerta de salida de la auditoría:**
- Q0 y Q1 publicados como 0.4.0-beta.5 antes de seguir con otra cosa;
- la parte de vault de Q2 cerrada antes de dar por validada la v0.4 (#37), y la de móvil antes de las pruebas en dispositivos reales (#68);
- las dos decisiones de formato ([SG-106](auditoria-0.4-hallazgos.md#sg-106) y [SG-111](auditoria-0.4-hallazgos.md#sg-111)) tomadas antes de que la sincronización (#38) lleve el formato a más de un equipo;
- ningún hallazgo alto abierto, y Q2 a Q4 cerrados, cuando se abra la beta de pago ([plan de lanzamiento](lanzamiento.md)).

## Resumen

**Lo que está bien hecho**, y conviene no romper:
- **El vault cifrado se instala y se abre con cuidado.** La migración de claro a cifrado prepara y verifica la base nueva en un temporal y confirma con un único `rename`, con pruebas que matan el proceso a mitad; hay un candado entre procesos que no sigue enlaces; y la puerta por épocas hace que un resultado que llega después de un bloqueo no reabra nada.
- **La criptografía está atada a su contexto.** El sobre es CBOR canónico de esquema fijo con la cabecera entera como dato autenticado; cada registro lleva suite, cuenta, vault y generación; y los formatos están congelados con fixtures y vectores.
- **La confianza en el host sigue en el núcleo.** La firma del intercambio de claves queda atada al algoritmo negociado también al renegociar, `known_hosts` compara las claves ECDSA por su punto y revoca por clave, sujeto y CA, y todo lo que acaba en un shell se valida o se entrecomilla.
- **El SFTP no se sale de su carpeta.** La carpeta local se abre una vez y todo lo demás se resuelve dentro de ese descriptor; los `.part` llevan la identidad del origen y nunca se reanuda ni se borra el de otro archivo.
- **El terminal no trabaja de más.** Pide frames solo cuando el núcleo avisa, el análisis de la salida va en su hilo con cola acotada, la grabación nunca hace esperar al terminal, y un pegado o un snippet confirmado tarde nunca cae en otra shell.
- **La interfaz cuida los secretos y lo que se edita.** Los formularios vacían la contraseña en cada intento, el bloqueo oculta la app de verdad, el cierre de pestañas solo pregunta cuando hay algo que perder y los editores avisan antes de tirar cambios. No se encontró ningún controlador, temporizador ni suscripción sin liberar.
- **El diseño tiene red.** `theme_test` comprueba unos 45 pares de texto a 4,5:1 en los 18 temas, `design_tokens_test` mantiene a cero los tamaños, sombras, radios y colores sueltos, `a11y_test` recorre unas 60 pantallas en tres aspectos, y los dos ARB tienen las mismas 1761 claves.
- **Las plataformas no dejan salir el vault.** Android lo excluye de copias y traspasos, y la portada de privacidad se pone en nativo antes de que Dart sepa que la app se suspende, igual en las cinco plataformas.
- **La cadena de suministro y las capas.** Acciones fijadas por SHA con permisos mínimos, `flutter_rust_bridge` fijado igual en los dos lados, crates sin ciclos, errores tipados en toda la frontera con Dart, y pruebas contra servidores que fallan si los servidores no están.

**Lo que más pesa:**
- **Editar un túnel puede abrirlo a toda la red.** El editor trata cualquier dirección de escucha como «toda la red»: basta cambiar el nombre de un `LocalForward 127.0.0.1:…` importado para que pase a escuchar en `0.0.0.0` ([SG-101](auditoria-0.4-hallazgos.md#sg-101)).
- **Una pieza dañada tumba el todo.** Un archivo local derivado que no se lee, o una sola fila dañada, impiden desbloquear el vault sin decir cuál ni ofrecer salida ([SG-102](auditoria-0.4-hallazgos.md#sg-102), [DT-122](auditoria-0.4-hallazgos.md#dt-122), [SG-123](auditoria-0.4-hallazgos.md#sg-123)); una sesión sin dirección entre cuarenta hace que no se importe ninguna ([DT-101](auditoria-0.4-hallazgos.md#dt-101)); y un enlace roto hace fallar la carpeta entera, también al reanudar ([DT-104](auditoria-0.4-hallazgos.md#dt-104)).
- **Se pierde o se pisa trabajo sin avisar en el SFTP.** Tras cancelar un conflicto, el siguiente guardado pisa el cambio del servidor ([UI-101](auditoria-0.4-hallazgos.md#ui-101)); cerrar la pestaña borra una copia editada que no se llegó a subir ([UI-102](auditoria-0.4-hallazgos.md#ui-102)); una subida «en sitio» que se corta deja el archivo remoto a medias y el reintento lo da por bueno ([DT-103](auditoria-0.4-hallazgos.md#dt-103)); y renombrar una clave del vault puede escribir encima de otra ([DT-102](auditoria-0.4-hallazgos.md#dt-102)).
- **La red vuelve y la app no.** Con el vault bloqueado la reconexión se rinde y cierra las sesiones ([CX-101](auditoria-0.4-hallazgos.md#cx-101)), se agota en dos minutos sin enterarse de que la red ha vuelto ([CX-103](auditoria-0.4-hallazgos.md#cx-103)), los túneles abiertos a mano se quedan en «Perdido» ([CX-104](auditoria-0.4-hallazgos.md#cx-104)) y las transferencias no se reanudan solas ([DT-105](auditoria-0.4-hallazgos.md#dt-105)). En tabletas, y en un teléfono en horizontal, no hay servicio en primer plano y las sesiones caen al cambiar de app ([MV-101](auditoria-0.4-hallazgos.md#mv-101)).
- **El teclado, en el SFTP y en iOS.** Las teclas del panel se comen las de sus propios campos de texto y el panel roba el foco a los diálogos ([UI-103](auditoria-0.4-hallazgos.md#ui-103), [UI-104](auditoria-0.4-hallazgos.md#ui-104)), los paneles no se manejan enteros con teclado ([UI-138](auditoria-0.4-hallazgos.md#ui-138)), y en iOS el Retorno del teclado en pantalla puede mandar dos Intros ([MV-102](auditoria-0.4-hallazgos.md#mv-102)).
- **Otra vez, trabajo síncrono en el hilo de la interfaz.** Pegar en un terminal local escribe en el PTY con una llamada que bloquea la ventana entera si el programa no lee ([TM-101](auditoria-0.4-hallazgos.md#tm-101)); cerrar una sesión termina su registro en ese hilo ([RG-113](auditoria-0.4-hallazgos.md#rg-113)); una regla de resaltado del usuario puede congelar la app ([TM-102](auditoria-0.4-hallazgos.md#tm-102)); y el arranque no pinta nada hasta que el núcleo abre ([UI-133](auditoria-0.4-hallazgos.md#ui-133)).
- **El cifrado tiene decisiones sin cerrar.** La copia `.owvault` lleva el envoltorio que solo depende de la contraseña, contra lo que dicen el ADR-004 y la spec ([SG-106](auditoria-0.4-hallazgos.md#sg-106)); cambiar la contraseña no rota claves y la app no lo dice ([SG-110](auditoria-0.4-hallazgos.md#sg-110)); y la contraseña se usa byte a byte, sin normalizar, lo que puede dejar fuera a quien la teclee en otro sistema ([SG-111](auditoria-0.4-hallazgos.md#sg-111)).
- **La CI puede dar por bueno lo que no corrió, y el release no sale solo.** El envoltorio de las pruebas de ventana en Linux acepta un run en el que la app se cayó a mitad ([PR-103](auditoria-0.4-hallazgos.md#pr-103)); en Windows no corre ninguna prueba de SSH, SFTP ni túneles ([PR-106](auditoria-0.4-hallazgos.md#pr-106)); las PR de Dependabot quedan en rojo por falta de runners de macOS ([BR-105](auditoria-0.4-hallazgos.md#br-105)); el borrador de release no se crea al empujar un tag ([BR-102](auditoria-0.4-hallazgos.md#br-102)); `main` no tiene protección ([BR-104](auditoria-0.4-hallazgos.md#br-104)); y la única descarga de Linux y Windows que da el README caduca el 27 de diciembre ([DC-107](auditoria-0.4-hallazgos.md#dc-107)).
- **Accesibilidad con huecos que se pueden medir.** El contorno de campos, casillas y botones no llega a 3:1 en 16 de los 18 temas y la prueba lo acepta ([DS-113](auditoria-0.4-hallazgos.md#ds-113)); varias acciones solo existen en el menú del botón secundario ([DS-112](auditoria-0.4-hallazgos.md#ds-112)); y la salida nueva del terminal no se anuncia al lector de pantalla ([TM-112](auditoria-0.4-hallazgos.md#tm-112)).
- **La documentación de seguridad va por detrás del producto.** `SECURITY.md` sigue describiendo la 0.3 y dice que el vault va sin cifrar ([DC-101](auditoria-0.4-hallazgos.md#dc-101)), y las specs no bastan para auditar el sobre sin leer el código ([DC-102](auditoria-0.4-hallazgos.md#dc-102)).
- **La estructura empieza a costar.** La interfaz se entera de los cambios del vault con 66 `refresh()` a mano ([AR-101](auditoria-0.4-hallazgos.md#ar-101)), las reglas de alta y edición viven en el crate de enlace con Dart ([AR-103](auditoria-0.4-hallazgos.md#ar-103)) y cuatro widgets pasan de mil líneas con estado, entrada y pintado juntos ([AR-108](auditoria-0.4-hallazgos.md#ar-108)).

**Hallazgos por área y gravedad:**

| Área | Crítico | Alto | Medio | Bajo | Total |
|---|---|---|---|---|---|
| BR · Build, CI, release y dependencias |  |  | 15 | 5 | 20 |
| CX · Conexión: SSH, Mosh, saltos y túneles |  | 1 | 14 | 17 | 32 |
| SG · Seguridad: vault cifrado, cripto y secretos |  | 2 | 9 | 13 | 24 |
| DT · Datos: vault, claves, SFTP e importadores |  | 4 | 31 | 25 | 60 |
| TM · Terminal: motor, render y entrada |  | 1 | 12 | 14 | 27 |
| RG · Registros de sesión e historial |  |  | 17 | 6 | 23 |
| UI · App Flutter: estado, flujos y ciclo de vida |  | 4 | 35 | 27 | 66 |
| DS · Diseño, UX, accesibilidad e idiomas |  |  | 27 | 39 | 66 |
| MV · Móvil: Android e iOS |  | 2 | 11 | 6 | 19 |
| PR · Pruebas |  |  | 17 | 3 | 20 |
| DC · Documentación y specs |  |  | 2 | 7 | 9 |
| AR · Arquitectura y mantenibilidad |  |  | 8 | 4 | 12 |
| **Total** | **0** | **14** | **198** | **166** | **378** |

Por tipo: 106 de fallos, 57 de experiencia de uso, 44 de rendimiento, 42 de diseño, 29 de seguridad, 20 de datos, 20 de pruebas, 16 de build y CI, 15 de accesibilidad, 11 de arquitectura, 9 de idiomas, 9 de documentación.

## Hitos

**Reglas para todos los hitos:**
- **Primero la prueba.** Cada arreglo empieza con una prueba que reproduce el hallazgo. Si no se consigue reproducir, el hallazgo se cierra como «no reproducible» y la prueba se queda como guardia. Vale sobre todo para los 130 «(a comprobar)».
- **Los bajos no bloquean.** Se arreglan al tocar el archivo por un alto o un medio. Los que queden al cerrar un hito se repasan juntos: arreglar, aplazar con motivo o cerrar.
- **Las jornadas son nominales.** Salen de sumar el esfuerzo de cada ficha (S, media jornada; M, dos; L, cinco) como si cada arreglo fuera aparte. Sirven para comparar hitos, no para poner fechas: muchos arreglos comparten archivo y prueba, y parte de los «(a comprobar)» caerá.
- **La CI la corre Actions.** En local solo las pruebas de ventana de macOS y los simuladores móviles.

| Hito | Alto | Medio | Bajo | Total | A comprobar | Jornadas, altos y medios | Jornadas, con los bajos |
|---|---|---|---|---|---|---|---|
| Q0 · La puerta |  | 14 | 7 | 21 | 12 | 13 | 17 |
| Q1 · Los altos | 14 | 4 | 1 | 19 | 5 | 23 | 23 |
| Q2 · Vault cifrado y móvil |  | 37 | 29 | 66 | 27 | 41 | 57 |
| Q3 · SFTP e importadores |  | 37 | 22 | 59 | 18 | 52 | 66 |
| Q4 · Conexión, terminal y registros |  | 34 | 38 | 72 | 20 | 43 | 65 |
| Q5 · Rendimiento, medido |  | 17 | 17 | 34 | 24 | 30 | 41 |
| Q6 · Interfaz, diseño y accesibilidad |  | 37 | 44 | 81 | 17 | 43 | 71 |
| Q7 · Pruebas, arquitectura, distribución y documentación |  | 18 | 8 | 26 | 7 | 45 | 49 |
| **Total** | **14** | **198** | **166** | **378** | **130** | **288** | **387** |

Q0 y Q1 van seguidos y antes que nada. Q2 depende de dos decisiones de formato. Q3, Q4 y Q6 no dependen entre sí y se pueden intercalar. Q5 necesita mediciones, así que conviene empezarlo cuando la app esté quieta. Q7 se reparte: la arquitectura antes de la sincronización (#38), la distribución con #41 y la documentación antes de abrir la beta de pago.

### Q0 · La puerta (0.4.0-beta.5, ~13 jornadas)

Antes de arreglar nada, que la CI diga la verdad y que lo arreglado se pueda publicar.
- **Una CI que no dé por bueno lo que no corrió:** el envoltorio de las pruebas de ventana en Linux pasa a leer el resultado en un formato de máquina y a exigir que todas las pruebas terminaron ([PR-103](auditoria-0.4-hallazgos.md#pr-103)); `mobile_test.dart` corre en Actions ([PR-117](auditoria-0.4-hallazgos.md#pr-117)); las pruebas con márgenes de tiempo fijos dejan de depender de la carga del runner ([PR-120](auditoria-0.4-hallazgos.md#pr-120)); y las puertas que hoy solo existen en `tool/ci.sh` (formato de Dart, licencias, toolchain) pasan a `ci.yml` ([BR-108](auditoria-0.4-hallazgos.md#br-108)).
- **Una CI que quepa en los runners:** las PR de Dependabot agrupadas y con todos los ecosistemas vigilados ([BR-107](auditoria-0.4-hallazgos.md#br-107)), los spikes fuera de la matriz de macOS en las PR y con filtro por rutas ([BR-105](auditoria-0.4-hallazgos.md#br-105), [BR-106](auditoria-0.4-hallazgos.md#br-106)), `timeout-minutes` en los siete trabajos que no lo tienen ([BR-118](auditoria-0.4-hallazgos.md#br-118)), la caché por debajo del límite para que el trabajo de la app no compile el núcleo desde cero ([BR-113](auditoria-0.4-hallazgos.md#br-113)), y el motor alacritty, ya descartado, fuera de la compilación ([AR-111](auditoria-0.4-hallazgos.md#ar-111)).
- **Un release que salga del tag:** el borrador se crea al empujar un tag `v*`, con los paquetes de las tres plataformas y `SHA256SUMS` ([BR-102](auditoria-0.4-hallazgos.md#br-102)); el README deja de apuntar a un artefacto que caduca el 27 de diciembre ([DC-107](auditoria-0.4-hallazgos.md#dc-107)).
- **El repositorio:** alertas de Dependabot activadas ([BR-103](auditoria-0.4-hallazgos.md#br-103)) y `main` con comprobaciones obligatorias y sin force-push ([BR-104](auditoria-0.4-hallazgos.md#br-104)). Son ajustes del repositorio: los cambia el propietario.
- **Una red bajo la interfaz:** manejador de los errores del framework, con un aviso con «Detalles» en lugar del hueco gris ([UI-132](auditoria-0.4-hallazgos.md#ui-132)); los lints que cazan un `Future` descartado ([UI-139](auditoria-0.4-hallazgos.md#ui-139)); y `mounted` comprobado tras cada `await` en los editores que hoy no lo hacen ([UI-129](auditoria-0.4-hallazgos.md#ui-129)).
- **`SECURITY.md`** describe la 0.4: qué se cifra, qué secretos guarda el vault y qué queda fuera ([DC-101](auditoria-0.4-hallazgos.md#dc-101)).

**Puerta:**
- una prueba que mata la app a mitad de `ui_test.dart` deja en rojo el paso de Linux;
- las seis PR de Dependabot abiertas (#91–#96) terminan con todos sus trabajos ejecutados: en verde, o en rojo por una prueba y no por una cancelación;
- un tag de prueba crea el borrador con los paquetes y sus sumas;
- `main` rechaza un push directo;
- un `throw` dentro de un `build`, en una build de release, enseña el aviso con «Detalles».

Todos los hallazgos del hito: BR-102, BR-103, BR-104, BR-105, BR-106, BR-107, BR-108, BR-113, BR-117, BR-118, BR-119, BR-120, UI-129, UI-132, UI-139, PR-103, PR-117, PR-120, DC-101, DC-107, AR-111.

**Qué deja hecho:**
- **Las pruebas de ventana** (PR-103, PR-117): `.github/scripts/run_itest.py` lee el informe JSON de `flutter test` y exige que termine cada prueba que declara el archivo. Lo que se imprime marca con ✅ también las que no llegaron a correr, y el paso contaba esas marcas: con una app de ocho pruebas que muere en la quinta, quedaba en verde. En `ui_test.dart`, con la app muerta en la prueba 14 de 42, sale ahora «13 of 42» y el paso en rojo. `mobile_test.dart` corre en el mismo paso de Linux, y con `OPENWARD_REQUIRE_SERVERS` falla si no encuentra los servidores.
- **Las puertas de `tool/ci.sh`** (BR-108) corren en Actions: formato de Dart, licencias (`tool/licenses.sh --check --fetch`, que se baja las fuentes que lee), toolchain de cargokit (`tool/check-toolchain.sh`), clippy con `--features alacritty`, y clippy y pruebas con `--locked`. Al encender la de licencias ya había un fallo: faltaban las de `jni-macros` y `simd_cesu8` desde JNI 0.22, y sobraba la de `cesu8`.
- **Dependencias** (BR-103, BR-117): `check_advisories.py` hace fallar la CI con una excepción de `deny.toml` sin revisar en 90 días, y busca en RustSec los crates de `vendor/`, que `cargo deny` no mira. Los duplicados de hoy están escritos con quién los trae, y uno nuevo falla. El lock pierde trece paquetes que traía una segunda copia de libcrux, solo de pruebas.
- **Dependabot** (BR-107): una PR por ecosistema y semana con lo compatible; Gradle y la imagen de los paquetes de Linux, vigilados; lo fijado con `=` solo recibe parches, y una prueba exige que esté en la lista.
- **Runners y caché** (BR-105, BR-106, BR-113, BR-118, BR-119): los spikes tienen su workflow (`spikes.yml`), con filtro por rutas y solo en Linux salvo una vez por semana; un push nuevo a una PR para el run anterior; una PR que solo toca documentos corre en Linux; todos los trabajos tienen límite de tiempo; la caché ya no guarda el SDK de Flutter, la de Rust y Gradle la escribe solo `main`, y guarda lo que cargokit compila del núcleo; Zig se instala solo si falta libghostty, con reintentos. Con todo guardado, el trabajo de la app en Linux pasa de 23 a 18 minutos, ya con `mobile_test.dart`: empaquetar, de 298 a 88 segundos.
- **Depuración** (BR-120): los crates de criptografía, compresión y SQLite van optimizados también en `dev`: las pruebas de `openward-app` y `openward-vault` pasan de 403 a 67 segundos de CPU, y compilar de cero cuesta 124 más.
- **La release** (BR-102): empujar un tag `v*` deja el borrador, cuando ha pasado todo lo demás, con los paquetes de macOS, de Windows y de Linux (x86_64 y arm64, los del contenedor) y `SHA256SUMS`. `draft-release.sh … --dry-run` lo prueba sin tag.
- **Una red bajo la interfaz** (UI-129, UI-132, UI-139): un error del framework se dice en un aviso con «Detalles», y el panel que no se pudo construir lo explica en su sitio (`app/lib/core/error_handlers.dart`). Los errores de la sesión salen en el informe de problema, sin datos. Cuatro lints nuevos cazan los `Future` descartados, y una prueba (`after_await_test.dart`) lee `lib/` y falla si `setState` o `ref` se usan tras un `await` sin comprobar `mounted`: eran unos 60 sitios en 24 archivos.
- **Las pruebas con márgenes fijos** (PR-120), en `openward-pty`, `openward-app` y `openward-sftp`, esperan a lo que tiene que pasar.
- **Documentos** (DC-101, DC-107): `SECURITY.md` describe la 0.4, y `version_test.dart` falla si se sube la versión sin repasarlo. El README y el estado ya no enlazan paquetes que caducan.

**Pendiente del propietario:** las alertas y actualizaciones de seguridad de Dependabot (BR-103), el ruleset de `main` (BR-104) y empujar un tag de verdad. La propuesta exacta va en la PR.

**Diferencias con el plan:**
- **alacritty sigue en la compilación** (AR-111). La ficha cuenta un solo consumidor, `termbench`, y hay dos: el banco de pruebas de render (`spikes/s1-terminal/render_harness/rust`) lo usa en la app con la que se compararon los motores, y ninguna CI lo compila. Sacarlo pide un crate nuevo que compartan los dos spikes, o retirar el banco: queda para decidirlo aparte.
- **`sha_pinning_required` no se propone todavía** (BR-104): el ajuste mira también las acciones que usa otra acción, y `subosito/flutter-action` llama por dentro a `actions/cache@v5`, también en la 2.24.0. Activarlo dejaría sin CI a la app.
- **BR-120** optimiza una lista de crates y no todas las dependencias (`"*"`): con todas, compilar costaba 1249 segundos de CPU en lugar de 401, y las pruebas ganaban 21 más.
- **PR-120** se reprodujo solo en parte: la prueba de `openward-pty` falló en 8 de 80 copias con el equipo saturado; las de registros y SFTP no fallaron, y cambian por ser el mismo patrón.
- **BR-103** decía «quizá» de russh: comprobado, `cargo deny` calla un aviso si el crate llega por ruta. La consulta nueva encontró uno, RUSTSEC-2026-0495, en el servidor de agente de russh, que OpenWard solo usa en una prueba. Está anotado en `deny.toml`; subir russh es de [BR-101](auditoria-0.4-hallazgos.md#br-101).
- **UI-132** guarda los errores recientes en memoria y no en un archivo: son para el informe de la sesión, y así no queda nada más en el disco.
- **Cargokit queda fuera de Dependabot** (BR-107): su herramienta se ejecuta con un lock revisado a mano que Dependabot no tocaría, y cada PR nacería rota. Los spikes salen de la lista en vez de completarse.
- **BR-113** se ha medido en Linux; en macOS y Windows se ha comprobado dónde compila cargokit, no cuánto ahorra. En total, la caché quedará en unos 6 GB (estimado). No se ha tocado el perfil de release para compilar más deprisa en la CI, porque esos paquetes son los que se prueban.
- **iOS sigue solo en `tool/ci.sh`** (BR-108), que necesita un Mac con Xcode; tampoco se comprueba en Actions que el código generado por flutter_rust_bridge esté al día.
- **Las seis PR de Dependabot abiertas** (#91–#96) no se han relanzado: con la configuración nueva en `main`, Dependabot las cierra o las rehace agrupadas.

### Q1 · Los altos (0.4.0-beta.5, ~23 jornadas)

Los catorce altos y los cinco medios que se arreglan en el mismo sitio.
- **Túneles:** el núcleo dice el alcance de cada túnel (este equipo, toda la red o una dirección concreta), el editor conserva la dirección si no se toca el selector y la lista enseña la dirección real ([SG-101](auditoria-0.4-hallazgos.md#sg-101)).
- **Un desbloqueo que no deja fuera:** si las claves abren, el vault se desbloquea siempre. El archivo derivado o la fila que no autentican se apartan en cuarentena, sin descifrarlos ni borrarlos, y la app dice cuáles y ofrece reintentar, ver la carpeta o descartar ([SG-102](auditoria-0.4-hallazgos.md#sg-102), [DT-122](auditoria-0.4-hallazgos.md#dt-122)). Un `vault.security.json` ilegible no impide arrancar ([SG-123](auditoria-0.4-hallazgos.md#sg-123)); una contraseña o un kit incorrectos dejan de llamarse «datos locales dañados» ([SG-103](auditoria-0.4-hallazgos.md#sg-103)); y borrar un registro no tira la clave si el archivo cifrado sigue ahí ([SG-108](auditoria-0.4-hallazgos.md#sg-108)). Cambia lo que dice `spec/protected-local-v1.md`: es una [decisión](#decisiones-que-hacen-falta).
- **Reconexión con el vault bloqueado:** no gasta intentos ni cierra; queda «a la espera de desbloqueo» y sigue cuando se abre ([CX-101](auditoria-0.4-hallazgos.md#cx-101)).
- **Claves del vault:** renombrar y cambiar la frase actualizan por id, y cada clave guardada desde un archivo tiene su propio vínculo ([DT-102](auditoria-0.4-hallazgos.md#dt-102)).
- **Importación:** un paso común marca como no importables los hosts sin dirección y descarta con aviso los túneles sin destino; el error nombra el elemento y la vista previa no se cierra al fallar ([DT-101](auditoria-0.4-hallazgos.md#dt-101)).
- **Transferencias:** una subida «en sitio» empezada se recuerda, y el reintento no la da por omitida ([DT-103](auditoria-0.4-hallazgos.md#dt-103)); una carpeta termina «Hecho, con N sin copiar» en lugar de fallar entera por un enlace roto, sin copiar nunca un enlace que sale de la carpeta ([DT-104](auditoria-0.4-hallazgos.md#dt-104)). Esto cambia la decisión SF-5: es otra [decisión](#decisiones-que-hacen-falta).
- **Edición remota:** cancelar un conflicto no mueve la referencia, así que el siguiente guardado vuelve a preguntar ([UI-101](auditoria-0.4-hallazgos.md#ui-101)); cerrar la pestaña o salir con una subida fallida o en conflicto pregunta antes de borrar la copia ([UI-102](auditoria-0.4-hallazgos.md#ui-102)); y la pregunta de conflicto deja de estar atada a una vista ya desmontada ([UI-126](auditoria-0.4-hallazgos.md#ui-126)).
- **Teclado del SFTP:** el panel no trata las teclas cuando el foco está en uno de sus campos ([UI-103](auditoria-0.4-hallazgos.md#ui-103)) y solo pide el foco cuando cambia el lado activo y su ruta es la actual ([UI-104](auditoria-0.4-hallazgos.md#ui-104)). Los dos empiezan por la prueba: están deducidos del modelo de foco de Flutter, sin ejecutar.
- **Terminal local:** un hilo escritor por PTY con cola acotada, como ya tienen SSH y serie; antes, medir a partir de cuánto texto se congela ([TM-101](auditoria-0.4-hallazgos.md#tm-101)).
- **Móvil:** `SessionKeeper` por encima de la bifurcación entre teléfono y escritorio, y enviando siempre el primer recuento ([MV-101](auditoria-0.4-hallazgos.md#mv-101)); y probar en el simulador si el Retorno de iOS manda dos Intros, para dejar una sola vía ([MV-102](auditoria-0.4-hallazgos.md#mv-102)).

**Puerta:**
- pruebas nuevas: un túnel importado con `127.0.0.1` sigue en este equipo tras editarle el nombre; un vault con un registro mal formado y otro con una fila dañada desbloquean, avisan y dejan exportar el resto; una reconexión con el vault bloqueado vuelve al desbloquear; con dos claves del mismo origen, renombrar una no toca la otra; 40 sesiones de PuTTY con una sin dirección importan 39 y nombran la otra; una subida en sitio cortada y reintentada con «solo si es más nuevo» no termina «Hecho»; una carpeta con un enlace roto termina con uno sin copiar; cancelar un conflicto y volver a guardar pregunta otra vez; Retroceso en el filtro del SFTP borra una letra; un diálogo conserva el foco tras un aviso del controlador; un pegado de 1 MiB en un terminal local con `sleep 600` vuelve en milisegundos; con 800×360 el canal `openward/sessions` recibe el recuento;
- en el simulador de iOS, un Retorno es un Intro;
- la 0.4.0-beta.5 publicada.

**Qué deja hecho: vault y reconexión** (SG-102, SG-103, SG-108, SG-123, DT-102, DT-122 y CX-101). Los siete se reprodujeron con una prueba antes de tocar el código.
- **Cuarentena** (`openward-vault::quarantine`, `openward-app::{protected, logs, quarantine}`): si la cabecera y los metadatos privados abren, el vault se desbloquea. Una fila, un documento local o un registro que no autentican se quedan en su sitio, sin usarse, borrarse ni reescribirse. Lo que depende de una fila apartada falla y lo dice, en vez de seguir sin ella: un host no se conecta con otra identidad ni se salta un salto.
- **El aviso:** al desbloquear, cuántos son, y una lista con cuáles y por qué, también en Ajustes → Seguridad. Desde ahí se reintenta, se enseña la carpeta o se descarta, con confirmación. Lo que se hizo mientras el historial estaba apartado se une a él cuando vuelve a abrirse.
- **Copias:** se exporta el resto, y el diálogo dice antes y después cuántos registros quedan fuera. Una fila con el cifrado bueno y la firma mala se puede usar, pero no va en la copia y se cuenta.
- **Confianza en los hosts** (`Verdict::Unconfirmed` en `openward-ssh`): una fila apartada podría ser la clave conocida o revocada de un host. Mientras haya alguna, solo se conecta sin preguntar a los hosts cuya clave está fijada en OpenWard; «Aceptar nuevas» pregunta, y lo que solo avalan `~/.ssh/known_hosts` o una autoridad se confirma una vez con cualquier política. «Estricta» sigue rechazando lo desconocido, y una clave cambiada o revocada se sigue rechazando.
- **Contraseña o kit incorrectos** (`Error::Credential`, `VaultErrorKind::Credential`): tienen su propio error al desbloquear, al cambiar la contraseña, al exportar en claro y al abrir una copia. La app deja de mandar a revisar el disco.
- **Borrar un registro:** `<id>.key` va el último, y solo si los demás archivos se borraron.
- **`vault.security.json` ilegible:** vale el plazo por defecto, 15 minutos.
- **Claves del vault** (`create_secret`, `update_secret`): cada clave guardada es un elemento propio; renombrar y cambiar la frase actualizan por id. En los vaults que ya tenían dos secretos con el mismo vínculo se conservan los dos.
- **Reconexión con el vault bloqueado** (`openward-app::reconnect`): terminal y SFTP quedan «a la espera de desbloqueo», sin gastar intentos, y siguen al desbloquear. Si el host se borró con el vault abierto, la conexión se cierra y lo dice.

**Queda dicho, sin arreglar aquí:**
- Una revocación perdida cuya clave también está fijada en OpenWard no se puede echar en falta. Una fila borrada del todo, en vez de dañada, tampoco: el número de filas no está autenticado.
- La copia no lleva escrito que le faltan registros: solo lo dice la app al hacerla.
- Un vault sin cifrar con una fila mal formada se abre, pero no se puede cifrar: la conversión sigue exigiendo leerlas todas.

**Qué deja hecho, parte de SFTP** (DT-103, DT-104, UI-101, UI-102, UI-103, UI-104 y UI-126):
- **Lo que no se puede copiar se deja, y se dice** ([DT-104](auditoria-0.4-hallazgos.md#dt-104)). `openward-sftp::transfer` separa la falta de un elemento de la del trabajo. Se saltan un enlace roto, uno que sale de la carpeta, un archivo o una subcarpeta sin permiso de lectura, un enlace a un dispositivo y un nombre que el otro lado no admite. El trabajo termina «Hecho, con N sin copiar»; la fila enseña el primero y por qué, y «Ver cuáles» los enseña todos (los 200 primeros si son más; el recuento es completo). Una carpeta que se deja cuenta como una, con todo lo que lleva, y no se crea vacía. «Reanudar» no vuelve a ellos.
- **Lo que sigue siendo un fallo del trabajo:** la conexión, el disco lleno, el destino elegido, no poder escribir en el destino, un archivo que cambia mientras se copia, cualquier error sin un motivo claro, y todo lo que le pase al elemento que se eligió copiar.
- **El confinamiento no cambia** (SF-5): un enlace que sale de la carpeta no se sigue ni se copia al subir, ni se escribe a través de él al bajar; elegirlo a propósito sigue copiando su destino. Las dos pruebas que exigían el fallo eran `transfers_reject_escaping_links_but_accept_an_explicit_selection` y `walks_a_folder_several_listings_at_once`, y conservan que el archivo de fuera no se lee ni se toca. Dos límites que ya estaban: al bajar, los enlaces del servidor se siguen dentro del servidor; y un enlace absoluto cuenta como «hacia fuera» aunque apunte dentro de la carpeta.
- **Una subida en sitio a medias no se da por buena** ([DT-103](auditoria-0.4-hallazgos.md#dt-103)). El trabajo recuerda qué archivos del servidor ha empezado a escribir encima y no ha terminado. Al reanudar los acaba, también con «solo si es más nuevo»; si se para (fallo, pausa o cancelación), la cola nombra el archivo incompleto, y salir de la app lo avisa. **No cubierto:** la cola no se guarda en disco, así que si la app muere a mitad ese recuerdo se pierde. Una copia lanzada de nuevo vuelve a preguntar por el conflicto, y «solo si es más nuevo» la daría por hecha.
- **Un corte se nota enseguida:** al perder la conexión durante una subida, el trabajo esperaba 60 s la respuesta al cierre del archivo antes de decirlo. Salió al medir estas pruebas; ya no espera.
- **Edición remota** ([UI-101](auditoria-0.4-hallazgos.md#ui-101), [UI-126](auditoria-0.4-hallazgos.md#ui-126)). Cancelar un conflicto deja la referencia donde estaba y el siguiente guardado vuelve a preguntar. La pregunta es de la app, no de la vista: sale con otra pestaña delante. La barra de ediciones dice el motivo de un fallo, con «Reintentar», o que hay un conflicto, con «Subir el mío encima».
- **Cerrar con cambios sin subir pregunta** ([UI-102](auditoria-0.4-hallazgos.md#ui-102)): subir ahora, guardar en otra carpeta (sin pisar nada) o descartar, al cerrar la pestaña y al salir. Lo guardado hace un momento sube sin preguntar, con 2 s de margen. También pregunta por un archivo que se dejó de seguir y luego cambió. **No cubierto:** si la app muere, el arranque siguiente borra las copias, como antes. Con el vault bloqueado, la pregunta al salir tiene el problema de [UI-127](auditoria-0.4-hallazgos.md#ui-127) (Q2).
- **Teclado del SFTP** ([UI-103](auditoria-0.4-hallazgos.md#ui-103), [UI-104](auditoria-0.4-hallazgos.md#ui-104)): los dos se reprodujeron al ejecutarlos. Con el cursor en el filtro, Intro subía el archivo seleccionado; y cada aviso de la conexión quitaba el teclado al diálogo abierto y también al buscador de hosts. Ahora el filtro se queda con las teclas que escriben (las flechas y Esc siguen siendo del panel), una tarjeta se queda con todas, y el panel solo toma el foco al pasar a ser el lado activo o cuando no lo tiene nadie.
- **Pruebas:** las del motor corren contra los cuatro servidores de S2; `test/sftp_keys_test.dart` y `test/remote_edit_test.dart` usan un servidor en memoria (`test/sftp_fakes.dart`). Las que comprueban cada hallazgo fallaron antes de su arreglo.

**Qué deja hecho, parte de túneles, importación, terminal local y móvil** (SG-101, DT-101, TM-101, MV-101 y MV-102):
- **Un túnel escucha donde decía** ([SG-101](auditoria-0.4-hallazgos.md#sg-101)). El núcleo dice el alcance de cada túnel (`ListenScope`: este equipo, toda la red o una dirección concreta) y el editor guarda la dirección tal cual si no se toca el selector. Antes, al editar el nombre, `127.0.0.1`, `localhost`, `::1`, `*` y una IP concreta se guardaban como `0.0.0.0`. Una dirección concreta tiene su propio segmento, y la lista enseña la dirección real. **No cubierto:** los túneles que ya se guardaron como `0.0.0.0` se quedan así, porque no se distinguen de los que se abrieron a propósito; la lista los señala ahora en ámbar con «Toda la red local».
- **Un elemento inválido no tumba la importación** ([DT-101](auditoria-0.4-hallazgos.md#dt-101)). `Bundle::normalize` pasa por lo leído de cualquier programa: marca como no importable un host sin dirección, y quita con aviso un túnel sin destino, un salto a sí mismo y un snippet vacío. Si el vault rechaza algo, el error nombra el elemento y la vista previa sigue abierta. Se confirmó también con `~/.ssh/config`: un `ProxyJump` al propio host, o un `LocalForward` sin destino o al puerto 0, hacían fallar la importación entera. **Deuda:** `openward-app::programs::refusal` repite las reglas del vault para poder nombrar el elemento; una prueba compara sus textos con los del vault.
- **El terminal local no para la ventana** ([TM-101](auditoria-0.4-hallazgos.md#tm-101)). Medido con `sleep 600` en primer plano: en macOS la escritura se bloquea ya con 1.023 bytes (con 1.000, no) y en Linux entre 8 y 16 KiB. En modo línea, una sola línea larga no bloquea: el núcleo descarta lo que sobra. El interbloqueo que la ficha deducía existe: un programa que pregunta `ESC[6n` durante un pegado seguía parado a los 40 s. Cada PTY tiene ahora un hilo escritor, y teclas, pegado y respuestas van por la misma cola, en orden. Caben 4 MiB, más 1 MiB reservado a las respuestas; un pegado que no cabe no se envía a medias y el panel lo dice, también en SSH y serie, que lo descartaban en silencio.
- **Cerrar el panel no espera al escritor.** En Linux, una escritura parada en el PTY seguía así 3 s después de morir el programa; `openward-pty` escribe ahora sin bloquear y comprueba cada 250 ms que el programa sigue ahí. **Límite:** Ctrl+C va detrás de lo pegado, así que con un pegado grande sin leer no llega al programa; queda cerrar el panel.
- **El sistema sabe cuántas sesiones hay en cualquier formato** ([MV-101](auditoria-0.4-hallazgos.md#mv-101)): `SessionKeeper` envuelve la ventana entera en un móvil, sobrevive a los giros y envía siempre el primer recuento, también el 0.
- **Un Retorno en iOS es un Intro** ([MV-102](auditoria-0.4-hallazgos.md#mv-102)). Confirmado en el simulador (iPhone 17 Pro, iOS 26.5, teclado en pantalla, `cat -A` por SSH): salían dos, porque con la acción `newline` el motor de Flutter avisa y además inserta el salto. El terminal pide `done` en todas partes, como ya hacía en Android; repetida la prueba, sale uno. La tecla se dibuja ahora como ✓.
- **Pruebas:** `tunnel_editor_test`, `import_failure_test`, `input_lost_test`, `session_keeper_test` y `return_key_test` en la app; las del núcleo están en `openward-import`, `openward-app` y `openward-pty`. **Sin probar:** nada de esto en un teléfono o una tableta de verdad, ni el servicio de Android en el emulador.

Todos los hallazgos del hito: CX-101, SG-101, SG-102, SG-103, SG-108, SG-123, DT-101, DT-102, DT-103, DT-104, DT-122, TM-101, UI-101, UI-102, UI-103, UI-104, UI-126, MV-101, MV-102.

### Lo que dejó la revisión de Q0 y Q1

Las seis PR se revisaron juntas antes de fusionarlas. Lo que sigue es menor, no frena la 0.4.0-beta.5 y no cuenta en los 378 hallazgos. Está comprobado leyendo el código de `main` (`56ea837`), sin una prueba que lo reproduzca, salvo la última fila, que sale de ejecutarla.

| Área | Qué pasa | Dónde | Hito |
|---|---|---|---|
| Vault | Una clave SSH del vault dañada se salta sin decirlo: la conexión prueba la siguiente o falla como si no hubiera clave. | `openward-app/src/connect.rs` (`load_key`), `vault_keys.rs` | Q2 |
| Vault | Descartar una fila de la que no se lee ni el id trata como perdidos también los elementos auténticos de una versión más nueva: borra los túneles y quita los grupos e identidades que apuntan a ellos. | `openward-vault/src/quarantine.rs` (`discard_set_aside`) | Q2 |
| Vault | Un elemento auténtico de una versión más nueva hace dudar de las claves de host como si estuviera dañado, y la pregunta habla de «registros dañados». | `openward-vault/src/quarantine.rs` (`host_keys_in_doubt`) | Q2 |
| SFTP | «El resto está copiado» no es cierto si la carpeta que se sube tiene enlaces a carpetas o archivos especiales: se omiten sin contarlos. | `openward-sftp/src/transfer_local.rs`, `app/lib/sftp/queue_view.dart` | Q3 |
| SFTP | El tamaño de «Hecho, con N sin copiar» incluye lo que no se ha copiado. | `openward-sftp/src/transfer.rs` (`settle`), `app/lib/sftp/queue_view.dart` | Q3 |
| SFTP | «A medias en el servidor», y la pregunta al salir, siguen ahí aunque otra copia haya terminado ese archivo. | `openward-sftp/src/transfer.rs`, `app/lib/tabs/close_guard.dart` | Q3 |
| Importadores | Con dos perfiles de Tabby con el mismo id, los túneles del segundo acaban en el primero. | `openward-import/src/bundle.rs` (`normalize`), `tabby.rs` | Q3 |
| Terminal | En iOS, una letra coreana escrita con un vaciado del campo aún en camino no compone la sílaba. | `app/lib/terminal/terminal_pane.dart` | Se queda: ver Q4 |
| Avisos | Un error de la interfaz que se repite antes de 5 segundos no vuelve a avisar, aunque venga de otra acción. Sí se cuenta en el informe. | `app/lib/core/recent_errors.dart` | Hecho, en Q6 |
| Release | Si la consulta a GitHub falla, el guion cree que no hay borrador y crea otro para el mismo tag. | `.github/scripts/draft-release.sh` | Q7 |
| Pruebas | `a_socks_tunnel_takes_a_browser_s_load` falla en macOS cerca de una de cada diez veces (4 de 40 en `main`), con «Connection reset by peer». Es la cola de espera de macOS y no el túnel: ver «Los archivos abiertos en macOS». | `openward-app/tests/servers.rs` | Hecho, después de Q5 |

### Q2 · Vault cifrado y móvil (~41 jornadas)

Lo que tiene que estar cerrado antes de validar la v0.4 con uso real (#37) y de probar en teléfonos de verdad (#68). Sale entero en la 0.4.0-beta.6; de su puerta quedan las pruebas de #37 y las de un teléfono.
- **Decisiones de formato, lo primero:** qué lleva la copia `.owvault` y qué dicen el ADR-004 y la spec ([SG-106](auditoria-0.4-hallazgos.md#sg-106)); normalizar la contraseña a NFC bajo una marca de versión ([SG-111](auditoria-0.4-hallazgos.md#sg-111)); decir en la app que cambiar la contraseña no rota claves, y decidir si la rotación se construye ([SG-110](auditoria-0.4-hallazgos.md#sg-110)); y revisar el orden y la vigencia de la calibración de Argon2id ([SG-107](auditoria-0.4-hallazgos.md#sg-107)).
- **Bloqueo:** el orden de los candados y el temporizador de inactividad, que hoy pide escritura cada segundo ([SG-104](auditoria-0.4-hallazgos.md#sg-104)); un reloj que cuente el tiempo en suspensión ([SG-105](auditoria-0.4-hallazgos.md#sg-105)); el bloqueo de pantalla en Linux con logind ([BR-111](auditoria-0.4-hallazgos.md#br-111)); que bloquear no cierre lo que se estaba editando ([UI-107](auditoria-0.4-hallazgos.md#ui-107)); y lo que hoy queda desfasado o a la vista al bloquear y desbloquear: Registros, la cola de transferencias, la confirmación de salida y el diálogo de importación ([RG-104](auditoria-0.4-hallazgos.md#rg-104), [DT-112](auditoria-0.4-hallazgos.md#dt-112), [UI-127](auditoria-0.4-hallazgos.md#ui-127), [UI-106](auditoria-0.4-hallazgos.md#ui-106)).
- **Alta, kit y copias:** un fallo al confirmar el kit no obliga a repetirlo todo ([SG-109](auditoria-0.4-hallazgos.md#sg-109)); exportar sobre un archivo que ya existe funciona ([DS-102](auditoria-0.4-hallazgos.md#ds-102)); restaurar una copia dice antes, y no al final, que necesita un vault nuevo ([DS-101](auditoria-0.4-hallazgos.md#ds-101)), y no falla entera por una ficha antigua ([DT-124](auditoria-0.4-hallazgos.md#dt-124)) ni se rechaza siempre tras «Continuar sin cifrado» ([DT-125](auditoria-0.4-hallazgos.md#dt-125)); los mensajes de alta, contraseña y copias dicen qué falta ([DS-108](auditoria-0.4-hallazgos.md#ds-108)); y el error de la pantalla de bloqueo se anuncia y deja el foco en el campo ([DS-111](auditoria-0.4-hallazgos.md#ds-111)).
- **Durabilidad:** `fullfsync` en macOS e iOS para las escrituras del vault ([DT-123](auditoria-0.4-hallazgos.md#dt-123)).
- **Claves del vault:** la lista de identidades deja de marcar como «falta» las que están en el vault ([DT-106](auditoria-0.4-hallazgos.md#dt-106)); «Importar» no se queda desactivado tras elegir un archivo ([UI-105](auditoria-0.4-hallazgos.md#ui-105)).
- **Pruebas del formato:** vaults de las versiones publicadas después de la 0.3.1 ([PR-102](auditoria-0.4-hallazgos.md#pr-102)), fixtures congeladas de los datos locales protegidos ([PR-107](auditoria-0.4-hallazgos.md#pr-107)) y las rutas de fallo de los diálogos de seguridad ([PR-114](auditoria-0.4-hallazgos.md#pr-114)).
- **Móvil:** el vault se bloquea aunque el dispositivo se bloquee con la app ya suspendida ([MV-103](auditoria-0.4-hallazgos.md#mv-103)); R8 no renombra `VaultKeystore`, al que solo se llama por JNI ([MV-105](auditoria-0.4-hallazgos.md#mv-105)); el servicio en primer plano cuenta trabajo vivo, con SFTP y túneles, y no pestañas ([MV-106](auditoria-0.4-hallazgos.md#mv-106)); Atrás no cierra las sesiones en Android 9 a 11 ([MV-107](auditoria-0.4-hallazgos.md#mv-107)); un teléfono en horizontal sigue siendo un teléfono, con su barra de teclas ([MV-108](auditoria-0.4-hallazgos.md#mv-108)); el Ctrl fijo y la repetición de las flechas en la barra ([MV-109](auditoria-0.4-hallazgos.md#mv-109), [MV-110](auditoria-0.4-hallazgos.md#mv-110)); un toque no abre un enlace sin enseñar antes adónde lleva ([MV-104](auditoria-0.4-hallazgos.md#mv-104)); «Guardar en…» no copia en el hilo principal ([MV-111](auditoria-0.4-hallazgos.md#mv-111)); y los controles tienen medidas táctiles ([DS-126](auditoria-0.4-hallazgos.md#ds-126)).

**Puerta:**
- las decisiones de formato escritas en el ADR-004 y en `spec/`, con vectores no ASCII para la contraseña;
- un vault creado con una contraseña con tilde descompuesta se abre tecleando la precompuesta;
- un editor de host abierto sobrevive a un bloqueo por inactividad con lo tecleado;
- exportar una copia dos veces con el mismo nombre funciona;
- `released_vaults` abre vaults de la 0.3.4 y de las betas de la 0.4;
- en el emulador, una build de release de Android desbloquea con el Keystore; `mobile_test.dart` pasa con 800×360;
- la semana de uso cifrado y la recuperación independiente de #37 se hacen sobre la versión que sale de este hito.

**Qué deja hecho, parte de bloqueo** ([SG-104](auditoria-0.4-hallazgos.md#sg-104), [SG-105](auditoria-0.4-hallazgos.md#sg-105), [BR-111](auditoria-0.4-hallazgos.md#br-111), [UI-106](auditoria-0.4-hallazgos.md#ui-106), [UI-107](auditoria-0.4-hallazgos.md#ui-107), [UI-127](auditoria-0.4-hallazgos.md#ui-127), [UI-150](auditoria-0.4-hallazgos.md#ui-150), [DT-112](auditoria-0.4-hallazgos.md#dt-112), [RG-104](auditoria-0.4-hallazgos.md#rg-104), [RG-119](auditoria-0.4-hallazgos.md#rg-119) y [MV-103](auditoria-0.4-hallazgos.md#mv-103)). Cada uno tiene una prueba que falló antes del arreglo, salvo los dos que dependen del sistema (BR-111 y MV-103), que se cuentan aparte.
- **Lo que se estaba editando sigue ahí** ([UI-107](auditoria-0.4-hallazgos.md#ui-107)). Bloquear esconde las pantallas en vez de cerrarlas: un editor de host a medias vuelve con lo escrito y con el cursor donde estaba. Solo se cierra lo que enseña o pide un secreto: el kit, la contraseña, las copias, una clave pegada y las peticiones de credencial, con lo que tuvieran encima (`app/lib/security/lock_routes.dart`). Se reconocen por lo que contienen, no por una lista de pantallas: cualquier campo oculto cuenta. Un diálogo nuevo con un secreto de otra forma se envuelve en `ClosesOnLock`.
- **Salir con el vault bloqueado** ([UI-127](auditoria-0.4-hallazgos.md#ui-127)). La pregunta sale delante de la pantalla de bloqueo, una sola vez aunque se pida varias. Dice cuántas sesiones, transferencias y túneles hay, y cuántos archivos remotos tienen cambios sin subir, sin nombrar ninguno. Antes salía detrás y la app parecía no hacer caso.
- **Transferencias y edición remota** ([DT-112](auditoria-0.4-hallazgos.md#dt-112)). El núcleo distingue «bloqueado» de «no hay nada». La cola conserva lo que enseñaba y sigue al desbloquear; una subida cortada por el bloqueo espera y acaba, sin fallo ni conflicto falso.
- **Registros** ([RG-104](auditoria-0.4-hallazgos.md#rg-104), [RG-119](auditoria-0.4-hallazgos.md#rg-119), [UI-150](auditoria-0.4-hallazgos.md#ui-150)). Al bloquear se sueltan la lista, la búsqueda y la grabación abierta; al desbloquear se leen otra vez, y el visor sigue por donde iba. Ajustes ya no enseña el error interno al leer cuánto ocupan.
- **Importar** ([UI-106](auditoria-0.4-hallazgos.md#ui-106)). El progreso se cierra a sí mismo y no lo que haya encima. Si la lectura acaba o falla con el vault bloqueado, el resultado espera al desbloqueo.
- **El candado del acceso** ([SG-104](auditoria-0.4-hallazgos.md#sg-104), `AccessGate`). Desde que empieza un bloqueo no se dan permisos de lectura: se rechazan en vez de hacer cola. Solo espera el bloqueo, y a los que ya había. El temporizador no pide escritura si no se ha cumplido el tiempo. Abrir una terminal local persistente o listar las que hay suelta el permiso antes del trabajo lento y lo revalida al acabar: el bloqueo ya no espera esos segundos, y la shell que estaba arrancando se cierra en vez de quedarse sin dueño.
- **El tiempo sin uso cuenta la suspensión** ([SG-105](auditoria-0.4-hallazgos.md#sg-105)): vale el mayor de dos relojes, el monótono y el del sistema. Atrasar el reloj no retrasa el bloqueo; adelantarlo solo puede bloquear antes.
- **Linux** ([BR-111](auditoria-0.4-hallazgos.md#br-111), `app/linux/runner/session_lock.cc`): escucha `Lock` y `LockedHint` de su propia sesión de logind. `tool/test-linux-runner.sh` lo prueba contra un logind simulado, sin Flutter ni ventana, y corre en la CI. Pasa en Ubuntu 22.04 y 24.04.
- **iOS** ([MV-103](auditoria-0.4-hallazgos.md#mv-103)): al volver de estar suspendida, la app deja puesta la portada negra hasta que el núcleo ha mirado el tiempo sin uso y el resultado está en la pantalla. No bastaba con esperar a que Flutter construyera el fotograma: iOS le quita la superficie de dibujo en segundo plano y se la devuelve al activarse la app, y lo dibujado antes se pierde. Por eso se pregunta al activarse y se espera también a la GPU; sin eso, las grabaciones enseñaban el editor unos fotogramas antes de la pantalla de bloqueo. Probado en el simulador (iPhone 17e, iOS 27.0) con el bloqueo a 1 minuto y grabando la pantalla: en tres vueltas seguidas tras más de ese tiempo, una de ellas con el Mac cargado, lo primero que se ve es la pantalla de bloqueo, y al desbloquear el editor de host que había a medias sigue ahí con lo escrito. Volviendo a los pocos segundos, sale el editor con su teclado. Al pasar al fondo la app suelta el teclado: va por encima de la portada y, al volver, su barra de sugerencias enseñaba un instante la última palabra escrita.

**Diferencias con el plan, parte de bloqueo:**
- **UI-107 no era solo el `popUntil`.** Al bloquear también se vaciaban las listas de hosts, y el editor escondido fallaba al redibujarse sin sus grupos. Por eso los nombres, las direcciones y las etiquetas ya leídos se quedan en memoria durante el bloqueo, sin verse, y se releen al desbloquear. Está dicho en `spec/vault-session-v1.md` y en el [modelo de amenazas](../THREAT_MODEL.md).
- **SG-104, sin interbloqueo reproducible desde fuera.** Se reprodujo en el candado, no en la app. Esta parte cubre el candado, el temporizador y las terminales locales; el orden de los candados en las rutas que derivan la clave va en la parte de formato.
- **BR-111, por otro camino.** La ficha proponía suscribirse a `/session/auto`; logind emite desde la ruta real de la sesión, así que hay que preguntarla antes. **No cubierto:** `swaylock` o `hyprlock` lanzados directamente, sin `loginctl lock-session`, no avisan a nadie; ahí queda el tiempo sin uso. No se ha probado en un escritorio con Sway o Hyprland.
- **RG-104 pasaba en otro momento.** Al abrir la app bloqueada no se monta nada, así que la lista no puede quedarse vacía entonces. Se quedaba si un registro cambiaba con el vault bloqueado.
- **Sin probar en equipos de verdad:** la suspensión de un ordenador (SG-105, probado con relojes simulados) ni un iPhone bloqueado (MV-103, solo en el simulador). Las dos están en [prueba-v0.4](prueba-v0.4.md). Con el bloqueo automático en «Nunca», o si la app de iOS vuelve antes del tiempo elegido, no hay forma de saber que el teléfono estuvo bloqueado.
- **UI-127** se ha probado con las llamadas que hace el sistema, no con ⌘Q ni cerrando la sesión de macOS.
- **De paso, el pie de atajos de Inicio.** Con los de PC («Ctrl+Mayús+T») se salía por la derecha en una ventana pequeña con el texto grande. Lo destaparon estas pruebas en la CI de Linux y Windows. Ahora baja de línea. Queda la cabecera de Inicio, que se corta 25 píxeles con la ventana en su mínimo y el texto al 200 %.

**Qué deja hecho, parte de formato, contraseñas y copias** (la mitad de SG-104 que es el orden de los candados, SG-106, SG-107, SG-110, SG-111, SG-120, SG-121, DT-125, DS-101, DS-102, MV-115 y PR-102):
- **La copia dice lo fuerte que es** ([SG-106](auditoria-0.4-hallazgos.md#sg-106)). Una `.owvault` normal lleva la caja que depende de la contraseña, y el ADR-004 decía lo contrario: están corregidos el ADR, las specs y el modelo de amenazas. Al exportar, la app lo avisa y ofrece la copia «solo kit» (`OWVA` 2), que no lleva esa caja. Al restaurar pide solo lo que abre ese archivo.
- **La misma contraseña abre con cualquier teclado** ([SG-111](auditoria-0.4-hallazgos.md#sg-111)): NFC desde la versión 2 de `OWKB` y `OWRP`. En los vaults de antes se prueba lo tecleado, su NFC y su NFD; una contraseña ASCII sigue costando una sola derivación. Los vectores salen de cajas cerradas por la 0.4.0-beta.5 y de OpenSSL.
- **Argon2id sube la memoria antes que las pasadas, y se revisa** ([SG-107](auditoria-0.4-hallazgos.md#sg-107)): este Mac pasa de 128 a 256 MiB con la misma espera. Tras desbloquear con contraseña, si el equipo da para más, se vuelve a cerrar la misma caja en segundo plano. Al medirlo salió que un solo pico de carga dejaba una calibración a medias; ya no ([evidencia](../evidence/kdf-calibration-v0.4.md)). Sin memoria para probar más, vale lo ya medido ([SG-121](auditoria-0.4-hallazgos.md#sg-121)).
- **Un orden para los candados** ([SG-104](auditoria-0.4-hallazgos.md#sg-104)): el acceso va siempre antes que el vault, y cambiar la contraseña, exportar o restaurar no derivan con ninguno cogido. El interbloqueo se reprodujo antes del arreglo. El temporizador de inactividad va en otra parte.
- **Vault nuevo y restaurar** ([SG-110](auditoria-0.4-hallazgos.md#sg-110), [DS-101](auditoria-0.4-hallazgos.md#ds-101)). Los diálogos de contraseña y de kit dicen que las claves no cambian. Ajustes › Seguridad guía el camino: copia, qué la abre, preparar y volver a abrir. El vault anterior se aparta entero, sin borrar nada, y se elimina solo si se pide. Restaurar está también en la primera pantalla y en la guía inicial, y no se ofrece donde iba a fallar.
- **«Continuar sin cifrar» ya no impide restaurar** ([DT-125](auditoria-0.4-hallazgos.md#dt-125)): la marca de esa elección contaba como datos del usuario.
- **Exportar dos veces con el mismo nombre funciona** ([DS-102](auditoria-0.4-hallazgos.md#ds-102)): una copia entera sustituye a otra copia del mismo tipo. Una a la que le faltan registros no sustituye a ninguna, y ni un vault, ni un enlace, ni un archivo ajeno, ni el PDF de un kit se reemplazan nunca. El nombre propuesto lleva fecha y hora.
- **Lo que no se guardó no se da por guardado** ([MV-115](auditoria-0.4-hallazgos.md#mv-115)): en el teléfono, cerrar la hoja «Guardar en…» se dice, tanto con la copia como con el PDF del kit.
- **Vaults de versiones publicadas** ([PR-102](auditoria-0.4-hallazgos.md#pr-102)): `released_vaults` abre uno de la 0.3.4-beta.4 y dos de la 0.4.0-beta.5, uno con contraseña y otro protegido por el equipo, escritos con el código de cada tag.

**Diferencias con el plan:**
- El registro del desbloqueo del sistema se liga ahora a la identidad del vault y no a la cabecera entera; si no, revisar Argon2id lo habría dejado inservible.
- Un vault protegido por esta versión, o al que se le cambie aquí la contraseña, no se abre con la 0.4.0-beta.5 ni con ninguna anterior: lo rechazan como formato más nuevo.
- No hay «volver al vault anterior» dentro de la app: se puede ver su carpeta y eliminarla.

**Sin probar:** el camino «vault nuevo y restaurar» en la app de verdad, en ninguna plataforma; sus piezas están probadas en el núcleo y con widgets. La calibración y la hoja «Guardar en…», en un teléfono.

**Qué deja hecho, parte de claves SSH** (SG-117, SG-118, SG-119, DT-106, DT-136, DT-137, DT-141, DT-142, DT-146, DT-148, UI-105, UI-140, DS-128 y DS-134, y la primera fila de «Lo que dejó la revisión de Q0 y Q1»):
- **Una clave guardada se reconoce en todas partes** ([DT-106](auditoria-0.4-hallazgos.md#dt-106), [DT-146](auditoria-0.4-hallazgos.md#dt-146)). Un solo sitio (`keys::key_info`) resuelve las referencias a archivos, `vault:` y `enclave:`, y lo usan la lista de identidades, su editor y el selector. Las del vault dicen su tipo como las de archivo («Ed25519», «RSA 4096») y salen por su nombre.
- **Una clave dañada se dice, y no se salta.** Claves la enseña como «Dañada: no se puede leer», con «Eliminar» como única acción, y las identidades avisan. Al conectar, el intento se para al llegar a ella con el mismo aviso que ya había para lo dañado, sin probar las siguientes ni pedir una frase de paso que no serviría. Es la regla de Q1: lo que depende de algo dañado falla y lo dice.
- **Borrar una clave guardada la quita de quien la usaba** ([DT-148](auditoria-0.4-hallazgos.md#dt-148)), en la misma escritura. Una referencia que ya estuviera huérfana se salta como un archivo que falta; antes, una `enclave:` cortaba el intento diciendo que el vault estaba bloqueado. Los textos ya no enseñan la referencia ni proponen copiarla ([DS-134](auditoria-0.4-hallazgos.md#ds-134)).
- **Renombrar y borrar comprueban lo que tocan** ([DT-141](auditoria-0.4-hallazgos.md#dt-141)): ni nombres vacíos o repetidos, ni borrar como clave un secreto que no lo es.
- **`authorized_keys` se conserva byte a byte** ([DT-136](auditoria-0.4-hallazgos.md#dt-136)), salvo la línea nueva y el salto que le falte a la última. Además, una clave en una línea comentada ya no cuenta como instalada.
- **Los archivos de clave** ([DT-137](auditoria-0.4-hallazgos.md#dt-137), [SG-117](auditoria-0.4-hallazgos.md#sg-117), [SG-118](auditoria-0.4-hallazgos.md#sg-118)) pasan todos por `private_file.rs`: nacen privados, se sincronizan antes de tomar su nombre, y un cambio de frase cortado a medias no deja una segunda clave en la lista. Exportar lo hace ahora el núcleo, y si el disco no guarda permisos la app dice que otros pueden leer la copia. En Windows se fija una ACL solo para el usuario, el sistema y los administradores. La vista previa de una importación ya no promete «que solo podrás leer tú» y avisa si la clave quedará sin cifrar.
- **Importar una clave** ([UI-105](auditoria-0.4-hallazgos.md#ui-105), [SG-119](auditoria-0.4-hallazgos.md#sg-119), [DT-142](auditoria-0.4-hallazgos.md#dt-142)): elegir un archivo deja usar «Importar» también hacia el vault, enseña cuál es y permite quitarlo. Solo entra una clave privada entera; un archivo de más de 1 MiB no se lee, y el teclado no aprende lo pegado.
- **Cancelar y confirmar** ([UI-140](auditoria-0.4-hallazgos.md#ui-140), [DS-128](auditoria-0.4-hallazgos.md#ds-128)): «Subir a un servidor» se cancela con el botón o con Esc mientras escribe, y borrar una credencial pregunta antes con su nombre.
- **Pruebas:** las del núcleo, junto al código; las de la app, en `key_files_test` e `identities_test`. Fallaron contra el código anterior tres de los archivos de clave y cinco de las claves del vault. Las de la interfaz se comprobaron al revés: deshecho cada arreglo en una copia, falla la suya; sin el límite de tamaño, el diálogo se queda colgado con un archivo de 3 MiB. Las demás prueban funciones que antes no existían.

**Diferencias, parte de claves SSH:**
- UI-140 no colgaba para siempre: cada petición SFTP vence a los 60 s. Al cancelar no se cierra el diálogo; dice que la clave puede haber quedado puesta si el servidor llegó a escribirla.
- DS-134 no debería verse como dice la ficha (al restaurar una copia en otro Mac): según el código, la copia lleva la ficha de la clave de Secure Enclave y la lista la da por presente. No se ha ejecutado con dos equipos. Sí se veía con una clave ya borrada.
- Fuera de ficha: exportar una clave del vault fallaba siempre al aceptar «Reemplazar»; y el diálogo de Linux, que no pregunta antes de reemplazar, ahora sí lo hace.
- De [DS-131](auditoria-0.4-hallazgos.md#ds-131) solo entra la parte del diálogo de importación.
- **Sin probar:** la ACL de Windows en un equipo real, con perfil normal o redirigido (la cubre una prueba que solo corre en la CI de Windows), y ninguna de estas pantallas en un teléfono.

**Qué deja hecho, parte móvil** (MV-104 a MV-114, MV-116 a MV-119 y DS-126):
- **Un teléfono girado sigue siendo un teléfono** ([MV-108](auditoria-0.4-hallazgos.md#mv-108)): manda el lado corto (menos de 600), y la barra de teclas sale debajo de toda sesión, también en tabletas. A lo alto no cabe todo. Al escribir en horizontal se van la barra superior, la de estado y los márgenes de la tarjeta: con ellos, el teclado de Android no dejaba ni una línea de terminal. El terminal ya no pide más filas de las que caben, que escondían la del cursor. El SFTP esconde el filtro, los títulos y su barra; la cola se abre encima de los archivos; y en Hosts y Registros la cabecera, el buscador y los filtros se desplazan con la lista, que antes no enseñaba ni una fila. En un dispositivo táctil esas dos páginas ya no abren el teclado al entrar.
- **La barra de teclas** ([MV-109](auditoria-0.4-hallazgos.md#mv-109), [MV-110](auditoria-0.4-hallazgos.md#mv-110), [MV-118](auditoria-0.4-hallazgos.md#mv-118)): Ctrl y Alt fijos valen para cualquier tecla que el terminal sepa codificar, también símbolos y flechas; si no pueden hacer nada con lo tecleado, siguen puestos. Las flechas se repiten al mantenerlas y paran al levantar el dedo o al desplazar la barra. Su última tecla sabe si el teclado está abierto: antes nunca se enteraba. En iOS, el teclado del sistema sale claro u oscuro según el tema del terminal.
- **Un enlace se enseña antes de abrirse** ([MV-104](auditoria-0.4-hallazgos.md#mv-104)): un toque saca una hoja con la dirección entera, para abrirla o copiarla, y un aviso si el texto del enlace nombra otro servidor.
- **Trabajo vivo, no pestañas** ([MV-106](auditoria-0.4-hallazgos.md#mv-106)): `app/lib/tabs/background_work.dart` cuenta sesiones sin terminar, copias en curso o en cola y túneles abiertos. Android lo dice en la notificación, y el servicio se va cuando no queda nada. Con el vault bloqueado vale lo último que se supo.
- **Atrás no corta nada** ([MV-107](auditoria-0.4-hallazgos.md#mv-107)): con algo en marcha manda la app al fondo, como el botón de inicio. Comprobado en Android 10: antes la sesión se perdía; ahora se vuelve a ella con el mismo proceso.
- **R8** ([MV-105](auditoria-0.4-hallazgos.md#mv-105)): `proguard-rules.pro` conserva `VaultKeystore` y sus tres métodos. La CI construye ahora el APK de release en vez del de depuración, y `.github/scripts/check-android-release.sh` mira el resultado.
- **Archivos** ([MV-111](auditoria-0.4-hallazgos.md#mv-111), [MV-112](auditoria-0.4-hallazgos.md#mv-112), [MV-114](auditoria-0.4-hallazgos.md#mv-114)): «Guardar en…» copia fuera del hilo principal, con progreso, dice si acabó o falló y no deja documentos a medias. `FilesProvider.kt` enseña la carpeta de la app en Archivos de Android; en iOS se abren en su sitio. Importar no pisa nada.
- **La cola, las pestañas y el aviso del sistema** ([MV-113](auditoria-0.4-hallazgos.md#mv-113), [MV-116](auditoria-0.4-hallazgos.md#mv-116), [MV-117](auditoria-0.4-hallazgos.md#mv-117), [MV-119](auditoria-0.4-hallazgos.md#mv-119)): la cola cabe en 320 de ancho; un panel nuevo no ofrece el terminal local del teléfono; cerrar una pestaña desde «Inicio» deja «Inicio» delante; el icono de la notificación es la silueta de Umbral y `WAKE_LOCK` desaparece.
- **Medida táctil** ([DS-126](auditoria-0.4-hallazgos.md#ds-126)): `OwSize.touch` (44) y sus derivados en `ui/tokens.dart`. `test/touch_size_test.dart` recorre 25 pantallas con datos, en vertical, en horizontal y a 320 de ancho, y falla con cualquier control menor o que desborde. Al agrandarlos hubo que recolocar la página de hosts, las tablas de claves, hosts conocidos y túneles, y las cabeceras y columnas del SFTP, que a 360 dejaban 4 px al nombre. La barra de estado mide 45 en el teléfono, y allí el túnel y el registro van solo con su icono: con las palabras no quedaba sitio para el estado de la conexión.
- **Comprobado en el emulador**, con el APK de release: cifrar con «Más tarde», matar la app y desbloquear con el Keystore (Android 10 y 15); el ciclo del servicio; un archivo de 300 MB con «Guardar en…» sin perder fotogramas; y matar la app detrás del selector.
- **`mobile_test.dart`** pasa sus cuatro casos, con 800×360 y SSH de verdad, en un emulador Android 15 y en el simulador de iPhone (iOS 26.5). En el simulador, Archivos enseña la carpeta de la app.

**Diferencias con el plan, parte móvil:**
- **[MV-105](auditoria-0.4-hallazgos.md#mv-105) era peor de lo escrito:** R8 no renombra `VaultKeystore`, la quita entera. Un APK de release no podía cifrar con «Más tarde» ni usar la huella.
- **[MV-110](auditoria-0.4-hallazgos.md#mv-110)** usa el gesto de toque y no un `Listener`, como proponía la ficha: la barra se desplaza, y con el `Listener` el dedo que la arrastra seguiría enviando flechas.
- **[MV-114](auditoria-0.4-hallazgos.md#mv-114)** guarda los dos («nombre (1).ext») en vez de preguntar.
- **Las tabletas de 600 a 719 de ancho** pasan a la ventana de escritorio: es lo que dice la regla del lado corto.
- **El recuento al salir** (`close_guard.dart`) no usa el mismo cálculo: también cuenta lo pausado, que se pierde al salir pero no necesita la app despierta.
- **El selector de Android puede devolver un documento que ya existía:** si no se llegó a escribir en él, no se borra.

**Pendiente, parte móvil:**
- El diálogo de conflictos del SFTP no cabe en 360 de ancho (desborda 23 px). No es de ningún hallazgo del hito.
- **En un teléfono de verdad** (del propietario, #68): la huella con el APK de release; la notificación y el servicio con la pantalla apagada un rato largo; la repetición y la vibración de la barra; «Guardar en…» a un proveedor en la nube; y el tamaño de los controles con el dedo.

**Qué deja hecho, última parte** (SG-109, SG-122, DT-123, DT-124, DT-155, DT-157, DS-108, DS-111, DS-131, DS-132, DS-133, DS-161, PR-107 y PR-114; las filas segunda y tercera de «Lo que dejó la revisión de Q0 y Q1»; y la franja «Contraseña y kit pendientes» de la parte móvil):
- **Equivocarse con el kit no obliga a repetirlo** ([SG-109](auditoria-0.4-hallazgos.md#sg-109)). Si los grupos 3 y 12 no son los de la hoja, la app lo dice, deja lo escrito para corregirlo y espera el mismo kit. Tras cinco fallos, un bloqueo o una cancelación, vuelve a la contraseña y avisa de que esa hoja ya no vale. Que haya sesiones grabándose se dice antes de enseñar un kit, y no con él impreso.
- **La hoja del kit** ([DS-161](auditoria-0.4-hallazgos.md#ds-161)) sale en el idioma de la app, con sus tildes, la fecha y una huella corta. Ajustes › Seguridad enseña la huella del kit en uso: así se sabe cuál de dos hojas vale.
- **Un cifrado que falla a mitad siempre deja salida** ([SG-122](auditoria-0.4-hallazgos.md#sg-122)). Si el archivo no se puede volver a abrir, la app queda bloqueada, y cada intento de desbloquear lo abre otra vez. Antes se quedaba en «cambiando» hasta reiniciar.
- **Lo guardado aguanta un corte de luz en macOS e iOS** ([DT-123](auditoria-0.4-hallazgos.md#dt-123)). Medido en este Mac, en release: guardar un elemento pasa de 0,07 a 4,0 ms (mediana), e importar 2.000 hosts, de 28 a 34 ms.
- **Restaurar no falla por una ficha antigua** ([DT-124](auditoria-0.4-hallazgos.md#dt-124)): lo que pide hoy el editor (un nombre, una clave bien formada) no se le pide a lo que ya estaba en una copia. Sí la para lo que dejaría el vault incoherente. Un lote de cambios se comprueba entero, con los demás como van a quedar ([DT-157](auditoria-0.4-hallazgos.md#dt-157)).
- **Lo que deja un cifrado interrumpido se borra al abrir** ([DT-155](auditoria-0.4-hallazgos.md#dt-155)): era una copia entera del vault, cerrada con una contraseña que nunca llegó a valer.
- **La cuarentena y las versiones más nuevas.** Descartar una fila sin nombre ya no toca lo que apunta a un elemento que escribió una versión más nueva. Y la pregunta por la clave de un host dice por qué duda: por un registro dañado, o por uno que esta versión no sabe leer, y entonces propone actualizar.
- **Los mensajes dicen qué falta** ([DS-108](auditoria-0.4-hallazgos.md#ds-108)). Al escribir una contraseña nueva se ve cuántos caracteres faltan o si es fácil de adivinar, con el mínimo marcado, y el botón espera. Los rechazos del núcleo llegan con su causa (`VaultErrorKind`), la app los explica y deja el texto original en «Detalles».
- **La pantalla de bloqueo** ([DS-111](auditoria-0.4-hallazgos.md#ds-111)) pone el error bajo el campo, lo anuncia al lector de pantalla y deja el cursor donde estaba. Mientras abre, el campo no pierde el foco.
- **El alta y Ajustes › Seguridad** ([DS-132](auditoria-0.4-hallazgos.md#ds-132), [DS-133](auditoria-0.4-hallazgos.md#ds-133)): tres opciones iguales, con la recomendada destacada y el aviso de Linux dentro de la suya; y Seguridad usa las mismas secciones y filas que el resto de Ajustes. [DS-131](auditoria-0.4-hallazgos.md#ds-131) queda cerrado: los textos ya no contradicen al vault cifrado, y la nota de Registros lleva a Seguridad.
- **La franja de avisos se aparta** cuando el teclado deja 320 px o menos de alto en un teléfono o una tableta, y vuelve al cerrarlo.
- **Pruebas:** los datos locales protegidos tienen su muestra congelada ([PR-107](auditoria-0.4-hallazgos.md#pr-107)), escrita con el código del tag de la 0.4.0-beta.5; la abre `released_files`. Los caminos de fallo de los diálogos ([PR-114](auditoria-0.4-hallazgos.md#pr-114)) están en `vault_recovery_test`, `vault_security_test` y `vault_backups_test`, con un doble del núcleo que responde como él. `a11y_test` recorre ahora el alta, el kit, unos grupos equivocados y la pantalla de bloqueo con error.

**Diferencias, última parte:**
- **La huella del kit está también en Ajustes.** La ficha de SG-109 la pedía solo en la hoja, y sola no dice qué hoja vale. Un vault que no guardó su kit (de antes de la recuperación con copia local) no tiene huella que enseñar.
- **El tope de cinco intentos no es una defensa:** quien confirma tiene el kit entero delante. Está para que una preparación olvidada no espere sin fin.
- **La pregunta por la clave de un host, con las dos causas a la vez,** habla del daño, que es lo que tiene arreglo en la app.
- **De paso:** `ffi_test` y `a11y_test` pasan también sin ventana, con `-d flutter-tester` y la biblioteca del núcleo en `core/crates/openward-ffi/target/release`. No sustituye a la ventana de verdad (usa otras letras), pero deja probarlos sin tocar el Mac.

**Sin probar:** el corte de luz de verdad (se comprueba que SQLite pide el volcado completo, no el disco); el anuncio del error con VoiceOver, Narrador u Orca; la hoja del kit en una impresora; y la franja en un teléfono.

Todos los hallazgos del hito: BR-111, SG-104, SG-105, SG-106, SG-107, SG-109, SG-110, SG-111, SG-117, SG-118, SG-119, SG-120, SG-121, SG-122, DT-106, DT-112, DT-123, DT-124, DT-125, DT-136, DT-137, DT-141, DT-142, DT-146, DT-148, DT-155, DT-157, RG-104, RG-119, UI-105, UI-106, UI-107, UI-127, UI-140, UI-150, DS-101, DS-102, DS-108, DS-111, DS-126, DS-128, DS-131, DS-132, DS-133, DS-134, DS-161, MV-103, MV-104, MV-105, MV-106, MV-107, MV-108, MV-109, MV-110, MV-111, MV-112, MV-113, MV-114, MV-115, MV-116, MV-117, MV-118, MV-119, PR-102, PR-107, PR-114.

### Q3 · SFTP e importadores (~52 jornadas)

Que una copia termine bien o diga por qué, y que importar no dependa de que el inventario sea perfecto. Sale entero en la 0.4.0-beta.7; quedan sus pruebas a mano y la mitad de PR-111.
- **Transferencias que se explican:** reanudar solas tras recuperar la conexión ([DT-105](auditoria-0.4-hallazgos.md#dt-105)); medir primero, y relajar después, las comprobaciones de permisos contra servidores que ignoran SETSTAT y discos que no aplican permisos Unix ([DT-126](auditoria-0.4-hallazgos.md#dt-126), [DT-127](auditoria-0.4-hallazgos.md#dt-127)); una carpeta cancelada a medias no se queda en 0700 ni se da por buena ([DT-128](auditoria-0.4-hallazgos.md#dt-128)); lo que se omite se dice ([DT-129](auditoria-0.4-hallazgos.md#dt-129)); y los errores nombran el archivo que falló de verdad ([DT-140](auditoria-0.4-hallazgos.md#dt-140)).
- **Carpetas grandes:** el listado remoto llega por partes y se puede cancelar ([DT-119](auditoria-0.4-hallazgos.md#dt-119), [DT-118](auditoria-0.4-hallazgos.md#dt-118)); borrar y cambiar permisos tienen progreso y cancelación ([DT-135](auditoria-0.4-hallazgos.md#dt-135)); seleccionar muchos archivos no es más lento que copiar su carpeta ([DT-132](auditoria-0.4-hallazgos.md#dt-132)); la comprobación previa se ve y no deja lanzar la copia dos veces ([UI-130](auditoria-0.4-hallazgos.md#ui-130)); y las filas no recorren toda la selección en cada tecla ([UI-137](auditoria-0.4-hallazgos.md#ui-137)).
- **La cola:** un límite por servidor y una clase aparte para la edición remota, para que un host lento no bloquee a los demás ([DT-134](auditoria-0.4-hallazgos.md#dt-134)), y la navegación fuera del canal de las transferencias ([DT-115](auditoria-0.4-hallazgos.md#dt-115)).
- **Navegar y manejar con teclado:** escribir una ruta ([UI-118](auditoria-0.4-hallazgos.md#ui-118)), manejar los paneles enteros con teclado ([UI-138](auditoria-0.4-hallazgos.md#ui-138)) y calcular la ruta antes del diálogo, no después ([UI-122](auditoria-0.4-hallazgos.md#ui-122)).
- **Edición remota:** los fallos al abrir y al subir dicen el motivo y ofrecen «Detalles» ([UI-131](auditoria-0.4-hallazgos.md#ui-131), [DS-125](auditoria-0.4-hallazgos.md#ds-125)).
- **Importadores:** BOM y bytes que no son UTF-8 en `ssh_config` ([DT-108](auditoria-0.4-hallazgos.md#dt-108)); una carpeta con un `.ini` cualquiera no es SecureCRT ([DT-109](auditoria-0.4-hallazgos.md#dt-109)); dos sesiones con el mismo nombre no tumban la importación ([DT-110](auditoria-0.4-hallazgos.md#dt-110)); los túneles nuevos de hosts ya importados entran al reimportar ([DT-107](auditoria-0.4-hallazgos.md#dt-107)); la unión de identidades de inventarios grandes cabe en su presupuesto ([DT-117](auditoria-0.4-hallazgos.md#dt-117)); y lo que se salta se dice, también en el texto que promete «nada a medias» ([DT-111](auditoria-0.4-hallazgos.md#dt-111)).
- **La vista previa de importar:** enseña los avisos antes de importar ([UI-136](auditoria-0.4-hallazgos.md#ui-136)), no recalcula el árbol entero en cada clic ([UI-120](auditoria-0.4-hallazgos.md#ui-120)), y lo que trae un host importado (reenvío del agente, `SetEnv`, `TERM`, certificados) se ve y se puede cambiar en el editor ([UI-108](auditoria-0.4-hallazgos.md#ui-108)).
- **Pruebas:** la matriz de SFTP cubre justo los casos donde hoy falla ([PR-109](auditoria-0.4-hallazgos.md#pr-109), [PR-111](auditoria-0.4-hallazgos.md#pr-111)).

**Puerta:**
- la matriz de SFTP contra los servidores de prueba incluye un servidor que ignora SETSTAT, un destino sin permisos Unix, un enlace roto, un corte a mitad de una subida y una carpeta cancelada;
- una carpeta remota de 50.000 entradas empieza a verse antes de terminar de listarse y se puede cancelar; borrar una de 5.000 enseña el progreso;
- cada importador pasa con BOM, con nombres repetidos, con un `.ini` ajeno y al reimportar con túneles nuevos;
- una prueba de ventana copia, renombra y borra en el SFTP sin tocar el ratón.

**Qué deja hecho, copias por SFTP** ([#120](https://github.com/KaiCorpLabs/openward/pull/120): DT-116, DT-126, DT-127, DT-128, DT-129, DT-130, DT-131, DT-140, DT-143, DT-144, DT-149, DT-150, DT-151, DT-152, DT-153, DT-156, DT-158, PR-109, la parte del núcleo de DT-154 y las tres filas de SFTP de «Lo que dejó la revisión de Q0 y Q1»):
- **Una copia termina donde no hay permisos de Unix** ([DT-126](auditoria-0.4-hallazgos.md#dt-126), [DT-127](auditoria-0.4-hallazgos.md#dt-127)): un USB en FAT, algunos NAS o un servidor que rechaza SETSTAT. La cola dice que no se han conservado.
- **Una carpeta cancelada no se queda cerrada** ([DT-128](auditoria-0.4-hallazgos.md#dt-128)). Copiar en una que ya era privada lo avisa, y las carpetas nuevas conservan el grupo de una con setgid ([DT-116](auditoria-0.4-hallazgos.md#dt-116)).
- **Reanudar sigue desde lo que el servidor confirmó** ([DT-131](auditoria-0.4-hallazgos.md#dt-131)). Antes podía quedar un hueco sin escribir que nadie decía. Antes de seguir desde una parte se mira que siga ahí. Un servidor lento ya no se da por perdido ([DT-143](auditoria-0.4-hallazgos.md#dt-143)).
- **Lo que no se copia se nombra** ([DT-129](auditoria-0.4-hallazgos.md#dt-129), [DT-154](auditoria-0.4-hallazgos.md#dt-154)): enlaces a carpetas, dispositivos y nombres que no son texto. Un disco lleno, uno de solo lectura o el límite de espacio se dicen con su ruta ([DT-140](auditoria-0.4-hallazgos.md#dt-140)). «Ver cuáles» enseña todos los avisos, también si la copia falló.
- **Reemplazar no pierde el archivo anterior** ([DT-149](auditoria-0.4-hallazgos.md#dt-149), [DT-150](auditoria-0.4-hallazgos.md#dt-150)), tampoco en Windows ni sin `posix-rename`, y un archivo no ocupa el sitio de una carpeta. «Mantener los dos» reserva el nombre: dos copias a la vez de archivos que se llaman igual se pisaban en la 0.4.0-beta.6.
- **Nombres:** se puede cambiar solo mayúsculas y minúsculas ([DT-144](auditoria-0.4-hallazgos.md#dt-144)) y copiar los que rozan el máximo ([DT-156](auditoria-0.4-hallazgos.md#dt-156)). Los archivos que dicen medir 0 sin estar vacíos se copian enteros ([DT-152](auditoria-0.4-hallazgos.md#dt-152)).
- **«Quitar las fallidas»** limpia la cola ([DT-130](auditoria-0.4-hallazgos.md#dt-130)), salvo las que nombran un archivo a medias, y no borra la parte con la que otra copia sigue ([DT-151](auditoria-0.4-hallazgos.md#dt-151)).

**Qué deja hecho, panel SFTP** ([#121](https://github.com/KaiCorpLabs/openward/pull/121): SG-114, UI-112, UI-118, UI-122, UI-131, UI-137, UI-138, UI-162, DS-116, DS-125, DS-151 y la mitad de PR-111):
- **Lo que se pregunta es lo que se hace** ([UI-122](auditoria-0.4-hallazgos.md#ui-122)). Si la carpeta cambiaba con la pregunta abierta, se preguntaba por una ruta y se borraba otra.
- **Se maneja entero con el teclado** ([UI-138](auditoria-0.4-hallazgos.md#ui-138)): Intro copia todo lo elegido, ⌘↩ (Ctrl+Intro) también las carpetas, y F6 va a la cabecera, al pie y a la cola. Con un lector de pantalla, las flechas dicen a qué archivo llegas.
- **La ruta se puede escribir** ([UI-118](auditoria-0.4-hallazgos.md#ui-118), [DS-151](auditoria-0.4-hallazgos.md#ds-151)): ⌘⇧G en Mac, Ctrl+L en Linux y Windows, un clic en el hueco o el menú. Una primera carpeta que no se abre ya no es un callejón.
- **Los ficheros que ya existen** ([DS-116](auditoria-0.4-hallazgos.md#ds-116)): el botón dice qué va a hacer, y no se ofrece reemplazar una carpeta con un fichero. Una copia que choca se pregunta aunque hayas cambiado de pestaña.
- **Un archivo remoto que no se abre o no sube dice por qué** ([UI-131](auditoria-0.4-hallazgos.md#ui-131), [DS-125](auditoria-0.4-hallazgos.md#ds-125)), con «Detalles».
- **Los nombres que esconden caracteres se marcan** en el panel, las preguntas, la cola y los errores ([SG-114](auditoria-0.4-hallazgos.md#sg-114)).
- **Con 50.000 archivos, filtrar y moverse ya no vuelve a ordenar la carpeta** ([UI-137](auditoria-0.4-hallazgos.md#ui-137)). En la CI de Linux: ordenar, 175 ms; diez letras del filtro, 30 ms; cien flechas, 5 ms.

**Qué deja hecho, carpetas grandes y cola** ([#124](https://github.com/KaiCorpLabs/openward/pull/124): DT-105, DT-115, DT-118, DT-119, DT-132, DT-134, DT-135 y UI-130):
- **Una carpeta remota se ve según llega y se puede parar** ([DT-119](auditoria-0.4-hallazgos.md#dt-119)). Con 50.000 entradas y 20 ms de ida y vuelta, las primeras filas salen en 0,05 s y no en 11,8; el listado entero tarda lo mismo. Los enlaces se resuelven después, de 32 en 32 ([DT-118](auditoria-0.4-hallazgos.md#dt-118)): 300 enlaces pasan de 2,4 a 0,6 s.
- **Eliminar y cambiar permisos** dicen cuánto llevan y se pueden cancelar ([DT-135](auditoria-0.4-hallazgos.md#dt-135)). Los permisos de 250 archivos pasan de 17,2 a 1,0 s. Nunca se sigue un enlace puesto en lugar de una carpeta ya comprobada.
- **Una selección es una sola transferencia** ([DT-132](auditoria-0.4-hallazgos.md#dt-132), [UI-130](auditoria-0.4-hallazgos.md#ui-130)). Comprobar 300 elementos pasa de 6,8 a 0,25 s, se ve y se cancela. Lo que se copia otra vez porque ha cambiado se copia con lo nuevo; otro archivo que solo se llama igual no lo sustituye sin preguntar. Lo que iba a una carpeta en la que no se puede escribir se deja fuera y se dice, y lo demás se copia. Si no se puede copiar nada, la transferencia falla y se puede reanudar cuando se arregle.
- **Dos copias por servidor y seis en total, por turnos** ([DT-134](auditoria-0.4-hallazgos.md#dt-134)); editar un archivo remoto no espera a la cola.
- **Abrir una carpeta ya no espera a las copias** ([DT-115](auditoria-0.4-hallazgos.md#dt-115)). Van por un canal propio y, mientras alguien navega, llevan por delante un cuarto de segundo de datos en vez de dos. En una línea de 4 MiB/s pasa de 8 s a 2 s durante una subida y a 3 s durante una bajada; las siguientes, 1 s.
- **Lo que corta una caída sigue solo** ([DT-105](auditoria-0.4-hallazgos.md#dt-105)) al reconectar, al desbloquear el vault o al abrir otra vez el host en SFTP. Mientras espera se puede pausar.
- **Nada pasa de un servidor a otro.** Si editas un host con su pestaña abierta, sus copias a medias no siguen en el servidor nuevo, y lo que está a la vista del anterior no se puede borrar ni cambiar en el nuevo. Lo segundo ya pasaba en la 0.4.0-beta.6.

**Qué deja hecho, importadores** ([#122](https://github.com/KaiCorpLabs/openward/pull/122): DT-107, DT-108, DT-109, DT-110, DT-111, DT-117, DT-120, DT-121, DT-138, DT-139, DT-145, UI-159, PR-101, DC-106 y la fila de los dos perfiles de Tabby):
- **Volver a importar trae los túneles nuevos** de los hosts que ya estaban ([DT-107](auditoria-0.4-hallazgos.md#dt-107)): salen marcados y se pueden quitar. No vuelven los grupos ni los saltos que borraste.
- **Claves:** si al importar no guardaste una, puedes volver a importar y marcar solo la clave. Se enlaza con quien se quedó sin ella, sin tocar a quien tenga otra ni a quien entre con la identidad o la clave que hayas puesto en su grupo. Si no se puede dejar en `~/.ssh`, el informe dice quién se quedó sin ella ([DT-138](auditoria-0.4-hallazgos.md#dt-138)).
- **Reconocer archivos:** un `.ini` cualquiera ya no es SecureCRT ([DT-109](auditoria-0.4-hallazgos.md#dt-109)), `~/.putty` se reconoce, y `ssh_config` se lee con BOM o con bytes sueltos ([DT-108](auditoria-0.4-hallazgos.md#dt-108)). Dos sesiones con el mismo nombre se quedan cada una con sus túneles ([DT-110](auditoria-0.4-hallazgos.md#dt-110)).
- **Termius** ([DT-111](auditoria-0.4-hallazgos.md#dt-111), [DT-145](auditoria-0.4-hallazgos.md#dt-145)): lo que no se pudo leer entero entra como «incompleto» y se completa al volver a importar, sin tocar tus cambios. Un campo dañado ya no echa atrás la importación entera. Con 1.000 servidores se gastaba el 98 % del límite de trabajo ([DT-117](auditoria-0.4-hallazgos.md#dt-117)); ahora 2.000 caben en menos de un cuarto del nuevo. Sin `secret-tool` en Linux se dice qué paquete falta ([DT-120](auditoria-0.4-hallazgos.md#dt-120)).
- **Un túnel que no se entiende se deja fuera y se avisa** ([DT-139](auditoria-0.4-hallazgos.md#dt-139)); un reenvío remoto ya no entra como local.
- **Archivos hostiles:** un `config.yaml` de Tabby muy anidado cerraba la app ([PR-101](auditoria-0.4-hallazgos.md#pr-101)) y ahora se rechaza. Un nombre de megas ya no agota la memoria, y los grupos en círculo se separan y se avisa ([UI-159](auditoria-0.4-hallazgos.md#ui-159)).

**Qué deja hecho, pantalla de importar** ([#123](https://github.com/KaiCorpLabs/openward/pull/123): SG-113, UI-108, UI-120, UI-136, UI-142 y UI-147):
- **Antes de importar se ve qué no llegará igual** ([UI-136](auditoria-0.4-hallazgos.md#ui-136)), en general y en cada host. Lo que no afecta a lo marcado queda tachado, y las filas no se mueven al marcar.
- **La vista previa va al momento** ([UI-120](auditoria-0.4-hallazgos.md#ui-120)). Con 5.000 hosts, medido en la CI de Linux, se abre en 0,1 s y no en 7,7, y un clic pasa de 1,4 s a centésimas. Con el teclado se llega a todas las filas.
- **Lo que trae un host importado se ve y se cambia en su editor** ([UI-108](auditoria-0.4-hallazgos.md#ui-108)): el reenvío del agente, «solo estas claves», los certificados, las variables y el tipo de terminal. Un reenvío encendido se dice también en los detalles de la conexión y al importar `~/.ssh/config`.
- **El aviso de Termius dice lo que hace cada sistema con su clave** ([SG-113](auditoria-0.4-hallazgos.md#sg-113)), y sin un sí no se lee nada, tampoco arrastrando la carpeta.
- **Importar se abre enseguida y dice lo que hace** ([UI-147](auditoria-0.4-hallazgos.md#ui-147)). Las claves guardadas salen en Claves sin recargar ([UI-142](auditoria-0.4-hallazgos.md#ui-142)), el informe dice quién las usa, y ya no dice «Nada nuevo» si llegaron túneles o datos.

**La puerta de Q3** está cubierta con pruebas: la matriz de SFTP en `openward-sftp/tests/servers.rs` ([PR-109](auditoria-0.4-hallazgos.md#pr-109)); la carpeta de 50.000 entradas y el borrado de 5.000 en `a_huge_folder_shows_before_it_ends_and_can_be_cancelled` y `removing_a_big_folder_counts_and_can_be_cancelled`; los importadores en `openward-import/tests/gate.rs`; y el SFTP sin ratón en `ui_test.dart`.

**Diferencias con el plan:**
- **PR-111 queda a medias:** está la parte de SFTP. Telnet y «Ejecutar en hosts» van con [CX-111](auditoria-0.4-hallazgos.md#cx-111) en Q4 y [DS-109](auditoria-0.4-hallazgos.md#ds-109) en Q6, y la paleta, en Q6. Con Q6 queda entero.
- **Decisiones que cambian pruebas de antes:** los enlaces a carpetas cuentan como «sin copiar»; cancelar deja la carpeta con los permisos de su origen; y una carpeta nueva hereda el setgid.
- **Ir a una ruta es ⌘⇧G, no ⌘L,** que ya bloquea el vault. No hay atajo para ordenar: se hace desde las cabeceras y el menú, que se alcanzan con el teclado.
- **No se lista el destino para saber qué hay:** se pregunta por cada elemento elegido, porque el destino puede ser una carpeta enorme. Lo que aparezca allí después de preguntar no se reemplaza.
- **Los túneles nuevos al reimportar se marcan,** no entran siempre (DT-107), y completar un host solo rellena lo que estaba vacío (DT-111).
- **Los cinco ajustes importados se editan,** no solo se ven (UI-108).
- **De paso:** la pregunta por los ficheros que ya existen no se desplazaba, y con muchos no se llegaba a los últimos ni a «A todos».

**Pendiente:**
- **SFTP:** la cola no se guarda en disco: al cerrar la app se pierde, y copiar lo mismo otra vez sigue desde su parte. Si un servidor no aplica los permisos y no lo dice, las carpetas copiadas quedan en 0700. En un servidor que no da un segundo canal, abrir una carpeta durante una copia sigue tardando. Una carpeta con un nombre que no es texto no se puede eliminar desde la app, y lo dice. Tras editar el servidor de un host, sus copias a medias hay que cancelarlas; pasar su dirección de IP a nombre cuenta como cambiar de servidor. Copiar otra vez algo sin preguntar solo sustituye a la copia anterior si el servidor guarda las fechas y aquella sigue en la cola.
- **Importadores:** los hosts de Termius que la beta 5 o la 6 importaron a medias no llevan marca: hay que borrarlos e importarlos otra vez. Una clave que ya estaba en `~/.ssh` no se enlaza sola. Una identidad compartida se queda sin su clave si el grupo de uno solo de sus hosts tiene una puesta a mano, y el informe no lo dice. El informe tampoco nombra un túnel ilegible de un host que ya estaba; lo dice la vista previa.
- **Para Q4:** la conexión de los saltos pasa el agente también a las de SFTP y túneles. **Para Q7:** `libsecret-tools` en las recomendaciones del `.deb`, con [BR-109](auditoria-0.4-hallazgos.md#br-109).

**Sin probar:** nada de esto a mano. Faltan un USB de verdad en FAT o exFAT, una red lenta y una carpeta enorme reales, un teléfono, un lector de pantalla, «Abrir con…» en Windows, un teclado francés en Mac y una instalación de verdad de Termius: que cambie sus números locales y cómo cifra los registros de un equipo son suposiciones. La lista está en [prueba-v0.4](prueba-v0.4.md#lo-nuevo-de-la-beta-7).

Todos los hallazgos del hito: SG-113, SG-114, DT-105, DT-107, DT-108, DT-109, DT-110, DT-111, DT-115, DT-116, DT-117, DT-118, DT-119, DT-120, DT-121, DT-126, DT-127, DT-128, DT-129, DT-130, DT-131, DT-132, DT-134, DT-135, DT-138, DT-139, DT-140, DT-143, DT-144, DT-145, DT-149, DT-150, DT-151, DT-152, DT-153, DT-154, DT-156, DT-158, UI-108, UI-112, UI-118, UI-120, UI-122, UI-130, UI-131, UI-136, UI-137, UI-138, UI-142, UI-147, UI-159, UI-162, DS-116, DS-125, DS-151, PR-101, PR-109, PR-111, DC-106.

### Q4 · Conexión, terminal y registros (~43 jornadas)

Los bordes del camino principal: conectar, volver tras un corte, teclear y dejar registro. Sale entero en la 0.4.0-beta.8; quedan sus pruebas a mano ([lo nuevo de la beta 8](prueba-v0.4.md#lo-nuevo-de-la-beta-8)).
- **Volver solo:** la reconexión sigue mientras no haya red y se entera de cuándo vuelve, con una señal del sistema al despertar o al cambiar de red ([CX-103](auditoria-0.4-hallazgos.md#cx-103)); los túneles recuerdan que deben estar abiertos y se suman a la reconexión del host ([CX-104](auditoria-0.4-hallazgos.md#cx-104)); un corte entre la autenticación y el shell se reintenta ([CX-107](auditoria-0.4-hallazgos.md#cx-107)); y cerrar una pestaña persistente sin conexión no deja la sesión tmux huérfana ([CX-102](auditoria-0.4-hallazgos.md#cx-102)).
- **Una conexión por host o una por panel:** cada panel abría la suya, con N preguntas a la vez tras un corte ([CX-108](auditoria-0.4-hallazgos.md#cx-108)). Se comparte solo en los hosts que preguntan algo al entrar; está en [decisiones](#decisiones-que-hacen-falta).
- **Autenticación:** los certificados que ofrece el agente ([CX-105](auditoria-0.4-hallazgos.md#cx-105)), las claves cifradas en PEM antiguo, PKCS#8 y PPK ([CX-112](auditoria-0.4-hallazgos.md#cx-112)) y el PIN de las claves FIDO `verify-required` ([CX-106](auditoria-0.4-hallazgos.md#cx-106)).
- **Red:** Mosh usa la dirección que usó SSH ([CX-109](auditoria-0.4-hallazgos.md#cx-109)); un plazo por dirección, para que una IPv6 sin salida no impida probar IPv4 ([CX-114](auditoria-0.4-hallazgos.md#cx-114)); y cancelar la apertura de un túnel cancela su conexión ([CX-110](auditoria-0.4-hallazgos.md#cx-110)).
- **Túneles y órdenes:** cerrar un túnel remoto corta lo que pasa por él ([CX-113](auditoria-0.4-hallazgos.md#cx-113)), y «Ejecutar en hosts» no escribe el comando en el inicio de sesión de un host Telnet ([CX-111](auditoria-0.4-hallazgos.md#cx-111)).
- **Terminal:** la shell nueva no hereda los modos del programa que se cortó ([TM-103](auditoria-0.4-hallazgos.md#tm-103)); en Windows se detecta que el programa local terminó ([TM-104](auditoria-0.4-hallazgos.md#tm-104)); las reglas de resaltado con `.*`, `\S+` o `$` colorean ([TM-105](auditoria-0.4-hallazgos.md#tm-105)); el teclado numérico con Bloq Num apagado mueve el cursor ([TM-106](auditoria-0.4-hallazgos.md#tm-106)); el historial se desplaza con el teclado ([TM-107](auditoria-0.4-hallazgos.md#tm-107)); la rejilla se ajusta a píxeles de dispositivo ([TM-108](auditoria-0.4-hallazgos.md#tm-108)); y el desplazamiento con el dedo y el trackpad tiene inercia ([TM-113](auditoria-0.4-hallazgos.md#tm-113)).
- **Registros:** borrar un registro que sigue grabando lo borra de verdad o lo dice ([RG-101](auditoria-0.4-hallazgos.md#rg-101)); una grabación cuyo escritor falla a mitad se puede leer hasta ahí ([RG-102](auditoria-0.4-hallazgos.md#rg-102)); el chip avisa cuando la grabación se para sola ([RG-103](auditoria-0.4-hallazgos.md#rg-103)); pausar y reanudar no descoloca la reproducción ([RG-106](auditoria-0.4-hallazgos.md#rg-106)); cambiar la retención dice cuánto va a borrar y pide confirmación ([RG-108](auditoria-0.4-hallazgos.md#rg-108)); y las sesiones tmux, que hoy no dejan texto buscable, lo dicen en la fila y en el visor ([RG-105](auditoria-0.4-hallazgos.md#rg-105)).
- **Lo que se ve al perder la conexión:** la tarjeta se puede apartar para leer y copiar la salida ([DS-117](auditoria-0.4-hallazgos.md#ds-117)) y no se destruye en cada redibujado ([UI-125](auditoria-0.4-hallazgos.md#ui-125)).
- **Pruebas:** restaurar tras reiniciar, reconectar con el vault bloqueado y los casos de túnel ([PR-108](auditoria-0.4-hallazgos.md#pr-108)), y el camino de entrada del terminal ([PR-112](auditoria-0.4-hallazgos.md#pr-112)).

**Puerta:**
- contra los servidores de prueba: tras un corte de tres minutos la sesión vuelve sola; un túnel abierto a mano vuelve con la reconexión; un corte entre la autenticación y el shell se reintenta; el certificado del agente se ofrece; una clave PKCS#8 cifrada pide la frase;
- reconectar tras cortar `vim` no deja el ratón ni la pantalla alterna activos;
- en la CI de Windows, salir de la shell local cierra la pestaña;
- borrar desde el visor un registro en grabación deja la lista sin él, o un aviso.

**Qué deja hecho, volver solo** (CX-102, CX-103, CX-104, CX-107, CX-110, TM-103, UI-125, DS-117 y PR-108):
- **La reconexión no se rinde mientras no haya red** ([CX-103](auditoria-0.4-hallazgos.md#cx-103)). Sigue unas doce horas, cada medio minuto como mucho, y prueba enseguida cuando el equipo recupera la red o cambia a otra. Si el servidor sí contesta, para a los ocho intentos: un acceso que manda un aviso al teléfono no se repite toda la noche.
- **Un corte entre entrar y abrir la shell se reintenta** ([CX-107](auditoria-0.4-hallazgos.md#cx-107)), y también uno al pedir SFTP. Si el servidor cuelga mientras escribes la contraseña, la frase de la clave o el PIN, se vuelve a preguntar en vez de decir que estaba mal.
- **«Reintentar ahora» con la red caída ya no cierra la sesión.** Adelanta el intento y, si falla, sigue esperando. Ya pasaba en la 0.4.0-beta.7.
- **Los túneles abiertos a mano vuelven solos** ([CX-104](auditoria-0.4-hallazgos.md#cx-104)). Los de un mismo host vuelven con un solo inicio de sesión. Si entrar pide algo, esperan a que conectes con el host y la página lo dice. Uno remoto espera hasta quince minutos a que el servidor suelte su puerto.
- **Cerrar un túnel corta lo que estaba abriendo** ([CX-110](auditoria-0.4-hallazgos.md#cx-110)) y retira su pregunta, también la de la clave del host, y se puede hacer desde la página de túneles.
- **Cerrar sin conexión una pestaña persistente no deja huérfana su sesión de tmux** ([CX-102](auditoria-0.4-hallazgos.md#cx-102)): se apunta y se cierra la próxima vez que una terminal o el SFTP conectan con ese host.
- **La shell nueva empieza limpia** ([TM-103](auditoria-0.4-hallazgos.md#tm-103)): ni el ratón, ni la pantalla alterna, ni el teclado de un `vim` que se cortó.
- **La tarjeta de conexión perdida se pliega** en una línea para leer y copiar la salida ([DS-117](auditoria-0.4-hallazgos.md#ds-117)), y lo que estabas escribiendo en una pregunta no se borra ([UI-125](auditoria-0.4-hallazgos.md#ui-125)).
- **Lectores de pantalla:** se avisa cuando hay que tocar la llave y cuando un túnel espera por ti, y un corte de SFTP se dice una vez, no en cada intento.

**Diferencias con el plan, volver solo:**
- **No hay una señal del sistema al despertar o cambiar de red.** Mientras algo espera, la app mira cada dos segundos por qué dirección saldría, que funciona igual en todos los sistemas y no envía nada.
- **Con «sesión persistente» apagada después de abrir la pestaña,** la sesión de tmux que puede seguir en el servidor ni se cierra ni se olvida: vuelve a abrirse si enciendes otra vez la opción. Cerrarla podría cortar un trabajo en marcha.

**Pendiente, volver solo:**
- No se ve un router que ha perdido su propia salida, ni una VPN que solo lleva algunas direcciones: ahí se espera al siguiente intento.
- Un agente SSH con su propia ventana de confirmación, o un ProxyCommand que pregunta, puede enseñarla en cada intento, hasta ocho.
- Una sesión de tmux apuntada no se cierra si solo conectas por Mosh, o si has cambiado la dirección o el usuario del host. Una versión anterior de la app no entiende esa nota y la descarta.

**Sin probar, volver solo:** nada a mano. Faltan un corte real de varios minutos, despertar el portátil en otra red, un segundo factor con aviso al teléfono, un agente bloqueado y un lector de pantalla. La CI corta la conexión contra los servidores de prueba, pero el corte de tres minutos de la puerta solo está en la cuenta de los intentos, no en tiempo real.

**Qué deja hecho, conexión compartida** ([CX-108](auditoria-0.4-hallazgos.md#cx-108)):
- **Los hosts que preguntan algo al entrar usan una sola conexión.** Se pregunta una vez, al abrir y al volver de un corte: la pregunta sale en todos los paneles que esperan, dice cuántos son, y lo que respondas en uno sirve para todos. Un panel nuevo, el SFTP y los túneles de ese host entran sin preguntar.
- **Los que entran solos siguen igual:** una conexión por panel, y un corte en una no afecta a las demás.
- **Cancelar en un panel solo cierra ese.** Los demás siguen esperando la respuesta, también si se cierra el panel que empezó. No confiar en la clave del host y seguir sin la frase de una clave SSH sí valen para todos, y la pregunta lo dice.
- **Si el servidor no admite más sesiones en una conexión, se abre otra.** OpenSSH admite diez, y las siguientes comparten la segunda. Con un servidor que solo admite una, cada panel pregunta por su cuenta, como antes.
- **Un panel atascado no para a los demás:** ni un programa que no lee lo que pegas, ni un túnel cuyo cliente deja de leer. Para eso hay cambios en la copia de `russh`, apuntados en su [lista de cambios](../../vendor/russh-0.64.1/VAELIK_PATCH.md).
- **«Detalles de la conexión» dice si es compartida.**

**Límites, conexión compartida:**
- Un corte afecta a todos los paneles que comparten la conexión, y para volver a identificarse desde cero hay que cerrar todas las sesiones de ese host.
- Que un host pregunta no se sabe hasta que lo hace. Se recuerda mientras la app está abierta.
- Un agente SSH con su propia ventana de confirmación, o un aviso al teléfono sin pregunta en la terminal, no se detecta: esos hosts siguen con una conexión por panel.
- Dos hosts distintos detrás del mismo bastión preguntan cada uno por el bastión, y también Telnet a través de uno.
- Una sesión por Mosh no mantiene abierta la conexión.
- Un servidor que rechaza una sesión tarda un segundo y medio más en decirlo, porque se vuelve a pedir por si acababa de cerrarse otra.
- Hay servidores que, en vez de rechazar una sesión de más, cuelgan. El panel nuevo entra entonces por su cuenta, pero los que ya estaban se cortan y vuelven a preguntar. A la segunda vez se deja de compartir con ese host mientras la app siga abierta.
- Una llave de seguridad enchufada que el sistema no deja usar (en Windows sin permisos de administrador, en Linux sin regla `udev`) cuenta como si el host preguntara.
- Antes de usar una conexión abierta se comprueba que responde. Con un servidor que no contesta a esa comprobación, cada panel pregunta por su cuenta.

**Sin probar, conexión compartida:** nada a mano. Faltan un segundo factor con aviso al teléfono, una llave de seguridad con varios paneles a la vez, un equipo de red que solo admita una sesión y un lector de pantalla.

**Qué deja hecho, avisos de las sesiones persistentes** ([RG-105](auditoria-0.4-hallazgos.md#rg-105)):
- **Medido en Linux** con tmux 3.2a y 3.6, GNU Screen 4.9 y Mosh 1.3 y 1.4, **y en macOS** con tmux 3.8a, el GNU Screen del sistema (4.0.3), el de Homebrew (5.0.3) y Mosh 1.4: los tres ocupan la pantalla completa desde que arrancan hasta que terminan. De toda la sesión solo queda como texto la despedida (`[exited]` o parecida).
- **Antes de elegirlo:** el editor de hosts y grupos, bajo «Sesión persistente» y bajo Mosh, y el ajuste de los terminales locales dicen que ahí no se guarda en el historial lo que escribes, no hay sugerencias ni resaltado y el registro no tiene texto. También lo dicen las ayudas del historial, de las sugerencias, del resaltado y del propio registro.
- **Con la sesión abierta** lo dice el cartel de la insignia de tmux, y la de Mosh estrena el suyo.
- **En Registros:** la fila pone «Sin texto» en vez de «0 comandos», y la vista previa y el visor explican que se puede reproducir, pero que no sale en las búsquedas ni se exporta como texto. Exportar y copiar como texto se desactivan. Una búsqueda sin resultados dice dónde no se busca.
- **Se decide por lo que se grabó,** no por la opción del host: quien configura tmux para no usar la pantalla alterna conserva el texto, y no ve el aviso. Tampoco lo ve una sesión que en algún momento fue una terminal normal.
- **El registro de una sesión por Mosh empieza en su primer byte.** Antes podía perder el principio, y entonces guardaba como texto cada redibujado.
- La ayuda de Mosh ya no promete que, sin UDP, la sesión sigue en tmux: solo si el servidor lo tiene.

**Límites, avisos de las sesiones persistentes:**
- Los registros de versiones anteriores, los que siguen abiertos y los que cortó un cierre brusco no lo dicen en la fila; sí en la vista previa y en el visor, salvo que el servidor escribiera algo antes de entrar en tmux.
- Un tmux abierto a mano en una terminal normal no cuenta: lo que se escribió antes de entrar es texto.

**Sin probar, avisos de las sesiones persistentes:** nada a mano. Tampoco un registro de un terminal local en GNU Screen con la app en marcha: solo se ha medido lo que escribe Screen.

**Qué deja hecho, registros** (RG-101, RG-102, RG-103, RG-106, RG-107, RG-108, RG-109, RG-110, RG-118, RG-122 y RG-123):
- **Borrar un registro que sigue grabando lo borra de verdad** ([RG-101](auditoria-0.4-hallazgos.md#rg-101)). La pregunta lo dice y el botón es «Detener y borrar»: la sesión sigue abierta, sin registro. Si termina mientras se pregunta, se borra igual.
- **Un registro no calla lo que le falta** ([RG-103](auditoria-0.4-hallazgos.md#rg-103)). Si no puede empezar, si no se puede seguir escribiendo o si llega al máximo de una sesión, el panel dice «Registro detenido», con el motivo, y lo dice también el lector de pantalla. La página pone «Incompleto» o «No se pudo grabar», y la vista previa y el visor explican qué falta. Si la salida llega más deprisa de lo que se puede escribir, lo dice el cartel de la insignia.
- **Lo que se grabó antes de un disco lleno se puede abrir** ([RG-102](auditoria-0.4-hallazgos.md#rg-102)), también cifrado: reproducir, buscar y exportar llegan hasta donde se escribió. El motivo se apunta en cuanto se detiene, sin esperar a que termine la sesión.
- **Pausar y seguir no descoloca la reproducción** ([RG-106](auditoria-0.4-hallazgos.md#rg-106)). Al seguir, la grabación recupera el estado de la pantalla: pantalla completa o no, colores, márgenes y cursor. Una pausa que empieza dentro de `vim` y acaba fuera ya no deja sin texto el resto de la sesión. Lo mismo cuando faltó una parte por ir demasiado deprisa.
- **Con varios paneles a la vez, cada registro marca el comando** ([RG-107](auditoria-0.4-hallazgos.md#rg-107)). El historial lo apunta una sola vez, como antes.
- **Un límite que borra algo lo dice y pregunta** ([RG-108](auditoria-0.4-hallazgos.md#rg-108)): cuántos registros y cuánto ocupan. Si no borra nada, no pregunta.
- **Cada fila tiene sus acciones** ([RG-110](auditoria-0.4-hallazgos.md#rg-110)): abrir, conectar otra vez, guardar con una nota, exportar y borrar, también en las sesiones sin grabación. Salen con el botón derecho, con «Más acciones» o con una pulsación larga; Supr borra la elegida.
- **En el visor, Espacio y las flechas se escriben en el buscador** ([RG-109](auditoria-0.4-hallazgos.md#rg-109)) y no mueven la reproducción.
- **Exportar no vacía el archivo elegido** si el registro no se puede leer entero o si el disco se llena a mitad ([RG-118](auditoria-0.4-hallazgos.md#rg-118)). Conserva sus permisos, y uno de solo lectura no se toca. El nombre propuesto conserva acentos y otros alfabetos ([RG-123](auditoria-0.4-hallazgos.md#rg-123)).
- **Un terminal local lleva la insignia de su sistema** ([RG-122](auditoria-0.4-hallazgos.md#rg-122)), no siempre la de macOS.
- **Lo que salió al mirar los avisos,** que está en la tabla de abajo: la nota de una sesión en marcha se conserva al cerrarla, el visor de una sesión en tmux abre en lo último que se vio, y los botones de la vista previa caben con la letra al doble.
- **Dos fallos encontrados por el camino:** ⌘F no llevaba el teclado al buscador si lo tenía el terminal, y una pestaña con la conexión cancelada seguía diciendo que grababa.

**Diferencias con el plan, registros:**
- **Lo que sale durante una pausa no se guarda, tampoco lo que sigue en pantalla al seguir.** El hallazgo pedía redibujar lo visible, pero puede ser justo lo que se quiso dejar fuera. Se recupera el estado y lo que cambió queda en blanco hasta que el programa lo pinta otra vez. En una shell, que no repinta, lo de antes de la pausa sube al historial del visor y se sigue en una pantalla limpia. Desde esa pausa, la pantalla tampoco se vuelve a dibujar si más tarde falta una parte por ir demasiado deprisa. Ni en una pestaña que ya tenía texto de otra conexión: no es de ese registro. Un comando que se empezó a escribir en la pausa tampoco se apunta en la grabación, aunque se ejecute al seguir; en el historial sí queda, como siempre.
- **Una sesión sin grabación sigue dejando su entrada** aunque las conexiones recientes estén apagadas. Ahora se puede borrar una a una.

**Límites, registros:**
- Los registros incompletos de versiones anteriores no dicen que se cortaron. Los cifrados siguen sin abrirse. Los que están sin cifrar se pueden ver y buscar hasta el corte, pero no exportar ni copiar.
- Al seguir tras una pausa, o tras una parte que falta, no se recuperan el cursor que el programa guardó, los tabuladores que cambió en ese rato ni la forma del cursor (bloque, barra o subrayado), que vuelve a la normal hasta que el programa la pide otra vez.
- Si en la pausa se escribe algo y se borra con Ctrl+U o con las flechas, el siguiente comando tampoco se marca: no se sabe qué queda en la línea.
- Con el disco lleno del todo, tampoco se puede apuntar que la sesión terminó o por qué se detuvo su registro. Se vuelve a intentar al borrar un registro, al terminar otra sesión y al bloquear o desbloquear. Si OpenWard se cierra antes, la entrada queda como estaba y sale «Se cerró la app».
- Una versión anterior de la app no entiende ese dato nuevo: ve la entrada como una normal y no abre la grabación cortada.
- En un teléfono, el menú de una fila sale con una pulsación larga; no hay botón.

**Sin probar, registros:** nada a mano. Faltan un disco lleno de verdad (las pruebas hacen fallar al escritor), pausar dentro de `vim` y reproducirlo en la app, y un lector de pantalla.

**Qué deja hecho, autenticación** (CX-105, CX-106 y CX-112):
- **Se entra con los certificados del agente** ([CX-105](auditoria-0.4-hallazgos.md#cx-105)): los que guarda él y los que están en un archivo (`<clave>-cert.pub` o `CertificateFile`) aunque la clave solo la tenga él. Basta con que el host nombre la clave por su mitad pública, o solo el certificado. El certificado va antes que la clave sola, también con una llave de seguridad.
- **Los intentos del servidor se guardan para lo que nombra el host.** Un servidor admite pocos (6 por defecto), y cada certificado gasta uno. Por eso los de las claves del agente que el host no nombra van los últimos, o justo antes de un archivo que tenga que pedir su frase de paso o su PIN, y solo mientras queden intentos para las claves del host y dos para la contraseña. Un certificado que está a la vez en el agente y en un archivo se ofrece una sola vez.
- **Un certificado caducado se dice** también cuando la clave está en el agente. Si el host no nombra esa clave, solo se dice cuando el servidor no acepta nada más que claves.
- **Una clave cifrada pide su frase de paso, sea cual sea su formato** ([CX-112](auditoria-0.4-hallazgos.md#cx-112)): PEM antiguo de RSA y EC con AES o 3DES, PKCS#8 y PuTTY 2 y 3. Antes, unas se saltaban sin decir nada y otras fallaban aunque la frase fuera buena. Una clave sin frase de paso ya no falla porque se le dé una. Un archivo que pida demasiada memoria o demasiado trabajo para abrirse se rechaza sin intentarlo: uno hecho a propósito podía colgar la app o cerrarla.
- **Lo que no se admite se dice por su nombre,** sin pedir una frase de paso que no serviría: al importar la clave o guardarla en la caja fuerte, y en el fallo de la conexión si la clave era del host. Lo mismo con un archivo que no se puede leer.
- **«Pedir el PIN cada vez que se use» lo exige la llave** ([CX-106](auditoria-0.4-hallazgos.md#cx-106)), no solo el archivo de la clave: se crea con credProtect y se comprueba que la llave lo ha aceptado. Sin PIN puesto en la llave, sin escribirlo o con una llave que no sabe hacerlo, no se crea y se dice por qué. El reto de cada clave nueva es aleatorio.
- **Dos fallos encontrados por el camino:** el certificado de una clave RSA se ofrecía con un algoritmo y se firmaba con otro, y los servidores de hoy lo rechazaban; y una sola identidad del agente que OpenWard no supiera leer escondía todas las demás.

**Límites, autenticación:**
- **Las claves con «Pedir el PIN» hechas con la 0.4.0-beta.7 o anterior solo lo llevan escrito en su archivo.** Quien tenga el archivo y la llave puede quitarlo y firmar con un toque. Hay que hacerlas de nuevo; la app lo dice al marcar la opción, pero no puede saber cuáles son.
- No se leen las claves protegidas con DES, con PBES1 (PKCS#5 v1.5) o con los cifrados de PKCS#12, ni las DSA.
- El certificado de una clave del Secure Enclave no se ofrece: va solo la clave.
- Con muchas claves en el agente puede quedar algún certificado sin ofrecer. Se arregla nombrando en el host su clave o el certificado (`CertificateFile`). La cuenta es la de `MaxAuthTries` por defecto; un servidor con menos intentos puede colgar antes.
- Con OpenSSH 7.7 o anterior, el certificado de una clave RSA se ofrece con su nombre antiguo, el único que conocen esas versiones. No hay un servidor así en las pruebas.

**Sin probar, autenticación:** nada a mano. Falta sobre todo una llave de seguridad de verdad ([#33](https://github.com/KaiCorpLabs/openward/issues/33)): que la acepte con credProtect, que rechace firmar sin PIN y qué dice una que no lo sabe hacer; en las pruebas es una por software. También los agentes que no son el de OpenSSH, y el de Windows con certificados.

**Qué deja hecho, red y túneles** (CX-109, CX-111, CX-113 y CX-114):
- **Un IPv6 que no lleva a ninguna parte ya no impide conectar** ([CX-114](auditoria-0.4-hallazgos.md#cx-114)). Las direcciones de un host se prueban por turnos, IPv6 e IPv4, con un cuarto de segundo entre una y otra, y se queda la primera que contesta. Medido en la CI de Linux: antes se agotaban los 15 segundos sin conectar; ahora conecta en 0,25. Vale para SSH, para Telnet, para el proxy y para el destino de un túnel remoto.
- **Mosh va a la dirección a la que llegó SSH** ([CX-109](auditoria-0.4-hallazgos.md#cx-109)), no a la primera que tenga el nombre. Con saltos, proxy o ProxyCommand, el servidor escucha en todas y el nombre se busca aquí, antes por IPv4: es lo que hace el programa `mosh` por defecto, y en Linux `mosh-server` solo escucha ahí si no se le dice otra cosa (medido con la 1.4).
- **Cerrar un túnel remoto corta lo que pasa por él** ([CX-113](auditoria-0.4-hallazgos.md#cx-113)), aunque un terminal o el SFTP mantengan la conexión. Al abrirlo otra vez se espera, dos segundos como mucho, a que el servidor suelte el puerto. Sus conexiones se cuentan en cuanto llegan, y la página de túneles ya no pregunta cada segundo.
- **Un túnel remoto que no lleva a nada lo dice.** Si aquí no contesta nadie, a quien se conectó en el servidor se le cierra la conexión. Antes se quedaba esperando.
- **«Ejecutar en hosts» deja fuera los hosts por Telnet, y lo explica** ([CX-111](auditoria-0.4-hallazgos.md#cx-111)): el comando caía en su inicio de sesión y quedaba en los registros del equipo. Por lo mismo, el snippet al conectar no se escribe por Telnet. El editor lo dice en el host que tenga uno, suyo o de su grupo, y lo guarda por si vuelve a SSH.

**Límites, red y túneles:**
- Si una dirección rechaza la conexión y otra no contesta, se tarda dos segundos en decir que la ha rechazado.
- Un servidor lejano, a más de un cuarto de segundo, puede recibir dos conexiones a la vez, y la que sobra se cierra sin identificarse.
- Con saltos o proxy, Mosh depende de que el nombre del servidor lleve al mismo equipo visto desde aquí.
- El snippet al conectar sigue escribiéndose en un puerto serie, donde la consola puede estar en su inicio de sesión: ahí la conexión no abre uno, y lo elige quien pone el snippet.

**Sin probar, red y túneles:** nada a mano. Faltan una red de verdad con IPv6 anunciado y sin salida (en la CI es una interfaz que no envía nada), Mosh contra un nombre con varias direcciones, Mosh a través de un proxy y un equipo de red por Telnet.

**Qué deja hecho, terminal** (TM-104, TM-105, TM-106, TM-107, TM-108, TM-113, PR-112 y, de Q7, PR-118):
- **En Windows, salir de la shell local cierra la pestaña** ([TM-104](auditoria-0.4-hallazgos.md#tm-104)). Medido en la CI, en Windows Server 2022 y 2025: tres segundos después de acabar el programa, su salida seguía abierta. Ahora se suelta la consola en cuanto el programa se va, y la salida acaba en milisegundos sin perder nada de lo último que escribió (25 de 25 veces en cada versión). Se espera al proceso y no a su código de salida, que se puede leer hasta 72 ms antes: soltarla en ese hueco cambió el código en 26 de 257 salidas de PowerShell, y esperando al proceso, en ninguna de 298.
- **Las reglas de resaltado con `.*`, `\S+` o `$` colorean** ([TM-105](auditoria-0.4-hallazgos.md#tm-105)). Ven la fila tal como se lee: con los huecos como espacios, pasando de un estilo a otro y hasta el último carácter. Cada celda se queda el color de la primera regla que la toca, así que «ERROR.*» colorea lo que «error» deja libre.
- **El teclado numérico sin Bloq Num mueve el cursor** ([TM-106](auditoria-0.4-hallazgos.md#tm-106)): Inicio, Fin, flechas, RePág, AvPág, Insert y Supr. Se guía por el sitio de la tecla y no por su `logicalKey`, como proponía la ficha: en Windows y Linux esa dice siempre «7».
- **El historial se mueve con el teclado** ([TM-107](auditoria-0.4-hallazgos.md#tm-107)): Mayús+RePág y Mayús+AvPág, una página; Mayús+Inicio y Mayús+Fin, a los extremos. Están en la hoja de atajos. En una grabación valen también sin Mayús. En Linux, Android e iOS, un lector de pantalla tiene además las acciones de desplazar.
- **El texto se ve igual de nítido en todos los paneles** ([TM-108](auditoria-0.4-hallazgos.md#tm-108)): la rejilla empieza siempre en un píxel entero de la pantalla, y el reparto entre paneles también.
- **El historial sigue un poco al soltar el dedo o el trackpad** ([TM-113](auditoria-0.4-hallazgos.md#tm-113)), con el freno de las listas de cada sistema. Comprobado en el código de Flutter: su motor descarta la inercia que da macOS, y en Windows y Linux no llega ninguna. Se para al tocar, al teclear, con la rueda y en los extremos. Un toque que la para no abre el teclado ni un enlace. Si la rueda es del programa (`vim`, `less`, tmux), no hay inercia.
- **Pruebas:** el camino de cada tecla es una función aparte, probada con una tabla por sistema ([PR-112](auditoria-0.4-hallazgos.md#pr-112)), y hay pruebas de las teclas, del dedo y del trackpad sobre el propio panel. La shell local, que en Windows no se probaba ([PR-118](auditoria-0.4-hallazgos.md#pr-118)), se prueba ya en los tres sistemas.

**Límites, terminal:**
- En Windows, lo que la shell deja en segundo plano en su misma consola (`start /b`) se cierra con la pestaña.
- Mayús+Inicio y Mayús+Fin ya no llegan a la shell. En PowerShell seleccionaban hasta el principio o el final de la línea.
- En una sesión guardada en tmux, GNU Screen o Mosh, esas teclas van al programa y no mueven el historial. En tmux se mueve con la rueda.
- En Windows y macOS, Flutter no pasa las acciones de desplazar al lector de pantalla. Ahí quedan las teclas.
- Con Ctrl o Alt, el teclado numérico solo mueve el cursor en Linux. En Android el sistema no dice cómo está Bloq Num, y en Windows Flutter no dice cómo estaba al abrir la app.
- La salida nueva no para la inercia, como pedía la ficha: la vista ya se queda en su sitio mientras llega.
- Una regla de resaltado mira cada fila por separado: no sigue a la fila siguiente si la línea no cabe.

**Sin probar, terminal:** nada a mano. Faltan un teclado con bloque numérico en Windows y en Linux, el trackpad en los tres sistemas, un teléfono, una pantalla al 125 % o al 150 % y un lector de pantalla.

**Qué deja hecho, Conexión** (CX-115 a CX-119 y CX-121 a CX-131, y las cuatro filas de Conexión de la tabla de abajo):
- **El servidor solo obtiene lo que se le ofrece.** El agente va a la conexión cuando una sesión lo pide, y no antes: un host con el reenvío activado ya no se lo deja usar a la que solo lleva SFTP o un túnel ([CX-121](auditoria-0.4-hallazgos.md#cx-121)). Los canales que el servidor abre sin que nadie se los pida se rechazan ([CX-122](auditoria-0.4-hallazgos.md#cx-122)), y los demás tienen un tope: 64 a la vez hacia el agente y 1.024 en los túneles remotos. Si no hay agente al otro lado, se le dice.
- **La confianza en el host la decide el núcleo.** Decir que sí a una clave cambiada o revocada no la da por buena, lo diga quien lo diga ([CX-125](auditoria-0.4-hallazgos.md#cx-125)). Un certificado de host vale con comodines en sus nombres (`*.prod.example.com`), como en OpenSSH, y no vale si pone condiciones que OpenWard no conoce ([CX-123](auditoria-0.4-hallazgos.md#cx-123)).
- **Las claves RSA no firman con SHA-1 sin permiso** ([CX-126](auditoria-0.4-hallazgos.md#cx-126)). Si el servidor no dice qué firmas admite, se prueba una vez con SHA-2. Si solo admite SHA-1, la clave no se ofrece, ni se pide su frase de paso. La pregunta de la contraseña y el fallo dicen que puede ser por eso, y que se permite con «Claves antiguas (ssh-rsa)», en el host o en su grupo; al importar `~/.ssh/config`, `PubkeyAcceptedAlgorithms +ssh-rsa` lo activa. A tres servidores se les conoce por su versión: OpenSSH 7.4, el de CentOS 7, admite SHA-2 y no lo anuncia (`ssh` hace lo mismo); Paramiko anterior a la 2.9 corta la conexión ante una firma que no conoce, y libssh anterior a la 0.8.3 no contesta, así que a esos dos no se les prueba y se pasa a la contraseña.
- **Nada espera para siempre** ([CX-127](auditoria-0.4-hallazgos.md#cx-127)): abrir la sesión, el SFTP o un túnel remoto tiene 15 segundos, o el límite del host si es mayor; y el agente, 30 para decir qué claves tiene, porque alguno pide antes que lo abras. Si no contesta, se sigue con los archivos. Un intento abandonado cierra su conexión, también si el servidor se calló al empezar ([CX-131](auditoria-0.4-hallazgos.md#cx-131)).
- **Los túneles que se abren al conectar no retienen la sesión** ([CX-117](auditoria-0.4-hallazgos.md#cx-117)): cada uno va por su cuenta, y cerrar la pestaña no deja ninguno en «Abriendo…». Uno que está abierto y no lleva a ningún sitio lo dice en su página, con el destino, cuántas conexiones fallaron y cuándo ([CX-119](auditoria-0.4-hallazgos.md#cx-119)); en uno dinámico es una línea discreta, porque ahí falla cualquier página que no exista.
- **La conexión del SFTP se suelta cuando ya no la usa nadie** ([CX-115](auditoria-0.4-hallazgos.md#cx-115)): cerrada la pestaña, un trabajo terminado, fallido, cancelado o en pausa no la mantiene. Uno en pausa sigue al abrir ese host en SFTP.
- **Una sesión que acaba por una señal lo dice** ([CX-116](auditoria-0.4-hallazgos.md#cx-116)): «Sesión terminada por la señal KILL.», y su pestaña no se cierra sola.
- **Se lee lo que el servidor dice antes de dejar entrar** ([CX-130](auditoria-0.4-hallazgos.md#cx-130)): un aviso legal, un mantenimiento, por qué no deja. Sale bajo el nombre de su host mientras se conecta, junto a la contraseña que pide y en la tarjeta del fallo. Es texto, sin enlaces ni caracteres invisibles, y con un límite de tamaño.
- **Mosh y tmux** (las cuatro filas de la tabla): el snippet al conectar y el comando de «Ejecutar en hosts» esperan a que Mosh entre, o a que siga por SSH, y se escriben una sola vez. La marca de tmux se va cuando la sesión vuelve por Mosh. «tmux no está en este servidor» sale solo cuando el servidor lo ha dicho; si no se sabe, se dice eso.
- **Los comandos de conexión:** en Windows, un ProxyCommand conserva sus comillas (`"C:\Program Files\…"`) y no abre una ventana de consola ([CX-129](auditoria-0.4-hallazgos.md#cx-129)). Un shell de inicio que tarda más de tres segundos en decir su `PATH` lo da a la conexión siguiente; antes no se volvía a preguntar ([CX-128](auditoria-0.4-hallazgos.md#cx-128)).
- **Proxies y llaves de seguridad:** una dirección con espacios o saltos de línea no llega al proxy, y las copias de la contraseña que hace OpenWard se borran de la memoria ([CX-124](auditoria-0.4-hallazgos.md#cx-124)). Una de cada 256 firmas de una llave Ed25519 se tomaba por otra cosa y el inicio de sesión fallaba; ya no ([CX-118](auditoria-0.4-hallazgos.md#cx-118)).

**Límites, Conexión:**
- El agente queda disponible hasta que se cierra la conexión, también si se cierra la sesión que lo pidió: el servidor da a las siguientes (otro panel, tmux) el canal de la primera.
- Las conexiones que salen por un túnel local o dinámico no tienen límite de tiempo: lo pone el programa que las usa.
- Un servidor que se salta la petición de un túnel remoto y contesta a lo que viene detrás parece uno que no deja abrir el puerto: SSH no dice a qué responde cada respuesta.
- Donde hoy se entra con una clave RSA firmada con SHA-1 (OpenSSH anterior a la 7.2, equipos de red antiguos) hay que activar «Claves antiguas (ssh-rsa)». El ajuste vale a la vez para la clave del servidor y para las tuyas.
- Un servidor hecho con esos Paramiko o libssh que no dice su versión corta, o no contesta, al recibir la prueba con SHA-2, y no se llega a la contraseña. Con el ajuste activado, sí.
- Un servidor que no dice qué firmas admite tampoco dice por qué rechaza una clave RSA: el aviso de SHA-1 sale también si lo que pasa es que no la conoce.
- Un inicio de sesión que espera a que hagas lo que dice el aviso del servidor sigue teniendo los 15 segundos del host.
- El aviso no sale tras un corte, ni queda en el registro de la sesión.
- Un trabajo del SFTP en pausa o fallido que se quita con la pestaña cerrada deja en el servidor su archivo a medias (`.part`): ya no hay conexión con la que borrarlo.
- El `PATH` es el del shell de inicio. Lo que solo está en `.zshrc` o `.bashrc` no cuenta.
- No se mira la versión de tmux: uno demasiado antiguo para lo que OpenWard le pide falla al abrirse, con su propio mensaje.
- Una shell por Mosh que no enseña nada, ni su prompt, recibe lo que hay que escribirle a los 30 segundos.

**Sin probar, Conexión:** nada a mano. Faltan un servidor con un aviso de verdad y uno que retenga el inicio de sesión, un ProxyCommand en Windows con una ruta con espacios, un agente que se queda colgado y 1Password bloqueado, un certificado de host con comodines de una CA de verdad, una clave RSA en un servidor anterior a OpenSSH 7.2 y en uno con la 7.4, y Mosh con el UDP cortado.

**Qué deja hecho, terminal y pegado** (TM-114, TM-116 a TM-123, SG-112, SG-115 y SG-116, y las dos filas de la rueda y del búfer de la tabla de abajo):
- **Una pantalla retenida siempre se acaba viendo** ([TM-114](auditoria-0.4-hallazgos.md#tm-114)). Un programa puede pedir que su siguiente pantalla salga entera (modo 2026). Si muere sin terminarla, sale al segundo, sin esperar a que llegue nada más; y leer la pantalla mientras tanto (el cursor, la selección, una búsqueda) ya no enseña la mitad.
- **Cada símbolo, en su celda y con su color.** Uno que la fuente no tiene (⚠, ✓) se pinta solo, en su sitio, y no desplaza lo que va detrás ([TM-116](auditoria-0.4-hallazgos.md#tm-116)). Si es más ancho que su celda, se encoge en vez de cortarse. ⭐, ⏳, ⬛ y los demás emoji de fuera del bloque habitual salen en color, no teñidos como el texto ([TM-117](auditoria-0.4-hallazgos.md#tm-117)). Una bandera o un emoji con tono de piel es un solo carácter, también bajo el cursor.
- **Cinco subrayados distintos** ([TM-118](auditoria-0.4-hallazgos.md#tm-118)): simple, doble, ondulado, de puntos y de rayas, en píxeles enteros para que no salgan borrosos.
- **⌘ o Ctrl enseña el enlace que hay bajo el ratón sin moverlo** ([TM-119](auditoria-0.4-hallazgos.md#tm-119)), y lo que se abre es lo que está subrayado. No se queda marcado al cambiar de aplicación con la tecla pulsada. Un `file://` del servidor deja de marcarse como enlace, porque nunca se abría ([TM-120](auditoria-0.4-hallazgos.md#tm-120)).
- **Lo que se está componiendo** (tildes, japonés, chino, coreano) tiene el tamaño de la rejilla, no el del texto de la app ([TM-121](auditoria-0.4-hallazgos.md#tm-121)). El zoom ya no acumula pulsaciones de más al llegar a un extremo ([TM-122](auditoria-0.4-hallazgos.md#tm-122)).
- **Pegar lo que esconde algo** ([SG-115](auditoria-0.4-hallazgos.md#sg-115), [SG-116](auditoria-0.4-hallazgos.md#sg-116)): si el texto lleva caracteres invisibles, Intro cancela en vez de pegar, también al pegar en varios paneles a la vez, y el botón de pegar va en ámbar. Los finales de línea de Windows no cuentan como invisibles. Se marcan muchos más: el guion opcional, los rellenos del hangul, los operadores matemáticos invisibles y las etiquetas (U+E0000 a U+E007F) con las que se puede esconder una frase entera.
- **Las imágenes en el terminal quedan apagadas** ([SG-112](auditoria-0.4-hallazgos.md#sg-112)). La app no las dibuja, y aun así el motor guardaba hasta 10 MB por terminal y respondía a los programas que sí. Ya no guarda ninguna ni contesta.
- **Esquemas de color importados** ([TM-123](auditoria-0.4-hallazgos.md#tm-123)): los nombres que no usan letras latinas ya no se pisan unos a otros, y el nombre de uno que no trae ninguno sale en el idioma de la app.
- **Volver a lo que ya pasó en una shell local persistente** (la fila de la rueda): la rueda y Mayús con RePág, AvPág, Inicio y Fin enseñan el historial de GNU Screen, y teclear vuelve al presente. Al llegar abajo del todo se sale del historial sin hacer nada más, y si no hay historial no se entra. A `less`, `man`, Vim, nano y otros programas de pantalla completa les siguen llegando sus teclas, también con `sudo` delante. Por Mosh no hay historial que enseñar, pero la rueda ya no recorre los comandos de antes en la shell.
- **«Limpiar el búfer»** (la otra fila) llega al historial de tmux y al de GNU Screen. En Mosh está apagado.

**Límites, terminal y pegado:**
- La rueda de una shell local persistente reconoce los programas de pantalla completa por su nombre. Uno que no esté en la lista, o que corra al otro lado de un `ssh` abierto desde ahí, recibe el historial en vez de flechas.
- Mientras se mira ese historial, Screen retiene lo que sigue saliendo: aparece al volver. Al cerrar la app se sale antes de él, para que lo que sigue en marcha no se quede esperando, y al volver a una sesión que se quedó en él también.
- En Mosh, lo que dice si hay una shell delante es que pida el pegado entre corchetes. Con una que no lo pide (bash anterior a la 5.1) la rueda sigue recorriendo comandos. `nano`, que también lo pide, no recibe la rueda. Tampoco la recibe nada de lo que corra en un tmux 3.4 o posterior abierto dentro de Mosh, que lo pide siempre, salvo con `set -g mouse on` en tmux.
- Un GNU Screen abierto por uno mismo en un servidor sigue como estaba: OpenWard no sabe que está ahí.
- «Limpiar el búfer» en tmux olvida el panel activo, no los demás.
- Un enlace que el programa marca como `file://` (OSC 8) se sigue subrayando, y al abrirlo la app dice que no puede.
- La onda del subrayado va difuminada, como toda curva.
- Los selectores de variación (los de ⚠️) no se marcan al pegar: van en casi todos los emoji.
- **Se queda como está** la fila del coreano en iOS de [«Lo que dejó la revisión de Q0 y Q1»](#lo-que-dejó-la-revisión-de-q0-y-q1). Hace falta teclear la letra dentro del mismo fotograma en que se vacía el campo, y volver a poner la letra abriría otra carrera con la siguiente. Se mirará con un teléfono de verdad.

**Sin probar, terminal y pegado:** nada a mano. Faltan los emoji y los símbolos con las fuentes de cada sistema, el subrayado en una pantalla al 125 % o al 150 %, un teclado japonés, chino o coreano con el texto de la app grande, un Mac con el GNU Screen de Apple y sesiones largas, y Mosh con shells antiguas.

**Qué deja hecho, pantallas** (UI-141, UI-161, UI-164, DS-137, DS-148, DS-149, DS-150 y DS-153):
- **Un host que no responde lo dice en todas partes** ([UI-141](auditoria-0.4-hallazgos.md#ui-141)): en la barra lateral, el raíl, la página de Hosts y el inicio, con el mismo punto y las mismas palabras. Con varias sesiones cuenta la que mejor está. El lector de pantalla lo lee también en la lista de terminales abiertos.
- **Que el servidor no contesta se dice una vez, y sin tapar nada** ([DS-150](auditoria-0.4-hallazgos.md#ds-150)): en la barra de estado con los segundos o, si el panel no es el activo, en su cabecera. Encima del terminal queda una línea fina. En un teléfono de lado con el teclado abierto no hay barra de estado, y ahí sale en un cartel pequeño que no estorba al tocar. El lector de pantalla lo dice una vez, y otra cuando vuelve a responder. El SFTP, que no decía nada, también lo enseña.
- **Una clave de host cambiada** ([DS-149](auditoria-0.4-hallazgos.md#ds-149)): las huellas están en su tarjeta, no en la barra de estado ni en voz alta. Al revisarla, las tarjetas de detrás se quitan de la vista y vuelven en su sitio. Si la pestaña se cierra mientras tanto, no se conecta. El SFTP ofrece revisarla también cuando ya había conectado antes.
- **El detalle de la conexión** ([DS-148](auditoria-0.4-hallazgos.md#ds-148)) dice el nombre guardado, con qué usuario y a qué puerto, la latencia de ahora y cuánto tardó en conectar. Ese tiempo no contaba los saltos, y ya los cuenta.
- **Un puerto que el sistema no deja usar no está «ocupado»** ([UI-161](auditoria-0.4-hallazgos.md#ui-161)). Se dice que hacen falta permisos de administrador, o que el sistema no lo deja usar, y se ofrece otro que sí se pueda usar: del 80, el 8080. En el editor se mira al dejar de teclear y en la dirección en la que va a escuchar el túnel, no en cada dibujo de la pantalla.
- **Salir de la app cierra lo que estaba a medias** ([UI-164](auditoria-0.4-hallazgos.md#ui-164)): el historial pendiente se escribe, los registros en marcha acaban como es debido y los recientes dicen hasta cuándo duró cada conexión. Lo que sigue en tmux o en GNU Screen sigue. A cerrar los registros y las sesiones de tmux se espera cuatro segundos como mucho. En el iPhone y el iPad, el historial se escribe al pasar a segundo plano.
- **El dibujo de la ruta** ([DS-137](auditoria-0.4-hallazgos.md#ds-137)) reparte el ancho entre los equipos y no corta los nombres cortos ni las notas. Si no caben ni así, queda la lista de debajo.
- **Registros** ([DS-153](auditoria-0.4-hallazgos.md#ds-153)): «Guardado» es una marca, y no un botón; la nota se cambia en su línea. La cabecera de la lista es una frase, con los ajustes al final.

**Límites, pantallas:**
- Solo se cierra con orden lo que pasa por «Salir» o por cerrar la ventana. Una salida forzada, `kill`, cerrar la sesión de Windows o que el teléfono quite la app pierden, como antes, hasta medio segundo de historial y dos segundos de registro.
- El tiempo que tardó en conectar incluye lo que se tarda en contestar a una contraseña o a una clave nueva.
- El lector de pantalla no anuncia que un SFTP ha dejado de responder: está en su barra.
- El editor solo avisa del puerto. Se puede guardar igual, porque más tarde puede quedar libre.
- Windows da el mismo error para un puerto reservado y para uno que otro programa tiene solo para él. El aviso dice las dos cosas.
- El historial y los recientes se escriben al salir sin límite de tiempo: con un disco que no contesta, la app se queda esperando. Es la escritura que revisa [DT-114](auditoria-0.4-hallazgos.md#dt-114) en Q5.
- Con OpenWard bloqueado no se pueden escribir los recientes: una conexión que acaba así se queda sin su duración.
- En macOS, un segundo ⌘Q mientras la app está saliendo la cierra en el acto: el sistema no vuelve a preguntar.

**Sin probar, pantallas:** nada a mano. Faltan un corte de red de verdad con varios paneles, salir con una grabación en marcha en los tres sistemas, un puerto por debajo de 1024 en Linux y en macOS, uno reservado en Windows (`netsh int ipv4 show excludedportrange protocol=tcp`), una ruta con dos saltos en una ventana estrecha y un lector de pantalla.

**Lo que salió al mirarlas.** No cuenta en los 378 hallazgos. Salvo donde se dice, está leído en el código, sin una prueba que lo reproduzca.

| Área | Qué pasa | Dónde | Hito |
|---|---|---|---|
| Registros | La nota o la estrella que se pone a un registro que sigue grabando se pierde al cerrar la sesión. | `openward-app/src/logs/mod.rs` (`finished`) | Q4, hecho |
| Registros | El visor abre al final: en una sesión de tmux se ve solo la despedida, y hay que volver atrás para ver algo. | `app/lib/logs/log_viewer.dart` (`_show`) | Q4, hecho |
| Registros | Con la letra al doble, «Abrir el registro» no cabe en la vista previa junto a «Conectar otra vez». Salió en una prueba, con una letra el doble de ancha. | `app/lib/logs/logs_page.dart` (`_Preview`) | Q4, hecho |
| Terminal | En GNU Screen y en Mosh, la rueda manda flechas: en la shell recorre los comandos anteriores, y no hay otra forma de volver a lo que ya pasó. | `openward-ghostty/src/engine/input.rs` | Q4, hecho |
| Terminal | «Limpiar el búfer» no hace nada en tmux, GNU Screen ni Mosh. | `openward-app/src/terminal.rs` | Q4, hecho |
| Terminal | En un tramo de texto con tailandés, hindi u otra escritura con marcas que la app no conoce, el resaltado no colorea palabras sueltas: solo todo o nada. | `app/lib/terminal/highlight.dart` (`_combining`) | Q5, hecho con TM-109, menos algunas letras del hindi |
| Conexión | Si Mosh no recibe el UDP y sigue por SSH, el snippet de inicio se envía dos veces. | `openward-app/src/lib.rs` | Q4, hecho |
| Conexión | En ese mismo caso, el comando de «Ejecutar en hosts» se escribe en la sesión de Mosh que no llegó a abrirse, y se pierde. | `app/lib/terminal/controller.dart` (`sendWhenUp`) | Q4, hecho |
| Conexión | Si Mosh entra después de haber seguido por SSH en tmux, la insignia de tmux se queda. | `openward-app/src/logs/sink.rs`, `app/lib/core/connection.dart` | Q4, hecho |
| Conexión | «tmux no está en este servidor» sale también cuando está y no contestó a tiempo o es demasiado antiguo. | `app/lib/tabs/connection_motion.dart` | Q4, hecho |
| Conexión | «Conectado en…» no cuenta lo que se tardó en los saltos. | `openward-app/src/live.rs` (`connect_ms`) | Q4, hecho |
| Registros | En un teléfono, o con la ventana estrecha, la cabecera del visor se sale: «Solo lectura» no cabe junto al nombre. Salió en una prueba. | `app/lib/logs/log_viewer.dart` (`_row`) | Q4, hecho |
| SFTP | Si el servidor deja de contestar, la pestaña del SFTP no lo dice; y si cambia de clave después de haber conectado, no ofrece revisarla. | `app/lib/sftp/sftp_view.dart` (`_SftpStatusBar`) | Q4, hecho |

Todos los hallazgos del hito: CX-102, CX-103, CX-104, CX-105, CX-106, CX-107, CX-108, CX-109, CX-110, CX-111, CX-112, CX-113, CX-114, CX-115, CX-116, CX-117, CX-118, CX-119, CX-121, CX-122, CX-123, CX-124, CX-125, CX-126, CX-127, CX-128, CX-129, CX-130, CX-131, SG-112, SG-115, SG-116, TM-103, TM-104, TM-105, TM-106, TM-107, TM-108, TM-113, TM-114, TM-116, TM-117, TM-118, TM-119, TM-120, TM-121, TM-122, TM-123, RG-101, RG-102, RG-103, RG-105, RG-106, RG-107, RG-108, RG-109, RG-110, RG-118, RG-122, RG-123, UI-125, UI-141, UI-161, UI-164, DS-117, DS-137, DS-148, DS-149, DS-150, DS-153, PR-108, PR-112.

### Q5 · Rendimiento, medido (~30 jornadas)

24 de los 34 hallazgos van «(a comprobar)»: aquí se mide antes de tocar. Sale entero en la 0.4.0-beta.9; quedan sus pruebas a mano ([lo nuevo de la beta 9](prueba-v0.4.md#lo-nuevo-de-la-beta-9)).
- **Fuera del hilo de la interfaz:** terminar un registro al cerrar la sesión ([RG-113](auditoria-0.4-hallazgos.md#rg-113)), los saltos del visor ([RG-114](auditoria-0.4-hallazgos.md#rg-114)), el índice de registros que se relee entero con cada comando ([RG-116](auditoria-0.4-hallazgos.md#rg-116)), el borrado por retención ([RG-117](auditoria-0.4-hallazgos.md#rg-117)), el cifrado y la escritura de historial, recientes y sesiones ([DT-114](auditoria-0.4-hallazgos.md#dt-114)), la cola de transferencias copiada entera cuatro veces por segundo ([DT-133](auditoria-0.4-hallazgos.md#dt-133)) y el arranque, que no pinta nada hasta que el núcleo abre ([UI-133](auditoria-0.4-hallazgos.md#ui-133)).
- **Lo que puede congelar:** una expresión de resaltado sin tope de coste ([TM-102](auditoria-0.4-hallazgos.md#tm-102)) y el mutex del terminal, que no es justo y puede dejar esperando a la interfaz ([TM-110](auditoria-0.4-hallazgos.md#tm-110)).
- **Registros a escala:** abrir, exportar y copiar sin cargar la grabación entera, que puede llegar a 1 GiB ([RG-111](auditoria-0.4-hallazgos.md#rg-111)); un desbloqueo que no recorra todos los registros dos veces ([RG-112](auditoria-0.4-hallazgos.md#rg-112)); y una búsqueda que se cancela cuando llega otra ([RG-115](auditoria-0.4-hallazgos.md#rg-115)).
- **Render:** el troceo en grafemas dos veces por frame ([TM-109](auditoria-0.4-hallazgos.md#tm-109)) y la semántica de todas las filas rehecha en cada frame con la accesibilidad activa ([TM-111](auditoria-0.4-hallazgos.md#tm-111)).
- **Vault y listas:** el mutex del vault retenido mientras se genera una clave RSA o se deriva con bcrypt ([DT-113](auditoria-0.4-hallazgos.md#dt-113)) y la vista de tarjetas de Hosts, que monta todas las tarjetas a la vez ([UI-119](auditoria-0.4-hallazgos.md#ui-119)).
- **En reposo y en disco:** el núcleo deja de sondear cuatro veces por segundo por cada grabación ([CX-132](auditoria-0.4-hallazgos.md#cx-132)) y el tamaño del binario pasa a tener presupuesto en la CI ([BR-115](auditoria-0.4-hallazgos.md#br-115)).

**Puerta (medida, no estimada):**
- cada hallazgo lleva su medición de antes y de después, o se cierra con la medición que demuestra que no hacía falta;
- cerrar una sesión con una grabación de 500 MB no retiene la interfaz más de un frame;
- abrir un registro de 1 GiB no sube la memoria en proporción a su tamaño;
- una regla de resaltado como `(a+)+$` sobre una línea larga no congela la ventana;
- con 1000 hosts, la vista de tarjetas construye solo las visibles;
- la ventana pinta su primer frame antes de que el núcleo termine de abrir;
- con una grabación y un túnel abiertos y sin actividad, el núcleo no despierta más que para dos cosas que tiene que hacer: el ping que mantiene la conexión y, con el vault abierto, mirar si toca bloquearlo;
- la CI falla si el paquete crece más de lo fijado.

**Qué deja hecho, con qué medir** ([BR-115](auditoria-0.4-hallazgos.md#br-115) y las herramientas para los demás). No cambia nada de la app:
- **El tamaño de los paquetes tiene un límite.** La CI compara el paquete que se descarga y el núcleo que lleva dentro con [`size-budget.json`](../../.github/size-budget.json), y falla si uno pasa de un 5 % sobre lo anotado. Se compara con lo anotado y no con la vez anterior, así que también se ve lo que crece poco a poco. Si un paquete tiene que crecer, la cifra se cambia en la misma PR, con el motivo.
- **Se puede contar en las pruebas:** cuánta memoria pide un trozo del núcleo (`openward-measure`, un crate que no va en la app), cuántas veces se despierta la grabación, cuántas veces se construye cada parte de la app, cuántas hay montadas y cuántas veces se lee el núcleo.
- **Las cifras quedan en el registro de la CI,** en líneas que empiezan por `measured:`. Son cuentas y no tiempos, para que no dependan de lo cargada que esté la máquina. Cuando llegue cada arreglo, su cifra pasa a ser el límite de la prueba.

**Medidas de partida** ([CI en Linux y Windows](https://github.com/KaiCorpLabs/openward/actions/runs/52761704439), 30 de diciembre, con el código de la app de la 0.4.0-beta.8; en Linux y en Windows salió lo mismo):

| Hallazgo | Qué se mide | Hoy |
|---|---|---|
| [RG-111](auditoria-0.4-hallazgos.md#rg-111) | Memoria máxima al exportar una grabación con 8 y con 32 MiB de salida | 16 y 64 MiB como `.cast`; 21 y 84 MiB como texto |
| [CX-132](auditoria-0.4-hallazgos.md#cx-132) | Veces que se despierta en 1,2 s una grabación sin nada que escribir | 4 |
| [UI-119](auditoria-0.4-hallazgos.md#ui-119) | Tarjetas montadas con 1000 hosts | 1000 |
| [UI-149](auditoria-0.4-hallazgos.md#ui-149) | Lecturas de la herencia al cambiar una opción en el editor de hosts, y otras tantas del estado del vault | 26 |
| [UI-166](auditoria-0.4-hallazgos.md#ui-166) | Veces que se reconstruye `MaterialApp` al cambiar diez veces un ajuste que no usa | 10 |

| Tamaño en la 0.4.0-beta.8 | Paquete | Núcleo |
|---|---|---|
| Linux x64 | 25,6 MB | 28,0 MB |
| Windows x64 | 26,6 MB | 27,3 MB |
| macOS, Apple Silicon e Intel | 60,7 MB | 74,8 MB, con las dos arquitecturas |
| Android arm64 | 45,9 MB | 19,5 MB |

**Límites, con qué medir:**
- La memoria que se cuenta es la que pide Rust: no entra la de SQLite, la de las bibliotecas de cifrado en C ni la del motor del terminal.
- Los paquetes de Linux que van a la release se hacen aparte y solo avisan. Si fallaran, el tag se quedaría sin borrador.
- El tamaño para iOS no se mide, porque la CI no enlaza esa app.
- Falta saber qué parte del núcleo es cada biblioteca, que es lo que diría si conviene quitar alguna de las de cifrado.

**Qué deja hecho, listas, terminal, claves y reposo** (UI-119, UI-149, UI-165, UI-166, TM-111, TM-124, TM-125, TM-126, DT-113, DT-147, DT-160, CX-120 y CX-132):
- **La vista de tarjetas de Hosts monta solo las que se ven** ([UI-119](auditoria-0.4-hallazgos.md#ui-119)), también al buscar y al llegar al final. Las tarjetas miden y se ordenan igual que antes, y la que tiene el teclado no lo pierde cuando cambia el ancho de la ventana.
- **El editor de hosts pregunta lo justo** ([UI-149](auditoria-0.4-hallazgos.md#ui-149)): lo que hereda se lee una vez por cambio, y no una por cada campo. **Cambiar un ajuste rehace solo lo que lo usa** ([UI-166](auditoria-0.4-hallazgos.md#ui-166)).
- **Con el vault bloqueado, lo que está tapado se para** ([UI-165](auditoria-0.4-hallazgos.md#ui-165)): cuentas atrás, animaciones y parpadeos. Siguen donde estarían al desbloquear, y las conexiones no se tocan.
- **El cursor parpadea sin volver a dibujar el texto** ([TM-124](auditoria-0.4-hallazgos.md#tm-124)), y solo hay temporizador mientras parpadea. **Un programa que cambia los colores no rehace las letras** ([TM-126](auditoria-0.4-hallazgos.md#tm-126)).
- **Un pegado muy largo se dibuja por partes** ([TM-125](auditoria-0.4-hallazgos.md#tm-125)), según se recorre. Lo que se pega es el texto entero, como antes.
- **El lector de pantalla recibe el texto nuevo cinco veces por segundo** ([TM-111](auditoria-0.4-hallazgos.md#tm-111)), y no en cada fotograma. Lo último que sale le llega siempre.
- **Crear, importar o cambiar la frase de una clave no detiene la app** ([DT-113](auditoria-0.4-hallazgos.md#dt-113)): el vault se toma solo para guardar, y si la clave cambió mientras tanto no se pisa. **Abrir una clave al conectar no frena las demás sesiones** ([CX-120](auditoria-0.4-hallazgos.md#cx-120)). El nombre del equipo para una clave nueva se lee sin lanzar otro programa ([DT-147](auditoria-0.4-hallazgos.md#dt-147)).
- **Borrar un grupo, una identidad o una clave copia solo las fichas que cambian** ([DT-160](auditoria-0.4-hallazgos.md#dt-160)), y elegir la identidad que ya estaba no recarga las listas.
- **En reposo, el núcleo no se despierta para mirar** ([CX-132](auditoria-0.4-hallazgos.md#cx-132)): las grabaciones, los túneles y el SFTP esperan un aviso, y el bloqueo automático también cuando no tiene nada que contar (con el vault bloqueado o sin límite puesto). Los túneles y el SFTP notan un corte en el momento, y no hasta un segundo después.

**Medidas, antes y después** (antes, en [Linux](https://github.com/KaiCorpLabs/openward/actions/runs/52770277490); después, en [Linux y Windows](https://github.com/KaiCorpLabs/openward/actions/runs/52775126533), con las mismas cifras. Ahora son el límite de cada prueba, con algo de margen):

| Hallazgo | Qué se mide | Antes | Después |
|---|---|---|---|
| [UI-119](auditoria-0.4-hallazgos.md#ui-119) | Tarjetas montadas con 1000 hosts, al abrir, al buscar y al final de la lista | 1000 | 40, también con 2000 hosts |
| [UI-149](auditoria-0.4-hallazgos.md#ui-149) | Lecturas de la herencia por cada cambio en el editor; entre paréntesis, si el host usa una identidad | 26 (51) | 3 (5) |
| [UI-165](auditoria-0.4-hallazgos.md#ui-165) | Partes de la app que se rehacen en 10 s con el vault bloqueado, con una reconexión en marcha | 1520 | 0 |
| [UI-166](auditoria-0.4-hallazgos.md#ui-166) | Veces que se reconstruye `MaterialApp` al cambiar diez veces un ajuste que no usa | 10 | 0 |
| [TM-111](auditoria-0.4-hallazgos.md#tm-111) | Veces que se rehace el texto para el lector de pantalla en un segundo de salida | 60 | 5 |
| [TM-124](auditoria-0.4-hallazgos.md#tm-124) | Filas dibujadas en diez parpadeos, con 24 filas | 240 | 0 |
| [TM-125](auditoria-0.4-hallazgos.md#tm-125) | Letras maquetadas al preguntar por un pegado de 198.889 | 198.889 | 1998 |
| [TM-126](auditoria-0.4-hallazgos.md#tm-126) | Veces que se rehacen las letras en diez cambios de color | 10 | 0 |
| [DT-113](auditoria-0.4-hallazgos.md#dt-113) | De cinco pasos lentos con una clave del vault, cuántos lo retienen | 5 | 0 |
| [DT-147](auditoria-0.4-hallazgos.md#dt-147) | Programas lanzados para el comentario de una clave nueva (en Linux) | 1 | 0 |
| [DT-160](auditoria-0.4-hallazgos.md#dt-160) | Reservas de memoria al borrar un grupo que nadie usa, con 1000 hosts | 2007 | 2 |
| [CX-120](auditoria-0.4-hallazgos.md#cx-120) | De las cuatro lecturas de una clave en dos conexiones, cuántas ocupan el hilo de la red | 4 | 0 |
| [CX-132](auditoria-0.4-hallazgos.md#cx-132) | Veces que se despiertan un túnel o un SFTP en 60 s, y una grabación en 1,2 s, sin nada que hacer | 59 y 4 | 0 |

**Límites, listas, terminal, claves y reposo:**
- Con el vault abierto y un tiempo de bloqueo puesto, se sigue mirando cada segundo si toca. No se duerme hasta la hora porque ese reloj puede pararse con el equipo suspendido, y ese tiempo cuenta. Los pings de cada conexión también siguen.
- Tras un corte, el SFTP y los túneles hacen su primer intento a los dos segundos, y no a uno. Así la terminal del mismo host llega antes y van por su conexión, en vez de abrir otra. Si llega antes, no esperan más.
- Una conexión cancelada mientras se abre su clave deja ese trabajo acabando por detrás, y cerrar la app lo espera.
- En Windows, el nombre del equipo en el comentario de una clave puede salir en mayúsculas y con 15 letras como mucho. En iOS sigue siendo `openward`, porque el sistema no dice el nombre a las apps.
- Los diálogos abiertos siguen animándose con el vault bloqueado: los que el bloqueo cierra tienen que acabar de cerrarse.
- Con Tab no se llega a una tarjeta que está muy lejos de lo que se ve, como ya pasaba en la vista de lista.
- Arrastrar hasta el final de un pegado muy largo maqueta lo que hay por el camino.
- Para saber de un corte en el momento, el russh que va en el repositorio gana una función más, apuntada en [`OPENWARD_PATCH.md`](../../vendor/russh-0.64.1/VAELIK_PATCH.md).

**Sin probar, listas, terminal, claves y reposo:** nada a mano. Faltan un lector de pantalla de verdad con mucha salida, el consumo de batería en reposo, claves con muchas rondas (`ssh-keygen -a 100`) y un corte de red con una terminal y un SFTP del mismo host.

**Qué deja hecho, registros, salida y arranque** (RG-111, RG-113, RG-114, RG-115, RG-116, RG-117, RG-120, RG-121, TM-102, TM-109, TM-110, TM-115, TM-127, DT-114, DT-133, DT-159, UI-133 y UI-148):
- **Un registro se abre, se recorre y se exporta sin tenerlo entero en memoria** ([RG-111](auditoria-0.4-hallazgos.md#rg-111)). El que tarda en abrirse lo dice en su pestaña («Abriendo el registro…»). Copiar 8 MiB de texto o más no copia nada y ofrece exportarlo, también si es de un solo comando.
- **Los saltos del visor no detienen la ventana** ([RG-114](auditoria-0.4-hallazgos.md#rg-114)): hay uno cada vez y, de los que se piden mientras tanto, solo cuenta el último. El botón de reproducir dice siempre lo que pasa. **La lista de comandos va con la reproducción** ([RG-120](auditoria-0.4-hallazgos.md#rg-120)) y espera cuatro segundos si alguien la está mirando.
- **Cerrar una pestaña no espera a que se escriba su grabación** ([RG-113](auditoria-0.4-hallazgos.md#rg-113)), y la red tampoco. Quien la abre, la exporta o la copia justo después sí espera a que esté entera.
- **Con cada comando se lee solo el registro que cambia** ([RG-116](auditoria-0.4-hallazgos.md#rg-116)), y la lista de Registros hace solo las filas que se ven. Cambiar cuánto se guardan borra por tandas y por detrás ([RG-117](auditoria-0.4-hallazgos.md#rg-117)). La vista previa lee solo lo que rodea a la coincidencia ([RG-121](auditoria-0.4-hallazgos.md#rg-121)).
- **Una búsqueda se para en cuanto llega otra** ([RG-115](auditoria-0.4-hallazgos.md#rg-115)). Cada grabación cifrada se sigue comprobando entera antes de leerla, porque lo pide la especificación y cuesta menos de una décima parte de la búsqueda.
- **Una regla de resaltado propia ya no puede congelar la ventana** ([TM-102](auditoria-0.4-hallazgos.md#tm-102)): corren en el núcleo, con 50 ms por fotograma para todas. La que tarda demasiado se apaga hasta cerrar la app y lo dice en Ajustes; se puede probar otra vez ahí mismo. La que el motor nuevo no sabe leer dice por qué. Ninguna se borra.
- **Cada tramo de texto se parte en celdas una vez por fotograma** ([TM-109](auditoria-0.4-hallazgos.md#tm-109)). De paso, una palabra junto a texto tailandés ya toma su color.
- **La interfaz pasa antes que la salida del terminal** ([TM-110](auditoria-0.4-hallazgos.md#tm-110)): con un programa que escribe sin parar, las teclas y el dibujo no esperan. Copiar una selección la recorre una vez ([TM-115](auditoria-0.4-hallazgos.md#tm-115)) y el fotograma no se copia dentro del núcleo ([TM-127](auditoria-0.4-hallazgos.md#tm-127)).
- **Guardar el historial, las conexiones recientes y las sesiones de tmux no espera al disco** ([DT-114](auditoria-0.4-hallazgos.md#dt-114)). Al salir se espera cuatro segundos como mucho.
- **La cola de transferencias cuenta solo lo que cambia** ([DT-133](auditoria-0.4-hallazgos.md#dt-133)), y los archivos remotos abiertos se vigilan sin que la app espere al disco ([DT-159](auditoria-0.4-hallazgos.md#dt-159)).
- **La ventana se pinta antes de abrir los datos** ([UI-133](auditoria-0.4-hallazgos.md#ui-133)): sale el fondo del tema y, si tarda más de 300 ms, el nombre de la app y una línea fina. Si no hay carpeta de datos, lo dice en vez de quedarse vacía. **Los hosts se leen una vez por cambio** ([UI-148](auditoria-0.4-hallazgos.md#ui-148)).
- **Nada se graba en claro mientras se cifra el vault por primera vez.** Salió al revisar y venía de antes. Una sesión que empieza en ese momento no se graba, y lo dice.

**Cerrados con su medida, sin tocar la app:**
- [RG-112](auditoria-0.4-hallazgos.md#rg-112): abrir el vault con 2000 grabaciones tarda 94 ms, sin contar la contraseña. Lo grabado antes de poner la contraseña maestra se cifra a 112 MiB por segundo, una sola vez.
- [SG-124](auditoria-0.4-hallazgos.md#sg-124): cambiar la contraseña deriva la clave cuatro veces, y tres con el kit de recuperación. Nadie las espera, porque se hacen con el vault libre, y la que se podría quitar es la que comprueba que la cuenta se va a poder recuperar.

**Medidas, antes y después** (antes, en [Linux](https://github.com/KaiCorpLabs/openward/actions/runs/52782357230); después, en [Linux y Windows](https://github.com/KaiCorpLabs/openward/actions/runs/52789703757). Las cuentas son el límite de cada prueba. Los tiempos son de la máquina de la CI, en Linux, y sus límites son amplios):

| Hallazgo | Qué se mide | Antes | Después |
|---|---|---|---|
| [RG-111](auditoria-0.4-hallazgos.md#rg-111) | Memoria máxima al abrir un registro con 1 GiB de salida | 1035 MiB | 0,1 MiB |
| [RG-111](auditoria-0.4-hallazgos.md#rg-111) | Memoria máxima al exportar 32 MiB de salida, como texto y como `.cast` | 84 y 64 MiB | 0,1 MiB |
| [RG-113](auditoria-0.4-hallazgos.md#rg-113) | Pestañas que esperan a su grabación al cerrarse, con el disco parado a propósito | 1 de 1 | 0 |
| [RG-113](auditoria-0.4-hallazgos.md#rg-113) | Hilos de la red ocupados mientras empiezan o acaban dos grabaciones | 2 de 2 | 0 |
| [RG-114](auditoria-0.4-hallazgos.md#rg-114) | De cuatro preguntas de la interfaz durante un salto, las que esperan | 4 | 0 |
| [RG-114](auditoria-0.4-hallazgos.md#rg-114) | Saltos al arrastrar 50 pasos por la línea de tiempo | 50 | 2 |
| [RG-115](auditoria-0.4-hallazgos.md#rg-115) | Grabaciones, de 20, que abre una búsqueda después de llegar otra | 19 | 0 |
| [RG-116](auditoria-0.4-hallazgos.md#rg-116) | Filas hechas con 5000 registros | 5001 | 20 |
| [RG-116](auditoria-0.4-hallazgos.md#rg-116) | Veces que se lee el índice entero en 20 comandos | 20 | 0 |
| [RG-117](auditoria-0.4-hallazgos.md#rg-117) | Registros borrados seguidos, de 300, sin dejar pasar a nadie | 300 | 50 |
| [RG-120](auditoria-0.4-hallazgos.md#rg-120) | Comandos entre el que suena y lo que se ve, al abrir uno con 400 | 376 | 0 |
| [RG-120](auditoria-0.4-hallazgos.md#rg-120) | Filas de comandos rehechas en un segundo de reproducción | 320 | 0 |
| [RG-121](auditoria-0.4-hallazgos.md#rg-121) | Grabaciones leídas enteras al mirar tres coincidencias | 3 | 0 |
| [TM-102](auditoria-0.4-hallazgos.md#tm-102) | `(a+)+$`: antes, en una fila de 20 letras; después, en 60 filas de 1000 | 189 ms, y el doble por cada letra más | 3 ms como mucho |
| [TM-109](auditoria-0.4-hallazgos.md#tm-109) | Claves de letra hechas para una pantalla de 200x60 | 24.000 | 0 |
| [TM-110](auditoria-0.4-hallazgos.md#tm-110) | Lo que espera la interfaz con salida continua, en 99 de cada 100 veces | 101 ms | 0,3 ms |
| [TM-115](auditoria-0.4-hallazgos.md#tm-115) | Copiar 100.000 líneas | 46 ms | 22 ms |
| [TM-127](auditoria-0.4-hallazgos.md#tm-127) | Bytes copiados en el núcleo de un fotograma de 6805 | 6805 | 0 |
| [DT-114](auditoria-0.4-hallazgos.md#dt-114) | Sincronizaciones a disco que espera quien guarda un documento | 2 | 0 |
| [DT-133](auditoria-0.4-hallazgos.md#dt-133) | Transferencias copiadas en cada mirada, con 3000 en la cola y una en marcha | 3000 | 1 |
| [DT-159](auditoria-0.4-hallazgos.md#dt-159) | Respuestas del disco que espera la app cada segundo, con cinco archivos abiertos | 10 | 0 |
| [UI-148](auditoria-0.4-hallazgos.md#ui-148) | Lecturas de los hosts al marcar un favorito, y pestañas rehechas | 2 y 2 | 1 y 0 |

[UI-133](auditoria-0.4-hallazgos.md#ui-133) no se podía medir antes, porque la app no se montaba hasta tener el núcleo. Ahora una prueba comprueba que ya hay algo en pantalla cuando empieza a abrirse; con 5000 registros, abrirlo tarda 50 ms.

**Dos cosas van más despacio, a propósito:**
- Un salto hacia atrás sobre 100 MiB de grabación tarda 237 ms, y antes 148: ahora vuelve a leer el archivo en vez de tenerlo en memoria. La ventana no lo espera.
- El terminal traga 322 MiB por segundo de salida seguida, y antes 418: deja paso a la interfaz cada 16 KiB. Sigue muy por encima de lo que llega por la red.

**Límites, registros, salida y arranque:**
- Cerrar la pestaña de un registro mientras se abre no detiene esa lectura, aunque su resultado se descarta. Bloquear el vault sí la detiene.
- Una búsqueda no espera a la sesión que se acaba de cerrar: puede no ver sus últimas líneas si se busca en ese mismo momento.
- En una fila con letras fuera del inglés, una regla con `\b` puede dejar de ver una palabra pegada a ellas si ese fotograma va justo de tiempo.
- Algunas reglas poco comunes se comportan distinto con el motor nuevo. Las diferencias están apuntadas en `openward-app/src/highlight.rs`.
- Las letras que no se pueden partir en celdas, como algunas del hindi, siguen con el tramo entero o nada.
- Por SSH y Telnet, un cambio de tamaño de la ventana se adelanta a las respuestas que aún esperan para salir.
- La primera vez que se cifra el vault no se dice cuánto falta: 1 GiB de grabaciones son unos nueve segundos.
- En Windows, exportar una grabación grande justo durante ese primer cifrado puede dejarla sin cifrar. La app la aparta, lo dice y deja reintentarlo. Sale de leer el código, sin probar.

**Sin probar, registros, salida y arranque:** nada a mano. Faltan un registro de verdad de cientos de MB en macOS y Windows, el arranque con el disco frío o lento, reglas de resaltado de verdad y salir con un disco de red que no contesta.

**Qué queda de los hallazgos.** Ninguno: 32 hechos y 2 cerrados con la medida que dice que no hacía falta, RG-112 y SG-124.

Todos los hallazgos del hito: BR-115, CX-120, CX-132, SG-124, DT-113, DT-114, DT-133, DT-147, DT-159, DT-160, TM-102, TM-109, TM-110, TM-111, TM-115, TM-124, TM-125, TM-126, TM-127, RG-111, RG-112, RG-113, RG-114, RG-115, RG-116, RG-117, RG-120, RG-121, UI-119, UI-133, UI-148, UI-149, UI-165, UI-166.

### Después de Q5 · Los archivos abiertos en macOS

Salió al cerrar Q5 y no es uno de los 378 hallazgos. Una app abierta desde el Finder puede tener 256 archivos abiertos, y cada conexión de un túnel, cada grabación, cada panel local y cada transferencia gasta alguno. Todo se ha medido en GitHub Actions, en un Mac con macOS 26.7.3 salvo donde se dice otra cosa.

**Confirmado:**
- **La app tenía 256.** Medido en la app empaquetada y abierta con `open`, como desde el Finder: límite blando de 256, duro sin tope y 27 archivos en uso sin nada abierto. Ni el motor de Flutter ni la app lo suben. El `dart` suelto y `flutter_tester` sí, y una shell suele tener más: por eso ninguna prueba lo veía.
- **Un túnel SOCKS lo agota solo.** De 400 conexiones pasan 236. A los 32 segundos el túnel se daba por perdido, y cortaba también esas 236. Hasta entonces la app lo enseñaba «Abierto», sin decir nada.
- **macOS cierra la conexión que no puede entregar.** Si `accept` falla por falta de archivos, esa conexión se pierde: con 10 esperando y 5 intentos quedan 5. En Linux quedan las 10. Cada reintento del túnel cortaba una.
- **Una clave de host cambiada podía pasar por nueva.** Si `~/.ssh/known_hosts` no se podía abrir por falta de archivos, se leía como vacío. Con los archivos al límite y otros abriendo y cerrando, 225 conexiones a un servidor con la clave cambiada preguntaron como si fuera un host nuevo.

**Descartado:**
- **Las grabaciones no pierden nada.** La que está en marcha sigue, se cierra bien y se lee entera después. Una nueva no llega a empezar, porque antes falla el terminal.
- **El SFTP y los paneles locales ya lo dicen:** fallan con «Too many open files». El vault se guarda aunque no quede ninguno.

**Qué cambia:**

| Qué | Antes | Después |
|---|---|---|
| Archivos que puede abrir la app | 256 | 10.240, o el límite duro si es menor |
| Conexiones que pasan, de 400 a la vez por un SOCKS | 236 | 400 |
| Las 236 que ya iban, con el límite agotado | cortadas a los 32 s | siguen los 50 s que duró la medida |
| Claves cambiadas que se preguntan como nuevas, con los archivos al límite | 225 | 0 de 22.652 intentos |

- **El límite** lo sube el núcleo al arrancar (`openward-limits`). 10.240 es lo máximo que macOS documenta para `setrlimit`. El shell local, GNU Screen y los ProxyCommand siguen recibiendo el de siempre: hay programas que hacen algo por cada archivo posible, o que usan `select`, que no pasa de 1024.
- **El túnel sin sitio** lo dice en su ficha, no intenta aceptar hasta que puede abrir otro archivo y no se da por perdido.
- **Un `known_hosts` que no se pudo abrir** hace fallar la conexión y dice por qué. Uno que no existe, o sin permiso, sigue contando como vacío, igual que en OpenSSH.

**Lo que salió al revisarlo, antes de la beta 10.** Sale con lo de arriba en la 0.4.0-beta.10; quedan sus pruebas a mano ([lo nuevo de la beta 10](prueba-v0.4.md#lo-nuevo-de-la-beta-10)).
- **Un solo byte que no es UTF-8 vaciaba `known_hosts` entero.** Bastaba un comentario con un acento en Latin-1. Una clave cambiada se preguntaba como la de un host nuevo, y una línea `@revoked` no contaba. Venía de antes de Q5. Ahora ese byte no estropea nada más, la pantalla de claves enseña todas las líneas y olvidar una deja las demás byte a byte.
- **Cualquier otro fallo al leerlo** (un disco que falla, un archivo bloqueado por otro programa) hace fallar la conexión, como la falta de archivos. Solo cuenta como vacío lo que no existe, no es un archivo o no tiene permiso.
- **Quedarse sin archivos al reconectar ya no es el final.** La pestaña, el SFTP o el túnel lo vuelven a intentar, como cuando falla la red. El mensaje dice «no se ha podido leer known_hosts», no que haya fallado la red. En la pestaña y en el SFTP, «Detalles» dice qué archivo es; un túnel solo dice «Reconectando…» mientras lo intenta.
- **Un diálogo abierto se queda con el teclado aunque el terminal se reconecte debajo.** Antes el terminal se lo quitaba, y el Intro que era para el diálogo llegaba al servidor.
- **Un túnel remoto sin archivos** espera a que haya sitio y lo dice. Antes echaba la culpa al destino. También con un destino por nombre, como el `localhost` que propone el editor: en macOS, sin sitio, un nombre no se resuelve y el error no habla de archivos.
- **Un túnel que escucha en IPv4 e IPv6** ya no deja de decir que no hay sitio cuando solo uno de los dos lo ha encontrado.
- **Los fallos sueltos al aceptar, separados en el tiempo,** ya no se suman hasta cerrar el túnel.
- **Una shell que no llega a arrancar, por falta de archivos por ejemplo, ya no cuenta como que no dice su `PATH`.** Se le vuelve a preguntar en la conexión siguiente. Antes, los ProxyCommand se quedaban sin las carpetas de Homebrew hasta reiniciar la app.
- **En Windows, el agente SSH ocupado un instante ya no se da por ausente.** Quien entra se queda con su tubería hasta que el agente abre otra, y quien llegaba en medio seguía sin sus claves. Ahora espera hasta 5 segundos, como hace `ssh`. Salió al comprobar que las pruebas del agente no corrían en Windows, y ya corren.
- **En Windows, el agente reenviado a un servidor se suelta cuando el servidor termina.** Cada uso dejaba ocupado un hueco hasta cerrar la conexión, y a los 64 el servidor se quedaba sin agente. Una tubería no puede avisar de que ya no llega nada más, y cada lado esperaba al otro. Ahora se suelta cuando el agente ha contestado a todo lo que se le ha pedido, en todos los sistemas. Lo encontró la prueba `so_many_at_once_and_no_more` la primera vez que corrió en Windows.

**La prueba del SOCKS fallaba por la cola del sistema, no por los archivos.** macOS guarda como mucho 128 conexiones a la espera de que el programa las acepte (`kern.ipc.somaxconn`). Con las SYN cookies activadas (`net.inet.tcp.syncookie`), corta las que llegan cuando no caben, y el túnel no llega a saber de ellas. macOS las trae activadas (así están en el código de XNU y en el Mac donde fallaba) y los runners de GitHub no, así que allí no se veía. Un programa mínimo, sin nada de OpenWard, pierde conexiones igual: con 300 en el mismo instante, en todas las rondas. Medido en runners con macOS 26.7.3, cambiando solo ese valor:

| Qué | Sin SYN cookies | Con SYN cookies |
|---|---|---|
| La prueba de antes, con 300 en el mismo instante | falla 0 de 159 | falla 79 de 206 |
| La prueba de ahora, de 100 en 100 | falla 0 de 206 | falla 0 de 236 |

La prueba abre ahora las 300 de 100 en 100, las tiene todas abiertas a la vez y les pide destino a todas juntas.

**Pruebas:** `openward-limits` (el límite, el duro y lo que reciben los programas), una más en `openward-pty`, en `openward-ssh` (ProxyCommand) y en `openward-app` (GNU Screen) con lo que recibe cada uno, `the_app_starts_with_room_for_more_files`, `a_tunnel_says_that_there_is_no_room_for_more_files`, `accepting_waits_for_room_for_more_files`, `known_hosts_that_could_not_be_opened_are_not_empty_ones` y, en la app, `tunnels_test`. De la revisión: `a_byte_that_is_not_utf8_costs_no_line`, `only_what_is_not_there_reads_as_empty`, `a_changed_key_is_one_whatever_the_comments_say`, `known_hosts_that_cannot_be_read_are_a_passing_failure`, `a_remote_tunnel_waits_for_room_for_more_files`, `waiting_for_room_is_said_each_time_it_looks`, `failures_far_apart_are_not_in_a_row`, `an_address_that_was_not_tried_says_more_than_a_refusal`, `a_pipe_that_is_taken_is_waited_for`, `an_agent_that_stays_is_let_go_of`, `what_was_asked_is_answered_before_letting_go` y, en la app, `messages_test` y `connection_cards_test`.

**Límites:**
- Solo se sube en macOS. Linux da 1024 y no se ha medido allí; iOS tampoco.
- Sin sitio, en macOS se pierde la conexión con la que el túnel lo descubre. Las demás esperan en la cola del sistema, que es de 128, y las que no caben se retrasan o se cortan.
- Con los archivos agotados del todo, la lista de claves de host y la vista previa de `~/.ssh/config` salen vacías sin decir por qué, y un nombre que no se puede resolver se cuenta como que no existe. Se arregla solo al cerrar algo.
- Un shell elegido con una ruta relativa (`./mi-shell`) recibe el límite de la app. También los programas que la app abre por su cuenta para una tarea corta, como `open`, y el editor que se elige para los archivos remotos.
- Un túnel que vuelve a abrirse justo cuando no queda sitio ni para escuchar se da por perdido. No se ha visto; sale de leer el código.

### Q6 · Interfaz, diseño y accesibilidad (~43 jornadas)

Lo que se ve y se toca, con las pruebas del sistema de diseño subidas al nivel de lo que ya prometen.
- **Contraste que se mide:** `control` separado de `border` y a 3:1 sobre los cuatro fondos en cada tema, exigido en `theme_test` ([DS-113](auditoria-0.4-hallazgos.md#ds-113)); el texto sobre el acento a 4,5:1 en los tres temas que no llegan ([DS-118](auditoria-0.4-hallazgos.md#ds-118)); y un estado deshabilitado definido en el tema ([DS-119](auditoria-0.4-hallazgos.md#ds-119)).
- **Todo con teclado:** los menús contextuales se abren sin ratón ([DS-112](auditoria-0.4-hallazgos.md#ds-112)); Intro sobre la estrella o «Editar» pulsa ese botón y no conecta ([DS-105](auditoria-0.4-hallazgos.md#ds-105)); los atajos del pie de Hosts actúan sobre la fila elegida ([DS-106](auditoria-0.4-hallazgos.md#ds-106)); las listas llevan a la vista la fila seleccionada ([UI-134](auditoria-0.4-hallazgos.md#ui-134)); y la barra de pestañas lleva a la vista la activa ([UI-135](auditoria-0.4-hallazgos.md#ui-135)).
- **Atajos en una sola tabla:** hoy son cuatro y ya no coinciden ([AR-105](auditoria-0.4-hallazgos.md#ar-105)); de ahí salen Ctrl+Mayús+flechas fuera de macOS ([UI-116](auditoria-0.4-hallazgos.md#ui-116)), Ctrl+Alt+L, que choca con AltGr+L ([UI-117](auditoria-0.4-hallazgos.md#ui-117)), y reabrir pestaña en Windows y Linux ([UI-128](auditoria-0.4-hallazgos.md#ui-128)).
- **Lector de pantalla:** la salida nueva del terminal se anuncia ([TM-112](auditoria-0.4-hallazgos.md#tm-112)); el estado de la sesión está en el nombre accesible de pestañas y filas ([DS-115](auditoria-0.4-hallazgos.md#ds-115)); los avisos con «Detalles» no desaparecen a los cuatro segundos ([DS-114](auditoria-0.4-hallazgos.md#ds-114)); y `Announcer` sigue también el SFTP, las transferencias y el bloqueo ([DS-127](auditoria-0.4-hallazgos.md#ds-127)).
- **Direcciones:** una sola forma de entender `usuario@host:puerto`, compartida por Dart y Rust ([AR-110](auditoria-0.4-hallazgos.md#ar-110)), que acepta IPv6 sin corchetes y `ssh://` ([UI-113](auditoria-0.4-hallazgos.md#ui-113)), valida en el editor y no al conectar ([UI-114](auditoria-0.4-hallazgos.md#ui-114)) y no conecta a un host guardado que solo se parece ([UI-109](auditoria-0.4-hallazgos.md#ui-109)).
- **Formularios:** lo tecleado sin confirmar no se descarta al guardar ([UI-110](auditoria-0.4-hallazgos.md#ui-110)), «Guardar como host» conserva el protocolo ([UI-111](auditoria-0.4-hallazgos.md#ui-111)) y el host de salto y el grupo se eligen con búsqueda ([DS-110](auditoria-0.4-hallazgos.md#ds-110)).
- **Borrar con red:** eliminar un host o un grupo dice lo que arrastra y se puede deshacer ([DS-103](auditoria-0.4-hallazgos.md#ds-103)), y sustituir un espacio de trabajo pide confirmación ([DS-104](auditoria-0.4-hallazgos.md#ds-104)).
- **Sistema de diseño:** `design_tokens_test` cubre separaciones, tamaños de icono y pesos ([DS-123](auditoria-0.4-hallazgos.md#ds-123)); añadir un tema deja de costar treinta colores a mano en cinco sitios ([DS-124](auditoria-0.4-hallazgos.md#ds-124)); los temas de esquinas rectas no llevan píldoras ([DS-122](auditoria-0.4-hallazgos.md#ds-122)); y la auditoría de accesibilidad recorre también el bloqueo, el alta, el SFTP y las tarjetas de conexión ([PR-105](auditoria-0.4-hallazgos.md#pr-105)).
- **Con muchos datos:** los filtros de Hosts dejan de ser una píldora por etiqueta sin tope ([UI-121](auditoria-0.4-hallazgos.md#ui-121)), «Ejecutar en hosts» tiene sitio para la lista y la revisión ([DS-109](auditoria-0.4-hallazgos.md#ds-109)), y la paleta ordena por puntuación y no por tipo ([DS-107](auditoria-0.4-hallazgos.md#ds-107)).
- **Estado que no engaña:** con un panel maximizado, el teclado no deja activo uno que no se ve ([UI-123](auditoria-0.4-hallazgos.md#ui-123)); los menús y editores abiertos desde la barra «a la vista» no usan un widget ya desmontado ([UI-115](auditoria-0.4-hallazgos.md#ui-115)); y «Ejecutar en varios hosts» respeta los valores por defecto del snippet ([UI-124](auditoria-0.4-hallazgos.md#ui-124)).
- **Apariencia:** se ve qué ranura cambia al elegir un tema ([DS-121](auditoria-0.4-hallazgos.md#ds-121)).
- **Pruebas:** las operaciones de pestañas y paneles con más estado ([PR-113](auditoria-0.4-hallazgos.md#pr-113)).

**Puerta:**
- `theme_test` exige 3:1 para `control` y 4,5:1 para los pares añadidos, en los 18 temas;
- `a11y_test` recorre el bloqueo, el alta del vault, el SFTP y las tarjetas de conexión, y prueba el teclado;
- cada acción de un menú contextual se alcanza sin ratón;
- los atajos de la ayuda, del menú de macOS y de la paleta salen de la misma tabla;
- `design_tokens_test` cubre separaciones, iconos y pesos.

**Se hace en cuatro bloques, cada uno con su PR:** hosts, direcciones y formularios; teclado, atajos y pestañas; temas y sistema de diseño; y snippets, lector de pantalla y textos.

**Qué deja hecho, hosts, direcciones y formularios** (UI-109, UI-110, UI-111, UI-113, UI-114, UI-121, UI-143, UI-144, UI-145, UI-151, DS-103, DS-105, DS-106, DS-107, DS-110, DS-120, DS-129, DS-130, DS-138, DS-141, DS-142, DS-144, DS-147, AR-109, AR-110 y PR-119):
- **Una dirección se entiende igual en toda la app** ([AR-110](auditoria-0.4-hallazgos.md#ar-110)): la lee el núcleo, con las mismas reglas que un `ProxyJump`. Vale una IPv6 sin corchetes, `ssh://` y un nombre sin punto, y si lleva la contraseña dentro lo dice y no la guarda ([UI-113](auditoria-0.4-hallazgos.md#ui-113)).
- **Lo escrito gana a un host guardado que solo se parece** ([UI-109](auditoria-0.4-hallazgos.md#ui-109)), si es una IP entera o lleva puerto o protocolo. Con un nombre a medias se sigue abriendo el host guardado. Vale también al instalar una clave, donde podía acabar en otro servidor.
- **El editor separa `usuario@host:puerto`** en sus campos y avisa antes de guardar si la dirección no vale ([UI-114](auditoria-0.4-hallazgos.md#ui-114)). Lo escrito sin confirmar (una etiqueta, un salto, la ruta de una clave) se guarda con lo demás ([UI-110](auditoria-0.4-hallazgos.md#ui-110)), y «Guardar como host» conserva el protocolo y la línea serie ([UI-111](auditoria-0.4-hallazgos.md#ui-111)). Un fallo lleva a su campo ([UI-143](auditoria-0.4-hallazgos.md#ui-143)).
- **El grupo, el host de salto y el host de un túnel se eligen en una lista con búsqueda** ([DS-110](auditoria-0.4-hallazgos.md#ds-110)). Al crear un host o un túnel, el botón principal es el que también conecta o abre; Ctrl+Intro o ⌘+Intro solo guarda ([DS-120](auditoria-0.4-hallazgos.md#ds-120)).
- **Borrar un host o un grupo dice lo que arrastra y se puede deshacer** ([DS-103](auditoria-0.4-hallazgos.md#ds-103)): vuelve el mismo, con sus túneles, su grupo y lo que lo nombraba. Mover un host de grupo también se deshace ([DS-130](auditoria-0.4-hallazgos.md#ds-130)).
- **El teclado en las listas de hosts:** Intro sobre la estrella o «Editar» pulsa ese botón ([DS-105](auditoria-0.4-hallazgos.md#ds-105)); E, F e Intro actúan sobre la fila elegida con el ratón, y del buscador se baja a la lista con la flecha ([DS-106](auditoria-0.4-hallazgos.md#ds-106)). El menú de un host o de un grupo se abre con la tecla de menú o Mayús+F10, que es la primera parte de [DS-112](auditoria-0.4-hallazgos.md#ds-112). Si la fila elegida desaparece, el siguiente Intro no es para otro host.
- **Un clic en Inicio selecciona,** y conectan el doble clic o Intro, como en Hosts y en la barra ([DS-129](auditoria-0.4-hallazgos.md#ds-129)). En un teléfono, un toque sigue conectando.
- **Con muchos hosts:** la página enseña las doce etiquetas más usadas y las demás en una lista con búsqueda ([UI-121](auditoria-0.4-hallazgos.md#ui-121)), y se busca por sistema desde cualquier sitio ([UI-145](auditoria-0.4-hallazgos.md#ui-145)). La paleta pone delante lo que mejor coincide, sea del tipo que sea ([DS-107](auditoria-0.4-hallazgos.md#ds-107)).
- **Nada que no se sepa:** las columnas sin ningún dato no salen, y «Última conexión» se queda vacía en vez de decir «nunca» ([DS-147](auditoria-0.4-hallazgos.md#ds-147)). Con dos sesiones a un mismo host, cerrar una no lo da por terminado ([UI-144](auditoria-0.4-hallazgos.md#ui-144)).
- **Las marcas de entorno propias** se ofrecen al editar otro host, y avisa si dos se llaman igual con otro color ([DS-142](auditoria-0.4-hallazgos.md#ds-142)). El origen de un valor heredado se lee entero ([DS-138](auditoria-0.4-hallazgos.md#ds-138)), las tarjetas de Inicio miden lo mismo ([DS-141](auditoria-0.4-hallazgos.md#ds-141)) y el ejemplo de un agente es el de cada sistema ([DS-144](auditoria-0.4-hallazgos.md#ds-144)).
- **Si los ajustes no se pueden guardar, lo dice** ([UI-151](auditoria-0.4-hallazgos.md#ui-151)), y un salto, un proxy o un entorno a medias ya no salen como error interno ([AR-109](auditoria-0.4-hallazgos.md#ar-109)).
- **Pruebas** ([PR-119](auditoria-0.4-hallazgos.md#pr-119)): las listas, los filtros, las sugerencias, las etiquetas y borrar y deshacer tienen las suyas, también con 2000 hosts.

**Límites, hosts, direcciones y formularios:**
- Solo se deshace lo último que se borró, y mientras el aviso está a la vista: diez segundos, o un minuto con un lector de pantalla. Bloquear el vault lo olvida. Los túneles vuelven cerrados.
- Un host por el que saltan otros sigue sin poder borrarse. Y uno borrado que saltaba por otro no vuelve si ese otro también se borró: conectaría sin pasar por él.
- El aviso de «Deshacer» quita los que esperan detrás, también los de error.
- Un host importado con una dirección que no vale se tiene que corregir para guardarlo. Con ProxyCommand vale cualquier nombre, porque solo lo lee el comando.
- Un usuario con «:», como piden algunas pasarelas, no se puede escribir en la conexión rápida, porque se toma por una contraseña. Sí en el campo del usuario de un host, y se importa bien.
- Cuando haya sincronización, tendrá que aceptar que un elemento borrado vuelva con el mismo identificador.

**Sin probar, hosts, direcciones y formularios:** nada a mano. Faltan un lector de pantalla en los selectores con búsqueda, el teclado de un teléfono en ellos, el Intro del bloque numérico y un `~/.ssh/config` de verdad con saltos raros.

**Qué deja hecho, teclado, atajos y pestañas** (UI-115, UI-116, UI-117, UI-123, UI-128, UI-134, UI-135, UI-146, UI-152, UI-155, UI-156, UI-157, UI-158, DS-112, DS-139, DS-140, DS-143, DS-163, AR-105 y PR-113):
- **Una sola tabla de atajos** ([AR-105](auditoria-0.4-hallazgos.md#ar-105)), en `window/shortcut_table.dart`: de ella salen lo que hace la ventana, lo que el terminal le deja pasar, los menús, la ayuda y las etiquetas. Añadir un atajo sin decidir qué hace no compila.
- **Atajos que no iban:** reabrir una pestaña con el terminal delante, en Windows y Linux ([UI-128](auditoria-0.4-hallazgos.md#ui-128)); agrandar la letra con la tecla «+» de un teclado español ([UI-146](auditoria-0.4-hallazgos.md#ui-146)); y ⌃Tab con un terminal delante, en un Mac.
- **AltGr+L ya no bloquea el vault** ([UI-117](auditoria-0.4-hallazgos.md#ui-117)). En Windows y Linux lo bloquean Ctrl+Mayús+Alt+L y Ctrl+Alt+L: el segundo lo usan algunos escritorios para bloquear la pantalla.
- **Los atajos de paneles solo actúan con la pestaña partida** ([UI-116](auditoria-0.4-hallazgos.md#ui-116)). Con un solo panel, esas teclas son del programa, y en un campo con texto Ctrl+Mayús+flecha selecciona palabras.
- **Paneles:** con uno maximizado, ir a otro maximiza ese ([UI-123](auditoria-0.4-hallazgos.md#ui-123)); se agrandan y se encogen con el teclado, y los divisores y el borde de la barra son deslizadores para un lector de pantalla ([DS-163](auditoria-0.4-hallazgos.md#ds-163)); ninguno se dibuja sin sitio, por muchos que haya ([UI-155](auditoria-0.4-hallazgos.md#ui-155)); solo se ilumina el divisor que se arrastra ([DS-143](auditoria-0.4-hallazgos.md#ds-143)); dos con el mismo nombre llevan número en todas partes ([UI-157](auditoria-0.4-hallazgos.md#ui-157)); y el menú de macOS sabe cuándo hay uno maximizado ([UI-158](auditoria-0.4-hallazgos.md#ui-158)).
- **Pestañas:** la × cierra al momento, sin traer delante la pestaña ni pedir un nombre ([UI-156](auditoria-0.4-hallazgos.md#ui-156)); la de delante queda a la vista, la rueda mueve la barra y los extremos dicen que hay más ([UI-135](auditoria-0.4-hallazgos.md#ui-135)); un menú abierto actúa sobre su pestaña aunque otra se cierre ([UI-152](auditoria-0.4-hallazgos.md#ui-152)).
- **Todo lo que tenía menú con el ratón se alcanza con el teclado** ([DS-112](auditoria-0.4-hallazgos.md#ds-112)): las filas de los registros, con la tecla de menú; lo de pestañas y paneles, desde la paleta y desde un menú «Pestaña» nuevo en macOS. «Cerrar la pestaña» en la paleta pregunta si el host está marcado, como el atajo.
- **Los selectores con flechas** enseñan siempre la fila elegida ([UI-134](auditoria-0.4-hallazgos.md#ui-134)), la búsqueda cabe en un panel estrecho ([DS-140](auditoria-0.4-hallazgos.md#ds-140)), el resumen de Hosts no se corta por su atajo ([DS-139](auditoria-0.4-hallazgos.md#ds-139)) y la barra que asoma espera a que se cierre su menú ([UI-115](auditoria-0.4-hallazgos.md#ui-115)).
- **Pruebas** ([PR-113](auditoria-0.4-hallazgos.md#pr-113)): duplicar, mover, separar, soltar, reabrir y cerrar pestañas y paneles tienen las suyas.
- **De paso, cinco fallos que ya estaban:** un panel que se cerraba mientras se arrastraba podía dejar otra sesión abierta y sin pestaña; con su menú abierto, volvía muerto; lo escrito en el buscador de un panel vacío podía ir al terminal de al lado; recolocar un panel apagaba la difusión; y «Intercambiar» desde el segundo panel no hacía nada.

**Límites, teclado, atajos y pestañas:**
- Los atajos siguen sin poder cambiarse: hay dos juegos, el de un Mac y el de un PC.
- En algunos escritorios de Linux, Ctrl+Mayús+Alt con las flechas mueve ventanas: allí el tamaño de un panel se cambia desde la paleta.
- Una pestaña no coge el foco del teclado: su menú se alcanza desde la paleta.
- Con la paleta abierta, si la pestaña de delante termina sola, dividir, maximizar o difundir actúan sobre la que queda delante. Cerrar y cambiar el nombre, no.
- Esc mientras se arrastra cancela el arrastre, pero la tecla llega también al terminal.
- Un panel muy estrecho esconde la cuenta y las flechas de la búsqueda; Intro y Mayús+Intro siguen pasando de una a otra, salvo con el teclado en pantalla de una tableta.

**Sin probar, teclado, atajos y pestañas:** nada a mano. Faltan AltGr y «+» en un Windows de verdad, ⌃Tab en la barra de menús de un Mac, la rueda y el trackpad sobre la barra de pestañas, el arrastre de paneles con el dedo y los deslizadores con un lector de pantalla.

**Qué deja hecho, temas y sistema de diseño** (DS-113, DS-118, DS-119, DS-121, DS-122, DS-123, DS-124, DS-154, DS-155, DS-156, DS-157, DS-158, DS-159, DS-160 y DS-162):
- **El borde de lo que se pulsa o se escribe se ve en los 18 temas** ([DS-113](auditoria-0.4-hallazgos.md#ds-113)): 3:1 sobre los cuatro fondos. Los paneles, menús y tarjetas llevan un color propio, `outline`, que conserva el borde suave de antes. De paso, en un teléfono con «Alto contraste» las letras de la barra de teclas no se veían: eran del color de la tecla.
- **Lo que va sobre el color de acento se lee en todos** ([DS-118](auditoria-0.4-hallazgos.md#ds-118)); fallaban cuatro temas, no tres. También los avisos sobre una fila elegida o bajo el ratón ([DS-155](auditoria-0.4-hallazgos.md#ds-155)) y el texto bajo el resultado elegido de una búsqueda ([DS-160](auditoria-0.4-hallazgos.md#ds-160)).
- **Lo que no se puede pulsar se ve apagado** ([DS-119](auditoria-0.4-hallazgos.md#ds-119)), esté marcado o no, también dentro de un diálogo.
- **Una galería con «Tema en claro» y «Tema en oscuro»** ([DS-121](auditoria-0.4-hallazgos.md#ds-121)), sin las dos listas que repetían lo mismo. Si se elige el tema que ahora no está en pantalla, lo dice. El elegido lleva una marca que no depende del tono, aquí y en el primer arranque.
- **«Alto contraste» cuando lo pide el sistema** ([DS-162](auditoria-0.4-hallazgos.md#ds-162)), con cualquier tema y desde la primera imagen, con un interruptor en Apariencia para evitarlo.
- **Los temas de esquinas rectas** las llevan también en filas, pestañas y filtros ([DS-122](auditoria-0.4-hallazgos.md#ds-122)), y las teclas se dibujan con una fuente que las tiene ([DS-156](auditoria-0.4-hallazgos.md#ds-156)).
- **Una pieza para cada cosa:** el título de un diálogo con icono ([DS-154](auditoria-0.4-hallazgos.md#ds-154)), los botones bajos ([DS-157](auditoria-0.4-hallazgos.md#ds-157)), pedir un texto, filtrar y decir que no hay nada ([DS-158](auditoria-0.4-hallazgos.md#ds-158)), y esperar ([DS-159](auditoria-0.4-hallazgos.md#ds-159)). Al cambiar el nombre a un archivo por SFTP en un ordenador vuelve a quedar elegido sin la extensión, y un espacio de trabajo no acepta un nombre vacío.
- **Añadir un tema** pide quince colores en un solo sitio; lo demás se calcula y las pruebas dicen si no se lee ([DS-124](auditoria-0.4-hallazgos.md#ds-124)).
- **Pruebas** ([DS-123](auditoria-0.4-hallazgos.md#ds-123)): `design_tokens_test` cuenta por archivo las separaciones, los iconos y los pesos escritos a mano, y solo deja que bajen. No deja pasar píldoras, ruedas, botones bajos ni iconos de diálogo hechos aparte.

**Límites, temas y sistema de diseño:**
- En macOS el contraste del sistema no se sigue, porque Flutter no lo dice: hay que elegir «Alto contraste» a mano. En Android, desde la versión 14; en una anterior el interruptor sale y no hace nada, y su ayuda lo dice.
- La ventana de error de arranque sigue el contraste del sistema aunque el interruptor esté apagado: todavía no ha leído los ajustes.
- En el primer arranque, con «Alto contraste» puesto por el sistema, elegir otro tema no cambia lo que se ve, y ahí no se avisa.
- Los colores de terminal que un host tenga puestos se respetan con «Alto contraste».
- Un texto rojo sobre una fila elegida solo llega a 3:1 en seis temas. Hoy ninguna pantalla lo pinta así.
- Quedan valores escritos a mano, los que cuenta `design_tokens_baseline.json`. Se pasan al tocar cada pantalla.

**Sin probar, temas y sistema de diseño:** nada a mano. Faltan los 18 temas en pantalla, sobre todo los botones bajos en una ventana estrecha y los apagados en un diálogo, el contraste del sistema en Windows, Linux, iOS y Android, y la letra al doble en la galería.

**Qué deja hecho, snippets, lector de pantalla y textos** (TM-112, UI-124, UI-153, UI-154, UI-160, UI-163, DS-104, DS-109, DS-114, DS-115, DS-127, DS-135, DS-136, DS-145, DS-146, DS-152, DS-164, DS-165, DS-166 y PR-105):
- **«Ejecutar en hosts» va en dos pasos** ([DS-109](auditoria-0.4-hallazgos.md#ds-109)): elegir, y revisar a toda la altura el texto exacto que se envía. Parte de los valores por defecto del snippet, y una variable vacía sale como `{{nombre}}` ([UI-124](auditoria-0.4-hallazgos.md#ui-124)).
- **Un comando va donde se dijo o no va:** al panel y a la sesión que había al elegirlo, con el número del panel si hay dos iguales ([DS-136](auditoria-0.4-hallazgos.md#ds-136)). Lo que no llegó a una sesión cerrada, cambiada o con Mosh arrancando se dice y se puede repetir, siempre con otra revisión ([UI-163](auditoria-0.4-hallazgos.md#ui-163)). Vale también para el historial. Reintentar una conexión fallida no envía el comando que esperaba, y la tarjeta lo dice ([UI-153](auditoria-0.4-hallazgos.md#ui-153)). Dejar Intro pulsado no aprueba nada sin leer.
- **Borrar un snippet o un túnel se deshace y vuelve el mismo** ([UI-154](auditoria-0.4-hallazgos.md#ui-154)): los hosts que lo usan lo siguen usando, y uno importado sigue pidiendo revisión, que antes se perdía. Pregunta antes solo si algún host lo ejecuta al conectar.
- **Espacios de trabajo:** reemplazar uno pregunta y dice qué había y qué habrá ([DS-104](auditoria-0.4-hallazgos.md#ds-104)), y dos no pueden llamarse igual ([UI-160](auditoria-0.4-hallazgos.md#ui-160)).
- **Un lector de pantalla oye más:** la salida nueva del terminal cuando se detiene, con un ajuste para apagarlo ([TM-112](auditoria-0.4-hallazgos.md#tm-112)); el estado en pestañas, paneles y SFTP, con una × para el fallo, que antes solo se distinguía por el color ([DS-115](auditoria-0.4-hallazgos.md#ds-115)); y los cortes de SFTP, el final de las transferencias y el bloqueo ([DS-127](auditoria-0.4-hallazgos.md#ds-127)). Con el vault bloqueado no se nombra ningún host.
- **Los avisos de error se quedan hasta cerrarlos,** con su botón ([DS-114](auditoria-0.4-hallazgos.md#ds-114)). Uno nuevo quita de delante el anterior, y pulsar otra vez un botón que falla vuelve a decirlo.
- **Una auditoría sin ventana** ([PR-105](auditoria-0.4-hallazgos.md#pr-105)): el alta, el bloqueo, la recuperación, el SFTP y las tarjetas de conexión, en cuatro aspectos y con el tabulador. Encontró y se arreglaron filas de SFTP sin nombre, un botón sin nombre en el teléfono, la barra de estado que no cabía con la letra al doble, un terminal sin sesión del que el teclado no salía y, con la ventana baja, una barra lateral en la que el tabulador saltaba entre las filas y los botones del pie.
- **Un solo vocabulario** ([DS-145](auditoria-0.4-hallazgos.md#ds-145)): «difusión», «mensaje del servidor» y «saltos entre hosts», escrito en `CONTRIBUTING.md`; «poscuántico» lleva su explicación. «Nuevo host» se llama igual en todas partes ([DS-146](auditoria-0.4-hallazgos.md#ds-146)), y ninguna frase se monta juntando trozos ([DS-166](auditoria-0.4-hallazgos.md#ds-166)).
- **Fechas y horas de la región del sistema** ([DS-165](auditoria-0.4-hallazgos.md#ds-165)), también con reloj de 12 horas. En un Mac en español, la pregunta de la red local sale en español ([DS-164](auditoria-0.4-hallazgos.md#ds-164)), y el archivo de claves conocidas se llama por su nombre ([DS-152](auditoria-0.4-hallazgos.md#ds-152)).
- **Las novedades** enseñan lo que hay desde la última versión que se vio, y lo anterior, aparte ([DS-135](auditoria-0.4-hallazgos.md#ds-135)).

**Límites, snippets, lector de pantalla y textos:**
- Lo que lee el lector es lo que se ve: también una contraseña que imprima un programa. Con salida sin fin dice lo último cada cinco segundos, diez líneas como mucho. De un snippet de varias líneas puede leer las últimas, con los valores puestos.
- Lo que espera en la línea del cursor, como «¿Continuar? [s/N]», no se anuncia: depende de que el lector siga el campo con el foco.
- En Android no se lee la salida nueva: cada anuncio corta a TalkBack. Cada fila se sigue leyendo al pasar por ella.
- En Linux el motor de Flutter no pasa al lector los avisos en pantalla. Se anuncian aparte los de deshacer y los de un comando que no se envió, no los demás errores.
- Si varios hosts pierden a la vez el comando que esperaba, queda a la vista el último aviso.
- La auditoría usa dobles de las sesiones, no un servidor de verdad, y no mira una sesión SSH conectada y en reposo.
- El tabulador sigue el orden de la posición, también de lo que queda fuera de la vista. En la barra lateral está arreglado. En un diálogo con una lista larga y botones debajo puede pasar lo mismo, y no se ha mirado.

**Sin probar, snippets, lector de pantalla y textos:** nada a mano. Faltan VoiceOver, NVDA, Orca y TalkBack de verdad, sobre todo con la salida del terminal; la pregunta de la red local en un Mac en español; «Ejecutar en hosts» en un teléfono con el teclado abierto; y una región con reloj de 12 horas en cada sistema.

Todos los hallazgos del hito: TM-112, UI-109, UI-110, UI-111, UI-113, UI-114, UI-115, UI-116, UI-117, UI-121, UI-123, UI-124, UI-128, UI-134, UI-135, UI-143, UI-144, UI-145, UI-146, UI-151, UI-152, UI-153, UI-154, UI-155, UI-156, UI-157, UI-158, UI-160, UI-163, DS-103, DS-104, DS-105, DS-106, DS-107, DS-109, DS-110, DS-112, DS-113, DS-114, DS-115, DS-118, DS-119, DS-120, DS-121, DS-122, DS-123, DS-124, DS-127, DS-129, DS-130, DS-135, DS-136, DS-138, DS-139, DS-140, DS-141, DS-142, DS-143, DS-144, DS-145, DS-146, DS-147, DS-152, DS-154, DS-155, DS-156, DS-157, DS-158, DS-159, DS-160, DS-162, DS-163, DS-164, DS-165, DS-166, PR-105, PR-113, PR-119, AR-105, AR-109, AR-110.

### Q7 · Pruebas, arquitectura, distribución y documentación (~45 jornadas)

Lo que no arregla un fallo de hoy pero decide cuánto cuesta el siguiente. Va en cuatro bloques, cada uno con su momento.
- **Arquitectura, antes de la sincronización (#38):** un único aviso de cambios del vault al que se suscribe cada proveedor, en lugar de 66 `refresh()` a mano ([AR-101](auditoria-0.4-hallazgos.md#ar-101)); las reglas de alta y edición en `openward-app`, con la FFI solo convirtiendo tipos ([AR-103](auditoria-0.4-hallazgos.md#ar-103)); errores de `openward-ssh` con tipo, sin `downcast` ([AR-104](auditoria-0.4-hallazgos.md#ar-104)); y `openward-app` partido por responsabilidades ([AR-106](auditoria-0.4-hallazgos.md#ar-106)). La sincronización va a escribir en el vault desde fuera de la interfaz, y son justo estas costuras las que toca.
- **Arquitectura de Flutter, por tandas:** una capa entre la interfaz y los tipos generados del puente ([AR-102](auditoria-0.4-hallazgos.md#ar-102)), las dependencias circulares entre carpetas ([AR-107](auditoria-0.4-hallazgos.md#ar-107)) y los cuatro widgets de más de mil líneas ([AR-108](auditoria-0.4-hallazgos.md#ar-108)). Cada tanda, con sus pruebas escritas antes.
- **Pruebas:** un humo de SSH, SFTP y túneles en el runner de Windows ([PR-106](auditoria-0.4-hallazgos.md#pr-106)); pruebas de widget para los módulos que hoy solo cubre `ui_test.dart` ([PR-110](auditoria-0.4-hallazgos.md#pr-110)); pruebas de propiedades en Telnet, la copia `.owvault` y el lector de claves ([PR-115](auditoria-0.4-hallazgos.md#pr-115)); la conformidad del terminal en la CI ([PR-116](auditoria-0.4-hallazgos.md#pr-116)); y las del almacén cifrado de registros y su visor ([PR-104](auditoria-0.4-hallazgos.md#pr-104)).
- **Distribución, con #41:** el paquete de Linux compilado sobre la base más antigua que se quiera soportar, tras medir qué glibc pide hoy ([BR-109](auditoria-0.4-hallazgos.md#br-109)), con su `.desktop` y su icono ([BR-112](auditoria-0.4-hallazgos.md#br-112)); instancia única en Linux y Windows ([BR-110](auditoria-0.4-hallazgos.md#br-110)); el russh vendorizado con su parche como archivo, comprobado en la CI y con criterio de salida ([BR-101](auditoria-0.4-hallazgos.md#br-101)); y una rutina mensual para las dependencias, con tarea propia para `windows` 0.101 ([BR-114](auditoria-0.4-hallazgos.md#br-114)).
- **Documentación, antes de abrir la beta de pago:** la spec del sobre v1 y las constantes que hoy solo están en el código ([DC-102](auditoria-0.4-hallazgos.md#dc-102)), `ARCHITECTURE.md` y las specs al día ([DC-103](auditoria-0.4-hallazgos.md#dc-103), [DC-104](auditoria-0.4-hallazgos.md#dc-104), [DC-105](auditoria-0.4-hallazgos.md#dc-105)) y el índice de `docs/` ([DC-109](auditoria-0.4-hallazgos.md#dc-109)).

**Puerta:**
- ningún `refresh()` manual de datos del vault fuera del proveedor de cambios; las pruebas de alta y edición corren en `openward-app`;
- la CI de Windows conecta, sube y baja por SFTP y abre un túnel contra el sshd del propio sistema;
- el paquete de Linux arranca en un contenedor de la distribución mínima declarada;
- un paso de la CI reproduce `vendor/russh` desde crates.io más el parche;
- `spec/envelope-v1.md` existe y una prueba busca en el código cada cadena que citan las specs.

Todos los hallazgos del hito: BR-101, BR-109, BR-110, BR-112, BR-114, BR-116, PR-104, PR-106, PR-110, PR-115, PR-116, PR-118, DC-102, DC-103, DC-104, DC-105, DC-108, DC-109, AR-101, AR-102, AR-103, AR-104, AR-106, AR-107, AR-108, AR-112.

## Qué no entra

- **Implementar.** Esto es la propuesta; cada hito tendrá su rama, sus PR y su «Qué deja hecho» cuando se haga.
- **Lo que no está en `main`:** sincronización, servidor, cuentas y cobro. Tendrán su propia revisión cuando se integren.
- **Firma, notarización y tiendas** (#41, #68): están declaradas pendientes y no se informan como hallazgos.
- **Pruebas en dispositivos reales y con hardware** (#33, #68). Lo de móvil de aquí sale de leer el código.
- **Una revisión criptográfica externa.** Los hallazgos SG son de lectura del uso de las primitivas, no de las primitivas.
- **Funciones nuevas.** Donde un arreglo pide diseño nuevo (rotación de claves, una conexión por host, texto buscable en sesiones tmux) se propone el paso corto y lo demás queda como decisión.

## Decisiones que hacen falta

Cada una bloquea el hito que se indica. La primera opción es la que se propone.

| Decisión | Opciones | Bloquea |
|---|---|---|
| Qué hace el desbloqueo ante un archivo derivado o una fila que no autentican ([SG-102](auditoria-0.4-hallazgos.md#sg-102), [DT-122](auditoria-0.4-hallazgos.md#dt-122)) | **Aprobada el 2026-12-22:** cuarentena y aviso, cambiando [`spec/protected-local-v1.md`](../../spec/protected-local-v1.md#files-set-aside) y [`spec/vault-sqlite-v2.md`](../../spec/vault-sqlite-v2.md#rows-set-aside). Se descartó mantener el cierre total, diciendo qué archivo es y con una salida | Q1 |
| Carpetas con elementos problemáticos ([DT-104](auditoria-0.4-hallazgos.md#dt-104)) | **Aprobada el 2026-12-22:** «Hecho, con N sin copiar», cambiando la decisión SF-5 y sus dos pruebas. Cambia cómo falla, no el confinamiento: un enlace que sale de la carpeta elegida nunca se copia. Descartada: mantener el fallo, pero permitiendo saltar el elemento al reanudar | Q1 |
| Qué lleva la copia `.owvault` ([SG-106](auditoria-0.4-hallazgos.md#sg-106)) | **Aprobada el 2026-12-23:** corregir el ADR-004 y la spec, avisar al exportar y ofrecer una copia «solo kit» ([`spec/vault-backup-v1.md`](../../spec/vault-backup-v1.md#what-opens-a-copy)). Descartada: dejar el formato y corregir solo los documentos | Q2 |
| Normalizar la contraseña maestra ([SG-111](auditoria-0.4-hallazgos.md#sg-111)) | **Aprobada el 2026-12-23:** NFC bajo una marca de versión, probando en los vaults actuales las dos formas ([`spec/keys-v1.md`](../../spec/keys-v1.md)). Descartada: solo avisar al crearla si no está en NFC | Q2 |
| Rotación de claves ([SG-110](auditoria-0.4-hallazgos.md#sg-110)) | **Aprobada el 2026-12-23:** decirlo ya en la app y en el modelo de amenazas, con un flujo guiado «vault nuevo y restaurar»; la operación «Rotar claves» se decide con la sincronización. Descartada: construirla ahora | Q2 |
| Qué pasa con lo que se edita al bloquear ([UI-107](auditoria-0.4-hallazgos.md#ui-107)) | **Aprobada el 2026-12-23:** mantener las rutas ocultas, como dice la spec, y cerrar solo las sensibles. Descartada: guardar un borrador y reabrirlo | Q2 |
| Teléfono en horizontal ([MV-108](auditoria-0.4-hallazgos.md#mv-108)) | **Aprobada el 2026-12-23:** decidir la estructura por el lado corto y mantener la barra de teclas. Descartada: bloquear la orientación | Q2 |
| Una conexión SSH por host o por panel ([CX-108](auditoria-0.4-hallazgos.md#cx-108)) | **Aprobada el 2026-12-26:** compartir la conexión solo en los hosts que preguntan algo al entrar (contraseña, código, PIN…), al abrir y al volver de un corte; los que entran solos siguen con una por panel. Con ella se acepta que un panel nuevo en un host ya conectado no vuelva a pedir el segundo factor, como ya pasa con SFTP y los túneles. Descartadas: una por panel con las preguntas en fila, que sigue pidiendo un código por panel, y compartirla siempre | Q4 |
| Texto buscable en sesiones tmux ([RG-105](auditoria-0.4-hallazgos.md#rg-105)) | **Aprobada el 2026-12-26:** avisar ahora en la ayuda, en la fila y en el visor, también de que en tmux no hay historial, sugerencias ni resaltado; sacar el texto queda para después. Los avisos están hechos. Descartada: hacerlo ahora | Q4 |
| Qué hace la app al salir si el disco no contesta ([DT-114](auditoria-0.4-hallazgos.md#dt-114)) | **Aprobada el 2026-12-30:** esperar cuatro segundos como mucho y cerrar, como ya se hace con los registros. Se pierde como mucho el último medio segundo del historial y la hora de cierre de las conexiones recientes. Hasta ahora esperaba sin límite | Q5 |
| Copiar el texto de un registro muy grande ([RG-111](auditoria-0.4-hallazgos.md#rg-111)) | **Aprobada el 2026-12-30:** a partir de 8 MiB no se copia nada y se ofrece exportarlo a un archivo | Q5 |
| Reglas de resaltado que cuestan demasiado ([TM-102](auditoria-0.4-hallazgos.md#tm-102)) | **Aprobada el 2026-12-30:** las del usuario pasan a otro motor (`fancy-regex`, en el núcleo) con un tope de coste. La que llega a él queda apagada hasta cerrar la app, con un aviso en Ajustes, y no se borra nunca. Se acepta que alguna regla poco común se comporte distinto con el motor nuevo | Q5 |
| Protección de `main` y alertas ([BR-104](auditoria-0.4-hallazgos.md#br-104), [BR-103](auditoria-0.4-hallazgos.md#br-103)) | Exigir las comprobaciones de Linux y dejar macOS y Windows como informativas hasta arreglar la cola · exigir PR con todo | Q0 |
| Base del paquete de Linux ([BR-109](auditoria-0.4-hallazgos.md#br-109)) | Medir y compilar sobre la LTS anterior · declarar el mínimo actual | Q7 |
| Qué se hace con el russh vendorizado ([BR-101](auditoria-0.4-hallazgos.md#br-101)) | Parche como archivo, comprobado en la CI, y proponerlo upstream con criterio de salida escrito · mantenerlo como está | Q7 |
| El motor alacritty y `spikes/` ([AR-111](auditoria-0.4-hallazgos.md#ar-111), [AR-112](auditoria-0.4-hallazgos.md#ar-112)) | Sacar alacritty de la compilación y mover a `core/` lo que las pruebas del producto usan de `spikes/` · dejarlo | Q0 y Q7 |
| Vocabulario visible ([DS-145](auditoria-0.4-hallazgos.md#ds-145)) | **Aprobada el 2027-01-01:** «vault», «snippet» y «kit» se quedan; «Broadcast» pasa a «Difusión», «banner» a «mensaje del servidor» y «host chaining» a «saltos entre hosts»; «poscuántico» se queda, con una frase que lo explica. Se aplica con los textos del último bloque | Q6 |
| Cuándo gana lo escrito a un host guardado ([UI-109](auditoria-0.4-hallazgos.md#ui-109)) | **Aprobada el 2027-01-01:** solo si es una IP entera o lleva puerto o protocolo. Un nombre a medias abre el host guardado, que es como se busca | Q6 |
| Un clic en Inicio ([DS-129](auditoria-0.4-hallazgos.md#ds-129)) | **Aprobada el 2027-01-01:** selecciona; conectan el doble clic o Intro. En un teléfono, un toque conecta | Q6 |
| Ctrl+Intro o ⌘+Intro al crear un host ([DS-120](auditoria-0.4-hallazgos.md#ds-120)) | **Aprobada el 2027-01-01:** solo guarda, aunque el botón principal sea «Guardar y conectar» | Q6 |
| «Última conexión» sin datos ([DS-147](auditoria-0.4-hallazgos.md#ds-147)) | **Aprobada el 2027-01-01:** vacía. «Nunca» podría no ser cierto: solo se guardan las últimas conexiones de este equipo | Q6 |
| Ir a otro panel con uno maximizado ([UI-123](auditoria-0.4-hallazgos.md#ui-123)) | **Aprobada el 2027-01-01:** se maximiza el panel al que se va | Q6 |
| Bloquear el vault en Windows y Linux ([UI-117](auditoria-0.4-hallazgos.md#ui-117)) | **Aprobada el 2027-01-01:** se añade Ctrl+Mayús+Alt+L y se queda Ctrl+Alt+L | Q6 |
| El sistema pide más contraste ([DS-162](auditoria-0.4-hallazgos.md#ds-162)) | **Aprobada el 2027-01-01:** «Alto contraste» sustituye a cualquier tema, con un ajuste para evitarlo | Q6 |
| Elegir tema ([DS-121](auditoria-0.4-hallazgos.md#ds-121)) | **Aprobada el 2027-01-01:** una sola galería, con «Tema en claro» y «Tema en oscuro», sin los dos desplegables | Q6 |
| Variables vacías en «Ejecutar en hosts» ([UI-124](auditoria-0.4-hallazgos.md#ui-124)) | **Aprobada el 2027-01-01:** se envían como `{{nombre}}` | Q6 |
| «Ejecutar en hosts» ([DS-109](auditoria-0.4-hallazgos.md#ds-109)) | **Aprobada el 2027-01-01:** en dos pasos: elegir y revisar | Q6 |
| Reintentar una conexión que falló ([UI-153](auditoria-0.4-hallazgos.md#ui-153)) | **Aprobada el 2027-01-01:** no envía el snippet que se había aprobado | Q6 |
| Borrar un snippet ([UI-154](auditoria-0.4-hallazgos.md#ui-154)) | **Aprobada el 2027-01-01:** pregunta solo si algún host lo ejecuta al conectar; si no, lo borra y ofrece «Deshacer» | Q6 |

## Riesgos

- **Un tercio de los hallazgos puede caer.** 130 van «(a comprobar)» y los medios y bajos no tienen segunda lectura. La regla de «primero la prueba» lo absorbe: un hallazgo que no se reproduce cuesta una prueba, no un arreglo a ciegas.
- **El plan es más grande que una versión.** Unas 290 jornadas nominales de altos y medios no caben antes de la sincronización. Solo Q0, Q1 y la parte de vault de Q2 bloquean; lo demás se intercala. Si hay que recortar, se recorta por el final de cada hito, no saltándose la puerta.
- **Dos arreglos cambian decisiones con pruebas vigentes** (el cierre total del desbloqueo y SF-5). Cambiarlas sin escribir la decisión dejaría specs y pruebas contradiciendo al código.
- **Los cambios de formato solo se hacen una vez barato.** La normalización de la contraseña y el contenido de `.owvault` cuestan poco hoy y mucho cuando haya vaults sincronizados entre equipos.
- **Los refactors de arquitectura pueden traer regresiones** justo donde hay menos pruebas ([PR-110](auditoria-0.4-hallazgos.md#pr-110)). Por eso van por tandas y con las pruebas antes.
- **La cobertura fue desigual.** Lo leído por muestreo puede esconder hallazgos del mismo tipo que los de las zonas leídas enteras. Una segunda pasada corta sobre ajustes, apariencia y la paleta, al cerrar Q6, lo acotaría.
- **Arreglar la CI puede destapar fallos que hoy pasan** ([PR-103](auditoria-0.4-hallazgos.md#pr-103)). Es el efecto que se busca, pero Q0 puede crecer por ahí.

## Seguimiento

- Cada hito se abre como una issue con la lista de sus hallazgos; al cerrarlo, este documento gana un «Qué deja hecho» y un «Diferencias con el plan», como en la [auditoría de la 0.3](auditoria-0.3.md).
- Un hallazgo se cierra de tres maneras: arreglado (con su prueba), no reproducible (con la prueba que lo demuestra) o aplazado (con el motivo y a qué hito).
- Las fichas no se editan al arreglar: el estado vive en la issue del hito y en el «Qué deja hecho».

## Hallazgos

Las tablas son el índice: el título de cada hallazgo, el primer sitio donde se ve, el esfuerzo y el hito. La ficha completa, con todos los sitios y el arreglo propuesto, está enlazada en el ID.

- **Gravedad:** A, alto: pierde o expone datos, o rompe un camino principal · M, medio: falla en un caso concreto o cuesta trabajo a quien lo sufre · B, bajo: borde, pulido o deuda menor.
- **Esfuerzo:** S, horas · M, de uno a tres días · L, una semana o más.
- **Rutas:** sin el prefijo `core/crates/` ni `app/lib/`. «captura …» es una captura de la CI de ese commit, no un archivo del repositorio.
- **«(a comprobar)»:** hay que ejecutar o medir antes de arreglar.

### BR · Build, CI, release y dependencias

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [BR-101](auditoria-0.4-hallazgos.md#br-101) | M | russh vendorizado con parche propio: sin diff verificable, fuera de Dependabot, sin criterio de salida y atado a versiones candidatas de ssh-key, rsa y pkcs1 (a comprobar) | `vendor/russh-0.64.1/VAELIK_PATCH.md:1-34` | M | Q7 |
| [BR-102](auditoria-0.4-hallazgos.md#br-102) | M | El borrador de release no se crea al empujar un tag: las betas 0.4.0 no tienen release y sus paquetes caducan a los 14 días | `.github/workflows/ci.yml:554-560` | M | Q0 |
| [BR-103](auditoria-0.4-hallazgos.md#br-103) | M | Sin alertas de Dependabot: no hay avisos de seguridad para pub, Gradle, CocoaPods ni Actions, y quizá tampoco para russh (a comprobar) | `.github/workflows/ci.yml:540-552` | S | Q0 |
| [BR-104](auditoria-0.4-hallazgos.md#br-104) | M | main no tiene protección de rama ni comprobaciones obligatorias (a comprobar) | `.github/workflows/ci.yml:13-18` | S | Q0 |
| [BR-105](auditoria-0.4-hallazgos.md#br-105) | M | Los trabajos de macOS se quedan sin runner: cada run lanza 5 y una ráfaga de PR de Dependabot los deja todos en rojo (a comprobar) | `.github/workflows/ci.yml:13-26` | S | Q0 |
| [BR-106](auditoria-0.4-hallazgos.md#br-106) | M | Los spikes S1, S2, S4 y S6 corren en cada push y PR en las tres plataformas, sin filtro por rutas (a comprobar) | `.github/workflows/ci.yml:214-231` | S | Q0 |
| [BR-107](auditoria-0.4-hallazgos.md#br-107) | M | dependabot.yml genera PR sueltas y condenadas y deja ecosistemas sin vigilar | `.github/dependabot.yml:3-33` | S | Q0 |
| [BR-108](auditoria-0.4-hallazgos.md#br-108) | M | Puertas que solo existen en tool/ci.sh: formato Dart, licencias distribuidas, clippy con alacritty, toolchain de cargokit y pruebas móviles (a comprobar) | `tool/ci.sh:86-93` | S | Q0 |
| [BR-109](auditoria-0.4-hallazgos.md#br-109) | M | El paquete de Linux se compila sobre Ubuntu 24.04 y puede exigir glibc 2.39: no arrancaría en LTS anteriores (a comprobar) | `app/tool/linux/Containerfile:4` | M | Q7 |
| [BR-110](auditoria-0.4-hallazgos.md#br-110) | M | Sin instancia única en Linux ni Windows: dos procesos comparten el mismo directorio de datos (a comprobar) | `app/linux/runner/my_application.cc:223-225` | M | Q7 |
| [BR-111](auditoria-0.4-hallazgos.md#br-111) | M | Linux: el bloqueo de pantalla solo se detecta por ScreenSaver.ActiveChanged; con logind (sway, Hyprland, loginctl lock-session) el vault no se bloquea (a comprobar) | `app/linux/runner/my_application.cc:132-140` | S | Q2 |
| [BR-112](auditoria-0.4-hallazgos.md#br-112) | M | El paquete de Linux no trae .desktop ni instala el icono: sin lanzador y con icono genérico en el dock | `app/tool/package-linux.sh:67-69` | S | Q7 |
| [BR-113](auditoria-0.4-hallazgos.md#br-113) | M | La caché de Actions supera los 10 GB y el trabajo App compila el núcleo Rust desde cero en cada run (a comprobar) | `.github/workflows/ci.yml:343-394` | M | Q0 |
| [BR-114](auditoria-0.4-hallazgos.md#br-114) | M | Saltos de dependencias pendientes: windows 0.101 rompe la compilación y hay 95 paquetes de Cargo y 28 de pub atrasados, sin rutina de refresco del lock (a comprobar) | `openward-app/Cargo.toml:58` | M | Q7 |
| [BR-115](auditoria-0.4-hallazgos.md#br-115) | M | Sin presupuesto de tamaño del binario: varias pilas criptográficas enlazadas y nada en la CI vigila el tamaño (a comprobar) | `core/Cargo.toml:41-44` | M | Q5 |
| [BR-116](auditoria-0.4-hallazgos.md#br-116) | B | Windows: la ventana nace en (10,10) con 1280x720 escalados, se sale de la pantalla al 150 % y no recuerda tamaño ni posición (tampoco en Linux) | `app/windows/runner/main.cpp:28-30` | S | Q7 |
| [BR-117](auditoria-0.4-hallazgos.md#br-117) | B | Excepciones de deny.toml sin caducidad que obligue a revisarlas y 43 duplicados solo como aviso | `core/deny.toml:9-26` | S | Q0 |
| [BR-118](auditoria-0.4-hallazgos.md#br-118) | B | Siete trabajos de la CI sin timeout-minutes: un cuelgue o una cola ocupa el run hasta 6 horas | `.github/workflows/ci.yml:59-66` | S | Q0 |
| [BR-119](auditoria-0.4-hallazgos.md#br-119) | B | Zig se descarga sin reintentos en cada trabajo, aunque libghostty ya esté en caché (a comprobar) | `.github/scripts/install-zig.sh:28` | S | Q0 |
| [BR-120](auditoria-0.4-hallazgos.md#br-120) | B | Las compilaciones de depuración llevan el núcleo sin optimizar: Argon2, bcrypt y el camino de frames van mucho más lentos al desarrollar y en las pruebas (a comprobar) | `core/Cargo.toml:41-44` | S | Q0 |

### CX · Conexión: SSH, Mosh, saltos y túneles

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [CX-101](auditoria-0.4-hallazgos.md#cx-101) | A | La reconexión se rinde si el vault está bloqueado: tras suspender el equipo, las sesiones se cierran en vez de volver | `openward-app/src/lib.rs:331-338` | M | Q1 |
| [CX-102](auditoria-0.4-hallazgos.md#cx-102) | M | Cerrar una pestaña persistente sin conexión borra el marcador y deja la sesión tmux huérfana en el servidor (a comprobar) | `tabs/tabs.dart:485-493` | M | Q4 |
| [CX-103](auditoria-0.4-hallazgos.md#cx-103) | M | La reconexión se agota en unos dos minutos y no se entera de cuándo vuelve la red | `openward-app/src/lib.rs:1112` | M | Q4 |
| [CX-104](auditoria-0.4-hallazgos.md#cx-104) | M | Los túneles no vuelven tras un corte: quedan en «Perdido» salvo los de autoarranque con un terminal o SFTP abierto | `openward-app/src/tunnels.rs:320-350` | M | Q4 |
| [CX-105](auditoria-0.4-hallazgos.md#cx-105) | M | Con la clave en el agente, su certificado no se ofrece nunca y los certificados del agente se descartan | `openward-app/src/connect.rs:697-700` | M | Q4 |
| [CX-106](auditoria-0.4-hallazgos.md#cx-106) | M | Claves FIDO `verify-required`: la exigencia de PIN solo está en el archivo, no en la credencial (a comprobar) | `openward-fido/src/hid.rs:119-131` | S | Q4 |
| [CX-107](auditoria-0.4-hallazgos.md#cx-107) | M | Un corte entre la autenticación y el shell se clasifica mal: la sesión se cierra sin reintentar o queda sin tmux | `openward-app/src/lib.rs:1126-1138` | S | Q4 |
| [CX-108](auditoria-0.4-hallazgos.md#cx-108) | M | Cada pestaña o panel abre su propia conexión SSH al mismo host: N inicios de sesión y N preguntas a la vez tras un corte | `tabs/tabs.dart:234-256` | M | Q4 |
| [CX-109](auditoria-0.4-hallazgos.md#cx-109) | M | Mosh envía los paquetes a la primera dirección que resuelve el nombre, no a la que usó SSH (a comprobar) | `openward-app/src/lib.rs:1276` | S | Q4 |
| [CX-110](auditoria-0.4-hallazgos.md#cx-110) | M | Cancelar la apertura de un túnel no cancela la conexión que estaba en marcha | `openward-app/src/lib.rs:537-579` | S | Q4 |
| [CX-111](auditoria-0.4-hallazgos.md#cx-111) | M | «Ejecutar en hosts» admite hosts Telnet y escribe el comando en el inicio de sesión | `snippets/run_on_hosts.dart:107-113` | S | Q4 |
| [CX-112](auditoria-0.4-hallazgos.md#cx-112) | M | Claves cifradas en PEM antiguo, PKCS#8 o PPK: no se pide la frase o se rechaza la correcta | `openward-ssh/src/client.rs:926-937` | M | Q4 |
| [CX-113](auditoria-0.4-hallazgos.md#cx-113) | M | Cerrar un túnel remoto no corta las conexiones que ya pasan por él | `openward-ssh/src/client.rs:323-354` | S | Q4 |
| [CX-114](auditoria-0.4-hallazgos.md#cx-114) | M | Un único límite para todas las direcciones: con IPv6 sin salida no se llega a probar IPv4 (a comprobar) | `openward-ssh/src/client.rs:625` | M | Q4 |
| [CX-115](auditoria-0.4-hallazgos.md#cx-115) | M | Los trabajos SFTP terminados o fallidos mantienen abierta la conexión SSH tras cerrar la pestaña (a comprobar) | `openward-sftp/src/transfer.rs:670-675` | S | Q4 |
| [CX-116](auditoria-0.4-hallazgos.md#cx-116) | B | Una sesión SSH que muere por una señal se trata como salida limpia y su pestaña se cierra sola (a comprobar) | `tabs/tabs.dart:212-220` | S | Q4 |
| [CX-117](auditoria-0.4-hallazgos.md#cx-117) | B | El autoarranque de túneles corre dentro de la tarea de la sesión: retrasa el shell, no tiene límite y un aborto lo deja en «Abriendo» | `openward-app/src/lib.rs:1227` | S | Q4 |
| [CX-118](auditoria-0.4-hallazgos.md#cx-118) | B | Firma sk-ed25519 tomada por DER cuando empieza por 0x30 (una de cada 256) | `openward-fido/src/hid.rs:99-103` | S | Q4 |
| [CX-119](auditoria-0.4-hallazgos.md#cx-119) | B | Un túnel cuyo destino falla no deja rastro: sigue «Abierto» y el cliente solo ve un cierre | `openward-app/src/tunnels.rs:537-554` | S | Q4 |
| [CX-120](auditoria-0.4-hallazgos.md#cx-120) | B | El descifrado de la clave privada (bcrypt-pbkdf) se hace en un worker del runtime de red, que solo tiene dos (a comprobar) | `openward-app/src/connect.rs:910-931` | S | Q5 |
| [CX-121](auditoria-0.4-hallazgos.md#cx-121) | B | El canal del agente se acepta en cualquier momento si el host tiene reenvío, lo pida o no una sesión | `openward-ssh/src/client.rs:356-373` | S | Q4 |
| [CX-122](auditoria-0.4-hallazgos.md#cx-122) | B | Los canales que abre el servidor sin pedirlos (session, x11, direct-tcpip, streamlocal) se aceptan | `openward-ssh/src/client.rs:231-374` | S | Q4 |
| [CX-123](auditoria-0.4-hallazgos.md#cx-123) | B | Certificados de host: no se miran las opciones críticas ni los comodines en los principals | `openward-ssh/src/known_hosts.rs:361-414` | S | Q4 |
| [CX-124](auditoria-0.4-hallazgos.md#cx-124) | B | CONNECT del proxy HTTP: el host se interpola sin validar y quedan copias de la contraseña sin borrar | `openward-ssh/src/proxy.rs:91-99` | S | Q4 |
| [CX-125](auditoria-0.4-hallazgos.md#cx-125) | B | El núcleo deja que el hook convierta en aprendida una clave de host revocada o cambiada | `openward-ssh/src/client.rs:276-299` | S | Q4 |
| [CX-126](auditoria-0.4-hallazgos.md#cx-126) | B | Claves RSA: firma SHA-1 sin avisar si el servidor no anuncia `server-sig-algs`, y un segundo de espera por clave | `openward-ssh/src/client.rs:1224-1228` | S | Q4 |
| [CX-127](auditoria-0.4-hallazgos.md#cx-127) | B | Sin límite de tiempo después de autenticar: abrir canales y listar el agente pueden esperar para siempre | `openward-ssh/src/client.rs:1510-1522` | S | Q4 |
| [CX-128](auditoria-0.4-hallazgos.md#cx-128) | B | El PATH del shell de login se queda en «no hay» si la primera consulta tarda más de 3 s | `openward-ssh/src/client.rs:415-441` | S | Q4 |
| [CX-129](auditoria-0.4-hallazgos.md#cx-129) | B | ProxyCommand en Windows: las comillas del comando se rompen al pasar por `cmd /C` (a comprobar) | `openward-ssh/src/client.rs:392-402` | S | Q4 |
| [CX-130](auditoria-0.4-hallazgos.md#cx-130) | B | El aviso del servidor antes de autenticar (USERAUTH_BANNER) se descarta | `openward-ssh/src/client.rs:231-374` | M | Q4 |
| [CX-131](auditoria-0.4-hallazgos.md#cx-131) | B | Si el límite vence durante el intercambio de claves, la tarea de russh y su socket quedan huérfanos (a comprobar) | `openward-ssh/src/client.rs:664` | M | Q4 |
| [CX-132](auditoria-0.4-hallazgos.md#cx-132) | B | El núcleo sondea en reposo: cada grabación despierta cuatro veces por segundo y cada túnel y SFTP, una (a comprobar) | `openward-app/src/logs/recorder.rs:249-252` | M | Q5 |

### SG · Seguridad: vault cifrado, cripto y secretos

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [SG-101](auditoria-0.4-hallazgos.md#sg-101) | A | El editor de túneles abre a toda la red los túneles con dirección de escucha explícita | `tunnels/tunnel_editor.dart:59` | M | Q1 |
| [SG-102](auditoria-0.4-hallazgos.md#sg-102) | A | Un archivo local derivado ilegible impide desbloquear el vault y la app no dice cuál ni ofrece salida | `openward-app/src/security.rs:350` | M | Q1 |
| [SG-103](auditoria-0.4-hallazgos.md#sg-103) | M | Una contraseña o un kit incorrectos se muestran como «datos locales dañados» | `openward-ffi/src/api/vault.rs:65` | S | Q1 |
| [SG-104](auditoria-0.4-hallazgos.md#sg-104) | M | Orden de bloqueos invertido y temporizador de inactividad que pide escritura cada segundo: posible cuelgue o tirones de la interfaz (a comprobar) | `openward-app/src/security.rs:748` | M | Q2 |
| [SG-105](auditoria-0.4-hallazgos.md#sg-105) | M | El bloqueo por inactividad usa un reloj monotónico que no cuenta el tiempo en suspensión (a comprobar) | `openward-app/src/security.rs:306` | S | Q2 |
| [SG-106](auditoria-0.4-hallazgos.md#sg-106) | M | La copia .owvault lleva el envoltorio que solo depende de la contraseña, contra lo que dicen ADR-004 y keys-v1 | `openward-crypto/src/backup.rs:34` | M | Q2 |
| [SG-107](auditoria-0.4-hallazgos.md#sg-107) | M | La calibración de Argon2id sube pasadas antes que memoria y los parámetros no se revisan nunca (a comprobar) | `openward-crypto/src/password/calibration.rs:47` | M | Q2 |
| [SG-108](auditoria-0.4-hallazgos.md#sg-108) | M | Borrar un registro elimina la clave de la grabación aunque el archivo cifrado no se haya podido borrar, y eso bloquea el vault (a comprobar) | `openward-app/src/logs/mod.rs:697` | S | Q1 |
| [SG-109](auditoria-0.4-hallazgos.md#sg-109) | M | Un fallo al confirmar el kit consume la preparación: hay que repetirlo todo y queda un PDF de un kit que nunca valió | `openward-app/src/security.rs:524` | M | Q2 |
| [SG-110](auditoria-0.4-hallazgos.md#sg-110) | M | Cambiar la contraseña o regenerar el kit no rota claves, la rotación no existe y la app no lo dice | `openward-vault/src/recovery.rs:123` | L | Q2 |
| [SG-111](auditoria-0.4-hallazgos.md#sg-111) | M | La contraseña maestra se usa byte a byte, sin normalización Unicode (a comprobar) | `spec/keys-v1.md:68` | M | Q2 |
| [SG-112](auditoria-0.4-hallazgos.md#sg-112) | B | Las imágenes del protocolo gráfico siguen con los valores por defecto de la biblioteca, sin límite propio (a comprobar) | `openward-ghostty/src/engine.rs:376` | S | Q4 |
| [SG-113](auditoria-0.4-hallazgos.md#sg-113) | B | El aviso de Termius se salta al arrastrar la carpeta y promete un permiso del sistema que en Windows y Linux no existe | `import/programs.dart:38` | M | Q3 |
| [SG-114](auditoria-0.4-hallazgos.md#sg-114) | B | Nombres que pone el servidor se enseñan sin marcar caracteres invisibles en varios diálogos de SFTP | `sftp/sftp_view.dart:393` | S | Q3 |
| [SG-115](auditoria-0.4-hallazgos.md#sg-115) | B | Pegado con caracteres ocultos: el botón por defecto sigue siendo «Pegar» | `terminal/paste.dart:29` | S | Q4 |
| [SG-116](auditoria-0.4-hallazgos.md#sg-116) | B | Caracteres invisibles que la revisión de pegado no marca | `terminal/visible_text.dart:8` | S | Q4 |
| [SG-117](auditoria-0.4-hallazgos.md#sg-117) | B | Clave guardada en `~/.ssh` al importar: en Windows no se fija ningún permiso y no se avisa si queda sin cifrar (a comprobar) | `openward-app/src/programs.rs:957` | S | Q2 |
| [SG-118](auditoria-0.4-hallazgos.md#sg-118) | B | Exportar una clave sigue aplicando `chmod 600` después de copiar y sin mirar si funcionó | `keys/key_actions.dart:60` | S | Q2 |
| [SG-119](auditoria-0.4-hallazgos.md#sg-119) | B | El campo de clave privada pegada no desactiva sugerencias ni aprendizaje del teclado, y el archivo elegido se lee sin límite | `keys/key_dialogs.dart:514` | S | Q2 |
| [SG-120](auditoria-0.4-hallazgos.md#sg-120) | B | Kit de recuperación: copias parciales sin borrar, texto no canónico aceptado y propósito sin comprobar en la copia | `openward-crypto/src/unlock.rs:155` | S | Q2 |
| [SG-121](auditoria-0.4-hallazgos.md#sg-121) | B | La calibración de Argon2id falla ante un error de reserva aunque ya tenga una configuración medida válida (a comprobar) | `openward-crypto/src/password/calibration.rs:32` | S | Q2 |
| [SG-122](auditoria-0.4-hallazgos.md#sg-122) | B | Un error después de `phase(Changing)` en `install_legacy` deja la sesión en «cambiando» hasta reiniciar | `openward-app/src/security.rs:662` | S | Q2 |
| [SG-123](auditoria-0.4-hallazgos.md#sg-123) | B | Un vault.security.json ilegible impide arrancar la app | `openward-app/src/security.rs:158` | S | Q1 |
| [SG-124](auditoria-0.4-hallazgos.md#sg-124) | B | El cambio de contraseña hace cuatro derivaciones Argon2id con el vault retenido, además de la calibración (a comprobar) | `openward-app/src/security.rs:747` | S | Q5 |

### DT · Datos: vault, claves, SFTP e importadores

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [DT-101](auditoria-0.4-hallazgos.md#dt-101) | A | Un solo elemento inválido hace fallar toda la importación de otro programa, con un mensaje genérico | `openward-import/src/putty.rs:215` | M | Q1 |
| [DT-102](auditoria-0.4-hallazgos.md#dt-102) | A | Renombrar o cambiar la frase de una clave del vault puede sobrescribir otra clave distinta | `openward-vault/src/secrets.rs:80-87` | S | Q1 |
| [DT-103](auditoria-0.4-hallazgos.md#dt-103) | A | Una subida «en sitio» interrumpida deja el archivo remoto truncado y el reintento con «solo si es más nuevo» lo da por omitido | `openward-sftp/src/transfer.rs:1283-1292` | M | Q1 |
| [DT-104](auditoria-0.4-hallazgos.md#dt-104) | A | Un solo elemento problemático hace fallar la carpeta entera y «Reanudar» tropieza siempre en el mismo | `openward-sftp/src/transfer_local.rs:229` | M | Q1 |
| [DT-105](auditoria-0.4-hallazgos.md#dt-105) | M | Tras recuperar la conexión las transferencias SFTP no se reanudan solas, y con la pestaña cerrada no pueden reanudarse | `openward-app/src/sftp.rs:228-272` | M | Q3 |
| [DT-106](auditoria-0.4-hallazgos.md#dt-106) | M | La lista de identidades marca como «falta» las claves guardadas en el vault | `openward-ffi/src/api/identities.rs:235-251` | S | Q2 |
| [DT-107](auditoria-0.4-hallazgos.md#dt-107) | M | Al reimportar, los túneles nuevos de hosts ya importados se anuncian pero nunca entran | `openward-app/src/programs.rs:772-780` | S | Q3 |
| [DT-108](auditoria-0.4-hallazgos.md#dt-108) | M | ssh_config con BOM o con un byte que no es UTF-8 se importa mal o no se importa | `openward-import/src/ssh_config.rs:382-391` | S | Q3 |
| [DT-109](auditoria-0.4-hallazgos.md#dt-109) | M | Cualquier carpeta con un `.ini` se toma por SecureCRT y cada `.ini` se convierte en un host | `openward-import/src/detect.rs:188-209` | S | Q3 |
| [DT-110](auditoria-0.4-hallazgos.md#dt-110) | M | Dos sesiones de PuTTY o KiTTY con el mismo nombre dan «duplicate item id» y no se importa nada | `openward-import/src/putty.rs:92-97` | S | Q3 |
| [DT-111](auditoria-0.4-hallazgos.md#dt-111) | M | Termius: se promete «nada a medias», pero los registros que no se entienden se saltan y el resto se importa | `openward-import/src/termius/idb.rs:153-156` | M | Q3 |
| [DT-112](auditoria-0.4-hallazgos.md#dt-112) | M | Con el vault bloqueado la cola de transferencias se ve vacía y deja de actualizarse; la edición remota en curso falla (a comprobar) | `openward-ffi/src/api/app.rs:899-911` | S | Q2 |
| [DT-113](auditoria-0.4-hallazgos.md#dt-113) | M | Generar, importar o cambiar la frase de una clave del vault retiene el mutex del vault durante RSA y bcrypt | `openward-ffi/src/api/keychain.rs:247-259` | S | Q5 |
| [DT-114](auditoria-0.4-hallazgos.md#dt-114) | M | Historial, recientes y sesiones se cifran y se sincronizan a disco en el hilo de la interfaz (a comprobar) | `openward-ffi/src/api/local_data.rs:19-47` | S | Q5 |
| [DT-115](auditoria-0.4-hallazgos.md#dt-115) | M | La navegación SFTP comparte canal con las transferencias y cada petición espera detrás de unos 2 s de datos en vuelo (a comprobar) | `openward-sftp/src/pipe.rs:25-36` | M | Q3 |
| [DT-116](auditoria-0.4-hallazgos.md#dt-116) | M | Las carpetas copiadas pierden el setgid heredado del padre y su contenido cambia de grupo (a comprobar) | `openward-sftp/src/remote.rs:257-266` | S | Q3 |
| [DT-117](auditoria-0.4-hallazgos.md#dt-117) | M | Termius: la unión de identidades es cuadrática y agota el presupuesto, así que los inventarios grandes se rechazan (a comprobar) | `openward-import/src/termius/budget.rs:21-25` | M | Q3 |
| [DT-118](auditoria-0.4-hallazgos.md#dt-118) | M | Un listado remoto con muchos enlaces no se muestra hasta resolverlos todos, a dos idas y vueltas por enlace | `openward-sftp/src/remote.rs:112-116` | S | Q3 |
| [DT-119](auditoria-0.4-hallazgos.md#dt-119) | M | Carpetas remotas enormes: el listado se acumula entero, no se entrega por partes ni se puede cancelar (a comprobar) | `openward-sftp/src/remote.rs:120-146` | M | Q3 |
| [DT-120](auditoria-0.4-hallazgos.md#dt-120) | M | Linux: si falta `secret-tool`, importar de Termius dice «elige Permitir» y no ofrece detalles (a comprobar) | `openward-import/src/termius/keychain.rs:87-97` | S | Q3 |
| [DT-121](auditoria-0.4-hallazgos.md#dt-121) | M | SecureCRT (XML): una clave autocerrada `<key .../>` se apila y nunca se retira (a comprobar) | `openward-import/src/securecrt.rs:44` | S | Q3 |
| [DT-122](auditoria-0.4-hallazgos.md#dt-122) | M | En un vault cifrado, una sola fila dañada impide desbloquear y exportar todo | `openward-vault/src/lib.rs:234` | M | Q1 |
| [DT-123](auditoria-0.4-hallazgos.md#dt-123) | M | En macOS e iOS las escrituras del vault no fuerzan el volcado a disco (falta `fullfsync`) (a comprobar) | `openward-vault/src/store.rs:90` | S | Q2 |
| [DT-124](auditoria-0.4-hallazgos.md#dt-124) | M | La restauración de una copia falla entera si una sola ficha antigua no cumple las reglas de hoy (a comprobar) | `openward-vault/src/backup.rs:286` | S | Q2 |
| [DT-125](auditoria-0.4-hallazgos.md#dt-125) | M | Tras «Continuar sin cifrado» y activar después el cifrado, restaurar una copia se rechaza siempre aunque el vault esté vacío | `openward-vault/src/migration.rs:193` | S | Q2 |
| [DT-126](auditoria-0.4-hallazgos.md#dt-126) | M | Las comprobaciones estrictas de permisos harían fallar las subidas en servidores que rechazan o ignoran SETSTAT (a comprobar) | `openward-sftp/src/transfer.rs:1312` | M | Q3 |
| [DT-127](auditoria-0.4-hallazgos.md#dt-127) | M | Bajar a un disco que no aplica permisos Unix (FAT, exFAT, algunos recursos de red) falla o no reanuda (a comprobar) | `openward-sftp/src/transfer_local.rs:293` | M | Q3 |
| [DT-128](auditoria-0.4-hallazgos.md#dt-128) | M | Una carpeta subida a medias y cancelada queda en 0700 para siempre y volver a subirla la da por buena | `openward-sftp/src/transfer.rs:941-980` | M | Q3 |
| [DT-129](auditoria-0.4-hallazgos.md#dt-129) | M | Los enlaces a carpetas y los archivos especiales se omiten sin decirlo y el trabajo termina «Hecho» | `openward-sftp/src/remote.rs:539-540` | S | Q3 |
| [DT-130](auditoria-0.4-hallazgos.md#dt-130) | M | Cada trabajo fallido o en pausa retiene un descriptor local y «Limpiar terminados» no quita los fallidos (a comprobar) | `openward-sftp/src/transfer.rs:676-679` | S | Q3 |
| [DT-131](auditoria-0.4-hallazgos.md#dt-131) | M | El solape fijo de 16 MiB al reanudar subidas reenvía de más y es menor que la ventana máxima en vuelo (32 MiB) (a comprobar) | `openward-sftp/src/transfer.rs:49` | M | Q3 |
| [DT-132](auditoria-0.4-hallazgos.md#dt-132) | M | Seleccionar muchos archivos es varias veces más lento que copiar la carpeta que los contiene | `openward-sftp/src/transfer.rs:169-196` | M | Q3 |
| [DT-133](auditoria-0.4-hallazgos.md#dt-133) | M | La cola de transferencias copia todos los trabajos por la FFI síncrona y reconstruye la vista cuatro veces por segundo, cambie algo o no (a comprobar) | `sftp/transfers.dart:32-50` | M | Q5 |
| [DT-134](auditoria-0.4-hallazgos.md#dt-134) | M | Cola global de dos trabajos sin reparto por servidor ni prioridad: un host lento bloquea a los demás y a la edición remota | `openward-sftp/src/transfer.rs:637-659` | M | Q3 |
| [DT-135](auditoria-0.4-hallazgos.md#dt-135) | M | Borrar y cambiar permisos en carpetas remotas grandes va elemento a elemento, sin progreso ni cancelación | `openward-sftp/src/remote.rs:350-365` | M | Q3 |
| [DT-136](auditoria-0.4-hallazgos.md#dt-136) | B | Instalar una clave reescribe authorized_keys pasando por UTF-8 con pérdida | `openward-app/src/keychain.rs:628` | S | Q2 |
| [DT-137](auditoria-0.4-hallazgos.md#dt-137) | B | Las claves de ~/.ssh se crean y se sustituyen sin fsync | `openward-app/src/keychain.rs:375-406` | S | Q2 |
| [DT-138](auditoria-0.4-hallazgos.md#dt-138) | B | Si no se puede colocar una clave guardada, la importación da error con el vault ya escrito | `openward-app/src/programs.rs:841-847` | S | Q3 |
| [DT-139](auditoria-0.4-hallazgos.md#dt-139) | B | Pequeñas pérdidas de fidelidad sin aviso en los importadores de PuTTY, MobaXterm, SecureCRT y CSV | `openward-import/src/putty.rs:216-222` | S | Q3 |
| [DT-140](auditoria-0.4-hallazgos.md#dt-140) | B | Errores de transferencia atribuidos al archivo equivocado: fallo local como «cambió» el .part remoto y disco lleno como error genérico en inglés | `openward-sftp/src/pipe.rs:48-59` | S | Q3 |
| [DT-141](auditoria-0.4-hallazgos.md#dt-141) | B | Renombrar una clave del vault acepta nombres vacíos o repetidos, y borrar por vault:<id> no mira el tipo de secreto | `openward-ffi/src/api/keychain.rs:385-397` | S | Q2 |
| [DT-142](auditoria-0.4-hallazgos.md#dt-142) | B | Importar una clave en archivo acepta cualquier texto que contenga «ENCRYPTED» | `openward-app/src/keychain.rs:495-504` | S | Q2 |
| [DT-143](auditoria-0.4-hallazgos.md#dt-143) | B | La ventana de transferencia usa la media desde el inicio: una caída fuerte de velocidad acaba en un falso «se cortó la conexión» (a comprobar) | `openward-sftp/src/pipe.rs:30-36` | S | Q3 |
| [DT-144](auditoria-0.4-hallazgos.md#dt-144) | B | Renombrar cambiando solo mayúsculas falla en sistemas de archivos que no las distinguen | `openward-sftp/src/local.rs:56-61` | S | Q3 |
| [DT-145](auditoria-0.4-hallazgos.md#dt-145) | B | Termius abierto: una tabla recién volcada puede quedar fuera de la lectura sin aviso | `openward-import/src/termius/leveldb.rs:89-107` | S | Q3 |
| [DT-146](auditoria-0.4-hallazgos.md#dt-146) | B | Las claves del vault muestran el tipo y el comentario de otra forma que las de archivo | `openward-app/src/vault_keys.rs:52-54` | S | Q2 |
| [DT-147](auditoria-0.4-hallazgos.md#dt-147) | B | key_comment sigue siendo síncrona y lanza el programa hostname desde el hilo de la interfaz (a comprobar) | `openward-ffi/src/api/keychain.rs:477-503` | S | Q5 |
| [DT-148](auditoria-0.4-hallazgos.md#dt-148) | B | Borrar una clave guardada en el vault o en Secure Enclave deja su referencia en hosts, grupos e identidades (a comprobar) | `openward-vault/src/secrets.rs:132` | S | Q2 |
| [DT-149](auditoria-0.4-hallazgos.md#dt-149) | B | Sin posix-rename, «Reemplazar» un archivo sobre una carpeta del mismo nombre la aparta como .ow-….old y termina bien (a comprobar) | `openward-sftp/src/remote.rs:321-337` | S | Q3 |
| [DT-150](auditoria-0.4-hallazgos.md#dt-150) | B | En Windows, colocar una descarga borra primero el destino y después renombra (a comprobar) | `openward-sftp/src/transfer_local.rs:398-404` | S | Q3 |
| [DT-151](auditoria-0.4-hallazgos.md#dt-151) | B | Si el origen cambia entre intentos, el .part anterior del propio trabajo queda huérfano | `openward-sftp/src/transfer.rs:1399` | S | Q3 |
| [DT-152](auditoria-0.4-hallazgos.md#dt-152) | B | Los archivos cuyo tamaño declarado es 0 (p. ej. /proc, /sys) se descargan vacíos y se dan por copiados | `openward-sftp/src/transfer.rs:1397` | S | Q3 |
| [DT-153](auditoria-0.4-hallazgos.md#dt-153) | B | La subida no cierra el identificador remoto cuando se pausa, se cancela o falla un paso intermedio | `openward-sftp/src/transfer.rs:1280-1307` | S | Q3 |
| [DT-154](auditoria-0.4-hallazgos.md#dt-154) | B | Nombres locales que no son UTF-8 se convierten con pérdida y después no se encuentran | `openward-sftp/src/transfer.rs:1116-1120` | M | Q3 |
| [DT-155](auditoria-0.4-hallazgos.md#dt-155) | B | Los temporales de una instalación de cifrado interrumpida no se limpian nunca | `openward-vault/src/migration.rs:361` | S | Q2 |
| [DT-156](auditoria-0.4-hallazgos.md#dt-156) | B | Los nombres cercanos al máximo del sistema de archivos no caben con el sufijo .ow-xxxxxxxx.part | `openward-sftp/src/transfer.rs:69` | S | Q3 |
| [DT-157](auditoria-0.4-hallazgos.md#dt-157) | B | `update_all` valida cada cambio contra el estado anterior al lote | `openward-vault/src/lib.rs:560` | S | Q2 |
| [DT-158](auditoria-0.4-hallazgos.md#dt-158) | B | «Conservar ambos» parte el nombre por el último punto también en carpetas y en extensiones dobles | `openward-sftp/src/transfer.rs:1163-1168` | S | Q3 |
| [DT-159](auditoria-0.4-hallazgos.md#dt-159) | B | Cada archivo remoto abierto para editar deja un sondeo de disco síncrono cada segundo en el hilo de la interfaz | `sftp/remote_edit.dart:117` | S | Q5 |
| [DT-160](auditoria-0.4-hallazgos.md#dt-160) | B | Trabajo de más en `delete` y `use_identity` del vault | `openward-vault/src/lib.rs:614` | S | Q5 |

### TM · Terminal: motor, render y entrada

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [TM-101](auditoria-0.4-hallazgos.md#tm-101) | A | Pegar o teclear en un terminal local escribe en el PTY con una llamada bloqueante desde el hilo de la interfaz (a comprobar) | `openward-app/src/terminal.rs:685-688` | M | Q1 |
| [TM-102](auditoria-0.4-hallazgos.md#tm-102) | M | Una expresión de resaltado del usuario puede congelar la app: sin tope de coste y en el hilo de la UI | `terminal/highlight.dart:95-102` | M | Q5 |
| [TM-103](auditoria-0.4-hallazgos.md#tm-103) | M | Al reconectar o reiniciar la shell, la nueva hereda los modos del programa que se cortó | `terminal/controller.dart:312` | S | Q4 |
| [TM-104](auditoria-0.4-hallazgos.md#tm-104) | M | En Windows nada detecta que el programa local terminó: la pestaña no se cierra y quedan el hilo lector y el proceso de consola (a comprobar) | `openward-pty/src/lib.rs:104` | M | Q4 |
| [TM-105](auditoria-0.4-hallazgos.md#tm-105) | M | Las reglas de resaltado con `.*`, `\S+` o `$` no colorean nunca | `terminal/highlight.dart:184-186` | S | Q4 |
| [TM-106](auditoria-0.4-hallazgos.md#tm-106) | M | Teclado numérico con Bloq Num apagado: las teclas de movimiento no llegan | `terminal/terminal_pane.dart:517-525` | S | Q4 |
| [TM-107](auditoria-0.4-hallazgos.md#tm-107) | M | El historial no se puede desplazar con el teclado | `terminal/terminal_pane.dart:449-525` | S | Q4 |
| [TM-108](auditoria-0.4-hallazgos.md#tm-108) | M | La rejilla no se ajusta a píxeles de dispositivo: el texto se remuestrea según dónde caiga el panel | `tabs/session_view.dart:186-187` | S | Q4 |
| [TM-109](auditoria-0.4-hallazgos.md#tm-109) | M | El renderer de Dart trocea en grafemas cada tramo dos veces por frame y crea una cadena por celda en cada pasada (a comprobar) | `terminal/renderer.dart:178-190` | S | Q5 |
| [TM-110](auditoria-0.4-hallazgos.md#tm-110) | M | El mutex `state` del terminal no es justo: el análisis de la salida y la compresión del historial pueden dejar esperando a la interfaz (a comprobar) | `openward-app/src/terminal.rs:286-299` | M | Q5 |
| [TM-111](auditoria-0.4-hallazgos.md#tm-111) | M | Con la accesibilidad activa, cada frame con texto nuevo rehace la semántica de todas las filas (a comprobar) | `terminal/renderer.dart:91-100` | S | Q5 |
| [TM-112](auditoria-0.4-hallazgos.md#tm-112) | M | La salida nueva no se anuncia al lector de pantalla (a comprobar) | `terminal/renderer.dart:634-660` | M | Q6 |
| [TM-113](auditoria-0.4-hallazgos.md#tm-113) | M | El desplazamiento con el dedo y con el trackpad no tiene inercia (a comprobar) | `terminal/terminal_pane.dart:993-1027` | M | Q4 |
| [TM-114](auditoria-0.4-hallazgos.md#tm-114) | B | Una salida sincronizada (modo 2026) que no se cierra deja la pantalla vieja hasta el siguiente evento | `openward-ghostty/src/engine.rs:1208` | S | Q4 |
| [TM-115](auditoria-0.4-hallazgos.md#tm-115) | B | Para saber si hay selección se formatea y se copia toda la selección, dos veces y en el hilo de la interfaz (a comprobar) | `terminal/terminal_pane.dart:553` | S | Q5 |
| [TM-116](auditoria-0.4-hallazgos.md#tm-116) | B | El camino de Paragraph no coloca por celda: un símbolo de una fuente de reserva desplaza el resto del tramo (a comprobar) | `terminal/renderer.dart:247-250` | S | Q4 |
| [TM-117](auditoria-0.4-hallazgos.md#tm-117) | B | Algunos emoji pasan al atlas y salen teñidos con el color del texto (a comprobar) | `terminal/renderer.dart:353-363` | S | Q4 |
| [TM-118](auditoria-0.4-hallazgos.md#tm-118) | B | Subrayado doble, ondulado, punteado y discontinuo se pintan todos como uno simple | `terminal/renderer.dart:261-266` | S | Q4 |
| [TM-119](auditoria-0.4-hallazgos.md#tm-119) | B | ⌘/Ctrl+clic sobre un enlace no hace nada si el ratón no se ha movido con la tecla pulsada | `terminal/terminal_pane.dart:1072-1080` | S | Q4 |
| [TM-120](auditoria-0.4-hallazgos.md#tm-120) | B | El núcleo marca `file://` como enlace, pero la interfaz nunca lo abre | `openward-ghostty/src/engine/find.rs:374` | S | Q4 |
| [TM-121](auditoria-0.4-hallazgos.md#tm-121) | B | El texto en composición (IME, teclas muertas) crece con el tamaño de texto de la app y no con la rejilla | `terminal/terminal_pane.dart:1308-1321` | S | Q4 |
| [TM-122](auditoria-0.4-hallazgos.md#tm-122) | B | El zoom tiene pulsaciones muertas con fuentes grandes o pequeñas | `terminal/controller.dart:461-464` | S | Q4 |
| [TM-123](auditoria-0.4-hallazgos.md#tm-123) | B | Esquemas importados: nombres no latinos comparten identificador y se pisan; «Importado» sin traducir | `terminal/scheme_import.dart:19-21` | S | Q4 |
| [TM-124](auditoria-0.4-hallazgos.md#tm-124) | B | El temporizador de parpadeo corre siempre en cada panel, y cuando parpadea repinta la rejilla entera | `terminal/terminal_pane.dart:135-140` | S | Q5 |
| [TM-125](auditoria-0.4-hallazgos.md#tm-125) | B | La vista previa del pegado maqueta todo el texto en un solo párrafo (a comprobar) | `terminal/paste.dart:29` | S | Q5 |
| [TM-126](auditoria-0.4-hallazgos.md#tm-126) | B | Un color de cursor o de fondo puesto por el programa rehace renderer, atlas y métricas (a comprobar) | `terminal/controller.dart:175-195` | S | Q5 |
| [TM-127](auditoria-0.4-hallazgos.md#tm-127) | B | Cada frame cruza la FFI con tres copias del búfer y el título entero, haya cambiado o no (a comprobar) | `openward-app/src/terminal.rs:709-726` | S | Q5 |

### RG · Registros de sesión e historial

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [RG-101](auditoria-0.4-hallazgos.md#rg-101) | M | Borrar desde el visor un registro que sigue grabando no borra nada y la app lo da por borrado | `logs/log_viewer.dart:716` | S | Q4 |
| [RG-102](auditoria-0.4-hallazgos.md#rg-102) | M | Con datos cifrados, una grabación cuyo escritor falló a mitad queda ilegible entera (a comprobar) | `openward-app/src/logs/recorder.rs:294-322` | S | Q4 |
| [RG-103](auditoria-0.4-hallazgos.md#rg-103) | M | El chip no avisa cuando la grabación se detiene sola: fallo de disco, tope de 1 GiB o salida omitida | `terminal/controller.dart:410` | M | Q4 |
| [RG-104](auditoria-0.4-hallazgos.md#rg-104) | M | Tras desbloquear, Registros aparece vacío o desfasado hasta que otra sesión lo refresca (a comprobar) | `openward-app/src/logs/mod.rs:311` | S | Q2 |
| [RG-105](auditoria-0.4-hallazgos.md#rg-105) | M | Las sesiones persistentes (tmux) no dejan texto buscable, marcas de comando, historial ni sugerencias, y nada lo avisa (a comprobar) | `openward-app/src/lib.rs:1142-1146` | L | Q4 |
| [RG-106](auditoria-0.4-hallazgos.md#rg-106) | M | Pausar y reanudar no resincroniza el estado del terminal: texto buscable perdido y reproducción descolocada (a comprobar) | `openward-app/src/logs/recorder.rs:140` | M | Q4 |
| [RG-107](auditoria-0.4-hallazgos.md#rg-107) | M | En envío a varios paneles, solo la grabación del panel con foco recibe las marcas de comando | `terminal/terminal_pane.dart:396` | S | Q4 |
| [RG-108](auditoria-0.4-hallazgos.md#rg-108) | M | Cambiar «Borrar los registros pasados» o «Espacio máximo» borra al instante, sin decir cuánto ni pedir confirmación | `settings/settings_page.dart:770` | S | Q4 |
| [RG-109](auditoria-0.4-hallazgos.md#rg-109) | M | En el visor, Espacio y las flechas arriba/abajo siguen atados a la reproducción mientras se escribe en la barra de búsqueda (a comprobar) | `logs/log_viewer.dart:339` | S | Q4 |
| [RG-110](auditoria-0.4-hallazgos.md#rg-110) | M | Las entradas sin grabación no se pueden borrar una a una y la lista no tiene acciones por fila | `logs/logs_page.dart:107` | S | Q4 |
| [RG-111](auditoria-0.4-hallazgos.md#rg-111) | M | Abrir, exportar y copiar cargan la grabación entera en memoria (hasta 1 GiB de salida por registro) | `openward-app/src/logs/mod.rs:829` | L | Q5 |
| [RG-112](auditoria-0.4-hallazgos.md#rg-112) | M | Cada desbloqueo recorre todos los registros (clave y metadatos dos veces), y la primera vez los recifra enteros sin progreso (a comprobar) | `openward-app/src/logs/mod.rs:329-420` | M | Q5 |
| [RG-113](auditoria-0.4-hallazgos.md#rg-113) | M | Cerrar una sesión termina el registro (join del escritor, fsync y poda) en el hilo de la interfaz; empezar y acabar registros bloquea los workers de red (a comprobar) | `openward-ffi/src/api/session.rs:1269-1273` | M | Q5 |
| [RG-114](auditoria-0.4-hallazgos.md#rg-114) | M | Visor: los saltos no se agrupan, bloquean el hilo de la interfaz y dejan el botón de reproducción en un estado falso (a comprobar) | `logs/log_viewer.dart:1016` | M | Q5 |
| [RG-115](auditoria-0.4-hallazgos.md#rg-115) | M | Una búsqueda sustituida sigue recorriendo todos los registros, y cada archivo cifrado se descifra dos veces (a comprobar) | `openward-app/src/logs/mod.rs:806` | M | Q5 |
| [RG-116](auditoria-0.4-hallazgos.md#rg-116) | M | Cada comando relee y reenvía el índice entero por el hilo de la interfaz, y el índice crece sin tope ni paginación (a comprobar) | `openward-app/src/logs/mod.rs:980` | M | Q5 |
| [RG-117](auditoria-0.4-hallazgos.md#rg-117) | M | Cambiar la retención de los registros borra archivos en el hilo de la interfaz | `openward-ffi/src/api/logs.rs:297-309` | S | Q5 |
| [RG-118](auditoria-0.4-hallazgos.md#rg-118) | B | Exportar texto vacía el archivo de destino antes de saber si puede leer el registro; exportar .cast ignora los errores de lectura | `openward-app/src/logs/mod.rs:843` | S | Q4 |
| [RG-119](auditoria-0.4-hallazgos.md#rg-119) | B | Al bloquear, el visor abierto y los resultados de búsqueda de registros siguen en memoria | `security/boundary.dart:131` | S | Q2 |
| [RG-120](auditoria-0.4-hallazgos.md#rg-120) | B | La lista de comandos del visor no sigue al comando actual y se reconstruye entera diez veces por segundo | `logs/log_viewer.dart:347` | S | Q5 |
| [RG-121](auditoria-0.4-hallazgos.md#rg-121) | B | Vista previa: cada selección lee el texto y la grabación enteros, y cada clic en una coincidencia los vuelve a pedir para no usarlos | `logs/logs_page.dart:173` | S | Q5 |
| [RG-122](auditoria-0.4-hallazgos.md#rg-122) | B | La insignia de las sesiones locales es siempre la de macOS, también en Linux y Windows | `logs/logs_page.dart:508` | S | Q4 |
| [RG-123](auditoria-0.4-hallazgos.md#rg-123) | B | El nombre del archivo exportado pierde las letras no ASCII del nombre del host | `logs/log_viewer.dart:294` | S | Q4 |

### UI · App Flutter: estado, flujos y ciclo de vida

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [UI-101](auditoria-0.4-hallazgos.md#ui-101) | A | Edición remota: tras cancelar por conflicto, el siguiente guardado pisa el cambio del servidor sin preguntar | `sftp/remote_edit.dart:155-160` | S | Q1 |
| [UI-102](auditoria-0.4-hallazgos.md#ui-102) | A | Cerrar la pestaña SFTP o salir con un guardado sin subir borra la copia local sin avisar | `sftp/remote_edit.dart:207-223` | M | Q1 |
| [UI-103](auditoria-0.4-hallazgos.md#ui-103) | A | Las teclas del panel SFTP se comen las de los campos de texto que contiene (filtro, tarjeta de contraseña) (a comprobar) | `sftp/sftp_view.dart:440-498` | S | Q1 |
| [UI-104](auditoria-0.4-hallazgos.md#ui-104) | A | El panel SFTP activo vuelve a pedir el foco en cada repintado, también con un diálogo abierto encima (a comprobar) | `sftp/sftp_view.dart:624-632` | S | Q1 |
| [UI-105](auditoria-0.4-hallazgos.md#ui-105) | M | Importar una clave al vault desde un archivo deja «Importar» desactivado para siempre | `keys/key_dialogs.dart:514-520` | S | Q2 |
| [UI-106](auditoria-0.4-hallazgos.md#ui-106) | M | El diálogo de progreso de importar puede cerrar la ruta principal si el vault se bloquea mientras lee (a comprobar) | `import/programs.dart:95-121` | S | Q2 |
| [UI-107](auditoria-0.4-hallazgos.md#ui-107) | M | Al bloquearse el vault se cierran todos los paneles y diálogos: lo que se estaba editando se pierde sin aviso | `security/boundary.dart:131-137` | M | Q2 |
| [UI-108](auditoria-0.4-hallazgos.md#ui-108) | M | El reenvío del agente, SetEnv, TERM y los certificados de un host importado no se ven ni se pueden cambiar en el editor | `hosts/editor/form.dart:446-467` | M | Q3 |
| [UI-109](auditoria-0.4-hallazgos.md#ui-109) | M | Intro conecta a un host guardado que solo se parece antes que a la dirección escrita | `hosts/sidebar.dart:92-99` | S | Q6 |
| [UI-110](auditoria-0.4-hallazgos.md#ui-110) | M | Lo tecleado sin confirmar (etiqueta, salto, ruta de clave) se descarta al guardar, sin aviso | `hosts/editor/rows.dart:561-570` | S | Q6 |
| [UI-111](auditoria-0.4-hallazgos.md#ui-111) | M | «Guardar como host» desde `telnet://` o `serial://` pierde el protocolo y la línea serie | `home/start_page.dart:94-105` | S | Q6 |
| [UI-112](auditoria-0.4-hallazgos.md#ui-112) | M | La cola abierta desde el indicador de la barra de pestañas no se actualiza | `sftp/queue_view.dart:456-461` | S | Q3 |
| [UI-113](auditoria-0.4-hallazgos.md#ui-113) | M | Direcciones rápidas: IPv6 sin corchetes se rechaza, `ssh://` se toma como parte del usuario y un nombre sin punto no se ofrece | `core/address.dart:73-120` | S | Q6 |
| [UI-114](auditoria-0.4-hallazgos.md#ui-114) | M | El editor guarda `usuario@host:puerto` o `[::1]` tal cual en «Dirección»; el fallo sale al conectar | `hosts/editors.dart:185-196` | S | Q6 |
| [UI-115](auditoria-0.4-hallazgos.md#ui-115) | M | Barra «a la vista» (peek): los menús y editores abiertos desde ella siguen usando un widget ya desmontado (a comprobar) | `home.dart:727-732` | M | Q6 |
| [UI-116](auditoria-0.4-hallazgos.md#ui-116) | M | Fuera de macOS, Ctrl+Mayús+flechas se lo queda siempre la ventana | `home.dart:436-437` | S | Q6 |
| [UI-117](auditoria-0.4-hallazgos.md#ui-117) | M | Ctrl+Alt+L (bloquear el vault) se dispara con AltGr+L en Windows y choca con el bloqueo de pantalla de varios escritorios Linux (a comprobar) | `security/boundary.dart:148-158` | S | Q6 |
| [UI-118](auditoria-0.4-hallazgos.md#ui-118) | M | No se puede escribir una ruta en el SFTP, y el rastro oculta lo que hay por encima de la carpeta personal | `sftp/files.dart:399-413` | M | Q3 |
| [UI-119](auditoria-0.4-hallazgos.md#ui-119) | M | La vista de tarjetas de Hosts monta todas las tarjetas de cada grupo a la vez (a comprobar) | `hosts/hosts_page.dart:491-492` | M | Q5 |
| [UI-120](auditoria-0.4-hallazgos.md#ui-120) | M | La vista previa de importación recalcula el árbol entero por fila en cada clic y no virtualiza (a comprobar) | `import/program_preview.dart:81` | M | Q3 |
| [UI-121](auditoria-0.4-hallazgos.md#ui-121) | M | Filtros de Hosts: una píldora por etiqueta, sin tope y fuera del scroll (a comprobar) | `hosts/hosts_page.dart:379` | M | Q6 |
| [UI-122](auditoria-0.4-hallazgos.md#ui-122) | M | SFTP: renombrar, crear carpeta, eliminar y abrir calculan la ruta después del diálogo | `sftp/sftp_view.dart:380-403` | S | Q3 |
| [UI-123](auditoria-0.4-hallazgos.md#ui-123) | M | Con un panel maximizado, moverse a otro panel con el teclado deja activo uno que no se ve | `tabs/tabs.dart:740-748` | S | Q6 |
| [UI-124](auditoria-0.4-hallazgos.md#ui-124) | M | «Ejecutar en varios hosts» ignora los valores por defecto del snippet y sustituye las variables vacías por nada | `snippets/run_on_hosts.dart:92-95` | S | Q6 |
| [UI-125](auditoria-0.4-hallazgos.md#ui-125) | M | Las tarjetas de conexión (pregunta, «Conectando», reconexión) se destruyen y se recrean en cada redibujado del panel | `tabs/session_view.dart:602-606` | S | Q4 |
| [UI-126](auditoria-0.4-hallazgos.md#ui-126) | M | Edición remota: la pregunta de conflicto queda atada a una vista ya desmontada y la subida falla en cada guardado | `sftp/sftp_view.dart:291` | S | Q1 |
| [UI-127](auditoria-0.4-hallazgos.md#ui-127) | M | Con el vault bloqueado y sesiones vivas, pedir la salida no hace nada visible: la confirmación se abre en el árbol oculto (a comprobar) | `home.dart:105-112` | S | Q2 |
| [UI-128](auditoria-0.4-hallazgos.md#ui-128) | M | Reabrir la pestaña cerrada (Ctrl+Mayús+Alt+T) no funciona en Windows y Linux con el foco en un terminal | `terminal/keys.dart:196-199` | S | Q6 |
| [UI-129](auditoria-0.4-hallazgos.md#ui-129) | M | Varios editores usan `setState` o `ref` tras un `await` sin comprobar `mounted`: el resultado real se cambia por «Error interno» | `snippets/snippet_editor.dart:112-118` | S | Q0 |
| [UI-130](auditoria-0.4-hallazgos.md#ui-130) | M | SFTP: copiar muchos elementos no muestra nada durante la comprobación previa y deja lanzar la copia dos veces (a comprobar) | `sftp/sftp_view.dart:242-262` | M | Q3 |
| [UI-131](auditoria-0.4-hallazgos.md#ui-131) | M | Edición remota: los fallos al abrir salen como «error interno» o no salen | `sftp/sftp_view.dart:210-222` | M | Q3 |
| [UI-132](auditoria-0.4-hallazgos.md#ui-132) | M | Los errores del framework no tienen manejador: en release un fallo de build deja un hueco gris sin aviso ni registro | `main.dart:37` | M | Q0 |
| [UI-133](auditoria-0.4-hallazgos.md#ui-133) | M | Arranque: nada se pinta hasta que el núcleo termina de abrir, y un fallo al buscar la carpeta de datos queda fuera del try (a comprobar) | `main.dart:26-36` | M | Q5 |
| [UI-134](auditoria-0.4-hallazgos.md#ui-134) | M | Listas con selección por teclado que no desplazan a la fila elegida: selector de panel nuevo y paleta de snippets | `tabs/pane_header.dart:329-353` | S | Q6 |
| [UI-135](auditoria-0.4-hallazgos.md#ui-135) | M | Con muchas pestañas, la barra no lleva a la vista la pestaña activa ni se desplaza con la rueda | `tabs/tab_strip.dart:255-288` | M | Q6 |
| [UI-136](auditoria-0.4-hallazgos.md#ui-136) | M | Importar: la vista previa no enseña los avisos; lo retirado o no entendido solo se sabe después de importar | `import/program_preview.dart:305-315` | M | Q3 |
| [UI-137](auditoria-0.4-hallazgos.md#ui-137) | M | SFTP con carpetas grandes: cada fila y cada tecla recorren toda la selección o todo el listado (a comprobar) | `sftp/sftp_view.dart:1132-1134` | M | Q3 |
| [UI-138](auditoria-0.4-hallazgos.md#ui-138) | M | Los paneles SFTP no se manejan enteros con teclado | `sftp/sftp_view.dart:464-473` | M | Q3 |
| [UI-139](auditoria-0.4-hallazgos.md#ui-139) | M | analysis_options solo añade unawaited_futures: los Future descartados en funciones no async no los caza nadie | `app/analysis_options.yaml:16-19` | S | Q0 |
| [UI-140](auditoria-0.4-hallazgos.md#ui-140) | B | «Subir a un servidor» no se puede cancelar mientras escribe la clave (a comprobar) | `keys/key_dialogs.dart:696` | S | Q2 |
| [UI-141](auditoria-0.4-hallazgos.md#ui-141) | B | Un host con la sesión «sin respuesta» sale como inactivo en la barra, el raíl y la página de Hosts | `hosts/sidebar.dart:1194-1212` | S | Q4 |
| [UI-142](auditoria-0.4-hallazgos.md#ui-142) | B | Tras importar con claves, la lista de claves no se refresca: contador y selector desfasados | `import/programs.dart:82` | S | Q3 |
| [UI-143](auditoria-0.4-hallazgos.md#ui-143) | B | `validate()` no mira el protocolo en vigor: un campo que ya no se ve puede bloquear el guardado | `hosts/editor/form.dart:393-428` | S | Q6 |
| [UI-144](auditoria-0.4-hallazgos.md#ui-144) | B | Recientes: con dos sesiones al mismo destino, cerrar la primera lo da por terminado | `home/recent.dart:141-158` | S | Q6 |
| [UI-145](auditoria-0.4-hallazgos.md#ui-145) | B | El buscador de Hosts compara el sistema con la consulta entera, y solo esa página busca por sistema | `hosts/hosts_page.dart:127-135` | S | Q6 |
| [UI-146](auditoria-0.4-hallazgos.md#ui-146) | B | Agrandar el texto (Ctrl+=) no se puede teclear con un teclado español fuera de macOS (a comprobar) | `home.dart:412-415` | S | Q6 |
| [UI-147](auditoria-0.4-hallazgos.md#ui-147) | B | Importar no da señal de actividad mientras detecta programas ni mientras guarda la selección (a comprobar) | `import/import_dialog.dart:26-28` | S | Q3 |
| [UI-148](auditoria-0.4-hallazgos.md#ui-148) | B | Cada cambio del vault relee toda la biblioteca en el hilo de la interfaz y reconstruye a todos sus consumidores (a comprobar) | `home.dart:147-156` | M | Q5 |
| [UI-149](auditoria-0.4-hallazgos.md#ui-149) | B | El formulario del editor resuelve la herencia por FFI unas veinte veces en cada reconstrucción (a comprobar) | `hosts/editor/settings_fields.dart:150-153` | S | Q5 |
| [UI-150](auditoria-0.4-hallazgos.md#ui-150) | B | La sección Registros de Ajustes lanza una excepción en `build` al bloquearse el vault (a comprobar) | `settings/settings_page.dart:716-721` | S | Q2 |
| [UI-151](auditoria-0.4-hallazgos.md#ui-151) | B | Si los ajustes no se pueden guardar, la app no lo dice | `core/settings.dart:561` | S | Q6 |
| [UI-152](auditoria-0.4-hallazgos.md#ui-152) | B | El menú contextual de una pestaña actúa sobre el índice de antes de abrirse, y cerrar un panel ya desaparecido cierra la pestaña entera | `tabs/tab_strip.dart:318-371` | S | Q6 |
| [UI-153](auditoria-0.4-hallazgos.md#ui-153) | B | El comando pendiente de «ejecutar en varios hosts» no caduca ni se ve en el panel | `snippets/run_on_hosts.dart:50-53` | S | Q6 |
| [UI-154](auditoria-0.4-hallazgos.md#ui-154) | B | Borrar un snippet que algún host usa al conectar no avisa, y «Deshacer» no recupera el vínculo | `snippets/snippet_editor.dart:123-156` | M | Q6 |
| [UI-155](auditoria-0.4-hallazgos.md#ui-155) | B | Los paneles no tienen un mínimo en píxeles: divisiones anidadas pueden dar anchos nulos o negativos (a comprobar) | `tabs/panes.dart:250-253` | S | Q6 |
| [UI-156](auditoria-0.4-hallazgos.md#ui-156) | B | La x de una pestaña en segundo plano primero la trae al frente, tarda unos 300 ms y con doble clic abre «Renombrar» (a comprobar) | `tabs/tab_strip.dart:757-766` | S | Q6 |
| [UI-157](auditoria-0.4-hallazgos.md#ui-157) | B | La cabecera de un panel y el aviso de difusión enseñan nombres desfasados o sin numerar | `tabs/pane_header.dart:63` | S | Q6 |
| [UI-158](auditoria-0.4-hallazgos.md#ui-158) | B | El menú de macOS no actualiza «Maximizar panel / Restaurar paneles», y el maximizado sobrevive con un solo panel | `tabs/tabs.dart:764-768` | S | Q6 |
| [UI-159](auditoria-0.4-hallazgos.md#ui-159) | B | Importar: hosts de grupos con padres en ciclo no se ven en la vista previa pero van marcados y se importan | `openward-app/src/programs.rs:468-472` | S | Q3 |
| [UI-160](auditoria-0.4-hallazgos.md#ui-160) | B | Espacios de trabajo: se admiten nombres repetidos, que no se distinguen y comparten clave de widget | `workspaces/workspaces_page.dart:20-37` | S | Q6 |
| [UI-161](auditoria-0.4-hallazgos.md#ui-161) | B | Túneles: un puerto privilegiado se anuncia como «ocupado» y la comprobación se hace en `build()` | `tunnels/tunnel_editor.dart:191-198` | S | Q4 |
| [UI-162](auditoria-0.4-hallazgos.md#ui-162) | B | SFTP: el menú anuncia ⌥⌘C para «Copiar la ruta» y ese atajo no existe | `sftp/sftp_view.dart:581` | S | Q3 |
| [UI-163](auditoria-0.4-hallazgos.md#ui-163) | B | Un snippet que no llega a algún panel no lo dice | `snippets/snippets.dart:185-191` | S | Q6 |
| [UI-164](auditoria-0.4-hallazgos.md#ui-164) | B | Al salir no hay cierre ordenado en Dart: el historial pendiente no se escribe y el código de `leavingApp` no corre en una salida real (a comprobar) | `home.dart:105-112` | S | Q4 |
| [UI-165](auditoria-0.4-hallazgos.md#ui-165) | B | Con el vault bloqueado, toda la interfaz sigue montada y trabajando tras el Offstage (a comprobar) | `security/boundary.dart:171-178` | S | Q5 |
| [UI-166](auditoria-0.4-hallazgos.md#ui-166) | B | `OpenWardApp` observa los ajustes enteros: cualquier cambio reconstruye `MaterialApp` | `app.dart:37-40` | S | Q5 |

### DS · Diseño, UX, accesibilidad e idiomas

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [DS-101](auditoria-0.4-hallazgos.md#ds-101) | M | Restaurar una copia solo funciona en un vault recién creado y la app lo dice al final, sin camino para lograrlo | `security/backups.dart:86` | M | Q2 |
| [DS-102](auditoria-0.4-hallazgos.md#ds-102) | M | Exportar una copia o el PDF del kit sobre un archivo existente falla siempre, tras aceptar «Reemplazar» | `security/backups.dart:24` | S | Q2 |
| [DS-103](auditoria-0.4-hallazgos.md#ds-103) | M | Eliminar un host o un grupo no dice lo que arrastra (túneles, ajustes heredados) y no se puede deshacer | `hosts/host_actions.dart:142-164` | M | Q6 |
| [DS-104](auditoria-0.4-hallazgos.md#ds-104) | M | Espacios de trabajo: «Cambiar por las pestañas abiertas» sobrescribe al primer clic, sin confirmar ni deshacer | `workspaces/workspaces_page.dart:196-212` | S | Q6 |
| [DS-105](auditoria-0.4-hallazgos.md#ds-105) | M | Intro sobre la estrella o «Editar» de una fila conecta al host en vez de pulsar el botón (a comprobar) | `hosts/hosts_page.dart:1047-1057` | S | Q6 |
| [DS-106](auditoria-0.4-hallazgos.md#ds-106) | M | Página de Hosts: los atajos del pie (↩, E, F) no actúan sobre la fila seleccionada con el ratón y desde el buscador no se llega a la lista con el teclado (a comprobar) | `hosts/hosts_page.dart:1009-1026` | M | Q6 |
| [DS-107](auditoria-0.4-hallazgos.md#ds-107) | M | Paleta: el tipo de resultado manda sobre la puntuación y una coincidencia floja queda por delante de una exacta | `palette/command_palette.dart:645-654` | S | Q6 |
| [DS-108](auditoria-0.4-hallazgos.md#ds-108) | M | Alta, cambio de contraseña y copias dan un único mensaje genérico y el medidor de robustez no dice el mínimo que exige el núcleo | `security/settings.dart:323` | M | Q2 |
| [DS-109](auditoria-0.4-hallazgos.md#ds-109) | M | «Ejecutar en hosts»: diálogo de tamaño fijo que deja sin sitio la lista y la revisión | `snippets/run_on_hosts.dart:170-174` | M | Q6 |
| [DS-110](auditoria-0.4-hallazgos.md#ds-110) | M | El host de salto y el grupo se eligen en desplegables con toda la biblioteca, sin búsqueda (a comprobar) | `hosts/editor/rows.dart:510-523` | M | Q6 |
| [DS-111](auditoria-0.4-hallazgos.md#ds-111) | M | Pantalla de bloqueo: tras una contraseña errónea el error no se anuncia y el campo se queda sin foco (a comprobar) | `security/unlock.dart:244` | S | Q2 |
| [DS-112](auditoria-0.4-hallazgos.md#ds-112) | M | Los menús contextuales solo se abren con el botón secundario: varias acciones no tienen camino de teclado | `tabs/tab_strip.dart:757-767` | M | Q6 |
| [DS-113](auditoria-0.4-hallazgos.md#ds-113) | M | El contorno de campos, casillas y botones (token control) no llega a 3:1 en 16 de 18 temas, y la prueba lo acepta con 1.3:1 | `ui/themes.dart:1047` | M | Q6 |
| [DS-114](auditoria-0.4-hallazgos.md#ds-114) | M | Los avisos de error con «Detalles» desaparecen a los 4 segundos y no se pueden recuperar | `core/errors.dart:136` | S | Q6 |
| [DS-115](auditoria-0.4-hallazgos.md#ds-115) | M | El estado de la sesión no está en el nombre accesible de pestañas y filas, y el punto de estado no tiene texto | `ui/widgets.dart:19-44` | S | Q6 |
| [DS-116](auditoria-0.4-hallazgos.md#ds-116) | M | Conflictos de SFTP: con la opción sugerida «Saltar», el botón principal «Seguir» y «No copiar este» hacen lo mismo | `sftp/dialogs.dart:41-49` | S | Q3 |
| [DS-117](auditoria-0.4-hallazgos.md#ds-117) | M | La tarjeta de «conexión perdida» tapa el centro del terminal y no se puede apartar para leer o copiar la salida (a comprobar) | `tabs/connection_motion.dart:584-597` | M | Q4 |
| [DS-118](auditoria-0.4-hallazgos.md#ds-118) | M | Texto onPrimary sobre el acento por debajo de 4.5:1 en Papel, Nativo oscuro y Berenjena | `welcome/first_run.dart:456` | S | Q6 |
| [DS-119](auditoria-0.4-hallazgos.md#ds-119) | M | El tema no define el estado deshabilitado: casillas e interruptores apagados se pintan como activos y los botones quedan a 1.8-3.4:1 (a comprobar) | `ui/themes.dart:1173` | S | Q6 |
| [DS-120](auditoria-0.4-hallazgos.md#ds-120) | M | «Guardar y conectar» es un texto suelto en la esquina opuesta al botón principal del editor | `hosts/editor/frame.dart:239-258` | S | Q6 |
| [DS-121](auditoria-0.4-hallazgos.md#ds-121) | M | Apariencia: tres controles para elegir tema y no se ve qué ranura cambia al pulsar una tarjeta (a comprobar) | `settings/appearance_page.dart:263-296` | M | Q6 |
| [DS-122](auditoria-0.4-hallazgos.md#ds-122) | M | Los temas de esquinas rectas (Fósforo, Búnker, Monitor) salen con chips en píldora y fichas redondeadas | `hosts/hosts_page.dart:682` | S | Q6 |
| [DS-123](auditoria-0.4-hallazgos.md#ds-123) | M | design_tokens_test deja fuera lo más numeroso: 571 separaciones con SizedBox, 309 tamaños de icono, 86 pesos de letra y todo lib/ui | `app/test/design_tokens_test.dart:12` | M | Q6 |
| [DS-124](auditoria-0.4-hallazgos.md#ds-124) | M | Añadir o cambiar un tema cuesta 30 colores a mano y cinco sitios sin red: registro duplicado y combinaciones de capas sin probar | `ui/themes.dart:802` | M | Q6 |
| [DS-125](auditoria-0.4-hallazgos.md#ds-125) | M | Edición remota: si la subida falla, el aviso no dice por qué ni ofrece «Detalles» | `sftp/remote_edit.dart:173-174` | S | Q3 |
| [DS-126](auditoria-0.4-hallazgos.md#ds-126) | M | En el teléfono los controles conservan las medidas de escritorio (28–36 px) y nada lo mide (a comprobar) | `ui/themes.dart:985` | M | Q2 |
| [DS-127](auditoria-0.4-hallazgos.md#ds-127) | M | Announcer solo sigue terminales y túneles: SFTP, las transferencias y el bloqueo del vault cambian de estado en silencio (a comprobar) | `ui/announcer.dart:63-75` | S | Q6 |
| [DS-128](auditoria-0.4-hallazgos.md#ds-128) | B | Una credencial guardada se borra con un clic, sin confirmar ni deshacer | `security/credentials.dart:79` | S | Q2 |
| [DS-129](auditoria-0.4-hallazgos.md#ds-129) | B | Un clic conecta en Inicio; en Hosts y en la barra un clic selecciona y hace falta doble clic | `home/start_page.dart:477-478` | S | Q6 |
| [DS-130](auditoria-0.4-hallazgos.md#ds-130) | B | Soltar un host en otro grupo cambia lo que hereda y el aviso no ofrece «Deshacer» | `hosts/host_actions.dart:96-128` | S | Q6 |
| [DS-131](auditoria-0.4-hallazgos.md#ds-131) | B | Textos que dejaron de ser ciertos con el vault cifrado de la 0.4 | `keys/keys_page.dart:111` | S | Q2 |
| [DS-132](auditoria-0.4-hallazgos.md#ds-132) | B | La pantalla de alta del vault no presenta sus tres opciones como alternativas del mismo nivel | `security/onboarding.dart:95` | S | Q2 |
| [DS-133](auditoria-0.4-hallazgos.md#ds-133) | B | Ajustes › Seguridad no usa las primitivas del resto de Ajustes | `security/settings.dart:76` | M | Q2 |
| [DS-134](auditoria-0.4-hallazgos.md#ds-134) | B | El aviso de clave ausente enseña la referencia interna y da un consejo imposible para claves del vault o de Secure Enclave | `identities/identities_page.dart:254` | S | Q2 |
| [DS-135](auditoria-0.4-hallazgos.md#ds-135) | B | «Novedades» acumula 36 entradas y marca como nueva solo la primera, a mano | `welcome/whats_new.dart:50` | S | Q6 |
| [DS-136](auditoria-0.4-hallazgos.md#ds-136) | B | En la revisión de un snippet con broadcast, dos paneles del mismo host no se distinguen | `snippets/snippets.dart:80-85` | S | Q6 |
| [DS-137](auditoria-0.4-hallazgos.md#ds-137) | B | En la tarjeta de reconexión, la nota del nodo se corta en español («sin respue…») | `tabs/connection_motion.dart:98-99` | S | Q4 |
| [DS-138](auditoria-0.4-hallazgos.md#ds-138) | B | Editor de hosts: el origen de un valor heredado se corta («Sin valor: lo decide la con…») y no se puede leer entero | `hosts/editor/rows.dart:197-208` | S | Q6 |
| [DS-139](auditoria-0.4-hallazgos.md#ds-139) | B | Barra lateral: el resumen de «Hosts» sale cortado en Linux y Windows porque el atajo tiene preferencia | `hosts/sidebar.dart:1090-1101` | S | Q6 |
| [DS-140](auditoria-0.4-hallazgos.md#ds-140) | B | La barra de búsqueda mide 380 px fijos y se corta en paneles estrechos | `tabs/find_bar.dart:83` | S | Q6 |
| [DS-141](auditoria-0.4-hallazgos.md#ds-141) | B | Inicio: tarjetas de favoritos de distinta altura y pie de atajos fijo que en ventana pequeña deja «Recientes» sin sitio | `home/start_page.dart:864` | S | Q6 |
| [DS-142](auditoria-0.4-hallazgos.md#ds-142) | B | Las marcas de entorno propias no se pueden reutilizar: hay que reescribirlas en cada host o grupo | `hosts/editor/environment_fields.dart:27-37` | S | Q6 |
| [DS-143](auditoria-0.4-hallazgos.md#ds-143) | B | Al arrastrar un divisor se iluminan todos los divisores de la pestaña | `tabs/session_view.dart:243` | S | Q6 |
| [DS-144](auditoria-0.4-hallazgos.md#ds-144) | B | La pista del socket del agente en Identidades es la ruta de macOS en todos los sistemas | `identities/identity_editor.dart:362` | S | Q6 |
| [DS-145](auditoria-0.4-hallazgos.md#ds-145) | B | Mezcla de inglés y jerga en textos visibles: «vault», «Broadcast», «banner», «host chaining», «poscuántico» | `l10n/app_es.arb:4065` | M | Q6 |
| [DS-146](auditoria-0.4-hallazgos.md#ds-146) | B | La misma acción se llama «Nuevo host», «Guardar un host nuevo» y «host nuevo» según la pantalla | `palette/command_palette.dart:305` | S | Q6 |
| [DS-147](auditoria-0.4-hallazgos.md#ds-147) | B | Recién importados, la lista de Hosts son tres columnas de «—» y las tarjetas muestran «sin marca» y una raya sin etiqueta | `hosts/hosts_page.dart:1189-1192` | S | Q6 |
| [DS-148](auditoria-0.4-hallazgos.md#ds-148) | B | Información de la conexión: falta el usuario, «Tiempo» no dice de qué y el título repite el destino | `tabs/connection_panels.dart:619-623` | S | Q4 |
| [DS-149](auditoria-0.4-hallazgos.md#ds-149) | B | Clave de host cambiada: el mismo aviso aparece a la vez en tres sitios y el de la barra de estado se corta | `tabs/connection_panels.dart:383` | S | Q4 |
| [DS-150](auditoria-0.4-hallazgos.md#ds-150) | B | El aviso «no responde» tapa la primera línea del terminal y repite lo que ya dice la barra de estado | `tabs/connection_motion.dart:371-410` | S | Q4 |
| [DS-151](auditoria-0.4-hallazgos.md#ds-151) | B | SFTP: la ruta del panel se corta por el principio sin ninguna señal («mp / openward-ui-… / work») | `sftp/sftp_view.dart:786-808` | S | Q3 |
| [DS-152](auditoria-0.4-hallazgos.md#ds-152) | B | Hosts conocidos: el tercer segmento del filtro lleva la ruta entera del archivo y se parte en dos líneas | `known_hosts/known_hosts_page.dart:195-209` | S | Q6 |
| [DS-153](auditoria-0.4-hallazgos.md#ds-153) | B | Registros: «Guardado» parece la acción principal del visor, y la cabecera de la lista queda descuadrada (a comprobar) | `logs/log_viewer.dart:539-545` | S | Q4 |
| [DS-154](auditoria-0.4-hallazgos.md#ds-154) | B | Los diálogos no comparten cabecera: unos con icono y título centrados, otros con título a la izquierda | `tabs/connection_panels.dart:652` | S | Q6 |
| [DS-155](auditoria-0.4-hallazgos.md#ds-155) | B | Pares de color que theme_test no cubre y que fallan en varios temas: danger y warn sobre fila elegida, sutil sobre accentSoft, acento sobre selected (a comprobar) | `app/test/theme_test.dart:28` | S | Q6 |
| [DS-156](auditoria-0.4-hallazgos.md#ds-156) | B | En Búnker la tecla ↩ de las ayudas sale como un emoji azul: los temas con letra propia no tienen letra de respaldo (a comprobar) | `ui/widgets.dart:208` | S | Q6 |
| [DS-157](auditoria-0.4-hallazgos.md#ds-157) | B | El botón compacto existe en lib/ui pero se rehace a mano en al menos ocho sitios, con tres alturas y dos tamaños de letra | `ui/page.dart:356` | S | Q6 |
| [DS-158](auditoria-0.4-hallazgos.md#ds-158) | B | Diálogos de una línea, buscadores y estados vacíos duplicados fuera de lib/ui, cada uno con su ancho y su borde | `ui/confirm.dart:90` | M | Q6 |
| [DS-159](auditoria-0.4-hallazgos.md#ds-159) | B | No hay componente de «ocupado»: 23 indicadores de progreso montados a mano y ningún botón con estado de carga | `keys/key_dialogs.dart:451` | S | Q6 |
| [DS-160](auditoria-0.4-hallazgos.md#ds-160) | B | Huecos y contradicciones en los propios tokens: tamaños de texto sin nombre, dos esperas de tooltip y colores sueltos que duplican a los del tema | `ui/tokens.dart:314` | S | Q6 |
| [DS-161](auditoria-0.4-hallazgos.md#ds-161) | B | El PDF del kit de recuperación trae el español sin tildes ni eñes | `openward-app/src/security/recovery_document.rs:36` | S | Q2 |
| [DS-162](auditoria-0.4-hallazgos.md#ds-162) | B | El ajuste de «aumentar contraste» del sistema no activa los temas de alto contraste que la app ya tiene (a comprobar) | `app.dart:41-48` | S | Q6 |
| [DS-163](auditoria-0.4-hallazgos.md#ds-163) | B | Los divisores de paneles y el borde de la barra lateral solo se mueven arrastrando | `tabs/session_view.dart:254-264` | S | Q6 |
| [DS-164](auditoria-0.4-hallazgos.md#ds-164) | B | macOS: el aviso de permiso de red local solo existe en inglés (a comprobar) | `app/macos/Runner/Info.plist:25-26` | S | Q6 |
| [DS-165](auditoria-0.4-hallazgos.md#ds-165) | B | Fechas y horas con patrón fijo y sin región: el inglés sale con orden español y siempre en 24 h | `sftp/format.dart:37-41` | S | Q6 |
| [DS-166](auditoria-0.4-hallazgos.md#ds-166) | B | Algunas frases se montan pegando trozos traducidos y pasando a minúsculas a mano | `terminal/paste.dart:39` | S | Q6 |

### MV · Móvil: Android e iOS

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [MV-101](auditoria-0.4-hallazgos.md#mv-101) | A | SessionKeeper solo existe en la estructura de teléfono: tabletas y teléfono en horizontal se quedan sin servicio en primer plano, y el aviso puede quedarse colgado | `home.dart:605` | S | Q1 |
| [MV-102](auditoria-0.4-hallazgos.md#mv-102) | A | iOS: el Retorno del teclado en pantalla puede enviar dos Intros (pendiente de probar en simulador) (a comprobar) | `terminal/terminal_pane.dart:703-708` | S | Q1 |
| [MV-103](auditoria-0.4-hallazgos.md#mv-103) | M | iOS: si el dispositivo se bloquea con la app ya suspendida, el vault puede seguir abierto al volver (a comprobar) | `app/ios/Runner/AppDelegate.swift:25-28` | S | Q2 |
| [MV-104](auditoria-0.4-hallazgos.md#mv-104) | M | En táctil, un toque abre el enlace sin enseñar antes adónde lleva | `terminal/terminal_pane.dart:1011-1016` | S | Q2 |
| [MV-105](auditoria-0.4-hallazgos.md#mv-105) | M | Android en release: R8 puede renombrar VaultKeystore y quitar sus métodos, a los que solo se llama por JNI, y no hay reglas keep (a comprobar) | `app/android/app/build.gradle.kts:37-43` | S | Q2 |
| [MV-106](auditoria-0.4-hallazgos.md#mv-106) | M | El servicio en primer plano cuenta pestañas de terminal, no trabajo vivo: ignora SFTP y túneles y sigue contando sesiones ya terminadas (a comprobar) | `window/mobile_shell.dart:277-281` | M | Q2 |
| [MV-107](auditoria-0.4-hallazgos.md#mv-107) | M | Android 9 a 11: Atrás en la pantalla principal cierra la actividad y las sesiones sin aviso (a comprobar) | `app/android/app/src/main/kotlin/dev/openward/openward/MainActivity.kt:111-115` | S | Q2 |
| [MV-108](auditoria-0.4-hallazgos.md#mv-108) | M | Un teléfono en horizontal pasa a la ventana de escritorio: sin barra de teclas, en unos 360 dp de alto | `core/platform.dart:80-81` | S | Q2 |
| [MV-109](auditoria-0.4-hallazgos.md#mv-109) | M | El Ctrl fijo de la barra de teclas se pierde con cualquier tecla que no sea una letra | `terminal/terminal_pane.dart:896-916` | S | Q2 |
| [MV-110](auditoria-0.4-hallazgos.md#mv-110) | M | Barra de teclas: la repetición de las flechas puede quedarse pegada y tarda unos 850 ms en arrancar (a comprobar) | `terminal/key_bar.dart:222-229` | S | Q2 |
| [MV-111](auditoria-0.4-hallazgos.md#mv-111) | M | Android: «Guardar en…» copia el archivo en el hilo principal y puede dar ANR con archivos grandes | `app/android/app/src/main/kotlin/dev/openward/openward/MainActivity.kt:29-42` | S | Q2 |
| [MV-112](auditoria-0.4-hallazgos.md#mv-112) | M | La carpeta local del SFTP en el teléfono no se ve donde el plan dice: no sale en Archivos de iOS ni es accesible en Android 11+ (a comprobar) | `app/ios/Runner/Info.plist:29-32` | S | Q2 |
| [MV-113](auditoria-0.4-hallazgos.md#mv-113) | M | La tira de transferencias no cabe en un teléfono (a comprobar) | `sftp/queue_view.dart:150-221` | S | Q2 |
| [MV-114](auditoria-0.4-hallazgos.md#mv-114) | B | «Importar archivos del teléfono…» pisa sin preguntar un archivo con el mismo nombre | `sftp/sftp_view.dart:369-378` | S | Q2 |
| [MV-115](auditoria-0.4-hallazgos.md#mv-115) | B | En el teléfono, la copia y el PDF del kit se dan por guardados aunque se cancele la hoja del sistema (a comprobar) | `security/backups.dart:45` | S | Q2 |
| [MV-116](auditoria-0.4-hallazgos.md#mv-116) | B | En el teléfono, el selector de panel ofrece «Terminal local», que el plan móvil declara inexistente (a comprobar) | `tabs/pane_header.dart:329-335` | S | Q2 |
| [MV-117](auditoria-0.4-hallazgos.md#mv-117) | B | En el teléfono, cerrar una pestaña desde «Inicio» trae al frente la primera pestaña | `tabs/tabs.dart:594-599` | S | Q2 |
| [MV-118](auditoria-0.4-hallazgos.md#mv-118) | B | Barra de teclas: objetivos táctiles de 36 px y teclado del sistema siempre oscuro | `terminal/key_bar.dart:95-96` | S | Q2 |
| [MV-119](auditoria-0.4-hallazgos.md#mv-119) | B | Android: la notificación del servicio usa el icono adaptativo como icono pequeño y el manifiesto pide WAKE_LOCK sin usarlo | `app/android/app/src/main/kotlin/dev/openward/openward/SessionService.kt:74` | S | Q2 |

### PR · Pruebas

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [PR-101](auditoria-0.4-hallazgos.md#pr-101) | M | Tabby: la prueba de anidamiento profundo en bloque no anida y ese caso queda sin límite antes de cargar el YAML (a comprobar) | `openward-import/tests/hostile.rs:100-114` | S | Q3 |
| [PR-102](auditoria-0.4-hallazgos.md#pr-102) | M | Los vaults de prueba de versiones publicadas se quedan en la 0.3.1 | `openward-vault/tests/released_vaults.rs:142` | M | Q2 |
| [PR-103](auditoria-0.4-hallazgos.md#pr-103) | M | El envoltorio de las pruebas de integración en Linux puede dar por bueno un run con pruebas que no corrieron (a comprobar) | `.github/workflows/ci.yml:452-469` | M | Q0 |
| [PR-104](auditoria-0.4-hallazgos.md#pr-104) | M | Los fallos de esta área caen en lógica sin pruebas: visor y página en Dart, y almacén cifrado en Rust | `openward-app/src/logs/tests.rs:1` | M | Q7 |
| [PR-105](auditoria-0.4-hallazgos.md#pr-105) | M | a11y_test no audita el bloqueo, el alta del vault, SFTP ni las tarjetas de conexión, y no prueba teclado ni móvil | `app/integration_test/a11y_test.dart:84` | M | Q6 |
| [PR-106](auditoria-0.4-hallazgos.md#pr-106) | M | En Windows no se ejecuta ninguna prueba de SSH, SFTP ni túneles, ni en el núcleo ni en la app | `.github/workflows/ci.yml:124` | M | Q7 |
| [PR-107](auditoria-0.4-hallazgos.md#pr-107) | M | Sin fixture congelada para los datos locales protegidos (OWLD1, OWLF1 y la clave derivada) | `openward-crypto/tests/local.rs:1-30` | S | Q2 |
| [PR-108](auditoria-0.4-hallazgos.md#pr-108) | M | Sin pruebas del núcleo para restaurar tras reiniciar, reconectar con el vault bloqueado ni los casos de túnel que fallan | `openward-app/src/lib.rs:216-231` | M | Q4 |
| [PR-109](auditoria-0.4-hallazgos.md#pr-109) | M | La matriz de pruebas de SFTP no cubre los casos donde hoy falla: metadatos no aplicables, enlaces rotos, corte en sitio, setgid, vault bloqueado | `openward-sftp/tests/servers.rs:454` | M | Q3 |
| [PR-110](auditoria-0.4-hallazgos.md#pr-110) | M | Unas 14.000 líneas de interfaz solo las cubre ui_test.dart, que entero solo corre en Linux con Xvfb y un reintento | `.github/workflows/ci.yml:470-472` | L | Q7 |
| [PR-111](auditoria-0.4-hallazgos.md#pr-111) | M | Faltan pruebas de SFTP, túneles y snippets justo donde están los fallos de la zona | `app/test/sftp_test.dart` | M | Q3 |
| [PR-112](auditoria-0.4-hallazgos.md#pr-112) | M | El camino de entrada del terminal (teclas, IME, modificadores fijos, toques) no tiene pruebas | `terminal/terminal_pane.dart:449-536` | M | Q4 |
| [PR-113](auditoria-0.4-hallazgos.md#pr-113) | M | Las operaciones de pestañas y paneles con más estado no tienen pruebas propias | `app/test/tabs_test.dart:29-109` | M | Q6 |
| [PR-114](auditoria-0.4-hallazgos.md#pr-114) | M | Las rutas de fallo de los diálogos de seguridad y claves no tienen pruebas, y el doble del núcleo no se comporta como el núcleo | `app/test/vault_recovery_test.dart:43` | M | Q2 |
| [PR-115](auditoria-0.4-hallazgos.md#pr-115) | M | Sin pruebas de propiedades en tres parsers de entrada ajena: Telnet, la copia .owvault y el lector de claves | `openward-telnet/src/lib.rs:122` | M | Q7 |
| [PR-116](auditoria-0.4-hallazgos.md#pr-116) | M | La conformidad del terminal (vttest, anchos Unicode, programas reales) no corre en la CI ni en make ci (a comprobar) | `Makefile:60-67` | S | Q7 |
| [PR-117](auditoria-0.4-hallazgos.md#pr-117) | M | mobile_test.dart no se ejecuta en Actions: la disposición de teléfono solo se prueba si alguien lanza make ci en un Mac (a comprobar) | `tool/ci.sh:173` | S | Q0 |
| [PR-118](auditoria-0.4-hallazgos.md#pr-118) | B | El terminal local de Windows no tiene ninguna prueba automática | `openward-pty/src/lib.rs:326` | S | Q7 |
| [PR-119](auditoria-0.4-hallazgos.md#pr-119) | B | Sin pruebas unitarias ni de widget para la página de Hosts, el Intro de la barra, las sugerencias del inicio y el estado de un host | `app/test/jump_address_test.dart:6-31` | M | Q6 |
| [PR-120](auditoria-0.4-hallazgos.md#pr-120) | B | Algunas pruebas dependen de un margen de tiempo fijo y pueden fallar en runners cargados (a comprobar) | `openward-app/src/logs/tests.rs:342` | S | Q0 |

### DC · Documentación y specs

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [DC-101](auditoria-0.4-hallazgos.md#dc-101) | M | SECURITY.md describe la 0.3: dice que el vault va sin cifrar y que no guarda claves ni contraseñas | `SECURITY.md:23` | S | Q0 |
| [DC-102](auditoria-0.4-hallazgos.md#dc-102) | M | Las specs no bastan para reimplementar ni auditar: falta la del sobre v1 y varias constantes solo están en el código | `spec/README.md:3` | M | Q7 |
| [DC-103](auditoria-0.4-hallazgos.md#dc-103) | B | Documentación de spec/, del crate de criptografía y del modelo de amenazas desfasada o contradictoria | `spec/README.md:3-13` | S | Q7 |
| [DC-104](auditoria-0.4-hallazgos.md#dc-104) | B | ARCHITECTURE.md se declara «documento vivo» pero su tabla de crates y varias secciones contradicen al código | `docs/ARCHITECTURE.md:120-126` | S | Q7 |
| [DC-105](auditoria-0.4-hallazgos.md#dc-105) | B | La especificación del almacén no describe el formato 4 y quedan dos textos obsoletos en el crate del vault | `spec/vault-sqlite-v2.md:101` | S | Q7 |
| [DC-106](auditoria-0.4-hallazgos.md#dc-106) | B | El aviso de importación de Termius y las cabeceras de tres importadores contradicen al código | `l10n/app_es.arb:4102` | S | Q3 |
| [DC-107](auditoria-0.4-hallazgos.md#dc-107) | B | La única descarga de Linux y Windows que da el README es un artefacto de CI que caduca el 27 de diciembre (a comprobar) | `README.md:10` | S | Q0 |
| [DC-108](auditoria-0.4-hallazgos.md#dc-108) | B | Planes históricos cuya cabecera «Estado» sigue hablando en presente de trabajo ya cerrado | `docs/plan/auditoria-0.3.md:3` | S | Q7 |
| [DC-109](auditoria-0.4-hallazgos.md#dc-109) | B | El índice docs/README.md omite documentos existentes y anuncia un PROTOCOL.md que no cuadra con spec/ | `docs/README.md:33` | S | Q7 |

### AR · Arquitectura y mantenibilidad

| ID | Grav. | Qué pasa | Dónde | Esf. | Hito |
|---|---|---|---|---|---|
| [AR-101](auditoria-0.4-hallazgos.md#ar-101) | M | La interfaz se entera de los cambios del vault con 66 `refresh()` a mano y una lista de proveedores escrita en home.dart (a comprobar) | `home.dart:114` | M | Q7 |
| [AR-102](auditoria-0.4-hallazgos.md#ar-102) | M | 48 archivos de interfaz llaman al núcleo directamente y 21 carpetas importan los tipos generados del puente (a comprobar) | `core/providers.dart:11` | L | Q7 |
| [AR-103](auditoria-0.4-hallazgos.md#ar-103) | M | El alta y la edición de todo el vault (hosts, grupos, identidades, snippets, túneles, workspaces) viven en la capa FFI, no en openward-app | `openward-ffi/src/api/app.rs:65` | L | Q7 |
| [AR-104](auditoria-0.4-hallazgos.md#ar-104) | M | El núcleo recupera el tipo de error de openward-ssh a base de downcast sobre anyhow en nueve sitios | `openward-app/src/connect.rs:411` | M | Q7 |
| [AR-105](auditoria-0.4-hallazgos.md#ar-105) | M | Los atajos se definen en cuatro tablas que se mantienen a mano y ya se han desincronizado | `home.dart:225-441` | M | Q6 |
| [AR-106](auditoria-0.4-hallazgos.md#ar-106) | M | openward-app hace de cajón: App tiene unas 60 funciones públicas y lib.rs y connect.rs mezclan orquestación, tmux, carpetas privadas, confianza de claves y autenticación | `openward-app/src/lib.rs:108` | M | Q7 |
| [AR-107](auditoria-0.4-hallazgos.md#ar-107) | M | 40 pares de carpetas de app/lib se importan mutuamente; core y ui dependen de features y hay utilidades varadas en archivos de página | `core/errors.dart:11` | M | Q7 |
| [AR-108](auditoria-0.4-hallazgos.md#ar-108) | M | Cuatro widgets de Flutter concentran estado, entrada y pintado en clases de más de mil líneas | `terminal/terminal_pane.dart:66` | L | Q7 |
| [AR-109](auditoria-0.4-hallazgos.md#ar-109) | B | Los fallos de validación al guardar ajustes o un workspace salen como «error interno» en vez de «no válido» | `openward-ffi/src/api/vault.rs:633` | S | Q6 |
| [AR-110](auditoria-0.4-hallazgos.md#ar-110) | B | La notación `usuario@host:puerto` se interpreta dos veces, en Dart y en Rust, con reglas distintas | `core/address.dart:98` | S | Q6 |
| [AR-111](auditoria-0.4-hallazgos.md#ar-111) | B | El motor alacritty descartado sigue dentro de openward-term y se compila y prueba en cada CI | `openward-term/Cargo.toml:16` | S | Q0 |
| [AR-112](auditoria-0.4-hallazgos.md#ar-112) | B | La carpeta spikes/ se declara desechable pero las pruebas del producto dependen de ella y la CI la compila en cada cambio | `spikes/README.md:3` | S | Q7 |
