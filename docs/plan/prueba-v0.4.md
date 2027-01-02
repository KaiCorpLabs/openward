# Guía de pruebas · 0.4.0-beta.10

Candidata build 40. Seguimiento: [D8 #37](https://github.com/hesperialabs/vaelik/issues/37).
Registrar sistema, arquitectura, versión, commit y enlace de CI del paquete.
Las pruebas automatizadas no acreditan uso humano ni autenticación física.
No adjuntar perfiles, contraseñas, kits, claves privadas o registros privados
al issue. Usar datos ficticios para capturas y errores reproducibles.

## Preparación

1. Instalar el artefacto de la CI del commit de la PR, comprobando su procedencia
   en el trabajo App de cada sistema. En macOS el snapshot incluye el commit
   en su nombre y `.commit`; Linux/Windows quedan ligados al artefacto y run.
   Para reproducir la actualización desde la beta.9 en macOS, consultar el
   [procedimiento histórico](https://github.com/hesperialabs/vaelik/blob/ca42aa3001b3e6bff5c23a4889ae7b17849e8500/docs/plan/prueba-v0.4.md#L14-L16). Comprobar
   con `brew list --cask --versions openward` que figura `0.4.0-beta.10`.
2. Crear una copia externa privada del perfil 0.3 y un perfil de prueba separado.
   `OPENWARD_DATA` permite elegir este último al arrancar la app. Usar solo una
   instancia por perfil. No compartir un perfil entre versiones.
3. Preparar un host de pruebas. Anotar recuentos y contenido de hosts, grupos,
   identidades, snippets y claves antes de migrar, sin incluir secretos en el informe.

## Lo nuevo de la beta 10

Con el perfil de prueba y servidores de prueba. Nada de esto se ha hecho todavía a mano.
Para empezar por lo que más importa: un `known_hosts` con un acento antiguo y un servidor
con la clave cambiada, muchas conexiones por un túnel SOCKS en macOS, y el agente de
OpenSSH en Windows. Las pruebas de `known_hosts` cambian ese archivo, que también usa el
`ssh` del sistema, y la de quitar una línea sobrescribe `known_hosts.old`: guardar antes
una copia de los dos, si están, y devolverla al acabar.

**Claves de host**

- En macOS o Linux, añadir a `~/.ssh/known_hosts` una línea con un byte que no es UTF-8:
  `printf '# jos\351\n' >> ~/.ssh/known_hosts`. Conectar a un servidor que ya estaba en ese
  archivo y no en OpenWard: entra sin preguntar por su clave. En **Hosts conocidos** salen
  todas sus claves (los comentarios, como esa línea, no se enseñan).
- Con esa línea puesta, cambiar en el archivo la clave de ese servidor por otra del mismo
  tipo (si tiene varias, la Ed25519, que es la que se pide primero) y volver a conectar:
  avisa de que la clave ha cambiado, y no la pregunta como nueva.
- En **Hosts conocidos**, quitar otra línea del archivo: las demás siguen igual, y queda una
  copia en `known_hosts.old`.
- Mover el archivo a otro sitio, dejar en el suyo un enlace a sí mismo
  (`ln -s known_hosts known_hosts`, dentro de `~/.ssh`) y conectar: falla y dice que no se
  ha podido leer `known_hosts`. Con una sesión abierta antes, cortar la red hasta que se
  pierda la conexión y recuperarla: su tarjeta lo dice, en **Detalles** sale qué archivo
  es, y al devolver el archivo con `mv -f` encima del enlace (con `cp` falla) la sesión
  vuelve sola.

**Muchas conexiones a la vez**

- En macOS, con la app cerrada, abrirla con
  `open --env OPENWARD_DATA=/ruta/del/perfil -a OpenWard`, que le da el mismo límite que el
  Finder. Con un túnel SOCKS, abrir más de 300 conexiones que duren, poco a poco y desde
  varios programas (uno solo, desde Terminal, puede no pasar de 256): pasan todas y la
  ficha del túnel las cuenta.
- En un terminal local nuevo de OpenWard, `ulimit -n` dice lo mismo que en la app Terminal.
- En Linux, abrir la app con un límite bajo (`ulimit -n 200`, y la app desde esa misma
  shell) y llenar un túnel desde otra: su ficha dice que no caben más, las conexiones que ya
  iban siguen y, al cerrar algunas, entran otras. El aviso se quita del todo cuando ya
  caben todas las que esperaban.

**Teclado**

- Con un terminal conectado, abrir un diálogo con un campo de texto, cortar la red hasta que
  se pierda la conexión y recuperarla sin cerrar el diálogo: lo que se escribe sigue
  entrando en él. Al cerrarlo, el teclado vuelve al terminal.

**Agente SSH en Windows**

- Con el servicio **OpenSSH Authentication Agent** en marcha y una clave cargada con
  `ssh-add`, abrir varios paneles del mismo host a la vez: todos entran con ella.
- En un host con el reenvío del agente activado, ejecutar `ssh-add -l` cien veces en la
  misma sesión: contesta siempre. Repetirlo en macOS y Linux.

## Lo nuevo de la beta 9

Con el perfil de prueba y servidores de prueba. Nada de esto se ha hecho todavía a mano.
Para empezar por lo que más importa: un registro de cientos de megas, en macOS y en
Windows, un programa que escriba sin parar y salir con un disco que no contesta. Los
programas de medida del sistema (Monitor de Actividad, Administrador de tareas, `top`) dicen la memoria y el
consumo.

**Registros grandes**

- Con **Ajustes → Registros → Guardar el registro en todos los hosts** activado (y
  **También los terminales locales**, si se prueba en uno), sacar unos cientos de megas en
  un servidor Linux o macOS y cerrar la pestaña mientras aún escribe: se cierra en el
  acto, y las demás siguen. Sirve `yes "una línea de prueba" | head -n 20000000`, que en
  PowerShell no existe.
- Abrir ese registro nada más cerrarla: dice «Abriendo el registro…» si tarda, llega
  hasta donde se cerró la pestaña, y la memoria de la app no sube con su tamaño. Si salió
  más deprisa de lo que el disco escribe, lo que falta está marcado como «Salida
  omitida».
- Arrastrar por la línea de tiempo de punta a punta, y pulsar varios comandos seguidos:
  la ventana responde, acaba en lo último que se pidió, y el botón de reproducir dice lo
  que pasa.
- Reproducir uno con muchos comandos: la lista acompaña. Moverla con la rueda: espera
  unos cuatro segundos. Entrar en ella con el teclado: se queda quieta hasta que el
  teclado sale o se salta a otro sitio.
- En el registro de cientos de megas, **Exportar… → Copiar como texto**: no copia nada,
  lo dice y ofrece exportarlo. Exportarlo como texto y como `.cast`: los dos archivos
  están enteros.
- Buscar algo en todos los registros y cambiar la búsqueda a mitad: sale lo de la última.
- Bloquear el vault con un registro abierto y con otro en marcha: al desbloquear, el
  abierto vuelve a su pestaña, en pausa y donde estaba, y el otro ha seguido y se abre
  entero después.

**Cifrar el vault por primera vez**

- En un perfil sin cifrar con grabaciones que ocupen varios cientos de megas en disco (la
  salida de `yes` se comprime casi entera; sirve
  `base64 < /dev/urandom | head -c 800000000`), cerrar las sesiones y activar el cifrado
  en **Ajustes → Seguridad → Cifrar este vault**: al terminar, todas se abren.
- Repetirlo en otra copia del perfil con un host que tarde en entrar, por ejemplo con un
  ProxyCommand que espere unos segundos: conectar y terminar el cifrado antes de que
  entre, porque mientras cifra la ventana está tapada. Si entra al principio, su panel
  dice «Registro detenido» y, en su menú, que no hay grabación de esta sesión. Si entra
  más tarde, se graba ya cifrada.
- En Windows, empezar a exportar una grabación grande a un disco lento, como un USB, y
  activar el cifrado sin esperar a que acabe. Es el límite conocido: puede quedar
  apartada, con un aviso; en **Revisar** está **Reintentar**, que la recupera cuando la
  exportación ha terminado.

**Terminal**

- Con `yes` en un panel, escribir en otro, cambiar de pestaña, seleccionar texto y
  cambiar el tamaño de la ventana: no se atasca, y Ctrl+C para `yes` a la primera.
- Las reglas de resaltado que uses de verdad: colorean lo mismo que en la beta 8, salvo
  alguna poco común; la que no se puede leer lo dice en **Ajustes → Terminal →
  Resaltado**.
- Añadir la regla `(a+)+$` y escribir una fila larga de aes acabada en `!`: la ventana no
  se para. Añadir `(a|b|ab)*(?!d)c` y escribir `ab` cuarenta veces seguidas: la ventana
  tampoco se para, y la regla se apaga y lo dice en Ajustes. Apagarla y encenderla la
  prueba otra vez.
- Con `cat > pegado.txt` en marcha, pegar un texto de varios megas con saltos de línea: la
  pregunta sale enseguida, se puede recorrer y, tras Ctrl+D, el archivo está entero. En
  el prompt de zsh, de fish o de un bash reciente no se pregunta.
- `vim`, `htop` y `tmux` con el cursor parpadeando y con varios temas: el cursor y los
  colores son los de siempre.
- Con VoiceOver, Narrador u Orca y mucha salida: al recorrer las filas se lee lo último
  que ha salido, y la app no se frena. La salida nueva no se lee sola todavía.

**Arrancar y salir**

- Abrir la app con el equipo recién encendido: la ventana sale con el fondo del tema, sin
  un destello de otro color.
- Con el perfil de prueba en un disco de red o en un USB, desconectarlo y salir: se
  cierra en cuatro segundos como mucho.
- Escribir comandos, conectar a un host y salir enseguida: al volver, el historial y las
  conexiones recientes lo tienen.

**Claves, conexiones y reposo**

- Una clave con frase de paso y muchas rondas
  (`ssh-keygen -t ed25519 -a 500 -f clave-de-prueba`; sin frase, las rondas no cuentan),
  sin guardar la frase: al conectar con ella, los demás terminales no se paran. Lo mismo
  al crear una RSA de 4096 en el vault.
- Con un terminal, un SFTP y un túnel del mismo host, cortar la red y recuperarla: los
  tres vuelven, y el SFTP y el túnel van por la conexión nueva del terminal si este
  vuelve antes. En el servidor, `who` y `ss -tnp` enseñan una sola.
- Dejar la app una hora con un registro y un túnel abiertos y sin actividad: el consumo
  de energía es menor que con la beta 8, y el bloqueo automático salta a su hora.
- Con más de 300 hosts en tarjetas: buscar, bajar hasta el final y moverse con el
  teclado.

## Lo nuevo de la beta 8

Con el perfil de prueba y servidores de prueba. Nada de esto se ha hecho todavía a mano.
Para empezar por lo que más importa: un corte de red de varios minutos con de todo
abierto, un host que pregunta al entrar con varios paneles, y un servidor antiguo con una
clave RSA. Los pasos de conexión, terminal, pantallas y barra lateral están en los puntos
33 a 36 de la [guía de la 0.3](prueba-v0.3.md); Mosh, Telnet, las llaves de seguridad y
el resaltado, en los suyos. Aquí va lo demás.

**Volver tras un corte**

- Con un terminal, un SFTP y un túnel del mismo host, cortar la red tres minutos y
  recuperarla: los tres vuelven solos, y el túnel vuelve a llevar a su sitio.
- Cerrar la tapa del portátil con sesiones abiertas y abrirla en otra red.
- Con la red caída, **Reintentar ahora**: la sesión no se cierra. Plegar la tarjeta de
  conexión perdida y copiar lo que hay debajo.
- Con `vim` abierto, cortar y volver: la shell nueva empieza limpia, y el ratón no
  escribe nada raro.
- Con **Sesión persistente**, cerrar una pestaña con la red caída y volver a conectar con
  ese host: `tmux ls` en el servidor ya no la enseña.

**Una pregunta para todos los paneles**

- Un host con contraseña o con código, sin guardar nada: dividir en tres paneles, cortar
  y volver. La pregunta sale en los tres, dice cuántos esperan y una respuesta vale para
  todos. Cancelar en uno solo cierra ese.
- Abrir después su SFTP y un túnel: entran sin preguntar. Los detalles de la conexión
  dicen que es compartida.
- Un host que entra con una clave sin frase: una conexión por panel, como antes.

**Claves**

- Un certificado en el agente (`ssh-add` de una clave con su `-cert.pub` al lado), y otro
  en un archivo con la clave solo en el agente, puesto en «Certificados» del host: se
  entra con los dos.
- Una clave cifrada de cada tipo que se tenga (PEM antiguo, PKCS#8, PuTTY): pide su frase
  y, con una mala, lo dice y vuelve a pedirla.

**Registros**

- Pausar un registro dentro de `vim`, seguir y reproducirlo: lo que salió en la pausa no
  está, y lo de después se ve en su sitio.
- Borrar uno en marcha con **Detener y borrar**: desaparece de la lista y la sesión
  sigue, sin registro.
- Llenar un disco pequeño donde esté el perfil de prueba con un registro en marcha: el
  panel dice «Registro detenido» y, en su menú, por qué; la fila pone «Incompleto»; la
  vista previa y el visor dicen el motivo, y lo anterior se abre.
- Una sesión persistente con tmux y con registro, ya cerrada: la fila dice «Sin texto», y
  exportar como texto está desactivado. Mientras está abierta, la fila dice «Grabando», y
  lo explican la vista previa y el visor.

## Lo nuevo de la beta 7

Con el perfil de prueba, y con carpetas y servidores de prueba. Nada de esto se ha
hecho todavía a mano. Para empezar por lo que más importa: cortar la red en una copia
grande, copiar a un USB y volver a importar.

**Copiar**

- Una carpeta a un USB en FAT o exFAT y de vuelta: termina. En Mac y en Linux, al
  copiar al USB, la cola dice que no se han conservado los permisos. En Windows no lo
  dice.
- Llenar un disco pequeño con una bajada: el error dice que está lleno y su ruta.
- Cortar la red en una copia grande y recuperarla con la pestaña abierta: sigue sola
  y el archivo final es idéntico. Repetirlo cerrando la pestaña (sigue al abrir el
  host en SFTP) y con el vault bloqueado (sigue al desbloquear).
- Cortar la red, **Pausar** o **Pausar todo**, y recuperarla: sigue en pausa hasta
  **Reanudar**.
- Cortar la red, cambiar la dirección o el usuario del host y reconectar la pestaña:
  la copia no sigue en el servidor nuevo, y el panel se vacía y empieza en su carpeta
  de inicio. Con la pregunta de **Eliminar** abierta desde antes, aceptar no borra nada
  y lo dice.
- Cortar la red, **Reintentar ahora**, pedir eliminar un archivo mientras conecta y
  aceptar cuando haya vuelto: se elimina.
- Copiar una carpeta grande, cambiar un archivo mientras tanto y copiarla otra vez:
  queda la versión nueva.
- Dos archivos distintos con el mismo nombre a una carpeta, a la vez y con
  **Mantener los dos**: están los dos.
- Descargar a la vez dos archivos distintos con el mismo nombre, de dos carpetas, donde
  no hay ninguno: queda el primero, y el segundo dice que ya existe.
- Tres copias grandes a un servidor y una a otro: la del otro no espera.
- Dejar que falle una copia grande, arrastrar otra vez el mismo archivo, pausarla,
  **Quitar las fallidas** y reanudar: sigue donde iba.
- Copiar 40 archivos que ya existen: se llega al último, y **A todos** está a la vista.
- Subir varias carpetas sobre otras que ya existen, una de ellas sin permiso de
  escritura: lo que iba a esa queda sin copiar, con su ruta en «Ver cuáles», y lo demás
  se copia. Subir solo archivos a esa carpeta falla; al darle permiso, **Reanudar** los
  copia.
- En Windows, descargar varios archivos, uno de ellos sobre un documento abierto en un
  programa que lo bloquee, como Word: ese queda sin copiar y los demás se copian.

**Carpetas y panel**

- Abrir una carpeta remota enorme: usarla mientras llega, pararla y recargar.
- Eliminar una de miles de archivos y cancelar a medias: el aviso dice cuántos se han
  eliminado. Cambiar los permisos de otra y pulsar **Cancelar** dos veces: se cierra
  solo el diálogo.
- Por una línea lenta, abrir carpetas durante una subida y durante una bajada grandes:
  la primera tarda 2 o 3 segundos, y las siguientes, uno.
- Todo el camino sin ratón: escribir una ruta (⌘⇧G o Ctrl+L), copiar, renombrar,
  eliminar y volver. En Windows, `D:` a secas va a esa unidad.
- ⌘⇧. y ⌘⌥C con un teclado español. En un Mac con teclado francés, ⌘⇧ y la tecla de
  `:` abren los atajos, no los archivos ocultos.
- Con VoiceOver, Narrador u Orca: elegir una fila, moverse con las flechas y abrir una
  ruta que no existe.
- «Abrir con…»: en Mac y en Linux, con un programa que existe y con otro que no. En
  Windows sale la ventana del sistema para elegirlo.
- En un teléfono: la tira de la cola de lado, y los botones de la cola con el texto al
  150 y al 200 %.

**Importar**

- PuTTY o Tabby: importar, añadir un túnel en el programa y volver a importar. Sale
  marcado y entra.
- Soltar la carpeta de Termius: pregunta. **Cancelar** no lee nada; **Continuar** lleva
  al llavero. En los tres sistemas, con el llavero abierto y cerrado, y en Linux sin
  `secret-tool`. En Windows, si falla, el aviso nombra el Administrador de credenciales.
- Un Termius de verdad: ningún host sale «incompleto» sin motivo.
- Un host de Termius cuya clave no esté en `~/.ssh`, importado sin guardarla: volver a
  importar, marcar solo la clave y comprobar que la usa. Repetirlo con una identidad
  puesta antes en su grupo: sigue entrando con ella.
- `~/.ssh/config` con `ForwardAgent yes`: lo dicen el informe, el editor y los detalles
  de la conexión, y se puede quitar.
- Volver a importar un inventario largo que ya estaba casi entero y recorrer la vista
  previa con Tab, Mayús+Tab y las flechas, también tras **Ver los N** y cerrándola con
  Esc a medias. Con un lector de pantalla, dice «No afecta a lo marcado».
- Soltar `~/.putty`, y una carpeta que solo tenga un `desktop.ini`: la segunda no es de
  ningún programa.

## Lo nuevo de la beta 6

Con el perfil de prueba, nunca con el único perfil real. Un vault cifrado aquí, o
con la contraseña cambiada aquí, ya no se abre con la beta 5, que dirá que quizá esté
dañado.

- **Vault de la beta 5.** Abrir con esta versión una copia de un perfil cifrado por
  la beta 5: se desbloquea con la contraseña, con el kit y con el desbloqueo del
  sistema, y están todos los datos, el historial y las grabaciones.
- **Contraseña con tildes.** Crear un vault con una contraseña que lleve tildes o
  eñes, exportar una copia `.owvault` y restaurarla en otro sistema, en un vault
  vacío: **Comprobar copia** acepta la contraseña de origen escrita con ese teclado.
  El vault de destino conserva la suya.
- **Copia «solo kit» y vault nuevo.** En Ajustes → Seguridad, **Empezar con un vault
  nuevo…**: **Guardar una copia…** con «Que solo se abra con el kit de
  recuperación», marcar «Tengo una copia reciente…», **Preparar el vault nuevo** y
  **Cerrar OpenWard**. Al volver a abrir, **Restaurar una copia de OpenWard…** en la
  primera pantalla pide antes la contraseña y el kit del vault nuevo, y después la
  copia, que se abre con el kit de origen. El vault anterior sigue en Ajustes hasta
  que se elimina. Este camino no se ha hecho todavía a mano en la app.
- **Bloquear a medias.** Bloquear con un editor de host a medio escribir y con una
  transferencia en marcha: al desbloquear siguen los dos.
- **Claves.** Guardar una clave en el vault y usarla en una identidad: sale con su
  tipo. Borrarla: deja de estar en la identidad. Subir otra a un servidor con
  líneas propias en `authorized_keys` y comprobar que siguen iguales.
- **Hoja del kit.** Al crear el vault o con **Regenerar…**, **Guardar PDF para
  imprimir…**, imprimirla y leer su QR. Después de confirmar los grupos 3 y 12, su
  huella es la que dice Ajustes → Seguridad.

## Lo nuevo de la beta 5

Con el perfil de prueba, nunca con el único perfil real.

- **Túneles.** Importar desde `~/.ssh/config` un `LocalForward 127.0.0.1:8080 …`,
  cambiarle solo el nombre y comprobar que sigue en `127.0.0.1`. Un túnel abierto
  a la red aparece en ámbar en la lista.
- **Vault con algo dañado.** Cerrar la app y, en una copia del perfil cifrado,
  guardar aparte `history.json` y cambiarle unos bytes. Debe desbloquear, decir
  que ha apartado el historial y volver a abrirlo al reponer el archivo y
  reintentar. Exportar una copia del vault.
- **Reconexión.** Bloquear el vault con un terminal y un SFTP conectados, cortar
  la red y recuperarla. Al desbloquear, los dos siguen solos.
- **SFTP.** Subir una carpeta con un enlace roto: termina «Hecho, con 1 sin
  copiar». Editar un archivo remoto sin red y cerrar la pestaña: pregunta qué
  hacer con los cambios.
- **Terminal local.** Con `sleep 600` en marcha, pegar 1 MiB. La ventana sigue
  respondiendo y el panel se puede cerrar.
- **Importación.** Un archivo con una sesión sin dirección importa las demás y
  nombra esa.

## Onboarding y migración

- En **Continuar sin cifrar**, guardar un host y reiniciar. Comprobar que el
  host sigue ahí y se abre sin pedir una clave. Activar después el cifrado desde
  Ajustes → Seguridad y comprobar que se recupera el mismo host al desbloquear.
- Al elegir contraseña, Home no aparece hasta confirmar los dos grupos
  solicitados del kit. Cancelar, contraseña débil o confirmación errónea dejan
  el onboarding cerrado. Guardar el kit en un medio independiente, probar QR/PDF.
  Con un grupo mal escrito, la app lo dice y deja corregirlo sin otro kit.
- La hoja del kit sale en el idioma de la app, con tildes, fecha y huella; la
  huella es la misma que dice Ajustes → Seguridad. Imprimirla y leer su QR.
- Perfil 0.3: comparar todos los datos tras migrar; cerrar y reabrir, comprobar
  historial/recientes y reproducir una grabación antigua. El vault debe arrancar
  bloqueado. Los archivos auxiliares deben abrirse solo tras desbloquearlo.
- «Cifrar con la cuenta de este dispositivo»: aceptar el aviso de Linux si corresponde; comprobar cifrado,
  recordatorio permanente, bloqueo y reapertura con la cuenta del sistema.
  Un llavero ausente/cancelado deja la pantalla cerrada. No eliminar el único
  llavero de un vault real para probar esta condición: usar un perfil desechable.
- Completar contraseña y kit desde el recordatorio o Ajustes: mismos datos,
  desbloqueo por contraseña y recuperación por kit tras reiniciar. Ya no debe
  ofrecerse la clave temporal del equipo ni quedar el aviso.

## Ajustes › Seguridad

- Contraseña incorrecta y cancelación del sistema mantienen el vault bloqueado.
  El error sale bajo el campo, se puede volver a escribir sin hacer clic y
  VoiceOver, Narrador u Orca lo leen.
  Cambiar contraseña exige la actual o el kit; la antigua deja de abrir la copia
  actual. Regenerar kit exige contraseña y confirmación; comprobar el kit nuevo.
- Bloquear con el botón, ⌘L / Ctrl+Alt+L, inactividad y suspensión. No deben
  pintarse ni exponerse por accesibilidad terminales, búsquedas, diálogos o
  metadatos privados. Las sesiones establecidas pueden continuar.
- Bloquear con un editor de host a medias: al desbloquear sigue abierto con lo
  escrito. Con el kit o el cambio de contraseña abiertos: se cierran.
- Con sesiones abiertas y el vault bloqueado, pulsar ⌘Q y cerrar la sesión del
  sistema: la pregunta sale delante de la pantalla de bloqueo.
- Suspender el equipo más tiempo que el bloqueo automático: despierta bloqueado.
- En Linux con Sway o Hyprland, `loginctl lock-session` bloquea el vault.
- En un iPhone, salir de la app, bloquear el teléfono más tiempo que el bloqueo
  automático y volver: lo primero que se ve es la pantalla de bloqueo.
- Guardar y borrar una clave privada, una contraseña y una frase de paso con
  consentimiento. Reabrir y usar el host. Verificar las alternativas por ruta
  y «no guardar». Nunca mostrar un secreto guardado solo por abrir Ajustes.
- Comprobar Touch ID y Windows Hello físicamente, incluidos cancelación y
  fallback por contraseña. En Linux comprobar Secret Service y su advertencia.
  Anotar firma y capacidades del paquete: los mocks no cierran esta prueba.

## Claves SSH en Secure Enclave (macOS, #33)

Usar un perfil y un servidor desechables, con otra forma de acceso disponible.

1. Con el vault cifrado desbloqueado, Claves → Nueva clave → «Crear en Secure
   Enclave (Touch ID)». Debe fijar P-256 y explicar que la clave privada no viaja
   en las copias ni se recupera con el kit. No pide frase de paso.
2. Autorizar la creación con Touch ID. Copiar/instalar la clave pública, elegirla
   en el selector «Elegir clave SSH» del host o identidad y conectar por SSH. Cerrar/reabrir la app y repetir la conexión.
3. Cancelar Touch ID al crear y al conectar: no debe aparecer una nueva clave ni
   completarse la conexión. Bloquear el vault durante el diálogo; una respuesta
   tardía no debe aceptar la firma, aunque se desbloquee otra vez.
4. El menú permite clave pública, renombrar y borrar, pero no exportar la privada,
   cambiar frase de paso ni mostrar un archivo privado en Finder.
5. Restaurar una copia del vault en otro equipo: conserva la referencia pública,
   pero no puede firmar allí. Mantener la alternativa de acceso al servidor.
6. Borrar la clave de prueba en el Mac original y volver a intentar usar una copia
   anterior: la referencia no debe resucitar la clave. Revocar la pública en el
   servidor. Registrar también cambio del conjunto biométrico con datos de prueba.

[Contrato, pruebas automatizadas y diagnóstico manual](../../spec/secure-enclave-ssh-v1.md).
Registrar resultado y firma del bundle real en #33. No dar por aprobada la prueba
por haber compilado en CI o usado un backend simulado.

## Recuperación y copias

1. Exportar `.owvault`. Crear otro perfil cifrado vacío con contraseña y kit
   distintos; restaurar con la contraseña de origen y repetir con su kit.
2. Probar en otro sistema/equipo. El destino conserva su propia contraseña y
   kit. Comparar los datos y una credencial utilizable; no solo los recuentos.
3. Exportar JSON aceptando que está en claro y autenticándose de nuevo.
   Restaurarlo en otro perfil vacío. Sin consentimiento o con contraseña
   incorrecta no debe escribirse ningún archivo.
4. Alterar una copia ficticia, truncarla, usar credencial errónea o un destino
   con datos: rechazar sin cambios. Cancelar la vista previa no importa nada.
5. Las claves por ruta y los datos locales D6 no viajan en estas copias. Las
   claves Secure Enclave solo conservan su referencia pública; no su privada. Las
   copias anteriores conservan su protección anterior. Eliminar con cuidado
   las exportaciones de prueba; no asumir borrado forense.

## Evidencia automatizada

La CI completa exige núcleo y App en Linux/macOS/Windows, dependencias, contratos
S1/S2/S4/S6, servidores SSH reales en Linux, integración FFI, UI y accesibilidad,
además de paquetes identificados por ejecución/commit. La galería es obligatoria en los tres sistemas. Su envoltorio rechaza fallos
internos aunque `flutter drive` termine con código0; la limpieza del perfil
temporal se comprueba dentro del cuerpo de la prueba.

`cargo test --release --locked -p openward-vault ten_thousand -- --ignored --nocapture`
mide la carga del índice de 10.000 ítems después del KDF (objetivo <300ms).
`cargo test --release --locked -p openward-crypto calibrated_password_measurement -- --ignored --nocapture`
comprueba la calibración Argon2id y falla fuera de 0,5–1 s (mínimo 64 MiB).
La [corrección del salto de memoria y sus límites](../evidence/kdf-calibration-v0.4.md)
se prueba también sin temporizadores mediante medidas inyectadas. Registrar resultado
real y hardware; son medidas del runner, no una garantía para todo equipo.
La [medición local y su alcance](../evidence/v0.4-beta1.md) conserva los números de la candidata.
Las migraciones de fixtures publicados y la recuperación de archivos comunes
en los tres sistemas complementan, sin sustituir, las pruebas personales.

## Puertas humanas pendientes

| Puerta | Evidencia necesaria | Estado de la candidata |
|---|---|---|
| Migración personal sin pérdidas | Comparación antes/después y sistema, sin datos privados | Pendiente de participantes |
| Una semana de uso cifrado | Fechas, escenarios diarios e incidencias | Pendiente de participantes |
| Recuperación independiente personal | Otro perfil/equipo, contraseña olvidada en una copia | Pendiente; fixtures automatizados disponibles |
| Touch ID / Windows Hello físicos | Equipo, firma, éxito y cancelación | Pendiente en #33 |
| Firma SSH Secure Enclave física | Bundle firmado, alta, conexión, cancelación y clave no exportable | Pendiente en #33 |
| Revisión visual de maquetas | Referencia y conformidad | Pendiente en #33 |

Anotar cada resultado en #37 o #33 con commit y evidencia. Mantener #37 abierto
mientras falten estas puertas.
