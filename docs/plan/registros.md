# Registros de sesión

> **Histórico:** hecho en la 0.3.3-beta.1, el 2026-10-29. El estado vigente está en [estado.md](estado.md).

- **Estado:** maquetas aprobadas el 2026-10-28 (fila «Registros» del lienzo). Va en la 0.3.3, con los valores por defecto propuestos. L1 (el núcleo) publicado en main el 2026-10-28; L2 (la página y el visor) y L3 (en la sesión y en Ajustes), el 2026-10-29. L4 (pruebas de ventana, notas, guía y beta), el mismo día, publicado como 0.3.3-beta.1.
- **Fecha:** 2026-10-28.
- **Base:** [ARCHITECTURE §10](../ARCHITECTURE.md#10-registros-auditoría-y-grabación), que ya prevé un historial de sesiones local con reproducción en asciicast, gratis y en el cliente. Fase 1, antes de la v0.4 (el vault cifrado).
- **Duración estimada:** unas 2,5 semanas de trabajo.

## Objetivo

Hoy, lo que se vio en un terminal se pierde con la pestaña:
- no hay forma de contestar «¿qué ejecuté ayer en web-1 y qué respondió?», ni de recuperar un arreglo para repetirlo, contárselo a otra persona o escribir un informe después de una incidencia;
- si la conexión se corta, la pestaña guarda lo último que se vio, pero se pierde en cuanto se cierra;
- el historial de comandos (C2) guarda los comandos, pero no dónde ni cuándo se ejecutaron, ni qué respondieron.

Los registros de sesión resuelven eso en el propio equipo, sin cuenta:
- **cada sesión deja una entrada**: dónde, cuándo, cuánto duró y cómo acabó;
- **donde se active, también lo que salió en pantalla**, con sus tiempos y un marcador por comando, para volver a verlo, buscar en él y exportarlo en un formato abierto.

No es un control de cumplimiento: la grabación hecha en el cliente se puede evitar con un cliente modificado ([ARCHITECTURE §10](../ARCHITECTURE.md#10-registros-auditoría-y-grabación)). La grabación obligatoria, con retención en el servidor, es otra pieza, de la fase 4.

**Puerta de salida:**
- el equipo lo activa en su grupo de producción durante una semana y encuentra, con el buscador, lo que respondió un comando de días antes sin abrir los registros uno a uno;
- una contraseña leída sin eco (`stty -echo`, `sudo`) no aparece nunca en un registro, y lo que se teclea tampoco;
- con la grabación activada, el terminal no pierde más de un 5 % al volcar un archivo grande. La medida de L1 da un 7–9 % con una avalancha sintética a unos 600 MB/s (ver «Qué deja L1 hecho»), así que esta puerta está por decidir;
- un `.cast` exportado se reproduce con `asciinema play`;
- un cierre brusco de la app pierde como mucho los últimos segundos del registro, nunca el archivo;
- las pruebas de ventana, la de accesibilidad y la galería pasan sin regresiones.

## Alcance

**Núcleo (`openward-app::logs`, nuevo):**
- **Qué se graba:**
  - la salida del programa tal como llega al motor (`Terminal::output`, igual para SSH y para la terminal local), con su tiempo;
  - los cambios de tamaño (`Terminal::resize`);
  - marcadores: cada comando (los manda el seguidor de la línea de C2), las pausas, los cortes y las reconexiones;
  - nunca lo que se teclea, se pega o llega por broadcast.
- **Formato:** asciicast v2, la versión que entienden todas las herramientas de asciinema:
  - una cabecera JSON con el ancho, el alto, la hora de inicio, `TERM` y el título;
  - un evento por línea: `o` para la salida, `r` para el tamaño y `m` para los marcadores.
- **Archivos:** en `logs/` junto a los ajustes (carpeta `0700`, archivos `0600`), por sesión y con un UUIDv7 como id:
  - `<id>.json`, la entrada con sus metadatos;
  - `<id>.cast.gz`, la grabación;
  - `<id>.txt.gz`, el texto para buscar.
- **Escritura:** en un hilo propio, con un canal acotado, fuera del lock del terminal:
  - la salida se agrupa y se comprime (`flate2`, que ya está en el árbol);
  - el gzip se cierra por bloques cada pocos segundos, así que un cierre brusco pierde como mucho el último bloque;
  - si el disco falla, o si el registro llega al máximo de una sesión, se detiene, y lo dicen el panel, la fila y el visor. Lo grabado hasta ahí se puede abrir. Nunca frena el terminal;
  - si la salida llega más deprisa de lo que se escribe, falta esa parte y el panel lo dice.
- **Tras una pausa, o tras una parte que falta,** la grabación recibe el estado del terminal: pantalla alterna, modos, márgenes, colores y cursor. Lo que cambió en pantalla durante la pausa queda en blanco: no se quiso guardar ([RG-106](auditoria-0.4-hallazgos.md#rg-106)). En una shell, lo de antes de la pausa sube al historial del visor y se sigue en una pantalla limpia. Un comando que se empezó a escribir en la pausa tampoco se marca, aunque se ejecute después. La pantalla solo se dibuja otra vez cuando faltó una parte y nada de lo que hay salió en una pausa ni antes de empezar el registro.
- **Metadatos de cada sesión, aunque no se grabe:**
  - dónde fue (`host:<id>`, `address:` o `local`) y su nombre;
  - el entorno y el sistema de ese momento;
  - inicio y fin, y cómo acabó: cerrada, cortada o la app se cerró;
  - si usó tmux, el tamaño, el número de comandos, y si está guardado y con qué nota.
- **Texto para buscar:** lo saca el mismo hilo que escribe, mientras graba, con un filtro de texto: quita las secuencias de escape y aplica a la línea los retornos de carro, los retrocesos y las ediciones de línea. Cada línea va con el momento en que empezó. Lo que se ve en pantalla completa (vim, htop) queda en la reproducción, no en la búsqueda.
  - Una sesión en tmux, GNU Screen o Mosh va entera en pantalla completa: se reproduce, pero no deja texto ni marcas de comando. Tampoco hay historial de lo que se escribe, sugerencias ni resaltado. Que una búsqueda no encuentre nada no quiere decir que no se grabara.
  - Al cerrar, la entrada anota si fue así (`full_screen`), por lo que salió de verdad y no por la opción del host: quien configura tmux para no usar la pantalla alterna sí conserva el texto. Los terminales locales en GNU Screen usan la configuración de OpenWard, no la del usuario: siempre van en ella. Lo dicen la fila, la vista previa y el visor. Sacar el texto de esas sesiones queda para después ([RG-105](auditoria-0.4-hallazgos.md#rg-105)).
- **Reproducción:** un `Terminal` sin E/S alimentado desde el archivo, con avance, pausa, velocidad y salto a un momento. Los silencios de más de 2 s duran 2 s. Para volver atrás, reproduce sin pintar desde el principio; los puntos de control, solo si hacen falta.
- **Retención:**
  - al arrancar, al acabar cada sesión y al cambiar los límites, se borra por edad (30 días por defecto) y por espacio (2 GB por defecto), primero los más antiguos sin guardar;
  - los guardados no caducan;
  - un registro en curso no se toca;
  - un límite nuevo que borra algo dice cuántos registros y cuánto ocupan, y pregunta.
- **Borrar uno en curso** deja de grabarlo y borra lo que había. La sesión sigue.
- **FFI (`api/logs.rs`):**
  - listar con filtros y buscar, con los resultados según llegan;
  - abrir un reproductor, guardar con nota, borrar y exportar (`.cast`, `.txt` o solo un comando);
  - pausar y seguir una sesión, y marcar un comando.

**Ajustes:**
- **`session_log`, heredado** (por defecto ← grupos ← host):
  - sí o no, y por defecto no;
  - es un campo opcional nuevo de `Settings`, como `persistent_session`;
  - en el editor, una fila «Registro de sesión» dentro de «Avanzado».
- **De este equipo** (`settings.json`): los terminales locales (no por defecto), los días, el espacio máximo y la carpeta.

**Interfaz:**
- **Biblioteca › Registros** (⌘⇧R; Ctrl+Mayús+R en Windows y Linux), una página como la de Hosts:
  - las sesiones agrupadas por día, y filtros: con registro, guardadas, por entorno y locales;
  - el buscador «Busca en lo que se vio», con las líneas que coinciden;
  - una vista previa con lo último que se vio y los últimos comandos;
  - «Abrir el registro» y «Conectar otra vez».
- **El visor**, una pestaña de solo lectura:
  - la lista de comandos, que salta a cada uno;
  - ⌘F con el buscador del terminal;
  - una línea de tiempo con las marcas de los comandos y de las pausas, y la reproducción a 1×, 2× y 8×, saltando los silencios largos;
  - «Guardar» con una nota, «Exportar…» (`.cast`, `.txt`, copiar, o solo el comando elegido), «Conectar otra vez» y «Borrar».
- **Mientras graba:**
  - «Registro» en la cabecera del panel, con su menú: pausar, abrir el registro de la sesión, no guardar en este host y ajustes;
  - en pausa, «En pausa · m:ss», y en el registro, un hueco con su duración;
  - lo mismo en la paleta.
- **Desde otras pantallas:** la tarjeta de conexión perdida (C6) ofrece «Ver el registro», y los recientes del inicio también.
- **Ajustes › Registros**, una pestaña nueva:
  - el interruptor general y dónde está activado, con enlaces a esos hosts y grupos;
  - los terminales locales, los días, el espacio con lo que se usa, la carpeta y «Borrar todos…»;
  - una nota mientras vayan sin cifrar;
  - debajo, «Historial de comandos» y «Conexiones recientes», que se mudan desde General y Terminal.

**Fuera de alcance:**
- sincronizar los registros entre equipos: con la sincronización de la v0.5 y la v0.6, opcional, porque pesan;
- compartirlos con notas en un vault de equipo: fase 3;
- la grabación obligatoria con retención en el servidor y su visor: fase 4, `ee/recordings`;
- grabar lo que se teclea;
- el registro de transferencias del SFTP;
- el móvil.

## Decisiones tomadas

1. **Solo la salida, nunca la entrada.** Lo que se teclea incluye contraseñas en prompts sin eco; lo que sale es lo que se ve. Es la misma regla que el historial de comandos.
2. **Desactivado por defecto mientras vaya sin cifrar.** Un registro guarda todo lo que se ve, también un `cat .env` o un token impreso. Se activa por host o grupo, o en todos. Con el vault cifrado (v0.4) se revisa el valor por defecto.
3. **Cifrado en el D6 de la v0.4**, junto con el historial de comandos: la misma clave y la misma migración.
4. **asciicast v2 y archivos propios por sesión**, sin índice compartido ni SQLite. Nadie escribe a la vez en un mismo archivo, cada sesión se borra, se exporta y se cifra por separado, y un cierre brusco deja las demás enteras. (El plan proponía un `index.json`; al implementarlo se cambió por un `<id>.json` por sesión.)
5. **La entrada de cada sesión existe aunque no se grabe**: la página sirve desde el primer día como historial, y dice qué sesiones no tienen registro.
6. **Gratis y local.** Lo que tendrá un coste de servidor (sincronizar, compartir en equipo, retener por obligación) sigue el reparto de [ADR-006](../adr/ADR-006-servidor-open-core.md).
7. **Nombre:** «Registros» en español y «Session logs» en inglés.

8. **Valores por defecto** (aceptados el 2026-10-28):
   - desactivado;
   - sin los terminales locales;
   - 30 días y 2 GB;
   - «Historial de comandos» y «Conexiones recientes» se mudan a Ajustes › Registros;
   - va en una 0.3.3, antes de la v0.4.
9. **Un registro es una conexión**, con sus reconexiones automáticas. Reconectar a mano, o abrir otro programa en la pestaña, empieza otro. Una conexión que no llega a abrir la shell no deja entrada. Las direcciones escritas a mano siguen el valor del equipo («en todos los hosts»).

## Preguntas abiertas

- ¿Se activa por defecto cuando el vault vaya cifrado, o sigue siendo opcional?
- ¿Se unen más adelante `recent.json` y las entradas de los registros? Hoy guardan casi lo mismo. En este plan se dejan aparte para no tocar el inicio ni la paleta.
- ¿Basta un coste del 7–9 % con avalanchas de salida, o se rebaja? Rebajarlo pasaría, por ejemplo, por sacar el texto al cerrar en lugar de mientras se graba.

## Hitos

| # | Hito | Semanas | Estado |
|---|---|---|---|
| L1 | Núcleo: grabador asciicast, entradas, retención, texto para buscar, reproductor y FFI | 1 | Publicado |
| L2 | Página Registros y visor: comandos, buscar, línea de tiempo, guardar y exportar | 1 | Publicado |
| L3 | En la sesión y en Ajustes: cabecera del panel, pausa, tarjeta de corte, ajuste heredado, editor y Ajustes › Registros | 0,5 | Publicado |
| L4 | Pruebas de ventana, notas, guía de prueba y beta | — | Publicado (0.3.3-beta.1) |

**Qué deja L1 hecho:**
- **Núcleo (`openward-app::logs`):**
  - el almacén (`Logs`): entradas, retención, guardar con nota, borrar, buscar, exportar y el texto de un solo comando;
  - el grabador, en un hilo propio por sesión: gzip rápido, vaciado cada 2 s, como mucho 32 MiB en cola y 1 GiB de salida por sesión, con un marcador cuando deja algo fuera;
  - el filtro de texto;
  - el reproductor (`Player`);
  - `LogSink`, que sigue los eventos de la conexión: empieza al abrirse la shell, marca los cortes y las vueltas, y acaba con la sesión;
  - el `Terminal` le pasa lo que sale y los cambios de tamaño, y acepta marcar comandos y pausar.
- **Ajustes:**
  - `session_log` en `Settings`, heredado, falso por defecto;
  - `App::set_session_log_everywhere`, que cambia el valor del equipo sin tocar `read_os_release`.
- **FFI (`api/logs.rs`):**
  - las entradas;
  - `watch_logs`;
  - la búsqueda por un stream que acaba con ella;
  - guardar, borrar, exportar y el texto de un comando;
  - el reproductor (`LogPlayer`);
  - en `TerminalSession`: `log_command`, `pause_log` y `log_state`.
- **Dart:** el seguidor de la línea marca cada comando al pulsar Intro. La interfaz es de L2 y L3.
- **Medidas** (release, Mac del equipo):
  - con una avalancha sintética de 256 MB de líneas de log con color, el terminal va a unos 620 MB/s sin grabar y a unos 575 MB/s grabando (7–9 % menos);
  - el escritor guarda hasta unos 220 MB/s, y lo que pasa de ahí queda fuera con su marcador;
  - en disco ocupa en torno a un 20 % de lo que salió;
  - por etapas: gzip rápido 1,8 GB/s (el normal, 270 MB/s), JSON 870 MB/s y filtro de texto 430 MB/s.
- **Pruebas:**
  - 20 de unidad del módulo;
  - 3 de integración nuevas: con S2, la contraseña sin eco no queda, y la grabación sigue al host y al valor del equipo; sin S2, la terminal local;
  - las 37 de servidores, con S2.

**Qué deja L2 hecho:**
- **Núcleo y FFI:**
  - `Logs::preview` con las últimas líneas y los marcadores, sin reproducir la sesión;
  - `lines_around`, con el texto alrededor de una coincidencia;
  - `plain_text`, para copiarlo todo.
- **Página Registros** (`PageKind.logs`):
  - se abre con ⌘⇧R (Ctrl+Mayús+R fuera de macOS), desde la Biblioteca o desde la paleta;
  - las sesiones por día, con su tramo horario, duración, tamaño y estado (grabando, se cortó, sin registro, N comandos);
  - el espacio usado y los límites;
  - la búsqueda en lo grabado, con las tres primeras líneas de cada sesión y cuántas más hay;
  - filtros: todas, con registro, guardadas, por entorno y locales;
  - la vista previa con las últimas líneas y los últimos comandos, o las líneas alrededor de la coincidencia elegida, con «Abrir el registro» o «Abrir aquí» y «Conectar otra vez».
- **Visor** (`PageKind.log`):
  - el panel de terminal en modo de solo lectura (`TerminalPane.readOnly`): ni teclas, ni pegar, ni método de entrada; el ratón solo selecciona, la rueda solo mueve el historial y el tamaño es el de la grabación;
  - `TerminalController.playback` sobre el terminal del reproductor;
  - la columna de comandos, que salta al final de cada uno, con las pausas y los cortes;
  - ⌘F para buscar, espacio para reproducir y las flechas para pasar de un comando a otro;
  - la línea de tiempo con las marcas de los comandos y de las pausas, y velocidades 1×, 2× y 8×;
  - Guardar con nota, Exportar (`.cast`, `.txt`, copiar todo o el comando elegido con su salida), Conectar otra vez, Dejar de guardar y Borrar.
- **Cambios respecto a las maquetas:**
  - el visor es una página con un registro cada vez, no un tipo de pestaña nuevo: así no hace falta tocar el resto de sitios que conocen las pestañas, y la pestaña lleva igualmente el nombre y la hora del registro;
  - «Solo el comando elegido» es una entrada del menú Exportar («Copiar el comando elegido y su salida»), no una casilla.
- **Pruebas:**
  - una de ventana nueva en `ui_test`: una terminal local grabada se busca, se abre en la coincidencia, salta a un comando, se guarda con nota, se reproduce hasta el final y se borra;
  - la prueba del núcleo para la vista previa;
  - `flutter test`, con 241 pruebas, y la de los tokens de diseño.

**Qué deja L3 hecho:**
- **En la sesión:**
  - «Registro» en la cabecera de cada panel, y en la barra de estado cuando la pestaña tiene un solo panel: el punto verde mientras graba, «En pausa · m:ss» en pausa, gris cuando la conexión acabó (el registro sigue a un clic);
  - su menú: lo que se guarda y desde cuándo, pausar o seguir, abrir el registro de esta sesión, «No guardar registros de web-1…» (con de dónde lo hereda; lleva al editor del host, o a Ajustes si está en todos) y «Ajustes de registros…»;
  - pausar y seguir, y abrir el registro, también desde la paleta;
  - la tarjeta de conexión perdida dice que lo visto está en el registro y ofrece «Ver el registro»;
  - los recientes del inicio con registro tienen un botón para abrir el último.
- **En el editor de hosts y grupos:** la fila «Registro de sesión» en «Avanzado», heredada como el resto. Los editores se pueden abrir en un campo (`field`): con «Avanzado» abierto y el campo a la vista.
- **Ajustes › Registros:**
  - «Guardar el registro en todos los hosts» (va al núcleo al arrancar y en cada cambio, como os-release), y debajo los grupos y hosts que dicen otra cosa, cada uno un enlace a su editor;
  - los terminales locales, los días, el espacio con lo que se usa, la carpeta, la nota mientras vayan sin cifrar y «Borrar todos…» (deja los registros en curso);
  - «Historial de comandos» y «Conexiones recientes», que se mudan desde Terminal y General;
  - Ajustes se puede abrir en una sección (`openSettings`): el botón de la página Registros y el menú del chip llevan a esta.
- **Núcleo y FFI:**
  - los límites se guardan junto a los registros (`logs/config.json`, `0600`) y se leen al abrir el almacén;
  - `logs_set_in`: los grupos y hosts que activan o desactivan el registro por su cuenta.
- **Arreglos de L1 y L2 que salieron aquí:**
  - el núcleo podaba al arrancar con los límites por defecto, antes de que la app pasara los suyos: con «90 días», cada arranque habría borrado lo de más de 30;
  - en pausa se seguía grabando el marcador de cada comando, con su texto: ahora lo que se ejecuta en una pausa no queda, ni su nombre;
  - el editor dejaba heredado `session_log` al guardar;
  - el visor saltaba un milisegundo antes del final del último comando, y en una sesión abierta su respuesta quedaba fuera.
- **Cambios respecto a las maquetas:**
  - los límites no van en `settings.json` sino en `logs/config.json`, del núcleo: así se aplican desde que abre el almacén;
  - con un solo panel no hay cabecera: el chip va en la barra de estado;
  - el atajo junto a «Abrir el registro de esta sesión» no se pone: ⌘⇧R sigue abriendo la página.
- **Pruebas:**
  - del núcleo: los límites elegidos valen en el siguiente arranque, y en pausa no queda el comando;
  - con S2: un host graba porque lo dice su grupo, y un corte deja su único registro entero a los dos lados, con las marcas de la pérdida y la vuelta (38 de servidores);
  - de ventana: Ajustes › Registros con el grupo que lo activa y su enlace al editor, una terminal local que graba, pausada y seguida desde el chip, su registro abierto desde el panel mientras sigue y sin lo de la pausa, y «Borrar todos» que deja la sesión en curso;
  - la de accesibilidad recorre Ajustes › Registros.

**Qué deja L4 hecho:**
- **Accesibilidad:** la prueba recorre, en sus tres aspectos, el chip con su menú y en pausa, la página Registros y el visor, y con ellos el chip en la cabecera de los paneles. Encontró cuatro fallos, ya arreglados:
  - el chip medía 22 px de alto: ahora 28, lo menos de un control en una línea, como el de los túneles;
  - un lector de pantalla encontraba «Exportar…» del visor y no podía pulsarlo: ahora usa el botón del menú;
  - con la página estrecha (una ventana pequeña) no hay vista previa, y un registro solo se abría con doble clic, sin nada que lo dijera: ahora tocar la fila, o una línea encontrada, lo abre;
  - en una ventana pequeña, la barra del visor se salía por la derecha: por debajo de 640 px, Guardar, Exportar y Conectar otra vez pasan a iconos, con su nombre en el tooltip, como en la barra de estado.
- **Galería:** en cada tema, el terminal con su chip «Registro», la página Registros y el visor (nueve capturas por tema). Sus capturas enseñaron otro fallo de L3, ya arreglado: una sesión en curso abierta en el visor decía «OpenWard se cerró de golpe» (el final del archivo aún no está escrito), y su entrada, «0 B» y «0 comandos». Ahora el visor dice «Sigue grabando», y el núcleo da de una sesión en curso sus comandos y lo que ocupa hasta ese momento.
- **«Novedades»:** los registros de sesión, la primera y marcada como nueva (`newsVersion` 0.3.3-beta.1).
- **Notas de la versión** ([0.3](../notas/v0.3.md)): qué trae la 0.3.3-beta.1, qué cambia al actualizar y la limitación de ir sin cifrar.
- **Guía de prueba** ([v0.3](prueba-v0.3.md)): la carpeta `logs/` y el punto 23, con las pruebas de la puerta de salida: la contraseña sin eco, la pausa, el corte, buscar días después, `asciinema play`, el cierre brusco y medir un volcado grande con y sin grabación.

**Pruebas que pide cada hito:**
- **L1:**
  - el `.cast` se ajusta a la especificación y se relee igual;
  - un cierre a mitad de bloque se recupera;
  - la retención borra en orden y nunca los guardados;
  - el texto extraído de una salida con colores, tabuladores y caracteres anchos sale bien;
  - con el servidor de S2: `stty -echo` no deja la contraseña;
  - el coste de grabar, con y sin grabación.
- **L2:**
  - abrir, saltar a un comando, buscar, guardar con nota y exportar desde la interfaz;
  - la reproducción llega al mismo estado de pantalla que el terminal en vivo.
- **L3:**
  - un grupo con el registro activado graba y uno sin él no;
  - pausar deja un hueco;
  - cortar la conexión con el contenedor congelable de S2 deja el registro completo hasta el corte.

## Riesgos

| Riesgo | Mitigación |
|---|---|
| Un secreto queda en un registro | Desactivado por defecto y por host o grupo; nunca la entrada; pausa a mano; borrar uno o todos; archivos `0600`; cifrado en la v0.4; la nota de Ajustes lo explica |
| Grabar frena el terminal con mucha salida | Hilo propio con cola acotada y compresión fuera del lock; si el disco no llega, se deja fuera y se marca, sin esperar. Medido: 7–9 % con 600 MB/s de salida (puerta: menos de un 5 %; por decidir) |
| `top`, tmux o un `tail -f` llenan el disco | Compresión, tope de espacio, y un tope por sesión que detiene el registro con un aviso |
| Buscar en muchos registros tarda | Texto plano comprimido por sesión, búsqueda en segundo plano con resultados según llegan; un índice solo si al medir con 2 GB hace falta |
| Saltar a un momento de un registro largo tarda | Reproducir sin pintar; puntos de control del estado del motor si un salto pasa de medio segundo |
| La app se cierra de golpe | Bloques gzip cerrados cada pocos segundos; al arrancar, los registros sin cerrar se marcan «la app se cerró» |
| Se toma por un control de auditoría | La documentación y los Ajustes dicen que es un registro personal; el cumplimiento necesita la pieza del servidor o un bastión |
