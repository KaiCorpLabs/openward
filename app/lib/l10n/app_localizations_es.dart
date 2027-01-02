// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get about => 'Acerca de';

  @override
  String get accessibility => 'Accesibilidad';

  @override
  String get add => 'Añadir';

  @override
  String get addCertificate => '+ Añadir certificado';

  @override
  String get addFavorite => 'Añadir a favoritos';

  @override
  String get addKeyEllipsis => 'Añadir clave…';

  @override
  String get addressInvalid =>
      'Escribe solo el nombre o la dirección del servidor, sin espacios.';

  @override
  String get addressWithPassword =>
      'Quita la contraseña de la dirección: se pide al conectar. Si el usuario lleva «:», guarda el host y escríbelo en su campo.';

  @override
  String get addSavedHost => 'Añadir un host guardado';

  @override
  String get addTag => 'Añadir';

  @override
  String get address => 'Dirección';

  @override
  String get addressHint => 'servidor.example.com o 10.0.0.5';

  @override
  String get advanced => 'Avanzado';

  @override
  String get advancedList =>
      'proxy, claves del host, sesión persistente, Mosh, terminal, variables, snippet al conectar, comprobación, agente y su reenvío';

  @override
  String get advancedListSerial =>
      'terminal, snippet al conectar y registro de sesión';

  @override
  String get advancedListTelnet =>
      'proxy, terminal, registro de sesión y tiempo para conectar';

  @override
  String advancedSetHere(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count cambiados aquí',
      one: '1 cambiado aquí',
    );
    return '$_temp0';
  }

  @override
  String get agent => 'Agente SSH';

  @override
  String get agentForward => 'Reenviar el agente';

  @override
  String get agentForwardInfo =>
      'Sí: este servidor puede usar tus claves mientras dure la conexión';

  @override
  String get agentForwardNote =>
      'Mientras dure la conexión, ese servidor y quien lo administre pueden usar las claves de tu agente. Actívalo solo si confías en él.';

  @override
  String get agentNone => 'Ninguno';

  @override
  String get agentOtherSocket => 'Otro socket';

  @override
  String get agentShort => 'Agente';

  @override
  String get agentSocket => 'Otro socket…';

  @override
  String get agentSystem => 'El del sistema';

  @override
  String agoDays(int count) {
    return 'hace $count d';
  }

  @override
  String agoHours(int count) {
    return 'hace $count h';
  }

  @override
  String agoMinutes(int count) {
    return 'hace $count min';
  }

  @override
  String get agoNow => 'ahora';

  @override
  String allCount(int count) {
    return 'Todas · $count';
  }

  @override
  String get alreadyImported => 'ya importado';

  @override
  String get alreadyUses => 'Ya la usa';

  @override
  String get alsoOnThisComputer => 'También en este equipo';

  @override
  String announceClosed(String name) {
    return '$name: desconectado';
  }

  @override
  String announceAnswering(String name) {
    return '$name vuelve a responder';
  }

  @override
  String announceConnected(String name) {
    return '$name: conectado';
  }

  @override
  String announceLogStopped(String name, String what) {
    return '$name: $what. Lo que sale ya no se guarda';
  }

  @override
  String announceFailed(String name, String why) {
    return '$name: no se pudo conectar. $why';
  }

  @override
  String get announceOutput => 'Leer la salida nueva';

  @override
  String get announceOutputHelp =>
      'Con un lector de pantalla, dice lo que sale en el terminal cuando se detiene, tal como se ve: también una contraseña que muestre un programa. No lo hace en los programas a pantalla completa.';

  @override
  String announceOutputMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count líneas más arriba',
      one: '1 línea más arriba',
    );
    return '$_temp0';
  }

  @override
  String announcePrompt(String name) {
    return '$name pregunta algo antes de seguir';
  }

  @override
  String announceReconnecting(String name) {
    return '$name: se cortó, reconectando';
  }

  @override
  String announceTransferFailed(String name, String why) {
    return 'No se ha copiado «$name»: $why';
  }

  @override
  String announceTransfersDone(int failed) {
    String _temp0 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: 'Transferencias terminadas, $failed con error',
      one: 'Transferencias terminadas, 1 con error',
      zero: 'Transferencias terminadas',
    );
    return '$_temp0';
  }

  @override
  String announceTunnelFailed(String name, String why) {
    return 'El túnel «$name» no se abrió: $why';
  }

  @override
  String announceTunnelLost(String name) {
    return 'Se cortó el túnel «$name»';
  }

  @override
  String announceTunnelOpen(String name, int port) {
    return 'Túnel «$name» abierto en el puerto $port';
  }

  @override
  String announceTunnelWaiting(String name, String host) {
    return 'El túnel «$name» se cortó y espera: entrar en $host pide algo que solo puedes responder tú';
  }

  @override
  String get anyDestination => 'Cualquier destino';

  @override
  String get appearanceStepBody =>
      'Puedes cambiarlo cuando quieras en Ajustes.';

  @override
  String get appearanceStepTitle => '¿Cómo la quieres ver?';

  @override
  String get apply => 'Aplicar';

  @override
  String get asSystem => 'Como el sistema';

  @override
  String get asTyped => 'tal cual, sin guardarlo';

  @override
  String get askedWhenRun => 'Se pregunta al ejecutarlo';

  @override
  String get askedWhenRunHint => 'Sale de lo que escribes entre llaves.';

  @override
  String get asks => 'Pregunta';

  @override
  String asksNothing(String example) {
    return 'No pregunta nada. Escribe $example donde quieras que pregunte.';
  }

  @override
  String get autocomplete => 'Sugerir mientras escribes';

  @override
  String get autocompleteHelp =>
      'En gris, lo que sigue: del historial de este host, de los snippets y de unos comandos comunes. → o Fin lo acepta. Todo en este equipo, sin red. Nada en los editores, dentro de tmux, GNU Screen o Mosh, ni cuando se pide una contraseña.';

  @override
  String get autocompleteNeedsHistory =>
      'Necesita el historial de comandos (Ajustes › Registros).';

  @override
  String awayFor(String time) {
    return '$time fuera';
  }

  @override
  String get back => 'Atrás';

  @override
  String backAgain(String host) {
    return 'Conectado de nuevo a $host';
  }

  @override
  String get backspaceControlH => 'Control-H (^H)';

  @override
  String get backspaceDelete => 'DEL (^?), el de hoy';

  @override
  String get backspaceLabel => 'Retroceso';

  @override
  String get backspaceNote =>
      'Si al borrar el servidor escribe ^? o ^H en vez de borrar, cambia este.';

  @override
  String get badgeChanges => 'cambia';

  @override
  String get badgeLeaves => 'la deja';

  @override
  String get badgeNew => 'nueva';

  @override
  String get bellFlash => 'Destello con la campana';

  @override
  String get bellFlashHelp =>
      'Cuando un programa hace sonar la campana. Si la pestaña no está delante, se marca igualmente.';

  @override
  String get bellRang => 'Ha sonado la campana';

  @override
  String get bracesWord => 'llaves';

  @override
  String bringsTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'trae $count túneles',
      one: 'trae 1 túnel',
    );
    return '$_temp0';
  }

  @override
  String broadcastBanner(int count, int total, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Difusión: lo que escribas va a $count de $total paneles ($names).',
      one: 'Difusión: lo que escribas va a 1 de $total paneles ($names).',
    );
    return '$_temp0';
  }

  @override
  String broadcastExit(String keys) {
    return 'Salir $keys';
  }

  @override
  String get broadcastOff => 'Apagar la difusión';

  @override
  String get broadcastOn => 'Difusión en esta pestaña';

  @override
  String get broadcastPasteAlways =>
      'Con la difusión encendida, pegar siempre lo pregunta, aunque sea una línea.';

  @override
  String broadcastPasteBody(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Va a $names. Son $count líneas, y cada una puede ejecutarse al llegar.',
      one: 'Va a $names. Es 1 línea.',
    );
    return '$_temp0';
  }

  @override
  String broadcastPasteTitle(int total) {
    return '¿Pegar en $total paneles a la vez?';
  }

  @override
  String broadcastStatus(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Difusión · $count paneles',
      one: 'Difusión · 1 panel',
    );
    return '$_temp0';
  }

  @override
  String get bySsh => 'por SSH';

  @override
  String get brokenPanel => 'Esta parte de la ventana ha fallado';

  @override
  String get cancel => 'Cancelar';

  @override
  String cancelThese(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'No copiar estos $count',
      one: 'No copiar este',
    );
    return '$_temp0';
  }

  @override
  String get cancelled => 'Cancelado.';

  @override
  String get certCriticalOptions => 'pone condiciones que Vaelik no conoce';

  @override
  String checkingCopy(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Comprobando si $count elementos ya están en el destino…',
      one: 'Comprobando si ya está en el destino…',
    );
    return '$_temp0';
  }

  @override
  String cannotConnect(String label) {
    return 'No se ha podido conectar con $label';
  }

  @override
  String certExpiredOn(String date) {
    return 'caducó el $date';
  }

  @override
  String certExpiresIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días',
      one: '1 día',
    );
    return 'caduca en $_temp0';
  }

  @override
  String get certForever => 'sin caducidad';

  @override
  String get certNextToKey =>
      'Junto a la clave (-cert.pub): se usa sin añadirlo.';

  @override
  String get certNoAuthority =>
      'ninguna @cert-authority de known_hosts cubre este host';

  @override
  String get certNotForHost => 'no se emitió para este nombre';

  @override
  String get certNotHost => 'no es un certificado de host';

  @override
  String get certOutOfDate => 'ha caducado o aún no es válido';

  @override
  String certUntil(String date) {
    return 'hasta el $date';
  }

  @override
  String get certUntrusted => 'no lo firma una autoridad de confianza';

  @override
  String get certificate => 'certificado';

  @override
  String get certificateExpired => 'certificado caducado';

  @override
  String get certificateFiles => 'Certificados';

  @override
  String get certificateFilesHelp =>
      'Una ruta por línea. Vacío: ninguno. El que está junto a la clave (-cert.pub) se usa sin añadirlo.';

  @override
  String get certificateFilesNone => 'Ninguno';

  @override
  String get certificateTitle => 'Certificado';

  @override
  String get change => 'Cambiar';

  @override
  String get changedMeanwhile =>
      'Otro cambio ha llegado antes: cierra y vuelve a abrir el editor.';

  @override
  String checkNoAddress(String label) {
    return '$label no tiene dirección y no se ha importado.';
  }

  @override
  String checkNotImported(String label, String protocol) {
    return '$label usa $protocol y no se ha importado.';
  }

  @override
  String checkTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Revisa $count cosas',
      one: 'Revisa 1 cosa',
    );
    return '$_temp0';
  }

  @override
  String checkWithoutKey(String label) {
    return '«$label» se ha quedado sin clave: la suya no está en ~/.ssh.';
  }

  @override
  String checkKeyExposed(String path) {
    return '$path: otros usuarios de este equipo pueden leer esta clave. Cambia los permisos del archivo.';
  }

  @override
  String get checkedFingerprint => 'He comprobado la huella nueva';

  @override
  String get choiceKeepBoth => 'Mantener los dos';

  @override
  String get choiceNewer => 'Solo si el mío es más nuevo';

  @override
  String get choiceReplace => 'Reemplazar';

  @override
  String get choiceSkip => 'Saltar';

  @override
  String get chooseExportedFile => 'Elige el archivo exportado';

  @override
  String get chooseFile => 'Elegir…';

  @override
  String get cipher => 'Cifrado';

  @override
  String get clear => 'Quitar';

  @override
  String get clearAction => 'Borrar';

  @override
  String get clearFilter => 'Quitar el filtro';

  @override
  String get clearFailed => 'Quitar las fallidas';

  @override
  String get clearFinished => 'Quitar las terminadas';

  @override
  String clearHistory(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Borrar $count comandos',
      one: 'Borrar 1 comando',
      zero: 'Borrar el historial',
    );
    return '$_temp0';
  }

  @override
  String get clearHistoryBody =>
      'Los comandos que la paleta recuerda se olvidan, en todos los hosts.';

  @override
  String get clearHistoryTitle => '¿Borrar el historial de comandos?';

  @override
  String clearRecent(int count) {
    return 'Borrar ($count)';
  }

  @override
  String get clearRecentBody =>
      'La lista de la página de inicio y de la paleta queda vacía. Los hosts guardados no cambian.';

  @override
  String get clearRecentTitle => '¿Borrar las conexiones recientes?';

  @override
  String get clearScrollback => 'Limpiar el búfer';

  @override
  String get clearSelection => 'Quitar la selección';

  @override
  String get close => 'Cerrar';

  @override
  String get closeAction => 'Cerrar';

  @override
  String closeMarkedMany(int count) {
    return '¿Cerrar $count sesiones conectadas?';
  }

  @override
  String closeMarkedManyBody(String names) {
    return 'Son de entornos marcados: $names.';
  }

  @override
  String closeMarkedOne(String label) {
    return '¿Cerrar «$label»?';
  }

  @override
  String closeMarkedOneBody(String env) {
    return 'Está conectada a un host de $env: lo que esté en marcha en ella se corta.';
  }

  @override
  String get closeOtherTabs => 'Cerrar las demás';

  @override
  String get closePane => 'Cerrar el panel';

  @override
  String get closeTab => 'Cerrar la pestaña';

  @override
  String closeTabs(int count) {
    return 'Cerrar las $count';
  }

  @override
  String get closeTheTab => 'Cerrar la pestaña';

  @override
  String get colModified => 'Modificado';

  @override
  String get colName => 'Nombre';

  @override
  String get colPermissions => 'Permisos';

  @override
  String get colSize => 'Tamaño';

  @override
  String get collapse => 'Plegar';

  @override
  String get colorBlue => 'Azul';

  @override
  String get colorBrightBlue => 'Azul claro';

  @override
  String get colorBrightCyan => 'Cian claro';

  @override
  String get colorBrightGreen => 'Verde claro';

  @override
  String get colorBrightMagenta => 'Magenta claro';

  @override
  String get colorBrightRed => 'Rojo claro';

  @override
  String get colorBrightYellow => 'Amarillo claro';

  @override
  String get colorCyan => 'Cian';

  @override
  String get colorGray => 'Gris';

  @override
  String get colorGreen => 'Verde';

  @override
  String get colorMagenta => 'Magenta';

  @override
  String get colorOrange => 'Naranja';

  @override
  String get colorPink => 'Rosa';

  @override
  String get colorRed => 'Rojo';

  @override
  String get colorViolet => 'Violeta';

  @override
  String get colorYellow => 'Amarillo';

  @override
  String comebackLine(String time, String away) {
    return 'conectado de nuevo a las $time · estuvo fuera $away · terminal nuevo';
  }

  @override
  String get comingFromOther => '¿Vienes de PuTTY, MobaXterm o SecureCRT?';

  @override
  String get command => 'Comando';

  @override
  String commandHint(String open, String escaped) {
    return 'Cada línea se envía como si la escribieras. Para escribir $open tal cual, pon $escaped.';
  }

  @override
  String get commandHistory => 'Historial de comandos';

  @override
  String commandHistoryHelp(String keys) {
    return 'Lo que ejecutas en los terminales se guarda en este equipo (nunca en el vault) para buscarlo y repetirlo con $keys. Nunca se guarda lo que la pantalla no muestra, como una contraseña, ni lo que empieza por un espacio. Dentro de tmux, GNU Screen o Mosh no hay historial: Vaelik no puede seguir ahí lo que escribes.';
  }

  @override
  String get commandNotSent =>
      'Este comando no se ha enviado. Si vuelves a intentarlo, no se enviará:';

  @override
  String get commandPalette => 'Paleta de comandos';

  @override
  String get commandWaiting => 'Al conectar se enviará este comando:';

  @override
  String get commandWaitingTyped =>
      'Al conectar se dejará escrito este comando:';

  @override
  String get conflictChoose => '. Elige qué hacer con cada uno:';

  @override
  String conflictCopy(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copiar $count',
    );
    return '$_temp0';
  }

  @override
  String get conflictFile => 'Fichero';

  @override
  String get conflictFolder => 'carpeta';

  @override
  String get conflictIn => 'En ';

  @override
  String get conflictLink => 'enlace';

  @override
  String get conflictMerge => 'las dos carpetas se juntan';

  @override
  String get conflictMixed => 'una carpeta y un fichero no se reemplazan';

  @override
  String conflictReplace(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Reemplazar $count',
    );
    return '$_temp0';
  }

  @override
  String conflictRest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '. Los otros $count se copian ya. Elige qué hacer con cada uno:',
      one: '. El otro se copia ya. Elige qué hacer con cada uno:',
    );
    return '$_temp0';
  }

  @override
  String get conflictSame => 'igual tamaño y fecha';

  @override
  String conflictSkip(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Saltar los $count',
      one: 'Saltar, no copiarlo',
    );
    return '$_temp0';
  }

  @override
  String conflictSkipped(int count, String where) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sin copiar: ya estaban en $where.',
      one: '1 sin copiar: ya estaba en $where.',
    );
    return '$_temp0';
  }

  @override
  String conflictAndSkip(String action, int count) {
    return '$action y saltar $count';
  }

  @override
  String conflictTheirs(String where) {
    return 'En $where';
  }

  @override
  String conflictTheirsNewer(String where) {
    return 'el de $where es más nuevo';
  }

  @override
  String conflictTitle(int count, int total, String where) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count de los $total ya existen en $where',
      one: '1 de los $total ya existe en $where',
    );
    return '$_temp0';
  }

  @override
  String conflictTitleOne(String where) {
    return 'Ya existe en $where';
  }

  @override
  String conflictUnasked(String where) {
    return 'No se ha copiado nada: en $where ya hay algo con el mismo nombre.';
  }

  @override
  String get connectionElsewhere =>
      'No se ha hecho nada: la conexión es ahora con otro servidor o con otro usuario.';

  @override
  String get conflictWhat => 'Qué hacer';

  @override
  String get conflictYours => 'El tuyo';

  @override
  String get conflictYoursNewer => 'el tuyo es más nuevo';

  @override
  String get connect => 'Conectar';

  @override
  String connectTimeoutAfter(int seconds) {
    return 'Se rinde a los $seconds s sin respuesta';
  }

  @override
  String get connectTimeoutLabel => 'Tiempo para conectar';

  @override
  String connectToAddress(String address) {
    return 'Conectar a $address';
  }

  @override
  String get connectingEllipsis => 'Conectando…';

  @override
  String connectingTo(String label) {
    return 'Conectando con $label';
  }

  @override
  String get connectionDetails => 'Detalles de la conexión';

  @override
  String get connectionHint =>
      'Lo que no cambies aquí se hereda. Manda lo del host, luego su identidad, luego sus grupos y, al final, los valores por defecto.';

  @override
  String connectionLost(String label, String why) {
    return 'Se perdió la conexión con $label$why.';
  }

  @override
  String connectionLostTitle(String host) {
    return 'Se perdió la conexión con $host';
  }

  @override
  String get continueLabel => 'Continuar';

  @override
  String contrastFails(String ratio) {
    return 'Contraste del texto $ratio:1. No llega a AA (4,5:1).';
  }

  @override
  String contrastPasses(String ratio) {
    return 'Contraste del texto $ratio:1. Cumple AA.';
  }

  @override
  String contrastWarning(String ratio) {
    return 'Con esta combinación, parte del texto no llega al contraste recomendado (queda en $ratio:1).';
  }

  @override
  String get copy => 'Copiar';

  @override
  String get copyAction => 'Copiar';

  @override
  String get copyAddress => 'Copiar dirección';

  @override
  String get copyFingerprint => 'Copiar la huella';

  @override
  String copyOfName(String name) {
    return '$name (copia)';
  }

  @override
  String get copyOnSelect => 'Copiar al seleccionar';

  @override
  String get copyOnSelectHelp =>
      'Lo que seleccionas con el ratón va al portapapeles, sin pulsar copiar.';

  @override
  String copyPaths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copiar las $count rutas',
      one: 'Copiar la ruta',
    );
    return '$_temp0';
  }

  @override
  String get copyPublicKey => 'Copiar la clave pública';

  @override
  String get copyReport => 'Copiar el informe';

  @override
  String get create => 'Crear';

  @override
  String get csvSpreadsheet => 'CSV (hoja de cálculo)';

  @override
  String get ctrlShiftPrefix => 'Ctrl+Mayús+';

  @override
  String get currentPassphrase => 'Frase de paso actual';

  @override
  String get cursor => 'Cursor';

  @override
  String get cursorBar => 'Barra';

  @override
  String get cursorBlink => 'Cursor parpadeante';

  @override
  String get cursorBlock => 'Bloque';

  @override
  String get cursorHelp => 'Mientras el programa no pida otro.';

  @override
  String get cursorUnderline => 'Línea';

  @override
  String customize(String name) {
    return 'Personalizar $name';
  }

  @override
  String get customizeHint =>
      'Cambia una capa y el resto se queda igual. Los cambios son solo de este tema.';

  @override
  String get defaultKeys =>
      '~/.ssh/id_ed25519, id_ecdsa, id_rsa (las habituales)';

  @override
  String get defaultValueOptional => 'Valor por defecto (opcional)';

  @override
  String get delete => 'Eliminar';

  @override
  String get deleteEllipsis => 'Eliminar…';

  @override
  String deleteFailed(String error) {
    return 'No se ha podido eliminar: $error';
  }

  @override
  String get deleteGroup => 'Eliminar grupo…';

  @override
  String get deleteGroupBody => 'Lo que contiene pasa a su grupo padre.';

  @override
  String deleteGroupInherit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts dejarán de heredar los ajustes de este grupo.',
      one: '1 host dejará de heredar los ajustes de este grupo.',
    );
    return '$_temp0';
  }

  @override
  String deleteGroupMark(String name) {
    return 'También pierden la marca «$name», salvo los que tengan la suya.';
  }

  @override
  String deleteGroupTitle(String name) {
    return '¿Eliminar el grupo «$name»?';
  }

  @override
  String deleteHostBody(int tunnels) {
    String _temp0 = intl.Intl.pluralLogic(
      tunnels,
      locale: localeName,
      other: 'Desaparece de la lista, con sus $tunnels túneles.',
      one: 'Desaparece de la lista, con su túnel.',
      zero: 'Desaparece de la lista.',
    );
    return '$_temp0';
  }

  @override
  String deleteHostTitle(String name) {
    return '¿Eliminar el host «$name»?';
  }

  @override
  String deleteIdentityBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Los $count hosts que la usan volverán a heredar el usuario y las claves de sus grupos.',
      one: 'El host que la usa volverá a heredar el usuario y las claves de su grupo.',
    );
    return '$_temp0';
  }

  @override
  String deleteIdentityTitle(String name) {
    return '¿Eliminar «$name»?';
  }

  @override
  String get deleteIdentityUnused =>
      'Nadie la usa. Las claves siguen en su sitio: solo se borra la identidad.';

  @override
  String deleteKeyBody(String path) {
    return 'Se borran $path y su .pub de este equipo. No se puede deshacer: si no tienes otra copia, no podrás volver a entrar con ella.';
  }

  @override
  String deleteKeyTitle(String name) {
    return '¿Eliminar $name?';
  }

  @override
  String deleteKeyUsed(String who) {
    return 'La usan $who: seguirán nombrándola y no podrán entrar con ella.';
  }

  @override
  String deleteSnippetInUse(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts lo ejecutan al conectar y dejarán de hacerlo.',
      one: '1 host lo ejecuta al conectar y dejará de hacerlo.',
    );
    return '$_temp0';
  }

  @override
  String deleteSnippetTitle(String name) {
    return '¿Eliminar el snippet «$name»?';
  }

  @override
  String get deleteStoredKeyBody =>
      'Se borra del vault. No se puede deshacer: si no tienes otra copia, no podrás volver a entrar con ella.';

  @override
  String deleteStoredKeyUsed(String who) {
    return 'La usan $who: dejará de estar entre sus claves.';
  }

  @override
  String get deleteLocalBody =>
      'Se eliminan de este equipo sin pasar por la papelera: no se puede deshacer.';

  @override
  String deleteMany(int count) {
    return '¿Eliminar $count elementos?';
  }

  @override
  String deleteNotText(String path) {
    return 'Dentro hay un nombre que no es texto válido y no se puede eliminar desde aquí: $path';
  }

  @override
  String deleteOne(String name) {
    return '¿Eliminar $name?';
  }

  @override
  String deleteRemoteBody(String host) {
    return 'Se eliminan en $host. En el servidor no hay papelera: no se puede deshacer.';
  }

  @override
  String deleteStopped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cancelado: $count elementos ya eliminados.',
      one: 'Cancelado: 1 elemento ya eliminado.',
      zero: 'Cancelado: no se ha eliminado nada.',
    );
    return '$_temp0';
  }

  @override
  String get deleteWorkspaceBody =>
      'Solo se elimina la distribución guardada: los hosts, y lo que esté abierto, se quedan.';

  @override
  String deleteWorkspaceTitle(String name) {
    return '¿Eliminar «$name»?';
  }

  @override
  String get deletedHost => '(host eliminado)';

  @override
  String get deletedIdentity => '(identidad eliminada)';

  @override
  String get deletingDone => 'Eliminado.';

  @override
  String get deletingPlain => 'Eliminando…';

  @override
  String deletingProgress(int done, int found) {
    return 'Eliminando… $done de $found encontrados';
  }

  @override
  String get destination => 'Destino';

  @override
  String get details => 'Detalles';

  @override
  String get discardChanges => 'Descartar';

  @override
  String get discardChangesBody =>
      'Lo que has cambiado en este panel no se ha guardado.';

  @override
  String get discardChangesTitle => '¿Descartar los cambios?';

  @override
  String get dividerHint =>
      'Arrastra para cambiar el tamaño · doble clic: mitad y mitad';

  @override
  String get dividerLabel => 'Reparto entre paneles';

  @override
  String get dontTrust => 'No confiar';

  @override
  String get download => 'Descarga';

  @override
  String get downloadArrow => '← Descargar';

  @override
  String downloadTo(String path) {
    return 'Descargar a $path';
  }

  @override
  String get dragPaneHint =>
      'Arrastra para mover el panel: a otro panel o a la barra de pestañas';

  @override
  String get dragToOrder => 'arrastra para ordenar';

  @override
  String dropAbove(String pane) {
    return 'encima de $pane';
  }

  @override
  String get dropAskFirst =>
      'Si alguno ya existe, te preguntamos antes de tocarlo.';

  @override
  String dropBelow(String pane) {
    return 'debajo de $pane';
  }

  @override
  String get dropBottom => 'abajo';

  @override
  String get dropHereToMove => 'Suéltalo para moverlo aquí';

  @override
  String dropHostNewTab(String name) {
    return 'Soltar aquí: abrir $name en una pestaña nueva';
  }

  @override
  String get dropLeft => 'a la izquierda';

  @override
  String dropLeftOf(String pane) {
    return 'a la izquierda de $pane';
  }

  @override
  String dropMove(String name, String where) {
    return 'Soltar: $name $where';
  }

  @override
  String dropNewTab(String name) {
    return 'Soltar aquí: $name en una pestaña nueva';
  }

  @override
  String dropOpenHost(String name, String where) {
    return 'Soltar: abrir $name $where';
  }

  @override
  String get dropRight => 'a la derecha';

  @override
  String dropRightOf(String pane) {
    return 'a la derecha de $pane';
  }

  @override
  String dropSplitAround(String name, String where, String other) {
    return 'Soltar: $name $where; $other, un panel nuevo';
  }

  @override
  String dropTabLast(String name) {
    return 'Soltar aquí: $name al final';
  }

  @override
  String get dropToDownload => 'Suelta para descargar aquí';

  @override
  String get dropToImport =>
      'O arrastra aquí el archivo o la carpeta: se reconoce solo.';

  @override
  String get dropToUpload => 'Suelta para subir aquí';

  @override
  String get dropTop => 'arriba';

  @override
  String get duplicate => 'Duplicar';

  @override
  String get duplicateTab => 'Duplicar';

  @override
  String durationHours(int hours, int minutes) {
    return '$hours h $minutes min';
  }

  @override
  String durationMinSec(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String durationMinutes(int count) {
    return '$count min';
  }

  @override
  String durationSec(int seconds) {
    return '$seconds s';
  }

  @override
  String get durationUnderMinute => 'menos de 1 min';

  @override
  String dynamicSentence(String here, String host) {
    return 'Usa $here como proxy SOCKS5: las conexiones salen de $host.';
  }

  @override
  String get editCancelled => 'La copia se canceló.';

  @override
  String get editElsewhere =>
      'La conexión es ahora con otro servidor o con otro usuario.';

  @override
  String get editEllipsis => 'Editar…';

  @override
  String get editGroup => 'Editar grupo…';

  @override
  String get editGroupTitle => 'Editar grupo';

  @override
  String get editHostTitle => 'Editar host';

  @override
  String get editIdentity => 'Editar identidad';

  @override
  String get editNoApp =>
      'Este equipo no ha podido abrirlo con ninguna app. Prueba «Abrir con…».';

  @override
  String editNoProgram(String program) {
    return '«$program» no ha arrancado: puede que no esté instalado o que se llame de otra forma.';
  }

  @override
  String get editSnippet => 'Editar snippet';

  @override
  String get editTheIdentity => 'Editar la identidad';

  @override
  String get editTunnel => 'Editar túnel';

  @override
  String get emptyFolder => 'Esta carpeta está vacía';

  @override
  String get emptyPane => 'panel vacío';

  @override
  String get encodingLabel => 'Codificación';

  @override
  String get encodingNote =>
      'Para equipos y sistemas antiguos que no escriben en UTF-8: si salen letras raras en vez de tildes o líneas, prueba Latin-1 o CP437.';

  @override
  String get encodingNoteMosh =>
      'Para equipos y sistemas antiguos que no escriben en UTF-8: si salen letras raras en vez de tildes o líneas, prueba Latin-1 o CP437. Por Mosh siempre es UTF-8.';

  @override
  String get envColor => 'Color';

  @override
  String get envDialogTitle => 'Otro entorno';

  @override
  String get envHint =>
      'Marca las pestañas y los terminales de estos hosts con un color y un nombre corto, para no confundir un servidor con otro.';

  @override
  String envInheritors(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Lo heredan los $count hosts del grupo y sus subgrupos; cada host puede cambiarlo.',
      one: 'Lo hereda el host del grupo; puede cambiarlo.',
    );
    return '$_temp0';
  }

  @override
  String get envName => 'Nombre';

  @override
  String get envNeedsName => 'Ponle un nombre al entorno.';

  @override
  String get envNone => 'Ninguno';

  @override
  String get envNoneNote => 'sin marca';

  @override
  String get envOther => 'Otro, con su nombre y color…';

  @override
  String get envPersonal => 'Personal';

  @override
  String get envPersonalShort => 'casa';

  @override
  String envPreview(String name) {
    return 'Vista previa: una pestaña y un terminal marcados como $name';
  }

  @override
  String get envPreviewHost => 'web-1';

  @override
  String get envProduction => 'Producción';

  @override
  String get envProductionShort => 'prod';

  @override
  String envSameName(String name) {
    return 'Ya hay un entorno «$name» con otro color. El filtro de Hosts los junta.';
  }

  @override
  String get envShort => 'Nombre corto';

  @override
  String get envShortHelp => 'En las pestañas y en la barra lateral';

  @override
  String get envStaging => 'Preproducción';

  @override
  String get envStagingShort => 'pre';

  @override
  String get envTesting => 'Pruebas';

  @override
  String get envTestingShort => 'pruebas';

  @override
  String get envUse => 'Usar';

  @override
  String get envVars => 'Variables';

  @override
  String get envVarsHelp =>
      'Una por línea: NOMBRE=valor. Vacío: ninguna. El servidor solo acepta las que permite su AcceptEnv.';

  @override
  String get envVarsInvalid =>
      'Cada variable va en su línea, como NOMBRE=valor.';

  @override
  String envVarSpills(String name) {
    return '«$name» ocupa varias líneas y escrita aquí se partiría en varias variables. Quítala entera o deja las variables como estaban.';
  }

  @override
  String get envVarsNone => 'Ninguna';

  @override
  String get environment => 'Entorno';

  @override
  String get equalizePanes => 'Igualar tamaños';

  @override
  String get errConflict => 'ha cambiado mientras tanto';

  @override
  String get errCycle => 'un grupo no puede estar dentro de sí mismo';

  @override
  String get errFileChanged => 'el archivo ha cambiado mientras tanto';

  @override
  String get errInUse => 'otros hosts saltan por él';

  @override
  String get errInternal =>
      'algo ha fallado dentro de Vaelik (más en «Detalles»)';

  @override
  String get errInvalid => 'lo que dice no encaja';

  @override
  String get errNewerFormat =>
      'tus datos los escribió una versión más nueva de Vaelik';

  @override
  String get errNotFound => 'ya no existe';

  @override
  String get errOpenElsewhere => 'otro Vaelik tiene abiertos estos datos';

  @override
  String get errStorage => 'el disco no lo ha aceptado';

  @override
  String get errorDetailsHint =>
      'En inglés, tal como lo dice el núcleo: cópialo si nos informas del problema.';

  @override
  String get errorDetailsTitle => 'Detalles del error';

  @override
  String get exampleVariable => 'nombre';

  @override
  String get expand => 'Desplegar';

  @override
  String get exportEllipsis => 'Exportar…';

  @override
  String failureAuth(String user, String label) {
    return '$user@$label no ha podido autenticarse.';
  }

  @override
  String failureAuthCertExpired(String user, String host, String path) {
    return 'No se pudo entrar como $user en $host: el certificado $path ha caducado; pide uno nuevo.';
  }

  @override
  String failureAuthKeyUnread(String user, String host, String path) {
    return '$user@$host no ha podido autenticarse, y la clave $path no se ha usado: Vaelik no ha podido leerla.';
  }

  @override
  String failureAuthKeyUnsupported(
    String user,
    String host,
    String path,
    String what,
  ) {
    return '$user@$host no ha podido autenticarse, y la clave $path no se ha usado: está hecha o protegida con $what, que Vaelik no admite.';
  }

  @override
  String failureAuthMethods(String user, String label, String methods) {
    return '$user@$label no ha podido autenticarse (el servidor acepta: $methods).';
  }

  @override
  String failureAuthOldRsa(String user, String host, String setting) {
    return '$user@$host no ha podido autenticarse, y la clave RSA no ha servido. Si el servidor es antiguo, puede que pida firmas SHA-1: se permiten en «Avanzado» del host, en «$setting».';
  }

  @override
  String failureAuthSecurityKey(String user, String host, String why) {
    return 'No se pudo entrar como $user en $host: $why.';
  }

  @override
  String failureBadCertificate(String label, String reason) {
    return 'El certificado de $label no es válido: $reason.';
  }

  @override
  String failureHostKeyChanged(String label, String fingerprint) {
    return 'La clave de $label ha cambiado (ahora $fingerprint). Puede ser un ataque: no se ha conectado.';
  }

  @override
  String failureHostKeyRejected(String label) {
    return 'No se ha confiado en la clave de $label.';
  }

  @override
  String failureHostKeyRevoked(String label, String fingerprint) {
    return '$label usa una clave revocada ($fingerprint): se rechaza siempre. Si es un error, quítala de la lista de hosts conocidos.';
  }

  @override
  String failureNoSftp(String label) {
    return '$label no tiene SFTP: al servidor le falta sftp-server.';
  }

  @override
  String get failureOther => 'Algo ha fallado (más en «Detalles»).';

  @override
  String failureSerialBusy(String port) {
    return '$port está abierto en otro programa, o en otra pestaña.';
  }

  @override
  String failureSerialDenied(String port) {
    return 'Tu usuario no puede abrir $port.';
  }

  @override
  String failureSerialDeniedLinux(String port) {
    return 'Tu usuario no puede abrir $port: añádelo al grupo dialout (sudo usermod -aG dialout, con tu usuario) y vuelve a entrar en la sesión.';
  }

  @override
  String failureSerialGone(String port) {
    return 'Se ha desconectado $port: ¿se ha soltado el cable?';
  }

  @override
  String failureSerialMissing(String port) {
    return 'No hay ningún puerto $port: ¿está conectado el cable?';
  }

  @override
  String failureSerialOther(String port) {
    return 'No se ha podido abrir $port (más en «Detalles»).';
  }

  @override
  String failureSerialSettings(String port) {
    return '$port no admite esa velocidad o ese formato.';
  }

  @override
  String get favorite => 'Favorito';

  @override
  String get favoriteLower => 'favorito';

  @override
  String get favoriteNote => 'arriba en la barra, en el raíl y en el inicio';

  @override
  String get favorites => 'Favoritos';

  @override
  String get favoritesEmpty =>
      'Marca con ★ los hosts que más usas (en su página, al pasar el ratón, o en su editor) y aparecerán aquí, en el orden que les des.';

  @override
  String get favoritesEmptyShort => 'Marca con ★ en Hosts los que más uses.';

  @override
  String featureFirewall(String name) {
    return 'el firewall «$name» de SecureCRT';
  }

  @override
  String get featureHardwareKey => 'una llave de seguridad';

  @override
  String get featureIncompleteProxy => 'un proxy sin dirección o sin puerto';

  @override
  String get featureJumpItself => 'un salto a través de sí mismo';

  @override
  String get featureJumpNotSsh => 'un salto por un perfil que no es SSH';

  @override
  String featureJumpThrough(String target) {
    return 'un salto por $target, que no está';
  }

  @override
  String get featureMobaCredential => 'una credencial guardada en MobaXterm';

  @override
  String featureProxy(String kind) {
    return 'un proxy $kind';
  }

  @override
  String get featureSecureCrtGlobalKey => 'la clave global de SecureCRT';

  @override
  String get featureSocks4 => 'un proxy SOCKS4';

  @override
  String get featureTabbyVault => 'una clave del almacén de Tabby';

  @override
  String get featureTelnetProxy => 'un proxy Telnet';

  @override
  String get featureX11 => 'el reenvío de X11';

  @override
  String fileBadName(String path) {
    return 'Nombre no admitido en el destino: $path';
  }

  @override
  String fileBroken(String path) {
    return 'Enlace roto: $path';
  }

  @override
  String fileChanged(String path) {
    return '$path cambió mientras se copiaba.';
  }

  @override
  String fileDenied(String path) {
    return 'Sin permiso: $path';
  }

  @override
  String fileExists(String path) {
    return 'Ya existe: $path';
  }

  @override
  String get folderContents => 'Contenido de la carpeta';

  @override
  String get forgetCredentialBody =>
      'Se borra del vault y no se puede deshacer. La próxima vez que haga falta, tendrás que escribirla.';

  @override
  String forgetCredentialTitle(String label) {
    return '¿Eliminar «$label»?';
  }

  @override
  String fileFolderLink(String path) {
    return 'Enlace a una carpeta, que no se sigue: $path';
  }

  @override
  String fileFull(String path) {
    return 'No queda espacio en el disco: $path';
  }

  @override
  String get fileLost => 'Se perdió la conexión.';

  @override
  String get fileName => 'Archivo';

  @override
  String fileNotFound(String path) {
    return 'No existe: $path';
  }

  @override
  String fileNotText(String path) {
    return 'El nombre no es texto válido y no se puede copiar; cámbialo en el origen: $path';
  }

  @override
  String groupDeleted(String name) {
    return 'Grupo «$name» eliminado';
  }

  @override
  String get growPane => 'Agrandar el panel';

  @override
  String hostDeleted(String name) {
    return 'Host «$name» eliminado';
  }

  @override
  String get hostsFindTag => 'Buscar una etiqueta';

  @override
  String hostsMoreTags(int count) {
    return '+ $count más';
  }

  @override
  String get hostsNoTagMatches => 'Ninguna etiqueta coincide.';

  @override
  String get hostsPickTags => 'Filtrar por etiqueta';

  @override
  String get jumpInvalid => 'Escribe el salto como usuario@host:puerto.';

  @override
  String get keyLockedMeanwhile =>
      'El vault se ha bloqueado antes de confirmarlo. Mira la lista de claves: puede que el cambio esté hecho.';

  @override
  String get keyMenu => 'Menú';

  @override
  String get logAddressUnclear =>
      'El registro no deja claro a qué dirección se conectó. Escríbela tú para conectar.';

  @override
  String logsHitsInLogs(int total, int logs) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total coincidencias',
      one: '1 coincidencia',
    );
    String _temp1 = intl.Intl.pluralLogic(
      logs,
      locale: localeName,
      other: '$logs registros',
      one: '1 registro',
    );
    return '$_temp0 en $_temp1';
  }

  @override
  String get menuTab => 'Pestaña';

  @override
  String get nameNotText =>
      'El nombre no es texto válido: no se puede abrir, copiar, renombrar ni eliminar desde aquí.';

  @override
  String namesNotText(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Se dejan $count elementos: sus nombres no son texto válido.',
      one: 'Se deja 1 elemento: su nombre no es texto válido.',
    );
    return '$_temp0';
  }

  @override
  String get fileOther => 'Algo ha fallado con el archivo (más en «Detalles»).';

  @override
  String fileOutside(String path) {
    return 'Enlace hacia fuera de la carpeta: $path';
  }

  @override
  String fileQuota(String path) {
    return 'Has llegado al límite de espacio: $path';
  }

  @override
  String fileReadOnly(String path) {
    return 'El disco es de solo lectura: $path';
  }

  @override
  String fileSpecial(String path) {
    return 'No es un archivo ni una carpeta: $path';
  }

  @override
  String get filledInEachPane => 'También se rellenan solas, en cada panel:';

  @override
  String get filterFolder => 'Filtrar en esta carpeta';

  @override
  String get filterHostsAndGroups => 'Filtrar hosts y grupos';

  @override
  String get filterIdentities => 'Filtrar por nombre, usuario o clave';

  @override
  String get filterSnippets => 'Filtrar por nombre o comando';

  @override
  String get filterTunnels => 'Filtrar por nombre, host o puerto';

  @override
  String get findASnippet => 'Buscar un snippet';

  @override
  String get findClose => 'Cerrar la búsqueda (Esc)';

  @override
  String findCount(int selected, int total) {
    return '$selected de $total';
  }

  @override
  String get findEllipsis => 'Buscar…';

  @override
  String get findHint => 'Buscar en el terminal';

  @override
  String get findInTerminal => 'Buscar en el terminal';

  @override
  String get findNewer => 'Siguiente, más abajo (Mayús+Intro)';

  @override
  String get findOlder => 'Anterior, más arriba (Intro)';

  @override
  String get findOutSystem => 'Averiguar el sistema';

  @override
  String get findSearching => 'Buscando…';

  @override
  String findTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count resultados',
      one: '1 resultado',
      zero: 'Sin resultados',
    );
    return '$_temp0';
  }

  @override
  String get fingerprint => 'Huella';

  @override
  String get fingerprintNeedsPublic => 'Sin .pub: huella desconocida';

  @override
  String firstConnectionTo(String label) {
    return 'Primera conexión con $label';
  }

  @override
  String get flowHardware => 'RTS/CTS (hardware)';

  @override
  String get flowNone => 'Ninguno';

  @override
  String get flowSoftware => 'XON/XOFF (software)';

  @override
  String get foldSidebar => 'Plegar la barra lateral';

  @override
  String get fontFromTheme => 'La del tema';

  @override
  String get fontOther => 'Otra fuente instalada…';

  @override
  String get fontOtherHint => 'Su nombre exacto, como «Fira Code»';

  @override
  String get fontOtherTitle => 'Otra fuente instalada';

  @override
  String get fontSize => 'Tamaño de letra';

  @override
  String get fontSystem => 'La del sistema';

  @override
  String get forAll => 'A todos:';

  @override
  String get forgetAction => 'Olvidar';

  @override
  String get forgetFileKeyBody =>
      'Se borra esa línea del fichero, que también usa el ssh de tu sistema, y antes se guarda una copia en known_hosts.old, como hace ssh-keygen -R.';

  @override
  String forgetFileKeyTitle(String name, String file) {
    return '¿Quitar la clave de $name de $file?';
  }

  @override
  String get forgetKeyBody => 'Vaelik deja de confiar en esta clave.';

  @override
  String get forgetKeyThen =>
      'La próxima vez que conectes se preguntará otra vez por su clave, salvo que haya otra en la que confíes.';

  @override
  String forgetKeyTitle(String name) {
    return '¿Olvidar la clave de $name?';
  }

  @override
  String get forward => 'Reenvío';

  @override
  String foundMobaXterm(String path) {
    return 'Sesiones en $path';
  }

  @override
  String foundSessions(String path) {
    return 'Sesiones guardadas en $path';
  }

  @override
  String foundSshConfig(int count, int existing) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts',
      one: '1 host',
    );
    String _temp1 = intl.Intl.pluralLogic(
      existing,
      locale: localeName,
      other: ' · $existing ya importados',
      one: ' · 1 ya importado',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String foundTabby(String path) {
    return 'Su configuración, en $path';
  }

  @override
  String get foundTermius =>
      'Instalado: se leen sus datos directamente, sin exportar nada';

  @override
  String get fromDefault => 'Valor por defecto';

  @override
  String get fromExportedFile => 'Desde un archivo exportado';

  @override
  String fromGroup(String name) {
    return 'Del grupo $name';
  }

  @override
  String get fromHere => 'desde aquí';

  @override
  String fromIdentity(String name) {
    return 'De la identidad $name';
  }

  @override
  String get fromNowhere => 'Lo decide la conexión';

  @override
  String get fromSshConfig => 'de ~/.ssh/config';

  @override
  String get fromThere => 'desde allí';

  @override
  String goToPage(String page) {
    return 'Ir a $page';
  }

  @override
  String get goToPath => 'Ir a una ruta';

  @override
  String get goToPathEllipsis => 'Ir a una ruta…';

  @override
  String get group => 'Grupo';

  @override
  String get groupInsideItself => 'Un grupo no puede estar dentro de sí mismo.';

  @override
  String groupNamed(String name) {
    return 'Grupo $name';
  }

  @override
  String get groupNeedsName => 'El grupo necesita un nombre.';

  @override
  String get groupSettingsSection => 'Ajustes para todo lo que contiene';

  @override
  String get groups => 'Grupos';

  @override
  String get hashedName => 'Nombre cifrado';

  @override
  String get hideHiddenFiles => 'No mostrar los ocultos';

  @override
  String get hideQueue => 'Ocultar';

  @override
  String get highlightAdd => 'Añadir una regla…';

  @override
  String get highlightCase => 'Distinguir mayúsculas';

  @override
  String get highlightColor => 'Color';

  @override
  String get highlightColorNote =>
      'Los colores son los del terminal: cambian con su tema.';

  @override
  String get highlightCostly =>
      'Apagada hasta que cierres la app: tardaba demasiado y frenaba el terminal. Para probarla otra vez, apágala y enciéndela, o cámbiala.';

  @override
  String get highlightEdit => 'Cambiar';

  @override
  String get highlightEmpty => 'No se usa: no resaltaría nada.';

  @override
  String get highlightError => 'Errores (error, failed, denied…)';

  @override
  String get highlightIp => 'Direcciones IP';

  @override
  String get highlightMac => 'Direcciones MAC';

  @override
  String get highlightName => 'Nombre';

  @override
  String get highlightNewTitle => 'Nueva regla de resaltado';

  @override
  String get highlightOk => 'Bien (ok, success, done…)';

  @override
  String get highlightOn => 'Resaltar palabras y direcciones';

  @override
  String get highlightOnHelp =>
      'Solo al pintar, y solo en el texto que el programa deja sin color: no cambia lo que llega, lo que copias ni los registros. Nada en los editores, en less ni dentro de tmux, GNU Screen o Mosh.';

  @override
  String get highlightPattern => 'Qué resaltar';

  @override
  String get highlightPatternBad =>
      'No se lee como expresión regular, o no resaltaría nada.';

  @override
  String get highlightPatternBig =>
      'Es demasiado grande: pide demasiadas repeticiones.';

  @override
  String get highlightPatternHelp =>
      'Una palabra o una expresión regular. \\b marca el borde de una palabra.';

  @override
  String get highlightRemove => 'Quitar';

  @override
  String get highlightReset => 'Volver a las de la app';

  @override
  String get highlightTooBig =>
      'No se usa: es demasiado grande. Cámbiala para que pida menos repeticiones.';

  @override
  String highlightUnreadable(String message) {
    return 'No se usa: la app no sabe leer esta expresión regular ($message).';
  }

  @override
  String get highlightWarning => 'Avisos (warning, deprecated, timeout)';

  @override
  String get host => 'Host';

  @override
  String hostCountText(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts',
      one: '1 host',
      zero: 'ningún host',
    );
    return '$_temp0';
  }

  @override
  String hostInUse(String name) {
    return 'Otros hosts saltan por «$name»: cámbialos antes de eliminarlo.';
  }

  @override
  String get hostKey => 'Clave del host';

  @override
  String hostKeyOtherTypeBody(String where, String known, String offered) {
    return 'Vaelik conoce $where por su clave $known, pero ahora ofrece una $offered que no conoce. Puede que el servidor haya cambiado sus claves, o que otro equipo se haga pasar por él: confía en ella solo si sabes por qué ha cambiado.';
  }

  @override
  String hostKeyOtherTypeTitle(String label) {
    return 'Otra clave para $label';
  }

  @override
  String hostKeyUnknownBody(String where) {
    return 'Vaelik aún no conoce la clave de $where. Compara la huella con la que te dé quien administra el servidor antes de confiar en ella.';
  }

  @override
  String get hostKeys => 'Claves de host nuevas';

  @override
  String get hostNeedsName => 'El host necesita un nombre.';

  @override
  String get hosts => 'Hosts';

  @override
  String get hostsAll => 'Todos';

  @override
  String get hostsClearFilters => 'Quitar los filtros';

  @override
  String get hostsColAddress => 'Dirección';

  @override
  String get hostsColEnvironment => 'Entorno';

  @override
  String get hostsColLast => 'Última conexión';

  @override
  String get hostsColName => 'Nombre';

  @override
  String get hostsColSystem => 'Sistema';

  @override
  String get hostsFilters => 'Filtros';

  @override
  String get hostsHintConnect => 'conectar';

  @override
  String get hostsHintDrag =>
      'arrastra uno a la barra de pestañas para abrirlo ahí';

  @override
  String get hostsHintEdit => 'editar';

  @override
  String get hostsHintFavorite => 'favorito';

  @override
  String get hostsNoGroup => 'Sin grupo';

  @override
  String get hostsOpenNow => 'abierto ahora';

  @override
  String get hostsSearchHint =>
      'Busca por nombre, dirección, etiqueta o sistema';

  @override
  String get hostsSection => 'Hosts';

  @override
  String hostsSummary(int hosts, int groups) {
    String _temp0 = intl.Intl.pluralLogic(
      groups,
      locale: localeName,
      other: '$groups grupos',
      one: '1 grupo',
      zero: 'sin grupos',
    );
    return '$hosts · $_temp0';
  }

  @override
  String get hostsViewCards => 'Tarjetas';

  @override
  String get hostsViewList => 'Lista';

  @override
  String get howCsv =>
      'Un host por fila, con cabecera: la plantilla de Termius o columnas como nombre, host, puerto, usuario y grupo.';

  @override
  String get howMobaXterm =>
      'Sessions › Export all sessions to file: un archivo .mxtsessions';

  @override
  String get howPutty =>
      'Un .reg exportado del registro (reg export HKCU\\Software\\SimonTatham\\PuTTY\\Sessions putty.reg)';

  @override
  String get howSecureCrt => 'Tools › Export Settings…: un archivo .xml';

  @override
  String get howTabby => 'Su config.yaml, si no está en este equipo';

  @override
  String get identities => 'Identidades';

  @override
  String identitiesCount(int total, int used) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total identidades',
      one: '1 identidad',
    );
    return '$_temp0 · $used en uso';
  }

  @override
  String get identitiesIntro =>
      'Usuario, claves y agente con un nombre, para usarlos en varios hosts y grupos. Cambiar una identidad cambia todos los que la usan.';

  @override
  String get identitiesNoSecrets =>
      'Una identidad no lleva contraseñas ni frases de paso: se piden al conectar y, con el vault cifrado, ahí puedes guardarlas. De las claves que son archivos solo se lee aquí la parte pública (.pub).';

  @override
  String get identity => 'Identidad';

  @override
  String get identityEditorHint =>
      'Usuario, claves y agente con un nombre, para usarlos en varios hosts.';

  @override
  String identityKeyMissingHere(String user) {
    return '$user · falta su clave en este equipo';
  }

  @override
  String identityKeyUnusable(String user) {
    return '$user · su clave no se puede usar';
  }

  @override
  String get identityNeedsName => 'Ponle un nombre.';

  @override
  String get identityNewNote =>
      'Úsala desde el editor de un host o de un grupo, o con «Usar en…» en la lista de identidades.';

  @override
  String get identityNone => 'Ninguna';

  @override
  String get identityNoneNote => 'Aunque se herede una de más arriba';

  @override
  String identitySaveChanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Al guardar cambian los $count hosts que la usan.',
      one: 'Al guardar cambia el host que la usa.',
    );
    return '$_temp0 Un host que pone su propio usuario o sus claves mantiene los suyos.';
  }

  @override
  String identityUsedBy(String who) {
    return 'La usan: $who';
  }

  @override
  String get ignore => 'Ignorar';

  @override
  String get importAction => 'Importar';

  @override
  String get importAnything => 'Importar de otro programa o de ~/.ssh/config';

  @override
  String get importEllipsis => 'Importar…';

  @override
  String importFailed(String error) {
    return 'No se ha podido importar: $error';
  }

  @override
  String importFailedItem(String item, String error) {
    return 'No se ha podido importar «$item»: $error. No se ha traído nada.';
  }

  @override
  String importFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Hemos encontrado $count hosts en tu ~/.ssh/config.',
      one: 'Hemos encontrado 1 host en tu ~/.ssh/config.',
    );
    return '$_temp0';
  }

  @override
  String get importFromSshConfig => 'Importar de ~/.ssh/config';

  @override
  String get importHostsTitle => 'Importar hosts';

  @override
  String get importIntoGroup =>
      'Se guardan en el grupo «~/.ssh/config». Un host trae consigo los hosts por los que salta.';

  @override
  String get importIntro =>
      'Trae tus hosts de otro programa. Solo se leen: el original no cambia.';

  @override
  String get lookingForPrograms => 'Buscando programas en este equipo…';

  @override
  String get importKeepsFile =>
      'El fichero no se toca, y las claves se quedan donde están: Vaelik guarda la ruta, nunca la clave.';

  @override
  String get importKey => 'Importar una clave';

  @override
  String get importKeyAction => 'Importar…';

  @override
  String get importKeyIntro =>
      'Pega una clave privada o elige su archivo. Se guarda como un archivo nuevo en ~/.ssh; el original no cambia.';

  @override
  String get importKeyVaultIntro =>
      'Pega una clave privada o elige su archivo. Se guarda cifrada en el vault; el original no cambia.';

  @override
  String get importLater => 'Puedes importar más tarde desde la barra lateral.';

  @override
  String importN(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Importar $count hosts',
      one: 'Importar 1 host',
      zero: 'Importar',
    );
    return '$_temp0';
  }

  @override
  String get importNothing =>
      'No hay hosts nuevos en ~/.ssh/config (o no existe).';

  @override
  String get importReportCopied => 'Informe copiado';

  @override
  String get importScheme => 'Importar de iTerm2 o Ghostty…';

  @override
  String importSchemeDone(String name) {
    return '«$name» importado y puesto en el terminal.';
  }

  @override
  String get importSchemeFailed =>
      'Ese fichero no es un tema de iTerm2 (.itermcolors) ni de Ghostty.';

  @override
  String get importSchemeUnnamed => 'Importado';

  @override
  String get importTitle => 'Importar ~/.ssh/config';

  @override
  String get importingNow => 'Importando…';

  @override
  String inGroup(String name) {
    return 'en el grupo $name';
  }

  @override
  String inWhere(String where) {
    return 'en $where';
  }

  @override
  String get inheritAgain => 'Volver a heredar';

  @override
  String inheritsFrom(String group) {
    return 'La hereda de $group';
  }

  @override
  String get inputLost =>
      'No se ha enviado lo último que has escrito o pegado: ya hay demasiado texto esperando a que el programa lo lea.';

  @override
  String get inputNotSent => 'Lo que escribas ahora no se envía.';

  @override
  String get inside => 'Dentro de';

  @override
  String get installKeyAction => 'Subir a un servidor…';

  @override
  String installKeyAdded(String host) {
    return 'Clave añadida en $host';
  }

  @override
  String get installKeyCancelled =>
      'Cancelado. Si el servidor llegó a guardarla, la clave ya está puesta.';

  @override
  String installKeyFailed(String host) {
    return 'No se ha podido subir a $host';
  }

  @override
  String get installKeyIntro =>
      'Su parte pública se añade al ~/.ssh/authorized_keys del servidor, como hace ssh-copy-id. Entras una vez con lo que uses ahora.';

  @override
  String get installKeyNext =>
      'Para entrar con ella, elígela en el host o en su identidad.';

  @override
  String get installKeyNoHosts =>
      'Ningún host coincide. Escribe una dirección para usarla sin guardarla.';

  @override
  String get installKeySearch => 'Busca un host o escribe usuario@dirección';

  @override
  String installKeyTitle(String name) {
    return 'Subir $name a un servidor';
  }

  @override
  String installKeyToAddress(String address) {
    return 'Subir a $address';
  }

  @override
  String installKeyWasThere(String host) {
    return '$host ya tenía esta clave';
  }

  @override
  String installKeyWriteFailed(String error) {
    return 'El servidor no dejó escribir ~/.ssh/authorized_keys: $error';
  }

  @override
  String installingKey(String host) {
    return 'Añadiendo la clave en $host…';
  }

  @override
  String itemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count elementos',
      one: '1 elemento',
    );
    return '$_temp0';
  }

  @override
  String listingPartial(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Listado a medias: $count elementos',
      one: 'Listado a medias: 1 elemento',
    );
    return '$_temp0';
  }

  @override
  String listingSoFar(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count elementos por ahora…',
      one: '1 elemento por ahora…',
    );
    return '$_temp0';
  }

  @override
  String get listingStop => 'Parar';

  @override
  String get itsPort => 'Su puerto';

  @override
  String get jobCancelled => 'Cancelada';

  @override
  String get jobCounting => 'Contando…';

  @override
  String jobDone(String size) {
    return 'Hecho · $size';
  }

  @override
  String jobDoneUncopied(int count, String size) {
    return 'Hecho, con $count sin copiar · $size';
  }

  @override
  String get jobFailed => 'Ha fallado';

  @override
  String jobFolder(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'carpeta, $count ficheros',
      one: 'carpeta, 1 fichero',
    );
    return '$_temp0';
  }

  @override
  String jobIncomplete(String path) {
    return 'A medias en el servidor: $path';
  }

  @override
  String jobLost(String done, String total) {
    return 'Se cortó la conexión con $done de $total copiados';
  }

  @override
  String jobLostNoTab(String done, String total, String host) {
    return 'Se cortó con $done de $total; abre $host en SFTP para seguir';
  }

  @override
  String jobLostWaits(String done, String total) {
    return 'Se cortó la conexión con $done de $total; sigue al reconectar';
  }

  @override
  String jobManyNames(String name, int more) {
    return '$name y $more más';
  }

  @override
  String jobNoteNotKept(String path) {
    return 'Copiado, pero el destino no guarda los permisos o la fecha: $path';
  }

  @override
  String jobNoteSetAside(String path) {
    return 'El archivo anterior no se pudo borrar y sigue como $path';
  }

  @override
  String jobNoteStillPrivate(String path) {
    return 'Esta carpeta ya estaba y solo la abre su dueño: $path';
  }

  @override
  String jobPaused(String done, String total) {
    return 'En pausa · $done de $total';
  }

  @override
  String jobProgress(String done, String total) {
    return '$done de $total';
  }

  @override
  String jobQueued(String size) {
    return 'En cola · $size';
  }

  @override
  String get jobQueuedNoSize => 'En cola';

  @override
  String jobWaitsHost(String host) {
    return 'En cola: espera a otras copias de $host';
  }

  @override
  String get jobWaitsTurn => 'En cola: espera su turno';

  @override
  String jobSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ya estaban',
      one: '1 ya estaba',
    );
    return '$_temp0';
  }

  @override
  String jobUncopiedMore(String first, int count) {
    return '$first, y $count más';
  }

  @override
  String get jumpThrough => 'Saltar por, en orden';

  @override
  String jumpVia(String hosts) {
    return 'Saltando por $hosts';
  }

  @override
  String jumpsVia(String hosts) {
    return 'salta por $hosts';
  }

  @override
  String get forwardsAgent => 'reenvía el agente';

  @override
  String keepaliveEvery(int every, int lost) {
    return 'Cada $every s · perdida a los $lost s';
  }

  @override
  String get keepaliveLabel => 'Comprobar la conexión';

  @override
  String get keepaliveOff => 'Nunca';

  @override
  String keyAdded(String path) {
    return 'Guardada en $path.';
  }

  @override
  String get keyDamaged => 'Dañada: no se puede leer';

  @override
  String get keyBackspace => 'Retroceso';

  @override
  String get keyBefore => 'Antes';

  @override
  String get keyChangedBody =>
      'Puede ser una reinstalación del servidor o alguien interceptando la conexión. No se ha enviado ninguna contraseña ni clave.';

  @override
  String keyChangedDialogBody(String where) {
    return '$where se presenta con una clave distinta de la que tenías como buena. Puede que el servidor se haya reinstalado o haya cambiado de clave, pero también que alguien esté interceptando la conexión. No sigas sin comprobar la huella nueva con quien administra el servidor.';
  }

  @override
  String keyChangedTitle(String label) {
    return 'La clave de $label ha cambiado';
  }

  @override
  String get keyColumn => 'Clave';

  @override
  String get keyCommentLabel => 'Comentario';

  @override
  String get keyDelete => 'Supr';

  @override
  String keyDeleted(String name) {
    return '$name eliminada.';
  }

  @override
  String get keyExchange => 'Intercambio';

  @override
  String keyExported(String name, String path) {
    return '$name copiada a $path.';
  }

  @override
  String keyExportedExposed(String name, String path) {
    return '$name copiada a $path, pero otros usuarios de este equipo pueden leerla: ese disco no guarda los permisos.';
  }

  @override
  String get keyFailed => 'No se ha podido (más en «Detalles»).';

  @override
  String get keyFileTooBig =>
      'Ese archivo es demasiado grande para ser una clave.';

  @override
  String get keyInKnownHosts => 'en ~/.ssh/known_hosts';

  @override
  String get keyInVaelik => 'guardada en Vaelik';

  @override
  String get keyMissing => 'No está en este equipo';

  @override
  String keyMissingWarning(String path, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Los $count hosts que la usan no podrán usar esa clave hasta que la copies o cambies la ruta.',
      one: 'El host que la usa no podrá usar esa clave hasta que la copies o cambies la ruta.',
      zero: 'Cópiala o cambia la ruta antes de usarla.',
    );
    return '$path no está en este equipo. $_temp0';
  }

  @override
  String get keyNameInvalid =>
      'Ese nombre no vale para un archivo de clave: usa letras, números, «-», «_», «.» o «@».';

  @override
  String keyNameTaken(String name) {
    return 'Ya hay un archivo $name en ~/.ssh. Elige otro nombre.';
  }

  @override
  String get keyNoPublicHalf =>
      'Sin .pub al lado: su tipo se sabrá al conectar';

  @override
  String get keyNotOpenSsh =>
      'Esta clave no es de OpenSSH: su frase de paso se cambia con el programa que la hizo.';

  @override
  String get keyNotReadable =>
      'Eso no es una clave privada que Vaelik pueda leer (OpenSSH, PEM o PuTTY).';

  @override
  String keyNow(String algorithm) {
    return 'Ahora ($algorithm)';
  }

  @override
  String keyPassphraseChanged(String name) {
    return 'La frase de paso de $name ha cambiado.';
  }

  @override
  String get keyPassphraseEllipsis => 'Cambiar la frase de paso…';

  @override
  String get keyPassphraseEmpty =>
      'Vacía, la clave queda sin frase de paso: quien tenga el archivo podrá usarla.';

  @override
  String keyPassphraseTitle(String name) {
    return 'Frase de paso de $name';
  }

  @override
  String get keyPerHost => 'Una por host (lleva %h, %r…)';

  @override
  String keyProtected(String key) {
    return 'La clave $key está protegida.';
  }

  @override
  String get keyReceived => 'Recibida';

  @override
  String get keyRenameNote =>
      'Su .pub y su certificado van con ella, y los hosts, grupos e identidades que la usan pasan a nombrarla así.';

  @override
  String keyRenameTitle(String name) {
    return 'Renombrar $name';
  }

  @override
  String get keySaved => 'Guardada';

  @override
  String get keyType => 'Tipo';

  @override
  String get keyTypeEcdsa => 'Para servidores o normas que piden curvas NIST.';

  @override
  String get keyTypeEd25519 =>
      'La recomendada: corta, rápida, y la aceptan los servidores de los últimos diez años.';

  @override
  String get keyTypeRsa =>
      'Para servidores antiguos que no aceptan nada más nuevo. Tarda unos segundos en crearse.';

  @override
  String get keyTypeSecurityEcdsa =>
      'ECDSA P-256 en la llave: la tienen todas las llaves FIDO2.';

  @override
  String get keyTypeSecurityEd25519 =>
      'Ed25519 en la llave: la mejor opción si tu llave la tiene (casi todas desde 2020).';

  @override
  String keyUnsupported(String what) {
    return 'Esta clave está hecha o protegida con $what, que Vaelik no admite. Si es su cifrado, guárdala en el formato de OpenSSH con el programa que la hizo.';
  }

  @override
  String get keys => 'Claves';

  @override
  String get keysHelp =>
      'Una ruta por línea. Vaelik guarda la ruta, nunca la clave.';

  @override
  String get keysInOrder =>
      'Se prueban en este orden; arrastra para cambiarlo.';

  @override
  String get keysIntro =>
      'Las claves privadas de ~/.ssh. Se quedan ahí: el vault solo guarda qué clave usa cada host. Aquí puedes crear claves, traer las que tengas y subir la parte pública a un servidor.';

  @override
  String get kindDynamic => 'Dinámico (-D)';

  @override
  String get kindDynamicShort => 'Dinámico';

  @override
  String get kindLocal => 'Local (-L)';

  @override
  String get kindLocalShort => 'Local';

  @override
  String get kindRemote => 'Remoto (-R)';

  @override
  String get kindRemoteShort => 'Remoto';

  @override
  String get knownHosts => 'Hosts conocidos';

  @override
  String get knownHostsFileChanged =>
      'El fichero ha cambiado desde que se mostró. Vuelve a mirarlo antes de quitar nada.';

  @override
  String knownHostsIntro(String file) {
    return 'Las claves de servidor en las que confías. Al conectar se miran las de Vaelik y las de $file; las nuevas se guardan en Vaelik.';
  }

  @override
  String lanDynamicNote(String host) {
    return 'Es un proxy SOCKS sin contraseña: cualquiera de tu red podrá entrar por él en todo lo que alcanza $host mientras esté abierto.';
  }

  @override
  String get lanLocalNote =>
      'Cualquiera de tu red podrá usarlo mientras esté abierto.';

  @override
  String get lanRemoteNote =>
      'El servidor tiene que permitirlo (GatewayPorts en sshd); si no, escucha solo en sí mismo.';

  @override
  String get language => 'Idioma';

  @override
  String get languageSystem => 'Como el sistema';

  @override
  String get latency => 'Latencia';

  @override
  String latencyChecks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'las últimas $count comprobaciones',
      one: 'la última comprobación',
    );
    return '$_temp0';
  }

  @override
  String get latencyClick =>
      'Un clic abre los detalles de la conexión y su huella.';

  @override
  String latencyHigh(int ms, int times) {
    return '$ms ms: $times veces lo habitual';
  }

  @override
  String latencyHighLabel(int ms) {
    return 'Latencia alta: $ms ms';
  }

  @override
  String latencyLabel(int ms) {
    return 'Latencia: $ms ms';
  }

  @override
  String latencyUsual(int ms) {
    return 'habitual $ms ms';
  }

  @override
  String latencyWith(String host) {
    return 'Latencia con $host';
  }

  @override
  String get legacyHostKeys => 'Claves antiguas (ssh-rsa)';

  @override
  String get legacyHostKeysNote =>
      'Permite firmar con SHA-1 con la clave del servidor y con tus claves RSA. Solo hace falta en servidores antiguos, como los anteriores a OpenSSH 7.2. OpenSSH dejó de aceptarlo en la 8.8.';

  @override
  String get legacyHostKeysOff => 'No';

  @override
  String get legacyHostKeysOn => 'Permitir ssh-rsa con SHA-1';

  @override
  String get legendInheritAgain => 'vuelve a heredar';

  @override
  String get legendInherited => 'heredado';

  @override
  String get legendSetHere => 'cambiado aquí';

  @override
  String get library => 'Biblioteca';

  @override
  String get licenses => 'Licencias';

  @override
  String get lineHeight => 'Interlineado del terminal';

  @override
  String lineNumber(int line) {
    return 'línea $line';
  }

  @override
  String linesCount(int count) {
    return '$count líneas';
  }

  @override
  String linkLeadsElsewhere(String url) {
    return 'Cuidado: el texto dice otra cosa, pero lleva a $url';
  }

  @override
  String get linkSheetTitle => '¿Abrir este enlace?';

  @override
  String linkSheetMisleads(String text) {
    return 'Cuidado: el texto dice «$text», pero lleva a otro sitio.';
  }

  @override
  String get linkOpen => 'Abrir';

  @override
  String linkNotOpened(String scheme) {
    return 'Los enlaces «$scheme:» no se abren desde el terminal.';
  }

  @override
  String localSentence(String here, String dest, String host) {
    return 'Lo que conecte a $here llega a $dest como si saliera de $host.';
  }

  @override
  String get keepLocalTerminals => 'Conservar terminales locales al salir';

  @override
  String get keepLocalTerminalsHelp =>
      'Los terminales locales nuevos siguen en ejecución al salir de Vaelik y se recuperan al volver. Cerrar su pestaña o panel termina la sesión. Van en GNU Screen, que ocupa todo el terminal: lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.';

  @override
  String get keepLocalTerminalsMissing =>
      'Instala GNU Screen en este equipo para conservar los terminales locales.';

  @override
  String get localShell => 'Local';

  @override
  String get localTerminal => 'Terminal local';

  @override
  String get localUser => 'tu usuario local';

  @override
  String get logChipStopped => 'Registro detenido';

  @override
  String get logCommands => 'Comandos';

  @override
  String get logCopied => 'Copiado.';

  @override
  String get logCopyCommand => 'Copiar el comando elegido y su salida';

  @override
  String get logCopyLongCommand =>
      'La salida de este comando pasa de 8 MB y no se ha copiado nada. Puedes exportarla a un archivo.';

  @override
  String get logCopyLongText =>
      'El texto de esta sesión pasa de 8 MB y no se ha copiado nada. Puedes exportarlo a un archivo.';

  @override
  String get logCopyLongTitle => 'Es demasiado texto para copiarlo';

  @override
  String get logCopyText => 'Copiar como texto';

  @override
  String get logDelete => 'Borrar el registro…';

  @override
  String get logDeleteBody =>
      'Se borra lo que se vio en esta sesión y su entrada. No se puede deshacer.';

  @override
  String get logDeleteEntry => 'Borrar esta entrada…';

  @override
  String get logDeleteEntryBody =>
      'Se borra cuándo fue esta sesión y cuánto duró. No se puede deshacer.';

  @override
  String get logDeleteEntryTitle => '¿Borrar esta entrada?';

  @override
  String get logDeleteOpenBody =>
      'La sesión sigue abierta: deja de grabarse, y se borran lo grabado hasta ahora y su entrada. No se puede deshacer.';

  @override
  String get logDeleteOpenEntryBody =>
      'La sesión sigue abierta, pero no quedará en Registros. No se puede deshacer.';

  @override
  String get logDeleteTitle => '¿Borrar este registro?';

  @override
  String get logEditNote => 'Editar la nota';

  @override
  String get logEndedTooltip => 'El registro de esta conexión';

  @override
  String get logExportCast => 'Asciicast (.cast)';

  @override
  String get logExportCastHelp =>
      'Con tiempos y colores; se reproduce con asciinema.';

  @override
  String get logExportCastNamed => 'Exportar como asciicast (.cast)…';

  @override
  String get logExportNoText => 'Esta sesión no tiene texto.';

  @override
  String get logExportText => 'Texto (.txt)';

  @override
  String get logExportTextHelp => 'Lo que se vio, sin colores ni tiempos.';

  @override
  String get logExportTextNamed => 'Exportar como texto (.txt)…';

  @override
  String logExported(String path) {
    return 'Guardado en $path.';
  }

  @override
  String get logIncomplete =>
      'Se corta antes del final: Vaelik se cerró de golpe.';

  @override
  String get logMarkBack => 'Volvió la conexión';

  @override
  String get logMarkFull => 'Registro lleno';

  @override
  String get logMarkLost => 'Se cortó la conexión';

  @override
  String get logMarkOmitted => 'Salida omitida';

  @override
  String get logMarkPause => 'En pausa';

  @override
  String get logMenuEnded => 'El registro de esta conexión';

  @override
  String get logMenuNeverTyped => 'nunca lo que escribes';

  @override
  String get logMenuPaused => 'En pausa';

  @override
  String get logMenuPausedSub => 'Lo que sale ahora no se guarda';

  @override
  String logMenuSince(String time) {
    return 'Desde las $time';
  }

  @override
  String get logMenuTitle => 'Se guarda lo que sale en pantalla';

  @override
  String get logMoreActions => 'Más acciones';

  @override
  String get logNeverExpires => 'No caduca';

  @override
  String get logNoText =>
      'Toda esta sesión va dentro de un programa que ocupa todo el terminal, como tmux, GNU Screen o Mosh. Se puede reproducir, pero no deja texto: no sale en las búsquedas de Registros, no se exporta como texto y no tiene lista de comandos.';

  @override
  String get logNoteHelp => 'No caduca: se guarda hasta que lo quites.';

  @override
  String get logNoteHint => 'Por qué lo guardas (opcional)';

  @override
  String get logNoteTitle => 'Guardar este registro';

  @override
  String get logOmitted =>
      'Falta una parte: salió más deprisa de lo que se podía escribir.';

  @override
  String get logOpenThis => 'Abrir el registro de esta sesión';

  @override
  String get logOpening => 'Abriendo el registro…';

  @override
  String get logPause => 'Pausar el registro';

  @override
  String get logPauseHelp => 'Lo que salga mientras, no se guarda';

  @override
  String get logPausePlayback => 'Pausar';

  @override
  String logPausedFor(String duration) {
    return 'En pausa · $duration';
  }

  @override
  String logPausedTotal(String duration) {
    return '$duration en pausa';
  }

  @override
  String get logPlay => 'Reproducir';

  @override
  String get logPosition => 'Momento de la sesión';

  @override
  String get logReadOnly => 'Solo lectura';

  @override
  String get logRecordingTooltip => 'Se guarda lo que sale en pantalla';

  @override
  String get logResume => 'Seguir grabando';

  @override
  String get logResumeHelp =>
      'El registro guarda un hueco con lo que duró la pausa';

  @override
  String get logSaved => 'Guardado';

  @override
  String get logSaveWithNote => 'Guardar con una nota…';

  @override
  String get logSeeIt => 'Ver el registro';

  @override
  String logSpeed(String speed) {
    return 'Velocidad: $speed';
  }

  @override
  String get logStillRecording =>
      'Sigue grabando: lo de los últimos segundos aún no está aquí.';

  @override
  String get logStopAndDelete => 'Detener y borrar';

  @override
  String get logStopEverywhere =>
      'Activado en todos los hosts; se cambia en Ajustes';

  @override
  String get logStopFailed => 'El registro se detuvo';

  @override
  String get logStopFailedText =>
      'No se pudo seguir escribiendo. Falta lo que salió después.';

  @override
  String logStopFromGroup(String group) {
    return 'Lo hereda de $group; se cambia en su editor';
  }

  @override
  String get logStopEncryptingText =>
      'Se estaba cifrando el vault por primera vez. No hay grabación de esta sesión; la próxima sí se grabará.';

  @override
  String get logStopFull => 'El registro está lleno';

  @override
  String get logStopFullText =>
      'Llegó al máximo de una sesión. Falta lo que salió después.';

  @override
  String logStopHost(String host) {
    return 'No guardar registros de $host…';
  }

  @override
  String get logStopNotStarted => 'No se pudo empezar el registro';

  @override
  String get logStopNotStartedText => 'No hay grabación de esta sesión.';

  @override
  String get logStopOwn => 'Activado en este host; se cambia en su editor';

  @override
  String get logTab => 'Registro';

  @override
  String logTabTitle(String label, String when) {
    return '$label · $when';
  }

  @override
  String get logUnsave => 'Dejar de guardar';

  @override
  String get logUnsaveDeleted =>
      'El registro se ha borrado: pasaba de los límites de Ajustes.';

  @override
  String get logUnsaveDeletesAction => 'Dejar de guardar y borrar';

  @override
  String get logUnsaveDeletesBody =>
      'Pasa de los límites de Ajustes: si dejas de guardarlo, se borra ahora. No se puede deshacer.';

  @override
  String get logViewerEmpty => 'Abre un registro desde la página Registros.';

  @override
  String get logs => 'Registros';

  @override
  String get logsAll => 'Todas';

  @override
  String get logsAlsoHere => 'También en este equipo';

  @override
  String get logsAppQuit => 'Se cerró la app';

  @override
  String logsAppQuitAt(String time) {
    return 'Vaelik se cerró a las $time sin acabar la sesión. Esto es lo último que se guardó.';
  }

  @override
  String logsCommands(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count comandos',
      one: '1 comando',
    );
    return '$_temp0';
  }

  @override
  String get logsConnectAgain => 'Conectar otra vez';

  @override
  String logsBytesOf(String size, String max) {
    return '$size de $max';
  }

  @override
  String logsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count registros',
      one: '1 registro',
    );
    return '$_temp0';
  }

  @override
  String get logsCut => 'Se cortó';

  @override
  String logsCutAt(String time) {
    return 'La conexión se cortó a las $time. Esto es lo último que se vio.';
  }

  @override
  String get logsDeleteAll => 'Borrar todos los registros';

  @override
  String get logsDeleteAllAction => 'Borrar todos';

  @override
  String get logsDeleteAllEllipsis => 'Borrar todos…';

  @override
  String logsDeleteAllHelp(String count, String size) {
    return '$count y $size, también los guardados y las grabaciones que no aparecen en la lista. Las sesiones abiertas se conservan. No se puede deshacer.';
  }

  @override
  String get logsDeleteAllTitle => '¿Borrar todos los registros?';

  @override
  String get logsEmptyBody =>
      'Cada conexión deja aquí cuándo fue y cuánto duró. Para guardar también lo que se vio, activa el registro de sesión en un host, en un grupo o en Ajustes.';

  @override
  String get logsEmptyTitle => 'Aún no hay sesiones';

  @override
  String get logsEverywhere => 'Guardar el registro en todos los hosts';

  @override
  String get logsEverywhereHelp =>
      'Lo que sale en pantalla, con sus tiempos, para volver a verlo, buscar en él y exportarlo. Lo que pasa en tmux, GNU Screen o Mosh se puede reproducir, pero no buscar ni exportar como texto. Nunca lo que escribes: una contraseña que no se ve no queda; un cat .env, sí. Solo en este equipo.';

  @override
  String get logsExceptIn => 'Desactivado en:';

  @override
  String get logsFolder => 'Carpeta';

  @override
  String get logsGroup => 'grupo';

  @override
  String logsHitAt(String time) {
    return 'A los $time de la sesión';
  }

  @override
  String get logsHost => 'host';

  @override
  String get logsIncomplete => 'Incompleto';

  @override
  String get logsKeep => 'Borrar los registros pasados';

  @override
  String get logsKeepAlways => 'Nunca';

  @override
  String logsKeepDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'A los $days días',
      one: 'Al día',
    );
    return '$_temp0';
  }

  @override
  String get logsKeepHelp => 'Los guardados no caducan nunca.';

  @override
  String get logsLastCommands => 'Últimos comandos';

  @override
  String get logsLimitAction => 'Cambiar y borrar';

  @override
  String logsLimitBody(String size) {
    return 'Al cambiar el límite se borra lo que pasa de él: $size. Lo guardado se conserva. No se puede deshacer.';
  }

  @override
  String logsLimitTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '¿Borrar $count registros?',
      one: '¿Borrar 1 registro?',
    );
    return '$_temp0';
  }

  @override
  String get logsLive => 'Grabando';

  @override
  String get logsLocal => 'Locales';

  @override
  String get logsLocalHelp => 'Tu propio equipo. Por defecto no.';

  @override
  String get logsLocalTerminals => 'También los terminales locales';

  @override
  String logsMoreHits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'y $count más',
      one: 'y 1 más',
    );
    return '$_temp0';
  }

  @override
  String get logsNoLimit => 'Sin límite';

  @override
  String get logsNoRecording =>
      'Esta sesión no tiene registro: solo cuándo y cuánto duró.';

  @override
  String get logsNoneOff => 'Ningún host ni grupo lo desactiva.';

  @override
  String get logsNoneOn => 'Ningún host ni grupo lo activa por su cuenta.';

  @override
  String get logsNoText => 'Sin texto';

  @override
  String get logsNotRecorded => 'Sin registro';

  @override
  String get logsNotStarted => 'No se pudo grabar';

  @override
  String get logsNothing => 'Ninguna sesión con estos filtros.';

  @override
  String get logsNow => 'ahora';

  @override
  String get logsOnlyIn => 'Activado solo en:';

  @override
  String get logsOpen => 'Abrir el registro';

  @override
  String get logsOpenEntry => 'Abierta';

  @override
  String get logsOpenHere => 'Abrir aquí';

  @override
  String get logsRecorded => 'Con registro';

  @override
  String get logsSaved => 'Guardadas';

  @override
  String logsSavedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count guardados',
      one: '1 guardado',
    );
    return '$_temp0';
  }

  @override
  String get logsSearchHint => 'Busca en lo que se vio: comandos y salida';

  @override
  String get logsSearchNone => 'Nada en lo grabado.';

  @override
  String get logsSearchNote =>
      'Se busca en el texto de lo grabado. Las sesiones en tmux, GNU Screen o Mosh se pueden reproducir, pero no tienen texto. Las sesiones sin registro solo guardan cuándo y cuánto duraron.';

  @override
  String get logsSearching => 'Buscando…';

  @override
  String get logsSessionTitle => 'Registros de sesión';

  @override
  String logsKeptFor(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'se guardan $days días',
      one: 'se guardan 1 día',
    );
    return '$_temp0';
  }

  @override
  String get logsSettings => 'Ajustes de registros';

  @override
  String get logsSettingsEllipsis => 'Ajustes de registros…';

  @override
  String get logsSpace => 'Espacio máximo';

  @override
  String get logsSpaceHelp =>
      'Al llegar, se borran primero los más antiguos sin guardar.';

  @override
  String get logsToday => 'Hoy';

  @override
  String get logsUnencrypted =>
      'Se guardan sin cifrar, en una carpeta que solo puede leer tu usuario, porque el vault tampoco está cifrado. Cuando lo cifres, se cifrarán con él.';

  @override
  String get logsWhereNote =>
      'En el editor de cada host o grupo, «Registro de sesión» › Avanzado: se hereda como el resto, de los grupos al host.';

  @override
  String get logsYesterday => 'Ayer';

  @override
  String get lostInLog =>
      'Lo que se vio hasta ahora está en su registro, aunque cierres esta pestaña.';

  @override
  String lostKeptInTmux(String host) {
    return 'Tu sesión sigue en tmux en $host: al volver la encontrarás como estaba. Lo que escribas ahora no se envía.';
  }

  @override
  String lostNewShell(String host) {
    return 'Lo que escribas ahora no se envía. Al volver se abre un terminal nuevo: lo que corría en $host no sigue.';
  }

  @override
  String madeCompleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts completados',
      one: '1 host completado',
    );
    return '$_temp0';
  }

  @override
  String madeGroups(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count grupos, con sus ajustes',
      one: '1 grupo, con sus ajustes',
    );
    return '$_temp0';
  }

  @override
  String madeIdentities(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count identidades',
      one: '1 identidad',
    );
    return '$_temp0';
  }

  @override
  String madeKey(String path) {
    return 'Clave guardada en $path';
  }

  @override
  String madeKeyUsers(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ahora la usan $names',
      one: 'Ahora la usa $names',
    );
    return '$_temp0';
  }

  @override
  String madeKnownHosts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count claves de host de confianza, en Biblioteca › Hosts conocidos',
      one: '1 clave de host de confianza, en Biblioteca › Hosts conocidos',
    );
    return '$_temp0';
  }

  @override
  String madeSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts ya estaban de antes y conservan tus cambios',
      one: '1 host ya estaba de antes y conserva tus cambios',
    );
    return '$_temp0';
  }

  @override
  String madeSnippets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count snippets, en Biblioteca › Snippets',
      one: '1 snippet, en Biblioteca › Snippets',
    );
    return '$_temp0';
  }

  @override
  String madeTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count túneles, en Biblioteca › Túneles',
      one: '1 túnel, en Biblioteca › Túneles',
    );
    return '$_temp0';
  }

  @override
  String get makeKey => 'Crear la clave';

  @override
  String get makingKey => 'Creando…';

  @override
  String get manageSnippets => 'Gestionar snippets…';

  @override
  String get markerCertAuthority =>
      'Autoridad de certificados: confía en los hosts que firma';

  @override
  String get markerRevoked => 'Revocada: se rechaza siempre';

  @override
  String matchCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count coinciden',
      one: '1 coincide',
      zero: 'ninguna coincide',
    );
    return '$_temp0';
  }

  @override
  String matchesHost(String host) {
    return 'Coincide con $host';
  }

  @override
  String get maximizePane => 'Maximizar el panel';

  @override
  String get menuFile => 'Archivo';

  @override
  String get menuHelp => 'Ayuda';

  @override
  String get menuLockVault => 'Bloquear vault';

  @override
  String get menuPreferences => 'Ajustes…';

  @override
  String get menuView => 'Ver';

  @override
  String get menuWindow => 'Ventana';

  @override
  String milliseconds(int ms) {
    return '$ms ms';
  }

  @override
  String get minimumContrast => 'Contraste mínimo';

  @override
  String get minimumContrastHelp =>
      'Aclara u oscurece el texto del terminal que no se lee sobre su fondo.';

  @override
  String get missingAddress => 'Falta la dirección.';

  @override
  String get missingJump => 'Añade al menos un host por el que saltar.';

  @override
  String get missingProxy => 'Falta el servidor o el puerto del proxy.';

  @override
  String get missingProxyCommand => 'Falta el ProxyCommand.';

  @override
  String get missingSocket => 'Falta la ruta del socket del agente.';

  @override
  String get moreActions => 'Más acciones';

  @override
  String get moshFallbackNoClient =>
      'sin Mosh: falta mosh-client en este equipo (brew install mosh, o apt install mosh) · sigue por SSH';

  @override
  String get moshFallbackNoServer =>
      'sin Mosh: el servidor no tiene mosh-server · sigue por SSH';

  @override
  String get moshFallbackNoUdp =>
      'sin Mosh: no llega el UDP del servidor (un cortafuegos, o una red que no lo deja pasar) · sigue por SSH';

  @override
  String moshFallbackOther(String said) {
    return 'sin Mosh: $said · sigue por SSH';
  }

  @override
  String get moshFallbackWindows =>
      'sin Mosh: en Windows todavía no · sigue por SSH';

  @override
  String get moshNote =>
      'Hace falta mosh-server en el servidor y mosh-client en este equipo (macOS: brew install mosh; Linux: apt o dnf install mosh). El UDP va directo: los saltos solo sirven para arrancarlo. Si no llega, la sesión sigue por SSH, y en tmux si el servidor lo tiene. Mosh ocupa todo el terminal y solo trae lo que está a la vista: no se puede volver a lo que ya pasó, lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.';

  @override
  String get moshOff => 'Apagado: SSH';

  @override
  String get moshOn => 'Encendido: por Mosh cuando se pueda';

  @override
  String get moshServer => 'Servidor de Mosh';

  @override
  String get moshServerHelp =>
      'Dónde está mosh-server en el servidor, si no está en su PATH: /opt/homebrew/bin/mosh-server';

  @override
  String get moshTip =>
      'La sesión va por Mosh: sigue aunque cambies de red. No se puede volver a lo que ya pasó; lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado.';

  @override
  String get moveEarlier => 'Mover antes';

  @override
  String get moveLater => 'Mover después';

  @override
  String get moveToNewTab => 'Mover a una pestaña nueva';

  @override
  String movedToGroup(String host, String group) {
    return '$host está ahora en $group.';
  }

  @override
  String get name => 'Nombre';

  @override
  String nameAndMore(String name, int count) {
    return '$name y $count más';
  }

  @override
  String get nameNoSlash => 'Un nombre no puede llevar «/».';

  @override
  String namesAndMore(String names, int count) {
    return '$names y $count más';
  }

  @override
  String get netKnownHosts => 'no se ha podido leer known_hosts.';

  @override
  String get netLost => 'se ha perdido la conexión.';

  @override
  String netNoAnswer(int seconds) {
    return 'no responde ($seconds s sin respuesta).';
  }

  @override
  String get netNotFound => 'no se encuentra el host.';

  @override
  String get netOther => 'ha fallado la red (más en «Detalles»).';

  @override
  String netProxyCommand(String said) {
    return 'el ProxyCommand ha fallado: $said';
  }

  @override
  String get netRefused => 'conexión rechazada.';

  @override
  String get netTimeout => 'tiempo de espera agotado.';

  @override
  String get netUnreachable => 'no se llega al host.';

  @override
  String get netUnreachableMac =>
      'no se llega al host. Si está en tu red local, mira que Vaelik tenga permiso en Ajustes del Sistema › Privacidad y seguridad › Red local.';

  @override
  String get newEllipsis => 'Nuevo…';

  @override
  String get newFolder => 'Nueva carpeta';

  @override
  String get newGroup => 'Nuevo grupo';

  @override
  String get newGroupTitle => 'Nuevo grupo';

  @override
  String get newHost => 'Nuevo host';

  @override
  String get newHostHere => 'Nuevo host aquí';

  @override
  String get newHostTitle => 'Nuevo host';

  @override
  String get newIdentity => 'Nueva identidad';

  @override
  String get newIdentityEllipsis => 'Nueva identidad…';

  @override
  String get newKey => 'Nueva clave';

  @override
  String get newKeyAction => 'Nueva clave…';

  @override
  String newKeyWhere(String private, String public) {
    return 'Se guarda en $private (solo tú puedes leerla) y su parte pública en $public.';
  }

  @override
  String get newLocalTerminal => 'Terminal local nuevo';

  @override
  String get newPane => 'Panel nuevo';

  @override
  String get newPassphrase => 'Frase de paso nueva';

  @override
  String get newSnippet => 'Nuevo snippet';

  @override
  String get newSubgroup => 'Nuevo subgrupo';

  @override
  String get newTunnel => 'Nuevo túnel';

  @override
  String get newsConnectionBody =>
      'Si el servidor se va, se nota en segundos y la conexión vuelve sola; con la sesión persistente, vuelves al mismo terminal en tmux. Al conectar y al reconectar, el camino hasta el host, animado.';

  @override
  String get newsConnectionTitle => 'Conexión viva';

  @override
  String get newsEditorBody =>
      'Lo heredado se ve con borde discontinuo y de dónde viene; se cambia escribiendo encima, y ↺ vuelve a heredarlo. Lo avanzado, plegado. Igual en grupos, y la misma rejilla en identidades.';

  @override
  String get newsEditorTitle => 'Un editor de hosts más claro';

  @override
  String get newsEnvBody =>
      'Marca un grupo como Producción, Pruebas o con un nombre y color propios: sus pestañas y terminales lo dicen, para no escribir en el servidor equivocado.';

  @override
  String get newsEnvTitle => 'El entorno de cada servidor, a la vista';

  @override
  String get newsFavoritesBody =>
      'La estrella al pasar el ratón por un host: arriba en la barra, en el raíl, en la paleta y en el inicio, en el orden que les des.';

  @override
  String get newsFavoritesTitle => 'Favoritos';

  @override
  String newsFocusBody(String keys) {
    return 'La barra lateral se pliega en iconos o se oculta ($keys), sola al abrir una sesión si quieres, y oculta se asoma al dejar el ratón en el borde. Su ancho se cambia arrastrando el borde, y el terminal tiene más margen. Todo en Ajustes › General.';
  }

  @override
  String get newsFocusTitle => 'Más sitio para el terminal';

  @override
  String get newsFresh => 'nuevo';

  @override
  String get newsHopsBody =>
      'Con un bastion por medio, la tarjeta de la latencia dice cuánto tarda cada salto, para ver qué parte del camino va lenta.';

  @override
  String get newsHopsTitle => 'La latencia de cada salto';

  @override
  String get newsIdentitiesBody =>
      'Usuario, claves y agente con un nombre, para un grupo entero o varios hosts a la vez.';

  @override
  String get newsIdentitiesTitle => 'Identidades';

  @override
  String get newsImportBody =>
      'Hosts, grupos, identidades y túneles de Termius, PuTTY, KiTTY, MobaXterm, Tabby o SecureCRT, y hosts de un CSV, desde «…» › Importar… en la barra lateral. Las contraseñas no se traen.';

  @override
  String get newsImportTitle => 'Importar desde tu cliente anterior';

  @override
  String get newsKeysBody =>
      'Crea claves Ed25519, ECDSA o RSA, importa las tuyas, mira sus huellas y súbelas a un servidor sin salir de Vaelik, como ssh-copy-id.';

  @override
  String get newsKeysTitle => 'Claves';

  @override
  String get newsLatencyBody =>
      'La barra de estado dice cuánto tarda el servidor en responder, con una gráfica de las últimas comprobaciones; en ámbar si sube mucho sobre lo habitual. Al pasar el ratón, la ruta y el cifrado.';

  @override
  String get newsLatencyTitle => 'La latencia, siempre a la vista';

  @override
  String get newsLinesBody =>
      'Un host puede ser SSH, Telnet o un puerto serie de este equipo, para la consola de un switch o un router. «Puerto serie» en el inicio abre uno a mano. Telnet avisa de que no cifra.';

  @override
  String get newsLinesTitle => 'Telnet y puerto serie';

  @override
  String get newsLogoBody =>
      'Una V con las orejas de un lobo y el > de la consola: en el icono de la app y, dentro, en la bienvenida, el inicio, Acerca de y aquí, en los colores de tu tema. El lobo entero sale cuando aún no tienes hosts, mientras conectas y con el vault bloqueado.';

  @override
  String get newsLogoTitle => 'Logo nuevo';

  @override
  String newsLogsBody(String shortcut) {
    return 'Cada conexión deja su entrada en Registros ($shortcut): dónde, cuándo y cómo acabó. Donde lo actives (Ajustes › Registros, o en un grupo o un host), también lo que salió en pantalla, para buscar en él, volver a verlo comando a comando y exportarlo. Nunca lo que escribes; viene apagado mientras no vaya cifrado.';
  }

  @override
  String get newsLogsTitle => 'Registros de sesión';

  @override
  String get newsManyHostsBody =>
      'Un snippet en los hosts que elijas, cada uno en su panel; un snippet al conectar, heredable; y en SFTP, «Abrir con…»: lo editas aquí y se sube al guardarlo.';

  @override
  String get newsManyHostsTitle => 'Snippets en varios hosts';

  @override
  String get newsMoreThemesBody =>
      'Monitor, con letras verdes de verdad; Berenjena, con el terminal morado; Búnker, todo en un solo fósforo; Marino, verde sobre azul marino; y Catppuccin, Dracula y Tokyo Night para toda la ventana. En Ajustes › Apariencia.';

  @override
  String get newsMoreThemesTitle => 'Siete familias de temas más';

  @override
  String get newsMoshBody =>
      'En «Avanzado» de un host: la sesión sigue aunque cambies de red o duermas el portátil. Usa el mosh-client que tengas instalado, y si no llega el UDP, sigue por SSH.';

  @override
  String get newsMoshTitle => 'Mosh, si lo quieres';

  @override
  String newsPaletteBody(String shortcut) {
    return 'Todo lo que hace la ventana, tus hosts, snippets y los comandos que ya ejecutaste, a unas letras ($shortcut). El historial se queda en este equipo y nunca guarda contraseñas.';
  }

  @override
  String get newsPaletteTitle => 'Paleta de comandos e historial';

  @override
  String newsPanesBody(String split, String broadcast) {
    return 'Divide una pestaña ($split) o arrastra otra, o un host, sobre un terminal; escribe en varios paneles a la vez ($broadcast). Con exit, la pestaña se cierra sola.';
  }

  @override
  String newsPanesBody2(String keys) {
    return 'Arrastrar una pestaña sobre un terminal ya no mueve la ventana. El menú de cada panel lo mueve a su pestaña, lo intercambia o iguala tamaños ($keys); el panel nuevo ofrece las pestañas abiertas, cada panel tiene su nombre y el borde entre ellos se ve y se agarra.';
  }

  @override
  String get newsPanesTitle => 'Paneles y difusión';

  @override
  String get newsPanesTitle2 => 'Paneles sin adivinar';

  @override
  String newsSearchBody(String keys) {
    return '$keys abre la paleta con las pestañas abiertas, las conexiones recientes, los hosts, las acciones y lo que ya ejecutaste. Empieza por > para ver solo las acciones.';
  }

  @override
  String get newsSearchTitle => 'Un atajo para buscarlo todo';

  @override
  String get newsSecurityKeysBody =>
      'Claves en una YubiKey u otra llave FIDO2: se crean en «Nueva clave», y al conectar la app pide el toque y el PIN. Los certificados que caducan avisan la última semana.';

  @override
  String get newsSecurityKeysTitle => 'Llaves de seguridad';

  @override
  String newsSftpBody(String shortcut) {
    return 'Arrastra entre este equipo y el servidor, con cola, reanudación y lo que ya existe resuelto a tu manera ($shortcut).';
  }

  @override
  String get newsSftpTitle => 'SFTP de doble panel';

  @override
  String newsShortcutsBody(String keys) {
    return '$keys abre la lista de atajos, con búsqueda, y los botones dicen el suyo al pasar el ratón.';
  }

  @override
  String get newsShortcutsTitle => 'Todos los atajos, a mano';

  @override
  String newsSidebarBody(String keys) {
    return 'Todos los hosts están en Hosts ($keys), con filtros por entorno, etiqueta y sistema. La barra lateral se queda con lo de cada día: lo abierto, los favoritos y los recientes, con la Biblioteca en una fila; plegada en raíl, lo abierto cabe en un contador.';
  }

  @override
  String get newsSidebarTitle => 'Los hosts, en su página';

  @override
  String newsSnippetsBody(String shortcut) {
    return 'Comandos con variables a un atajo ($shortcut), y las claves en las que confías, con las de ~/.ssh/known_hosts.';
  }

  @override
  String get newsSnippetsTitle => 'Snippets y hosts conocidos';

  @override
  String get newsStartBody =>
      'La conexión rápida completa con tus hosts y las direcciones que ya usaste; debajo, las conexiones recientes con cuánto duraron y los túneles abiertos.';

  @override
  String get newsStartTitle => 'Un inicio para volver a lo de siempre';

  @override
  String get newsSuggestBody =>
      'Lo que sigue sale en gris, del historial de ese host, de tus snippets y de comandos comunes; → lo escribe. Todo en este equipo.';

  @override
  String get newsSuggestTitle => 'Sugerencias mientras escribes';

  @override
  String get newsSystemBody2 =>
      'Debian, Ubuntu, Fedora, Alpine y 22 sistemas más, con su logo del color de su entorno; macOS y Windows, con un icono propio. Para los que no lo dicen al conectar, como los de Tailscale SSH, «Averiguar el sistema» en su menú lee /etc/os-release; o en todos, desde Ajustes › General.';

  @override
  String get newsSystemTitle2 => 'El sistema de cada servidor, con su logo';

  @override
  String get newsTerminalBody =>
      'Copiar al seleccionar, pegar con clic derecho, errores y direcciones en color, atajos de Mac o de PC. Por host: la codificación (Latin-1, CP437…), el retroceso y sus propios colores.';

  @override
  String get newsTerminalTitle => 'El terminal a tu manera';

  @override
  String get newsThemesBody =>
      'Cinco temas en claro y oscuro, capas que se combinan, tamaño del texto, contraste mínimo y reducir movimiento.';

  @override
  String get newsThemesTitle => 'Temas y accesibilidad visual';

  @override
  String get newsTunnelsBody =>
      'Local, remoto y SOCKS5, que se abren al conectar; también proxy HTTP y SOCKS5 para llegar al servidor.';

  @override
  String get newsTunnelsTitle => 'Túneles guardados y proxy';

  @override
  String get newsWorkspacesBody =>
      'Guarda tus pestañas y paneles con un nombre y ábrelos otra vez, ya conectados, desde la biblioteca o la paleta.';

  @override
  String get newsWorkspacesTitle => 'Espacios de trabajo';

  @override
  String get next => 'Siguiente';

  @override
  String get no => 'No';

  @override
  String noAnswerFor(int seconds) {
    return 'Sin respuesta desde hace $seconds s.';
  }

  @override
  String get noGroup => 'Sin grupo';

  @override
  String get noGroupMatches => 'Ningún grupo coincide.';

  @override
  String get noHostsBody => 'Añade uno o tráelos de tu ~/⁠.ssh/⁠config.';

  @override
  String get noHostsTitle => 'Aún no tienes hosts';

  @override
  String get noIdentities => 'Aún no hay identidades';

  @override
  String get noIdentitiesBody =>
      'Una identidad junta un usuario, sus claves y el agente con un nombre («deploy en producción»). Ponla en un grupo y todos sus hosts entran igual; cámbiala una vez y cambian todos.';

  @override
  String get noIdentityInherited => 'Ningún grupo pone una';

  @override
  String get noIdentityNow => 'Sin identidad';

  @override
  String get noJumpsYet => 'Ninguno todavía.';

  @override
  String get noKeys => 'No hay claves en ~/.ssh';

  @override
  String get noKeysBody =>
      'Crea una con «Nueva clave…» o trae la que ya tengas con «Importar…».';

  @override
  String get noKeysYet =>
      'Sin claves: se prueban las habituales de ~/.ssh y las del agente.';

  @override
  String get noKnownHosts => 'Aún no confías en ninguna clave';

  @override
  String get noKnownHostsBody =>
      'Las claves de los servidores aparecen aquí cuando conectas y confías en ellas.';

  @override
  String noMatches(String filter) {
    return 'Nada coincide con «$filter»';
  }

  @override
  String get noParent => 'Ningún grupo';

  @override
  String get noPostQuantumNote =>
      'El servidor no ofrece un intercambio poscuántico (mlkem768x25519; OpenSSH lo trae desde la 10.0).';

  @override
  String noPublicKey(String name) {
    return '$name no tiene .pub y está cifrada: sin su frase de paso no se puede leer la parte pública.';
  }

  @override
  String get noResponse => 'sin respuesta';

  @override
  String get noResults => 'Ningún host coincide.';

  @override
  String get noSnippetMatches => 'Ningún snippet coincide';

  @override
  String get noSnippets => 'Aún no hay snippets';

  @override
  String noSnippetsBody(String braces) {
    return 'Un snippet es un comando guardado que envías a un terminal con un atajo. Lo que escribas entre $braces se pregunta al ejecutarlo.';
  }

  @override
  String get noSnippetsYet =>
      'Aún no hay snippets. Crea uno en Biblioteca › Snippets.';

  @override
  String get noTunnels => 'Aún no hay túneles';

  @override
  String get noTunnelsBody =>
      'Un túnel lleva un puerto de este equipo a un servicio que solo ve el servidor (una base de datos, un panel), o al revés. Crea uno o tráelos de tu ~/.ssh/config.';

  @override
  String get noWorkspaces => 'Aún no hay espacios de trabajo';

  @override
  String get noWorkspacesBody =>
      'Abre las pestañas y divide los paneles como los quieras, y guárdalos con «Guardar las pestañas abiertas…» (también en el menú de una pestaña y en la paleta de comandos).';

  @override
  String get notNow => 'Ahora no';

  @override
  String notResponding(String host) {
    return '$host no responde';
  }

  @override
  String get notSaved => 'sin guardar';

  @override
  String get notes => 'Notas';

  @override
  String nowIdentity(String identity) {
    return 'Ahora: $identity';
  }

  @override
  String nowIdentityFromGroup(String identity, String group) {
    return 'Ahora: $identity, del grupo $group';
  }

  @override
  String get nowNoIdentity => 'ahora: ninguna';

  @override
  String get offerOnlyTheseKeys => 'Ofrecer solo estas claves';

  @override
  String get offerOnlyTheseKeysNote =>
      'No probar las demás claves del agente (IdentitiesOnly). Útil si el servidor corta tras varios intentos.';

  @override
  String get ok => 'Aceptar';

  @override
  String get onConnect => 'Al conectar';

  @override
  String get onExit => 'Al salir del shell';

  @override
  String get onExitAlways => 'Cerrar siempre';

  @override
  String get onExitClean => 'Cerrar si sale bien';

  @override
  String get onExitHelp =>
      'Con exit o logout, el panel (o la pestaña, si es el último) se cierra solo. Si el programa acaba con un error, se queda abierto para que leas qué pasó, salvo con «Cerrar siempre». Una conexión que se corta nunca se cierra sola: sigue reconectando.';

  @override
  String get onExitNever => 'Dejarla abierta';

  @override
  String get onSecurityKey => 'En una llave de seguridad (FIDO2)';

  @override
  String get onSecurityKeyNote =>
      'Toca la llave cuando parpadee. El archivo no guarda ningún secreto: sin la llave no sirve, y nadie puede sacarla de ella.';

  @override
  String get onSend => 'Al enviar';

  @override
  String get onSessionHide => 'Oculta';

  @override
  String get onSessionKeep => 'Como esté';

  @override
  String get onSessionRail => 'En raíl';

  @override
  String get onThisComputer => 'En este equipo';

  @override
  String get onlyTheServer => 'Solo el servidor';

  @override
  String get onlyThisComputer => 'Solo este equipo';

  @override
  String get open => 'Abrir';

  @override
  String get openAction => 'Abrir';

  @override
  String openCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count abiertos',
      one: '1 abierto',
    );
    return '$_temp0';
  }

  @override
  String get openHosts => 'Abrir Hosts';

  @override
  String get openLocal => 'Abrir un terminal local';

  @override
  String openOnConnect(String host) {
    return 'Abrir al conectar a $host';
  }

  @override
  String get openOnConnectNote =>
      'Desde un terminal o un SFTP. Si el puerto está ocupado, la conexión sigue y el túnel avisa.';

  @override
  String get openOtherHere => 'Abrir otra cosa aquí…';

  @override
  String get openRemote => 'Abrir';

  @override
  String openRemoteFailed(String name, String reason) {
    return '$name: no se ha podido abrir. $reason';
  }

  @override
  String openRemoteFollowing(String name) {
    return '$name abierto aquí: se sube al servidor cada vez que lo guardes.';
  }

  @override
  String get openRemoteWith => 'Abrir con…';

  @override
  String get openSection => 'Abiertas';

  @override
  String get openSftp => 'Abrir SFTP';

  @override
  String openSshStillWarns(String command) {
    return 'Vaelik no modifica ~/.ssh/known_hosts: ssh seguirá avisando hasta que quites la clave vieja de allí ($command).';
  }

  @override
  String openTabsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pestañas abiertas',
      one: '1 pestaña abierta',
    );
    return '$_temp0';
  }

  @override
  String get openTunnels => 'Túneles abiertos';

  @override
  String get openRunsAction => 'Ejecutarlo';

  @override
  String openRunsBody(String type) {
    return 'Este ordenador ejecuta los archivos .$type al abrirlos, y lo que hace este lo decidió quien lo puso en el servidor. Ábrelo solo si te fías; para leerlo, usa «Abrir con…».';
  }

  @override
  String openRunsTitle(String name) {
    return '«$name» no se abre: se ejecuta';
  }

  @override
  String get openWithHelp =>
      'Un comando, como code, gedit o kate; se le pasa el archivo al final. Si la ruta lleva espacios, ponla entre comillas.';

  @override
  String get openWithHelpMac =>
      'El nombre de una app (TextEdit, Visual Studio Code) o un comando (/usr/local/bin/subl). Si la ruta de un comando lleva espacios, ponla entre comillas.';

  @override
  String get openWithProgram => 'Programa';

  @override
  String openWithTitle(String name) {
    return 'Abrir «$name» con';
  }

  @override
  String get optionAltBoth => 'Las dos';

  @override
  String get optionAltLeft => 'La izquierda';

  @override
  String get optionAltOff => 'Ninguna';

  @override
  String get optionAltRight => 'La derecha';

  @override
  String get optionAsAlt => 'Opción como Alt';

  @override
  String get optionAsAltHelp =>
      'La Opción que sea Alt envía Esc + tecla, como esperan emacs y readline; la otra sigue escribiendo símbolos como @ o €.';

  @override
  String get orAnAddress => 'o una dirección: usuario@host:puerto';

  @override
  String get orTypeAPath => 'o escribe una ruta: admite ~, %h, %r y %u';

  @override
  String ownUserWins(String user) {
    return 'Pone su propio usuario ($user), que seguirá mandando.';
  }

  @override
  String get paletteActions => 'Acciones';

  @override
  String get paletteBroadcast => 'Difusión en esta pestaña (encender o apagar)';

  @override
  String get paletteChoose => 'elegir';

  @override
  String get paletteClose => 'cerrar';

  @override
  String get paletteCloseOtherTabs => 'Cerrar las demás pestañas';

  @override
  String get paletteDo => 'hacer';

  @override
  String get paletteDuplicateTab => 'Duplicar la pestaña';

  @override
  String get paletteForget => 'quitar del historial';

  @override
  String get paletteHere => 'aquí';

  @override
  String get paletteHint =>
      'Busca un host, una pestaña, una acción o un comando que ya usaste…';

  @override
  String get paletteHistory => 'Historial';

  @override
  String get paletteHosts => 'Hosts';

  @override
  String get paletteLockVault => 'Bloquear vault';

  @override
  String get paletteNothing => 'Nada coincide.';

  @override
  String get paletteOnlyActions => 'solo acciones';

  @override
  String get paletteOpen => 'abrir';

  @override
  String get paletteRecent => 'Recientes';

  @override
  String get paletteRenameTab => 'Renombrar la pestaña…';

  @override
  String get paletteRun => 'ejecutar';

  @override
  String get paletteTabs => 'Pestañas abiertas';

  @override
  String get paletteTypeOnly => 'solo escribir';

  @override
  String get paneOpenTabs => 'Pestañas abiertas';

  @override
  String get paneOpenTabsNote => 'pasan a este panel';

  @override
  String get paneOptions => 'Opciones del panel';

  @override
  String get paneSearch => 'Busca una pestaña o un host';

  @override
  String get paneWhat => '¿Qué abres en este panel?';

  @override
  String get parityEven => 'Par';

  @override
  String get parityNone => 'Ninguna';

  @override
  String get parityOdd => 'Impar';

  @override
  String get partNote =>
      'Se copia con un nombre temporal (.part) y se renombra al terminar: si se corta, el fichero bueno no queda a medias y la copia se puede reanudar.';

  @override
  String get passphraseField => 'Frase';

  @override
  String get passphraseOptional => 'Frase de paso (opcional)';

  @override
  String get passphraseTitle => 'Frase de la clave';

  @override
  String get passphrasesDiffer => 'Las dos frases de paso no coinciden.';

  @override
  String get passwordTitle => 'Contraseña';

  @override
  String get passwordsNever =>
      'Las contraseñas no se traen nunca: Vaelik las pide al conectar.';

  @override
  String get paste => 'Pegar';

  @override
  String get pasteHasHidden =>
      'Lleva caracteres que no se ven, en ámbar: un terminal los obedece aunque no los enseñe.';

  @override
  String get pasteHiddenTitle => '¿Pegar con caracteres que no se ven?';

  @override
  String pasteInPanes(int total) {
    return 'Pegar en $total paneles';
  }

  @override
  String get pasteMultiBody =>
      'El texto contiene saltos de línea u otras secuencias que pueden ejecutar comandos al pegarlo.';

  @override
  String get pasteMultiTitle => '¿Pegar varias líneas?';

  @override
  String pasteOnlyHere(String name) {
    return 'Pegar solo en $name';
  }

  @override
  String pasteSendTo(String name) {
    return 'Enviar a: $name';
  }

  @override
  String get pause => 'Pausar';

  @override
  String get pauseAll => 'Pausar todo';

  @override
  String percent(int number) {
    return '$number %';
  }

  @override
  String permApplied(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Permisos cambiados en $count elementos',
      one: 'Permisos cambiados en 1 elemento',
    );
    return '$_temp0';
  }

  @override
  String permProgress(int done, int found) {
    return 'Cambiando permisos… $done de $found encontrados';
  }

  @override
  String get permStopped =>
      'Cancelado: puede que algunos permisos ya hayan cambiado.';

  @override
  String permBefore(String mode) {
    return 'Antes: $mode';
  }

  @override
  String get permEnter => 'Entrar';

  @override
  String get permExecute => 'Ejecutar';

  @override
  String get permGroup => 'Grupo';

  @override
  String get permOctal => 'En octal';

  @override
  String get permUnavailable => 'No se han podido leer los permisos actuales.';

  @override
  String get permLinkTarget => 'Los cambios se aplican al destino del enlace.';

  @override
  String get permSpecialNote =>
      'Tres dígitos conservan los bits especiales; cuatro los fijan en este elemento. Al aplicar recursivamente se conservan los bits especiales de cada hijo.';

  @override
  String get permOthers => 'Otros';

  @override
  String get permOwner => 'Propietario';

  @override
  String get permOwnerNote =>
      'El propietario y el grupo no se cambian desde aquí.';

  @override
  String get permRead => 'Leer';

  @override
  String get permRecursive => 'Aplicar también a lo que hay dentro';

  @override
  String get permRecursiveNote =>
      'A los ficheros solo se les deja «Ejecutar» si ya lo tenían.';

  @override
  String get permWrite => 'Escribir';

  @override
  String get permissionsEllipsis => 'Permisos…';

  @override
  String permissionsOf(String name) {
    return 'Permisos de $name';
  }

  @override
  String get persistentNote =>
      'tmux ocupa todo el terminal. Lo que escribes ahí no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.';

  @override
  String get persistentOff => 'No';

  @override
  String get persistentOn => 'Sí, recuperar con tmux al volver a abrir Vaelik';

  @override
  String get persistentSession => 'Sesión persistente';

  @override
  String get pickIdentity => 'Elige una identidad o «Ninguna».';

  @override
  String get pinField => 'PIN';

  @override
  String get pinSidebar => 'Dejar la barra abierta';

  @override
  String pixels(int size) {
    return '$size px';
  }

  @override
  String get policyAcceptNew => 'Aceptar nuevas';

  @override
  String get policyAsk => 'Preguntar';

  @override
  String get policyStrict => 'Estricta';

  @override
  String get port => 'Puerto';

  @override
  String portBusyNow(int port) {
    return 'El puerto $port está ocupado ahora.';
  }

  @override
  String get portHere => 'Puerto aquí';

  @override
  String portOnHost(String host) {
    return 'Puerto en $host';
  }

  @override
  String portNeedsAdminNow(int port) {
    return 'El puerto $port necesita permisos de administrador.';
  }

  @override
  String portNotAllowedNow(int port) {
    return 'El sistema no deja usar el puerto $port: está reservado o lo tiene otro programa.';
  }

  @override
  String get portRange => 'El puerto va de 1 a 65535.';

  @override
  String get postQuantum => 'poscuántico';

  @override
  String postQuantumKex(String kex) {
    return '$kex (poscuántico)';
  }

  @override
  String get postQuantumTip =>
      'Poscuántico: el intercambio de claves está pensado para que quien grabe hoy la conexión no pueda descifrarla más adelante con un ordenador cuántico.';

  @override
  String get pressEnterAtTheEnd => 'Pulsar Intro al final';

  @override
  String get pressEnterAtTheEndNote =>
      'Apágalo para dejar el comando escrito y revisarlo antes de ejecutarlo.';

  @override
  String get preview => 'Vista previa';

  @override
  String previewCannotImport(String protocol) {
    return '$protocol: aún no se puede usar';
  }

  @override
  String get previewChanges => 'Qué cambia al traerlo';

  @override
  String previewChangeOff(String warning) {
    return 'No afecta a lo marcado: $warning';
  }

  @override
  String get previewCompletes => 'se puede completar';

  @override
  String previewHostsOf(int selected, int total) {
    return '$selected de $total hosts';
  }

  @override
  String previewIdentities(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count identidades',
      one: '1 identidad',
    );
    return '$_temp0';
  }

  @override
  String get previewIncomplete => 'incompleto';

  @override
  String previewIntoExisting(String name) {
    return 'En «$name», el grupo de la importación anterior';
  }

  @override
  String get previewIntoGroup => 'Dentro del grupo';

  @override
  String get previewNoAddress => 'Sin dirección: no se puede importar';

  @override
  String get previewTrustTitle => 'Claves de host: revisar antes de confiar';

  @override
  String get previewTrustHelp =>
      'Selecciona solo las claves que hayas verificado. Esta confianza se aplica a todo el vault, incluso a hosts que no importes. Una autoridad o un patrón con comodines puede dar confianza a muchos servidores.';

  @override
  String previewKeyFound(String path) {
    return '→ $path · la misma clave pública';
  }

  @override
  String previewKeyMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'No está en ~/.ssh. Sin ella, los $count que la usan se quedan sin clave.',
      one: 'No está en ~/.ssh. Sin ella, quien la usa se queda sin clave.',
      zero: 'No está en ~/.ssh.',
    );
    return '$_temp0';
  }

  @override
  String get previewKeyReaches =>
      'Si algo de lo que ya trajiste la usaba y se quedó sin ella, también la usará, salvo que le hayas puesto otra clave o una identidad, a él o a su grupo.';

  @override
  String get previewKeys => 'Claves';

  @override
  String previewKnownHosts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts conocidos',
      one: '1 host conocido',
    );
    return '$_temp0';
  }

  @override
  String get previewLive => 'Los cambios se ven al momento en toda la ventana.';

  @override
  String previewNoPasswords(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'No se traen las $count contraseñas y frases de paso guardadas: Vaelik las pide al conectar.',
      one: 'No se trae la contraseña o frase de paso guardada: Vaelik la pide al conectar.',
    );
    return '$_temp0';
  }

  @override
  String previewSaveKey(String path) {
    return 'Guardarla en $path';
  }

  @override
  String previewShowAll(int count) {
    return 'Ver los $count';
  }

  @override
  String get previewKeyUnencrypted =>
      'No tiene frase de paso: el archivo quedará sin cifrar.';

  @override
  String previewSnippets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count snippets',
      one: '1 snippet',
    );
    return '$_temp0';
  }

  @override
  String previewSubtitle(int hosts, int groups) {
    String _temp0 = intl.Intl.pluralLogic(
      hosts,
      locale: localeName,
      other: '$hosts hosts',
      one: '1 host',
    );
    String _temp1 = intl.Intl.pluralLogic(
      groups,
      locale: localeName,
      other: ' en $groups grupos',
      one: ' en 1 grupo',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String previewTitle(String program) {
    return 'Importar de $program';
  }

  @override
  String previewTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count túneles',
      one: '1 túnel',
    );
    return '$_temp0';
  }

  @override
  String previewWarnings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count avisos',
      one: '1 aviso',
    );
    return '$_temp0';
  }

  @override
  String get privateKey => 'Clave privada';

  @override
  String promptOldRsa(String setting) {
    return 'La clave RSA no ha servido para entrar. Si el servidor es antiguo, puede que pida firmas SHA-1: se permiten en «Avanzado» del host, en «$setting».';
  }

  @override
  String get protection => 'Protección';

  @override
  String get protocol => 'Protocolo';

  @override
  String get protocolSerial => 'Puerto serie';

  @override
  String get proxy => 'Proxy';

  @override
  String get proxyHttpNote =>
      'Con un proxy HTTP, la petición CONNECT va sin cifrar: el proxy ve a qué host y puerto te conectas, pero no lo que pasa por SSH.';

  @override
  String proxyLoginBody(String proxy) {
    return '$proxy pide usuario y contraseña para dejarte pasar. No se guardan.';
  }

  @override
  String get proxyLoginTitle => 'El proxy pide entrar';

  @override
  String get proxyNone => 'Sin proxy';

  @override
  String get proxyNotWithCommand => 'Con ProxyCommand no se usa el proxy.';

  @override
  String get proxyRouteTitle => 'La ruta queda así';

  @override
  String get proxyServer => 'Servidor proxy';

  @override
  String get proxyUser => 'Usuario del proxy';

  @override
  String get proxyUserHelp =>
      'Opcional. La contraseña se pide al conectar y no se guarda.';

  @override
  String publicKeyCopied(String name) {
    return 'Clave pública de $name copiada.';
  }

  @override
  String get queueAllDone => 'Todo terminado';

  @override
  String queueFailed(int count) {
    return '$count con error';
  }

  @override
  String queuePaused(int count) {
    return '$count en pausa';
  }

  @override
  String queueQueued(int count) {
    return '$count en cola';
  }

  @override
  String queueRunning(int count) {
    return '$count en curso';
  }

  @override
  String queueUncopied(int count) {
    return '$count sin copiar';
  }

  @override
  String get quickConnectHint =>
      'usuario@servidor:puerto o el nombre de un host';

  @override
  String get quickConnectInvalid =>
      'Escribe una dirección como usuario@servidor:puerto.';

  @override
  String get quit => 'Salir';

  @override
  String quitBody(String what) {
    return 'Se corta: $what.';
  }

  @override
  String quitLosesEdits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count archivos remotos tienen cambios sin subir, que se pierden. Desbloquea el vault para subirlos o guardarlos.',
      one: '1 archivo remoto tiene cambios sin subir, que se pierden. Desbloquea el vault para subirlos o guardarlos.',
    );
    return '$_temp0';
  }

  @override
  String quitSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sesiones abiertas',
      one: '1 sesión abierta',
    );
    return '$_temp0';
  }

  @override
  String get quitTitle => '¿Salir de Vaelik?';

  @override
  String quitTransfers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transferencias en curso',
      one: '1 transferencia en curso',
    );
    return '$_temp0';
  }

  @override
  String quitTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count túneles abiertos',
      one: '1 túnel abierto',
    );
    return '$_temp0';
  }

  @override
  String get readFailedTitle => 'No se ha podido leer';

  @override
  String readFormat(String program) {
    return 'Es de $program, pero no está como se esperaba (más en «Detalles»).';
  }

  @override
  String get readNotRecognized =>
      'No se reconoce de qué programa es. Elige el que exporta PuTTY (.reg), MobaXterm (.mxtsessions), SecureCRT (.xml) o el config.yaml de Tabby.';

  @override
  String get readOsRelease => 'Leer /etc/os-release';

  @override
  String get readOsReleaseEverywhere =>
      'Leer /etc/os-release en todos los hosts';

  @override
  String get readOsReleaseEverywhereHelp =>
      'Para saber el sistema de los servidores que no lo dicen al conectar. Ejecuta un comando en cada uno; un host o un grupo puede apagarlo. Solo en este equipo.';

  @override
  String get readOsReleaseNote =>
      'Para afinar el sistema; ejecuta un comando en el servidor. Apagado, no se ejecuta nada.';

  @override
  String get readOsReleaseOff => 'No';

  @override
  String get readOsReleaseOn => 'Sí, al conectar';

  @override
  String get readTermius => 'Leer Termius';

  @override
  String get readTermiusKeychain =>
      'El sistema no dejó usar la clave de Termius del llavero. Vuelve a intentarlo y elige «Permitir».';

  @override
  String get readTermiusKeychainOther =>
      'No se ha podido leer la clave de Termius del llavero del sistema. Comprueba que está abierto y vuelve a intentarlo.';

  @override
  String get readTermiusKeychainWindows =>
      'No se ha podido leer la clave de Termius del Administrador de credenciales de Windows. Vuelve a intentarlo.';

  @override
  String get readTermiusNoKey =>
      'La clave de Termius no está en el llavero. Abre Termius una vez en este equipo y vuelve a intentarlo.';

  @override
  String get readTermiusNoSecretTool =>
      'Falta el programa secret-tool, con el que se lee la clave de Termius del llavero. Instala libsecret-tools (Debian, Ubuntu) o libsecret (Fedora, Arch) y vuelve a intentarlo.';

  @override
  String get readTermiusNotFound => 'No hay datos de Termius en este equipo.';

  @override
  String get readTermiusTooBig =>
      'Los datos de Termius superan lo que Vaelik puede leer de una vez. No se ha importado nada.';

  @override
  String get readTermiusWrongKey =>
      'La clave del llavero no abre los datos de Termius; puede que Termius haya cambiado su formato. No se ha importado nada.';

  @override
  String get readUnreadable =>
      'No se ha podido leer el archivo (más en «Detalles»).';

  @override
  String get readingFile => 'Leyendo el archivo…';

  @override
  String readingProgram(String program) {
    return 'Leyendo los datos de $program…';
  }

  @override
  String get readyBody => 'Estos atajos te llevan a casi todo:';

  @override
  String get readyTitle => 'Todo listo';

  @override
  String get receives => 'Recibe';

  @override
  String get recentConnections => 'Conexiones recientes';

  @override
  String get recentConnectionsHelp =>
      'Las conexiones que abres se guardan en este equipo (nunca en el vault) para volver a ellas desde la paleta. Los terminales locales no.';

  @override
  String get recentEmptyBody =>
      'Lo que abras saldrá aquí, con cuándo y cuánto duró, para volver con un clic.';

  @override
  String get recentEmptyTitle => 'Aún no te has conectado';

  @override
  String get reconnect => 'Reconectar';

  @override
  String get reconnectingEllipsis => 'Reconectando…';

  @override
  String reconnectingStage(String stage) {
    return 'Reconectando: $stage';
  }

  @override
  String get reduceMotion => 'Reducir movimiento';

  @override
  String get reimportNote =>
      'Si vuelves a importar, tus cambios se respetan: solo entra lo nuevo y se completa lo que llegó incompleto.';

  @override
  String get reload => 'Recargar';

  @override
  String get remoteChangedBody =>
      'Alguien lo cambió desde que lo abriste aquí. Si subes tu versión, lo que cambiaron se pierde; si cancelas, tu copia sigue aquí y se vuelve a preguntar al guardar.';

  @override
  String remoteChangedTitle(String name) {
    return '«$name» cambió en el servidor';
  }

  @override
  String get remoteChangedUpload => 'Subir el mío encima';

  @override
  String remoteEditConflict(String name) {
    return '$name: cambió en el servidor y el tuyo no se ha subido';
  }

  @override
  String remoteEditFailed(String name, String reason) {
    return '$name: no se pudo subir. $reason';
  }

  @override
  String remoteEditNotUploaded(String name) {
    return '$name: sin subir';
  }

  @override
  String get remoteEditStop => 'Dejar de subirlo';

  @override
  String remoteEditUploaded(String name, String time) {
    return '$name: subido a las $time';
  }

  @override
  String remoteEditUploading(String name) {
    return '$name: subiendo…';
  }

  @override
  String remoteEditWatching(String name) {
    return '$name: se sube al guardarlo';
  }

  @override
  String remoteSentence(String host, String port, String dest) {
    return 'Lo que se conecte en $host al puerto $port llega a $dest de este equipo.';
  }

  @override
  String get remove => 'Quitar';

  @override
  String get removeCertificate => 'Quitar el certificado';

  @override
  String get removeFavorite => 'Quitar de favoritos';

  @override
  String get removeKey => 'Quitar la clave';

  @override
  String replaceFileBody(String path) {
    return 'Ya hay un archivo en $path: se perderá lo que tiene.';
  }

  @override
  String replaceFileTitle(String name) {
    return '¿Reemplazar $name?';
  }

  @override
  String removeTag(String tag) {
    return 'Quitar $tag';
  }

  @override
  String get removeTheLine => 'Quitar la línea';

  @override
  String get rename => 'Renombrar';

  @override
  String get renameEllipsis => 'Renombrar…';

  @override
  String get renameTab => 'Renombrar…';

  @override
  String get renameTabHelp => 'Vacío para volver al nombre del host';

  @override
  String get renameTabTitle => 'Renombrar pestaña';

  @override
  String renameTitle(String name) {
    return 'Renombrar $name';
  }

  @override
  String get renameWorkspace => 'Renombrar el espacio de trabajo';

  @override
  String get reopenTab => 'Reabrir la pestaña cerrada';

  @override
  String get repeatPassphrase => 'Repítela';

  @override
  String replaceWorkspaceBody(String before, String after) {
    return 'Ahora guarda $before. Pasará a guardar las pestañas abiertas: $after. Esto no se puede deshacer.';
  }

  @override
  String replaceWorkspaceTitle(String name) {
    return '¿Reemplazar «$name»?';
  }

  @override
  String get reportCopied => 'Copiado. Pégalo en tu informe.';

  @override
  String get reportCore => 'núcleo';

  @override
  String reportCounts(
    int hosts,
    int groups,
    int tunnels,
    int identities,
    int snippets,
  ) {
    return 'Hosts: $hosts · grupos: $groups · túneles: $tunnels · identidades: $identities · snippets: $snippets';
  }

  @override
  String reportAgentForwards(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count hosts reenvían el agente SSH: sus servidores pueden usar tus claves mientras estás conectado.',
      one: '1 host reenvía el agente SSH: su servidor puede usar tus claves mientras estás conectado.',
    );
    return '$_temp0 Se cambia en cada host, en «Avanzado».';
  }

  @override
  String reportCreated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts nuevos',
      one: '1 host nuevo',
    );
    return '$_temp0';
  }

  @override
  String get reportErrors =>
      'Errores de esta sesión, por tipo y lugar del código:';

  @override
  String get reportHow =>
      'Pégalo en la issue junto con qué hacías, qué esperabas y qué pasó, como pide la guía de prueba.';

  @override
  String get reportNotEverything => 'No todo se ha podido traer:';

  @override
  String get reportProblem => 'Informar de un problema';

  @override
  String get reportProblemEllipsis => 'Informar de un problema…';

  @override
  String get reportProblemHint =>
      'Copia la versión y el sistema para pegarlos en tu informe.';

  @override
  String reportSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ya estaban importados y no se han tocado',
      one: '1 ya estaba importado y no se ha tocado',
    );
    return '$_temp0';
  }

  @override
  String get reportText => 'texto';

  @override
  String get reportTheme => 'Tema';

  @override
  String reportTitle(int count, String program) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts importados de $program',
      one: '1 host importado de $program',
      zero: 'Nada nuevo de $program',
    );
    return '$_temp0';
  }

  @override
  String reportTitleNoHosts(String program) {
    return 'Importado de $program';
  }

  @override
  String reportTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count túneles nuevos',
      one: '1 túnel nuevo',
    );
    return '$_temp0';
  }

  @override
  String get reportWhat =>
      'Esto es lo que se copia. No incluye hosts, direcciones, usuarios ni claves.';

  @override
  String get reportWhere => 'Están en el grupo «~/.ssh/config».';

  @override
  String reportWhere2(String group) {
    return 'Están en el grupo «$group» de la barra lateral, con sus subgrupos.';
  }

  @override
  String get resetTheme => 'Restablecer';

  @override
  String get restart => 'Reiniciar';

  @override
  String get restorePanes => 'Volver a los paneles';

  @override
  String get resume => 'Reanudar';

  @override
  String get retry => 'Reintentar';

  @override
  String retryIn(int attempt, int secs) {
    return 'Reintento $attempt en $secs s.';
  }

  @override
  String get retryNow => 'Reintentar ahora';

  @override
  String downForRetryIn(String away, int secs) {
    return 'Sin conexión desde hace $away. Reintento en $secs s.';
  }

  @override
  String get noConnection => 'Sin conexión.';

  @override
  String get searchGroups => 'Buscar grupos';

  @override
  String get seeTerminal => 'Ver el terminal';

  @override
  String serverSays(String label) {
    return '«$label» dice:';
  }

  @override
  String get unfoldReconnect => 'Ver los detalles de la reconexión';

  @override
  String get revealInExplorer => 'Mostrar en el Explorador';

  @override
  String get revealInFinder => 'Mostrar en el Finder';

  @override
  String get revealInFolder => 'Mostrar la carpeta';

  @override
  String get review => 'Revisar';

  @override
  String get reviewKey => 'Revisar la clave…';

  @override
  String get rightClickPaste => 'Pegar con clic derecho';

  @override
  String get rightClickPasteHelp =>
      'Como en PuTTY. El menú del terminal sigue con Ctrl y clic derecho.';

  @override
  String get route => 'Cómo llegar';

  @override
  String get routeDirect => 'Directo';

  @override
  String get routeJump => 'Saltando por otro host';

  @override
  String get routeStart => 'este equipo';

  @override
  String get runEllipsis => 'Ejecutar…';

  @override
  String get runIn => 'Ejecutar en…';

  @override
  String runOnHostsAction(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n hosts',
      one: '1 host',
      zero: 'ningún host',
    );
    return 'Ejecutar en $_temp0';
  }

  @override
  String get runOnHostsAll => 'Todos los mostrados';

  @override
  String get runOnHostsFilter =>
      'Filtrar por nombre, dirección, grupo o etiqueta';

  @override
  String runOnHostsMax(int max) {
    return 'Hasta $max a la vez.';
  }

  @override
  String get runOnHostsMenu => 'En varios hosts…';

  @override
  String get runOnHostsNone => 'Ninguno';

  @override
  String get runOnHostsNote =>
      'Cada host en su panel de una pestaña nueva, donde se ve su resultado. Los que ya están conectados no vuelven a iniciar sesión.';

  @override
  String get runOnHostsTelnet =>
      'No salen los hosts por Telnet: el comando caería en su inicio de sesión y quedaría en sus registros.';

  @override
  String runOnHostsTitle(String snippet) {
    return '«$snippet» en varios hosts';
  }

  @override
  String runSnippetBroadcast(int count) {
    return 'Va a los $count paneles que reciben la difusión';
  }

  @override
  String get runSnippetHint => 'Rellena lo que pregunta. No se guarda.';

  @override
  String runSnippetIn(String where) {
    return 'En $where';
  }

  @override
  String runSnippetTitle(String name) {
    return 'Ejecutar «$name»';
  }

  @override
  String get settingsNotSaved =>
      'No se han podido guardar los ajustes. Los cambios valen hasta que cierres Vaelik.';

  @override
  String get shrinkPane => 'Encoger el panel';

  @override
  String get sidebarNarrower => 'Más estrecha';

  @override
  String get sidebarWider => 'Más ancha';

  @override
  String snippetNotSentTo(String names) {
    return 'No se ha enviado a $names: su sesión no estaba lista o ha cambiado.';
  }

  @override
  String snippetQueuedNotSent(String name) {
    return 'No se ha enviado a $name el comando que esperaba a la conexión.';
  }

  @override
  String get snippetReviewHelp =>
      'Se enviará exactamente este texto. Revisa todas las líneas y el destino antes de continuar.';

  @override
  String get snippetStartupReview => 'Snippet al conectar';

  @override
  String get sameHost => 'el mismo host';

  @override
  String get sampleComment => 'comentario en gris';

  @override
  String get sampleError => 'error:';

  @override
  String get sampleErrorText => 'no se pudo leer .env';

  @override
  String get sampleWarning => 'aviso:';

  @override
  String get sampleWarningText => '2 migraciones pendientes';

  @override
  String get save => 'Guardar';

  @override
  String get saveAndConnect => 'Guardar y conectar';

  @override
  String get saveAndOpen => 'Guardar y abrir';

  @override
  String get saveAs => 'Guardar como';

  @override
  String get saveAsHost => 'Guardar como host…';

  @override
  String saveFailed(String error) {
    return 'No se ha podido guardar: $error';
  }

  @override
  String saveKeyFailed(String error) {
    return 'No se ha podido guardar la clave: $error';
  }

  @override
  String get saveOpenTabs => 'Guardar las pestañas abiertas…';

  @override
  String get saveTabsNeedsTabs => 'Abre alguna pestaña para poder guardarla.';

  @override
  String get saveWorkspaceIntro =>
      'Las pestañas de terminal y de archivos abiertas, con sus paneles. Al abrirlo, cada panel se conecta de nuevo.';

  @override
  String get saveWorkspaceTitle => 'Guardar como espacio de trabajo';

  @override
  String get savedHost => 'Host guardado';

  @override
  String get scrollback => 'Historial';

  @override
  String get scrollbackHelp => 'Para las pestañas nuevas.';

  @override
  String scrollbackLines(String lines) {
    return '$lines líneas';
  }

  @override
  String get search => 'Buscar';

  @override
  String get searchHosts => 'Buscar hosts';

  @override
  String get searchKeys => 'Buscar por nombre, huella o host';

  @override
  String get searchKnownHosts => 'Buscar un host, una huella…';

  @override
  String get sectionConnection => 'Conexión';

  @override
  String get sectionEnvironment => 'Entorno';

  @override
  String get sectionGeneral => 'General';

  @override
  String get sectionSystem => 'Sistema';

  @override
  String get securityKeyPill => 'Llave de seguridad';

  @override
  String securityKeyPinBody(String key) {
    return 'La clave $key pide el PIN de su llave.';
  }

  @override
  String get securityKeyPinMissing =>
      'Escribe el PIN de la llave: hace falta para una clave que lo pedirá cada vez.';

  @override
  String get securityKeyPinOptional => 'PIN de la llave (si tiene)';

  @override
  String get securityKeyPinTitle => 'PIN de la llave de seguridad';

  @override
  String seenFrom(String host) {
    return 'visto desde $host';
  }

  @override
  String get seenFromHere => 'visto desde este equipo';

  @override
  String get selectAll => 'Todos';

  @override
  String get selectAllText => 'Seleccionar todo';

  @override
  String selectedCount(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seleccionados ($size)',
      one: '1 seleccionado ($size)',
    );
    return '$_temp0';
  }

  @override
  String selectedCountOnly(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seleccionados',
      one: '1 seleccionado',
    );
    return '$_temp0';
  }

  @override
  String selectedOf(int selected, int total) {
    return '$selected de $total';
  }

  @override
  String get sendAction => 'Enviar';

  @override
  String sendToPanes(int count) {
    return 'Enviar a $count paneles';
  }

  @override
  String get separatePanes => 'Separar los paneles en pestañas';

  @override
  String get serialBaud => 'Velocidad';

  @override
  String get serialBaudMissing => 'Pon una velocidad.';

  @override
  String serialBaudUnit(int baud) {
    return '$baud baudios';
  }

  @override
  String get serialDataBits => 'Bits de datos';

  @override
  String get serialFlow => 'Control de flujo';

  @override
  String get serialLine => 'Velocidad y formato';

  @override
  String get serialOpenEllipsis => 'Abrir un puerto serie…';

  @override
  String get serialOpenNote =>
      'Para la consola de un router o un switch, con su cable: casi siempre 9600 baudios, 8N1.';

  @override
  String get serialOpenTitle => 'Abrir un puerto serie';

  @override
  String get serialParity => 'Paridad';

  @override
  String get serialPortMissing => 'Elige el puerto.';

  @override
  String get serialPortsNone => 'No hay ningún puerto serie conectado.';

  @override
  String get serialPortsTooltip => 'Los puertos de este equipo';

  @override
  String get serialSendBreak => 'Enviar un break por el puerto serie';

  @override
  String get serialStopBits => 'Bits de parada';

  @override
  String serialSummary(int baud, String frame, String flow) {
    return '$baud baudios, $frame, $flow';
  }

  @override
  String get serialSummaryNoFlow => 'sin control de flujo';

  @override
  String get sessionClosed => 'Sesión cerrada.';

  @override
  String sessionClosedCode(int code) {
    return 'Sesión cerrada (código $code).';
  }

  @override
  String sessionClosedSignal(String signal) {
    return 'Sesión terminada por la señal $signal.';
  }

  @override
  String get sessionLog => 'Registro de sesión';

  @override
  String get sessionLogNote =>
      'Nunca lo que escribes. Se ve y se busca en Registros. Lo que pasa en tmux, GNU Screen o Mosh se puede reproducir, pero no buscar ni exportar como texto.';

  @override
  String get sessionLogOff => 'No';

  @override
  String get sessionLogOn => 'Sí, lo que sale en pantalla';

  @override
  String get sessionResumed => 'sesión de tmux recuperada';

  @override
  String get setHereHint => 'Un clic lo cambia solo aquí';

  @override
  String setHereIdentitySays(String value) {
    return 'Cambiado aquí; la identidad dice $value';
  }

  @override
  String setHereWouldInherit(String value) {
    return 'Cambiado aquí; heredaría $value';
  }

  @override
  String get settings => 'Ajustes';

  @override
  String get settingsAppearance => 'Apariencia';

  @override
  String get settingsGeneral => 'General';

  @override
  String get settingsHighlight => 'Resaltado';

  @override
  String get settingsLogs => 'Registros';

  @override
  String get settingsMouse => 'Ratón';

  @override
  String get settingsShortcuts => 'Atajos';

  @override
  String get settingsTerminal => 'Terminal';

  @override
  String get settingsWindow => 'Ventana';

  @override
  String sftpConnected(String label) {
    return 'SFTP en $label';
  }

  @override
  String get sftpKeysApple =>
      'Intro abre · ⌘↑ sube · Tab cambia de lado · F2 renombra · ⌘⌫ elimina';

  @override
  String get sftpKeysOther =>
      'Intro abre · Retroceso sube · Tab cambia de lado · F2 renombra · Supr elimina';

  @override
  String sftpTabTitle(String label) {
    return 'SFTP · $label';
  }

  @override
  String get shape => 'Forma';

  @override
  String get shiftPrefix => 'Mayús+';

  @override
  String get shortcutAll => 'todos los atajos';

  @override
  String get shortcutConnectTyped => 'Conectar a lo escrito, en el inicio';

  @override
  String get shortcutCopyAcross => 'Copiar la selección al otro lado';

  @override
  String get shortcutFindNewer => 'Coincidencia siguiente, más abajo';

  @override
  String get shortcutFindOlder => 'Coincidencia anterior, más arriba';

  @override
  String get shortcutGoToPane => 'Ir al panel en esa dirección';

  @override
  String get shortcutGoToTab => 'Ir a la pestaña 1 a 8';

  @override
  String get shortcutHidden => 'Mostrar u ocultar los ocultos';

  @override
  String get shortcutHistoryEnds => 'Principio o final del historial';

  @override
  String get shortcutHistoryPage => 'Subir o bajar una página del historial';

  @override
  String get shortcutHosts => 'Todos los hosts, en su página';

  @override
  String get shortcutLastTab => 'Ir a la última pestaña';

  @override
  String get shortcutLocal => 'Abre un terminal local';

  @override
  String get shortcutMenu => 'Abrir el menú';

  @override
  String get shortcutNewHost => 'Crea un nuevo host';

  @override
  String get shortcutNextTab => 'Pestaña siguiente';

  @override
  String get shortcutPalette => 'Buscar en todo: hosts, pestañas y acciones';

  @override
  String get shortcutPermissions => 'Permisos';

  @override
  String get shortcutPreviousTab => 'Pestaña anterior';

  @override
  String get shortcutProfile => 'Atajos de';

  @override
  String get shortcutProfileHelp =>
      'Los de Mac van con ⌘ (en Windows y Linux, la tecla del sistema); los de PC, con Ctrl+Mayús.';

  @override
  String get shortcutProfileMac => 'Mac';

  @override
  String get shortcutProfilePc => 'PC';

  @override
  String get shortcutProfileSystem => 'Este equipo';

  @override
  String get shortcutRegions => 'Ir a la cabecera, el pie y la cola';

  @override
  String get shortcutSearch => 'Busca entre tus hosts';

  @override
  String get shortcutSettings => 'Abre los ajustes';

  @override
  String get shortcutSidebar => 'barra lateral';

  @override
  String get shortcutSwitchSide => 'Pasar al otro lado';

  @override
  String get shortcutTextBigger => 'Texto más grande en la pestaña';

  @override
  String get shortcutTextReset => 'Tamaño del texto de siempre';

  @override
  String get shortcutTextSmaller => 'Texto más pequeño en la pestaña';

  @override
  String get shortcutsForms => 'Editores y diálogos';

  @override
  String shortcutsNone(String query) {
    return 'Ningún atajo con «$query»';
  }

  @override
  String get shortcutsPanes => 'Paneles';

  @override
  String get shortcutsSearch => 'Buscar una acción o una tecla';

  @override
  String get shortcutsTabs => 'Pestañas';

  @override
  String get shortcutsTerminal => 'Terminal';

  @override
  String get shortcutsTitle => 'Atajos de teclado';

  @override
  String get shortcutsWindow => 'Ventana';

  @override
  String get showHiddenFiles => 'Mostrar los ocultos';

  @override
  String get showQueue => 'Ver la cola';

  @override
  String showRest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ver los $count restantes',
      one: 'Ver el que falta',
    );
    return '$_temp0';
  }

  @override
  String get showSidebar => 'Abrir la barra lateral';

  @override
  String get sidebarHelp =>
      'Se recuerda al cerrar Vaelik. Oculta, se asoma al dejar el ratón en el borde izquierdo de la ventana.';

  @override
  String get sidebarHidden => 'Oculta';

  @override
  String get sidebarOnSession => 'Con un terminal delante';

  @override
  String get sidebarOnSessionHelp =>
      'Con un terminal o un SFTP delante, la barra puede plegarse sola. En el inicio y en las páginas vuelve a como esté arriba.';

  @override
  String get sidebarOpen => 'Abierta';

  @override
  String get sidebarRail => 'Raíl';

  @override
  String get sidebarSearchHint => 'Buscar o conectar…';

  @override
  String get sidebarSetting => 'Barra lateral';

  @override
  String get sidebarWidth => 'Ancho de la barra';

  @override
  String get sidebarWidthHelp =>
      'Arrastra el borde de la barra para cambiarlo, entre 220 y 420 px. Un doble clic en el borde lo restablece.';

  @override
  String get skCannotVerify =>
      'la llave no sabe hacer claves que pidan siempre su PIN (le falta credProtect)';

  @override
  String get skLocked =>
      'la llave está bloqueada por demasiados PIN incorrectos: desconéctala y vuelve a conectarla';

  @override
  String get skNoAccess =>
      'Windows no deja a Vaelik hablar con la llave: usa el agente de OpenSSH de Windows (ssh-add) para las llaves de seguridad';

  @override
  String get skNoAccessLinux =>
      'Linux no deja a Vaelik abrir la llave: falta la regla de udev que da acceso a /dev/hidraw* (la instalan los paquetes libfido2 o u2f-udev)';

  @override
  String get skNoKey => 'no hay ninguna llave de seguridad conectada';

  @override
  String get skNotThisKey => 'la llave conectada no es la de esta clave';

  @override
  String get skNotTouched => 'no se tocó la llave a tiempo';

  @override
  String get skOther => 'la llave de seguridad ha fallado (más en «Detalles»)';

  @override
  String get skPinNotSet =>
      'la llave no tiene PIN: ponle uno con su programa y vuelve a probar';

  @override
  String get skPinRequired => 'la llave pide su PIN';

  @override
  String get skTooManyKeys =>
      'hay más de una llave de seguridad conectada: deja solo la de esta clave';

  @override
  String get skWrongPin => 'el PIN no es el de la llave';

  @override
  String get skipGuide => 'Saltar la guía';

  @override
  String snippetDeleted(String name) {
    return 'Snippet «$name» eliminado';
  }

  @override
  String get snippetEditorHint =>
      'Comandos que envías a un terminal; lo que va entre llaves se pregunta.';

  @override
  String get snippetNeedsCommand => 'Escribe el comando.';

  @override
  String get snippetNeedsName => 'Ponle un nombre.';

  @override
  String get snippetNoSecrets =>
      'El comando se guarda tal como está escrito. Lo que escribas al ejecutarlo no se guarda.';

  @override
  String snippetScriptExample(String open, String close) {
    return 'sudo systemctl restart ${open}servicio$close';
  }

  @override
  String get snippetSendAgain => 'Repetir ahí';

  @override
  String get snippetTypeOnlyNote => 'Se deja escrito, sin pulsar Intro.';

  @override
  String get snippetWithEnter => 'Con Intro al final.';

  @override
  String get snippets => 'Snippets';

  @override
  String snippetsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count snippets',
      one: '1 snippet',
    );
    return '$_temp0';
  }

  @override
  String get snippetsEllipsis => 'Snippets…';

  @override
  String snippetsHowToRun(String shortcut) {
    return 'En un terminal: $shortcut o el botón «Snippets» de la barra de estado. Con la difusión encendida, van a todos los paneles que reciben.';
  }

  @override
  String snippetsIntro(String braces) {
    return 'Comandos guardados que envías a un terminal con un atajo. Lo que va entre $braces se pregunta al ejecutarlo.';
  }

  @override
  String get sortByModified => 'Ordenar por fecha';

  @override
  String get sortByName => 'Ordenar por nombre';

  @override
  String get sortBySize => 'Ordenar por tamaño';

  @override
  String get splitDown => 'Dividir abajo';

  @override
  String get splitRight => 'Dividir a la derecha';

  @override
  String splitWith(String name) {
    return 'Dividir con $name';
  }

  @override
  String get splitWithNote => 'a la derecha del panel activo';

  @override
  String stageAuthenticating(String label, String hop) {
    return 'Autenticando en $label$hop…';
  }

  @override
  String stageConnecting(String label, String hop) {
    return 'Conectando con $label$hop…';
  }

  @override
  String stageOpeningSftp(String label) {
    return 'Abriendo SFTP en $label…';
  }

  @override
  String stageOpeningShell(String label) {
    return 'Abriendo el shell en $label…';
  }

  @override
  String stageTouchKey(String key) {
    return 'Toca la llave de seguridad ($key)…';
  }

  @override
  String get start => 'Empezar';

  @override
  String get startAction => 'Empezar';

  @override
  String get startColDuration => 'Duración';

  @override
  String get startHere => 'Empieza aquí';

  @override
  String get startShortcutHosts => 'todos los hosts';

  @override
  String get startShortcutLocal => 'terminal local';

  @override
  String get startShortcutNewHost => 'nuevo host';

  @override
  String get startShortcutSearch => 'buscar';

  @override
  String get startTitle => 'Inicio';

  @override
  String get starting => 'Arrancando…';

  @override
  String startupElsewhereBody(String folder) {
    return 'Otro Vaelik tiene abiertos estos datos (otra copia de la app, o una compilación de desarrollo). Ciérralo y vuelve a abrir este; no se ha cambiado nada en $folder.';
  }

  @override
  String startupErrorBody(String folder) {
    return 'Puede que los escribiera una versión más nueva de Vaelik, que la carpeta no tenga permisos o que el archivo esté dañado. No se ha borrado ni cambiado nada en $folder.';
  }

  @override
  String get startupErrorDetails => 'Detalles';

  @override
  String get startupErrorTitle => 'Vaelik no ha podido abrir sus datos';

  @override
  String startupNewerBody(String folder) {
    return 'Tus datos los guardó una versión más nueva de Vaelik. Vuelve a abrirlos con esa versión: no se ha borrado ni cambiado nada en $folder.';
  }

  @override
  String startupBeforeRenameBody(String folder) {
    return 'Estos datos los cifró OpenWard, el nombre de Vaelik hasta la 0.4, y Vaelik no los abre. Ábrelos con OpenWard y exporta una copia en JSON desde Ajustes → Seguridad (si el vault no tiene contraseña, pulsa antes allí «Crear contraseña y kit»). Después mueve a otro sitio todo lo que hay en $folder, menos settings.json, abre Vaelik y restaura la copia. No se ha borrado ni cambiado nada.';
  }

  @override
  String get startupNoFolderBody =>
      'Vaelik no ha podido encontrar ni crear la carpeta donde guarda sus datos. Puede que falten permisos en tu carpeta personal. No se ha borrado ni cambiado nada.';

  @override
  String get startupQuit => 'Salir';

  @override
  String get startupShowFolder => 'Mostrar la carpeta de datos';

  @override
  String get startupSnippet => 'Snippet al conectar';

  @override
  String get startupSnippetGone =>
      'Un snippet que ya no está, o que ahora pregunta algo';

  @override
  String get startupSnippetNone => 'Ninguno';

  @override
  String get startupSnippetNote =>
      'Se escribe en cada shell nuevo en cuanto está listo: al conectar y al reconectar, no al volver a una sesión persistente tal como estaba, ni en los hosts por Telnet, donde caería en el inicio de sesión. Solo los que no preguntan nada.';

  @override
  String get startupSnippetTelnet =>
      'Por Telnet no se escribe: caería en el inicio de sesión del equipo y quedaría en sus registros. Ejecútalo desde Snippets cuando hayas entrado.';

  @override
  String get state => 'Estado';

  @override
  String get statusConnected => 'Conectado';

  @override
  String get statusConnecting => 'Conectando';

  @override
  String statusError(String error) {
    return 'Error: $error';
  }

  @override
  String get statusFailed => 'Ha fallado la conexión';

  @override
  String get statusIdle => 'Sin conectar';

  @override
  String get statusKeyChanged => 'Clave de host cambiada';

  @override
  String get statusNotAnswering => 'Sin respuesta';

  @override
  String statusStalled(int seconds) {
    return 'Sin respuesta · $seconds s · comprobando…';
  }

  @override
  String get statusUnencrypted => 'Sin cifrar';

  @override
  String get stepAppearance => 'Apariencia';

  @override
  String get stepAuthenticating => 'autenticando…';

  @override
  String get stepConnecting => 'conectando…';

  @override
  String get stepImport => 'Importar';

  @override
  String get stepOpeningSftp => 'abriendo SFTP…';

  @override
  String get stepOpeningShell => 'abriendo el shell…';

  @override
  String get stepReady => 'Listo';

  @override
  String get stepTouchKey => 'toca la llave de seguridad…';

  @override
  String get stopAction => 'Detener';

  @override
  String swapWith(String name) {
    return 'Intercambiar con $name';
  }

  @override
  String get systemByBanner => 'Por el mensaje del servidor:';

  @override
  String get systemByOsRelease => 'Por /etc/os-release:';

  @override
  String get systemContrast => 'Alto contraste si lo pide el sistema';

  @override
  String get systemContrastHelp =>
      'Usa el tema Alto contraste mientras el sistema tenga activado el aumento de contraste.';

  @override
  String get systemContrastHelpAndroid =>
      'Usa el tema Alto contraste mientras el sistema tenga activado el aumento de contraste. En Android, desde la versión 14.';

  @override
  String get systemDetectAgain => 'Volver a deducirlo al conectar';

  @override
  String get systemIcon => 'Icono del sistema';

  @override
  String get systemManual => 'Elegido a mano';

  @override
  String systemNotTold(String name) {
    return '«$name» no dice su sistema al conectar.';
  }

  @override
  String get systemNotYet =>
      'Se sabrá al conectar, por el mensaje del servidor.';

  @override
  String systemOnNextConnection(String name) {
    return 'Se leerá al conectar a «$name».';
  }

  @override
  String systemStillUnknown(String name) {
    return '«$name» tampoco lo dice en /etc/os-release.';
  }

  @override
  String systemTold(String name, String system) {
    return '«$name» es $system.';
  }

  @override
  String get systemUnknown => 'Desconocido';

  @override
  String get systemUnknownYet => 'Aún sin saber';

  @override
  String get tabMenuHint =>
      'También puedes arrastrar la pestaña sobre un terminal para dividirlo, o a otro sitio de la barra para ordenarla.';

  @override
  String get tags => 'Etiquetas';

  @override
  String get telnetUnencrypted => 'Telnet, sin cifrar';

  @override
  String get telnetUnencryptedNote =>
      'Telnet no cifra nada: lo que escribes, contraseñas incluidas, viaja tal cual por la red. Para los equipos que no admiten SSH.';

  @override
  String get terminalAlwaysDark => 'Siempre oscuro';

  @override
  String get terminalAsTheme => 'Como el tema';

  @override
  String get terminalColors => 'Colores del terminal';

  @override
  String get terminalCursorLine => 'Línea del cursor';

  @override
  String get terminalFont => 'Fuente del terminal';

  @override
  String get terminalKeysFirst => 'Las teclas, para el terminal';

  @override
  String get terminalKeysFirstHelp =>
      'En un terminal, Ctrl+Tab, Ctrl+=, Ctrl+−, Ctrl+0, Ctrl+, y Ctrl+Alt+número llegan al programa. Los atajos con Ctrl+Mayús siguen siendo de la ventana.';

  @override
  String get terminalMenuHint =>
      'Arrastra aquí una pestaña o un host para abrirlo en una mitad de este panel.';

  @override
  String get terminalPadding => 'Margen del terminal';

  @override
  String get terminalPaddingHelp =>
      'Espacio alrededor del texto, en cada panel.';

  @override
  String get terminalScheme => 'Esquema propio';

  @override
  String get terminalSchemeApp => 'Los del tema de la app';

  @override
  String get terminalSchemeLabel => 'Colores del terminal';

  @override
  String get terminalSchemeNote =>
      'Otros colores para este host, sea cual sea el tema: para reconocer de un vistazo, por ejemplo, los de producción.';

  @override
  String terminalShortcuts(
    String find,
    String bigger,
    String smaller,
    String reset,
    String link,
  ) {
    return '$find busca en el terminal y su historial. $bigger y $smaller cambian el tamaño de la letra de la pestaña, y $reset lo devuelve. Con $link pulsado, un clic abre un enlace.';
  }

  @override
  String get termType => 'Tipo de terminal (TERM)';

  @override
  String get termiusBrings => 'Se trae';

  @override
  String get termiusBringsHosts =>
      'Hosts, también los de Telnet, y grupos anidados, con sus ajustes';

  @override
  String get termiusBringsIdentities => 'Identidades: usuario y clave';

  @override
  String get termiusBringsSnippets => 'Snippets, etiquetas y hosts conocidos';

  @override
  String get termiusBringsTunnels => 'Túneles y proxy';

  @override
  String get termiusIntro =>
      'Termius guarda tus hosts cifrados en este equipo, con la clave en el llavero. Para leerlos, el sistema te va a pedir permiso: con «Permitir» basta para esta vez.';

  @override
  String get termiusIntroLinux =>
      'Termius guarda tus hosts cifrados en este equipo, con la clave en el llavero del sistema. Si el llavero está cerrado, te pedirá su contraseña; si está abierto, la entrega sin preguntar. Vaelik solo la lee si pulsas «Continuar».';

  @override
  String get termiusIntroWindows =>
      'Termius guarda tus hosts cifrados en este equipo, con la clave en el Administrador de credenciales de Windows. Windows la entrega sin preguntar: Vaelik solo la lee si pulsas «Continuar».';

  @override
  String get termiusLeaves => 'No se trae';

  @override
  String get termiusLeavesChains => 'Saltos entre hosts: añádelos a mano';

  @override
  String get termiusLeavesKeys =>
      'Claves privadas: se busca la misma en ~/.ssh, o se guarda allí si lo pides';

  @override
  String get termiusLeavesPasswords => 'Contraseñas y frases de paso';

  @override
  String get termiusLeavesSerial =>
      'Hosts de puerto serie; los de Mosh entran como SSH';

  @override
  String get termiusReadOnly =>
      'Es una lectura sin cambios: Termius no se modifica y puede seguir abierto.';

  @override
  String get termiusTitle => 'Leer los datos de Termius';

  @override
  String get termiusUnofficial =>
      'No es una función de Termius: Vaelik entiende su formato, y una versión nueva de Termius puede cambiarlo. Si algo no se entiende, te decimos qué hosts llegan incompletos y podrás completarlos al volver a importar.';

  @override
  String get textSize => 'Tamaño del texto';

  @override
  String get textSizeHelp =>
      'De la interfaz, sobre el del sistema. El terminal tiene el suyo.';

  @override
  String get theHost => 'el host';

  @override
  String get theLocalNetwork => 'Toda la red local';

  @override
  String get theServerNetwork => 'La red del servidor';

  @override
  String get theme => 'Tema';

  @override
  String get themeDark => 'Oscuro';

  @override
  String get themeForDark => 'Tema en oscuro';

  @override
  String get themeForLight => 'Tema en claro';

  @override
  String get themeLight => 'Claro';

  @override
  String get themeSlotHiddenDark => 'Se verá cuando el sistema esté en oscuro.';

  @override
  String get themeSlotHiddenLight => 'Se verá cuando el sistema esté en claro.';

  @override
  String get themeSystem => 'Seguir al sistema';

  @override
  String get themeSystemContrast =>
      'Ahora ves Alto contraste porque lo pide el sistema. Puedes evitarlo más abajo, en Accesibilidad.';

  @override
  String themeVariant(String name, String variant) {
    return '$name ($variant)';
  }

  @override
  String get thisComputer => 'Este equipo';

  @override
  String timeLeft(String time) {
    return 'quedan $time';
  }

  @override
  String get tmuxMissing => 'sin tmux';

  @override
  String get tmuxMissingTip =>
      'tmux no está en este servidor: el terminal no sobrevive a un corte. Instálalo para tener la sesión persistente.';

  @override
  String get tmuxTip =>
      'El terminal está en tmux en el servidor: sigue tras un corte. La rueda recorre su historial; Mayús y arrastrar selecciona texto. Lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado.';

  @override
  String get tmuxUnknownTip =>
      'No se ha podido saber si tmux está en este servidor: el terminal no sobrevive a un corte. Al volver a conectar se pregunta otra vez.';

  @override
  String get toStart => 'Para empezar';

  @override
  String todayAt(String time) {
    return 'hoy $time';
  }

  @override
  String get toggleSidebar => 'Plegar o abrir la barra lateral';

  @override
  String get touchKeyNow => 'Toca la llave de seguridad…';

  @override
  String get transfers => 'Transferencias';

  @override
  String get tookToConnect => 'Tardó en conectar';

  @override
  String get trust => 'Confianza';

  @override
  String get trustAndConnect => 'Confiar y conectar';

  @override
  String trustCertified(String ca) {
    return 'certificada por la CA $ca';
  }

  @override
  String get trustKnown => 'conocida';

  @override
  String get trustNew => 'nueva, guardada ahora';

  @override
  String get trustNewKey => 'Confiar en la clave nueva';

  @override
  String get trustNewKeyEllipsis => 'Confiar en la clave nueva…';

  @override
  String trustedOn(String date) {
    return 'confiada el $date';
  }

  @override
  String get tryAgain => 'Reintentar';

  @override
  String get tryAnother => 'Probar otro';

  @override
  String get tunnelBadAddress => 'Esa dirección no existe en este equipo.';

  @override
  String get tunnelClosed => 'Detenido';

  @override
  String tunnelDeleted(String name) {
    return 'Túnel «$name» eliminado';
  }

  @override
  String tunnelDidNotOpen(String name, String why) {
    return 'No se abrió «$name» al conectar: $why';
  }

  @override
  String get tunnelEditorHint =>
      'Un puerto de este equipo que lleva a un servicio que solo ve el servidor, o al revés.';

  @override
  String get tunnelFailed => 'No se abrió';

  @override
  String tunnelForWhoReaches(String address) {
    return 'Para quien llegue a $address';
  }

  @override
  String get tunnelLost => 'Se cortó';

  @override
  String tunnelLostBody(String host) {
    return 'Se perdió la conexión con $host. Vuelve a abrirlo cuando haya conexión.';
  }

  @override
  String get tunnelNeedsDest => 'Falta el destino o su puerto.';

  @override
  String get tunnelNeedsHost => 'Elige el host por el que va.';

  @override
  String get tunnelNeedsName => 'Ponle un nombre.';

  @override
  String get tunnelOpen => 'Abierto';

  @override
  String tunnelOpenWith(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Abierto · $count conexiones',
      one: 'Abierto · 1 conexión',
    );
    return '$_temp0';
  }

  @override
  String get tunnelOpening => 'Abriendo…';

  @override
  String get tunnelOutOfFiles =>
      'Vaelik no puede tener abiertos más archivos ni conexiones: las que lleguen ahora esperan o se cortan. Cierra algo de lo que tienes abierto.';

  @override
  String tunnelPortBusy(int port) {
    return 'el puerto $port de este equipo está ocupado.';
  }

  @override
  String tunnelPortNeedsAdmin(int port) {
    return 'el puerto $port necesita permisos de administrador; usa uno por encima de 1023.';
  }

  @override
  String tunnelPortNotAllowed(int port) {
    return 'el sistema no deja usar el puerto $port: está reservado o lo tiene otro programa. Prueba con otro.';
  }

  @override
  String tunnelRefusedHere(String destination) {
    return 'Este equipo no pudo conectar con $destination.';
  }

  @override
  String tunnelRefusedNotAllowed(String host, String destination) {
    return '$host no dejó conectar con $destination (puede que no lo permita).';
  }

  @override
  String tunnelRefusedOther(String host, String destination) {
    return '$host no abrió la conexión con $destination.';
  }

  @override
  String tunnelRefusedTimes(int count, String when) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Fallaron $count conexiones; la última, $when.',
      one: 'Falló 1 conexión, $when.',
    );
    return '$_temp0';
  }

  @override
  String tunnelRefusedUnreachable(String host, String destination) {
    return '$host no pudo conectar con $destination.';
  }

  @override
  String tunnelRemotePortBusy(int port, String host) {
    return '$host no abrió el puerto $port (en uso o no permitido).';
  }

  @override
  String get tunnelType => 'Tipo';

  @override
  String tunnelVia(String host) {
    return 'por $host';
  }

  @override
  String get tunnelWaiting => 'Esperando al host';

  @override
  String tunnelWaitingBody(String host) {
    return 'Se cortó, y entrar en $host pide algo que solo puedes responder tú. Se abrirá cuando conectes con el host, o ábrelo ahora.';
  }

  @override
  String get tunnels => 'Túneles';

  @override
  String tunnelsCount(int total, int open) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total túneles',
      one: '1 túnel',
    );
    String _temp1 = intl.Intl.pluralLogic(
      open,
      locale: localeName,
      other: '$open abiertos',
      one: '1 abierto',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get tunnelsIntro =>
      'Reenvíos de puertos guardados, cada uno con un host. Se abren a mano o al conectar al host, por la misma conexión que el terminal.';

  @override
  String get tunnelsKeepConnection =>
      'Un túnel abierto mantiene la conexión con su host aunque cierres la pestaña. Se cierra al cerrarlo aquí o al salir de Vaelik.';

  @override
  String tunnelsOf(String host) {
    return 'Túneles de $host';
  }

  @override
  String tunnelsOpenCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count túneles abiertos',
      one: '1 túnel abierto',
    );
    return '$_temp0';
  }

  @override
  String get tunnelsStayOpen =>
      'Siguen abiertos si cierras esta pestaña. Todos en Biblioteca › Túneles.';

  @override
  String twoNames(String a, String b) {
    return '$a y $b';
  }

  @override
  String get typeAndFingerprint => 'Tipo y huella';

  @override
  String get typeOnly => 'Solo escribe';

  @override
  String get uiColors => 'Colores de la interfaz';

  @override
  String get uiFont => 'Fuente de la interfaz';

  @override
  String uncopiedAndMore(int count) {
    return 'Y $count más.';
  }

  @override
  String get uncopiedHint =>
      'El resto está copiado. Si arreglas alguno, copia otra vez lo que falte.';

  @override
  String get uncopiedShow => 'Ver cuáles';

  @override
  String uncopiedTitle(String name) {
    return 'Sin copiar de «$name»';
  }

  @override
  String get undo => 'Deshacer';

  @override
  String get unknownKeyType => 'Tipo desconocido';

  @override
  String unreadableItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count elementos los guardó una versión más nueva de Vaelik: no se ven aquí, pero siguen en tus datos tal cual.',
      one: 'Un elemento lo guardó una versión más nueva de Vaelik: no se ve aquí, pero sigue en tus datos tal cual.',
    );
    return '$_temp0';
  }

  @override
  String get unsavedEditsBody =>
      'Al cerrar se borra la copia de este ordenador, y con ella los cambios que el servidor no tiene.';

  @override
  String get unsavedEditsKeep => 'Guardar en otra carpeta…';

  @override
  String unsavedEditsKeepFailed(String reason) {
    return 'No se han podido guardar: $reason';
  }

  @override
  String unsavedEditsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count archivos tienen cambios sin subir',
      one: '1 archivo tiene cambios sin subir',
    );
    return '$_temp0';
  }

  @override
  String get unsavedEditsUpload => 'Subir ahora';

  @override
  String get upOneLevel => 'Subir un nivel';

  @override
  String get updateWithOpenTabs => 'Cambiar por las pestañas abiertas';

  @override
  String get upload => 'Subida';

  @override
  String uploadToArrow(String where) {
    return 'Subir a $where →';
  }

  @override
  String uploadToHost(String host) {
    return 'Subir a $host';
  }

  @override
  String get useIdentityHint =>
      'Marca grupos o hosts. Un grupo la pasa a todos sus hosts, también a los que añadas después.';

  @override
  String useIdentityOn(String name) {
    return 'Usar «$name» en…';
  }

  @override
  String useIdentitySummary(int changed, int using) {
    String _temp0 = intl.Intl.pluralLogic(
      changed,
      locale: localeName,
      other: 'Cambian $changed hosts',
      one: 'Cambia 1 host',
      zero: 'No cambia ningún host',
    );
    String _temp1 = intl.Intl.pluralLogic(
      using,
      locale: localeName,
      other: 'la usarán $using',
      one: 'la usará 1',
      zero: 'no la usará ninguno',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get useOn => 'Usar en…';

  @override
  String usePort(int port) {
    return 'Usar el $port';
  }

  @override
  String get usedBy => 'La usan';

  @override
  String get usedByNobody => 'Nadie la usa todavía';

  @override
  String usedNotSaved(String ago) {
    return 'ya te conectaste, sin guardar · $ago';
  }

  @override
  String get user => 'Usuario';

  @override
  String get usualKeys => 'las habituales';

  @override
  String get variantDark => 'oscuro';

  @override
  String get variantLight => 'claro';

  @override
  String get verificationTitle => 'Verificación';

  @override
  String get verifyRequired => 'Pedir el PIN cada vez que se use';

  @override
  String get verifyRequiredNote =>
      'Lo exigirá la propia llave. Las claves que hiciste así con la versión 0.4.0-beta.7 o una anterior solo lo llevan escrito en su archivo: hazlas de nuevo.';

  @override
  String via(String hops) {
    return 'vía $hops';
  }

  @override
  String get waitingAnswer => 'Esperando respuesta…';

  @override
  String get waitingForYou => 'Espera tu respuesta';

  @override
  String warnAgentForward(String host) {
    return '$host reenviaba el agente SSH, con el que ese servidor puede usar tus claves mientras estás conectado; no se ha traído, para no hacerlo porque lo diga el archivo de otro programa.';
  }

  @override
  String warnBadValue(String subject, String at, String detail) {
    return 'Valor no válido en $subject$at: $detail.';
  }

  @override
  String warnBrokenTunnel(String tunnel) {
    return 'El túnel $tunnel no se ha traído: le falta el destino o el puerto, o no se ha podido leer entero.';
  }

  @override
  String warnDenied(String file) {
    return 'No hay permiso para leer $file.';
  }

  @override
  String warnFeature(String host, String feature) {
    return '$host: no se ha traído $feature.';
  }

  @override
  String warnFeatureGeneral(String feature) {
    return 'No se ha traído $feature.';
  }

  @override
  String warnGroupCycle(String group) {
    return 'El grupo $group estaba dentro de sí mismo: queda en el primer nivel.';
  }

  @override
  String get warnHostChain =>
      'Los saltos entre hosts de Termius no se han traído: añádelos a mano en cada host.';

  @override
  String warnIncludeTooDeep(String at) {
    return 'Include anidado demasiado hondo, en bucle o con demasiados archivos$at.';
  }

  @override
  String warnIncomplete(String host) {
    return '$host: parte de sus datos no se ha podido leer y llega incompleto. Revisa su puerto, usuario y clave.';
  }

  @override
  String warnJumpItself(String alias) {
    return '$alias salta a través de sí mismo: se guarda sin ese salto.';
  }

  @override
  String warnJumpLossy(String alias, String jump) {
    return '$alias salta por $jump, que no es un host importado: se guarda como dirección, sin sus claves ni su ruta.';
  }

  @override
  String warnMatch(String at) {
    return 'Bloque Match$at: Vaelik no lo evalúa y sus líneas se han saltado.';
  }

  @override
  String warnMosh(String host) {
    return '$host usaba Mosh: se conectará por SSH.';
  }

  @override
  String warnOpenTunnel(String tunnel, String address) {
    return 'El túnel $tunnel escuchaba en $address, abierto a otros equipos; llega cerrado a la red, para no abrirlo porque lo diga el archivo de otro programa. Si confías en él, ábrelo en «Quién puede usarlo».';
  }

  @override
  String warnPartlyUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count elementos de los datos no se han podido leer.',
      one: 'Un elemento de los datos no se ha podido leer.',
    );
    return '$_temp0';
  }

  @override
  String warnProxyCommand(String host, String command) {
    return '$host usaba un ProxyCommand, que ejecuta un programa en este equipo; no se ha importado para no ejecutar lo que dice el archivo de otro programa. Si confías en él, ponlo en el host a mano: $command';
  }

  @override
  String warnShared(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count elementos compartidos de un equipo no se pueden leer en este ordenador.',
      one: '1 elemento compartido de un equipo no se puede leer en este ordenador.',
    );
    return '$_temp0';
  }

  @override
  String warnStartupCommand(String host) {
    return '$host ejecutaba un comando al conectar; Vaelik aún no lo hace solo.';
  }

  @override
  String warnStricter(String at) {
    return 'StrictHostKeyChecking no$at: se importa como «aceptar nuevas»; una clave que cambia nunca se acepta sin preguntar.';
  }

  @override
  String warnTunnelAutostart(String tunnel) {
    return 'El túnel $tunnel se iniciaba automáticamente. Queda detenido hasta que lo inicies. Revisa su dirección y destino antes de activar el inicio automático.';
  }

  @override
  String warnUnreadable(String file) {
    return 'No se ha podido leer $file.';
  }

  @override
  String warnUnsupported(String subject, String at) {
    return '$subject: no se importa$at.';
  }

  @override
  String warnValue(String host, String field, String value) {
    return '$host: no se ha traído $field, porque «$value» no es un valor válido.';
  }

  @override
  String warnFolderLeftOut(String folder) {
    return 'La carpeta «$folder» se ha dejado fuera: su nombre es muy largo o está dentro de demasiadas. Lo que tenía queda en la de encima.';
  }

  @override
  String get valueAddress => 'la dirección';

  @override
  String get valueDataBits => 'el número de bits de datos';

  @override
  String get valueFlowControl => 'el control de flujo';

  @override
  String get valueForwarding => 'un reenvío de puertos';

  @override
  String get valueParity => 'la paridad';

  @override
  String get valuePort => 'el puerto';

  @override
  String get valueSpeed => 'la velocidad';

  @override
  String get valueStopBits => 'el número de bits de parada';

  @override
  String get welcomeNoConfig =>
      'No hemos encontrado hosts en ~/.ssh/config. Podrás añadirlos a mano en un momento.';

  @override
  String get welcomeTitle => 'Te damos la bienvenida a Vaelik';

  @override
  String get whatsNew => 'Qué hay de nuevo';

  @override
  String get whatsNewAll => 'Ver también lo anterior';

  @override
  String get whatsNewIntro =>
      'Lo nuevo de Vaelik. Está también en Ajustes › General.';

  @override
  String get whatsNewReport =>
      '¿Algo no va? Ajustes › General › Informar de un problema copia lo que hace falta para contarlo.';

  @override
  String get whereItIs => 'Dónde está';

  @override
  String get whoCanUse => 'Quién puede usarlo';

  @override
  String get withCertificate => 'con certificado';

  @override
  String get withEnter => 'Intro al final';

  @override
  String get withPassphrase => 'Con frase de paso';

  @override
  String get withoutPassphrase => 'Sin frase de paso';

  @override
  String get workspaceNameTaken =>
      'Ya hay un espacio de trabajo con ese nombre.';

  @override
  String workspaceNumbered(int number) {
    return 'Espacio $number';
  }

  @override
  String workspaceSaved(String name) {
    return '«$name» guardado.';
  }

  @override
  String workspaceSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sesiones',
      one: '1 sesión',
    );
    return '$_temp0';
  }

  @override
  String workspaceTabs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pestañas',
      one: '1 pestaña',
    );
    return '$_temp0';
  }

  @override
  String workspaceUpdated(String name) {
    return '«$name» tiene ahora las pestañas abiertas.';
  }

  @override
  String get workspaces => 'Espacios de trabajo';

  @override
  String get workspacesIntro =>
      'Pestañas y paneles guardados con un nombre, para abrirlos otra vez juntos. Se guarda a qué se conecta cada panel, nunca lo que mostraba.';

  @override
  String get wrongAnswer => 'Respuesta incorrecta.';

  @override
  String get wrongPassphrase => 'Frase incorrecta.';

  @override
  String get wrongPassword => 'Contraseña incorrecta.';

  @override
  String get wrongPin => 'El PIN no es el de la llave.';

  @override
  String get yes => 'Sí';

  @override
  String yesterdayAt(String time) {
    return 'ayer $time';
  }

  @override
  String get historyReviewTitle => 'Revisar comando del historial';

  @override
  String historyReviewFrom(String place) {
    return 'Historial de $place';
  }

  @override
  String get historyReviewTo => 'Enviar a:';

  @override
  String get historyOriginOwn => 'Escrito en este dispositivo.';

  @override
  String get historyOriginScreen =>
      'Reconstruido de la salida del terminal; puede incluir texto del servidor.';

  @override
  String get historyOriginUnknown =>
      'Se desconoce el origen de esta entrada antigua del historial.';

  @override
  String get vaultSecurity => 'Seguridad';

  @override
  String get vaultLocked => 'Vault bloqueado';

  @override
  String get vaultPassword => 'Contraseña maestra';

  @override
  String get vaultUnlock => 'Desbloquear';

  @override
  String get vaultLock => 'Bloquear ahora';

  @override
  String get vaultBusy => 'Autenticando…';

  @override
  String get vaultPasswordHint =>
      'Usa al menos 12 caracteres y una contraseña única.';

  @override
  String get vaultEnable => 'Cifrar este vault';

  @override
  String get vaultLegacy =>
      'Este vault está sin cifrar. Puedes protegerlo con una contraseña maestra y un kit de recuperación.';

  @override
  String get vaultRecovery => 'Usar kit de recuperación';

  @override
  String get vaultKit => 'Kit de recuperación';

  @override
  String get vaultKitWarning =>
      'Guarda este kit fuera de Vaelik. Quien lo tenga puede abrir esta copia del vault. Si pierdes la contraseña, el kit y todos tus dispositivos, no podremos recuperar tus datos.';

  @override
  String get vaultSaved => 'He guardado el kit en un lugar seguro';

  @override
  String get vaultGroup3 => 'Grupo 3 del kit';

  @override
  String get vaultGroup12 => 'Grupo 12 del kit';

  @override
  String get vaultConfirmKit => 'Confirmar kit y cifrar';

  @override
  String get vaultConfirmPassword => 'Repetir contraseña';

  @override
  String get vaultMismatch => 'Las contraseñas no coinciden.';

  @override
  String get vaultNativeError =>
      'La protección del sistema no está disponible o se ha cancelado. Puedes seguir usando la contraseña.';

  @override
  String get vaultTouchId => 'Touch ID';

  @override
  String get vaultHello => 'Windows Hello';

  @override
  String get vaultKeyring => 'Llavero de la sesión';

  @override
  String get vaultNativeExplain =>
      'Opcional y apagado por defecto. El sistema protege una clave local para abrir este vault; la contraseña no se guarda. Al cambiar la biometría puede ser necesario volver a configurarlo.';

  @override
  String get vaultLinuxWarning =>
      'En Linux, el llavero puede liberar la clave con la sesión abierta sin pedir otra autenticación. Actívalo solo si aceptas esa protección.';

  @override
  String get vaultLinuxAccept => 'Acepto usar la protección de mi sesión';

  @override
  String get vaultNativeEnable => 'Activar desbloqueo del sistema';

  @override
  String get vaultAutoLock => 'Bloqueo automático por inactividad';

  @override
  String get vaultNever => 'Nunca';

  @override
  String get vaultSessions =>
      'Las sesiones siguen conectadas. Su contenido y entrada permanecen bloqueados hasta desbloquear.';

  @override
  String get vaultPaused =>
      'La configuración se interrumpió. El vault anterior sigue sin cifrar.';

  @override
  String get vaultResume => 'Volver a la configuración';

  @override
  String get vaultStrength => 'Robustez de la contraseña';

  @override
  String get vaultCancel => 'Cancelar';

  @override
  String get vaultKitContinue => 'Ya lo he guardado';

  @override
  String get vaultScope =>
      'El vault cifrado protege los ítems, los secretos guardados y el historial, los recientes y los registros de Vaelik. Los archivos SSH externos solo se copian al vault cuando lo solicitas.';

  @override
  String get vaultCloseSessions =>
      'Antes de activar el cifrado, cierra las sesiones abiertas.';

  @override
  String get vaultCompatibility =>
      'Después de cifrar, las versiones antiguas no podrán abrir este vault. Conserva el kit; no se crea una copia nueva en claro.';

  @override
  String get vaultChangePassword => 'Cambiar la contraseña';

  @override
  String get vaultRegenerateKit => 'Regenerar el kit de recuperación';

  @override
  String get vaultCurrentPassword => 'Contraseña actual';

  @override
  String get vaultNewPassword => 'Contraseña nueva';

  @override
  String get vaultChangeExplain =>
      'Autoriza el cambio con la contraseña actual o el kit. Se conservan los datos y el kit; tendrás que volver a activar el desbloqueo nativo.';

  @override
  String get vaultPasswordChanged =>
      'Contraseña cambiada. El kit sigue siendo válido.';

  @override
  String get vaultRotateWarning =>
      'La contraseña actual es necesaria. El kit anterior seguirá funcionando hasta confirmar el nuevo. Guarda la nueva hoja antes de confirmar.';

  @override
  String get vaultKitCopies =>
      'El kit no contiene tus datos. Conserva una copia cifrada del vault. La regeneración no invalida los kits de copias antiguas.';

  @override
  String get vaultSavePdf => 'Guardar PDF para imprimir…';

  @override
  String get vaultPdfError =>
      'No se guardó el PDF. Elige un archivo .pdf nuevo y una carpeta con permiso de escritura.';

  @override
  String get vaultQrLabel =>
      'QR del kit de recuperación. Contiene el mismo secreto que el texto.';

  @override
  String get vaultUseKit => 'Usar el kit de recuperación';

  @override
  String get vaultConfirmReplacement => 'Activar el nuevo kit';

  @override
  String get vaultStoreKey => 'Guardar en el vault';

  @override
  String get vaultStoredKey => 'Clave privada en el vault';

  @override
  String storedKeyAdded(String name) {
    return '«$name» guardada.';
  }

  @override
  String storedKeyDamagedWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Los $count hosts que la usan no podrán entrar hasta que la quites o elijas una distinta.',
      one: 'El host que la usa no podrá entrar hasta que la quites o elijas una distinta.',
      zero: 'Quítala o elige una distinta antes de usarla.',
    );
    return 'Una clave de esta identidad está dañada en el vault. $_temp0';
  }

  @override
  String get storedKeyMissing => 'Ya no está en el vault';

  @override
  String storedKeyMissingWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Los $count hosts que la usan no podrán entrar con ella: crea otra o elige una distinta.',
      one: 'El host que la usa no podrá entrar con ella: crea otra o elige una distinta.',
      zero: 'Crea otra o elige una distinta antes de usarla.',
    );
    return 'Una clave de esta identidad ya no está en el vault. $_temp0';
  }

  @override
  String get storedKeyNameInvalid =>
      'Ese nombre no vale: no puede estar vacío ni ser tan largo.';

  @override
  String storedKeyNameTaken(String name) {
    return 'Ya hay una clave guardada que se llama $name. Elige otro nombre.';
  }

  @override
  String get vaultRememberCredential =>
      'Guardar en el vault después de verificar';

  @override
  String get vaultImportPassphrase =>
      'Frase de paso del archivo, si hace falta para importarlo';

  @override
  String get vaultMoveKeyExplain =>
      'Se guardará una copia cifrada y se actualizarán las referencias directas de hosts, grupos e identidades. El archivo original se conserva salvo que elijas eliminarlo.';

  @override
  String get vaultRemoveSource =>
      'Eliminar el archivo privado original después de verificar la copia';

  @override
  String get vaultExportKeyWarning =>
      'Se creará un archivo de clave privada fuera del vault. Protégelo; ya no dependerá del bloqueo de Vaelik.';

  @override
  String get vaultSavedCredentials => 'Credenciales guardadas';

  @override
  String get vaultCredentialExplain =>
      'Solo se guardan cuando lo solicitas y la autenticación las verifica. Las contraseñas se vinculan al servidor, puerto, usuario y clave de host. PIN, 2FA y contraseñas de proxy no se guardan.';

  @override
  String get vaultCredentialPassword => 'Contraseña SSH';

  @override
  String get vaultCredentialPassphrase => 'Frase de paso de una clave';

  @override
  String get vaultCredentialsEmpty => 'Todavía no hay credenciales guardadas.';

  @override
  String get vaultShowPassword => 'Mostrar contraseña';

  @override
  String get vaultHidePassword => 'Ocultar contraseña';

  @override
  String get logsEncrypted =>
      'Los metadatos y las grabaciones se guardan cifrados. Cada sesión tiene su propia clave y puede seguir grabándose con el vault bloqueado. Las exportaciones que elijas guardar fuera quedan en claro.';

  @override
  String get vaultLocalDataError =>
      'No se pudo completar la protección de los datos locales. El vault sigue bloqueado y no se ha borrado. Comprueba el espacio y los permisos; si hay archivos dañados, restáuralos desde una copia y vuelve a intentarlo.';

  @override
  String get backupTitle => 'Copias de seguridad del vault';

  @override
  String get backupScope =>
      'Incluye los elementos del vault, las claves privadas y las credenciales guardadas. Los archivos por ruta, ajustes, historial, recientes y grabaciones son locales y no se incluyen.';

  @override
  String get backupUnlockFirst =>
      'Primero activa el cifrado y desbloquea el vault.';

  @override
  String get backupExportEncrypted => 'Exportar .vaelik';

  @override
  String get backupExportJson => 'Exportar JSON en claro';

  @override
  String get backupRestore => 'Restaurar copia';

  @override
  String get backupPlaintextWarning =>
      'El JSON no está cifrado. Quien lo lea puede obtener claves privadas, contraseñas y los demás datos del vault. Guárdalo en un lugar seguro y bórralo cuando ya no lo necesites.';

  @override
  String get backupAcknowledge =>
      'Entiendo que este archivo deja expuestos los datos del vault.';

  @override
  String get backupRestoreExplain =>
      'El vault seguirá usando su propia contraseña y su kit de recuperación.';

  @override
  String get backupUseKit => 'Abrirla con su kit de recuperación';

  @override
  String get backupCredentialExplain =>
      'Escribe la contraseña que tenía el vault cuando hiciste la copia, o usa su kit.';

  @override
  String get backupPreview => 'Comprobar copia';

  @override
  String get backupNeedsEmpty =>
      'Este vault no está vacío. Empieza con un vault nuevo para restaurar en él la copia: el de ahora se aparta entero, sin borrar nada.';

  @override
  String get backupConfirmRestore =>
      'Restaurar los datos comprobados en este vault vacío.';

  @override
  String backupFailed(String why) {
    return 'No se ha podido completar: $why. Lo que ya tenías sigue igual.';
  }

  @override
  String get backupExported =>
      'Copia guardada. Conserva su contraseña o kit de recuperación por separado.';

  @override
  String get backupRestored =>
      'Vault restaurado. Comprueba los hosts y claves antes de conectar.';

  @override
  String get backupSave => 'Guardar copia';

  @override
  String backupSummary(int items, int secrets, int unreadable) {
    return '$items elementos, $secrets secretos guardados, $unreadable elementos conservados para una versión posterior.';
  }

  @override
  String get backupStrength =>
      'Esta copia lleva lo necesario para probar contraseñas sin conexión: es tan fuerte como tu contraseña maestra. Si vas a subirla a la nube o a enviarla, haz que solo se abra con el kit.';

  @override
  String get backupKitOnly => 'Que solo se abra con el kit de recuperación';

  @override
  String get backupKitOnlyExplain =>
      'Nadie podrá probar contraseñas con ella. Sin el kit no se abre.';

  @override
  String get backupExportedKitOnly =>
      'Copia guardada. Solo se abre con el kit de recuperación: consérvalo aparte.';

  @override
  String get backupOnlyKitOpens =>
      'Esta copia solo se abre con el kit de recuperación que tenía su vault.';

  @override
  String get backupJsonOpens =>
      'Es una copia en claro: no necesita contraseña ni kit.';

  @override
  String get backupExists =>
      'Ya hay un archivo con ese nombre y no se ha reemplazado. Elige otro nombre.';

  @override
  String get restoreCopy => 'Restaurar una copia de Vaelik…';

  @override
  String get restoreCopySetup =>
      'Primero pondrás una contraseña a este vault y guardarás su kit. Después elegirás la copia.';

  @override
  String get vaultKeysStay =>
      'Esto no cambia las claves del vault: una copia antigua se sigue abriendo con la contraseña o el kit de entonces. Si crees que alguien los conoce, empieza con un vault nuevo en Ajustes → Seguridad.';

  @override
  String get startOver => 'Empezar con un vault nuevo…';

  @override
  String get startOverTitle => 'Empezar con un vault nuevo';

  @override
  String get startOverWhy =>
      'Una copia solo se restaura en un vault vacío, y este tiene datos. Un vault nuevo tiene también claves nuevas: es lo que hace falta si crees que alguien ha podido leer este.';

  @override
  String get startOverBody =>
      'Cuando vuelvas a abrir Vaelik, este vault se apartará entero en una carpeta, con su historial, sus recientes y sus registros. No se borra nada. Después crearás uno vacío, con su contraseña y su kit, y podrás restaurar en él una copia.';

  @override
  String get startOverExposed =>
      'Las copias antiguas se siguen abriendo con la contraseña y el kit que tenían. Si alguien ha podido leer el vault, cambia también las claves SSH y las contraseñas que guardaba.';

  @override
  String get startOverSaveCopy => 'Guardar una copia…';

  @override
  String get startOverReady => 'Tengo una copia reciente y sé con qué se abre.';

  @override
  String get startOverGo => 'Preparar el vault nuevo';

  @override
  String get startOverPending =>
      'La próxima vez que abras Vaelik empezarás con un vault nuevo. Cierra la app del todo y vuelve a abrirla.';

  @override
  String get startOverQuit => 'Cerrar Vaelik';

  @override
  String get startOverCancel => 'Seguir con este vault';

  @override
  String startOverFailed(String why) {
    return 'No se ha podido completar: $why.';
  }

  @override
  String previousVault(String date) {
    return 'Vault anterior, apartado el $date';
  }

  @override
  String get previousVaultBody =>
      'Sigue entero en su carpeta. Cuando compruebes que en este está todo, puedes eliminarlo.';

  @override
  String get previousVaultDelete => 'Eliminar…';

  @override
  String previousVaultDeleteTitle(String date) {
    return '¿Eliminar el vault apartado el $date?';
  }

  @override
  String get previousVaultDeleteBody =>
      'Se borra del disco con su historial, sus recientes y sus registros. Solo podrás recuperar lo que tengas en una copia.';

  @override
  String get errExists => 'ya hay un archivo con ese nombre';

  @override
  String get backupNotKept => 'No se ha guardado la copia.';

  @override
  String get vaultPdfNotKept => 'No se ha guardado el PDF.';

  @override
  String get vaultOnboardingTitle => 'Protege tu vault';

  @override
  String get vaultOnboardingBody =>
      'Elige cómo se guardan aquí tus hosts, tus claves y tus credenciales.';

  @override
  String get vaultContinuePlaintext => 'Continuar sin cifrar';

  @override
  String get vaultLater => 'Cifrar con la cuenta de este dispositivo';

  @override
  String get vaultDeviceWarning =>
      'Protección temporal: cifrado con una clave del llavero de esta cuenta del sistema. Quien acceda a esa cuenta podrá desbloquearlo. Mover o perder el llavero puede impedir recuperar el vault. Crea una contraseña y guarda el kit para recuperarlo en otro equipo y hacer copias.';

  @override
  String get vaultDeviceReminder =>
      'Contraseña y kit pendientes · protegido solo por esta cuenta del sistema';

  @override
  String get vaultFinishSetup => 'Crear contraseña y kit';

  @override
  String get vaultDeviceUnlock => 'Desbloquear con esta cuenta del sistema';

  @override
  String get vaultDeviceError =>
      'Clave del equipo no disponible. Desbloquea el llavero original del sistema y reinténtalo. La configuración no ha terminado; tus datos no se muestran.';

  @override
  String get vaultProtectedStatus => 'Cifrado · contraseña y kit configurados';

  @override
  String get newsNameTitle => 'OpenWard ahora se llama Vaelik';

  @override
  String get newsNameBody =>
      'Es la misma app, con otro nombre. Para tu equipo es una nueva: puede volver a pedirte permisos, y si desbloqueabas con Touch ID, Windows Hello o el llavero, tienes que activarlo otra vez en Ajustes › Seguridad. OpenWard sigue instalado, con sus datos, hasta que lo quites.';

  @override
  String get newsKnownTitle => 'Una clave cambiada ya no parece nueva';

  @override
  String get newsKnownBody =>
      'Un known_hosts con un acento de un editor antiguo se leía como vacío, y la clave cambiada de un servidor se preguntaba como la de uno nuevo. Ya no. Si el archivo no se puede leer, salvo por falta de permiso, la conexión falla y lo dice.';

  @override
  String get newsTunnelRoomTitle => 'Túneles que esperan a tener sitio';

  @override
  String get newsTunnelRoomBody =>
      'Con cientos de conexiones a la vez, un túnel que no puede abrir más lo dice y espera, en lugar de cerrarse con las que ya iban.';

  @override
  String get newsTunnelRoomMac =>
      'En macOS caben muchas más: la app puede tener abiertos 10.240 archivos y conexiones, y no 256.';

  @override
  String get newsDialogTitle => 'Un diálogo abierto se queda con el teclado';

  @override
  String get newsDialogBody =>
      'Si el terminal se reconecta por debajo, lo que escribas sigue yendo al diálogo, y no al servidor.';

  @override
  String get newsAgentTitle => 'El agente SSH de Windows, siempre a mano';

  @override
  String get newsAgentBody =>
      'Si está ocupado un instante, se le espera. Reenviado a un servidor, ya no deja de contestar tras muchos usos en la misma conexión.';

  @override
  String get newsNoWaitTitle => 'La ventana ya no espera';

  @override
  String get newsNoWaitBody =>
      'Aparece antes de abrir tus datos, y con un programa que escribe sin parar las teclas van primero. En reposo, los registros, los túneles y el SFTP ya no despiertan al equipo a cada momento para mirar si hay algo.';

  @override
  String get newsHugeLogsTitle => 'Registros enormes, sin cargarlos enteros';

  @override
  String get newsHugeLogsBody =>
      'Se abren, se recorren y se exportan sin llenar la memoria, y la lista de comandos sigue lo que suena. Copiar 8 MB o más ofrece exportarlo a un archivo.';

  @override
  String get newsRulesTitle => 'Reglas de resaltado con un límite';

  @override
  String get newsRulesBody =>
      'Una regla tuya que tarda demasiado se apaga hasta que cierres la app, y lo dice en Ajustes. Algunas poco comunes pueden colorear distinto.';

  @override
  String get newsRoomTitle => 'Más sitio en la barra lateral';

  @override
  String get newsRoomBody =>
      'La Biblioteca se pliega desde su título y deja sitio a lo abierto y a los favoritos.';

  @override
  String newsRoomLocal(String keys) {
    return '«+» abre Hosts, y allí hay un botón para un terminal local, que también se abre con $keys.';
  }

  @override
  String get newsReturnTitle =>
      'Tras un corte vuelve todo, también los túneles';

  @override
  String get newsReturnBody =>
      'Vaelik lo intenta durante horas mientras no haya red, y enseguida cuando vuelve. Un host que pregunta algo al entrar lo pregunta una sola vez para todos sus paneles; si solo tenías un túnel, espera a que conectes con él.';

  @override
  String get newsRsaTitle => 'Claves RSA, sin SHA-1';

  @override
  String newsRsaBody(String setting) {
    return 'Si un servidor antiguo deja de aceptar tu clave RSA, activa «$setting» en ese host.';
  }

  @override
  String get newsScrollTitle => 'Lo que ya pasó, desde el teclado';

  @override
  String newsScrollBody(String keys) {
    return '$keys sube una página en el historial del terminal. En Mac y en Linux funciona también en los terminales locales persistentes, y ahí también con la rueda. En tmux y por Mosh, la tecla va al programa.';
  }

  @override
  String get newsLogGapsTitle => 'Registros que dicen lo que les falta';

  @override
  String get newsLogGapsBody =>
      'Si un registro se detiene o pierde una parte, dice por qué. Borrar uno en marcha lo borra de verdad, y pausarlo ya no descoloca lo que se reproduce después.';

  @override
  String get newsTransfersTitle => 'Las copias siguen solas tras un corte';

  @override
  String get newsTransfersBody =>
      'Cuando vuelve la conexión, lo que se cortó sigue donde iba. Abrir una carpeta mientras se copia algo grande ya no se atasca, y un servidor lento no frena a los demás.';

  @override
  String get newsBigFoldersTitle => 'Carpetas enormes, según llegan';

  @override
  String get newsBigFoldersBody =>
      'Una carpeta del servidor con miles de archivos se puede usar mientras termina de llegar, o pararla. Allí, eliminar y cambiar permisos dicen cuánto llevan y se pueden cancelar.';

  @override
  String get newsSftpKeysTitle => 'SFTP sin ratón';

  @override
  String newsSftpKeysBody(String path) {
    return 'Copiar, renombrar, eliminar y cambiar de carpeta, todo con el teclado. $path escribe una ruta, y F6 va a la cabecera, al pie y a la cola.';
  }

  @override
  String get newsReimportTitle => 'Volver a importar trae lo que falta';

  @override
  String get newsReimportBody =>
      'Los túneles nuevos de los hosts que ya tenías, las claves que marques y lo que llegue incompleto desde esta versión, sin tocar tus cambios. Y antes de importar se ve qué no llegará igual.';

  @override
  String get newsImportedTitle => 'Lo que trae un host importado, a la vista';

  @override
  String get newsImportedBody =>
      'El reenvío del agente, los certificados, las variables y el tipo de terminal se ven y se cambian en el editor. Si el agente se reenvía, lo dicen también los detalles de la conexión.';

  @override
  String get newsLockTitle => 'Bloquear no cierra lo que estabas editando';

  @override
  String get newsLockBody =>
      'Un editor a medias vuelve con lo escrito al desbloquear. Solo se cierra lo que enseña o pide un secreto. El bloqueo automático cuenta también el tiempo suspendido.';

  @override
  String get newsPasswordTitle => 'Tu contraseña, desde cualquier teclado';

  @override
  String get newsPasswordBody =>
      'Una contraseña con tildes o eñes abre el vault aunque otro sistema las escriba de otra forma.';

  @override
  String get newsKitCopyTitle => 'Copias que solo abre el kit';

  @override
  String get newsKitCopyBody =>
      'Para subir una copia a la nube o enviarla: solo la abre el kit, y no lleva nada con lo que probar contraseñas. Y si tu vault con contraseña y kit ya tiene datos, Ajustes › Seguridad te lleva a uno nuevo donde restaurar una copia, sin borrar el de ahora.';

  @override
  String get newsKitTitle => 'Saber qué hoja del kit vale';

  @override
  String get newsKitBody =>
      'Las hojas nuevas llevan la fecha y una huella corta, y Ajustes › Seguridad dice cuál es la del kit en uso. Si te equivocas al confirmarlo, puedes corregirlo con la misma hoja.';

  @override
  String get newsStoredKeysTitle => 'Claves SSH guardadas en el vault';

  @override
  String get newsStoredKeysBody =>
      'Identidades las reconoce, y al borrar una se quita de los hosts, grupos e identidades que la usaban. Subir una a un servidor deja lo demás de authorized_keys como estaba.';

  @override
  String get newsTunnelScopeTitle => 'Mira en qué red escuchan tus túneles';

  @override
  String get newsTunnelScopeBody =>
      'Editar un túnel ya no cambia la dirección en la que escucha. Antes, uno importado solo para este equipo podía quedar abierto a la red al editarlo. Si en Túneles alguno dice «Toda la red local» y no lo querías así, edítalo y elige «Solo este equipo».';

  @override
  String get newsDamagedTitle => 'Un registro dañado ya no cierra el vault';

  @override
  String get newsDamagedBody =>
      'Vaelik aparta lo que está dañado, dice qué es y abre lo demás. Lo encontrarás en Ajustes › Seguridad.';

  @override
  String get newsCopiesTitle => 'Copias y ediciones por SFTP';

  @override
  String get newsCopiesBody =>
      'Una carpeta con un enlace roto se copia y dice qué ha quedado fuera. Si cierras con cambios sin subir en un archivo remoto, Vaelik pregunta antes de descartarlos.';

  @override
  String get newsAwaitTitle => 'Reconexión y terminal local';

  @override
  String get newsAwaitBody =>
      'Una conexión que se corta con el vault bloqueado espera a que lo abras y sigue sola. Pegar un texto largo en un terminal local ya no congela la ventana.';

  @override
  String get newsScreenTitle => 'Reconexión con GNU Screen';

  @override
  String get newsScreenBody =>
      'Al reabrir un terminal local persistente, puedes seguir escribiendo en el mismo proceso desde la primera pulsación.';

  @override
  String get newsDesktopTitle => 'Pestañas y menús de escritorio';

  @override
  String get newsDesktopBody =>
      'La pestaña activa se distingue mejor. En macOS puedes abrir una pestaña desde Archivo y mostrar u ocultar la barra lateral desde Ver.';

  @override
  String get newsVaultTitle => 'Elige cómo guardar tu vault';

  @override
  String get newsVaultBody =>
      'Al abrir un perfil sin cifrar puedes seguir en claro o elegir protección con contraseña o con el llavero del dispositivo. Puedes activar el cifrado más adelante en Ajustes › Seguridad.';

  @override
  String get newsRecoveryTitle => 'Recuperación y copias portables';

  @override
  String get newsRecoveryBody =>
      'Guarda el kit fuera del equipo, cambia la contraseña y exporta o restaura copias .vaelik. La exportación JSON está en claro y requiere contraseña y confirmación.';

  @override
  String get vaultMissingKitStatus => 'Cifrado · kit de recuperación pendiente';

  @override
  String get enclaveCreate => 'Crear en Secure Enclave (Touch ID)';

  @override
  String get enclaveNote =>
      'Clave ECDSA P-256 no exportable, protegida por Touch ID. Solo funciona en este Mac. Las copias del vault guardan su referencia, pero no permiten recuperar la clave privada. Conserva otra forma de entrar en tus servidores.';

  @override
  String get enclaveStored => 'Secure Enclave · vinculada al Mac';

  @override
  String get enclaveName => 'Nombre de la clave';

  @override
  String get enclaveDelete =>
      'La clave privada se eliminará de este Mac y no se puede recuperar desde una copia del vault. Revoca también la clave pública en los servidores donde la instalaste.';

  @override
  String get enclaveBusy => 'Autoriza la firma con Touch ID…';

  @override
  String stageTouchId(Object key) {
    return 'Autoriza con Touch ID la firma SSH de $key…';
  }

  @override
  String get chooseSshKey => 'Elegir clave SSH';

  @override
  String get chooseSshKeyFile => 'Elegir archivo de clave…';

  @override
  String get keyBarCtrl => 'Control (se mantiene para la siguiente tecla)';

  @override
  String get keyBarAlt => 'Alt (se mantiene para la siguiente tecla)';

  @override
  String get keyBarLeft => 'Flecha izquierda';

  @override
  String get keyBarUp => 'Flecha arriba';

  @override
  String get keyBarDown => 'Flecha abajo';

  @override
  String get keyBarRight => 'Flecha derecha';

  @override
  String get keyBarHome => 'Inicio';

  @override
  String get keyBarEnd => 'Fin';

  @override
  String get keyBarPageUp => 'RePág';

  @override
  String get keyBarPageDown => 'AvPág';

  @override
  String get keyBarHideKeyboard => 'Ocultar el teclado';

  @override
  String get keyBarShowKeyboard => 'Mostrar el teclado';

  @override
  String get mobileHostsMenu => 'Hosts y biblioteca';

  @override
  String mobileTabs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pestañas abiertas',
      one: '1 pestaña abierta',
    );
    return '$_temp0';
  }

  @override
  String get mobileSftpHere => 'Abrir SFTP de este host';

  @override
  String get mobileBiggerText => 'Letra más grande';

  @override
  String get mobileSmallerText => 'Letra más pequeña';

  @override
  String get vaultFaceId => 'Face ID o Touch ID';

  @override
  String get vaultBiometricAndroid => 'Huella o rostro';

  @override
  String mobileSaveFailed(String name) {
    return 'No se ha podido guardar $name ahí.';
  }

  @override
  String mobileSavedTo(String name) {
    return 'Guardado: $name.';
  }

  @override
  String get mobileSaveTo => 'Guardar en…';

  @override
  String get mobileImportFiles => 'Importar archivos del teléfono…';

  @override
  String get vaultDeviceWarningMobile =>
      'Protección temporal: cifrado con una clave guardada en el llavero de este teléfono (Keychain en iOS, Keystore en Android). Quien pueda desbloquear el teléfono podrá abrirlo. Si borras la app o cambias de teléfono sin contraseña ni kit, no podrás recuperar el vault. Crea una contraseña y guarda el kit para recuperarlo en otro equipo y hacer copias.';

  @override
  String get vaultDeviceReminderMobile =>
      'Contraseña y kit pendientes · protegido solo por este teléfono';

  @override
  String get welcomeNoConfigMobile =>
      'Añade tus hosts a mano en un momento, o impórtalos de un archivo exportado de otro programa.';

  @override
  String get vaultDeviceUnlockMobile => 'Desbloquear con este teléfono';

  @override
  String get importFromFile =>
      'Importar desde un archivo exportado (PuTTY, MobaXterm, SecureCRT, CSV…)';

  @override
  String get errDamaged => 'está dañado y Vaelik lo ha apartado';

  @override
  String get errCredential => 'la contraseña o el kit no son correctos';

  @override
  String get vaultWrongPassword => 'La contraseña no es correcta.';

  @override
  String get vaultWrongPasswordTryKit =>
      'Si no la recuerdas, usa el kit de recuperación.';

  @override
  String get vaultWrongKit =>
      'El kit de recuperación no es correcto: comprueba que lo has escrito entero y que es el de este vault.';

  @override
  String quarantineNotice(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n elementos están dañados y se han apartado. Todo lo demás funciona.',
      one: 'Un elemento está dañado y se ha apartado. Todo lo demás funciona.',
    );
    return '$_temp0';
  }

  @override
  String quarantineTitle(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n elementos dañados',
      one: '1 elemento dañado',
    );
    return '$_temp0';
  }

  @override
  String get quarantineBody =>
      'Vaelik no puede abrirlos con las claves de este vault. Siguen en el disco tal como estaban: no se usan, no se borran y no se cambian. Si tienes una copia sana de los archivos, ponla en su sitio y reintenta.';

  @override
  String get quarantineHostKeys =>
      'Un registro dañado podría ser la clave de un host, o su revocación. Mientras haya alguno, Vaelik pregunta antes de confiar en una clave que no hayas aceptado aquí.';

  @override
  String get quarantineRecord => 'Registro del vault';

  @override
  String get quarantineHistory => 'Historial de comandos';

  @override
  String get quarantineRecent => 'Conexiones recientes';

  @override
  String get quarantineTabs => 'Sesiones por recuperar';

  @override
  String get quarantineRecording => 'Registro de una sesión';

  @override
  String get quarantineRecordings => 'Carpeta de registros';

  @override
  String get damageUnauthenticated => 'El contenido no es el que se guardó';

  @override
  String get damageMissingKey => 'Falta su clave';

  @override
  String get damageMalformed => 'No tiene el formato que debería';

  @override
  String get damageRefused => 'No es un archivo normal o es demasiado grande';

  @override
  String get damageUnsealed => 'Está sin cifrar y no se ha podido cifrar';

  @override
  String get damageUnreadable => 'No se puede leer';

  @override
  String get quarantineRetry => 'Reintentar';

  @override
  String get quarantineStill => 'Siguen sin abrirse.';

  @override
  String quarantineFailed(String why) {
    return 'No se ha podido terminar: $why.';
  }

  @override
  String get quarantineDiscard => 'Descartar';

  @override
  String get quarantineDiscardEllipsis => 'Descartar…';

  @override
  String get quarantineDiscardAll => 'Descartar todos…';

  @override
  String quarantineDiscardTitle(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '¿Descartar $n elementos?',
      one: '¿Descartar este elemento?',
    );
    return '$_temp0';
  }

  @override
  String get quarantineDiscardBody =>
      'Se borra del disco y no se puede recuperar.';

  @override
  String get quarantineDiscardRecords =>
      'No se sabe qué guardaba un registro dañado. Si era la clave conocida o revocada de un host, Vaelik tratará ese host como nuevo: comprueba su huella la próxima vez que te conectes.';

  @override
  String get quarantineNone => 'No hay elementos dañados';

  @override
  String get quarantineNoneBody => 'Todo lo de este vault se abre.';

  @override
  String backupWithoutDamaged(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n registros están dañados: no irán en la copia.',
      one: 'Un registro está dañado: no irá en la copia.',
    );
    return '$_temp0';
  }

  @override
  String backupExportedPartial(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Copia guardada sin $n registros dañados, que siguen en este vault.',
      one: 'Copia guardada sin un registro dañado, que sigue en este vault.',
    );
    return '$_temp0 Conserva aparte su contraseña o su kit.';
  }

  @override
  String get awaitingUnlock => 'A la espera de desbloqueo. Se reconecta sola.';

  @override
  String announceAwaitingUnlock(String name) {
    return '$name: se cortó, a la espera de desbloqueo';
  }

  @override
  String failureHostDeleted(String label) {
    return '«$label» ya no está entre tus hosts: no hay adónde volver a conectar.';
  }

  @override
  String failureDamaged(String label) {
    return '«$label» usa un registro dañado del vault. Mira cuáles son en Ajustes → Seguridad.';
  }

  @override
  String hostKeyInDoubtTitle(String label) {
    return '¿Confiar en la clave de $label?';
  }

  @override
  String hostKeyInDoubtBody(String where) {
    return 'El vault tiene registros dañados, y uno de ellos podría ser la clave de $where o su revocación. Vaelik no puede saber si esta clave es la de siempre: compara la huella con la que te dé quien administra el servidor.';
  }

  @override
  String get editDamaged =>
      'No se puede editar: depende de un registro dañado del vault. Mira cuáles son en Ajustes → Seguridad.';

  @override
  String get errWeakPassword =>
      'la contraseña es más fácil de adivinar de lo que admite el vault';

  @override
  String get errKitGroups => 'esos no son los grupos de este kit';

  @override
  String get errSetupExpired => 'el kit que se había preparado ya no vale';

  @override
  String get errKitMissing =>
      'este vault es de una versión que no guardaba el kit; regenéralo antes con la contraseña actual, o autoriza el cambio con el que tienes';

  @override
  String get errSessionsOpen =>
      'hay sesiones abiertas que se están registrando; ciérralas antes';

  @override
  String get errBusy => 'hay otro cambio del vault en marcha';

  @override
  String get errSystemKey => 'el sistema no ha entregado la clave que guarda';

  @override
  String get errBeforeRename =>
      'lo cifró OpenWard, el nombre de Vaelik hasta la 0.4: restaura la copia con OpenWard, exporta ese vault en JSON y restaura aquí el JSON';

  @override
  String get errNotABackup =>
      'el archivo no es una copia de Vaelik, o está dañado';

  @override
  String get errBackupChanged => 'la copia ya no es la que comprobaste';

  @override
  String get errNotEmpty => 'este vault ya tiene datos';

  @override
  String vaultFailed(String why) {
    return 'No se ha podido completar: $why.';
  }

  @override
  String get vaultStrengthLeast => 'mínimo';

  @override
  String vaultStrengthShort(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Faltan $n caracteres para el mínimo.',
      one: 'Falta 1 carácter para el mínimo.',
    );
    return '$_temp0';
  }

  @override
  String get vaultStrengthWeak =>
      'Fácil de adivinar: todavía no vale. Hazla más larga o menos previsible.';

  @override
  String get vaultStrengthGood => 'Buena: ya vale.';

  @override
  String get vaultStrengthStrong => 'Muy buena.';

  @override
  String get vaultKitGroupsWrong =>
      'Esos no son los grupos 3 y 12 de este kit. Compáralos con la hoja y vuelve a intentarlo.';

  @override
  String get vaultSetupExpired =>
      'Ese kit ya no vale. Tira la hoja que has guardado y empieza de nuevo: el siguiente será otro.';

  @override
  String get vaultOldKitWorks => 'Tu kit de antes sigue funcionando.';

  @override
  String get vaultPreparingKit => 'Preparando el kit…';

  @override
  String get vaultEncrypting => 'Cifrando el vault…';

  @override
  String get vaultActivatingKit => 'Activando el kit…';

  @override
  String get vaultChangingPassword => 'Cambiando la contraseña…';

  @override
  String get vaultWorking => 'Un momento…';

  @override
  String get vaultLockSection => 'Bloqueo';

  @override
  String get vaultNativeSection => 'Desbloqueo del sistema';

  @override
  String get vaultLockAction => 'Bloquear';

  @override
  String get vaultChangeAction => 'Cambiar…';

  @override
  String get vaultRegenerateAction => 'Regenerar…';

  @override
  String get vaultPasswordHelp => 'El kit sigue valiendo cuando la cambias.';

  @override
  String vaultKitHelp(String fingerprint) {
    return 'Abre el vault si olvidas la contraseña. Huella del kit en uso: $fingerprint; compárala con la de tu hoja.';
  }

  @override
  String get vaultKitPurpose => 'Abre el vault si olvidas la contraseña.';

  @override
  String get vaultPlainStatus => 'Sin cifrar';

  @override
  String get backupEncryptedHelp =>
      'Cifrada: se abre con la contraseña o el kit del vault.';

  @override
  String get backupJsonHelp =>
      'Sin cifrar: quien lea el archivo lee también las claves y contraseñas.';

  @override
  String get backupRestoreHelp =>
      'Solo en un vault vacío, que conserva su contraseña y su kit.';

  @override
  String get backupRestoreAction => 'Restaurar…';

  @override
  String get vaultRecommended => 'Recomendado';

  @override
  String get vaultOptionPassword => 'Con contraseña y kit de recuperación';

  @override
  String get vaultOptionPasswordBody =>
      'Solo se abre con tu contraseña. El kit te lo devuelve si la olvidas o cambias de equipo.';

  @override
  String get vaultOptionDevice => 'Con la cuenta de este equipo';

  @override
  String get vaultOptionDeviceMobile => 'Con la protección de este teléfono';

  @override
  String get vaultOptionDeviceBody =>
      'Se abre con tu sesión del sistema, sin contraseña. Si pierdes su llavero, pierdes el vault. Podrás crear la contraseña y el kit después.';

  @override
  String get vaultOptionDeviceBodyMobile =>
      'Se abre al desbloquear el teléfono. Si borras la app o cambias de teléfono, pierdes el vault. Podrás crear la contraseña y el kit después.';

  @override
  String get vaultOptionPlainBody =>
      'Quien pueda leer los archivos de tu usuario leerá también tus datos. Podrás cifrarlo después en Ajustes → Seguridad.';

  @override
  String hostKeyInDoubtNewerBody(String where) {
    return 'El vault tiene registros de una versión más nueva de Vaelik que esta no sabe leer, y uno de ellos podría ser la clave de $where o su revocación. Actualiza Vaelik, o compara la huella con la que te dé quien administra el servidor.';
  }

  @override
  String get keysIntroVault =>
      'Las claves de ~/.ssh, que se quedan ahí, y las que guardas cifradas en el vault. Aquí puedes crear claves, traer las que tengas y subir la parte pública a un servidor.';

  @override
  String get logsGoToSecurity => 'Ir a Seguridad';

  @override
  String get vaultSection => 'Vault';

  @override
  String get vaultNativeUnsupported =>
      'Este equipo no ofrece una protección que Vaelik pueda usar.';

  @override
  String togetherAnswer(int count) {
    return 'Hay $count conexiones esperando a este servidor: lo que escribas sirve para todas. Si cancelas, solo se cierra esta.';
  }

  @override
  String togetherTrust(int count) {
    return 'Hay $count conexiones esperando a este servidor: lo que respondas sirve para todas.';
  }

  @override
  String announcePromptTogether(String name, int count) {
    return '$name pregunta algo antes de seguir; la respuesta sirve para $count conexiones';
  }

  @override
  String get sharedConnection => 'Compartida';

  @override
  String get sharedConnectionInfo =>
      'Las sesiones de este servidor van por esta misma conexión, sin volver a preguntar en cada una';

  @override
  String get vigiaSessions => 'Sesiones';

  @override
  String get vigiaTools => 'Herramientas';

  @override
  String get vigiaSpaces => 'Espacios';

  @override
  String get vigiaNoSessions => 'Aún no hay sesiones abiertas';

  @override
  String get vigiaNoSessionsBody =>
      'Abre un terminal local o elige un host para empezar. Aquí verás los terminales y las ventanas de archivos que dejes abiertos.';

  @override
  String get vigiaProtect => 'Proteger el vault';

  @override
  String get vigiaFiles => 'Archivos';

  @override
  String get vigiaRecent => 'Recientes';

  @override
  String get vigiaActive => 'Sesión activa';

  @override
  String get vigiaClosed => 'Sesión finalizada';

  @override
  String get vigiaReconnecting => 'Reconectando';

  @override
  String get vigiaQuickAction => 'Conexión rápida';

  @override
  String get vigiaViewHosts => 'Ver hosts';

  @override
  String get vigiaViewSpaces => 'Ver espacios';

  @override
  String get vigiaSuggested => 'Para empezar';

  @override
  String get vigiaLastHost => 'Última conexión';

  @override
  String get vigiaWelcomeTitle => 'Bienvenido a Vaelik';

  @override
  String get vigiaFirstSteps =>
      'Guarda un host, importa tu configuración SSH o abre un terminal local.';

  @override
  String get vigiaNothingSaved =>
      'Marca un host como favorito para tenerlo a mano aquí.';

  @override
  String get vigiaNothingRecent => 'Aquí aparecerán tus conexiones recientes.';

  @override
  String get vigiaInSession => 'En sesión';

  @override
  String get vigiaDetails => 'Detalles del host';

  @override
  String get vigiaHideDetails => 'Ocultar detalles';

  @override
  String get vigiaHostImage => 'Cambiar paisaje';

  @override
  String get vigiaAutoImage => 'Según el entorno';

  @override
  String get vigiaLandscapeSummit => 'Cumbre';

  @override
  String get vigiaLandscapeBeacon => 'Faro';

  @override
  String get vigiaLandscapeSunset => 'Ocaso';

  @override
  String get vigiaLandscapeObservatory => 'Observatorio';

  @override
  String get vigiaLandscapeIsland => 'Isla';

  @override
  String get vigiaLandscapeIce => 'Glaciar';

  @override
  String get vigiaCopySsh => 'Copiar destino SSH';

  @override
  String get vigiaCopiedSsh => 'Destino SSH copiado';

  @override
  String get vigiaMoreSessions => 'Ver sesiones';

  @override
  String get vigiaFavoriteHost => 'Host favorito';

  @override
  String get vigiaOpenTab => 'Ir a la pestaña';

  @override
  String vigiaHostCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts',
      one: '1 host',
    );
    return '$_temp0';
  }

  @override
  String get vigiaQuickHint => 'usuario@servidor:puerto';

  @override
  String get vigiaImport => 'Importar';

  @override
  String get vigiaNoSpace =>
      'Guarda varias pestañas juntas para abrirlas en un solo paso.';

  @override
  String get vigiaLocalHost => 'Shell de este equipo';

  @override
  String get vigiaResumeFiles => 'Volver a archivos';

  @override
  String get vigiaHostsSearch => 'Nombre, usuario o destino';

  @override
  String get vigiaHostSort => 'Ordenar hosts';

  @override
  String get vigiaLibraryOrder => 'Orden de la biblioteca';

  @override
  String get vigiaAddress => 'Servidor';

  @override
  String get vigiaNotConnected => 'Sin conexiones anteriores';

  @override
  String get vigiaShowFilters => 'Filtrar hosts';

  @override
  String get vigiaAllEnvs => 'Todos los entornos';

  @override
  String get vigiaNoMatches => 'Ajusta los filtros o prueba otra búsqueda.';

  @override
  String get vigiaNameAsc => 'Nombre de A a Z';

  @override
  String get vigiaNameDesc => 'Nombre de Z a A';

  @override
  String get vigiaByEnvironment => 'Por entorno';

  @override
  String get vigiaNewConnection => 'Nueva conexión';

  @override
  String get vigiaCopyFailed => 'No se ha podido copiar el destino.';

  @override
  String get vigiaShowTools => 'Mostrar herramientas';

  @override
  String get vigiaHideTools => 'Ocultar herramientas';

  @override
  String get vigiaFocus => 'Modo concentración';

  @override
  String get vigiaLeaveFocus => 'Salir de concentración';

  @override
  String get vigiaToolsTitle => 'Herramientas del terminal';

  @override
  String get vigiaManage => 'Gestionar snippets';

  @override
  String get vigiaHistoryEmpty =>
      'Los comandos de este destino aparecerán aquí.';

  @override
  String get vigiaInsert => 'Insertar en el terminal';

  @override
  String get vigiaInsertOnly => 'Se inserta sin pulsar Intro.';

  @override
  String get vigiaReview => 'Revisar antes de insertar';

  @override
  String get vigiaReviewLines =>
      'Revisa los saltos de línea. El shell podría ejecutar parte del texto al pegarlo.';

  @override
  String get vigiaNoHistory => 'Sin comandos recientes';

  @override
  String get vigiaToolsWait =>
      'Las herramientas estarán disponibles cuando la sesión esté lista.';

  @override
  String get vigiaHistoryOff => 'El historial está desactivado en este equipo.';

  @override
  String get vigiaConnectionInfo => 'Datos de conexión';

  @override
  String get vigiaSessionActions => 'Acciones de la sesión';

  @override
  String get vigiaNoSnippetBody =>
      'Guarda los comandos que usas a menudo para tenerlos a mano.';

  @override
  String get vigiaTerminalSize => 'Tamaño de letra';

  @override
  String get vigiaShortHistory => 'Historial';

  @override
  String get vigiaWorkspacesActions => 'Acciones del espacio';

  @override
  String get vigiaSettingsTerminal => 'Ajustes del terminal';

  @override
  String get vigiaNewSpace => 'Nuevo espacio';

  @override
  String get vigiaOpenSpace => 'Abrir espacio';

  @override
  String get vigiaChooseTargets =>
      'Elige los hosts que se abrirán en pestañas nuevas. Guardar el espacio no inicia ninguna conexión.';

  @override
  String get vigiaWorkspacesIntro =>
      'Organiza sesiones en pestañas y paneles. Comprueba los destinos y sus entornos antes de abrirlos juntos.';

  @override
  String get vigiaReviewSpace =>
      'Se abrirán sesiones nuevas junto a las que ya tienes. Comprueba los destinos antes de continuar.';

  @override
  String get vigiaSpaceMissing =>
      'Los hosts eliminados no se conectarán. Sus paneles quedarán vacíos y sus pestañas de archivos se omitirán.';

  @override
  String get vigiaSpaceChanged =>
      'El espacio ha cambiado. Vuelve a abrirlo para revisar los destinos.';

  @override
  String vigiaSpaceNumber(int number) {
    return 'Pestaña $number';
  }

  @override
  String vigiaAdditionalTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count destinos más',
      one: '1 destino más',
    );
    return '$_temp0';
  }

  @override
  String get vigiaSaveTabs => 'Guardar pestañas';

  @override
  String get vigiaSpacesEmpty =>
      'Crea un espacio con los hosts de tu biblioteca o guarda las pestañas abiertas para recuperar su disposición.';

  @override
  String get vigiaNoTargets =>
      'Añade un host a tu biblioteca para poder elegirlo aquí.';

  @override
  String get vigiaFavoriteNote => 'muestra este host en Inicio';

  @override
  String vigiaSnippetGuide(String keys) {
    return 'Usa $keys para elegir un snippet. Al ejecutarlo, revisa el destino y si se añadirá Intro. El panel lateral del terminal solo inserta el texto.';
  }

  @override
  String get vigiaSnippetChanged =>
      'La sesión elegida ya no está activa. Vuelve a seleccionar un destino.';

  @override
  String get vigiaInsertText => 'Insertar';

  @override
  String get vigiaSendText => 'Enviar';

  @override
  String get vigiaOnboardTitle => 'Tu terminal SSH';

  @override
  String get vigiaOnboardIntro =>
      'El vault es tu almacén de claves y conexiones. Elige cómo protegerlo en este equipo.';

  @override
  String get vigiaPlainConfirm => '¿Continuar sin cifrar el vault?';

  @override
  String get vigiaPlainWarning =>
      'Cualquiera con acceso a los archivos de tu usuario podrá leer tus datos. Puedes volver y elegir una opción con cifrado.';

  @override
  String get vigiaStartRecovery => 'Recuperar con el kit';

  @override
  String get vigiaLockedBody =>
      'Introduce la contraseña de tu vault para volver a Vaelik.';

  @override
  String get vigiaRecoveryHelp =>
      'Usa el kit de recuperación que guardaste al proteger tu vault.';

  @override
  String get vigiaAccountPreview => 'Cuenta y Sync · Demo';

  @override
  String get vigiaRecipients => 'Destinos de difusión';

  @override
  String vigiaBroadcastCount(int on, int total) {
    return 'Difusión · $on/$total';
  }

  @override
  String get vigiaLeaveBroadcast => 'Salir';

  @override
  String get vigiaOrganization => 'Organización';

  @override
  String get vigiaAnotherLocal => 'Otra terminal local';

  @override
  String get vigiaMoreSettings => 'Más opciones';

  @override
  String get vigiaMoveHere => 'Mover una pestaña aquí';

  @override
  String get vigiaRepeatSession => 'Repetir el origen';

  @override
  String get vigiaSplitTitle => 'Abrir en este panel';

  @override
  String get vigiaResumeSession => 'Volver a la sesión';

  @override
  String get vigiaPalettePrompt => 'Busca un host, una pestaña o un comando…';

  @override
  String vigiaNewTo(String host) {
    return 'Nueva conexión a $host';
  }

  @override
  String get vigiaPaletteRun => 'Ejecutar';

  @override
  String get vigiaPaletteNoMatch => 'Prueba con otro nombre o dirección.';

  @override
  String vigiaTabAt(int n) {
    return 'Pestaña $n';
  }

  @override
  String get vigiaCancelled => 'Conexión cancelada';

  @override
  String vigiaUntrusted(String host) {
    return 'Has rechazado la clave de $host. Vaelik ha cancelado la conexión sin guardar la clave.';
  }

  @override
  String get vigiaBackHosts => 'Volver a Hosts';

  @override
  String get vigiaCheckTarget => 'Revisar destino';

  @override
  String get vigiaCheckAddress =>
      'Comprueba la dirección y el puerto antes de volver a conectar.';

  @override
  String get vigiaDenied => 'No se ha verificado la identidad';

  @override
  String get vigiaCancelledNote =>
      'Se detuvo el intento. Puedes volver a conectar cuando quieras.';

  @override
  String vigiaCloseGroup(int count) {
    return 'Cerrar la pestaña y sus $count paneles';
  }

  @override
  String vigiaCloseTabNamed(String tab) {
    return 'Cerrar pestaña «$tab»';
  }

  @override
  String vigiaWholeTabNamed(String tab, int count) {
    return 'Cerrar pestaña «$tab» con $count paneles';
  }

  @override
  String vigiaClosePrompt(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'las $count pestañas',
      one: 'esta pestaña',
    );
    return '¿Cerrar $_temp0?';
  }

  @override
  String vigiaCloseAffected(int panes, int sessions) {
    String _temp0 = intl.Intl.pluralLogic(
      panes,
      locale: localeName,
      other: 'Se cerrarán $panes paneles',
      one: 'Se cerrará 1 panel',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sessions,
      locale: localeName,
      other: '$sessions sesiones activas',
      one: '1 sesión activa',
    );
    return '$_temp0 con $_temp1.';
  }

  @override
  String get vigiaReopenNotice =>
      'Al reabrir la disposición se crean conexiones nuevas. Los procesos en curso pueden detenerse.';

  @override
  String get vigiaReopenLayout => 'Reabrir con conexiones nuevas';

  @override
  String get vigiaCloseShortcut =>
      'Cerrar el panel activo o la pestaña si no hay división';

  @override
  String vigiaClosePanePrompt(String name) {
    return '¿Cerrar el panel «$name»?';
  }

  @override
  String vigiaCloseTabPrompt(String name) {
    return '¿Cerrar la pestaña «$name»?';
  }

  @override
  String get vigiaMenuSession => 'Sesión';

  @override
  String get vigiaMenuPane => 'Panel';

  @override
  String get vigiaMoveTabLeft => 'Mover pestaña a la izquierda';

  @override
  String get vigiaMoveTabRight => 'Mover pestaña a la derecha';

  @override
  String get vigiaGoLeft => 'Ir al panel izquierdo';

  @override
  String get vigiaGoRight => 'Ir al panel derecho';

  @override
  String get vigiaGoUp => 'Ir al panel superior';

  @override
  String get vigiaGoDown => 'Ir al panel inferior';

  @override
  String get vigiaLocalPort => 'Puerto local';

  @override
  String get vigiaServerPort => 'Puerto remoto';

  @override
  String get vigiaDestinationPort => 'Puerto de destino';

  @override
  String get vigiaTunnelIntroLocal =>
      'Abre un puerto en este equipo para acceder a un servicio a través de SSH.';

  @override
  String get vigiaTunnelIntroRemote =>
      'Expón en el servidor un servicio accesible desde este equipo.';

  @override
  String get vigiaTunnelIntroProxy =>
      'Crea un proxy SOCKS5 en este equipo. El host SSH se conecta a los destinos que elija cada aplicación.';

  @override
  String get vigiaTunnelHost => 'Host SSH';

  @override
  String get vigiaTunnelComplete =>
      'Elige un host e indica los dos puertos y el destino.';

  @override
  String get vigiaTunnelPorts => 'Indica los dos puertos y el destino.';

  @override
  String get vigiaTunnelProxy => 'Elige un host y completa el puerto local.';

  @override
  String get vigiaTunnelListen => 'Indica el puerto local para el proxy.';

  @override
  String get vigiaOpenWithHost => 'Abrir al conectar con el host';

  @override
  String get vigiaSnippetEditor =>
      'Elige cómo enviar el comando. Guardarlo no lo ejecuta.';

  @override
  String get vigiaSnippetMode => 'Al enviar';

  @override
  String get vigiaSnippetReview => 'Insertar para revisar';

  @override
  String get vigiaSnippetExecute => 'Ejecutar al enviar';

  @override
  String get vigiaSnippetReviewNote =>
      'Vaelik inserta el texto sin añadir Intro. Revisa los saltos de línea antes de pegarlo.';

  @override
  String get vigiaSnippetExecuteNote =>
      'Vaelik añade Intro al final del comando. Comprueba los destinatarios antes de enviarlo.';

  @override
  String get vigiaSnippetNoTargets =>
      'El destino se elige al enviar. Ahora solo se guardará el snippet.';

  @override
  String vigiaSnippetPreview(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count destinatarios en la sesión actual',
      one: '1 destinatario en la sesión actual',
    );
    return '$_temp0';
  }

  @override
  String get vigiaCommandExample => 'uptime';

  @override
  String vigiaLogSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sesiones',
      one: '1 sesión',
    );
    return '$_temp0';
  }

  @override
  String vigiaRecordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count grabaciones',
      one: '1 grabación',
    );
    return '$_temp0';
  }

  @override
  String get vigiaWithRecording => 'Con grabación';

  @override
  String get vigiaLogsRecords =>
      'Cada sesión conserva el destino, la hora y la duración. Solo las grabaciones guardan lo que aparece en pantalla.';

  @override
  String get vigiaLogsSeparate =>
      'El historial de comandos se gestiona por separado. Las exportaciones de grabaciones pueden contener datos visibles en el terminal y quedan fuera del vault.';

  @override
  String get vigiaLogsDelete =>
      'Se borrarán las entradas cerradas y sus grabaciones, incluidas las guardadas. Se conservan las sesiones abiertas, el historial de comandos y los archivos exportados. No se puede deshacer.';

  @override
  String get vigiaLogsNoRecording =>
      'Solo se guardaron los datos de la sesión. No hay grabación para reproducir o exportar.';

  @override
  String get vigiaEmptyTunnels =>
      'Conecta un puerto de este equipo con un servicio a través de un host SSH.';

  @override
  String get vigiaNoTunnelHosts =>
      'Añade un host SSH o importa tu configuración para crear el primer túnel.';

  @override
  String get vigiaEmptyIdentity =>
      'Guarda el usuario y las claves que compartan varios hosts.';

  @override
  String get vigiaEmptyKeys =>
      'Crea un par de claves o importa una clave que ya uses para conectarte.';

  @override
  String get vigiaNoSpaceHosts =>
      'Añade un host o abre una sesión para guardar tu primer espacio.';

  @override
  String get vigiaSaveLayout =>
      'Guarda ahora las pestañas y los paneles que tienes abiertos.';

  @override
  String vigiaSnippetVariables(String example) {
    return 'Usa $example para pedir un valor al enviar el comando.';
  }

  @override
  String get vigiaBuiltins => 'Variables del destino';

  @override
  String get vigiaSnippetSecrets =>
      'Evita guardar secretos en el comando. Vaelik guarda el texto tal como lo escribes.';

  @override
  String vigiaBuild(String version, int build) {
    return '$version · Compilación $build';
  }

  @override
  String get vigiaNewsTitle => 'Tu espacio de trabajo';

  @override
  String get vigiaNewsBody =>
      'Retoma una sesión desde Inicio. En Hosts, selecciona una fila para ver el servidor y su entorno antes de conectar. En el terminal, abre Herramientas para insertar un snippet o consultar el historial.';

  @override
  String get vigiaNewsReport =>
      'Para informar de un problema, abre Ajustes › Acerca de Vaelik. Podrás revisar y copiar un informe de diagnóstico.';

  @override
  String get vigiaNewsOlder => 'Ver cambios anteriores';

  @override
  String get vigiaLogsOff => 'Sin grabación';

  @override
  String get vigiaLogsPlay => 'Abrir grabación';

  @override
  String get vigiaLogsHere => 'Abrir en este punto';

  @override
  String get vigiaLogsSearch => 'Busca comandos y texto en las grabaciones';

  @override
  String get vigiaLogsSearchNote =>
      'La búsqueda solo incluye el texto de las grabaciones. Las sesiones grabadas en tmux, GNU Screen o Mosh se pueden reproducir, pero no se pueden buscar por texto.';

  @override
  String get vigiaLogsSaved =>
      'Las sesiones marcadas como guardadas se conservan aunque se supere el límite de tiempo o espacio.';

  @override
  String get vigiaLogsExpiry =>
      'El límite de espacio puede adelantar la eliminación de las sesiones más antiguas. Las guardadas se conservan.';

  @override
  String get vigiaImportIntro =>
      'Revisa los hosts antes de guardarlos. El archivo de origen queda intacto y las contraseñas se omiten.';

  @override
  String get vigiaImportFile => 'Elegir archivo…';

  @override
  String get vigiaImportDrop =>
      'También puedes arrastrar aquí un archivo o una carpeta. Vaelik reconoce el formato.';

  @override
  String get vigiaImportFormats =>
      'CSV, PuTTY, KiTTY, MobaXterm, SecureCRT y Tabby';

  @override
  String get vigiaImportGuide => 'Cómo exportar los datos';

  @override
  String get vigiaImportBackups =>
      'Para restaurar una copia .vaelik, abre Ajustes › Seguridad. La restauración requiere un vault vacío.';

  @override
  String get vigiaImportOne =>
      'Selecciona un solo archivo o una sola carpeta para revisar su contenido.';

  @override
  String get vigiaImportUnavailable =>
      'No se pudo abrir el selector del sistema. Vuelve a intentarlo o arrastra el archivo aquí.';

  @override
  String get vigiaImportNone =>
      'No se han encontrado configuraciones compatibles en este equipo.';

  @override
  String vigiaPreviewPick(int selected, int total) {
    return '$selected de $total para importar';
  }

  @override
  String vigiaContrastText(String ratio) {
    return 'Texto normal del terminal sobre su fondo · $ratio:1. Cumple el objetivo de 4,5:1.';
  }

  @override
  String vigiaContrastLow(String ratio) {
    return 'Texto normal del terminal sobre su fondo · $ratio:1. Está por debajo de 4,5:1.';
  }

  @override
  String vigiaSnippetParameters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count variables',
      one: '1 variable',
    );
    return '$_temp0';
  }

  @override
  String get vigiaGuideStart => 'Primeros pasos';

  @override
  String get vigiaGuideGo => 'Ir a Inicio';

  @override
  String get vigiaGuideConnect =>
      'Escribe la dirección de un servidor o guarda un host.';

  @override
  String get vigiaGuideImport => 'Importar hosts';

  @override
  String get vigiaGuideImportHint =>
      'Revisa tu configuración SSH o un archivo de otra aplicación.';

  @override
  String get vigiaGuideRestore => 'Restaurar una copia';

  @override
  String get vigiaGuideRestoreHint =>
      'Recupera tus datos de Vaelik antes de añadir hosts.';

  @override
  String get vigiaGuidePersonalize => 'Elegir aspecto';

  @override
  String get vigiaGuideTheme => 'Elige el aspecto de Vaelik';

  @override
  String get vigiaGuideShortcuts => 'Atajos de teclado';

  @override
  String get vigiaSetupVault => 'Crear contraseña y kit';

  @override
  String get vigiaPrepareKit => 'Preparar kit';

  @override
  String get vigiaCheckKit => 'Comprueba tu kit';

  @override
  String get vigiaCheckKitHint =>
      'Escribe los grupos 3 y 12 de la copia que guardaste. Esta comprobación confirma que puedes leerla.';

  @override
  String get vigiaVaultScope =>
      'El vault protege tus hosts, claves, credenciales, historial, conexiones recientes y registros. Vaelik solo copia archivos SSH externos si se lo pides.';

  @override
  String get vigiaVaultCompatibility =>
      'Al confirmar el kit se activará el cifrado. Las versiones antiguas no podrán abrir el vault y Vaelik no creará una copia sin cifrar.';

  @override
  String vigiaSystemBody(String name) {
    return 'Vaelik ejecutará un comando en «$name» para leer /etc/os-release e identificar el sistema. Lo hará ahora si hay una sesión y en las próximas conexiones. Puedes desactivarlo en los ajustes del host.';
  }

  @override
  String get vigiaSystemEnable => 'Activar lectura';

  @override
  String get vigiaHostChanged =>
      'El host ha cambiado. Vuelve a abrir la ficha para revisar el destino.';
}
