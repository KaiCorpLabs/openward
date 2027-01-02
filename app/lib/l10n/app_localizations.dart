import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('es'),
  ];

  /// No description provided for @about.
  ///
  /// In es, this message translates to:
  /// **'Acerca de'**
  String get about;

  /// No description provided for @accessibility.
  ///
  /// In es, this message translates to:
  /// **'Accesibilidad'**
  String get accessibility;

  /// No description provided for @add.
  ///
  /// In es, this message translates to:
  /// **'Añadir'**
  String get add;

  /// No description provided for @addCertificate.
  ///
  /// In es, this message translates to:
  /// **'+ Añadir certificado'**
  String get addCertificate;

  /// No description provided for @addFavorite.
  ///
  /// In es, this message translates to:
  /// **'Añadir a favoritos'**
  String get addFavorite;

  /// No description provided for @addKeyEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Añadir clave…'**
  String get addKeyEllipsis;

  /// No description provided for @addressInvalid.
  ///
  /// In es, this message translates to:
  /// **'Escribe solo el nombre o la dirección del servidor, sin espacios.'**
  String get addressInvalid;

  /// No description provided for @addressWithPassword.
  ///
  /// In es, this message translates to:
  /// **'Quita la contraseña de la dirección: se pide al conectar. Si el usuario lleva «:», guarda el host y escríbelo en su campo.'**
  String get addressWithPassword;

  /// No description provided for @addSavedHost.
  ///
  /// In es, this message translates to:
  /// **'Añadir un host guardado'**
  String get addSavedHost;

  /// No description provided for @addTag.
  ///
  /// In es, this message translates to:
  /// **'Añadir'**
  String get addTag;

  /// No description provided for @address.
  ///
  /// In es, this message translates to:
  /// **'Dirección'**
  String get address;

  /// No description provided for @addressHint.
  ///
  /// In es, this message translates to:
  /// **'servidor.example.com o 10.0.0.5'**
  String get addressHint;

  /// No description provided for @advanced.
  ///
  /// In es, this message translates to:
  /// **'Avanzado'**
  String get advanced;

  /// No description provided for @advancedList.
  ///
  /// In es, this message translates to:
  /// **'proxy, claves del host, sesión persistente, Mosh, terminal, variables, snippet al conectar, comprobación, agente y su reenvío'**
  String get advancedList;

  /// No description provided for @advancedListSerial.
  ///
  /// In es, this message translates to:
  /// **'terminal, snippet al conectar y registro de sesión'**
  String get advancedListSerial;

  /// No description provided for @advancedListTelnet.
  ///
  /// In es, this message translates to:
  /// **'proxy, terminal, registro de sesión y tiempo para conectar'**
  String get advancedListTelnet;

  /// No description provided for @advancedSetHere.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 cambiado aquí} other{{count} cambiados aquí}}'**
  String advancedSetHere(int count);

  /// No description provided for @agent.
  ///
  /// In es, this message translates to:
  /// **'Agente SSH'**
  String get agent;

  /// No description provided for @agentForward.
  ///
  /// In es, this message translates to:
  /// **'Reenviar el agente'**
  String get agentForward;

  /// No description provided for @agentForwardInfo.
  ///
  /// In es, this message translates to:
  /// **'Sí: este servidor puede usar tus claves mientras dure la conexión'**
  String get agentForwardInfo;

  /// No description provided for @agentForwardNote.
  ///
  /// In es, this message translates to:
  /// **'Mientras dure la conexión, ese servidor y quien lo administre pueden usar las claves de tu agente. Actívalo solo si confías en él.'**
  String get agentForwardNote;

  /// No description provided for @agentNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get agentNone;

  /// No description provided for @agentOtherSocket.
  ///
  /// In es, this message translates to:
  /// **'Otro socket'**
  String get agentOtherSocket;

  /// No description provided for @agentShort.
  ///
  /// In es, this message translates to:
  /// **'Agente'**
  String get agentShort;

  /// No description provided for @agentSocket.
  ///
  /// In es, this message translates to:
  /// **'Otro socket…'**
  String get agentSocket;

  /// No description provided for @agentSystem.
  ///
  /// In es, this message translates to:
  /// **'El del sistema'**
  String get agentSystem;

  /// No description provided for @agoDays.
  ///
  /// In es, this message translates to:
  /// **'hace {count} d'**
  String agoDays(int count);

  /// No description provided for @agoHours.
  ///
  /// In es, this message translates to:
  /// **'hace {count} h'**
  String agoHours(int count);

  /// No description provided for @agoMinutes.
  ///
  /// In es, this message translates to:
  /// **'hace {count} min'**
  String agoMinutes(int count);

  /// No description provided for @agoNow.
  ///
  /// In es, this message translates to:
  /// **'ahora'**
  String get agoNow;

  /// No description provided for @allCount.
  ///
  /// In es, this message translates to:
  /// **'Todas · {count}'**
  String allCount(int count);

  /// No description provided for @alreadyImported.
  ///
  /// In es, this message translates to:
  /// **'ya importado'**
  String get alreadyImported;

  /// No description provided for @alreadyUses.
  ///
  /// In es, this message translates to:
  /// **'Ya la usa'**
  String get alreadyUses;

  /// No description provided for @alsoOnThisComputer.
  ///
  /// In es, this message translates to:
  /// **'También en este equipo'**
  String get alsoOnThisComputer;

  /// No description provided for @announceClosed.
  ///
  /// In es, this message translates to:
  /// **'{name}: desconectado'**
  String announceClosed(String name);

  /// No description provided for @announceAnswering.
  ///
  /// In es, this message translates to:
  /// **'{name} vuelve a responder'**
  String announceAnswering(String name);

  /// No description provided for @announceConnected.
  ///
  /// In es, this message translates to:
  /// **'{name}: conectado'**
  String announceConnected(String name);

  /// No description provided for @announceLogStopped.
  ///
  /// In es, this message translates to:
  /// **'{name}: {what}. Lo que sale ya no se guarda'**
  String announceLogStopped(String name, String what);

  /// No description provided for @announceFailed.
  ///
  /// In es, this message translates to:
  /// **'{name}: no se pudo conectar. {why}'**
  String announceFailed(String name, String why);

  /// No description provided for @announceOutput.
  ///
  /// In es, this message translates to:
  /// **'Leer la salida nueva'**
  String get announceOutput;

  /// No description provided for @announceOutputHelp.
  ///
  /// In es, this message translates to:
  /// **'Con un lector de pantalla, dice lo que sale en el terminal cuando se detiene, tal como se ve: también una contraseña que muestre un programa. No lo hace en los programas a pantalla completa.'**
  String get announceOutputHelp;

  /// No description provided for @announceOutputMore.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 línea más arriba} other{{count} líneas más arriba}}'**
  String announceOutputMore(int count);

  /// No description provided for @announcePrompt.
  ///
  /// In es, this message translates to:
  /// **'{name} pregunta algo antes de seguir'**
  String announcePrompt(String name);

  /// No description provided for @announceReconnecting.
  ///
  /// In es, this message translates to:
  /// **'{name}: se cortó, reconectando'**
  String announceReconnecting(String name);

  /// No description provided for @announceTransferFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha copiado «{name}»: {why}'**
  String announceTransferFailed(String name, String why);

  /// No description provided for @announceTransfersDone.
  ///
  /// In es, this message translates to:
  /// **'{failed, plural, =0{Transferencias terminadas} =1{Transferencias terminadas, 1 con error} other{Transferencias terminadas, {failed} con error}}'**
  String announceTransfersDone(int failed);

  /// No description provided for @announceTunnelFailed.
  ///
  /// In es, this message translates to:
  /// **'El túnel «{name}» no se abrió: {why}'**
  String announceTunnelFailed(String name, String why);

  /// No description provided for @announceTunnelLost.
  ///
  /// In es, this message translates to:
  /// **'Se cortó el túnel «{name}»'**
  String announceTunnelLost(String name);

  /// No description provided for @announceTunnelOpen.
  ///
  /// In es, this message translates to:
  /// **'Túnel «{name}» abierto en el puerto {port}'**
  String announceTunnelOpen(String name, int port);

  /// No description provided for @announceTunnelWaiting.
  ///
  /// In es, this message translates to:
  /// **'El túnel «{name}» se cortó y espera: entrar en {host} pide algo que solo puedes responder tú'**
  String announceTunnelWaiting(String name, String host);

  /// No description provided for @anyDestination.
  ///
  /// In es, this message translates to:
  /// **'Cualquier destino'**
  String get anyDestination;

  /// No description provided for @appearanceStepBody.
  ///
  /// In es, this message translates to:
  /// **'Puedes cambiarlo cuando quieras en Ajustes.'**
  String get appearanceStepBody;

  /// No description provided for @appearanceStepTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Cómo la quieres ver?'**
  String get appearanceStepTitle;

  /// No description provided for @apply.
  ///
  /// In es, this message translates to:
  /// **'Aplicar'**
  String get apply;

  /// No description provided for @asSystem.
  ///
  /// In es, this message translates to:
  /// **'Como el sistema'**
  String get asSystem;

  /// No description provided for @asTyped.
  ///
  /// In es, this message translates to:
  /// **'tal cual, sin guardarlo'**
  String get asTyped;

  /// No description provided for @askedWhenRun.
  ///
  /// In es, this message translates to:
  /// **'Se pregunta al ejecutarlo'**
  String get askedWhenRun;

  /// No description provided for @askedWhenRunHint.
  ///
  /// In es, this message translates to:
  /// **'Sale de lo que escribes entre llaves.'**
  String get askedWhenRunHint;

  /// No description provided for @asks.
  ///
  /// In es, this message translates to:
  /// **'Pregunta'**
  String get asks;

  /// No description provided for @asksNothing.
  ///
  /// In es, this message translates to:
  /// **'No pregunta nada. Escribe {example} donde quieras que pregunte.'**
  String asksNothing(String example);

  /// No description provided for @autocomplete.
  ///
  /// In es, this message translates to:
  /// **'Sugerir mientras escribes'**
  String get autocomplete;

  /// No description provided for @autocompleteHelp.
  ///
  /// In es, this message translates to:
  /// **'En gris, lo que sigue: del historial de este host, de los snippets y de unos comandos comunes. → o Fin lo acepta. Todo en este equipo, sin red. Nada en los editores, dentro de tmux, GNU Screen o Mosh, ni cuando se pide una contraseña.'**
  String get autocompleteHelp;

  /// No description provided for @autocompleteNeedsHistory.
  ///
  /// In es, this message translates to:
  /// **'Necesita el historial de comandos (Ajustes › Registros).'**
  String get autocompleteNeedsHistory;

  /// No description provided for @awayFor.
  ///
  /// In es, this message translates to:
  /// **'{time} fuera'**
  String awayFor(String time);

  /// No description provided for @back.
  ///
  /// In es, this message translates to:
  /// **'Atrás'**
  String get back;

  /// No description provided for @backAgain.
  ///
  /// In es, this message translates to:
  /// **'Conectado de nuevo a {host}'**
  String backAgain(String host);

  /// No description provided for @backspaceControlH.
  ///
  /// In es, this message translates to:
  /// **'Control-H (^H)'**
  String get backspaceControlH;

  /// No description provided for @backspaceDelete.
  ///
  /// In es, this message translates to:
  /// **'DEL (^?), el de hoy'**
  String get backspaceDelete;

  /// No description provided for @backspaceLabel.
  ///
  /// In es, this message translates to:
  /// **'Retroceso'**
  String get backspaceLabel;

  /// No description provided for @backspaceNote.
  ///
  /// In es, this message translates to:
  /// **'Si al borrar el servidor escribe ^? o ^H en vez de borrar, cambia este.'**
  String get backspaceNote;

  /// No description provided for @badgeChanges.
  ///
  /// In es, this message translates to:
  /// **'cambia'**
  String get badgeChanges;

  /// No description provided for @badgeLeaves.
  ///
  /// In es, this message translates to:
  /// **'la deja'**
  String get badgeLeaves;

  /// No description provided for @badgeNew.
  ///
  /// In es, this message translates to:
  /// **'nueva'**
  String get badgeNew;

  /// No description provided for @bellFlash.
  ///
  /// In es, this message translates to:
  /// **'Destello con la campana'**
  String get bellFlash;

  /// No description provided for @bellFlashHelp.
  ///
  /// In es, this message translates to:
  /// **'Cuando un programa hace sonar la campana. Si la pestaña no está delante, se marca igualmente.'**
  String get bellFlashHelp;

  /// No description provided for @bellRang.
  ///
  /// In es, this message translates to:
  /// **'Ha sonado la campana'**
  String get bellRang;

  /// No description provided for @bracesWord.
  ///
  /// In es, this message translates to:
  /// **'llaves'**
  String get bracesWord;

  /// No description provided for @bringsTunnels.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{trae 1 túnel} other{trae {count} túneles}}'**
  String bringsTunnels(int count);

  /// No description provided for @broadcastBanner.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Difusión: lo que escribas va a 1 de {total} paneles ({names}).} other{Difusión: lo que escribas va a {count} de {total} paneles ({names}).}}'**
  String broadcastBanner(int count, int total, String names);

  /// No description provided for @broadcastExit.
  ///
  /// In es, this message translates to:
  /// **'Salir {keys}'**
  String broadcastExit(String keys);

  /// No description provided for @broadcastOff.
  ///
  /// In es, this message translates to:
  /// **'Apagar la difusión'**
  String get broadcastOff;

  /// No description provided for @broadcastOn.
  ///
  /// In es, this message translates to:
  /// **'Difusión en esta pestaña'**
  String get broadcastOn;

  /// No description provided for @broadcastPasteAlways.
  ///
  /// In es, this message translates to:
  /// **'Con la difusión encendida, pegar siempre lo pregunta, aunque sea una línea.'**
  String get broadcastPasteAlways;

  /// No description provided for @broadcastPasteBody.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Va a {names}. Es 1 línea.} other{Va a {names}. Son {count} líneas, y cada una puede ejecutarse al llegar.}}'**
  String broadcastPasteBody(int count, String names);

  /// No description provided for @broadcastPasteTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Pegar en {total} paneles a la vez?'**
  String broadcastPasteTitle(int total);

  /// No description provided for @broadcastStatus.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Difusión · 1 panel} other{Difusión · {count} paneles}}'**
  String broadcastStatus(int count);

  /// No description provided for @bySsh.
  ///
  /// In es, this message translates to:
  /// **'por SSH'**
  String get bySsh;

  /// No description provided for @brokenPanel.
  ///
  /// In es, this message translates to:
  /// **'Esta parte de la ventana ha fallado'**
  String get brokenPanel;

  /// No description provided for @cancel.
  ///
  /// In es, this message translates to:
  /// **'Cancelar'**
  String get cancel;

  /// No description provided for @cancelThese.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{No copiar este} other{No copiar estos {count}}}'**
  String cancelThese(int count);

  /// No description provided for @cancelled.
  ///
  /// In es, this message translates to:
  /// **'Cancelado.'**
  String get cancelled;

  /// No description provided for @certCriticalOptions.
  ///
  /// In es, this message translates to:
  /// **'pone condiciones que Vaelik no conoce'**
  String get certCriticalOptions;

  /// No description provided for @checkingCopy.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Comprobando si ya está en el destino…} other{Comprobando si {count} elementos ya están en el destino…}}'**
  String checkingCopy(int count);

  /// No description provided for @cannotConnect.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido conectar con {label}'**
  String cannotConnect(String label);

  /// No description provided for @certExpiredOn.
  ///
  /// In es, this message translates to:
  /// **'caducó el {date}'**
  String certExpiredOn(String date);

  /// No description provided for @certExpiresIn.
  ///
  /// In es, this message translates to:
  /// **'caduca en {days, plural, =1{1 día} other{{days} días}}'**
  String certExpiresIn(int days);

  /// No description provided for @certForever.
  ///
  /// In es, this message translates to:
  /// **'sin caducidad'**
  String get certForever;

  /// No description provided for @certNextToKey.
  ///
  /// In es, this message translates to:
  /// **'Junto a la clave (-cert.pub): se usa sin añadirlo.'**
  String get certNextToKey;

  /// No description provided for @certNoAuthority.
  ///
  /// In es, this message translates to:
  /// **'ninguna @cert-authority de known_hosts cubre este host'**
  String get certNoAuthority;

  /// No description provided for @certNotForHost.
  ///
  /// In es, this message translates to:
  /// **'no se emitió para este nombre'**
  String get certNotForHost;

  /// No description provided for @certNotHost.
  ///
  /// In es, this message translates to:
  /// **'no es un certificado de host'**
  String get certNotHost;

  /// No description provided for @certOutOfDate.
  ///
  /// In es, this message translates to:
  /// **'ha caducado o aún no es válido'**
  String get certOutOfDate;

  /// No description provided for @certUntil.
  ///
  /// In es, this message translates to:
  /// **'hasta el {date}'**
  String certUntil(String date);

  /// No description provided for @certUntrusted.
  ///
  /// In es, this message translates to:
  /// **'no lo firma una autoridad de confianza'**
  String get certUntrusted;

  /// No description provided for @certificate.
  ///
  /// In es, this message translates to:
  /// **'certificado'**
  String get certificate;

  /// No description provided for @certificateExpired.
  ///
  /// In es, this message translates to:
  /// **'certificado caducado'**
  String get certificateExpired;

  /// No description provided for @certificateFiles.
  ///
  /// In es, this message translates to:
  /// **'Certificados'**
  String get certificateFiles;

  /// No description provided for @certificateFilesHelp.
  ///
  /// In es, this message translates to:
  /// **'Una ruta por línea. Vacío: ninguno. El que está junto a la clave (-cert.pub) se usa sin añadirlo.'**
  String get certificateFilesHelp;

  /// No description provided for @certificateFilesNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get certificateFilesNone;

  /// No description provided for @certificateTitle.
  ///
  /// In es, this message translates to:
  /// **'Certificado'**
  String get certificateTitle;

  /// No description provided for @change.
  ///
  /// In es, this message translates to:
  /// **'Cambiar'**
  String get change;

  /// No description provided for @changedMeanwhile.
  ///
  /// In es, this message translates to:
  /// **'Otro cambio ha llegado antes: cierra y vuelve a abrir el editor.'**
  String get changedMeanwhile;

  /// No description provided for @checkNoAddress.
  ///
  /// In es, this message translates to:
  /// **'{label} no tiene dirección y no se ha importado.'**
  String checkNoAddress(String label);

  /// No description provided for @checkNotImported.
  ///
  /// In es, this message translates to:
  /// **'{label} usa {protocol} y no se ha importado.'**
  String checkNotImported(String label, String protocol);

  /// No description provided for @checkTitle.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Revisa 1 cosa} other{Revisa {count} cosas}}'**
  String checkTitle(int count);

  /// No description provided for @checkWithoutKey.
  ///
  /// In es, this message translates to:
  /// **'«{label}» se ha quedado sin clave: la suya no está en ~/.ssh.'**
  String checkWithoutKey(String label);

  /// No description provided for @checkKeyExposed.
  ///
  /// In es, this message translates to:
  /// **'{path}: otros usuarios de este equipo pueden leer esta clave. Cambia los permisos del archivo.'**
  String checkKeyExposed(String path);

  /// No description provided for @checkedFingerprint.
  ///
  /// In es, this message translates to:
  /// **'He comprobado la huella nueva'**
  String get checkedFingerprint;

  /// No description provided for @choiceKeepBoth.
  ///
  /// In es, this message translates to:
  /// **'Mantener los dos'**
  String get choiceKeepBoth;

  /// No description provided for @choiceNewer.
  ///
  /// In es, this message translates to:
  /// **'Solo si el mío es más nuevo'**
  String get choiceNewer;

  /// No description provided for @choiceReplace.
  ///
  /// In es, this message translates to:
  /// **'Reemplazar'**
  String get choiceReplace;

  /// No description provided for @choiceSkip.
  ///
  /// In es, this message translates to:
  /// **'Saltar'**
  String get choiceSkip;

  /// No description provided for @chooseExportedFile.
  ///
  /// In es, this message translates to:
  /// **'Elige el archivo exportado'**
  String get chooseExportedFile;

  /// No description provided for @chooseFile.
  ///
  /// In es, this message translates to:
  /// **'Elegir…'**
  String get chooseFile;

  /// No description provided for @cipher.
  ///
  /// In es, this message translates to:
  /// **'Cifrado'**
  String get cipher;

  /// No description provided for @clear.
  ///
  /// In es, this message translates to:
  /// **'Quitar'**
  String get clear;

  /// No description provided for @clearAction.
  ///
  /// In es, this message translates to:
  /// **'Borrar'**
  String get clearAction;

  /// No description provided for @clearFilter.
  ///
  /// In es, this message translates to:
  /// **'Quitar el filtro'**
  String get clearFilter;

  /// No description provided for @clearFailed.
  ///
  /// In es, this message translates to:
  /// **'Quitar las fallidas'**
  String get clearFailed;

  /// No description provided for @clearFinished.
  ///
  /// In es, this message translates to:
  /// **'Quitar las terminadas'**
  String get clearFinished;

  /// No description provided for @clearHistory.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{Borrar el historial} =1{Borrar 1 comando} other{Borrar {count} comandos}}'**
  String clearHistory(int count);

  /// No description provided for @clearHistoryBody.
  ///
  /// In es, this message translates to:
  /// **'Los comandos que la paleta recuerda se olvidan, en todos los hosts.'**
  String get clearHistoryBody;

  /// No description provided for @clearHistoryTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Borrar el historial de comandos?'**
  String get clearHistoryTitle;

  /// No description provided for @clearRecent.
  ///
  /// In es, this message translates to:
  /// **'Borrar ({count})'**
  String clearRecent(int count);

  /// No description provided for @clearRecentBody.
  ///
  /// In es, this message translates to:
  /// **'La lista de la página de inicio y de la paleta queda vacía. Los hosts guardados no cambian.'**
  String get clearRecentBody;

  /// No description provided for @clearRecentTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Borrar las conexiones recientes?'**
  String get clearRecentTitle;

  /// No description provided for @clearScrollback.
  ///
  /// In es, this message translates to:
  /// **'Limpiar el búfer'**
  String get clearScrollback;

  /// No description provided for @clearSelection.
  ///
  /// In es, this message translates to:
  /// **'Quitar la selección'**
  String get clearSelection;

  /// No description provided for @close.
  ///
  /// In es, this message translates to:
  /// **'Cerrar'**
  String get close;

  /// No description provided for @closeAction.
  ///
  /// In es, this message translates to:
  /// **'Cerrar'**
  String get closeAction;

  /// No description provided for @closeMarkedMany.
  ///
  /// In es, this message translates to:
  /// **'¿Cerrar {count} sesiones conectadas?'**
  String closeMarkedMany(int count);

  /// No description provided for @closeMarkedManyBody.
  ///
  /// In es, this message translates to:
  /// **'Son de entornos marcados: {names}.'**
  String closeMarkedManyBody(String names);

  /// No description provided for @closeMarkedOne.
  ///
  /// In es, this message translates to:
  /// **'¿Cerrar «{label}»?'**
  String closeMarkedOne(String label);

  /// No description provided for @closeMarkedOneBody.
  ///
  /// In es, this message translates to:
  /// **'Está conectada a un host de {env}: lo que esté en marcha en ella se corta.'**
  String closeMarkedOneBody(String env);

  /// No description provided for @closeOtherTabs.
  ///
  /// In es, this message translates to:
  /// **'Cerrar las demás'**
  String get closeOtherTabs;

  /// No description provided for @closePane.
  ///
  /// In es, this message translates to:
  /// **'Cerrar el panel'**
  String get closePane;

  /// No description provided for @closeTab.
  ///
  /// In es, this message translates to:
  /// **'Cerrar la pestaña'**
  String get closeTab;

  /// No description provided for @closeTabs.
  ///
  /// In es, this message translates to:
  /// **'Cerrar las {count}'**
  String closeTabs(int count);

  /// No description provided for @closeTheTab.
  ///
  /// In es, this message translates to:
  /// **'Cerrar la pestaña'**
  String get closeTheTab;

  /// No description provided for @colModified.
  ///
  /// In es, this message translates to:
  /// **'Modificado'**
  String get colModified;

  /// No description provided for @colName.
  ///
  /// In es, this message translates to:
  /// **'Nombre'**
  String get colName;

  /// No description provided for @colPermissions.
  ///
  /// In es, this message translates to:
  /// **'Permisos'**
  String get colPermissions;

  /// No description provided for @colSize.
  ///
  /// In es, this message translates to:
  /// **'Tamaño'**
  String get colSize;

  /// No description provided for @collapse.
  ///
  /// In es, this message translates to:
  /// **'Plegar'**
  String get collapse;

  /// No description provided for @colorBlue.
  ///
  /// In es, this message translates to:
  /// **'Azul'**
  String get colorBlue;

  /// No description provided for @colorBrightBlue.
  ///
  /// In es, this message translates to:
  /// **'Azul claro'**
  String get colorBrightBlue;

  /// No description provided for @colorBrightCyan.
  ///
  /// In es, this message translates to:
  /// **'Cian claro'**
  String get colorBrightCyan;

  /// No description provided for @colorBrightGreen.
  ///
  /// In es, this message translates to:
  /// **'Verde claro'**
  String get colorBrightGreen;

  /// No description provided for @colorBrightMagenta.
  ///
  /// In es, this message translates to:
  /// **'Magenta claro'**
  String get colorBrightMagenta;

  /// No description provided for @colorBrightRed.
  ///
  /// In es, this message translates to:
  /// **'Rojo claro'**
  String get colorBrightRed;

  /// No description provided for @colorBrightYellow.
  ///
  /// In es, this message translates to:
  /// **'Amarillo claro'**
  String get colorBrightYellow;

  /// No description provided for @colorCyan.
  ///
  /// In es, this message translates to:
  /// **'Cian'**
  String get colorCyan;

  /// No description provided for @colorGray.
  ///
  /// In es, this message translates to:
  /// **'Gris'**
  String get colorGray;

  /// No description provided for @colorGreen.
  ///
  /// In es, this message translates to:
  /// **'Verde'**
  String get colorGreen;

  /// No description provided for @colorMagenta.
  ///
  /// In es, this message translates to:
  /// **'Magenta'**
  String get colorMagenta;

  /// No description provided for @colorOrange.
  ///
  /// In es, this message translates to:
  /// **'Naranja'**
  String get colorOrange;

  /// No description provided for @colorPink.
  ///
  /// In es, this message translates to:
  /// **'Rosa'**
  String get colorPink;

  /// No description provided for @colorRed.
  ///
  /// In es, this message translates to:
  /// **'Rojo'**
  String get colorRed;

  /// No description provided for @colorViolet.
  ///
  /// In es, this message translates to:
  /// **'Violeta'**
  String get colorViolet;

  /// No description provided for @colorYellow.
  ///
  /// In es, this message translates to:
  /// **'Amarillo'**
  String get colorYellow;

  /// No description provided for @comebackLine.
  ///
  /// In es, this message translates to:
  /// **'conectado de nuevo a las {time} · estuvo fuera {away} · terminal nuevo'**
  String comebackLine(String time, String away);

  /// No description provided for @comingFromOther.
  ///
  /// In es, this message translates to:
  /// **'¿Vienes de PuTTY, MobaXterm o SecureCRT?'**
  String get comingFromOther;

  /// No description provided for @command.
  ///
  /// In es, this message translates to:
  /// **'Comando'**
  String get command;

  /// No description provided for @commandHint.
  ///
  /// In es, this message translates to:
  /// **'Cada línea se envía como si la escribieras. Para escribir {open} tal cual, pon {escaped}.'**
  String commandHint(String open, String escaped);

  /// No description provided for @commandHistory.
  ///
  /// In es, this message translates to:
  /// **'Historial de comandos'**
  String get commandHistory;

  /// No description provided for @commandHistoryHelp.
  ///
  /// In es, this message translates to:
  /// **'Lo que ejecutas en los terminales se guarda en este equipo (nunca en el vault) para buscarlo y repetirlo con {keys}. Nunca se guarda lo que la pantalla no muestra, como una contraseña, ni lo que empieza por un espacio. Dentro de tmux, GNU Screen o Mosh no hay historial: Vaelik no puede seguir ahí lo que escribes.'**
  String commandHistoryHelp(String keys);

  /// No description provided for @commandNotSent.
  ///
  /// In es, this message translates to:
  /// **'Este comando no se ha enviado. Si vuelves a intentarlo, no se enviará:'**
  String get commandNotSent;

  /// No description provided for @commandPalette.
  ///
  /// In es, this message translates to:
  /// **'Paleta de comandos'**
  String get commandPalette;

  /// No description provided for @commandWaiting.
  ///
  /// In es, this message translates to:
  /// **'Al conectar se enviará este comando:'**
  String get commandWaiting;

  /// No description provided for @commandWaitingTyped.
  ///
  /// In es, this message translates to:
  /// **'Al conectar se dejará escrito este comando:'**
  String get commandWaitingTyped;

  /// No description provided for @conflictChoose.
  ///
  /// In es, this message translates to:
  /// **'. Elige qué hacer con cada uno:'**
  String get conflictChoose;

  /// No description provided for @conflictCopy.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, other{Copiar {count}}}'**
  String conflictCopy(int count);

  /// No description provided for @conflictFile.
  ///
  /// In es, this message translates to:
  /// **'Fichero'**
  String get conflictFile;

  /// No description provided for @conflictFolder.
  ///
  /// In es, this message translates to:
  /// **'carpeta'**
  String get conflictFolder;

  /// No description provided for @conflictIn.
  ///
  /// In es, this message translates to:
  /// **'En '**
  String get conflictIn;

  /// No description provided for @conflictLink.
  ///
  /// In es, this message translates to:
  /// **'enlace'**
  String get conflictLink;

  /// No description provided for @conflictMerge.
  ///
  /// In es, this message translates to:
  /// **'las dos carpetas se juntan'**
  String get conflictMerge;

  /// No description provided for @conflictMixed.
  ///
  /// In es, this message translates to:
  /// **'una carpeta y un fichero no se reemplazan'**
  String get conflictMixed;

  /// No description provided for @conflictReplace.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, other{Reemplazar {count}}}'**
  String conflictReplace(int count);

  /// No description provided for @conflictRest.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{. El otro se copia ya. Elige qué hacer con cada uno:} other{. Los otros {count} se copian ya. Elige qué hacer con cada uno:}}'**
  String conflictRest(int count);

  /// No description provided for @conflictSame.
  ///
  /// In es, this message translates to:
  /// **'igual tamaño y fecha'**
  String get conflictSame;

  /// No description provided for @conflictSkip.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Saltar, no copiarlo} other{Saltar los {count}}}'**
  String conflictSkip(int count);

  /// No description provided for @conflictSkipped.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 sin copiar: ya estaba en {where}.} other{{count} sin copiar: ya estaban en {where}.}}'**
  String conflictSkipped(int count, String where);

  /// No description provided for @conflictAndSkip.
  ///
  /// In es, this message translates to:
  /// **'{action} y saltar {count}'**
  String conflictAndSkip(String action, int count);

  /// No description provided for @conflictTheirs.
  ///
  /// In es, this message translates to:
  /// **'En {where}'**
  String conflictTheirs(String where);

  /// No description provided for @conflictTheirsNewer.
  ///
  /// In es, this message translates to:
  /// **'el de {where} es más nuevo'**
  String conflictTheirsNewer(String where);

  /// No description provided for @conflictTitle.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 de los {total} ya existe en {where}} other{{count} de los {total} ya existen en {where}}}'**
  String conflictTitle(int count, int total, String where);

  /// No description provided for @conflictTitleOne.
  ///
  /// In es, this message translates to:
  /// **'Ya existe en {where}'**
  String conflictTitleOne(String where);

  /// No description provided for @conflictUnasked.
  ///
  /// In es, this message translates to:
  /// **'No se ha copiado nada: en {where} ya hay algo con el mismo nombre.'**
  String conflictUnasked(String where);

  /// No description provided for @connectionElsewhere.
  ///
  /// In es, this message translates to:
  /// **'No se ha hecho nada: la conexión es ahora con otro servidor o con otro usuario.'**
  String get connectionElsewhere;

  /// No description provided for @conflictWhat.
  ///
  /// In es, this message translates to:
  /// **'Qué hacer'**
  String get conflictWhat;

  /// No description provided for @conflictYours.
  ///
  /// In es, this message translates to:
  /// **'El tuyo'**
  String get conflictYours;

  /// No description provided for @conflictYoursNewer.
  ///
  /// In es, this message translates to:
  /// **'el tuyo es más nuevo'**
  String get conflictYoursNewer;

  /// No description provided for @connect.
  ///
  /// In es, this message translates to:
  /// **'Conectar'**
  String get connect;

  /// No description provided for @connectTimeoutAfter.
  ///
  /// In es, this message translates to:
  /// **'Se rinde a los {seconds} s sin respuesta'**
  String connectTimeoutAfter(int seconds);

  /// No description provided for @connectTimeoutLabel.
  ///
  /// In es, this message translates to:
  /// **'Tiempo para conectar'**
  String get connectTimeoutLabel;

  /// No description provided for @connectToAddress.
  ///
  /// In es, this message translates to:
  /// **'Conectar a {address}'**
  String connectToAddress(String address);

  /// No description provided for @connectingEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Conectando…'**
  String get connectingEllipsis;

  /// No description provided for @connectingTo.
  ///
  /// In es, this message translates to:
  /// **'Conectando con {label}'**
  String connectingTo(String label);

  /// No description provided for @connectionDetails.
  ///
  /// In es, this message translates to:
  /// **'Detalles de la conexión'**
  String get connectionDetails;

  /// No description provided for @connectionHint.
  ///
  /// In es, this message translates to:
  /// **'Lo que no cambies aquí se hereda. Manda lo del host, luego su identidad, luego sus grupos y, al final, los valores por defecto.'**
  String get connectionHint;

  /// No description provided for @connectionLost.
  ///
  /// In es, this message translates to:
  /// **'Se perdió la conexión con {label}{why}.'**
  String connectionLost(String label, String why);

  /// No description provided for @connectionLostTitle.
  ///
  /// In es, this message translates to:
  /// **'Se perdió la conexión con {host}'**
  String connectionLostTitle(String host);

  /// No description provided for @continueLabel.
  ///
  /// In es, this message translates to:
  /// **'Continuar'**
  String get continueLabel;

  /// No description provided for @contrastFails.
  ///
  /// In es, this message translates to:
  /// **'Contraste del texto {ratio}:1. No llega a AA (4,5:1).'**
  String contrastFails(String ratio);

  /// No description provided for @contrastPasses.
  ///
  /// In es, this message translates to:
  /// **'Contraste del texto {ratio}:1. Cumple AA.'**
  String contrastPasses(String ratio);

  /// No description provided for @contrastWarning.
  ///
  /// In es, this message translates to:
  /// **'Con esta combinación, parte del texto no llega al contraste recomendado (queda en {ratio}:1).'**
  String contrastWarning(String ratio);

  /// No description provided for @copy.
  ///
  /// In es, this message translates to:
  /// **'Copiar'**
  String get copy;

  /// No description provided for @copyAction.
  ///
  /// In es, this message translates to:
  /// **'Copiar'**
  String get copyAction;

  /// No description provided for @copyAddress.
  ///
  /// In es, this message translates to:
  /// **'Copiar dirección'**
  String get copyAddress;

  /// No description provided for @copyFingerprint.
  ///
  /// In es, this message translates to:
  /// **'Copiar la huella'**
  String get copyFingerprint;

  /// No description provided for @copyOfName.
  ///
  /// In es, this message translates to:
  /// **'{name} (copia)'**
  String copyOfName(String name);

  /// No description provided for @copyOnSelect.
  ///
  /// In es, this message translates to:
  /// **'Copiar al seleccionar'**
  String get copyOnSelect;

  /// No description provided for @copyOnSelectHelp.
  ///
  /// In es, this message translates to:
  /// **'Lo que seleccionas con el ratón va al portapapeles, sin pulsar copiar.'**
  String get copyOnSelectHelp;

  /// No description provided for @copyPaths.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Copiar la ruta} other{Copiar las {count} rutas}}'**
  String copyPaths(int count);

  /// No description provided for @copyPublicKey.
  ///
  /// In es, this message translates to:
  /// **'Copiar la clave pública'**
  String get copyPublicKey;

  /// No description provided for @copyReport.
  ///
  /// In es, this message translates to:
  /// **'Copiar el informe'**
  String get copyReport;

  /// No description provided for @create.
  ///
  /// In es, this message translates to:
  /// **'Crear'**
  String get create;

  /// No description provided for @csvSpreadsheet.
  ///
  /// In es, this message translates to:
  /// **'CSV (hoja de cálculo)'**
  String get csvSpreadsheet;

  /// No description provided for @ctrlShiftPrefix.
  ///
  /// In es, this message translates to:
  /// **'Ctrl+Mayús+'**
  String get ctrlShiftPrefix;

  /// No description provided for @currentPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso actual'**
  String get currentPassphrase;

  /// No description provided for @cursor.
  ///
  /// In es, this message translates to:
  /// **'Cursor'**
  String get cursor;

  /// No description provided for @cursorBar.
  ///
  /// In es, this message translates to:
  /// **'Barra'**
  String get cursorBar;

  /// No description provided for @cursorBlink.
  ///
  /// In es, this message translates to:
  /// **'Cursor parpadeante'**
  String get cursorBlink;

  /// No description provided for @cursorBlock.
  ///
  /// In es, this message translates to:
  /// **'Bloque'**
  String get cursorBlock;

  /// No description provided for @cursorHelp.
  ///
  /// In es, this message translates to:
  /// **'Mientras el programa no pida otro.'**
  String get cursorHelp;

  /// No description provided for @cursorUnderline.
  ///
  /// In es, this message translates to:
  /// **'Línea'**
  String get cursorUnderline;

  /// No description provided for @customize.
  ///
  /// In es, this message translates to:
  /// **'Personalizar {name}'**
  String customize(String name);

  /// No description provided for @customizeHint.
  ///
  /// In es, this message translates to:
  /// **'Cambia una capa y el resto se queda igual. Los cambios son solo de este tema.'**
  String get customizeHint;

  /// No description provided for @defaultKeys.
  ///
  /// In es, this message translates to:
  /// **'~/.ssh/id_ed25519, id_ecdsa, id_rsa (las habituales)'**
  String get defaultKeys;

  /// No description provided for @defaultValueOptional.
  ///
  /// In es, this message translates to:
  /// **'Valor por defecto (opcional)'**
  String get defaultValueOptional;

  /// No description provided for @delete.
  ///
  /// In es, this message translates to:
  /// **'Eliminar'**
  String get delete;

  /// No description provided for @deleteEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Eliminar…'**
  String get deleteEllipsis;

  /// No description provided for @deleteFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido eliminar: {error}'**
  String deleteFailed(String error);

  /// No description provided for @deleteGroup.
  ///
  /// In es, this message translates to:
  /// **'Eliminar grupo…'**
  String get deleteGroup;

  /// No description provided for @deleteGroupBody.
  ///
  /// In es, this message translates to:
  /// **'Lo que contiene pasa a su grupo padre.'**
  String get deleteGroupBody;

  /// No description provided for @deleteGroupInherit.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host dejará de heredar los ajustes de este grupo.} other{{count} hosts dejarán de heredar los ajustes de este grupo.}}'**
  String deleteGroupInherit(int count);

  /// No description provided for @deleteGroupMark.
  ///
  /// In es, this message translates to:
  /// **'También pierden la marca «{name}», salvo los que tengan la suya.'**
  String deleteGroupMark(String name);

  /// No description provided for @deleteGroupTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar el grupo «{name}»?'**
  String deleteGroupTitle(String name);

  /// No description provided for @deleteHostBody.
  ///
  /// In es, this message translates to:
  /// **'{tunnels, plural, =0{Desaparece de la lista.} =1{Desaparece de la lista, con su túnel.} other{Desaparece de la lista, con sus {tunnels} túneles.}}'**
  String deleteHostBody(int tunnels);

  /// No description provided for @deleteHostTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar el host «{name}»?'**
  String deleteHostTitle(String name);

  /// No description provided for @deleteIdentityBody.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{El host que la usa volverá a heredar el usuario y las claves de su grupo.} other{Los {count} hosts que la usan volverán a heredar el usuario y las claves de sus grupos.}}'**
  String deleteIdentityBody(int count);

  /// No description provided for @deleteIdentityTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar «{name}»?'**
  String deleteIdentityTitle(String name);

  /// No description provided for @deleteIdentityUnused.
  ///
  /// In es, this message translates to:
  /// **'Nadie la usa. Las claves siguen en su sitio: solo se borra la identidad.'**
  String get deleteIdentityUnused;

  /// No description provided for @deleteKeyBody.
  ///
  /// In es, this message translates to:
  /// **'Se borran {path} y su .pub de este equipo. No se puede deshacer: si no tienes otra copia, no podrás volver a entrar con ella.'**
  String deleteKeyBody(String path);

  /// No description provided for @deleteKeyTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar {name}?'**
  String deleteKeyTitle(String name);

  /// No description provided for @deleteKeyUsed.
  ///
  /// In es, this message translates to:
  /// **'La usan {who}: seguirán nombrándola y no podrán entrar con ella.'**
  String deleteKeyUsed(String who);

  /// No description provided for @deleteSnippetInUse.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host lo ejecuta al conectar y dejará de hacerlo.} other{{count} hosts lo ejecutan al conectar y dejarán de hacerlo.}}'**
  String deleteSnippetInUse(int count);

  /// No description provided for @deleteSnippetTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar el snippet «{name}»?'**
  String deleteSnippetTitle(String name);

  /// No description provided for @deleteStoredKeyBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra del vault. No se puede deshacer: si no tienes otra copia, no podrás volver a entrar con ella.'**
  String get deleteStoredKeyBody;

  /// No description provided for @deleteStoredKeyUsed.
  ///
  /// In es, this message translates to:
  /// **'La usan {who}: dejará de estar entre sus claves.'**
  String deleteStoredKeyUsed(String who);

  /// No description provided for @deleteLocalBody.
  ///
  /// In es, this message translates to:
  /// **'Se eliminan de este equipo sin pasar por la papelera: no se puede deshacer.'**
  String get deleteLocalBody;

  /// No description provided for @deleteMany.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar {count} elementos?'**
  String deleteMany(int count);

  /// No description provided for @deleteNotText.
  ///
  /// In es, this message translates to:
  /// **'Dentro hay un nombre que no es texto válido y no se puede eliminar desde aquí: {path}'**
  String deleteNotText(String path);

  /// No description provided for @deleteOne.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar {name}?'**
  String deleteOne(String name);

  /// No description provided for @deleteRemoteBody.
  ///
  /// In es, this message translates to:
  /// **'Se eliminan en {host}. En el servidor no hay papelera: no se puede deshacer.'**
  String deleteRemoteBody(String host);

  /// No description provided for @deleteStopped.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{Cancelado: no se ha eliminado nada.} =1{Cancelado: 1 elemento ya eliminado.} other{Cancelado: {count} elementos ya eliminados.}}'**
  String deleteStopped(int count);

  /// No description provided for @deleteWorkspaceBody.
  ///
  /// In es, this message translates to:
  /// **'Solo se elimina la distribución guardada: los hosts, y lo que esté abierto, se quedan.'**
  String get deleteWorkspaceBody;

  /// No description provided for @deleteWorkspaceTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar «{name}»?'**
  String deleteWorkspaceTitle(String name);

  /// No description provided for @deletedHost.
  ///
  /// In es, this message translates to:
  /// **'(host eliminado)'**
  String get deletedHost;

  /// No description provided for @deletedIdentity.
  ///
  /// In es, this message translates to:
  /// **'(identidad eliminada)'**
  String get deletedIdentity;

  /// No description provided for @deletingDone.
  ///
  /// In es, this message translates to:
  /// **'Eliminado.'**
  String get deletingDone;

  /// No description provided for @deletingPlain.
  ///
  /// In es, this message translates to:
  /// **'Eliminando…'**
  String get deletingPlain;

  /// No description provided for @deletingProgress.
  ///
  /// In es, this message translates to:
  /// **'Eliminando… {done} de {found} encontrados'**
  String deletingProgress(int done, int found);

  /// No description provided for @destination.
  ///
  /// In es, this message translates to:
  /// **'Destino'**
  String get destination;

  /// No description provided for @details.
  ///
  /// In es, this message translates to:
  /// **'Detalles'**
  String get details;

  /// No description provided for @discardChanges.
  ///
  /// In es, this message translates to:
  /// **'Descartar'**
  String get discardChanges;

  /// No description provided for @discardChangesBody.
  ///
  /// In es, this message translates to:
  /// **'Lo que has cambiado en este panel no se ha guardado.'**
  String get discardChangesBody;

  /// No description provided for @discardChangesTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Descartar los cambios?'**
  String get discardChangesTitle;

  /// No description provided for @dividerHint.
  ///
  /// In es, this message translates to:
  /// **'Arrastra para cambiar el tamaño · doble clic: mitad y mitad'**
  String get dividerHint;

  /// No description provided for @dividerLabel.
  ///
  /// In es, this message translates to:
  /// **'Reparto entre paneles'**
  String get dividerLabel;

  /// No description provided for @dontTrust.
  ///
  /// In es, this message translates to:
  /// **'No confiar'**
  String get dontTrust;

  /// No description provided for @download.
  ///
  /// In es, this message translates to:
  /// **'Descarga'**
  String get download;

  /// No description provided for @downloadArrow.
  ///
  /// In es, this message translates to:
  /// **'← Descargar'**
  String get downloadArrow;

  /// No description provided for @downloadTo.
  ///
  /// In es, this message translates to:
  /// **'Descargar a {path}'**
  String downloadTo(String path);

  /// No description provided for @dragPaneHint.
  ///
  /// In es, this message translates to:
  /// **'Arrastra para mover el panel: a otro panel o a la barra de pestañas'**
  String get dragPaneHint;

  /// No description provided for @dragToOrder.
  ///
  /// In es, this message translates to:
  /// **'arrastra para ordenar'**
  String get dragToOrder;

  /// No description provided for @dropAbove.
  ///
  /// In es, this message translates to:
  /// **'encima de {pane}'**
  String dropAbove(String pane);

  /// No description provided for @dropAskFirst.
  ///
  /// In es, this message translates to:
  /// **'Si alguno ya existe, te preguntamos antes de tocarlo.'**
  String get dropAskFirst;

  /// No description provided for @dropBelow.
  ///
  /// In es, this message translates to:
  /// **'debajo de {pane}'**
  String dropBelow(String pane);

  /// No description provided for @dropBottom.
  ///
  /// In es, this message translates to:
  /// **'abajo'**
  String get dropBottom;

  /// No description provided for @dropHereToMove.
  ///
  /// In es, this message translates to:
  /// **'Suéltalo para moverlo aquí'**
  String get dropHereToMove;

  /// No description provided for @dropHostNewTab.
  ///
  /// In es, this message translates to:
  /// **'Soltar aquí: abrir {name} en una pestaña nueva'**
  String dropHostNewTab(String name);

  /// No description provided for @dropLeft.
  ///
  /// In es, this message translates to:
  /// **'a la izquierda'**
  String get dropLeft;

  /// No description provided for @dropLeftOf.
  ///
  /// In es, this message translates to:
  /// **'a la izquierda de {pane}'**
  String dropLeftOf(String pane);

  /// No description provided for @dropMove.
  ///
  /// In es, this message translates to:
  /// **'Soltar: {name} {where}'**
  String dropMove(String name, String where);

  /// No description provided for @dropNewTab.
  ///
  /// In es, this message translates to:
  /// **'Soltar aquí: {name} en una pestaña nueva'**
  String dropNewTab(String name);

  /// No description provided for @dropOpenHost.
  ///
  /// In es, this message translates to:
  /// **'Soltar: abrir {name} {where}'**
  String dropOpenHost(String name, String where);

  /// No description provided for @dropRight.
  ///
  /// In es, this message translates to:
  /// **'a la derecha'**
  String get dropRight;

  /// No description provided for @dropRightOf.
  ///
  /// In es, this message translates to:
  /// **'a la derecha de {pane}'**
  String dropRightOf(String pane);

  /// No description provided for @dropSplitAround.
  ///
  /// In es, this message translates to:
  /// **'Soltar: {name} {where}; {other}, un panel nuevo'**
  String dropSplitAround(String name, String where, String other);

  /// No description provided for @dropTabLast.
  ///
  /// In es, this message translates to:
  /// **'Soltar aquí: {name} al final'**
  String dropTabLast(String name);

  /// No description provided for @dropToDownload.
  ///
  /// In es, this message translates to:
  /// **'Suelta para descargar aquí'**
  String get dropToDownload;

  /// No description provided for @dropToImport.
  ///
  /// In es, this message translates to:
  /// **'O arrastra aquí el archivo o la carpeta: se reconoce solo.'**
  String get dropToImport;

  /// No description provided for @dropToUpload.
  ///
  /// In es, this message translates to:
  /// **'Suelta para subir aquí'**
  String get dropToUpload;

  /// No description provided for @dropTop.
  ///
  /// In es, this message translates to:
  /// **'arriba'**
  String get dropTop;

  /// No description provided for @duplicate.
  ///
  /// In es, this message translates to:
  /// **'Duplicar'**
  String get duplicate;

  /// No description provided for @duplicateTab.
  ///
  /// In es, this message translates to:
  /// **'Duplicar'**
  String get duplicateTab;

  /// No description provided for @durationHours.
  ///
  /// In es, this message translates to:
  /// **'{hours} h {minutes} min'**
  String durationHours(int hours, int minutes);

  /// No description provided for @durationMinSec.
  ///
  /// In es, this message translates to:
  /// **'{minutes} min {seconds} s'**
  String durationMinSec(int minutes, int seconds);

  /// No description provided for @durationMinutes.
  ///
  /// In es, this message translates to:
  /// **'{count} min'**
  String durationMinutes(int count);

  /// No description provided for @durationSec.
  ///
  /// In es, this message translates to:
  /// **'{seconds} s'**
  String durationSec(int seconds);

  /// No description provided for @durationUnderMinute.
  ///
  /// In es, this message translates to:
  /// **'menos de 1 min'**
  String get durationUnderMinute;

  /// No description provided for @dynamicSentence.
  ///
  /// In es, this message translates to:
  /// **'Usa {here} como proxy SOCKS5: las conexiones salen de {host}.'**
  String dynamicSentence(String here, String host);

  /// No description provided for @editCancelled.
  ///
  /// In es, this message translates to:
  /// **'La copia se canceló.'**
  String get editCancelled;

  /// No description provided for @editElsewhere.
  ///
  /// In es, this message translates to:
  /// **'La conexión es ahora con otro servidor o con otro usuario.'**
  String get editElsewhere;

  /// No description provided for @editEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Editar…'**
  String get editEllipsis;

  /// No description provided for @editGroup.
  ///
  /// In es, this message translates to:
  /// **'Editar grupo…'**
  String get editGroup;

  /// No description provided for @editGroupTitle.
  ///
  /// In es, this message translates to:
  /// **'Editar grupo'**
  String get editGroupTitle;

  /// No description provided for @editHostTitle.
  ///
  /// In es, this message translates to:
  /// **'Editar host'**
  String get editHostTitle;

  /// No description provided for @editIdentity.
  ///
  /// In es, this message translates to:
  /// **'Editar identidad'**
  String get editIdentity;

  /// No description provided for @editNoApp.
  ///
  /// In es, this message translates to:
  /// **'Este equipo no ha podido abrirlo con ninguna app. Prueba «Abrir con…».'**
  String get editNoApp;

  /// No description provided for @editNoProgram.
  ///
  /// In es, this message translates to:
  /// **'«{program}» no ha arrancado: puede que no esté instalado o que se llame de otra forma.'**
  String editNoProgram(String program);

  /// No description provided for @editSnippet.
  ///
  /// In es, this message translates to:
  /// **'Editar snippet'**
  String get editSnippet;

  /// No description provided for @editTheIdentity.
  ///
  /// In es, this message translates to:
  /// **'Editar la identidad'**
  String get editTheIdentity;

  /// No description provided for @editTunnel.
  ///
  /// In es, this message translates to:
  /// **'Editar túnel'**
  String get editTunnel;

  /// No description provided for @emptyFolder.
  ///
  /// In es, this message translates to:
  /// **'Esta carpeta está vacía'**
  String get emptyFolder;

  /// No description provided for @emptyPane.
  ///
  /// In es, this message translates to:
  /// **'panel vacío'**
  String get emptyPane;

  /// No description provided for @encodingLabel.
  ///
  /// In es, this message translates to:
  /// **'Codificación'**
  String get encodingLabel;

  /// No description provided for @encodingNote.
  ///
  /// In es, this message translates to:
  /// **'Para equipos y sistemas antiguos que no escriben en UTF-8: si salen letras raras en vez de tildes o líneas, prueba Latin-1 o CP437.'**
  String get encodingNote;

  /// No description provided for @encodingNoteMosh.
  ///
  /// In es, this message translates to:
  /// **'Para equipos y sistemas antiguos que no escriben en UTF-8: si salen letras raras en vez de tildes o líneas, prueba Latin-1 o CP437. Por Mosh siempre es UTF-8.'**
  String get encodingNoteMosh;

  /// No description provided for @envColor.
  ///
  /// In es, this message translates to:
  /// **'Color'**
  String get envColor;

  /// No description provided for @envDialogTitle.
  ///
  /// In es, this message translates to:
  /// **'Otro entorno'**
  String get envDialogTitle;

  /// No description provided for @envHint.
  ///
  /// In es, this message translates to:
  /// **'Marca las pestañas y los terminales de estos hosts con un color y un nombre corto, para no confundir un servidor con otro.'**
  String get envHint;

  /// No description provided for @envInheritors.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Lo hereda el host del grupo; puede cambiarlo.} other{Lo heredan los {count} hosts del grupo y sus subgrupos; cada host puede cambiarlo.}}'**
  String envInheritors(int count);

  /// No description provided for @envName.
  ///
  /// In es, this message translates to:
  /// **'Nombre'**
  String get envName;

  /// No description provided for @envNeedsName.
  ///
  /// In es, this message translates to:
  /// **'Ponle un nombre al entorno.'**
  String get envNeedsName;

  /// No description provided for @envNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get envNone;

  /// No description provided for @envNoneNote.
  ///
  /// In es, this message translates to:
  /// **'sin marca'**
  String get envNoneNote;

  /// No description provided for @envOther.
  ///
  /// In es, this message translates to:
  /// **'Otro, con su nombre y color…'**
  String get envOther;

  /// No description provided for @envPersonal.
  ///
  /// In es, this message translates to:
  /// **'Personal'**
  String get envPersonal;

  /// No description provided for @envPersonalShort.
  ///
  /// In es, this message translates to:
  /// **'casa'**
  String get envPersonalShort;

  /// No description provided for @envPreview.
  ///
  /// In es, this message translates to:
  /// **'Vista previa: una pestaña y un terminal marcados como {name}'**
  String envPreview(String name);

  /// No description provided for @envPreviewHost.
  ///
  /// In es, this message translates to:
  /// **'web-1'**
  String get envPreviewHost;

  /// No description provided for @envProduction.
  ///
  /// In es, this message translates to:
  /// **'Producción'**
  String get envProduction;

  /// No description provided for @envProductionShort.
  ///
  /// In es, this message translates to:
  /// **'prod'**
  String get envProductionShort;

  /// No description provided for @envSameName.
  ///
  /// In es, this message translates to:
  /// **'Ya hay un entorno «{name}» con otro color. El filtro de Hosts los junta.'**
  String envSameName(String name);

  /// No description provided for @envShort.
  ///
  /// In es, this message translates to:
  /// **'Nombre corto'**
  String get envShort;

  /// No description provided for @envShortHelp.
  ///
  /// In es, this message translates to:
  /// **'En las pestañas y en la barra lateral'**
  String get envShortHelp;

  /// No description provided for @envStaging.
  ///
  /// In es, this message translates to:
  /// **'Preproducción'**
  String get envStaging;

  /// No description provided for @envStagingShort.
  ///
  /// In es, this message translates to:
  /// **'pre'**
  String get envStagingShort;

  /// No description provided for @envTesting.
  ///
  /// In es, this message translates to:
  /// **'Pruebas'**
  String get envTesting;

  /// No description provided for @envTestingShort.
  ///
  /// In es, this message translates to:
  /// **'pruebas'**
  String get envTestingShort;

  /// No description provided for @envUse.
  ///
  /// In es, this message translates to:
  /// **'Usar'**
  String get envUse;

  /// No description provided for @envVars.
  ///
  /// In es, this message translates to:
  /// **'Variables'**
  String get envVars;

  /// No description provided for @envVarsHelp.
  ///
  /// In es, this message translates to:
  /// **'Una por línea: NOMBRE=valor. Vacío: ninguna. El servidor solo acepta las que permite su AcceptEnv.'**
  String get envVarsHelp;

  /// No description provided for @envVarsInvalid.
  ///
  /// In es, this message translates to:
  /// **'Cada variable va en su línea, como NOMBRE=valor.'**
  String get envVarsInvalid;

  /// No description provided for @envVarSpills.
  ///
  /// In es, this message translates to:
  /// **'«{name}» ocupa varias líneas y escrita aquí se partiría en varias variables. Quítala entera o deja las variables como estaban.'**
  String envVarSpills(String name);

  /// No description provided for @envVarsNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguna'**
  String get envVarsNone;

  /// No description provided for @environment.
  ///
  /// In es, this message translates to:
  /// **'Entorno'**
  String get environment;

  /// No description provided for @equalizePanes.
  ///
  /// In es, this message translates to:
  /// **'Igualar tamaños'**
  String get equalizePanes;

  /// No description provided for @errConflict.
  ///
  /// In es, this message translates to:
  /// **'ha cambiado mientras tanto'**
  String get errConflict;

  /// No description provided for @errCycle.
  ///
  /// In es, this message translates to:
  /// **'un grupo no puede estar dentro de sí mismo'**
  String get errCycle;

  /// No description provided for @errFileChanged.
  ///
  /// In es, this message translates to:
  /// **'el archivo ha cambiado mientras tanto'**
  String get errFileChanged;

  /// No description provided for @errInUse.
  ///
  /// In es, this message translates to:
  /// **'otros hosts saltan por él'**
  String get errInUse;

  /// No description provided for @errInternal.
  ///
  /// In es, this message translates to:
  /// **'algo ha fallado dentro de Vaelik (más en «Detalles»)'**
  String get errInternal;

  /// No description provided for @errInvalid.
  ///
  /// In es, this message translates to:
  /// **'lo que dice no encaja'**
  String get errInvalid;

  /// No description provided for @errNewerFormat.
  ///
  /// In es, this message translates to:
  /// **'tus datos los escribió una versión más nueva de Vaelik'**
  String get errNewerFormat;

  /// No description provided for @errNotFound.
  ///
  /// In es, this message translates to:
  /// **'ya no existe'**
  String get errNotFound;

  /// No description provided for @errOpenElsewhere.
  ///
  /// In es, this message translates to:
  /// **'otro Vaelik tiene abiertos estos datos'**
  String get errOpenElsewhere;

  /// No description provided for @errStorage.
  ///
  /// In es, this message translates to:
  /// **'el disco no lo ha aceptado'**
  String get errStorage;

  /// No description provided for @errorDetailsHint.
  ///
  /// In es, this message translates to:
  /// **'En inglés, tal como lo dice el núcleo: cópialo si nos informas del problema.'**
  String get errorDetailsHint;

  /// No description provided for @errorDetailsTitle.
  ///
  /// In es, this message translates to:
  /// **'Detalles del error'**
  String get errorDetailsTitle;

  /// No description provided for @exampleVariable.
  ///
  /// In es, this message translates to:
  /// **'nombre'**
  String get exampleVariable;

  /// No description provided for @expand.
  ///
  /// In es, this message translates to:
  /// **'Desplegar'**
  String get expand;

  /// No description provided for @exportEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Exportar…'**
  String get exportEllipsis;

  /// No description provided for @failureAuth.
  ///
  /// In es, this message translates to:
  /// **'{user}@{label} no ha podido autenticarse.'**
  String failureAuth(String user, String label);

  /// No description provided for @failureAuthCertExpired.
  ///
  /// In es, this message translates to:
  /// **'No se pudo entrar como {user} en {host}: el certificado {path} ha caducado; pide uno nuevo.'**
  String failureAuthCertExpired(String user, String host, String path);

  /// No description provided for @failureAuthKeyUnread.
  ///
  /// In es, this message translates to:
  /// **'{user}@{host} no ha podido autenticarse, y la clave {path} no se ha usado: Vaelik no ha podido leerla.'**
  String failureAuthKeyUnread(String user, String host, String path);

  /// No description provided for @failureAuthKeyUnsupported.
  ///
  /// In es, this message translates to:
  /// **'{user}@{host} no ha podido autenticarse, y la clave {path} no se ha usado: está hecha o protegida con {what}, que Vaelik no admite.'**
  String failureAuthKeyUnsupported(
    String user,
    String host,
    String path,
    String what,
  );

  /// No description provided for @failureAuthMethods.
  ///
  /// In es, this message translates to:
  /// **'{user}@{label} no ha podido autenticarse (el servidor acepta: {methods}).'**
  String failureAuthMethods(String user, String label, String methods);

  /// No description provided for @failureAuthOldRsa.
  ///
  /// In es, this message translates to:
  /// **'{user}@{host} no ha podido autenticarse, y la clave RSA no ha servido. Si el servidor es antiguo, puede que pida firmas SHA-1: se permiten en «Avanzado» del host, en «{setting}».'**
  String failureAuthOldRsa(String user, String host, String setting);

  /// No description provided for @failureAuthSecurityKey.
  ///
  /// In es, this message translates to:
  /// **'No se pudo entrar como {user} en {host}: {why}.'**
  String failureAuthSecurityKey(String user, String host, String why);

  /// No description provided for @failureBadCertificate.
  ///
  /// In es, this message translates to:
  /// **'El certificado de {label} no es válido: {reason}.'**
  String failureBadCertificate(String label, String reason);

  /// No description provided for @failureHostKeyChanged.
  ///
  /// In es, this message translates to:
  /// **'La clave de {label} ha cambiado (ahora {fingerprint}). Puede ser un ataque: no se ha conectado.'**
  String failureHostKeyChanged(String label, String fingerprint);

  /// No description provided for @failureHostKeyRejected.
  ///
  /// In es, this message translates to:
  /// **'No se ha confiado en la clave de {label}.'**
  String failureHostKeyRejected(String label);

  /// No description provided for @failureHostKeyRevoked.
  ///
  /// In es, this message translates to:
  /// **'{label} usa una clave revocada ({fingerprint}): se rechaza siempre. Si es un error, quítala de la lista de hosts conocidos.'**
  String failureHostKeyRevoked(String label, String fingerprint);

  /// No description provided for @failureNoSftp.
  ///
  /// In es, this message translates to:
  /// **'{label} no tiene SFTP: al servidor le falta sftp-server.'**
  String failureNoSftp(String label);

  /// No description provided for @failureOther.
  ///
  /// In es, this message translates to:
  /// **'Algo ha fallado (más en «Detalles»).'**
  String get failureOther;

  /// No description provided for @failureSerialBusy.
  ///
  /// In es, this message translates to:
  /// **'{port} está abierto en otro programa, o en otra pestaña.'**
  String failureSerialBusy(String port);

  /// No description provided for @failureSerialDenied.
  ///
  /// In es, this message translates to:
  /// **'Tu usuario no puede abrir {port}.'**
  String failureSerialDenied(String port);

  /// No description provided for @failureSerialDeniedLinux.
  ///
  /// In es, this message translates to:
  /// **'Tu usuario no puede abrir {port}: añádelo al grupo dialout (sudo usermod -aG dialout, con tu usuario) y vuelve a entrar en la sesión.'**
  String failureSerialDeniedLinux(String port);

  /// No description provided for @failureSerialGone.
  ///
  /// In es, this message translates to:
  /// **'Se ha desconectado {port}: ¿se ha soltado el cable?'**
  String failureSerialGone(String port);

  /// No description provided for @failureSerialMissing.
  ///
  /// In es, this message translates to:
  /// **'No hay ningún puerto {port}: ¿está conectado el cable?'**
  String failureSerialMissing(String port);

  /// No description provided for @failureSerialOther.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido abrir {port} (más en «Detalles»).'**
  String failureSerialOther(String port);

  /// No description provided for @failureSerialSettings.
  ///
  /// In es, this message translates to:
  /// **'{port} no admite esa velocidad o ese formato.'**
  String failureSerialSettings(String port);

  /// No description provided for @favorite.
  ///
  /// In es, this message translates to:
  /// **'Favorito'**
  String get favorite;

  /// No description provided for @favoriteLower.
  ///
  /// In es, this message translates to:
  /// **'favorito'**
  String get favoriteLower;

  /// No description provided for @favoriteNote.
  ///
  /// In es, this message translates to:
  /// **'arriba en la barra, en el raíl y en el inicio'**
  String get favoriteNote;

  /// No description provided for @favorites.
  ///
  /// In es, this message translates to:
  /// **'Favoritos'**
  String get favorites;

  /// No description provided for @favoritesEmpty.
  ///
  /// In es, this message translates to:
  /// **'Marca con ★ los hosts que más usas (en su página, al pasar el ratón, o en su editor) y aparecerán aquí, en el orden que les des.'**
  String get favoritesEmpty;

  /// No description provided for @favoritesEmptyShort.
  ///
  /// In es, this message translates to:
  /// **'Marca con ★ en Hosts los que más uses.'**
  String get favoritesEmptyShort;

  /// No description provided for @featureFirewall.
  ///
  /// In es, this message translates to:
  /// **'el firewall «{name}» de SecureCRT'**
  String featureFirewall(String name);

  /// No description provided for @featureHardwareKey.
  ///
  /// In es, this message translates to:
  /// **'una llave de seguridad'**
  String get featureHardwareKey;

  /// No description provided for @featureIncompleteProxy.
  ///
  /// In es, this message translates to:
  /// **'un proxy sin dirección o sin puerto'**
  String get featureIncompleteProxy;

  /// No description provided for @featureJumpItself.
  ///
  /// In es, this message translates to:
  /// **'un salto a través de sí mismo'**
  String get featureJumpItself;

  /// No description provided for @featureJumpNotSsh.
  ///
  /// In es, this message translates to:
  /// **'un salto por un perfil que no es SSH'**
  String get featureJumpNotSsh;

  /// No description provided for @featureJumpThrough.
  ///
  /// In es, this message translates to:
  /// **'un salto por {target}, que no está'**
  String featureJumpThrough(String target);

  /// No description provided for @featureMobaCredential.
  ///
  /// In es, this message translates to:
  /// **'una credencial guardada en MobaXterm'**
  String get featureMobaCredential;

  /// No description provided for @featureProxy.
  ///
  /// In es, this message translates to:
  /// **'un proxy {kind}'**
  String featureProxy(String kind);

  /// No description provided for @featureSecureCrtGlobalKey.
  ///
  /// In es, this message translates to:
  /// **'la clave global de SecureCRT'**
  String get featureSecureCrtGlobalKey;

  /// No description provided for @featureSocks4.
  ///
  /// In es, this message translates to:
  /// **'un proxy SOCKS4'**
  String get featureSocks4;

  /// No description provided for @featureTabbyVault.
  ///
  /// In es, this message translates to:
  /// **'una clave del almacén de Tabby'**
  String get featureTabbyVault;

  /// No description provided for @featureTelnetProxy.
  ///
  /// In es, this message translates to:
  /// **'un proxy Telnet'**
  String get featureTelnetProxy;

  /// No description provided for @featureX11.
  ///
  /// In es, this message translates to:
  /// **'el reenvío de X11'**
  String get featureX11;

  /// No description provided for @fileBadName.
  ///
  /// In es, this message translates to:
  /// **'Nombre no admitido en el destino: {path}'**
  String fileBadName(String path);

  /// No description provided for @fileBroken.
  ///
  /// In es, this message translates to:
  /// **'Enlace roto: {path}'**
  String fileBroken(String path);

  /// No description provided for @fileChanged.
  ///
  /// In es, this message translates to:
  /// **'{path} cambió mientras se copiaba.'**
  String fileChanged(String path);

  /// No description provided for @fileDenied.
  ///
  /// In es, this message translates to:
  /// **'Sin permiso: {path}'**
  String fileDenied(String path);

  /// No description provided for @fileExists.
  ///
  /// In es, this message translates to:
  /// **'Ya existe: {path}'**
  String fileExists(String path);

  /// No description provided for @folderContents.
  ///
  /// In es, this message translates to:
  /// **'Contenido de la carpeta'**
  String get folderContents;

  /// No description provided for @forgetCredentialBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra del vault y no se puede deshacer. La próxima vez que haga falta, tendrás que escribirla.'**
  String get forgetCredentialBody;

  /// No description provided for @forgetCredentialTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar «{label}»?'**
  String forgetCredentialTitle(String label);

  /// No description provided for @fileFolderLink.
  ///
  /// In es, this message translates to:
  /// **'Enlace a una carpeta, que no se sigue: {path}'**
  String fileFolderLink(String path);

  /// No description provided for @fileFull.
  ///
  /// In es, this message translates to:
  /// **'No queda espacio en el disco: {path}'**
  String fileFull(String path);

  /// No description provided for @fileLost.
  ///
  /// In es, this message translates to:
  /// **'Se perdió la conexión.'**
  String get fileLost;

  /// No description provided for @fileName.
  ///
  /// In es, this message translates to:
  /// **'Archivo'**
  String get fileName;

  /// No description provided for @fileNotFound.
  ///
  /// In es, this message translates to:
  /// **'No existe: {path}'**
  String fileNotFound(String path);

  /// No description provided for @fileNotText.
  ///
  /// In es, this message translates to:
  /// **'El nombre no es texto válido y no se puede copiar; cámbialo en el origen: {path}'**
  String fileNotText(String path);

  /// No description provided for @groupDeleted.
  ///
  /// In es, this message translates to:
  /// **'Grupo «{name}» eliminado'**
  String groupDeleted(String name);

  /// No description provided for @growPane.
  ///
  /// In es, this message translates to:
  /// **'Agrandar el panel'**
  String get growPane;

  /// No description provided for @hostDeleted.
  ///
  /// In es, this message translates to:
  /// **'Host «{name}» eliminado'**
  String hostDeleted(String name);

  /// No description provided for @hostsFindTag.
  ///
  /// In es, this message translates to:
  /// **'Buscar una etiqueta'**
  String get hostsFindTag;

  /// No description provided for @hostsMoreTags.
  ///
  /// In es, this message translates to:
  /// **'+ {count} más'**
  String hostsMoreTags(int count);

  /// No description provided for @hostsNoTagMatches.
  ///
  /// In es, this message translates to:
  /// **'Ninguna etiqueta coincide.'**
  String get hostsNoTagMatches;

  /// No description provided for @hostsPickTags.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por etiqueta'**
  String get hostsPickTags;

  /// No description provided for @jumpInvalid.
  ///
  /// In es, this message translates to:
  /// **'Escribe el salto como usuario@host:puerto.'**
  String get jumpInvalid;

  /// No description provided for @keyLockedMeanwhile.
  ///
  /// In es, this message translates to:
  /// **'El vault se ha bloqueado antes de confirmarlo. Mira la lista de claves: puede que el cambio esté hecho.'**
  String get keyLockedMeanwhile;

  /// No description provided for @keyMenu.
  ///
  /// In es, this message translates to:
  /// **'Menú'**
  String get keyMenu;

  /// No description provided for @logAddressUnclear.
  ///
  /// In es, this message translates to:
  /// **'El registro no deja claro a qué dirección se conectó. Escríbela tú para conectar.'**
  String get logAddressUnclear;

  /// No description provided for @logsHitsInLogs.
  ///
  /// In es, this message translates to:
  /// **'{total, plural, =1{1 coincidencia} other{{total} coincidencias}} en {logs, plural, =1{1 registro} other{{logs} registros}}'**
  String logsHitsInLogs(int total, int logs);

  /// No description provided for @menuTab.
  ///
  /// In es, this message translates to:
  /// **'Pestaña'**
  String get menuTab;

  /// No description provided for @nameNotText.
  ///
  /// In es, this message translates to:
  /// **'El nombre no es texto válido: no se puede abrir, copiar, renombrar ni eliminar desde aquí.'**
  String get nameNotText;

  /// No description provided for @namesNotText.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Se deja 1 elemento: su nombre no es texto válido.} other{Se dejan {count} elementos: sus nombres no son texto válido.}}'**
  String namesNotText(int count);

  /// No description provided for @fileOther.
  ///
  /// In es, this message translates to:
  /// **'Algo ha fallado con el archivo (más en «Detalles»).'**
  String get fileOther;

  /// No description provided for @fileOutside.
  ///
  /// In es, this message translates to:
  /// **'Enlace hacia fuera de la carpeta: {path}'**
  String fileOutside(String path);

  /// No description provided for @fileQuota.
  ///
  /// In es, this message translates to:
  /// **'Has llegado al límite de espacio: {path}'**
  String fileQuota(String path);

  /// No description provided for @fileReadOnly.
  ///
  /// In es, this message translates to:
  /// **'El disco es de solo lectura: {path}'**
  String fileReadOnly(String path);

  /// No description provided for @fileSpecial.
  ///
  /// In es, this message translates to:
  /// **'No es un archivo ni una carpeta: {path}'**
  String fileSpecial(String path);

  /// No description provided for @filledInEachPane.
  ///
  /// In es, this message translates to:
  /// **'También se rellenan solas, en cada panel:'**
  String get filledInEachPane;

  /// No description provided for @filterFolder.
  ///
  /// In es, this message translates to:
  /// **'Filtrar en esta carpeta'**
  String get filterFolder;

  /// No description provided for @filterHostsAndGroups.
  ///
  /// In es, this message translates to:
  /// **'Filtrar hosts y grupos'**
  String get filterHostsAndGroups;

  /// No description provided for @filterIdentities.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por nombre, usuario o clave'**
  String get filterIdentities;

  /// No description provided for @filterSnippets.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por nombre o comando'**
  String get filterSnippets;

  /// No description provided for @filterTunnels.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por nombre, host o puerto'**
  String get filterTunnels;

  /// No description provided for @findASnippet.
  ///
  /// In es, this message translates to:
  /// **'Buscar un snippet'**
  String get findASnippet;

  /// No description provided for @findClose.
  ///
  /// In es, this message translates to:
  /// **'Cerrar la búsqueda (Esc)'**
  String get findClose;

  /// No description provided for @findCount.
  ///
  /// In es, this message translates to:
  /// **'{selected} de {total}'**
  String findCount(int selected, int total);

  /// No description provided for @findEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Buscar…'**
  String get findEllipsis;

  /// No description provided for @findHint.
  ///
  /// In es, this message translates to:
  /// **'Buscar en el terminal'**
  String get findHint;

  /// No description provided for @findInTerminal.
  ///
  /// In es, this message translates to:
  /// **'Buscar en el terminal'**
  String get findInTerminal;

  /// No description provided for @findNewer.
  ///
  /// In es, this message translates to:
  /// **'Siguiente, más abajo (Mayús+Intro)'**
  String get findNewer;

  /// No description provided for @findOlder.
  ///
  /// In es, this message translates to:
  /// **'Anterior, más arriba (Intro)'**
  String get findOlder;

  /// No description provided for @findOutSystem.
  ///
  /// In es, this message translates to:
  /// **'Averiguar el sistema'**
  String get findOutSystem;

  /// No description provided for @findSearching.
  ///
  /// In es, this message translates to:
  /// **'Buscando…'**
  String get findSearching;

  /// No description provided for @findTotal.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{Sin resultados} =1{1 resultado} other{{count} resultados}}'**
  String findTotal(int count);

  /// No description provided for @fingerprint.
  ///
  /// In es, this message translates to:
  /// **'Huella'**
  String get fingerprint;

  /// No description provided for @fingerprintNeedsPublic.
  ///
  /// In es, this message translates to:
  /// **'Sin .pub: huella desconocida'**
  String get fingerprintNeedsPublic;

  /// No description provided for @firstConnectionTo.
  ///
  /// In es, this message translates to:
  /// **'Primera conexión con {label}'**
  String firstConnectionTo(String label);

  /// No description provided for @flowHardware.
  ///
  /// In es, this message translates to:
  /// **'RTS/CTS (hardware)'**
  String get flowHardware;

  /// No description provided for @flowNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get flowNone;

  /// No description provided for @flowSoftware.
  ///
  /// In es, this message translates to:
  /// **'XON/XOFF (software)'**
  String get flowSoftware;

  /// No description provided for @foldSidebar.
  ///
  /// In es, this message translates to:
  /// **'Plegar la barra lateral'**
  String get foldSidebar;

  /// No description provided for @fontFromTheme.
  ///
  /// In es, this message translates to:
  /// **'La del tema'**
  String get fontFromTheme;

  /// No description provided for @fontOther.
  ///
  /// In es, this message translates to:
  /// **'Otra fuente instalada…'**
  String get fontOther;

  /// No description provided for @fontOtherHint.
  ///
  /// In es, this message translates to:
  /// **'Su nombre exacto, como «Fira Code»'**
  String get fontOtherHint;

  /// No description provided for @fontOtherTitle.
  ///
  /// In es, this message translates to:
  /// **'Otra fuente instalada'**
  String get fontOtherTitle;

  /// No description provided for @fontSize.
  ///
  /// In es, this message translates to:
  /// **'Tamaño de letra'**
  String get fontSize;

  /// No description provided for @fontSystem.
  ///
  /// In es, this message translates to:
  /// **'La del sistema'**
  String get fontSystem;

  /// No description provided for @forAll.
  ///
  /// In es, this message translates to:
  /// **'A todos:'**
  String get forAll;

  /// No description provided for @forgetAction.
  ///
  /// In es, this message translates to:
  /// **'Olvidar'**
  String get forgetAction;

  /// No description provided for @forgetFileKeyBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra esa línea del fichero, que también usa el ssh de tu sistema, y antes se guarda una copia en known_hosts.old, como hace ssh-keygen -R.'**
  String get forgetFileKeyBody;

  /// No description provided for @forgetFileKeyTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Quitar la clave de {name} de {file}?'**
  String forgetFileKeyTitle(String name, String file);

  /// No description provided for @forgetKeyBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik deja de confiar en esta clave.'**
  String get forgetKeyBody;

  /// No description provided for @forgetKeyThen.
  ///
  /// In es, this message translates to:
  /// **'La próxima vez que conectes se preguntará otra vez por su clave, salvo que haya otra en la que confíes.'**
  String get forgetKeyThen;

  /// No description provided for @forgetKeyTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Olvidar la clave de {name}?'**
  String forgetKeyTitle(String name);

  /// No description provided for @forward.
  ///
  /// In es, this message translates to:
  /// **'Reenvío'**
  String get forward;

  /// No description provided for @foundMobaXterm.
  ///
  /// In es, this message translates to:
  /// **'Sesiones en {path}'**
  String foundMobaXterm(String path);

  /// No description provided for @foundSessions.
  ///
  /// In es, this message translates to:
  /// **'Sesiones guardadas en {path}'**
  String foundSessions(String path);

  /// No description provided for @foundSshConfig.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host} other{{count} hosts}}{existing, plural, =0{} =1{ · 1 ya importado} other{ · {existing} ya importados}}'**
  String foundSshConfig(int count, int existing);

  /// No description provided for @foundTabby.
  ///
  /// In es, this message translates to:
  /// **'Su configuración, en {path}'**
  String foundTabby(String path);

  /// No description provided for @foundTermius.
  ///
  /// In es, this message translates to:
  /// **'Instalado: se leen sus datos directamente, sin exportar nada'**
  String get foundTermius;

  /// No description provided for @fromDefault.
  ///
  /// In es, this message translates to:
  /// **'Valor por defecto'**
  String get fromDefault;

  /// No description provided for @fromExportedFile.
  ///
  /// In es, this message translates to:
  /// **'Desde un archivo exportado'**
  String get fromExportedFile;

  /// No description provided for @fromGroup.
  ///
  /// In es, this message translates to:
  /// **'Del grupo {name}'**
  String fromGroup(String name);

  /// No description provided for @fromHere.
  ///
  /// In es, this message translates to:
  /// **'desde aquí'**
  String get fromHere;

  /// No description provided for @fromIdentity.
  ///
  /// In es, this message translates to:
  /// **'De la identidad {name}'**
  String fromIdentity(String name);

  /// No description provided for @fromNowhere.
  ///
  /// In es, this message translates to:
  /// **'Lo decide la conexión'**
  String get fromNowhere;

  /// No description provided for @fromSshConfig.
  ///
  /// In es, this message translates to:
  /// **'de ~/.ssh/config'**
  String get fromSshConfig;

  /// No description provided for @fromThere.
  ///
  /// In es, this message translates to:
  /// **'desde allí'**
  String get fromThere;

  /// No description provided for @goToPage.
  ///
  /// In es, this message translates to:
  /// **'Ir a {page}'**
  String goToPage(String page);

  /// No description provided for @goToPath.
  ///
  /// In es, this message translates to:
  /// **'Ir a una ruta'**
  String get goToPath;

  /// No description provided for @goToPathEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Ir a una ruta…'**
  String get goToPathEllipsis;

  /// No description provided for @group.
  ///
  /// In es, this message translates to:
  /// **'Grupo'**
  String get group;

  /// No description provided for @groupInsideItself.
  ///
  /// In es, this message translates to:
  /// **'Un grupo no puede estar dentro de sí mismo.'**
  String get groupInsideItself;

  /// No description provided for @groupNamed.
  ///
  /// In es, this message translates to:
  /// **'Grupo {name}'**
  String groupNamed(String name);

  /// No description provided for @groupNeedsName.
  ///
  /// In es, this message translates to:
  /// **'El grupo necesita un nombre.'**
  String get groupNeedsName;

  /// No description provided for @groupSettingsSection.
  ///
  /// In es, this message translates to:
  /// **'Ajustes para todo lo que contiene'**
  String get groupSettingsSection;

  /// No description provided for @groups.
  ///
  /// In es, this message translates to:
  /// **'Grupos'**
  String get groups;

  /// No description provided for @hashedName.
  ///
  /// In es, this message translates to:
  /// **'Nombre cifrado'**
  String get hashedName;

  /// No description provided for @hideHiddenFiles.
  ///
  /// In es, this message translates to:
  /// **'No mostrar los ocultos'**
  String get hideHiddenFiles;

  /// No description provided for @hideQueue.
  ///
  /// In es, this message translates to:
  /// **'Ocultar'**
  String get hideQueue;

  /// No description provided for @highlightAdd.
  ///
  /// In es, this message translates to:
  /// **'Añadir una regla…'**
  String get highlightAdd;

  /// No description provided for @highlightCase.
  ///
  /// In es, this message translates to:
  /// **'Distinguir mayúsculas'**
  String get highlightCase;

  /// No description provided for @highlightColor.
  ///
  /// In es, this message translates to:
  /// **'Color'**
  String get highlightColor;

  /// No description provided for @highlightColorNote.
  ///
  /// In es, this message translates to:
  /// **'Los colores son los del terminal: cambian con su tema.'**
  String get highlightColorNote;

  /// No description provided for @highlightCostly.
  ///
  /// In es, this message translates to:
  /// **'Apagada hasta que cierres la app: tardaba demasiado y frenaba el terminal. Para probarla otra vez, apágala y enciéndela, o cámbiala.'**
  String get highlightCostly;

  /// No description provided for @highlightEdit.
  ///
  /// In es, this message translates to:
  /// **'Cambiar'**
  String get highlightEdit;

  /// No description provided for @highlightEmpty.
  ///
  /// In es, this message translates to:
  /// **'No se usa: no resaltaría nada.'**
  String get highlightEmpty;

  /// No description provided for @highlightError.
  ///
  /// In es, this message translates to:
  /// **'Errores (error, failed, denied…)'**
  String get highlightError;

  /// No description provided for @highlightIp.
  ///
  /// In es, this message translates to:
  /// **'Direcciones IP'**
  String get highlightIp;

  /// No description provided for @highlightMac.
  ///
  /// In es, this message translates to:
  /// **'Direcciones MAC'**
  String get highlightMac;

  /// No description provided for @highlightName.
  ///
  /// In es, this message translates to:
  /// **'Nombre'**
  String get highlightName;

  /// No description provided for @highlightNewTitle.
  ///
  /// In es, this message translates to:
  /// **'Nueva regla de resaltado'**
  String get highlightNewTitle;

  /// No description provided for @highlightOk.
  ///
  /// In es, this message translates to:
  /// **'Bien (ok, success, done…)'**
  String get highlightOk;

  /// No description provided for @highlightOn.
  ///
  /// In es, this message translates to:
  /// **'Resaltar palabras y direcciones'**
  String get highlightOn;

  /// No description provided for @highlightOnHelp.
  ///
  /// In es, this message translates to:
  /// **'Solo al pintar, y solo en el texto que el programa deja sin color: no cambia lo que llega, lo que copias ni los registros. Nada en los editores, en less ni dentro de tmux, GNU Screen o Mosh.'**
  String get highlightOnHelp;

  /// No description provided for @highlightPattern.
  ///
  /// In es, this message translates to:
  /// **'Qué resaltar'**
  String get highlightPattern;

  /// No description provided for @highlightPatternBad.
  ///
  /// In es, this message translates to:
  /// **'No se lee como expresión regular, o no resaltaría nada.'**
  String get highlightPatternBad;

  /// No description provided for @highlightPatternBig.
  ///
  /// In es, this message translates to:
  /// **'Es demasiado grande: pide demasiadas repeticiones.'**
  String get highlightPatternBig;

  /// No description provided for @highlightPatternHelp.
  ///
  /// In es, this message translates to:
  /// **'Una palabra o una expresión regular. \\b marca el borde de una palabra.'**
  String get highlightPatternHelp;

  /// No description provided for @highlightRemove.
  ///
  /// In es, this message translates to:
  /// **'Quitar'**
  String get highlightRemove;

  /// No description provided for @highlightReset.
  ///
  /// In es, this message translates to:
  /// **'Volver a las de la app'**
  String get highlightReset;

  /// No description provided for @highlightTooBig.
  ///
  /// In es, this message translates to:
  /// **'No se usa: es demasiado grande. Cámbiala para que pida menos repeticiones.'**
  String get highlightTooBig;

  /// No description provided for @highlightUnreadable.
  ///
  /// In es, this message translates to:
  /// **'No se usa: la app no sabe leer esta expresión regular ({message}).'**
  String highlightUnreadable(String message);

  /// No description provided for @highlightWarning.
  ///
  /// In es, this message translates to:
  /// **'Avisos (warning, deprecated, timeout)'**
  String get highlightWarning;

  /// No description provided for @host.
  ///
  /// In es, this message translates to:
  /// **'Host'**
  String get host;

  /// No description provided for @hostCountText.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{ningún host} =1{1 host} other{{count} hosts}}'**
  String hostCountText(int count);

  /// No description provided for @hostInUse.
  ///
  /// In es, this message translates to:
  /// **'Otros hosts saltan por «{name}»: cámbialos antes de eliminarlo.'**
  String hostInUse(String name);

  /// No description provided for @hostKey.
  ///
  /// In es, this message translates to:
  /// **'Clave del host'**
  String get hostKey;

  /// No description provided for @hostKeyOtherTypeBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik conoce {where} por su clave {known}, pero ahora ofrece una {offered} que no conoce. Puede que el servidor haya cambiado sus claves, o que otro equipo se haga pasar por él: confía en ella solo si sabes por qué ha cambiado.'**
  String hostKeyOtherTypeBody(String where, String known, String offered);

  /// No description provided for @hostKeyOtherTypeTitle.
  ///
  /// In es, this message translates to:
  /// **'Otra clave para {label}'**
  String hostKeyOtherTypeTitle(String label);

  /// No description provided for @hostKeyUnknownBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik aún no conoce la clave de {where}. Compara la huella con la que te dé quien administra el servidor antes de confiar en ella.'**
  String hostKeyUnknownBody(String where);

  /// No description provided for @hostKeys.
  ///
  /// In es, this message translates to:
  /// **'Claves de host nuevas'**
  String get hostKeys;

  /// No description provided for @hostNeedsName.
  ///
  /// In es, this message translates to:
  /// **'El host necesita un nombre.'**
  String get hostNeedsName;

  /// No description provided for @hosts.
  ///
  /// In es, this message translates to:
  /// **'Hosts'**
  String get hosts;

  /// No description provided for @hostsAll.
  ///
  /// In es, this message translates to:
  /// **'Todos'**
  String get hostsAll;

  /// No description provided for @hostsClearFilters.
  ///
  /// In es, this message translates to:
  /// **'Quitar los filtros'**
  String get hostsClearFilters;

  /// No description provided for @hostsColAddress.
  ///
  /// In es, this message translates to:
  /// **'Dirección'**
  String get hostsColAddress;

  /// No description provided for @hostsColEnvironment.
  ///
  /// In es, this message translates to:
  /// **'Entorno'**
  String get hostsColEnvironment;

  /// No description provided for @hostsColLast.
  ///
  /// In es, this message translates to:
  /// **'Última conexión'**
  String get hostsColLast;

  /// No description provided for @hostsColName.
  ///
  /// In es, this message translates to:
  /// **'Nombre'**
  String get hostsColName;

  /// No description provided for @hostsColSystem.
  ///
  /// In es, this message translates to:
  /// **'Sistema'**
  String get hostsColSystem;

  /// No description provided for @hostsFilters.
  ///
  /// In es, this message translates to:
  /// **'Filtros'**
  String get hostsFilters;

  /// No description provided for @hostsHintConnect.
  ///
  /// In es, this message translates to:
  /// **'conectar'**
  String get hostsHintConnect;

  /// No description provided for @hostsHintDrag.
  ///
  /// In es, this message translates to:
  /// **'arrastra uno a la barra de pestañas para abrirlo ahí'**
  String get hostsHintDrag;

  /// No description provided for @hostsHintEdit.
  ///
  /// In es, this message translates to:
  /// **'editar'**
  String get hostsHintEdit;

  /// No description provided for @hostsHintFavorite.
  ///
  /// In es, this message translates to:
  /// **'favorito'**
  String get hostsHintFavorite;

  /// No description provided for @hostsNoGroup.
  ///
  /// In es, this message translates to:
  /// **'Sin grupo'**
  String get hostsNoGroup;

  /// No description provided for @hostsOpenNow.
  ///
  /// In es, this message translates to:
  /// **'abierto ahora'**
  String get hostsOpenNow;

  /// No description provided for @hostsSearchHint.
  ///
  /// In es, this message translates to:
  /// **'Busca por nombre, dirección, etiqueta o sistema'**
  String get hostsSearchHint;

  /// No description provided for @hostsSection.
  ///
  /// In es, this message translates to:
  /// **'Hosts'**
  String get hostsSection;

  /// No description provided for @hostsSummary.
  ///
  /// In es, this message translates to:
  /// **'{hosts} · {groups, plural, =0{sin grupos} =1{1 grupo} other{{groups} grupos}}'**
  String hostsSummary(int hosts, int groups);

  /// No description provided for @hostsViewCards.
  ///
  /// In es, this message translates to:
  /// **'Tarjetas'**
  String get hostsViewCards;

  /// No description provided for @hostsViewList.
  ///
  /// In es, this message translates to:
  /// **'Lista'**
  String get hostsViewList;

  /// No description provided for @howCsv.
  ///
  /// In es, this message translates to:
  /// **'Un host por fila, con cabecera: la plantilla de Termius o columnas como nombre, host, puerto, usuario y grupo.'**
  String get howCsv;

  /// No description provided for @howMobaXterm.
  ///
  /// In es, this message translates to:
  /// **'Sessions › Export all sessions to file: un archivo .mxtsessions'**
  String get howMobaXterm;

  /// No description provided for @howPutty.
  ///
  /// In es, this message translates to:
  /// **'Un .reg exportado del registro (reg export HKCU\\Software\\SimonTatham\\PuTTY\\Sessions putty.reg)'**
  String get howPutty;

  /// No description provided for @howSecureCrt.
  ///
  /// In es, this message translates to:
  /// **'Tools › Export Settings…: un archivo .xml'**
  String get howSecureCrt;

  /// No description provided for @howTabby.
  ///
  /// In es, this message translates to:
  /// **'Su config.yaml, si no está en este equipo'**
  String get howTabby;

  /// No description provided for @identities.
  ///
  /// In es, this message translates to:
  /// **'Identidades'**
  String get identities;

  /// No description provided for @identitiesCount.
  ///
  /// In es, this message translates to:
  /// **'{total, plural, =1{1 identidad} other{{total} identidades}} · {used} en uso'**
  String identitiesCount(int total, int used);

  /// No description provided for @identitiesIntro.
  ///
  /// In es, this message translates to:
  /// **'Usuario, claves y agente con un nombre, para usarlos en varios hosts y grupos. Cambiar una identidad cambia todos los que la usan.'**
  String get identitiesIntro;

  /// No description provided for @identitiesNoSecrets.
  ///
  /// In es, this message translates to:
  /// **'Una identidad no lleva contraseñas ni frases de paso: se piden al conectar y, con el vault cifrado, ahí puedes guardarlas. De las claves que son archivos solo se lee aquí la parte pública (.pub).'**
  String get identitiesNoSecrets;

  /// No description provided for @identity.
  ///
  /// In es, this message translates to:
  /// **'Identidad'**
  String get identity;

  /// No description provided for @identityEditorHint.
  ///
  /// In es, this message translates to:
  /// **'Usuario, claves y agente con un nombre, para usarlos en varios hosts.'**
  String get identityEditorHint;

  /// No description provided for @identityKeyMissingHere.
  ///
  /// In es, this message translates to:
  /// **'{user} · falta su clave en este equipo'**
  String identityKeyMissingHere(String user);

  /// No description provided for @identityKeyUnusable.
  ///
  /// In es, this message translates to:
  /// **'{user} · su clave no se puede usar'**
  String identityKeyUnusable(String user);

  /// No description provided for @identityNeedsName.
  ///
  /// In es, this message translates to:
  /// **'Ponle un nombre.'**
  String get identityNeedsName;

  /// No description provided for @identityNewNote.
  ///
  /// In es, this message translates to:
  /// **'Úsala desde el editor de un host o de un grupo, o con «Usar en…» en la lista de identidades.'**
  String get identityNewNote;

  /// No description provided for @identityNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguna'**
  String get identityNone;

  /// No description provided for @identityNoneNote.
  ///
  /// In es, this message translates to:
  /// **'Aunque se herede una de más arriba'**
  String get identityNoneNote;

  /// No description provided for @identitySaveChanges.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Al guardar cambia el host que la usa.} other{Al guardar cambian los {count} hosts que la usan.}} Un host que pone su propio usuario o sus claves mantiene los suyos.'**
  String identitySaveChanges(int count);

  /// No description provided for @identityUsedBy.
  ///
  /// In es, this message translates to:
  /// **'La usan: {who}'**
  String identityUsedBy(String who);

  /// No description provided for @ignore.
  ///
  /// In es, this message translates to:
  /// **'Ignorar'**
  String get ignore;

  /// No description provided for @importAction.
  ///
  /// In es, this message translates to:
  /// **'Importar'**
  String get importAction;

  /// No description provided for @importAnything.
  ///
  /// In es, this message translates to:
  /// **'Importar de otro programa o de ~/.ssh/config'**
  String get importAnything;

  /// No description provided for @importEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Importar…'**
  String get importEllipsis;

  /// No description provided for @importFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido importar: {error}'**
  String importFailed(String error);

  /// No description provided for @importFailedItem.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido importar «{item}»: {error}. No se ha traído nada.'**
  String importFailedItem(String item, String error);

  /// No description provided for @importFound.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Hemos encontrado 1 host en tu ~/.ssh/config.} other{Hemos encontrado {count} hosts en tu ~/.ssh/config.}}'**
  String importFound(int count);

  /// No description provided for @importFromSshConfig.
  ///
  /// In es, this message translates to:
  /// **'Importar de ~/.ssh/config'**
  String get importFromSshConfig;

  /// No description provided for @importHostsTitle.
  ///
  /// In es, this message translates to:
  /// **'Importar hosts'**
  String get importHostsTitle;

  /// No description provided for @importIntoGroup.
  ///
  /// In es, this message translates to:
  /// **'Se guardan en el grupo «~/.ssh/config». Un host trae consigo los hosts por los que salta.'**
  String get importIntoGroup;

  /// No description provided for @importIntro.
  ///
  /// In es, this message translates to:
  /// **'Trae tus hosts de otro programa. Solo se leen: el original no cambia.'**
  String get importIntro;

  /// No description provided for @lookingForPrograms.
  ///
  /// In es, this message translates to:
  /// **'Buscando programas en este equipo…'**
  String get lookingForPrograms;

  /// No description provided for @importKeepsFile.
  ///
  /// In es, this message translates to:
  /// **'El fichero no se toca, y las claves se quedan donde están: Vaelik guarda la ruta, nunca la clave.'**
  String get importKeepsFile;

  /// No description provided for @importKey.
  ///
  /// In es, this message translates to:
  /// **'Importar una clave'**
  String get importKey;

  /// No description provided for @importKeyAction.
  ///
  /// In es, this message translates to:
  /// **'Importar…'**
  String get importKeyAction;

  /// No description provided for @importKeyIntro.
  ///
  /// In es, this message translates to:
  /// **'Pega una clave privada o elige su archivo. Se guarda como un archivo nuevo en ~/.ssh; el original no cambia.'**
  String get importKeyIntro;

  /// No description provided for @importKeyVaultIntro.
  ///
  /// In es, this message translates to:
  /// **'Pega una clave privada o elige su archivo. Se guarda cifrada en el vault; el original no cambia.'**
  String get importKeyVaultIntro;

  /// No description provided for @importLater.
  ///
  /// In es, this message translates to:
  /// **'Puedes importar más tarde desde la barra lateral.'**
  String get importLater;

  /// No description provided for @importN.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{Importar} =1{Importar 1 host} other{Importar {count} hosts}}'**
  String importN(int count);

  /// No description provided for @importNothing.
  ///
  /// In es, this message translates to:
  /// **'No hay hosts nuevos en ~/.ssh/config (o no existe).'**
  String get importNothing;

  /// No description provided for @importReportCopied.
  ///
  /// In es, this message translates to:
  /// **'Informe copiado'**
  String get importReportCopied;

  /// No description provided for @importScheme.
  ///
  /// In es, this message translates to:
  /// **'Importar de iTerm2 o Ghostty…'**
  String get importScheme;

  /// No description provided for @importSchemeDone.
  ///
  /// In es, this message translates to:
  /// **'«{name}» importado y puesto en el terminal.'**
  String importSchemeDone(String name);

  /// No description provided for @importSchemeFailed.
  ///
  /// In es, this message translates to:
  /// **'Ese fichero no es un tema de iTerm2 (.itermcolors) ni de Ghostty.'**
  String get importSchemeFailed;

  /// No description provided for @importSchemeUnnamed.
  ///
  /// In es, this message translates to:
  /// **'Importado'**
  String get importSchemeUnnamed;

  /// No description provided for @importTitle.
  ///
  /// In es, this message translates to:
  /// **'Importar ~/.ssh/config'**
  String get importTitle;

  /// No description provided for @importingNow.
  ///
  /// In es, this message translates to:
  /// **'Importando…'**
  String get importingNow;

  /// No description provided for @inGroup.
  ///
  /// In es, this message translates to:
  /// **'en el grupo {name}'**
  String inGroup(String name);

  /// No description provided for @inWhere.
  ///
  /// In es, this message translates to:
  /// **'en {where}'**
  String inWhere(String where);

  /// No description provided for @inheritAgain.
  ///
  /// In es, this message translates to:
  /// **'Volver a heredar'**
  String get inheritAgain;

  /// No description provided for @inheritsFrom.
  ///
  /// In es, this message translates to:
  /// **'La hereda de {group}'**
  String inheritsFrom(String group);

  /// No description provided for @inputLost.
  ///
  /// In es, this message translates to:
  /// **'No se ha enviado lo último que has escrito o pegado: ya hay demasiado texto esperando a que el programa lo lea.'**
  String get inputLost;

  /// No description provided for @inputNotSent.
  ///
  /// In es, this message translates to:
  /// **'Lo que escribas ahora no se envía.'**
  String get inputNotSent;

  /// No description provided for @inside.
  ///
  /// In es, this message translates to:
  /// **'Dentro de'**
  String get inside;

  /// No description provided for @installKeyAction.
  ///
  /// In es, this message translates to:
  /// **'Subir a un servidor…'**
  String get installKeyAction;

  /// No description provided for @installKeyAdded.
  ///
  /// In es, this message translates to:
  /// **'Clave añadida en {host}'**
  String installKeyAdded(String host);

  /// No description provided for @installKeyCancelled.
  ///
  /// In es, this message translates to:
  /// **'Cancelado. Si el servidor llegó a guardarla, la clave ya está puesta.'**
  String get installKeyCancelled;

  /// No description provided for @installKeyFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido subir a {host}'**
  String installKeyFailed(String host);

  /// No description provided for @installKeyIntro.
  ///
  /// In es, this message translates to:
  /// **'Su parte pública se añade al ~/.ssh/authorized_keys del servidor, como hace ssh-copy-id. Entras una vez con lo que uses ahora.'**
  String get installKeyIntro;

  /// No description provided for @installKeyNext.
  ///
  /// In es, this message translates to:
  /// **'Para entrar con ella, elígela en el host o en su identidad.'**
  String get installKeyNext;

  /// No description provided for @installKeyNoHosts.
  ///
  /// In es, this message translates to:
  /// **'Ningún host coincide. Escribe una dirección para usarla sin guardarla.'**
  String get installKeyNoHosts;

  /// No description provided for @installKeySearch.
  ///
  /// In es, this message translates to:
  /// **'Busca un host o escribe usuario@dirección'**
  String get installKeySearch;

  /// No description provided for @installKeyTitle.
  ///
  /// In es, this message translates to:
  /// **'Subir {name} a un servidor'**
  String installKeyTitle(String name);

  /// No description provided for @installKeyToAddress.
  ///
  /// In es, this message translates to:
  /// **'Subir a {address}'**
  String installKeyToAddress(String address);

  /// No description provided for @installKeyWasThere.
  ///
  /// In es, this message translates to:
  /// **'{host} ya tenía esta clave'**
  String installKeyWasThere(String host);

  /// No description provided for @installKeyWriteFailed.
  ///
  /// In es, this message translates to:
  /// **'El servidor no dejó escribir ~/.ssh/authorized_keys: {error}'**
  String installKeyWriteFailed(String error);

  /// No description provided for @installingKey.
  ///
  /// In es, this message translates to:
  /// **'Añadiendo la clave en {host}…'**
  String installingKey(String host);

  /// No description provided for @itemCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 elemento} other{{count} elementos}}'**
  String itemCount(int count);

  /// No description provided for @listingPartial.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Listado a medias: 1 elemento} other{Listado a medias: {count} elementos}}'**
  String listingPartial(int count);

  /// No description provided for @listingSoFar.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 elemento por ahora…} other{{count} elementos por ahora…}}'**
  String listingSoFar(int count);

  /// No description provided for @listingStop.
  ///
  /// In es, this message translates to:
  /// **'Parar'**
  String get listingStop;

  /// No description provided for @itsPort.
  ///
  /// In es, this message translates to:
  /// **'Su puerto'**
  String get itsPort;

  /// No description provided for @jobCancelled.
  ///
  /// In es, this message translates to:
  /// **'Cancelada'**
  String get jobCancelled;

  /// No description provided for @jobCounting.
  ///
  /// In es, this message translates to:
  /// **'Contando…'**
  String get jobCounting;

  /// No description provided for @jobDone.
  ///
  /// In es, this message translates to:
  /// **'Hecho · {size}'**
  String jobDone(String size);

  /// No description provided for @jobDoneUncopied.
  ///
  /// In es, this message translates to:
  /// **'Hecho, con {count} sin copiar · {size}'**
  String jobDoneUncopied(int count, String size);

  /// No description provided for @jobFailed.
  ///
  /// In es, this message translates to:
  /// **'Ha fallado'**
  String get jobFailed;

  /// No description provided for @jobFolder.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{carpeta, 1 fichero} other{carpeta, {count} ficheros}}'**
  String jobFolder(int count);

  /// No description provided for @jobIncomplete.
  ///
  /// In es, this message translates to:
  /// **'A medias en el servidor: {path}'**
  String jobIncomplete(String path);

  /// No description provided for @jobLost.
  ///
  /// In es, this message translates to:
  /// **'Se cortó la conexión con {done} de {total} copiados'**
  String jobLost(String done, String total);

  /// No description provided for @jobLostNoTab.
  ///
  /// In es, this message translates to:
  /// **'Se cortó con {done} de {total}; abre {host} en SFTP para seguir'**
  String jobLostNoTab(String done, String total, String host);

  /// No description provided for @jobLostWaits.
  ///
  /// In es, this message translates to:
  /// **'Se cortó la conexión con {done} de {total}; sigue al reconectar'**
  String jobLostWaits(String done, String total);

  /// No description provided for @jobManyNames.
  ///
  /// In es, this message translates to:
  /// **'{name} y {more} más'**
  String jobManyNames(String name, int more);

  /// No description provided for @jobNoteNotKept.
  ///
  /// In es, this message translates to:
  /// **'Copiado, pero el destino no guarda los permisos o la fecha: {path}'**
  String jobNoteNotKept(String path);

  /// No description provided for @jobNoteSetAside.
  ///
  /// In es, this message translates to:
  /// **'El archivo anterior no se pudo borrar y sigue como {path}'**
  String jobNoteSetAside(String path);

  /// No description provided for @jobNoteStillPrivate.
  ///
  /// In es, this message translates to:
  /// **'Esta carpeta ya estaba y solo la abre su dueño: {path}'**
  String jobNoteStillPrivate(String path);

  /// No description provided for @jobPaused.
  ///
  /// In es, this message translates to:
  /// **'En pausa · {done} de {total}'**
  String jobPaused(String done, String total);

  /// No description provided for @jobProgress.
  ///
  /// In es, this message translates to:
  /// **'{done} de {total}'**
  String jobProgress(String done, String total);

  /// No description provided for @jobQueued.
  ///
  /// In es, this message translates to:
  /// **'En cola · {size}'**
  String jobQueued(String size);

  /// No description provided for @jobQueuedNoSize.
  ///
  /// In es, this message translates to:
  /// **'En cola'**
  String get jobQueuedNoSize;

  /// No description provided for @jobWaitsHost.
  ///
  /// In es, this message translates to:
  /// **'En cola: espera a otras copias de {host}'**
  String jobWaitsHost(String host);

  /// No description provided for @jobWaitsTurn.
  ///
  /// In es, this message translates to:
  /// **'En cola: espera su turno'**
  String get jobWaitsTurn;

  /// No description provided for @jobSkipped.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 ya estaba} other{{count} ya estaban}}'**
  String jobSkipped(int count);

  /// No description provided for @jobUncopiedMore.
  ///
  /// In es, this message translates to:
  /// **'{first}, y {count} más'**
  String jobUncopiedMore(String first, int count);

  /// No description provided for @jumpThrough.
  ///
  /// In es, this message translates to:
  /// **'Saltar por, en orden'**
  String get jumpThrough;

  /// No description provided for @jumpVia.
  ///
  /// In es, this message translates to:
  /// **'Saltando por {hosts}'**
  String jumpVia(String hosts);

  /// No description provided for @jumpsVia.
  ///
  /// In es, this message translates to:
  /// **'salta por {hosts}'**
  String jumpsVia(String hosts);

  /// No description provided for @forwardsAgent.
  ///
  /// In es, this message translates to:
  /// **'reenvía el agente'**
  String get forwardsAgent;

  /// No description provided for @keepaliveEvery.
  ///
  /// In es, this message translates to:
  /// **'Cada {every} s · perdida a los {lost} s'**
  String keepaliveEvery(int every, int lost);

  /// No description provided for @keepaliveLabel.
  ///
  /// In es, this message translates to:
  /// **'Comprobar la conexión'**
  String get keepaliveLabel;

  /// No description provided for @keepaliveOff.
  ///
  /// In es, this message translates to:
  /// **'Nunca'**
  String get keepaliveOff;

  /// No description provided for @keyAdded.
  ///
  /// In es, this message translates to:
  /// **'Guardada en {path}.'**
  String keyAdded(String path);

  /// No description provided for @keyDamaged.
  ///
  /// In es, this message translates to:
  /// **'Dañada: no se puede leer'**
  String get keyDamaged;

  /// No description provided for @keyBackspace.
  ///
  /// In es, this message translates to:
  /// **'Retroceso'**
  String get keyBackspace;

  /// No description provided for @keyBefore.
  ///
  /// In es, this message translates to:
  /// **'Antes'**
  String get keyBefore;

  /// No description provided for @keyChangedBody.
  ///
  /// In es, this message translates to:
  /// **'Puede ser una reinstalación del servidor o alguien interceptando la conexión. No se ha enviado ninguna contraseña ni clave.'**
  String get keyChangedBody;

  /// No description provided for @keyChangedDialogBody.
  ///
  /// In es, this message translates to:
  /// **'{where} se presenta con una clave distinta de la que tenías como buena. Puede que el servidor se haya reinstalado o haya cambiado de clave, pero también que alguien esté interceptando la conexión. No sigas sin comprobar la huella nueva con quien administra el servidor.'**
  String keyChangedDialogBody(String where);

  /// No description provided for @keyChangedTitle.
  ///
  /// In es, this message translates to:
  /// **'La clave de {label} ha cambiado'**
  String keyChangedTitle(String label);

  /// No description provided for @keyColumn.
  ///
  /// In es, this message translates to:
  /// **'Clave'**
  String get keyColumn;

  /// No description provided for @keyCommentLabel.
  ///
  /// In es, this message translates to:
  /// **'Comentario'**
  String get keyCommentLabel;

  /// No description provided for @keyDelete.
  ///
  /// In es, this message translates to:
  /// **'Supr'**
  String get keyDelete;

  /// No description provided for @keyDeleted.
  ///
  /// In es, this message translates to:
  /// **'{name} eliminada.'**
  String keyDeleted(String name);

  /// No description provided for @keyExchange.
  ///
  /// In es, this message translates to:
  /// **'Intercambio'**
  String get keyExchange;

  /// No description provided for @keyExported.
  ///
  /// In es, this message translates to:
  /// **'{name} copiada a {path}.'**
  String keyExported(String name, String path);

  /// No description provided for @keyExportedExposed.
  ///
  /// In es, this message translates to:
  /// **'{name} copiada a {path}, pero otros usuarios de este equipo pueden leerla: ese disco no guarda los permisos.'**
  String keyExportedExposed(String name, String path);

  /// No description provided for @keyFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido (más en «Detalles»).'**
  String get keyFailed;

  /// No description provided for @keyFileTooBig.
  ///
  /// In es, this message translates to:
  /// **'Ese archivo es demasiado grande para ser una clave.'**
  String get keyFileTooBig;

  /// No description provided for @keyInKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'en ~/.ssh/known_hosts'**
  String get keyInKnownHosts;

  /// No description provided for @keyInVaelik.
  ///
  /// In es, this message translates to:
  /// **'guardada en Vaelik'**
  String get keyInVaelik;

  /// No description provided for @keyMissing.
  ///
  /// In es, this message translates to:
  /// **'No está en este equipo'**
  String get keyMissing;

  /// No description provided for @keyMissingWarning.
  ///
  /// In es, this message translates to:
  /// **'{path} no está en este equipo. {count, plural, =0{Cópiala o cambia la ruta antes de usarla.} =1{El host que la usa no podrá usar esa clave hasta que la copies o cambies la ruta.} other{Los {count} hosts que la usan no podrán usar esa clave hasta que la copies o cambies la ruta.}}'**
  String keyMissingWarning(String path, int count);

  /// No description provided for @keyNameInvalid.
  ///
  /// In es, this message translates to:
  /// **'Ese nombre no vale para un archivo de clave: usa letras, números, «-», «_», «.» o «@».'**
  String get keyNameInvalid;

  /// No description provided for @keyNameTaken.
  ///
  /// In es, this message translates to:
  /// **'Ya hay un archivo {name} en ~/.ssh. Elige otro nombre.'**
  String keyNameTaken(String name);

  /// No description provided for @keyNoPublicHalf.
  ///
  /// In es, this message translates to:
  /// **'Sin .pub al lado: su tipo se sabrá al conectar'**
  String get keyNoPublicHalf;

  /// No description provided for @keyNotOpenSsh.
  ///
  /// In es, this message translates to:
  /// **'Esta clave no es de OpenSSH: su frase de paso se cambia con el programa que la hizo.'**
  String get keyNotOpenSsh;

  /// No description provided for @keyNotReadable.
  ///
  /// In es, this message translates to:
  /// **'Eso no es una clave privada que Vaelik pueda leer (OpenSSH, PEM o PuTTY).'**
  String get keyNotReadable;

  /// No description provided for @keyNow.
  ///
  /// In es, this message translates to:
  /// **'Ahora ({algorithm})'**
  String keyNow(String algorithm);

  /// No description provided for @keyPassphraseChanged.
  ///
  /// In es, this message translates to:
  /// **'La frase de paso de {name} ha cambiado.'**
  String keyPassphraseChanged(String name);

  /// No description provided for @keyPassphraseEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Cambiar la frase de paso…'**
  String get keyPassphraseEllipsis;

  /// No description provided for @keyPassphraseEmpty.
  ///
  /// In es, this message translates to:
  /// **'Vacía, la clave queda sin frase de paso: quien tenga el archivo podrá usarla.'**
  String get keyPassphraseEmpty;

  /// No description provided for @keyPassphraseTitle.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso de {name}'**
  String keyPassphraseTitle(String name);

  /// No description provided for @keyPerHost.
  ///
  /// In es, this message translates to:
  /// **'Una por host (lleva %h, %r…)'**
  String get keyPerHost;

  /// No description provided for @keyProtected.
  ///
  /// In es, this message translates to:
  /// **'La clave {key} está protegida.'**
  String keyProtected(String key);

  /// No description provided for @keyReceived.
  ///
  /// In es, this message translates to:
  /// **'Recibida'**
  String get keyReceived;

  /// No description provided for @keyRenameNote.
  ///
  /// In es, this message translates to:
  /// **'Su .pub y su certificado van con ella, y los hosts, grupos e identidades que la usan pasan a nombrarla así.'**
  String get keyRenameNote;

  /// No description provided for @keyRenameTitle.
  ///
  /// In es, this message translates to:
  /// **'Renombrar {name}'**
  String keyRenameTitle(String name);

  /// No description provided for @keySaved.
  ///
  /// In es, this message translates to:
  /// **'Guardada'**
  String get keySaved;

  /// No description provided for @keyType.
  ///
  /// In es, this message translates to:
  /// **'Tipo'**
  String get keyType;

  /// No description provided for @keyTypeEcdsa.
  ///
  /// In es, this message translates to:
  /// **'Para servidores o normas que piden curvas NIST.'**
  String get keyTypeEcdsa;

  /// No description provided for @keyTypeEd25519.
  ///
  /// In es, this message translates to:
  /// **'La recomendada: corta, rápida, y la aceptan los servidores de los últimos diez años.'**
  String get keyTypeEd25519;

  /// No description provided for @keyTypeRsa.
  ///
  /// In es, this message translates to:
  /// **'Para servidores antiguos que no aceptan nada más nuevo. Tarda unos segundos en crearse.'**
  String get keyTypeRsa;

  /// No description provided for @keyTypeSecurityEcdsa.
  ///
  /// In es, this message translates to:
  /// **'ECDSA P-256 en la llave: la tienen todas las llaves FIDO2.'**
  String get keyTypeSecurityEcdsa;

  /// No description provided for @keyTypeSecurityEd25519.
  ///
  /// In es, this message translates to:
  /// **'Ed25519 en la llave: la mejor opción si tu llave la tiene (casi todas desde 2020).'**
  String get keyTypeSecurityEd25519;

  /// No description provided for @keyUnsupported.
  ///
  /// In es, this message translates to:
  /// **'Esta clave está hecha o protegida con {what}, que Vaelik no admite. Si es su cifrado, guárdala en el formato de OpenSSH con el programa que la hizo.'**
  String keyUnsupported(String what);

  /// No description provided for @keys.
  ///
  /// In es, this message translates to:
  /// **'Claves'**
  String get keys;

  /// No description provided for @keysHelp.
  ///
  /// In es, this message translates to:
  /// **'Una ruta por línea. Vaelik guarda la ruta, nunca la clave.'**
  String get keysHelp;

  /// No description provided for @keysInOrder.
  ///
  /// In es, this message translates to:
  /// **'Se prueban en este orden; arrastra para cambiarlo.'**
  String get keysInOrder;

  /// No description provided for @keysIntro.
  ///
  /// In es, this message translates to:
  /// **'Las claves privadas de ~/.ssh. Se quedan ahí: el vault solo guarda qué clave usa cada host. Aquí puedes crear claves, traer las que tengas y subir la parte pública a un servidor.'**
  String get keysIntro;

  /// No description provided for @kindDynamic.
  ///
  /// In es, this message translates to:
  /// **'Dinámico (-D)'**
  String get kindDynamic;

  /// No description provided for @kindDynamicShort.
  ///
  /// In es, this message translates to:
  /// **'Dinámico'**
  String get kindDynamicShort;

  /// No description provided for @kindLocal.
  ///
  /// In es, this message translates to:
  /// **'Local (-L)'**
  String get kindLocal;

  /// No description provided for @kindLocalShort.
  ///
  /// In es, this message translates to:
  /// **'Local'**
  String get kindLocalShort;

  /// No description provided for @kindRemote.
  ///
  /// In es, this message translates to:
  /// **'Remoto (-R)'**
  String get kindRemote;

  /// No description provided for @kindRemoteShort.
  ///
  /// In es, this message translates to:
  /// **'Remoto'**
  String get kindRemoteShort;

  /// No description provided for @knownHosts.
  ///
  /// In es, this message translates to:
  /// **'Hosts conocidos'**
  String get knownHosts;

  /// No description provided for @knownHostsFileChanged.
  ///
  /// In es, this message translates to:
  /// **'El fichero ha cambiado desde que se mostró. Vuelve a mirarlo antes de quitar nada.'**
  String get knownHostsFileChanged;

  /// No description provided for @knownHostsIntro.
  ///
  /// In es, this message translates to:
  /// **'Las claves de servidor en las que confías. Al conectar se miran las de Vaelik y las de {file}; las nuevas se guardan en Vaelik.'**
  String knownHostsIntro(String file);

  /// No description provided for @lanDynamicNote.
  ///
  /// In es, this message translates to:
  /// **'Es un proxy SOCKS sin contraseña: cualquiera de tu red podrá entrar por él en todo lo que alcanza {host} mientras esté abierto.'**
  String lanDynamicNote(String host);

  /// No description provided for @lanLocalNote.
  ///
  /// In es, this message translates to:
  /// **'Cualquiera de tu red podrá usarlo mientras esté abierto.'**
  String get lanLocalNote;

  /// No description provided for @lanRemoteNote.
  ///
  /// In es, this message translates to:
  /// **'El servidor tiene que permitirlo (GatewayPorts en sshd); si no, escucha solo en sí mismo.'**
  String get lanRemoteNote;

  /// No description provided for @language.
  ///
  /// In es, this message translates to:
  /// **'Idioma'**
  String get language;

  /// No description provided for @languageSystem.
  ///
  /// In es, this message translates to:
  /// **'Como el sistema'**
  String get languageSystem;

  /// No description provided for @latency.
  ///
  /// In es, this message translates to:
  /// **'Latencia'**
  String get latency;

  /// No description provided for @latencyChecks.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{la última comprobación} other{las últimas {count} comprobaciones}}'**
  String latencyChecks(int count);

  /// No description provided for @latencyClick.
  ///
  /// In es, this message translates to:
  /// **'Un clic abre los detalles de la conexión y su huella.'**
  String get latencyClick;

  /// No description provided for @latencyHigh.
  ///
  /// In es, this message translates to:
  /// **'{ms} ms: {times} veces lo habitual'**
  String latencyHigh(int ms, int times);

  /// No description provided for @latencyHighLabel.
  ///
  /// In es, this message translates to:
  /// **'Latencia alta: {ms} ms'**
  String latencyHighLabel(int ms);

  /// No description provided for @latencyLabel.
  ///
  /// In es, this message translates to:
  /// **'Latencia: {ms} ms'**
  String latencyLabel(int ms);

  /// No description provided for @latencyUsual.
  ///
  /// In es, this message translates to:
  /// **'habitual {ms} ms'**
  String latencyUsual(int ms);

  /// No description provided for @latencyWith.
  ///
  /// In es, this message translates to:
  /// **'Latencia con {host}'**
  String latencyWith(String host);

  /// No description provided for @legacyHostKeys.
  ///
  /// In es, this message translates to:
  /// **'Claves antiguas (ssh-rsa)'**
  String get legacyHostKeys;

  /// No description provided for @legacyHostKeysNote.
  ///
  /// In es, this message translates to:
  /// **'Permite firmar con SHA-1 con la clave del servidor y con tus claves RSA. Solo hace falta en servidores antiguos, como los anteriores a OpenSSH 7.2. OpenSSH dejó de aceptarlo en la 8.8.'**
  String get legacyHostKeysNote;

  /// No description provided for @legacyHostKeysOff.
  ///
  /// In es, this message translates to:
  /// **'No'**
  String get legacyHostKeysOff;

  /// No description provided for @legacyHostKeysOn.
  ///
  /// In es, this message translates to:
  /// **'Permitir ssh-rsa con SHA-1'**
  String get legacyHostKeysOn;

  /// No description provided for @legendInheritAgain.
  ///
  /// In es, this message translates to:
  /// **'vuelve a heredar'**
  String get legendInheritAgain;

  /// No description provided for @legendInherited.
  ///
  /// In es, this message translates to:
  /// **'heredado'**
  String get legendInherited;

  /// No description provided for @legendSetHere.
  ///
  /// In es, this message translates to:
  /// **'cambiado aquí'**
  String get legendSetHere;

  /// No description provided for @library.
  ///
  /// In es, this message translates to:
  /// **'Biblioteca'**
  String get library;

  /// No description provided for @licenses.
  ///
  /// In es, this message translates to:
  /// **'Licencias'**
  String get licenses;

  /// No description provided for @lineHeight.
  ///
  /// In es, this message translates to:
  /// **'Interlineado del terminal'**
  String get lineHeight;

  /// No description provided for @lineNumber.
  ///
  /// In es, this message translates to:
  /// **'línea {line}'**
  String lineNumber(int line);

  /// No description provided for @linesCount.
  ///
  /// In es, this message translates to:
  /// **'{count} líneas'**
  String linesCount(int count);

  /// No description provided for @linkLeadsElsewhere.
  ///
  /// In es, this message translates to:
  /// **'Cuidado: el texto dice otra cosa, pero lleva a {url}'**
  String linkLeadsElsewhere(String url);

  /// Hoja que sale al tocar un enlace del terminal en el teléfono. Debajo va la dirección real.
  ///
  /// In es, this message translates to:
  /// **'¿Abrir este enlace?'**
  String get linkSheetTitle;

  /// No description provided for @linkSheetMisleads.
  ///
  /// In es, this message translates to:
  /// **'Cuidado: el texto dice «{text}», pero lleva a otro sitio.'**
  String linkSheetMisleads(String text);

  /// No description provided for @linkOpen.
  ///
  /// In es, this message translates to:
  /// **'Abrir'**
  String get linkOpen;

  /// No description provided for @linkNotOpened.
  ///
  /// In es, this message translates to:
  /// **'Los enlaces «{scheme}:» no se abren desde el terminal.'**
  String linkNotOpened(String scheme);

  /// No description provided for @localSentence.
  ///
  /// In es, this message translates to:
  /// **'Lo que conecte a {here} llega a {dest} como si saliera de {host}.'**
  String localSentence(String here, String dest, String host);

  /// No description provided for @keepLocalTerminals.
  ///
  /// In es, this message translates to:
  /// **'Conservar terminales locales al salir'**
  String get keepLocalTerminals;

  /// No description provided for @keepLocalTerminalsHelp.
  ///
  /// In es, this message translates to:
  /// **'Los terminales locales nuevos siguen en ejecución al salir de Vaelik y se recuperan al volver. Cerrar su pestaña o panel termina la sesión. Van en GNU Screen, que ocupa todo el terminal: lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.'**
  String get keepLocalTerminalsHelp;

  /// No description provided for @keepLocalTerminalsMissing.
  ///
  /// In es, this message translates to:
  /// **'Instala GNU Screen en este equipo para conservar los terminales locales.'**
  String get keepLocalTerminalsMissing;

  /// No description provided for @localShell.
  ///
  /// In es, this message translates to:
  /// **'Local'**
  String get localShell;

  /// No description provided for @localTerminal.
  ///
  /// In es, this message translates to:
  /// **'Terminal local'**
  String get localTerminal;

  /// No description provided for @localUser.
  ///
  /// In es, this message translates to:
  /// **'tu usuario local'**
  String get localUser;

  /// No description provided for @logChipStopped.
  ///
  /// In es, this message translates to:
  /// **'Registro detenido'**
  String get logChipStopped;

  /// No description provided for @logCommands.
  ///
  /// In es, this message translates to:
  /// **'Comandos'**
  String get logCommands;

  /// No description provided for @logCopied.
  ///
  /// In es, this message translates to:
  /// **'Copiado.'**
  String get logCopied;

  /// No description provided for @logCopyCommand.
  ///
  /// In es, this message translates to:
  /// **'Copiar el comando elegido y su salida'**
  String get logCopyCommand;

  /// No description provided for @logCopyLongCommand.
  ///
  /// In es, this message translates to:
  /// **'La salida de este comando pasa de 8 MB y no se ha copiado nada. Puedes exportarla a un archivo.'**
  String get logCopyLongCommand;

  /// No description provided for @logCopyLongText.
  ///
  /// In es, this message translates to:
  /// **'El texto de esta sesión pasa de 8 MB y no se ha copiado nada. Puedes exportarlo a un archivo.'**
  String get logCopyLongText;

  /// No description provided for @logCopyLongTitle.
  ///
  /// In es, this message translates to:
  /// **'Es demasiado texto para copiarlo'**
  String get logCopyLongTitle;

  /// No description provided for @logCopyText.
  ///
  /// In es, this message translates to:
  /// **'Copiar como texto'**
  String get logCopyText;

  /// No description provided for @logDelete.
  ///
  /// In es, this message translates to:
  /// **'Borrar el registro…'**
  String get logDelete;

  /// No description provided for @logDeleteBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra lo que se vio en esta sesión y su entrada. No se puede deshacer.'**
  String get logDeleteBody;

  /// No description provided for @logDeleteEntry.
  ///
  /// In es, this message translates to:
  /// **'Borrar esta entrada…'**
  String get logDeleteEntry;

  /// No description provided for @logDeleteEntryBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra cuándo fue esta sesión y cuánto duró. No se puede deshacer.'**
  String get logDeleteEntryBody;

  /// No description provided for @logDeleteEntryTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Borrar esta entrada?'**
  String get logDeleteEntryTitle;

  /// No description provided for @logDeleteOpenBody.
  ///
  /// In es, this message translates to:
  /// **'La sesión sigue abierta: deja de grabarse, y se borran lo grabado hasta ahora y su entrada. No se puede deshacer.'**
  String get logDeleteOpenBody;

  /// No description provided for @logDeleteOpenEntryBody.
  ///
  /// In es, this message translates to:
  /// **'La sesión sigue abierta, pero no quedará en Registros. No se puede deshacer.'**
  String get logDeleteOpenEntryBody;

  /// No description provided for @logDeleteTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Borrar este registro?'**
  String get logDeleteTitle;

  /// No description provided for @logEditNote.
  ///
  /// In es, this message translates to:
  /// **'Editar la nota'**
  String get logEditNote;

  /// No description provided for @logEndedTooltip.
  ///
  /// In es, this message translates to:
  /// **'El registro de esta conexión'**
  String get logEndedTooltip;

  /// No description provided for @logExportCast.
  ///
  /// In es, this message translates to:
  /// **'Asciicast (.cast)'**
  String get logExportCast;

  /// No description provided for @logExportCastHelp.
  ///
  /// In es, this message translates to:
  /// **'Con tiempos y colores; se reproduce con asciinema.'**
  String get logExportCastHelp;

  /// No description provided for @logExportCastNamed.
  ///
  /// In es, this message translates to:
  /// **'Exportar como asciicast (.cast)…'**
  String get logExportCastNamed;

  /// No description provided for @logExportNoText.
  ///
  /// In es, this message translates to:
  /// **'Esta sesión no tiene texto.'**
  String get logExportNoText;

  /// No description provided for @logExportText.
  ///
  /// In es, this message translates to:
  /// **'Texto (.txt)'**
  String get logExportText;

  /// No description provided for @logExportTextHelp.
  ///
  /// In es, this message translates to:
  /// **'Lo que se vio, sin colores ni tiempos.'**
  String get logExportTextHelp;

  /// No description provided for @logExportTextNamed.
  ///
  /// In es, this message translates to:
  /// **'Exportar como texto (.txt)…'**
  String get logExportTextNamed;

  /// No description provided for @logExported.
  ///
  /// In es, this message translates to:
  /// **'Guardado en {path}.'**
  String logExported(String path);

  /// No description provided for @logIncomplete.
  ///
  /// In es, this message translates to:
  /// **'Se corta antes del final: Vaelik se cerró de golpe.'**
  String get logIncomplete;

  /// No description provided for @logMarkBack.
  ///
  /// In es, this message translates to:
  /// **'Volvió la conexión'**
  String get logMarkBack;

  /// No description provided for @logMarkFull.
  ///
  /// In es, this message translates to:
  /// **'Registro lleno'**
  String get logMarkFull;

  /// No description provided for @logMarkLost.
  ///
  /// In es, this message translates to:
  /// **'Se cortó la conexión'**
  String get logMarkLost;

  /// No description provided for @logMarkOmitted.
  ///
  /// In es, this message translates to:
  /// **'Salida omitida'**
  String get logMarkOmitted;

  /// No description provided for @logMarkPause.
  ///
  /// In es, this message translates to:
  /// **'En pausa'**
  String get logMarkPause;

  /// No description provided for @logMenuEnded.
  ///
  /// In es, this message translates to:
  /// **'El registro de esta conexión'**
  String get logMenuEnded;

  /// No description provided for @logMenuNeverTyped.
  ///
  /// In es, this message translates to:
  /// **'nunca lo que escribes'**
  String get logMenuNeverTyped;

  /// No description provided for @logMenuPaused.
  ///
  /// In es, this message translates to:
  /// **'En pausa'**
  String get logMenuPaused;

  /// No description provided for @logMenuPausedSub.
  ///
  /// In es, this message translates to:
  /// **'Lo que sale ahora no se guarda'**
  String get logMenuPausedSub;

  /// No description provided for @logMenuSince.
  ///
  /// In es, this message translates to:
  /// **'Desde las {time}'**
  String logMenuSince(String time);

  /// No description provided for @logMenuTitle.
  ///
  /// In es, this message translates to:
  /// **'Se guarda lo que sale en pantalla'**
  String get logMenuTitle;

  /// No description provided for @logMoreActions.
  ///
  /// In es, this message translates to:
  /// **'Más acciones'**
  String get logMoreActions;

  /// No description provided for @logNeverExpires.
  ///
  /// In es, this message translates to:
  /// **'No caduca'**
  String get logNeverExpires;

  /// No description provided for @logNoText.
  ///
  /// In es, this message translates to:
  /// **'Toda esta sesión va dentro de un programa que ocupa todo el terminal, como tmux, GNU Screen o Mosh. Se puede reproducir, pero no deja texto: no sale en las búsquedas de Registros, no se exporta como texto y no tiene lista de comandos.'**
  String get logNoText;

  /// No description provided for @logNoteHelp.
  ///
  /// In es, this message translates to:
  /// **'No caduca: se guarda hasta que lo quites.'**
  String get logNoteHelp;

  /// No description provided for @logNoteHint.
  ///
  /// In es, this message translates to:
  /// **'Por qué lo guardas (opcional)'**
  String get logNoteHint;

  /// No description provided for @logNoteTitle.
  ///
  /// In es, this message translates to:
  /// **'Guardar este registro'**
  String get logNoteTitle;

  /// No description provided for @logOmitted.
  ///
  /// In es, this message translates to:
  /// **'Falta una parte: salió más deprisa de lo que se podía escribir.'**
  String get logOmitted;

  /// No description provided for @logOpenThis.
  ///
  /// In es, this message translates to:
  /// **'Abrir el registro de esta sesión'**
  String get logOpenThis;

  /// No description provided for @logOpening.
  ///
  /// In es, this message translates to:
  /// **'Abriendo el registro…'**
  String get logOpening;

  /// No description provided for @logPause.
  ///
  /// In es, this message translates to:
  /// **'Pausar el registro'**
  String get logPause;

  /// No description provided for @logPauseHelp.
  ///
  /// In es, this message translates to:
  /// **'Lo que salga mientras, no se guarda'**
  String get logPauseHelp;

  /// No description provided for @logPausePlayback.
  ///
  /// In es, this message translates to:
  /// **'Pausar'**
  String get logPausePlayback;

  /// No description provided for @logPausedFor.
  ///
  /// In es, this message translates to:
  /// **'En pausa · {duration}'**
  String logPausedFor(String duration);

  /// No description provided for @logPausedTotal.
  ///
  /// In es, this message translates to:
  /// **'{duration} en pausa'**
  String logPausedTotal(String duration);

  /// No description provided for @logPlay.
  ///
  /// In es, this message translates to:
  /// **'Reproducir'**
  String get logPlay;

  /// No description provided for @logPosition.
  ///
  /// In es, this message translates to:
  /// **'Momento de la sesión'**
  String get logPosition;

  /// No description provided for @logReadOnly.
  ///
  /// In es, this message translates to:
  /// **'Solo lectura'**
  String get logReadOnly;

  /// No description provided for @logRecordingTooltip.
  ///
  /// In es, this message translates to:
  /// **'Se guarda lo que sale en pantalla'**
  String get logRecordingTooltip;

  /// No description provided for @logResume.
  ///
  /// In es, this message translates to:
  /// **'Seguir grabando'**
  String get logResume;

  /// No description provided for @logResumeHelp.
  ///
  /// In es, this message translates to:
  /// **'El registro guarda un hueco con lo que duró la pausa'**
  String get logResumeHelp;

  /// No description provided for @logSaved.
  ///
  /// In es, this message translates to:
  /// **'Guardado'**
  String get logSaved;

  /// No description provided for @logSaveWithNote.
  ///
  /// In es, this message translates to:
  /// **'Guardar con una nota…'**
  String get logSaveWithNote;

  /// No description provided for @logSeeIt.
  ///
  /// In es, this message translates to:
  /// **'Ver el registro'**
  String get logSeeIt;

  /// No description provided for @logSpeed.
  ///
  /// In es, this message translates to:
  /// **'Velocidad: {speed}'**
  String logSpeed(String speed);

  /// No description provided for @logStillRecording.
  ///
  /// In es, this message translates to:
  /// **'Sigue grabando: lo de los últimos segundos aún no está aquí.'**
  String get logStillRecording;

  /// No description provided for @logStopAndDelete.
  ///
  /// In es, this message translates to:
  /// **'Detener y borrar'**
  String get logStopAndDelete;

  /// No description provided for @logStopEverywhere.
  ///
  /// In es, this message translates to:
  /// **'Activado en todos los hosts; se cambia en Ajustes'**
  String get logStopEverywhere;

  /// No description provided for @logStopFailed.
  ///
  /// In es, this message translates to:
  /// **'El registro se detuvo'**
  String get logStopFailed;

  /// No description provided for @logStopFailedText.
  ///
  /// In es, this message translates to:
  /// **'No se pudo seguir escribiendo. Falta lo que salió después.'**
  String get logStopFailedText;

  /// No description provided for @logStopFromGroup.
  ///
  /// In es, this message translates to:
  /// **'Lo hereda de {group}; se cambia en su editor'**
  String logStopFromGroup(String group);

  /// No description provided for @logStopEncryptingText.
  ///
  /// In es, this message translates to:
  /// **'Se estaba cifrando el vault por primera vez. No hay grabación de esta sesión; la próxima sí se grabará.'**
  String get logStopEncryptingText;

  /// No description provided for @logStopFull.
  ///
  /// In es, this message translates to:
  /// **'El registro está lleno'**
  String get logStopFull;

  /// No description provided for @logStopFullText.
  ///
  /// In es, this message translates to:
  /// **'Llegó al máximo de una sesión. Falta lo que salió después.'**
  String get logStopFullText;

  /// No description provided for @logStopHost.
  ///
  /// In es, this message translates to:
  /// **'No guardar registros de {host}…'**
  String logStopHost(String host);

  /// No description provided for @logStopNotStarted.
  ///
  /// In es, this message translates to:
  /// **'No se pudo empezar el registro'**
  String get logStopNotStarted;

  /// No description provided for @logStopNotStartedText.
  ///
  /// In es, this message translates to:
  /// **'No hay grabación de esta sesión.'**
  String get logStopNotStartedText;

  /// No description provided for @logStopOwn.
  ///
  /// In es, this message translates to:
  /// **'Activado en este host; se cambia en su editor'**
  String get logStopOwn;

  /// No description provided for @logTab.
  ///
  /// In es, this message translates to:
  /// **'Registro'**
  String get logTab;

  /// No description provided for @logTabTitle.
  ///
  /// In es, this message translates to:
  /// **'{label} · {when}'**
  String logTabTitle(String label, String when);

  /// No description provided for @logUnsave.
  ///
  /// In es, this message translates to:
  /// **'Dejar de guardar'**
  String get logUnsave;

  /// No description provided for @logUnsaveDeleted.
  ///
  /// In es, this message translates to:
  /// **'El registro se ha borrado: pasaba de los límites de Ajustes.'**
  String get logUnsaveDeleted;

  /// No description provided for @logUnsaveDeletesAction.
  ///
  /// In es, this message translates to:
  /// **'Dejar de guardar y borrar'**
  String get logUnsaveDeletesAction;

  /// No description provided for @logUnsaveDeletesBody.
  ///
  /// In es, this message translates to:
  /// **'Pasa de los límites de Ajustes: si dejas de guardarlo, se borra ahora. No se puede deshacer.'**
  String get logUnsaveDeletesBody;

  /// No description provided for @logViewerEmpty.
  ///
  /// In es, this message translates to:
  /// **'Abre un registro desde la página Registros.'**
  String get logViewerEmpty;

  /// No description provided for @logs.
  ///
  /// In es, this message translates to:
  /// **'Registros'**
  String get logs;

  /// No description provided for @logsAll.
  ///
  /// In es, this message translates to:
  /// **'Todas'**
  String get logsAll;

  /// No description provided for @logsAlsoHere.
  ///
  /// In es, this message translates to:
  /// **'También en este equipo'**
  String get logsAlsoHere;

  /// No description provided for @logsAppQuit.
  ///
  /// In es, this message translates to:
  /// **'Se cerró la app'**
  String get logsAppQuit;

  /// No description provided for @logsAppQuitAt.
  ///
  /// In es, this message translates to:
  /// **'Vaelik se cerró a las {time} sin acabar la sesión. Esto es lo último que se guardó.'**
  String logsAppQuitAt(String time);

  /// No description provided for @logsCommands.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 comando} other{{count} comandos}}'**
  String logsCommands(int count);

  /// No description provided for @logsConnectAgain.
  ///
  /// In es, this message translates to:
  /// **'Conectar otra vez'**
  String get logsConnectAgain;

  /// No description provided for @logsBytesOf.
  ///
  /// In es, this message translates to:
  /// **'{size} de {max}'**
  String logsBytesOf(String size, String max);

  /// No description provided for @logsCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 registro} other{{count} registros}}'**
  String logsCount(int count);

  /// No description provided for @logsCut.
  ///
  /// In es, this message translates to:
  /// **'Se cortó'**
  String get logsCut;

  /// No description provided for @logsCutAt.
  ///
  /// In es, this message translates to:
  /// **'La conexión se cortó a las {time}. Esto es lo último que se vio.'**
  String logsCutAt(String time);

  /// No description provided for @logsDeleteAll.
  ///
  /// In es, this message translates to:
  /// **'Borrar todos los registros'**
  String get logsDeleteAll;

  /// No description provided for @logsDeleteAllAction.
  ///
  /// In es, this message translates to:
  /// **'Borrar todos'**
  String get logsDeleteAllAction;

  /// No description provided for @logsDeleteAllEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Borrar todos…'**
  String get logsDeleteAllEllipsis;

  /// No description provided for @logsDeleteAllHelp.
  ///
  /// In es, this message translates to:
  /// **'{count} y {size}, también los guardados y las grabaciones que no aparecen en la lista. Las sesiones abiertas se conservan. No se puede deshacer.'**
  String logsDeleteAllHelp(String count, String size);

  /// No description provided for @logsDeleteAllTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Borrar todos los registros?'**
  String get logsDeleteAllTitle;

  /// No description provided for @logsEmptyBody.
  ///
  /// In es, this message translates to:
  /// **'Cada conexión deja aquí cuándo fue y cuánto duró. Para guardar también lo que se vio, activa el registro de sesión en un host, en un grupo o en Ajustes.'**
  String get logsEmptyBody;

  /// No description provided for @logsEmptyTitle.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay sesiones'**
  String get logsEmptyTitle;

  /// No description provided for @logsEverywhere.
  ///
  /// In es, this message translates to:
  /// **'Guardar el registro en todos los hosts'**
  String get logsEverywhere;

  /// No description provided for @logsEverywhereHelp.
  ///
  /// In es, this message translates to:
  /// **'Lo que sale en pantalla, con sus tiempos, para volver a verlo, buscar en él y exportarlo. Lo que pasa en tmux, GNU Screen o Mosh se puede reproducir, pero no buscar ni exportar como texto. Nunca lo que escribes: una contraseña que no se ve no queda; un cat .env, sí. Solo en este equipo.'**
  String get logsEverywhereHelp;

  /// No description provided for @logsExceptIn.
  ///
  /// In es, this message translates to:
  /// **'Desactivado en:'**
  String get logsExceptIn;

  /// No description provided for @logsFolder.
  ///
  /// In es, this message translates to:
  /// **'Carpeta'**
  String get logsFolder;

  /// No description provided for @logsGroup.
  ///
  /// In es, this message translates to:
  /// **'grupo'**
  String get logsGroup;

  /// No description provided for @logsHitAt.
  ///
  /// In es, this message translates to:
  /// **'A los {time} de la sesión'**
  String logsHitAt(String time);

  /// No description provided for @logsHost.
  ///
  /// In es, this message translates to:
  /// **'host'**
  String get logsHost;

  /// No description provided for @logsIncomplete.
  ///
  /// In es, this message translates to:
  /// **'Incompleto'**
  String get logsIncomplete;

  /// No description provided for @logsKeep.
  ///
  /// In es, this message translates to:
  /// **'Borrar los registros pasados'**
  String get logsKeep;

  /// No description provided for @logsKeepAlways.
  ///
  /// In es, this message translates to:
  /// **'Nunca'**
  String get logsKeepAlways;

  /// No description provided for @logsKeepDays.
  ///
  /// In es, this message translates to:
  /// **'{days, plural, =1{Al día} other{A los {days} días}}'**
  String logsKeepDays(int days);

  /// No description provided for @logsKeepHelp.
  ///
  /// In es, this message translates to:
  /// **'Los guardados no caducan nunca.'**
  String get logsKeepHelp;

  /// No description provided for @logsLastCommands.
  ///
  /// In es, this message translates to:
  /// **'Últimos comandos'**
  String get logsLastCommands;

  /// No description provided for @logsLimitAction.
  ///
  /// In es, this message translates to:
  /// **'Cambiar y borrar'**
  String get logsLimitAction;

  /// No description provided for @logsLimitBody.
  ///
  /// In es, this message translates to:
  /// **'Al cambiar el límite se borra lo que pasa de él: {size}. Lo guardado se conserva. No se puede deshacer.'**
  String logsLimitBody(String size);

  /// No description provided for @logsLimitTitle.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{¿Borrar 1 registro?} other{¿Borrar {count} registros?}}'**
  String logsLimitTitle(int count);

  /// No description provided for @logsLive.
  ///
  /// In es, this message translates to:
  /// **'Grabando'**
  String get logsLive;

  /// No description provided for @logsLocal.
  ///
  /// In es, this message translates to:
  /// **'Locales'**
  String get logsLocal;

  /// No description provided for @logsLocalHelp.
  ///
  /// In es, this message translates to:
  /// **'Tu propio equipo. Por defecto no.'**
  String get logsLocalHelp;

  /// No description provided for @logsLocalTerminals.
  ///
  /// In es, this message translates to:
  /// **'También los terminales locales'**
  String get logsLocalTerminals;

  /// No description provided for @logsMoreHits.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{y 1 más} other{y {count} más}}'**
  String logsMoreHits(int count);

  /// No description provided for @logsNoLimit.
  ///
  /// In es, this message translates to:
  /// **'Sin límite'**
  String get logsNoLimit;

  /// No description provided for @logsNoRecording.
  ///
  /// In es, this message translates to:
  /// **'Esta sesión no tiene registro: solo cuándo y cuánto duró.'**
  String get logsNoRecording;

  /// No description provided for @logsNoneOff.
  ///
  /// In es, this message translates to:
  /// **'Ningún host ni grupo lo desactiva.'**
  String get logsNoneOff;

  /// No description provided for @logsNoneOn.
  ///
  /// In es, this message translates to:
  /// **'Ningún host ni grupo lo activa por su cuenta.'**
  String get logsNoneOn;

  /// No description provided for @logsNoText.
  ///
  /// In es, this message translates to:
  /// **'Sin texto'**
  String get logsNoText;

  /// No description provided for @logsNotRecorded.
  ///
  /// In es, this message translates to:
  /// **'Sin registro'**
  String get logsNotRecorded;

  /// No description provided for @logsNotStarted.
  ///
  /// In es, this message translates to:
  /// **'No se pudo grabar'**
  String get logsNotStarted;

  /// No description provided for @logsNothing.
  ///
  /// In es, this message translates to:
  /// **'Ninguna sesión con estos filtros.'**
  String get logsNothing;

  /// No description provided for @logsNow.
  ///
  /// In es, this message translates to:
  /// **'ahora'**
  String get logsNow;

  /// No description provided for @logsOnlyIn.
  ///
  /// In es, this message translates to:
  /// **'Activado solo en:'**
  String get logsOnlyIn;

  /// No description provided for @logsOpen.
  ///
  /// In es, this message translates to:
  /// **'Abrir el registro'**
  String get logsOpen;

  /// No description provided for @logsOpenEntry.
  ///
  /// In es, this message translates to:
  /// **'Abierta'**
  String get logsOpenEntry;

  /// No description provided for @logsOpenHere.
  ///
  /// In es, this message translates to:
  /// **'Abrir aquí'**
  String get logsOpenHere;

  /// No description provided for @logsRecorded.
  ///
  /// In es, this message translates to:
  /// **'Con registro'**
  String get logsRecorded;

  /// No description provided for @logsSaved.
  ///
  /// In es, this message translates to:
  /// **'Guardadas'**
  String get logsSaved;

  /// No description provided for @logsSavedCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 guardado} other{{count} guardados}}'**
  String logsSavedCount(int count);

  /// No description provided for @logsSearchHint.
  ///
  /// In es, this message translates to:
  /// **'Busca en lo que se vio: comandos y salida'**
  String get logsSearchHint;

  /// No description provided for @logsSearchNone.
  ///
  /// In es, this message translates to:
  /// **'Nada en lo grabado.'**
  String get logsSearchNone;

  /// No description provided for @logsSearchNote.
  ///
  /// In es, this message translates to:
  /// **'Se busca en el texto de lo grabado. Las sesiones en tmux, GNU Screen o Mosh se pueden reproducir, pero no tienen texto. Las sesiones sin registro solo guardan cuándo y cuánto duraron.'**
  String get logsSearchNote;

  /// No description provided for @logsSearching.
  ///
  /// In es, this message translates to:
  /// **'Buscando…'**
  String get logsSearching;

  /// No description provided for @logsSessionTitle.
  ///
  /// In es, this message translates to:
  /// **'Registros de sesión'**
  String get logsSessionTitle;

  /// No description provided for @logsKeptFor.
  ///
  /// In es, this message translates to:
  /// **'{days, plural, =1{se guardan 1 día} other{se guardan {days} días}}'**
  String logsKeptFor(int days);

  /// No description provided for @logsSettings.
  ///
  /// In es, this message translates to:
  /// **'Ajustes de registros'**
  String get logsSettings;

  /// No description provided for @logsSettingsEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Ajustes de registros…'**
  String get logsSettingsEllipsis;

  /// No description provided for @logsSpace.
  ///
  /// In es, this message translates to:
  /// **'Espacio máximo'**
  String get logsSpace;

  /// No description provided for @logsSpaceHelp.
  ///
  /// In es, this message translates to:
  /// **'Al llegar, se borran primero los más antiguos sin guardar.'**
  String get logsSpaceHelp;

  /// No description provided for @logsToday.
  ///
  /// In es, this message translates to:
  /// **'Hoy'**
  String get logsToday;

  /// No description provided for @logsUnencrypted.
  ///
  /// In es, this message translates to:
  /// **'Se guardan sin cifrar, en una carpeta que solo puede leer tu usuario, porque el vault tampoco está cifrado. Cuando lo cifres, se cifrarán con él.'**
  String get logsUnencrypted;

  /// No description provided for @logsWhereNote.
  ///
  /// In es, this message translates to:
  /// **'En el editor de cada host o grupo, «Registro de sesión» › Avanzado: se hereda como el resto, de los grupos al host.'**
  String get logsWhereNote;

  /// No description provided for @logsYesterday.
  ///
  /// In es, this message translates to:
  /// **'Ayer'**
  String get logsYesterday;

  /// No description provided for @lostInLog.
  ///
  /// In es, this message translates to:
  /// **'Lo que se vio hasta ahora está en su registro, aunque cierres esta pestaña.'**
  String get lostInLog;

  /// No description provided for @lostKeptInTmux.
  ///
  /// In es, this message translates to:
  /// **'Tu sesión sigue en tmux en {host}: al volver la encontrarás como estaba. Lo que escribas ahora no se envía.'**
  String lostKeptInTmux(String host);

  /// No description provided for @lostNewShell.
  ///
  /// In es, this message translates to:
  /// **'Lo que escribas ahora no se envía. Al volver se abre un terminal nuevo: lo que corría en {host} no sigue.'**
  String lostNewShell(String host);

  /// No description provided for @madeCompleted.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host completado} other{{count} hosts completados}}'**
  String madeCompleted(int count);

  /// No description provided for @madeGroups.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 grupo, con sus ajustes} other{{count} grupos, con sus ajustes}}'**
  String madeGroups(int count);

  /// No description provided for @madeIdentities.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 identidad} other{{count} identidades}}'**
  String madeIdentities(int count);

  /// No description provided for @madeKey.
  ///
  /// In es, this message translates to:
  /// **'Clave guardada en {path}'**
  String madeKey(String path);

  /// No description provided for @madeKeyUsers.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Ahora la usa {names}} other{Ahora la usan {names}}}'**
  String madeKeyUsers(int count, String names);

  /// No description provided for @madeKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 clave de host de confianza, en Biblioteca › Hosts conocidos} other{{count} claves de host de confianza, en Biblioteca › Hosts conocidos}}'**
  String madeKnownHosts(int count);

  /// No description provided for @madeSkipped.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host ya estaba de antes y conserva tus cambios} other{{count} hosts ya estaban de antes y conservan tus cambios}}'**
  String madeSkipped(int count);

  /// No description provided for @madeSnippets.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 snippet, en Biblioteca › Snippets} other{{count} snippets, en Biblioteca › Snippets}}'**
  String madeSnippets(int count);

  /// No description provided for @madeTunnels.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 túnel, en Biblioteca › Túneles} other{{count} túneles, en Biblioteca › Túneles}}'**
  String madeTunnels(int count);

  /// No description provided for @makeKey.
  ///
  /// In es, this message translates to:
  /// **'Crear la clave'**
  String get makeKey;

  /// No description provided for @makingKey.
  ///
  /// In es, this message translates to:
  /// **'Creando…'**
  String get makingKey;

  /// No description provided for @manageSnippets.
  ///
  /// In es, this message translates to:
  /// **'Gestionar snippets…'**
  String get manageSnippets;

  /// No description provided for @markerCertAuthority.
  ///
  /// In es, this message translates to:
  /// **'Autoridad de certificados: confía en los hosts que firma'**
  String get markerCertAuthority;

  /// No description provided for @markerRevoked.
  ///
  /// In es, this message translates to:
  /// **'Revocada: se rechaza siempre'**
  String get markerRevoked;

  /// No description provided for @matchCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{ninguna coincide} =1{1 coincide} other{{count} coinciden}}'**
  String matchCount(int count);

  /// No description provided for @matchesHost.
  ///
  /// In es, this message translates to:
  /// **'Coincide con {host}'**
  String matchesHost(String host);

  /// No description provided for @maximizePane.
  ///
  /// In es, this message translates to:
  /// **'Maximizar el panel'**
  String get maximizePane;

  /// No description provided for @menuFile.
  ///
  /// In es, this message translates to:
  /// **'Archivo'**
  String get menuFile;

  /// No description provided for @menuHelp.
  ///
  /// In es, this message translates to:
  /// **'Ayuda'**
  String get menuHelp;

  /// No description provided for @menuLockVault.
  ///
  /// In es, this message translates to:
  /// **'Bloquear vault'**
  String get menuLockVault;

  /// No description provided for @menuPreferences.
  ///
  /// In es, this message translates to:
  /// **'Ajustes…'**
  String get menuPreferences;

  /// No description provided for @menuView.
  ///
  /// In es, this message translates to:
  /// **'Ver'**
  String get menuView;

  /// No description provided for @menuWindow.
  ///
  /// In es, this message translates to:
  /// **'Ventana'**
  String get menuWindow;

  /// No description provided for @milliseconds.
  ///
  /// In es, this message translates to:
  /// **'{ms} ms'**
  String milliseconds(int ms);

  /// No description provided for @minimumContrast.
  ///
  /// In es, this message translates to:
  /// **'Contraste mínimo'**
  String get minimumContrast;

  /// No description provided for @minimumContrastHelp.
  ///
  /// In es, this message translates to:
  /// **'Aclara u oscurece el texto del terminal que no se lee sobre su fondo.'**
  String get minimumContrastHelp;

  /// No description provided for @missingAddress.
  ///
  /// In es, this message translates to:
  /// **'Falta la dirección.'**
  String get missingAddress;

  /// No description provided for @missingJump.
  ///
  /// In es, this message translates to:
  /// **'Añade al menos un host por el que saltar.'**
  String get missingJump;

  /// No description provided for @missingProxy.
  ///
  /// In es, this message translates to:
  /// **'Falta el servidor o el puerto del proxy.'**
  String get missingProxy;

  /// No description provided for @missingProxyCommand.
  ///
  /// In es, this message translates to:
  /// **'Falta el ProxyCommand.'**
  String get missingProxyCommand;

  /// No description provided for @missingSocket.
  ///
  /// In es, this message translates to:
  /// **'Falta la ruta del socket del agente.'**
  String get missingSocket;

  /// No description provided for @moreActions.
  ///
  /// In es, this message translates to:
  /// **'Más acciones'**
  String get moreActions;

  /// No description provided for @moshFallbackNoClient.
  ///
  /// In es, this message translates to:
  /// **'sin Mosh: falta mosh-client en este equipo (brew install mosh, o apt install mosh) · sigue por SSH'**
  String get moshFallbackNoClient;

  /// No description provided for @moshFallbackNoServer.
  ///
  /// In es, this message translates to:
  /// **'sin Mosh: el servidor no tiene mosh-server · sigue por SSH'**
  String get moshFallbackNoServer;

  /// No description provided for @moshFallbackNoUdp.
  ///
  /// In es, this message translates to:
  /// **'sin Mosh: no llega el UDP del servidor (un cortafuegos, o una red que no lo deja pasar) · sigue por SSH'**
  String get moshFallbackNoUdp;

  /// No description provided for @moshFallbackOther.
  ///
  /// In es, this message translates to:
  /// **'sin Mosh: {said} · sigue por SSH'**
  String moshFallbackOther(String said);

  /// No description provided for @moshFallbackWindows.
  ///
  /// In es, this message translates to:
  /// **'sin Mosh: en Windows todavía no · sigue por SSH'**
  String get moshFallbackWindows;

  /// No description provided for @moshNote.
  ///
  /// In es, this message translates to:
  /// **'Hace falta mosh-server en el servidor y mosh-client en este equipo (macOS: brew install mosh; Linux: apt o dnf install mosh). El UDP va directo: los saltos solo sirven para arrancarlo. Si no llega, la sesión sigue por SSH, y en tmux si el servidor lo tiene. Mosh ocupa todo el terminal y solo trae lo que está a la vista: no se puede volver a lo que ya pasó, lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.'**
  String get moshNote;

  /// No description provided for @moshOff.
  ///
  /// In es, this message translates to:
  /// **'Apagado: SSH'**
  String get moshOff;

  /// No description provided for @moshOn.
  ///
  /// In es, this message translates to:
  /// **'Encendido: por Mosh cuando se pueda'**
  String get moshOn;

  /// No description provided for @moshServer.
  ///
  /// In es, this message translates to:
  /// **'Servidor de Mosh'**
  String get moshServer;

  /// No description provided for @moshServerHelp.
  ///
  /// In es, this message translates to:
  /// **'Dónde está mosh-server en el servidor, si no está en su PATH: /opt/homebrew/bin/mosh-server'**
  String get moshServerHelp;

  /// No description provided for @moshTip.
  ///
  /// In es, this message translates to:
  /// **'La sesión va por Mosh: sigue aunque cambies de red. No se puede volver a lo que ya pasó; lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado.'**
  String get moshTip;

  /// No description provided for @moveEarlier.
  ///
  /// In es, this message translates to:
  /// **'Mover antes'**
  String get moveEarlier;

  /// No description provided for @moveLater.
  ///
  /// In es, this message translates to:
  /// **'Mover después'**
  String get moveLater;

  /// No description provided for @moveToNewTab.
  ///
  /// In es, this message translates to:
  /// **'Mover a una pestaña nueva'**
  String get moveToNewTab;

  /// No description provided for @movedToGroup.
  ///
  /// In es, this message translates to:
  /// **'{host} está ahora en {group}.'**
  String movedToGroup(String host, String group);

  /// No description provided for @name.
  ///
  /// In es, this message translates to:
  /// **'Nombre'**
  String get name;

  /// No description provided for @nameAndMore.
  ///
  /// In es, this message translates to:
  /// **'{name} y {count} más'**
  String nameAndMore(String name, int count);

  /// No description provided for @nameNoSlash.
  ///
  /// In es, this message translates to:
  /// **'Un nombre no puede llevar «/».'**
  String get nameNoSlash;

  /// No description provided for @namesAndMore.
  ///
  /// In es, this message translates to:
  /// **'{names} y {count} más'**
  String namesAndMore(String names, int count);

  /// No description provided for @netKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'no se ha podido leer known_hosts.'**
  String get netKnownHosts;

  /// No description provided for @netLost.
  ///
  /// In es, this message translates to:
  /// **'se ha perdido la conexión.'**
  String get netLost;

  /// No description provided for @netNoAnswer.
  ///
  /// In es, this message translates to:
  /// **'no responde ({seconds} s sin respuesta).'**
  String netNoAnswer(int seconds);

  /// No description provided for @netNotFound.
  ///
  /// In es, this message translates to:
  /// **'no se encuentra el host.'**
  String get netNotFound;

  /// No description provided for @netOther.
  ///
  /// In es, this message translates to:
  /// **'ha fallado la red (más en «Detalles»).'**
  String get netOther;

  /// No description provided for @netProxyCommand.
  ///
  /// In es, this message translates to:
  /// **'el ProxyCommand ha fallado: {said}'**
  String netProxyCommand(String said);

  /// No description provided for @netRefused.
  ///
  /// In es, this message translates to:
  /// **'conexión rechazada.'**
  String get netRefused;

  /// No description provided for @netTimeout.
  ///
  /// In es, this message translates to:
  /// **'tiempo de espera agotado.'**
  String get netTimeout;

  /// No description provided for @netUnreachable.
  ///
  /// In es, this message translates to:
  /// **'no se llega al host.'**
  String get netUnreachable;

  /// No description provided for @netUnreachableMac.
  ///
  /// In es, this message translates to:
  /// **'no se llega al host. Si está en tu red local, mira que Vaelik tenga permiso en Ajustes del Sistema › Privacidad y seguridad › Red local.'**
  String get netUnreachableMac;

  /// No description provided for @newEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Nuevo…'**
  String get newEllipsis;

  /// No description provided for @newFolder.
  ///
  /// In es, this message translates to:
  /// **'Nueva carpeta'**
  String get newFolder;

  /// No description provided for @newGroup.
  ///
  /// In es, this message translates to:
  /// **'Nuevo grupo'**
  String get newGroup;

  /// No description provided for @newGroupTitle.
  ///
  /// In es, this message translates to:
  /// **'Nuevo grupo'**
  String get newGroupTitle;

  /// No description provided for @newHost.
  ///
  /// In es, this message translates to:
  /// **'Nuevo host'**
  String get newHost;

  /// No description provided for @newHostHere.
  ///
  /// In es, this message translates to:
  /// **'Nuevo host aquí'**
  String get newHostHere;

  /// No description provided for @newHostTitle.
  ///
  /// In es, this message translates to:
  /// **'Nuevo host'**
  String get newHostTitle;

  /// No description provided for @newIdentity.
  ///
  /// In es, this message translates to:
  /// **'Nueva identidad'**
  String get newIdentity;

  /// No description provided for @newIdentityEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Nueva identidad…'**
  String get newIdentityEllipsis;

  /// No description provided for @newKey.
  ///
  /// In es, this message translates to:
  /// **'Nueva clave'**
  String get newKey;

  /// No description provided for @newKeyAction.
  ///
  /// In es, this message translates to:
  /// **'Nueva clave…'**
  String get newKeyAction;

  /// No description provided for @newKeyWhere.
  ///
  /// In es, this message translates to:
  /// **'Se guarda en {private} (solo tú puedes leerla) y su parte pública en {public}.'**
  String newKeyWhere(String private, String public);

  /// No description provided for @newLocalTerminal.
  ///
  /// In es, this message translates to:
  /// **'Terminal local nuevo'**
  String get newLocalTerminal;

  /// No description provided for @newPane.
  ///
  /// In es, this message translates to:
  /// **'Panel nuevo'**
  String get newPane;

  /// No description provided for @newPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso nueva'**
  String get newPassphrase;

  /// No description provided for @newSnippet.
  ///
  /// In es, this message translates to:
  /// **'Nuevo snippet'**
  String get newSnippet;

  /// No description provided for @newSubgroup.
  ///
  /// In es, this message translates to:
  /// **'Nuevo subgrupo'**
  String get newSubgroup;

  /// No description provided for @newTunnel.
  ///
  /// In es, this message translates to:
  /// **'Nuevo túnel'**
  String get newTunnel;

  /// No description provided for @newsConnectionBody.
  ///
  /// In es, this message translates to:
  /// **'Si el servidor se va, se nota en segundos y la conexión vuelve sola; con la sesión persistente, vuelves al mismo terminal en tmux. Al conectar y al reconectar, el camino hasta el host, animado.'**
  String get newsConnectionBody;

  /// No description provided for @newsConnectionTitle.
  ///
  /// In es, this message translates to:
  /// **'Conexión viva'**
  String get newsConnectionTitle;

  /// No description provided for @newsEditorBody.
  ///
  /// In es, this message translates to:
  /// **'Lo heredado se ve con borde discontinuo y de dónde viene; se cambia escribiendo encima, y ↺ vuelve a heredarlo. Lo avanzado, plegado. Igual en grupos, y la misma rejilla en identidades.'**
  String get newsEditorBody;

  /// No description provided for @newsEditorTitle.
  ///
  /// In es, this message translates to:
  /// **'Un editor de hosts más claro'**
  String get newsEditorTitle;

  /// No description provided for @newsEnvBody.
  ///
  /// In es, this message translates to:
  /// **'Marca un grupo como Producción, Pruebas o con un nombre y color propios: sus pestañas y terminales lo dicen, para no escribir en el servidor equivocado.'**
  String get newsEnvBody;

  /// No description provided for @newsEnvTitle.
  ///
  /// In es, this message translates to:
  /// **'El entorno de cada servidor, a la vista'**
  String get newsEnvTitle;

  /// No description provided for @newsFavoritesBody.
  ///
  /// In es, this message translates to:
  /// **'La estrella al pasar el ratón por un host: arriba en la barra, en el raíl, en la paleta y en el inicio, en el orden que les des.'**
  String get newsFavoritesBody;

  /// No description provided for @newsFavoritesTitle.
  ///
  /// In es, this message translates to:
  /// **'Favoritos'**
  String get newsFavoritesTitle;

  /// No description provided for @newsFocusBody.
  ///
  /// In es, this message translates to:
  /// **'La barra lateral se pliega en iconos o se oculta ({keys}), sola al abrir una sesión si quieres, y oculta se asoma al dejar el ratón en el borde. Su ancho se cambia arrastrando el borde, y el terminal tiene más margen. Todo en Ajustes › General.'**
  String newsFocusBody(String keys);

  /// No description provided for @newsFocusTitle.
  ///
  /// In es, this message translates to:
  /// **'Más sitio para el terminal'**
  String get newsFocusTitle;

  /// No description provided for @newsFresh.
  ///
  /// In es, this message translates to:
  /// **'nuevo'**
  String get newsFresh;

  /// No description provided for @newsHopsBody.
  ///
  /// In es, this message translates to:
  /// **'Con un bastion por medio, la tarjeta de la latencia dice cuánto tarda cada salto, para ver qué parte del camino va lenta.'**
  String get newsHopsBody;

  /// No description provided for @newsHopsTitle.
  ///
  /// In es, this message translates to:
  /// **'La latencia de cada salto'**
  String get newsHopsTitle;

  /// No description provided for @newsIdentitiesBody.
  ///
  /// In es, this message translates to:
  /// **'Usuario, claves y agente con un nombre, para un grupo entero o varios hosts a la vez.'**
  String get newsIdentitiesBody;

  /// No description provided for @newsIdentitiesTitle.
  ///
  /// In es, this message translates to:
  /// **'Identidades'**
  String get newsIdentitiesTitle;

  /// No description provided for @newsImportBody.
  ///
  /// In es, this message translates to:
  /// **'Hosts, grupos, identidades y túneles de Termius, PuTTY, KiTTY, MobaXterm, Tabby o SecureCRT, y hosts de un CSV, desde «…» › Importar… en la barra lateral. Las contraseñas no se traen.'**
  String get newsImportBody;

  /// No description provided for @newsImportTitle.
  ///
  /// In es, this message translates to:
  /// **'Importar desde tu cliente anterior'**
  String get newsImportTitle;

  /// No description provided for @newsKeysBody.
  ///
  /// In es, this message translates to:
  /// **'Crea claves Ed25519, ECDSA o RSA, importa las tuyas, mira sus huellas y súbelas a un servidor sin salir de Vaelik, como ssh-copy-id.'**
  String get newsKeysBody;

  /// No description provided for @newsKeysTitle.
  ///
  /// In es, this message translates to:
  /// **'Claves'**
  String get newsKeysTitle;

  /// No description provided for @newsLatencyBody.
  ///
  /// In es, this message translates to:
  /// **'La barra de estado dice cuánto tarda el servidor en responder, con una gráfica de las últimas comprobaciones; en ámbar si sube mucho sobre lo habitual. Al pasar el ratón, la ruta y el cifrado.'**
  String get newsLatencyBody;

  /// No description provided for @newsLatencyTitle.
  ///
  /// In es, this message translates to:
  /// **'La latencia, siempre a la vista'**
  String get newsLatencyTitle;

  /// No description provided for @newsLinesBody.
  ///
  /// In es, this message translates to:
  /// **'Un host puede ser SSH, Telnet o un puerto serie de este equipo, para la consola de un switch o un router. «Puerto serie» en el inicio abre uno a mano. Telnet avisa de que no cifra.'**
  String get newsLinesBody;

  /// No description provided for @newsLinesTitle.
  ///
  /// In es, this message translates to:
  /// **'Telnet y puerto serie'**
  String get newsLinesTitle;

  /// No description provided for @newsLogoBody.
  ///
  /// In es, this message translates to:
  /// **'Una V con las orejas de un lobo y el > de la consola: en el icono de la app y, dentro, en la bienvenida, el inicio, Acerca de y aquí, en los colores de tu tema. El lobo entero sale cuando aún no tienes hosts, mientras conectas y con el vault bloqueado.'**
  String get newsLogoBody;

  /// No description provided for @newsLogoTitle.
  ///
  /// In es, this message translates to:
  /// **'Logo nuevo'**
  String get newsLogoTitle;

  /// No description provided for @newsLogsBody.
  ///
  /// In es, this message translates to:
  /// **'Cada conexión deja su entrada en Registros ({shortcut}): dónde, cuándo y cómo acabó. Donde lo actives (Ajustes › Registros, o en un grupo o un host), también lo que salió en pantalla, para buscar en él, volver a verlo comando a comando y exportarlo. Nunca lo que escribes; viene apagado mientras no vaya cifrado.'**
  String newsLogsBody(String shortcut);

  /// No description provided for @newsLogsTitle.
  ///
  /// In es, this message translates to:
  /// **'Registros de sesión'**
  String get newsLogsTitle;

  /// No description provided for @newsManyHostsBody.
  ///
  /// In es, this message translates to:
  /// **'Un snippet en los hosts que elijas, cada uno en su panel; un snippet al conectar, heredable; y en SFTP, «Abrir con…»: lo editas aquí y se sube al guardarlo.'**
  String get newsManyHostsBody;

  /// No description provided for @newsManyHostsTitle.
  ///
  /// In es, this message translates to:
  /// **'Snippets en varios hosts'**
  String get newsManyHostsTitle;

  /// No description provided for @newsMoreThemesBody.
  ///
  /// In es, this message translates to:
  /// **'Monitor, con letras verdes de verdad; Berenjena, con el terminal morado; Búnker, todo en un solo fósforo; Marino, verde sobre azul marino; y Catppuccin, Dracula y Tokyo Night para toda la ventana. En Ajustes › Apariencia.'**
  String get newsMoreThemesBody;

  /// No description provided for @newsMoreThemesTitle.
  ///
  /// In es, this message translates to:
  /// **'Siete familias de temas más'**
  String get newsMoreThemesTitle;

  /// No description provided for @newsMoshBody.
  ///
  /// In es, this message translates to:
  /// **'En «Avanzado» de un host: la sesión sigue aunque cambies de red o duermas el portátil. Usa el mosh-client que tengas instalado, y si no llega el UDP, sigue por SSH.'**
  String get newsMoshBody;

  /// No description provided for @newsMoshTitle.
  ///
  /// In es, this message translates to:
  /// **'Mosh, si lo quieres'**
  String get newsMoshTitle;

  /// No description provided for @newsPaletteBody.
  ///
  /// In es, this message translates to:
  /// **'Todo lo que hace la ventana, tus hosts, snippets y los comandos que ya ejecutaste, a unas letras ({shortcut}). El historial se queda en este equipo y nunca guarda contraseñas.'**
  String newsPaletteBody(String shortcut);

  /// No description provided for @newsPaletteTitle.
  ///
  /// In es, this message translates to:
  /// **'Paleta de comandos e historial'**
  String get newsPaletteTitle;

  /// No description provided for @newsPanesBody.
  ///
  /// In es, this message translates to:
  /// **'Divide una pestaña ({split}) o arrastra otra, o un host, sobre un terminal; escribe en varios paneles a la vez ({broadcast}). Con exit, la pestaña se cierra sola.'**
  String newsPanesBody(String split, String broadcast);

  /// No description provided for @newsPanesBody2.
  ///
  /// In es, this message translates to:
  /// **'Arrastrar una pestaña sobre un terminal ya no mueve la ventana. El menú de cada panel lo mueve a su pestaña, lo intercambia o iguala tamaños ({keys}); el panel nuevo ofrece las pestañas abiertas, cada panel tiene su nombre y el borde entre ellos se ve y se agarra.'**
  String newsPanesBody2(String keys);

  /// No description provided for @newsPanesTitle.
  ///
  /// In es, this message translates to:
  /// **'Paneles y difusión'**
  String get newsPanesTitle;

  /// No description provided for @newsPanesTitle2.
  ///
  /// In es, this message translates to:
  /// **'Paneles sin adivinar'**
  String get newsPanesTitle2;

  /// No description provided for @newsSearchBody.
  ///
  /// In es, this message translates to:
  /// **'{keys} abre la paleta con las pestañas abiertas, las conexiones recientes, los hosts, las acciones y lo que ya ejecutaste. Empieza por > para ver solo las acciones.'**
  String newsSearchBody(String keys);

  /// No description provided for @newsSearchTitle.
  ///
  /// In es, this message translates to:
  /// **'Un atajo para buscarlo todo'**
  String get newsSearchTitle;

  /// No description provided for @newsSecurityKeysBody.
  ///
  /// In es, this message translates to:
  /// **'Claves en una YubiKey u otra llave FIDO2: se crean en «Nueva clave», y al conectar la app pide el toque y el PIN. Los certificados que caducan avisan la última semana.'**
  String get newsSecurityKeysBody;

  /// No description provided for @newsSecurityKeysTitle.
  ///
  /// In es, this message translates to:
  /// **'Llaves de seguridad'**
  String get newsSecurityKeysTitle;

  /// No description provided for @newsSftpBody.
  ///
  /// In es, this message translates to:
  /// **'Arrastra entre este equipo y el servidor, con cola, reanudación y lo que ya existe resuelto a tu manera ({shortcut}).'**
  String newsSftpBody(String shortcut);

  /// No description provided for @newsSftpTitle.
  ///
  /// In es, this message translates to:
  /// **'SFTP de doble panel'**
  String get newsSftpTitle;

  /// No description provided for @newsShortcutsBody.
  ///
  /// In es, this message translates to:
  /// **'{keys} abre la lista de atajos, con búsqueda, y los botones dicen el suyo al pasar el ratón.'**
  String newsShortcutsBody(String keys);

  /// No description provided for @newsShortcutsTitle.
  ///
  /// In es, this message translates to:
  /// **'Todos los atajos, a mano'**
  String get newsShortcutsTitle;

  /// No description provided for @newsSidebarBody.
  ///
  /// In es, this message translates to:
  /// **'Todos los hosts están en Hosts ({keys}), con filtros por entorno, etiqueta y sistema. La barra lateral se queda con lo de cada día: lo abierto, los favoritos y los recientes, con la Biblioteca en una fila; plegada en raíl, lo abierto cabe en un contador.'**
  String newsSidebarBody(String keys);

  /// No description provided for @newsSidebarTitle.
  ///
  /// In es, this message translates to:
  /// **'Los hosts, en su página'**
  String get newsSidebarTitle;

  /// No description provided for @newsSnippetsBody.
  ///
  /// In es, this message translates to:
  /// **'Comandos con variables a un atajo ({shortcut}), y las claves en las que confías, con las de ~/.ssh/known_hosts.'**
  String newsSnippetsBody(String shortcut);

  /// No description provided for @newsSnippetsTitle.
  ///
  /// In es, this message translates to:
  /// **'Snippets y hosts conocidos'**
  String get newsSnippetsTitle;

  /// No description provided for @newsStartBody.
  ///
  /// In es, this message translates to:
  /// **'La conexión rápida completa con tus hosts y las direcciones que ya usaste; debajo, las conexiones recientes con cuánto duraron y los túneles abiertos.'**
  String get newsStartBody;

  /// No description provided for @newsStartTitle.
  ///
  /// In es, this message translates to:
  /// **'Un inicio para volver a lo de siempre'**
  String get newsStartTitle;

  /// No description provided for @newsSuggestBody.
  ///
  /// In es, this message translates to:
  /// **'Lo que sigue sale en gris, del historial de ese host, de tus snippets y de comandos comunes; → lo escribe. Todo en este equipo.'**
  String get newsSuggestBody;

  /// No description provided for @newsSuggestTitle.
  ///
  /// In es, this message translates to:
  /// **'Sugerencias mientras escribes'**
  String get newsSuggestTitle;

  /// No description provided for @newsSystemBody2.
  ///
  /// In es, this message translates to:
  /// **'Debian, Ubuntu, Fedora, Alpine y 22 sistemas más, con su logo del color de su entorno; macOS y Windows, con un icono propio. Para los que no lo dicen al conectar, como los de Tailscale SSH, «Averiguar el sistema» en su menú lee /etc/os-release; o en todos, desde Ajustes › General.'**
  String get newsSystemBody2;

  /// No description provided for @newsSystemTitle2.
  ///
  /// In es, this message translates to:
  /// **'El sistema de cada servidor, con su logo'**
  String get newsSystemTitle2;

  /// No description provided for @newsTerminalBody.
  ///
  /// In es, this message translates to:
  /// **'Copiar al seleccionar, pegar con clic derecho, errores y direcciones en color, atajos de Mac o de PC. Por host: la codificación (Latin-1, CP437…), el retroceso y sus propios colores.'**
  String get newsTerminalBody;

  /// No description provided for @newsTerminalTitle.
  ///
  /// In es, this message translates to:
  /// **'El terminal a tu manera'**
  String get newsTerminalTitle;

  /// No description provided for @newsThemesBody.
  ///
  /// In es, this message translates to:
  /// **'Cinco temas en claro y oscuro, capas que se combinan, tamaño del texto, contraste mínimo y reducir movimiento.'**
  String get newsThemesBody;

  /// No description provided for @newsThemesTitle.
  ///
  /// In es, this message translates to:
  /// **'Temas y accesibilidad visual'**
  String get newsThemesTitle;

  /// No description provided for @newsTunnelsBody.
  ///
  /// In es, this message translates to:
  /// **'Local, remoto y SOCKS5, que se abren al conectar; también proxy HTTP y SOCKS5 para llegar al servidor.'**
  String get newsTunnelsBody;

  /// No description provided for @newsTunnelsTitle.
  ///
  /// In es, this message translates to:
  /// **'Túneles guardados y proxy'**
  String get newsTunnelsTitle;

  /// No description provided for @newsWorkspacesBody.
  ///
  /// In es, this message translates to:
  /// **'Guarda tus pestañas y paneles con un nombre y ábrelos otra vez, ya conectados, desde la biblioteca o la paleta.'**
  String get newsWorkspacesBody;

  /// No description provided for @newsWorkspacesTitle.
  ///
  /// In es, this message translates to:
  /// **'Espacios de trabajo'**
  String get newsWorkspacesTitle;

  /// No description provided for @next.
  ///
  /// In es, this message translates to:
  /// **'Siguiente'**
  String get next;

  /// No description provided for @no.
  ///
  /// In es, this message translates to:
  /// **'No'**
  String get no;

  /// No description provided for @noAnswerFor.
  ///
  /// In es, this message translates to:
  /// **'Sin respuesta desde hace {seconds} s.'**
  String noAnswerFor(int seconds);

  /// No description provided for @noGroup.
  ///
  /// In es, this message translates to:
  /// **'Sin grupo'**
  String get noGroup;

  /// No description provided for @noGroupMatches.
  ///
  /// In es, this message translates to:
  /// **'Ningún grupo coincide.'**
  String get noGroupMatches;

  /// No description provided for @noHostsBody.
  ///
  /// In es, this message translates to:
  /// **'Añade uno o tráelos de tu ~/⁠.ssh/⁠config.'**
  String get noHostsBody;

  /// No description provided for @noHostsTitle.
  ///
  /// In es, this message translates to:
  /// **'Aún no tienes hosts'**
  String get noHostsTitle;

  /// No description provided for @noIdentities.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay identidades'**
  String get noIdentities;

  /// No description provided for @noIdentitiesBody.
  ///
  /// In es, this message translates to:
  /// **'Una identidad junta un usuario, sus claves y el agente con un nombre («deploy en producción»). Ponla en un grupo y todos sus hosts entran igual; cámbiala una vez y cambian todos.'**
  String get noIdentitiesBody;

  /// No description provided for @noIdentityInherited.
  ///
  /// In es, this message translates to:
  /// **'Ningún grupo pone una'**
  String get noIdentityInherited;

  /// No description provided for @noIdentityNow.
  ///
  /// In es, this message translates to:
  /// **'Sin identidad'**
  String get noIdentityNow;

  /// No description provided for @noJumpsYet.
  ///
  /// In es, this message translates to:
  /// **'Ninguno todavía.'**
  String get noJumpsYet;

  /// No description provided for @noKeys.
  ///
  /// In es, this message translates to:
  /// **'No hay claves en ~/.ssh'**
  String get noKeys;

  /// No description provided for @noKeysBody.
  ///
  /// In es, this message translates to:
  /// **'Crea una con «Nueva clave…» o trae la que ya tengas con «Importar…».'**
  String get noKeysBody;

  /// No description provided for @noKeysYet.
  ///
  /// In es, this message translates to:
  /// **'Sin claves: se prueban las habituales de ~/.ssh y las del agente.'**
  String get noKeysYet;

  /// No description provided for @noKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'Aún no confías en ninguna clave'**
  String get noKnownHosts;

  /// No description provided for @noKnownHostsBody.
  ///
  /// In es, this message translates to:
  /// **'Las claves de los servidores aparecen aquí cuando conectas y confías en ellas.'**
  String get noKnownHostsBody;

  /// No description provided for @noMatches.
  ///
  /// In es, this message translates to:
  /// **'Nada coincide con «{filter}»'**
  String noMatches(String filter);

  /// No description provided for @noParent.
  ///
  /// In es, this message translates to:
  /// **'Ningún grupo'**
  String get noParent;

  /// No description provided for @noPostQuantumNote.
  ///
  /// In es, this message translates to:
  /// **'El servidor no ofrece un intercambio poscuántico (mlkem768x25519; OpenSSH lo trae desde la 10.0).'**
  String get noPostQuantumNote;

  /// No description provided for @noPublicKey.
  ///
  /// In es, this message translates to:
  /// **'{name} no tiene .pub y está cifrada: sin su frase de paso no se puede leer la parte pública.'**
  String noPublicKey(String name);

  /// No description provided for @noResponse.
  ///
  /// In es, this message translates to:
  /// **'sin respuesta'**
  String get noResponse;

  /// No description provided for @noResults.
  ///
  /// In es, this message translates to:
  /// **'Ningún host coincide.'**
  String get noResults;

  /// No description provided for @noSnippetMatches.
  ///
  /// In es, this message translates to:
  /// **'Ningún snippet coincide'**
  String get noSnippetMatches;

  /// No description provided for @noSnippets.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay snippets'**
  String get noSnippets;

  /// No description provided for @noSnippetsBody.
  ///
  /// In es, this message translates to:
  /// **'Un snippet es un comando guardado que envías a un terminal con un atajo. Lo que escribas entre {braces} se pregunta al ejecutarlo.'**
  String noSnippetsBody(String braces);

  /// No description provided for @noSnippetsYet.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay snippets. Crea uno en Biblioteca › Snippets.'**
  String get noSnippetsYet;

  /// No description provided for @noTunnels.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay túneles'**
  String get noTunnels;

  /// No description provided for @noTunnelsBody.
  ///
  /// In es, this message translates to:
  /// **'Un túnel lleva un puerto de este equipo a un servicio que solo ve el servidor (una base de datos, un panel), o al revés. Crea uno o tráelos de tu ~/.ssh/config.'**
  String get noTunnelsBody;

  /// No description provided for @noWorkspaces.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay espacios de trabajo'**
  String get noWorkspaces;

  /// No description provided for @noWorkspacesBody.
  ///
  /// In es, this message translates to:
  /// **'Abre las pestañas y divide los paneles como los quieras, y guárdalos con «Guardar las pestañas abiertas…» (también en el menú de una pestaña y en la paleta de comandos).'**
  String get noWorkspacesBody;

  /// No description provided for @notNow.
  ///
  /// In es, this message translates to:
  /// **'Ahora no'**
  String get notNow;

  /// No description provided for @notResponding.
  ///
  /// In es, this message translates to:
  /// **'{host} no responde'**
  String notResponding(String host);

  /// No description provided for @notSaved.
  ///
  /// In es, this message translates to:
  /// **'sin guardar'**
  String get notSaved;

  /// No description provided for @notes.
  ///
  /// In es, this message translates to:
  /// **'Notas'**
  String get notes;

  /// No description provided for @nowIdentity.
  ///
  /// In es, this message translates to:
  /// **'Ahora: {identity}'**
  String nowIdentity(String identity);

  /// No description provided for @nowIdentityFromGroup.
  ///
  /// In es, this message translates to:
  /// **'Ahora: {identity}, del grupo {group}'**
  String nowIdentityFromGroup(String identity, String group);

  /// No description provided for @nowNoIdentity.
  ///
  /// In es, this message translates to:
  /// **'ahora: ninguna'**
  String get nowNoIdentity;

  /// No description provided for @offerOnlyTheseKeys.
  ///
  /// In es, this message translates to:
  /// **'Ofrecer solo estas claves'**
  String get offerOnlyTheseKeys;

  /// No description provided for @offerOnlyTheseKeysNote.
  ///
  /// In es, this message translates to:
  /// **'No probar las demás claves del agente (IdentitiesOnly). Útil si el servidor corta tras varios intentos.'**
  String get offerOnlyTheseKeysNote;

  /// No description provided for @ok.
  ///
  /// In es, this message translates to:
  /// **'Aceptar'**
  String get ok;

  /// No description provided for @onConnect.
  ///
  /// In es, this message translates to:
  /// **'Al conectar'**
  String get onConnect;

  /// No description provided for @onExit.
  ///
  /// In es, this message translates to:
  /// **'Al salir del shell'**
  String get onExit;

  /// No description provided for @onExitAlways.
  ///
  /// In es, this message translates to:
  /// **'Cerrar siempre'**
  String get onExitAlways;

  /// No description provided for @onExitClean.
  ///
  /// In es, this message translates to:
  /// **'Cerrar si sale bien'**
  String get onExitClean;

  /// No description provided for @onExitHelp.
  ///
  /// In es, this message translates to:
  /// **'Con exit o logout, el panel (o la pestaña, si es el último) se cierra solo. Si el programa acaba con un error, se queda abierto para que leas qué pasó, salvo con «Cerrar siempre». Una conexión que se corta nunca se cierra sola: sigue reconectando.'**
  String get onExitHelp;

  /// No description provided for @onExitNever.
  ///
  /// In es, this message translates to:
  /// **'Dejarla abierta'**
  String get onExitNever;

  /// No description provided for @onSecurityKey.
  ///
  /// In es, this message translates to:
  /// **'En una llave de seguridad (FIDO2)'**
  String get onSecurityKey;

  /// No description provided for @onSecurityKeyNote.
  ///
  /// In es, this message translates to:
  /// **'Toca la llave cuando parpadee. El archivo no guarda ningún secreto: sin la llave no sirve, y nadie puede sacarla de ella.'**
  String get onSecurityKeyNote;

  /// No description provided for @onSend.
  ///
  /// In es, this message translates to:
  /// **'Al enviar'**
  String get onSend;

  /// No description provided for @onSessionHide.
  ///
  /// In es, this message translates to:
  /// **'Oculta'**
  String get onSessionHide;

  /// No description provided for @onSessionKeep.
  ///
  /// In es, this message translates to:
  /// **'Como esté'**
  String get onSessionKeep;

  /// No description provided for @onSessionRail.
  ///
  /// In es, this message translates to:
  /// **'En raíl'**
  String get onSessionRail;

  /// No description provided for @onThisComputer.
  ///
  /// In es, this message translates to:
  /// **'En este equipo'**
  String get onThisComputer;

  /// No description provided for @onlyTheServer.
  ///
  /// In es, this message translates to:
  /// **'Solo el servidor'**
  String get onlyTheServer;

  /// No description provided for @onlyThisComputer.
  ///
  /// In es, this message translates to:
  /// **'Solo este equipo'**
  String get onlyThisComputer;

  /// No description provided for @open.
  ///
  /// In es, this message translates to:
  /// **'Abrir'**
  String get open;

  /// No description provided for @openAction.
  ///
  /// In es, this message translates to:
  /// **'Abrir'**
  String get openAction;

  /// No description provided for @openCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 abierto} other{{count} abiertos}}'**
  String openCount(int count);

  /// No description provided for @openHosts.
  ///
  /// In es, this message translates to:
  /// **'Abrir Hosts'**
  String get openHosts;

  /// No description provided for @openLocal.
  ///
  /// In es, this message translates to:
  /// **'Abrir un terminal local'**
  String get openLocal;

  /// No description provided for @openOnConnect.
  ///
  /// In es, this message translates to:
  /// **'Abrir al conectar a {host}'**
  String openOnConnect(String host);

  /// No description provided for @openOnConnectNote.
  ///
  /// In es, this message translates to:
  /// **'Desde un terminal o un SFTP. Si el puerto está ocupado, la conexión sigue y el túnel avisa.'**
  String get openOnConnectNote;

  /// No description provided for @openOtherHere.
  ///
  /// In es, this message translates to:
  /// **'Abrir otra cosa aquí…'**
  String get openOtherHere;

  /// No description provided for @openRemote.
  ///
  /// In es, this message translates to:
  /// **'Abrir'**
  String get openRemote;

  /// No description provided for @openRemoteFailed.
  ///
  /// In es, this message translates to:
  /// **'{name}: no se ha podido abrir. {reason}'**
  String openRemoteFailed(String name, String reason);

  /// No description provided for @openRemoteFollowing.
  ///
  /// In es, this message translates to:
  /// **'{name} abierto aquí: se sube al servidor cada vez que lo guardes.'**
  String openRemoteFollowing(String name);

  /// No description provided for @openRemoteWith.
  ///
  /// In es, this message translates to:
  /// **'Abrir con…'**
  String get openRemoteWith;

  /// No description provided for @openSection.
  ///
  /// In es, this message translates to:
  /// **'Abiertas'**
  String get openSection;

  /// No description provided for @openSftp.
  ///
  /// In es, this message translates to:
  /// **'Abrir SFTP'**
  String get openSftp;

  /// No description provided for @openSshStillWarns.
  ///
  /// In es, this message translates to:
  /// **'Vaelik no modifica ~/.ssh/known_hosts: ssh seguirá avisando hasta que quites la clave vieja de allí ({command}).'**
  String openSshStillWarns(String command);

  /// No description provided for @openTabsCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 pestaña abierta} other{{count} pestañas abiertas}}'**
  String openTabsCount(int count);

  /// No description provided for @openTunnels.
  ///
  /// In es, this message translates to:
  /// **'Túneles abiertos'**
  String get openTunnels;

  /// No description provided for @openRunsAction.
  ///
  /// In es, this message translates to:
  /// **'Ejecutarlo'**
  String get openRunsAction;

  /// No description provided for @openRunsBody.
  ///
  /// In es, this message translates to:
  /// **'Este ordenador ejecuta los archivos .{type} al abrirlos, y lo que hace este lo decidió quien lo puso en el servidor. Ábrelo solo si te fías; para leerlo, usa «Abrir con…».'**
  String openRunsBody(String type);

  /// No description provided for @openRunsTitle.
  ///
  /// In es, this message translates to:
  /// **'«{name}» no se abre: se ejecuta'**
  String openRunsTitle(String name);

  /// No description provided for @openWithHelp.
  ///
  /// In es, this message translates to:
  /// **'Un comando, como code, gedit o kate; se le pasa el archivo al final. Si la ruta lleva espacios, ponla entre comillas.'**
  String get openWithHelp;

  /// No description provided for @openWithHelpMac.
  ///
  /// In es, this message translates to:
  /// **'El nombre de una app (TextEdit, Visual Studio Code) o un comando (/usr/local/bin/subl). Si la ruta de un comando lleva espacios, ponla entre comillas.'**
  String get openWithHelpMac;

  /// No description provided for @openWithProgram.
  ///
  /// In es, this message translates to:
  /// **'Programa'**
  String get openWithProgram;

  /// No description provided for @openWithTitle.
  ///
  /// In es, this message translates to:
  /// **'Abrir «{name}» con'**
  String openWithTitle(String name);

  /// No description provided for @optionAltBoth.
  ///
  /// In es, this message translates to:
  /// **'Las dos'**
  String get optionAltBoth;

  /// No description provided for @optionAltLeft.
  ///
  /// In es, this message translates to:
  /// **'La izquierda'**
  String get optionAltLeft;

  /// No description provided for @optionAltOff.
  ///
  /// In es, this message translates to:
  /// **'Ninguna'**
  String get optionAltOff;

  /// No description provided for @optionAltRight.
  ///
  /// In es, this message translates to:
  /// **'La derecha'**
  String get optionAltRight;

  /// No description provided for @optionAsAlt.
  ///
  /// In es, this message translates to:
  /// **'Opción como Alt'**
  String get optionAsAlt;

  /// No description provided for @optionAsAltHelp.
  ///
  /// In es, this message translates to:
  /// **'La Opción que sea Alt envía Esc + tecla, como esperan emacs y readline; la otra sigue escribiendo símbolos como @ o €.'**
  String get optionAsAltHelp;

  /// No description provided for @orAnAddress.
  ///
  /// In es, this message translates to:
  /// **'o una dirección: usuario@host:puerto'**
  String get orAnAddress;

  /// No description provided for @orTypeAPath.
  ///
  /// In es, this message translates to:
  /// **'o escribe una ruta: admite ~, %h, %r y %u'**
  String get orTypeAPath;

  /// No description provided for @ownUserWins.
  ///
  /// In es, this message translates to:
  /// **'Pone su propio usuario ({user}), que seguirá mandando.'**
  String ownUserWins(String user);

  /// No description provided for @paletteActions.
  ///
  /// In es, this message translates to:
  /// **'Acciones'**
  String get paletteActions;

  /// No description provided for @paletteBroadcast.
  ///
  /// In es, this message translates to:
  /// **'Difusión en esta pestaña (encender o apagar)'**
  String get paletteBroadcast;

  /// No description provided for @paletteChoose.
  ///
  /// In es, this message translates to:
  /// **'elegir'**
  String get paletteChoose;

  /// No description provided for @paletteClose.
  ///
  /// In es, this message translates to:
  /// **'cerrar'**
  String get paletteClose;

  /// No description provided for @paletteCloseOtherTabs.
  ///
  /// In es, this message translates to:
  /// **'Cerrar las demás pestañas'**
  String get paletteCloseOtherTabs;

  /// No description provided for @paletteDo.
  ///
  /// In es, this message translates to:
  /// **'hacer'**
  String get paletteDo;

  /// No description provided for @paletteDuplicateTab.
  ///
  /// In es, this message translates to:
  /// **'Duplicar la pestaña'**
  String get paletteDuplicateTab;

  /// No description provided for @paletteForget.
  ///
  /// In es, this message translates to:
  /// **'quitar del historial'**
  String get paletteForget;

  /// No description provided for @paletteHere.
  ///
  /// In es, this message translates to:
  /// **'aquí'**
  String get paletteHere;

  /// No description provided for @paletteHint.
  ///
  /// In es, this message translates to:
  /// **'Busca un host, una pestaña, una acción o un comando que ya usaste…'**
  String get paletteHint;

  /// No description provided for @paletteHistory.
  ///
  /// In es, this message translates to:
  /// **'Historial'**
  String get paletteHistory;

  /// No description provided for @paletteHosts.
  ///
  /// In es, this message translates to:
  /// **'Hosts'**
  String get paletteHosts;

  /// No description provided for @paletteLockVault.
  ///
  /// In es, this message translates to:
  /// **'Bloquear vault'**
  String get paletteLockVault;

  /// No description provided for @paletteNothing.
  ///
  /// In es, this message translates to:
  /// **'Nada coincide.'**
  String get paletteNothing;

  /// No description provided for @paletteOnlyActions.
  ///
  /// In es, this message translates to:
  /// **'solo acciones'**
  String get paletteOnlyActions;

  /// No description provided for @paletteOpen.
  ///
  /// In es, this message translates to:
  /// **'abrir'**
  String get paletteOpen;

  /// No description provided for @paletteRecent.
  ///
  /// In es, this message translates to:
  /// **'Recientes'**
  String get paletteRecent;

  /// No description provided for @paletteRenameTab.
  ///
  /// In es, this message translates to:
  /// **'Renombrar la pestaña…'**
  String get paletteRenameTab;

  /// No description provided for @paletteRun.
  ///
  /// In es, this message translates to:
  /// **'ejecutar'**
  String get paletteRun;

  /// No description provided for @paletteTabs.
  ///
  /// In es, this message translates to:
  /// **'Pestañas abiertas'**
  String get paletteTabs;

  /// No description provided for @paletteTypeOnly.
  ///
  /// In es, this message translates to:
  /// **'solo escribir'**
  String get paletteTypeOnly;

  /// No description provided for @paneOpenTabs.
  ///
  /// In es, this message translates to:
  /// **'Pestañas abiertas'**
  String get paneOpenTabs;

  /// No description provided for @paneOpenTabsNote.
  ///
  /// In es, this message translates to:
  /// **'pasan a este panel'**
  String get paneOpenTabsNote;

  /// No description provided for @paneOptions.
  ///
  /// In es, this message translates to:
  /// **'Opciones del panel'**
  String get paneOptions;

  /// No description provided for @paneSearch.
  ///
  /// In es, this message translates to:
  /// **'Busca una pestaña o un host'**
  String get paneSearch;

  /// No description provided for @paneWhat.
  ///
  /// In es, this message translates to:
  /// **'¿Qué abres en este panel?'**
  String get paneWhat;

  /// No description provided for @parityEven.
  ///
  /// In es, this message translates to:
  /// **'Par'**
  String get parityEven;

  /// No description provided for @parityNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguna'**
  String get parityNone;

  /// No description provided for @parityOdd.
  ///
  /// In es, this message translates to:
  /// **'Impar'**
  String get parityOdd;

  /// No description provided for @partNote.
  ///
  /// In es, this message translates to:
  /// **'Se copia con un nombre temporal (.part) y se renombra al terminar: si se corta, el fichero bueno no queda a medias y la copia se puede reanudar.'**
  String get partNote;

  /// No description provided for @passphraseField.
  ///
  /// In es, this message translates to:
  /// **'Frase'**
  String get passphraseField;

  /// No description provided for @passphraseOptional.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso (opcional)'**
  String get passphraseOptional;

  /// No description provided for @passphraseTitle.
  ///
  /// In es, this message translates to:
  /// **'Frase de la clave'**
  String get passphraseTitle;

  /// No description provided for @passphrasesDiffer.
  ///
  /// In es, this message translates to:
  /// **'Las dos frases de paso no coinciden.'**
  String get passphrasesDiffer;

  /// No description provided for @passwordTitle.
  ///
  /// In es, this message translates to:
  /// **'Contraseña'**
  String get passwordTitle;

  /// No description provided for @passwordsNever.
  ///
  /// In es, this message translates to:
  /// **'Las contraseñas no se traen nunca: Vaelik las pide al conectar.'**
  String get passwordsNever;

  /// No description provided for @paste.
  ///
  /// In es, this message translates to:
  /// **'Pegar'**
  String get paste;

  /// No description provided for @pasteHasHidden.
  ///
  /// In es, this message translates to:
  /// **'Lleva caracteres que no se ven, en ámbar: un terminal los obedece aunque no los enseñe.'**
  String get pasteHasHidden;

  /// No description provided for @pasteHiddenTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Pegar con caracteres que no se ven?'**
  String get pasteHiddenTitle;

  /// No description provided for @pasteInPanes.
  ///
  /// In es, this message translates to:
  /// **'Pegar en {total} paneles'**
  String pasteInPanes(int total);

  /// No description provided for @pasteMultiBody.
  ///
  /// In es, this message translates to:
  /// **'El texto contiene saltos de línea u otras secuencias que pueden ejecutar comandos al pegarlo.'**
  String get pasteMultiBody;

  /// No description provided for @pasteMultiTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Pegar varias líneas?'**
  String get pasteMultiTitle;

  /// No description provided for @pasteOnlyHere.
  ///
  /// In es, this message translates to:
  /// **'Pegar solo en {name}'**
  String pasteOnlyHere(String name);

  /// No description provided for @pasteSendTo.
  ///
  /// In es, this message translates to:
  /// **'Enviar a: {name}'**
  String pasteSendTo(String name);

  /// No description provided for @pause.
  ///
  /// In es, this message translates to:
  /// **'Pausar'**
  String get pause;

  /// No description provided for @pauseAll.
  ///
  /// In es, this message translates to:
  /// **'Pausar todo'**
  String get pauseAll;

  /// No description provided for @percent.
  ///
  /// In es, this message translates to:
  /// **'{number} %'**
  String percent(int number);

  /// No description provided for @permApplied.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Permisos cambiados en 1 elemento} other{Permisos cambiados en {count} elementos}}'**
  String permApplied(int count);

  /// No description provided for @permProgress.
  ///
  /// In es, this message translates to:
  /// **'Cambiando permisos… {done} de {found} encontrados'**
  String permProgress(int done, int found);

  /// No description provided for @permStopped.
  ///
  /// In es, this message translates to:
  /// **'Cancelado: puede que algunos permisos ya hayan cambiado.'**
  String get permStopped;

  /// No description provided for @permBefore.
  ///
  /// In es, this message translates to:
  /// **'Antes: {mode}'**
  String permBefore(String mode);

  /// No description provided for @permEnter.
  ///
  /// In es, this message translates to:
  /// **'Entrar'**
  String get permEnter;

  /// No description provided for @permExecute.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar'**
  String get permExecute;

  /// No description provided for @permGroup.
  ///
  /// In es, this message translates to:
  /// **'Grupo'**
  String get permGroup;

  /// No description provided for @permOctal.
  ///
  /// In es, this message translates to:
  /// **'En octal'**
  String get permOctal;

  /// No description provided for @permUnavailable.
  ///
  /// In es, this message translates to:
  /// **'No se han podido leer los permisos actuales.'**
  String get permUnavailable;

  /// No description provided for @permLinkTarget.
  ///
  /// In es, this message translates to:
  /// **'Los cambios se aplican al destino del enlace.'**
  String get permLinkTarget;

  /// No description provided for @permSpecialNote.
  ///
  /// In es, this message translates to:
  /// **'Tres dígitos conservan los bits especiales; cuatro los fijan en este elemento. Al aplicar recursivamente se conservan los bits especiales de cada hijo.'**
  String get permSpecialNote;

  /// No description provided for @permOthers.
  ///
  /// In es, this message translates to:
  /// **'Otros'**
  String get permOthers;

  /// No description provided for @permOwner.
  ///
  /// In es, this message translates to:
  /// **'Propietario'**
  String get permOwner;

  /// No description provided for @permOwnerNote.
  ///
  /// In es, this message translates to:
  /// **'El propietario y el grupo no se cambian desde aquí.'**
  String get permOwnerNote;

  /// No description provided for @permRead.
  ///
  /// In es, this message translates to:
  /// **'Leer'**
  String get permRead;

  /// No description provided for @permRecursive.
  ///
  /// In es, this message translates to:
  /// **'Aplicar también a lo que hay dentro'**
  String get permRecursive;

  /// No description provided for @permRecursiveNote.
  ///
  /// In es, this message translates to:
  /// **'A los ficheros solo se les deja «Ejecutar» si ya lo tenían.'**
  String get permRecursiveNote;

  /// No description provided for @permWrite.
  ///
  /// In es, this message translates to:
  /// **'Escribir'**
  String get permWrite;

  /// No description provided for @permissionsEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Permisos…'**
  String get permissionsEllipsis;

  /// No description provided for @permissionsOf.
  ///
  /// In es, this message translates to:
  /// **'Permisos de {name}'**
  String permissionsOf(String name);

  /// No description provided for @persistentNote.
  ///
  /// In es, this message translates to:
  /// **'tmux ocupa todo el terminal. Lo que escribes ahí no se guarda en el historial de comandos, y no hay sugerencias ni resaltado. Si guardas el registro, se puede reproducir, pero no buscar en él ni exportarlo como texto.'**
  String get persistentNote;

  /// No description provided for @persistentOff.
  ///
  /// In es, this message translates to:
  /// **'No'**
  String get persistentOff;

  /// No description provided for @persistentOn.
  ///
  /// In es, this message translates to:
  /// **'Sí, recuperar con tmux al volver a abrir Vaelik'**
  String get persistentOn;

  /// No description provided for @persistentSession.
  ///
  /// In es, this message translates to:
  /// **'Sesión persistente'**
  String get persistentSession;

  /// No description provided for @pickIdentity.
  ///
  /// In es, this message translates to:
  /// **'Elige una identidad o «Ninguna».'**
  String get pickIdentity;

  /// No description provided for @pinField.
  ///
  /// In es, this message translates to:
  /// **'PIN'**
  String get pinField;

  /// No description provided for @pinSidebar.
  ///
  /// In es, this message translates to:
  /// **'Dejar la barra abierta'**
  String get pinSidebar;

  /// No description provided for @pixels.
  ///
  /// In es, this message translates to:
  /// **'{size} px'**
  String pixels(int size);

  /// No description provided for @policyAcceptNew.
  ///
  /// In es, this message translates to:
  /// **'Aceptar nuevas'**
  String get policyAcceptNew;

  /// No description provided for @policyAsk.
  ///
  /// In es, this message translates to:
  /// **'Preguntar'**
  String get policyAsk;

  /// No description provided for @policyStrict.
  ///
  /// In es, this message translates to:
  /// **'Estricta'**
  String get policyStrict;

  /// No description provided for @port.
  ///
  /// In es, this message translates to:
  /// **'Puerto'**
  String get port;

  /// No description provided for @portBusyNow.
  ///
  /// In es, this message translates to:
  /// **'El puerto {port} está ocupado ahora.'**
  String portBusyNow(int port);

  /// No description provided for @portHere.
  ///
  /// In es, this message translates to:
  /// **'Puerto aquí'**
  String get portHere;

  /// No description provided for @portOnHost.
  ///
  /// In es, this message translates to:
  /// **'Puerto en {host}'**
  String portOnHost(String host);

  /// No description provided for @portNeedsAdminNow.
  ///
  /// In es, this message translates to:
  /// **'El puerto {port} necesita permisos de administrador.'**
  String portNeedsAdminNow(int port);

  /// No description provided for @portNotAllowedNow.
  ///
  /// In es, this message translates to:
  /// **'El sistema no deja usar el puerto {port}: está reservado o lo tiene otro programa.'**
  String portNotAllowedNow(int port);

  /// No description provided for @portRange.
  ///
  /// In es, this message translates to:
  /// **'El puerto va de 1 a 65535.'**
  String get portRange;

  /// No description provided for @postQuantum.
  ///
  /// In es, this message translates to:
  /// **'poscuántico'**
  String get postQuantum;

  /// No description provided for @postQuantumKex.
  ///
  /// In es, this message translates to:
  /// **'{kex} (poscuántico)'**
  String postQuantumKex(String kex);

  /// No description provided for @postQuantumTip.
  ///
  /// In es, this message translates to:
  /// **'Poscuántico: el intercambio de claves está pensado para que quien grabe hoy la conexión no pueda descifrarla más adelante con un ordenador cuántico.'**
  String get postQuantumTip;

  /// No description provided for @pressEnterAtTheEnd.
  ///
  /// In es, this message translates to:
  /// **'Pulsar Intro al final'**
  String get pressEnterAtTheEnd;

  /// No description provided for @pressEnterAtTheEndNote.
  ///
  /// In es, this message translates to:
  /// **'Apágalo para dejar el comando escrito y revisarlo antes de ejecutarlo.'**
  String get pressEnterAtTheEndNote;

  /// No description provided for @preview.
  ///
  /// In es, this message translates to:
  /// **'Vista previa'**
  String get preview;

  /// No description provided for @previewCannotImport.
  ///
  /// In es, this message translates to:
  /// **'{protocol}: aún no se puede usar'**
  String previewCannotImport(String protocol);

  /// No description provided for @previewChanges.
  ///
  /// In es, this message translates to:
  /// **'Qué cambia al traerlo'**
  String get previewChanges;

  /// No description provided for @previewChangeOff.
  ///
  /// In es, this message translates to:
  /// **'No afecta a lo marcado: {warning}'**
  String previewChangeOff(String warning);

  /// No description provided for @previewCompletes.
  ///
  /// In es, this message translates to:
  /// **'se puede completar'**
  String get previewCompletes;

  /// No description provided for @previewHostsOf.
  ///
  /// In es, this message translates to:
  /// **'{selected} de {total} hosts'**
  String previewHostsOf(int selected, int total);

  /// No description provided for @previewIdentities.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 identidad} other{{count} identidades}}'**
  String previewIdentities(int count);

  /// No description provided for @previewIncomplete.
  ///
  /// In es, this message translates to:
  /// **'incompleto'**
  String get previewIncomplete;

  /// No description provided for @previewIntoExisting.
  ///
  /// In es, this message translates to:
  /// **'En «{name}», el grupo de la importación anterior'**
  String previewIntoExisting(String name);

  /// No description provided for @previewIntoGroup.
  ///
  /// In es, this message translates to:
  /// **'Dentro del grupo'**
  String get previewIntoGroup;

  /// No description provided for @previewNoAddress.
  ///
  /// In es, this message translates to:
  /// **'Sin dirección: no se puede importar'**
  String get previewNoAddress;

  /// No description provided for @previewTrustTitle.
  ///
  /// In es, this message translates to:
  /// **'Claves de host: revisar antes de confiar'**
  String get previewTrustTitle;

  /// No description provided for @previewTrustHelp.
  ///
  /// In es, this message translates to:
  /// **'Selecciona solo las claves que hayas verificado. Esta confianza se aplica a todo el vault, incluso a hosts que no importes. Una autoridad o un patrón con comodines puede dar confianza a muchos servidores.'**
  String get previewTrustHelp;

  /// No description provided for @previewKeyFound.
  ///
  /// In es, this message translates to:
  /// **'→ {path} · la misma clave pública'**
  String previewKeyFound(String path);

  /// No description provided for @previewKeyMissing.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{No está en ~/.ssh.} =1{No está en ~/.ssh. Sin ella, quien la usa se queda sin clave.} other{No está en ~/.ssh. Sin ella, los {count} que la usan se quedan sin clave.}}'**
  String previewKeyMissing(int count);

  /// No description provided for @previewKeyReaches.
  ///
  /// In es, this message translates to:
  /// **'Si algo de lo que ya trajiste la usaba y se quedó sin ella, también la usará, salvo que le hayas puesto otra clave o una identidad, a él o a su grupo.'**
  String get previewKeyReaches;

  /// No description provided for @previewKeys.
  ///
  /// In es, this message translates to:
  /// **'Claves'**
  String get previewKeys;

  /// No description provided for @previewKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host conocido} other{{count} hosts conocidos}}'**
  String previewKnownHosts(int count);

  /// No description provided for @previewLive.
  ///
  /// In es, this message translates to:
  /// **'Los cambios se ven al momento en toda la ventana.'**
  String get previewLive;

  /// No description provided for @previewNoPasswords.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{No se trae la contraseña o frase de paso guardada: Vaelik la pide al conectar.} other{No se traen las {count} contraseñas y frases de paso guardadas: Vaelik las pide al conectar.}}'**
  String previewNoPasswords(int count);

  /// No description provided for @previewSaveKey.
  ///
  /// In es, this message translates to:
  /// **'Guardarla en {path}'**
  String previewSaveKey(String path);

  /// No description provided for @previewShowAll.
  ///
  /// In es, this message translates to:
  /// **'Ver los {count}'**
  String previewShowAll(int count);

  /// No description provided for @previewKeyUnencrypted.
  ///
  /// In es, this message translates to:
  /// **'No tiene frase de paso: el archivo quedará sin cifrar.'**
  String get previewKeyUnencrypted;

  /// No description provided for @previewSnippets.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 snippet} other{{count} snippets}}'**
  String previewSnippets(int count);

  /// No description provided for @previewSubtitle.
  ///
  /// In es, this message translates to:
  /// **'{hosts, plural, =1{1 host} other{{hosts} hosts}}{groups, plural, =0{} =1{ en 1 grupo} other{ en {groups} grupos}}'**
  String previewSubtitle(int hosts, int groups);

  /// No description provided for @previewTitle.
  ///
  /// In es, this message translates to:
  /// **'Importar de {program}'**
  String previewTitle(String program);

  /// No description provided for @previewTunnels.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 túnel} other{{count} túneles}}'**
  String previewTunnels(int count);

  /// No description provided for @previewWarnings.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 aviso} other{{count} avisos}}'**
  String previewWarnings(int count);

  /// No description provided for @privateKey.
  ///
  /// In es, this message translates to:
  /// **'Clave privada'**
  String get privateKey;

  /// No description provided for @promptOldRsa.
  ///
  /// In es, this message translates to:
  /// **'La clave RSA no ha servido para entrar. Si el servidor es antiguo, puede que pida firmas SHA-1: se permiten en «Avanzado» del host, en «{setting}».'**
  String promptOldRsa(String setting);

  /// No description provided for @protection.
  ///
  /// In es, this message translates to:
  /// **'Protección'**
  String get protection;

  /// No description provided for @protocol.
  ///
  /// In es, this message translates to:
  /// **'Protocolo'**
  String get protocol;

  /// No description provided for @protocolSerial.
  ///
  /// In es, this message translates to:
  /// **'Puerto serie'**
  String get protocolSerial;

  /// No description provided for @proxy.
  ///
  /// In es, this message translates to:
  /// **'Proxy'**
  String get proxy;

  /// No description provided for @proxyHttpNote.
  ///
  /// In es, this message translates to:
  /// **'Con un proxy HTTP, la petición CONNECT va sin cifrar: el proxy ve a qué host y puerto te conectas, pero no lo que pasa por SSH.'**
  String get proxyHttpNote;

  /// No description provided for @proxyLoginBody.
  ///
  /// In es, this message translates to:
  /// **'{proxy} pide usuario y contraseña para dejarte pasar. No se guardan.'**
  String proxyLoginBody(String proxy);

  /// No description provided for @proxyLoginTitle.
  ///
  /// In es, this message translates to:
  /// **'El proxy pide entrar'**
  String get proxyLoginTitle;

  /// No description provided for @proxyNone.
  ///
  /// In es, this message translates to:
  /// **'Sin proxy'**
  String get proxyNone;

  /// No description provided for @proxyNotWithCommand.
  ///
  /// In es, this message translates to:
  /// **'Con ProxyCommand no se usa el proxy.'**
  String get proxyNotWithCommand;

  /// No description provided for @proxyRouteTitle.
  ///
  /// In es, this message translates to:
  /// **'La ruta queda así'**
  String get proxyRouteTitle;

  /// No description provided for @proxyServer.
  ///
  /// In es, this message translates to:
  /// **'Servidor proxy'**
  String get proxyServer;

  /// No description provided for @proxyUser.
  ///
  /// In es, this message translates to:
  /// **'Usuario del proxy'**
  String get proxyUser;

  /// No description provided for @proxyUserHelp.
  ///
  /// In es, this message translates to:
  /// **'Opcional. La contraseña se pide al conectar y no se guarda.'**
  String get proxyUserHelp;

  /// No description provided for @publicKeyCopied.
  ///
  /// In es, this message translates to:
  /// **'Clave pública de {name} copiada.'**
  String publicKeyCopied(String name);

  /// No description provided for @queueAllDone.
  ///
  /// In es, this message translates to:
  /// **'Todo terminado'**
  String get queueAllDone;

  /// No description provided for @queueFailed.
  ///
  /// In es, this message translates to:
  /// **'{count} con error'**
  String queueFailed(int count);

  /// No description provided for @queuePaused.
  ///
  /// In es, this message translates to:
  /// **'{count} en pausa'**
  String queuePaused(int count);

  /// No description provided for @queueQueued.
  ///
  /// In es, this message translates to:
  /// **'{count} en cola'**
  String queueQueued(int count);

  /// No description provided for @queueRunning.
  ///
  /// In es, this message translates to:
  /// **'{count} en curso'**
  String queueRunning(int count);

  /// No description provided for @queueUncopied.
  ///
  /// In es, this message translates to:
  /// **'{count} sin copiar'**
  String queueUncopied(int count);

  /// No description provided for @quickConnectHint.
  ///
  /// In es, this message translates to:
  /// **'usuario@servidor:puerto o el nombre de un host'**
  String get quickConnectHint;

  /// No description provided for @quickConnectInvalid.
  ///
  /// In es, this message translates to:
  /// **'Escribe una dirección como usuario@servidor:puerto.'**
  String get quickConnectInvalid;

  /// No description provided for @quit.
  ///
  /// In es, this message translates to:
  /// **'Salir'**
  String get quit;

  /// No description provided for @quitBody.
  ///
  /// In es, this message translates to:
  /// **'Se corta: {what}.'**
  String quitBody(String what);

  /// No description provided for @quitLosesEdits.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 archivo remoto tiene cambios sin subir, que se pierden. Desbloquea el vault para subirlos o guardarlos.} other{{count} archivos remotos tienen cambios sin subir, que se pierden. Desbloquea el vault para subirlos o guardarlos.}}'**
  String quitLosesEdits(int count);

  /// No description provided for @quitSessions.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 sesión abierta} other{{count} sesiones abiertas}}'**
  String quitSessions(int count);

  /// No description provided for @quitTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Salir de Vaelik?'**
  String get quitTitle;

  /// No description provided for @quitTransfers.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 transferencia en curso} other{{count} transferencias en curso}}'**
  String quitTransfers(int count);

  /// No description provided for @quitTunnels.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 túnel abierto} other{{count} túneles abiertos}}'**
  String quitTunnels(int count);

  /// No description provided for @readFailedTitle.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido leer'**
  String get readFailedTitle;

  /// No description provided for @readFormat.
  ///
  /// In es, this message translates to:
  /// **'Es de {program}, pero no está como se esperaba (más en «Detalles»).'**
  String readFormat(String program);

  /// No description provided for @readNotRecognized.
  ///
  /// In es, this message translates to:
  /// **'No se reconoce de qué programa es. Elige el que exporta PuTTY (.reg), MobaXterm (.mxtsessions), SecureCRT (.xml) o el config.yaml de Tabby.'**
  String get readNotRecognized;

  /// No description provided for @readOsRelease.
  ///
  /// In es, this message translates to:
  /// **'Leer /etc/os-release'**
  String get readOsRelease;

  /// No description provided for @readOsReleaseEverywhere.
  ///
  /// In es, this message translates to:
  /// **'Leer /etc/os-release en todos los hosts'**
  String get readOsReleaseEverywhere;

  /// No description provided for @readOsReleaseEverywhereHelp.
  ///
  /// In es, this message translates to:
  /// **'Para saber el sistema de los servidores que no lo dicen al conectar. Ejecuta un comando en cada uno; un host o un grupo puede apagarlo. Solo en este equipo.'**
  String get readOsReleaseEverywhereHelp;

  /// No description provided for @readOsReleaseNote.
  ///
  /// In es, this message translates to:
  /// **'Para afinar el sistema; ejecuta un comando en el servidor. Apagado, no se ejecuta nada.'**
  String get readOsReleaseNote;

  /// No description provided for @readOsReleaseOff.
  ///
  /// In es, this message translates to:
  /// **'No'**
  String get readOsReleaseOff;

  /// No description provided for @readOsReleaseOn.
  ///
  /// In es, this message translates to:
  /// **'Sí, al conectar'**
  String get readOsReleaseOn;

  /// No description provided for @readTermius.
  ///
  /// In es, this message translates to:
  /// **'Leer Termius'**
  String get readTermius;

  /// No description provided for @readTermiusKeychain.
  ///
  /// In es, this message translates to:
  /// **'El sistema no dejó usar la clave de Termius del llavero. Vuelve a intentarlo y elige «Permitir».'**
  String get readTermiusKeychain;

  /// No description provided for @readTermiusKeychainOther.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido leer la clave de Termius del llavero del sistema. Comprueba que está abierto y vuelve a intentarlo.'**
  String get readTermiusKeychainOther;

  /// No description provided for @readTermiusKeychainWindows.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido leer la clave de Termius del Administrador de credenciales de Windows. Vuelve a intentarlo.'**
  String get readTermiusKeychainWindows;

  /// No description provided for @readTermiusNoKey.
  ///
  /// In es, this message translates to:
  /// **'La clave de Termius no está en el llavero. Abre Termius una vez en este equipo y vuelve a intentarlo.'**
  String get readTermiusNoKey;

  /// No description provided for @readTermiusNoSecretTool.
  ///
  /// In es, this message translates to:
  /// **'Falta el programa secret-tool, con el que se lee la clave de Termius del llavero. Instala libsecret-tools (Debian, Ubuntu) o libsecret (Fedora, Arch) y vuelve a intentarlo.'**
  String get readTermiusNoSecretTool;

  /// No description provided for @readTermiusNotFound.
  ///
  /// In es, this message translates to:
  /// **'No hay datos de Termius en este equipo.'**
  String get readTermiusNotFound;

  /// No description provided for @readTermiusTooBig.
  ///
  /// In es, this message translates to:
  /// **'Los datos de Termius superan lo que Vaelik puede leer de una vez. No se ha importado nada.'**
  String get readTermiusTooBig;

  /// No description provided for @readTermiusWrongKey.
  ///
  /// In es, this message translates to:
  /// **'La clave del llavero no abre los datos de Termius; puede que Termius haya cambiado su formato. No se ha importado nada.'**
  String get readTermiusWrongKey;

  /// No description provided for @readUnreadable.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido leer el archivo (más en «Detalles»).'**
  String get readUnreadable;

  /// No description provided for @readingFile.
  ///
  /// In es, this message translates to:
  /// **'Leyendo el archivo…'**
  String get readingFile;

  /// No description provided for @readingProgram.
  ///
  /// In es, this message translates to:
  /// **'Leyendo los datos de {program}…'**
  String readingProgram(String program);

  /// No description provided for @readyBody.
  ///
  /// In es, this message translates to:
  /// **'Estos atajos te llevan a casi todo:'**
  String get readyBody;

  /// No description provided for @readyTitle.
  ///
  /// In es, this message translates to:
  /// **'Todo listo'**
  String get readyTitle;

  /// No description provided for @receives.
  ///
  /// In es, this message translates to:
  /// **'Recibe'**
  String get receives;

  /// No description provided for @recentConnections.
  ///
  /// In es, this message translates to:
  /// **'Conexiones recientes'**
  String get recentConnections;

  /// No description provided for @recentConnectionsHelp.
  ///
  /// In es, this message translates to:
  /// **'Las conexiones que abres se guardan en este equipo (nunca en el vault) para volver a ellas desde la paleta. Los terminales locales no.'**
  String get recentConnectionsHelp;

  /// No description provided for @recentEmptyBody.
  ///
  /// In es, this message translates to:
  /// **'Lo que abras saldrá aquí, con cuándo y cuánto duró, para volver con un clic.'**
  String get recentEmptyBody;

  /// No description provided for @recentEmptyTitle.
  ///
  /// In es, this message translates to:
  /// **'Aún no te has conectado'**
  String get recentEmptyTitle;

  /// No description provided for @reconnect.
  ///
  /// In es, this message translates to:
  /// **'Reconectar'**
  String get reconnect;

  /// No description provided for @reconnectingEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Reconectando…'**
  String get reconnectingEllipsis;

  /// No description provided for @reconnectingStage.
  ///
  /// In es, this message translates to:
  /// **'Reconectando: {stage}'**
  String reconnectingStage(String stage);

  /// No description provided for @reduceMotion.
  ///
  /// In es, this message translates to:
  /// **'Reducir movimiento'**
  String get reduceMotion;

  /// No description provided for @reimportNote.
  ///
  /// In es, this message translates to:
  /// **'Si vuelves a importar, tus cambios se respetan: solo entra lo nuevo y se completa lo que llegó incompleto.'**
  String get reimportNote;

  /// No description provided for @reload.
  ///
  /// In es, this message translates to:
  /// **'Recargar'**
  String get reload;

  /// No description provided for @remoteChangedBody.
  ///
  /// In es, this message translates to:
  /// **'Alguien lo cambió desde que lo abriste aquí. Si subes tu versión, lo que cambiaron se pierde; si cancelas, tu copia sigue aquí y se vuelve a preguntar al guardar.'**
  String get remoteChangedBody;

  /// No description provided for @remoteChangedTitle.
  ///
  /// In es, this message translates to:
  /// **'«{name}» cambió en el servidor'**
  String remoteChangedTitle(String name);

  /// No description provided for @remoteChangedUpload.
  ///
  /// In es, this message translates to:
  /// **'Subir el mío encima'**
  String get remoteChangedUpload;

  /// No description provided for @remoteEditConflict.
  ///
  /// In es, this message translates to:
  /// **'{name}: cambió en el servidor y el tuyo no se ha subido'**
  String remoteEditConflict(String name);

  /// No description provided for @remoteEditFailed.
  ///
  /// In es, this message translates to:
  /// **'{name}: no se pudo subir. {reason}'**
  String remoteEditFailed(String name, String reason);

  /// No description provided for @remoteEditNotUploaded.
  ///
  /// In es, this message translates to:
  /// **'{name}: sin subir'**
  String remoteEditNotUploaded(String name);

  /// No description provided for @remoteEditStop.
  ///
  /// In es, this message translates to:
  /// **'Dejar de subirlo'**
  String get remoteEditStop;

  /// No description provided for @remoteEditUploaded.
  ///
  /// In es, this message translates to:
  /// **'{name}: subido a las {time}'**
  String remoteEditUploaded(String name, String time);

  /// No description provided for @remoteEditUploading.
  ///
  /// In es, this message translates to:
  /// **'{name}: subiendo…'**
  String remoteEditUploading(String name);

  /// No description provided for @remoteEditWatching.
  ///
  /// In es, this message translates to:
  /// **'{name}: se sube al guardarlo'**
  String remoteEditWatching(String name);

  /// No description provided for @remoteSentence.
  ///
  /// In es, this message translates to:
  /// **'Lo que se conecte en {host} al puerto {port} llega a {dest} de este equipo.'**
  String remoteSentence(String host, String port, String dest);

  /// No description provided for @remove.
  ///
  /// In es, this message translates to:
  /// **'Quitar'**
  String get remove;

  /// No description provided for @removeCertificate.
  ///
  /// In es, this message translates to:
  /// **'Quitar el certificado'**
  String get removeCertificate;

  /// No description provided for @removeFavorite.
  ///
  /// In es, this message translates to:
  /// **'Quitar de favoritos'**
  String get removeFavorite;

  /// No description provided for @removeKey.
  ///
  /// In es, this message translates to:
  /// **'Quitar la clave'**
  String get removeKey;

  /// No description provided for @replaceFileBody.
  ///
  /// In es, this message translates to:
  /// **'Ya hay un archivo en {path}: se perderá lo que tiene.'**
  String replaceFileBody(String path);

  /// No description provided for @replaceFileTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Reemplazar {name}?'**
  String replaceFileTitle(String name);

  /// No description provided for @removeTag.
  ///
  /// In es, this message translates to:
  /// **'Quitar {tag}'**
  String removeTag(String tag);

  /// No description provided for @removeTheLine.
  ///
  /// In es, this message translates to:
  /// **'Quitar la línea'**
  String get removeTheLine;

  /// No description provided for @rename.
  ///
  /// In es, this message translates to:
  /// **'Renombrar'**
  String get rename;

  /// No description provided for @renameEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Renombrar…'**
  String get renameEllipsis;

  /// No description provided for @renameTab.
  ///
  /// In es, this message translates to:
  /// **'Renombrar…'**
  String get renameTab;

  /// No description provided for @renameTabHelp.
  ///
  /// In es, this message translates to:
  /// **'Vacío para volver al nombre del host'**
  String get renameTabHelp;

  /// No description provided for @renameTabTitle.
  ///
  /// In es, this message translates to:
  /// **'Renombrar pestaña'**
  String get renameTabTitle;

  /// No description provided for @renameTitle.
  ///
  /// In es, this message translates to:
  /// **'Renombrar {name}'**
  String renameTitle(String name);

  /// No description provided for @renameWorkspace.
  ///
  /// In es, this message translates to:
  /// **'Renombrar el espacio de trabajo'**
  String get renameWorkspace;

  /// No description provided for @reopenTab.
  ///
  /// In es, this message translates to:
  /// **'Reabrir la pestaña cerrada'**
  String get reopenTab;

  /// No description provided for @repeatPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Repítela'**
  String get repeatPassphrase;

  /// No description provided for @replaceWorkspaceBody.
  ///
  /// In es, this message translates to:
  /// **'Ahora guarda {before}. Pasará a guardar las pestañas abiertas: {after}. Esto no se puede deshacer.'**
  String replaceWorkspaceBody(String before, String after);

  /// No description provided for @replaceWorkspaceTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Reemplazar «{name}»?'**
  String replaceWorkspaceTitle(String name);

  /// No description provided for @reportCopied.
  ///
  /// In es, this message translates to:
  /// **'Copiado. Pégalo en tu informe.'**
  String get reportCopied;

  /// No description provided for @reportCore.
  ///
  /// In es, this message translates to:
  /// **'núcleo'**
  String get reportCore;

  /// No description provided for @reportCounts.
  ///
  /// In es, this message translates to:
  /// **'Hosts: {hosts} · grupos: {groups} · túneles: {tunnels} · identidades: {identities} · snippets: {snippets}'**
  String reportCounts(
    int hosts,
    int groups,
    int tunnels,
    int identities,
    int snippets,
  );

  /// No description provided for @reportAgentForwards.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host reenvía el agente SSH: su servidor puede usar tus claves mientras estás conectado.} other{{count} hosts reenvían el agente SSH: sus servidores pueden usar tus claves mientras estás conectado.}} Se cambia en cada host, en «Avanzado».'**
  String reportAgentForwards(int count);

  /// No description provided for @reportCreated.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host nuevo} other{{count} hosts nuevos}}'**
  String reportCreated(int count);

  /// No description provided for @reportErrors.
  ///
  /// In es, this message translates to:
  /// **'Errores de esta sesión, por tipo y lugar del código:'**
  String get reportErrors;

  /// No description provided for @reportHow.
  ///
  /// In es, this message translates to:
  /// **'Pégalo en la issue junto con qué hacías, qué esperabas y qué pasó, como pide la guía de prueba.'**
  String get reportHow;

  /// No description provided for @reportNotEverything.
  ///
  /// In es, this message translates to:
  /// **'No todo se ha podido traer:'**
  String get reportNotEverything;

  /// No description provided for @reportProblem.
  ///
  /// In es, this message translates to:
  /// **'Informar de un problema'**
  String get reportProblem;

  /// No description provided for @reportProblemEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Informar de un problema…'**
  String get reportProblemEllipsis;

  /// No description provided for @reportProblemHint.
  ///
  /// In es, this message translates to:
  /// **'Copia la versión y el sistema para pegarlos en tu informe.'**
  String get reportProblemHint;

  /// No description provided for @reportSkipped.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 ya estaba importado y no se ha tocado} other{{count} ya estaban importados y no se han tocado}}'**
  String reportSkipped(int count);

  /// No description provided for @reportText.
  ///
  /// In es, this message translates to:
  /// **'texto'**
  String get reportText;

  /// No description provided for @reportTheme.
  ///
  /// In es, this message translates to:
  /// **'Tema'**
  String get reportTheme;

  /// No description provided for @reportTitle.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =0{Nada nuevo de {program}} =1{1 host importado de {program}} other{{count} hosts importados de {program}}}'**
  String reportTitle(int count, String program);

  /// No description provided for @reportTitleNoHosts.
  ///
  /// In es, this message translates to:
  /// **'Importado de {program}'**
  String reportTitleNoHosts(String program);

  /// No description provided for @reportTunnels.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 túnel nuevo} other{{count} túneles nuevos}}'**
  String reportTunnels(int count);

  /// No description provided for @reportWhat.
  ///
  /// In es, this message translates to:
  /// **'Esto es lo que se copia. No incluye hosts, direcciones, usuarios ni claves.'**
  String get reportWhat;

  /// No description provided for @reportWhere.
  ///
  /// In es, this message translates to:
  /// **'Están en el grupo «~/.ssh/config».'**
  String get reportWhere;

  /// No description provided for @reportWhere2.
  ///
  /// In es, this message translates to:
  /// **'Están en el grupo «{group}» de la barra lateral, con sus subgrupos.'**
  String reportWhere2(String group);

  /// No description provided for @resetTheme.
  ///
  /// In es, this message translates to:
  /// **'Restablecer'**
  String get resetTheme;

  /// No description provided for @restart.
  ///
  /// In es, this message translates to:
  /// **'Reiniciar'**
  String get restart;

  /// No description provided for @restorePanes.
  ///
  /// In es, this message translates to:
  /// **'Volver a los paneles'**
  String get restorePanes;

  /// No description provided for @resume.
  ///
  /// In es, this message translates to:
  /// **'Reanudar'**
  String get resume;

  /// No description provided for @retry.
  ///
  /// In es, this message translates to:
  /// **'Reintentar'**
  String get retry;

  /// No description provided for @retryIn.
  ///
  /// In es, this message translates to:
  /// **'Reintento {attempt} en {secs} s.'**
  String retryIn(int attempt, int secs);

  /// No description provided for @retryNow.
  ///
  /// In es, this message translates to:
  /// **'Reintentar ahora'**
  String get retryNow;

  /// No description provided for @downForRetryIn.
  ///
  /// In es, this message translates to:
  /// **'Sin conexión desde hace {away}. Reintento en {secs} s.'**
  String downForRetryIn(String away, int secs);

  /// No description provided for @noConnection.
  ///
  /// In es, this message translates to:
  /// **'Sin conexión.'**
  String get noConnection;

  /// No description provided for @searchGroups.
  ///
  /// In es, this message translates to:
  /// **'Buscar grupos'**
  String get searchGroups;

  /// No description provided for @seeTerminal.
  ///
  /// In es, this message translates to:
  /// **'Ver el terminal'**
  String get seeTerminal;

  /// No description provided for @serverSays.
  ///
  /// In es, this message translates to:
  /// **'«{label}» dice:'**
  String serverSays(String label);

  /// No description provided for @unfoldReconnect.
  ///
  /// In es, this message translates to:
  /// **'Ver los detalles de la reconexión'**
  String get unfoldReconnect;

  /// No description provided for @revealInExplorer.
  ///
  /// In es, this message translates to:
  /// **'Mostrar en el Explorador'**
  String get revealInExplorer;

  /// No description provided for @revealInFinder.
  ///
  /// In es, this message translates to:
  /// **'Mostrar en el Finder'**
  String get revealInFinder;

  /// No description provided for @revealInFolder.
  ///
  /// In es, this message translates to:
  /// **'Mostrar la carpeta'**
  String get revealInFolder;

  /// No description provided for @review.
  ///
  /// In es, this message translates to:
  /// **'Revisar'**
  String get review;

  /// No description provided for @reviewKey.
  ///
  /// In es, this message translates to:
  /// **'Revisar la clave…'**
  String get reviewKey;

  /// No description provided for @rightClickPaste.
  ///
  /// In es, this message translates to:
  /// **'Pegar con clic derecho'**
  String get rightClickPaste;

  /// No description provided for @rightClickPasteHelp.
  ///
  /// In es, this message translates to:
  /// **'Como en PuTTY. El menú del terminal sigue con Ctrl y clic derecho.'**
  String get rightClickPasteHelp;

  /// No description provided for @route.
  ///
  /// In es, this message translates to:
  /// **'Cómo llegar'**
  String get route;

  /// No description provided for @routeDirect.
  ///
  /// In es, this message translates to:
  /// **'Directo'**
  String get routeDirect;

  /// No description provided for @routeJump.
  ///
  /// In es, this message translates to:
  /// **'Saltando por otro host'**
  String get routeJump;

  /// No description provided for @routeStart.
  ///
  /// In es, this message translates to:
  /// **'este equipo'**
  String get routeStart;

  /// No description provided for @runEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar…'**
  String get runEllipsis;

  /// No description provided for @runIn.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar en…'**
  String get runIn;

  /// No description provided for @runOnHostsAction.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar en {n, plural, =0{ningún host} =1{1 host} other{{n} hosts}}'**
  String runOnHostsAction(int n);

  /// No description provided for @runOnHostsAll.
  ///
  /// In es, this message translates to:
  /// **'Todos los mostrados'**
  String get runOnHostsAll;

  /// No description provided for @runOnHostsFilter.
  ///
  /// In es, this message translates to:
  /// **'Filtrar por nombre, dirección, grupo o etiqueta'**
  String get runOnHostsFilter;

  /// No description provided for @runOnHostsMax.
  ///
  /// In es, this message translates to:
  /// **'Hasta {max} a la vez.'**
  String runOnHostsMax(int max);

  /// No description provided for @runOnHostsMenu.
  ///
  /// In es, this message translates to:
  /// **'En varios hosts…'**
  String get runOnHostsMenu;

  /// No description provided for @runOnHostsNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get runOnHostsNone;

  /// No description provided for @runOnHostsNote.
  ///
  /// In es, this message translates to:
  /// **'Cada host en su panel de una pestaña nueva, donde se ve su resultado. Los que ya están conectados no vuelven a iniciar sesión.'**
  String get runOnHostsNote;

  /// No description provided for @runOnHostsTelnet.
  ///
  /// In es, this message translates to:
  /// **'No salen los hosts por Telnet: el comando caería en su inicio de sesión y quedaría en sus registros.'**
  String get runOnHostsTelnet;

  /// No description provided for @runOnHostsTitle.
  ///
  /// In es, this message translates to:
  /// **'«{snippet}» en varios hosts'**
  String runOnHostsTitle(String snippet);

  /// No description provided for @runSnippetBroadcast.
  ///
  /// In es, this message translates to:
  /// **'Va a los {count} paneles que reciben la difusión'**
  String runSnippetBroadcast(int count);

  /// No description provided for @runSnippetHint.
  ///
  /// In es, this message translates to:
  /// **'Rellena lo que pregunta. No se guarda.'**
  String get runSnippetHint;

  /// No description provided for @runSnippetIn.
  ///
  /// In es, this message translates to:
  /// **'En {where}'**
  String runSnippetIn(String where);

  /// No description provided for @runSnippetTitle.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar «{name}»'**
  String runSnippetTitle(String name);

  /// No description provided for @settingsNotSaved.
  ///
  /// In es, this message translates to:
  /// **'No se han podido guardar los ajustes. Los cambios valen hasta que cierres Vaelik.'**
  String get settingsNotSaved;

  /// No description provided for @shrinkPane.
  ///
  /// In es, this message translates to:
  /// **'Encoger el panel'**
  String get shrinkPane;

  /// No description provided for @sidebarNarrower.
  ///
  /// In es, this message translates to:
  /// **'Más estrecha'**
  String get sidebarNarrower;

  /// No description provided for @sidebarWider.
  ///
  /// In es, this message translates to:
  /// **'Más ancha'**
  String get sidebarWider;

  /// No description provided for @snippetNotSentTo.
  ///
  /// In es, this message translates to:
  /// **'No se ha enviado a {names}: su sesión no estaba lista o ha cambiado.'**
  String snippetNotSentTo(String names);

  /// No description provided for @snippetQueuedNotSent.
  ///
  /// In es, this message translates to:
  /// **'No se ha enviado a {name} el comando que esperaba a la conexión.'**
  String snippetQueuedNotSent(String name);

  /// No description provided for @snippetReviewHelp.
  ///
  /// In es, this message translates to:
  /// **'Se enviará exactamente este texto. Revisa todas las líneas y el destino antes de continuar.'**
  String get snippetReviewHelp;

  /// No description provided for @snippetStartupReview.
  ///
  /// In es, this message translates to:
  /// **'Snippet al conectar'**
  String get snippetStartupReview;

  /// No description provided for @sameHost.
  ///
  /// In es, this message translates to:
  /// **'el mismo host'**
  String get sameHost;

  /// No description provided for @sampleComment.
  ///
  /// In es, this message translates to:
  /// **'comentario en gris'**
  String get sampleComment;

  /// No description provided for @sampleError.
  ///
  /// In es, this message translates to:
  /// **'error:'**
  String get sampleError;

  /// No description provided for @sampleErrorText.
  ///
  /// In es, this message translates to:
  /// **'no se pudo leer .env'**
  String get sampleErrorText;

  /// No description provided for @sampleWarning.
  ///
  /// In es, this message translates to:
  /// **'aviso:'**
  String get sampleWarning;

  /// No description provided for @sampleWarningText.
  ///
  /// In es, this message translates to:
  /// **'2 migraciones pendientes'**
  String get sampleWarningText;

  /// No description provided for @save.
  ///
  /// In es, this message translates to:
  /// **'Guardar'**
  String get save;

  /// No description provided for @saveAndConnect.
  ///
  /// In es, this message translates to:
  /// **'Guardar y conectar'**
  String get saveAndConnect;

  /// No description provided for @saveAndOpen.
  ///
  /// In es, this message translates to:
  /// **'Guardar y abrir'**
  String get saveAndOpen;

  /// No description provided for @saveAs.
  ///
  /// In es, this message translates to:
  /// **'Guardar como'**
  String get saveAs;

  /// No description provided for @saveAsHost.
  ///
  /// In es, this message translates to:
  /// **'Guardar como host…'**
  String get saveAsHost;

  /// No description provided for @saveFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido guardar: {error}'**
  String saveFailed(String error);

  /// No description provided for @saveKeyFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido guardar la clave: {error}'**
  String saveKeyFailed(String error);

  /// No description provided for @saveOpenTabs.
  ///
  /// In es, this message translates to:
  /// **'Guardar las pestañas abiertas…'**
  String get saveOpenTabs;

  /// No description provided for @saveTabsNeedsTabs.
  ///
  /// In es, this message translates to:
  /// **'Abre alguna pestaña para poder guardarla.'**
  String get saveTabsNeedsTabs;

  /// No description provided for @saveWorkspaceIntro.
  ///
  /// In es, this message translates to:
  /// **'Las pestañas de terminal y de archivos abiertas, con sus paneles. Al abrirlo, cada panel se conecta de nuevo.'**
  String get saveWorkspaceIntro;

  /// No description provided for @saveWorkspaceTitle.
  ///
  /// In es, this message translates to:
  /// **'Guardar como espacio de trabajo'**
  String get saveWorkspaceTitle;

  /// No description provided for @savedHost.
  ///
  /// In es, this message translates to:
  /// **'Host guardado'**
  String get savedHost;

  /// No description provided for @scrollback.
  ///
  /// In es, this message translates to:
  /// **'Historial'**
  String get scrollback;

  /// No description provided for @scrollbackHelp.
  ///
  /// In es, this message translates to:
  /// **'Para las pestañas nuevas.'**
  String get scrollbackHelp;

  /// No description provided for @scrollbackLines.
  ///
  /// In es, this message translates to:
  /// **'{lines} líneas'**
  String scrollbackLines(String lines);

  /// No description provided for @search.
  ///
  /// In es, this message translates to:
  /// **'Buscar'**
  String get search;

  /// No description provided for @searchHosts.
  ///
  /// In es, this message translates to:
  /// **'Buscar hosts'**
  String get searchHosts;

  /// No description provided for @searchKeys.
  ///
  /// In es, this message translates to:
  /// **'Buscar por nombre, huella o host'**
  String get searchKeys;

  /// No description provided for @searchKnownHosts.
  ///
  /// In es, this message translates to:
  /// **'Buscar un host, una huella…'**
  String get searchKnownHosts;

  /// No description provided for @sectionConnection.
  ///
  /// In es, this message translates to:
  /// **'Conexión'**
  String get sectionConnection;

  /// No description provided for @sectionEnvironment.
  ///
  /// In es, this message translates to:
  /// **'Entorno'**
  String get sectionEnvironment;

  /// No description provided for @sectionGeneral.
  ///
  /// In es, this message translates to:
  /// **'General'**
  String get sectionGeneral;

  /// No description provided for @sectionSystem.
  ///
  /// In es, this message translates to:
  /// **'Sistema'**
  String get sectionSystem;

  /// No description provided for @securityKeyPill.
  ///
  /// In es, this message translates to:
  /// **'Llave de seguridad'**
  String get securityKeyPill;

  /// No description provided for @securityKeyPinBody.
  ///
  /// In es, this message translates to:
  /// **'La clave {key} pide el PIN de su llave.'**
  String securityKeyPinBody(String key);

  /// No description provided for @securityKeyPinMissing.
  ///
  /// In es, this message translates to:
  /// **'Escribe el PIN de la llave: hace falta para una clave que lo pedirá cada vez.'**
  String get securityKeyPinMissing;

  /// No description provided for @securityKeyPinOptional.
  ///
  /// In es, this message translates to:
  /// **'PIN de la llave (si tiene)'**
  String get securityKeyPinOptional;

  /// No description provided for @securityKeyPinTitle.
  ///
  /// In es, this message translates to:
  /// **'PIN de la llave de seguridad'**
  String get securityKeyPinTitle;

  /// No description provided for @seenFrom.
  ///
  /// In es, this message translates to:
  /// **'visto desde {host}'**
  String seenFrom(String host);

  /// No description provided for @seenFromHere.
  ///
  /// In es, this message translates to:
  /// **'visto desde este equipo'**
  String get seenFromHere;

  /// No description provided for @selectAll.
  ///
  /// In es, this message translates to:
  /// **'Todos'**
  String get selectAll;

  /// No description provided for @selectAllText.
  ///
  /// In es, this message translates to:
  /// **'Seleccionar todo'**
  String get selectAllText;

  /// No description provided for @selectedCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 seleccionado ({size})} other{{count} seleccionados ({size})}}'**
  String selectedCount(int count, String size);

  /// No description provided for @selectedCountOnly.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 seleccionado} other{{count} seleccionados}}'**
  String selectedCountOnly(int count);

  /// No description provided for @selectedOf.
  ///
  /// In es, this message translates to:
  /// **'{selected} de {total}'**
  String selectedOf(int selected, int total);

  /// No description provided for @sendAction.
  ///
  /// In es, this message translates to:
  /// **'Enviar'**
  String get sendAction;

  /// No description provided for @sendToPanes.
  ///
  /// In es, this message translates to:
  /// **'Enviar a {count} paneles'**
  String sendToPanes(int count);

  /// No description provided for @separatePanes.
  ///
  /// In es, this message translates to:
  /// **'Separar los paneles en pestañas'**
  String get separatePanes;

  /// No description provided for @serialBaud.
  ///
  /// In es, this message translates to:
  /// **'Velocidad'**
  String get serialBaud;

  /// No description provided for @serialBaudMissing.
  ///
  /// In es, this message translates to:
  /// **'Pon una velocidad.'**
  String get serialBaudMissing;

  /// No description provided for @serialBaudUnit.
  ///
  /// In es, this message translates to:
  /// **'{baud} baudios'**
  String serialBaudUnit(int baud);

  /// No description provided for @serialDataBits.
  ///
  /// In es, this message translates to:
  /// **'Bits de datos'**
  String get serialDataBits;

  /// No description provided for @serialFlow.
  ///
  /// In es, this message translates to:
  /// **'Control de flujo'**
  String get serialFlow;

  /// No description provided for @serialLine.
  ///
  /// In es, this message translates to:
  /// **'Velocidad y formato'**
  String get serialLine;

  /// No description provided for @serialOpenEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Abrir un puerto serie…'**
  String get serialOpenEllipsis;

  /// No description provided for @serialOpenNote.
  ///
  /// In es, this message translates to:
  /// **'Para la consola de un router o un switch, con su cable: casi siempre 9600 baudios, 8N1.'**
  String get serialOpenNote;

  /// No description provided for @serialOpenTitle.
  ///
  /// In es, this message translates to:
  /// **'Abrir un puerto serie'**
  String get serialOpenTitle;

  /// No description provided for @serialParity.
  ///
  /// In es, this message translates to:
  /// **'Paridad'**
  String get serialParity;

  /// No description provided for @serialPortMissing.
  ///
  /// In es, this message translates to:
  /// **'Elige el puerto.'**
  String get serialPortMissing;

  /// No description provided for @serialPortsNone.
  ///
  /// In es, this message translates to:
  /// **'No hay ningún puerto serie conectado.'**
  String get serialPortsNone;

  /// No description provided for @serialPortsTooltip.
  ///
  /// In es, this message translates to:
  /// **'Los puertos de este equipo'**
  String get serialPortsTooltip;

  /// No description provided for @serialSendBreak.
  ///
  /// In es, this message translates to:
  /// **'Enviar un break por el puerto serie'**
  String get serialSendBreak;

  /// No description provided for @serialStopBits.
  ///
  /// In es, this message translates to:
  /// **'Bits de parada'**
  String get serialStopBits;

  /// No description provided for @serialSummary.
  ///
  /// In es, this message translates to:
  /// **'{baud} baudios, {frame}, {flow}'**
  String serialSummary(int baud, String frame, String flow);

  /// No description provided for @serialSummaryNoFlow.
  ///
  /// In es, this message translates to:
  /// **'sin control de flujo'**
  String get serialSummaryNoFlow;

  /// No description provided for @sessionClosed.
  ///
  /// In es, this message translates to:
  /// **'Sesión cerrada.'**
  String get sessionClosed;

  /// No description provided for @sessionClosedCode.
  ///
  /// In es, this message translates to:
  /// **'Sesión cerrada (código {code}).'**
  String sessionClosedCode(int code);

  /// No description provided for @sessionClosedSignal.
  ///
  /// In es, this message translates to:
  /// **'Sesión terminada por la señal {signal}.'**
  String sessionClosedSignal(String signal);

  /// No description provided for @sessionLog.
  ///
  /// In es, this message translates to:
  /// **'Registro de sesión'**
  String get sessionLog;

  /// No description provided for @sessionLogNote.
  ///
  /// In es, this message translates to:
  /// **'Nunca lo que escribes. Se ve y se busca en Registros. Lo que pasa en tmux, GNU Screen o Mosh se puede reproducir, pero no buscar ni exportar como texto.'**
  String get sessionLogNote;

  /// No description provided for @sessionLogOff.
  ///
  /// In es, this message translates to:
  /// **'No'**
  String get sessionLogOff;

  /// No description provided for @sessionLogOn.
  ///
  /// In es, this message translates to:
  /// **'Sí, lo que sale en pantalla'**
  String get sessionLogOn;

  /// No description provided for @sessionResumed.
  ///
  /// In es, this message translates to:
  /// **'sesión de tmux recuperada'**
  String get sessionResumed;

  /// No description provided for @setHereHint.
  ///
  /// In es, this message translates to:
  /// **'Un clic lo cambia solo aquí'**
  String get setHereHint;

  /// No description provided for @setHereIdentitySays.
  ///
  /// In es, this message translates to:
  /// **'Cambiado aquí; la identidad dice {value}'**
  String setHereIdentitySays(String value);

  /// No description provided for @setHereWouldInherit.
  ///
  /// In es, this message translates to:
  /// **'Cambiado aquí; heredaría {value}'**
  String setHereWouldInherit(String value);

  /// No description provided for @settings.
  ///
  /// In es, this message translates to:
  /// **'Ajustes'**
  String get settings;

  /// No description provided for @settingsAppearance.
  ///
  /// In es, this message translates to:
  /// **'Apariencia'**
  String get settingsAppearance;

  /// No description provided for @settingsGeneral.
  ///
  /// In es, this message translates to:
  /// **'General'**
  String get settingsGeneral;

  /// No description provided for @settingsHighlight.
  ///
  /// In es, this message translates to:
  /// **'Resaltado'**
  String get settingsHighlight;

  /// No description provided for @settingsLogs.
  ///
  /// In es, this message translates to:
  /// **'Registros'**
  String get settingsLogs;

  /// No description provided for @settingsMouse.
  ///
  /// In es, this message translates to:
  /// **'Ratón'**
  String get settingsMouse;

  /// No description provided for @settingsShortcuts.
  ///
  /// In es, this message translates to:
  /// **'Atajos'**
  String get settingsShortcuts;

  /// No description provided for @settingsTerminal.
  ///
  /// In es, this message translates to:
  /// **'Terminal'**
  String get settingsTerminal;

  /// No description provided for @settingsWindow.
  ///
  /// In es, this message translates to:
  /// **'Ventana'**
  String get settingsWindow;

  /// No description provided for @sftpConnected.
  ///
  /// In es, this message translates to:
  /// **'SFTP en {label}'**
  String sftpConnected(String label);

  /// No description provided for @sftpKeysApple.
  ///
  /// In es, this message translates to:
  /// **'Intro abre · ⌘↑ sube · Tab cambia de lado · F2 renombra · ⌘⌫ elimina'**
  String get sftpKeysApple;

  /// No description provided for @sftpKeysOther.
  ///
  /// In es, this message translates to:
  /// **'Intro abre · Retroceso sube · Tab cambia de lado · F2 renombra · Supr elimina'**
  String get sftpKeysOther;

  /// No description provided for @sftpTabTitle.
  ///
  /// In es, this message translates to:
  /// **'SFTP · {label}'**
  String sftpTabTitle(String label);

  /// No description provided for @shape.
  ///
  /// In es, this message translates to:
  /// **'Forma'**
  String get shape;

  /// No description provided for @shiftPrefix.
  ///
  /// In es, this message translates to:
  /// **'Mayús+'**
  String get shiftPrefix;

  /// No description provided for @shortcutAll.
  ///
  /// In es, this message translates to:
  /// **'todos los atajos'**
  String get shortcutAll;

  /// No description provided for @shortcutConnectTyped.
  ///
  /// In es, this message translates to:
  /// **'Conectar a lo escrito, en el inicio'**
  String get shortcutConnectTyped;

  /// No description provided for @shortcutCopyAcross.
  ///
  /// In es, this message translates to:
  /// **'Copiar la selección al otro lado'**
  String get shortcutCopyAcross;

  /// No description provided for @shortcutFindNewer.
  ///
  /// In es, this message translates to:
  /// **'Coincidencia siguiente, más abajo'**
  String get shortcutFindNewer;

  /// No description provided for @shortcutFindOlder.
  ///
  /// In es, this message translates to:
  /// **'Coincidencia anterior, más arriba'**
  String get shortcutFindOlder;

  /// No description provided for @shortcutGoToPane.
  ///
  /// In es, this message translates to:
  /// **'Ir al panel en esa dirección'**
  String get shortcutGoToPane;

  /// No description provided for @shortcutGoToTab.
  ///
  /// In es, this message translates to:
  /// **'Ir a la pestaña 1 a 8'**
  String get shortcutGoToTab;

  /// No description provided for @shortcutHidden.
  ///
  /// In es, this message translates to:
  /// **'Mostrar u ocultar los ocultos'**
  String get shortcutHidden;

  /// No description provided for @shortcutHistoryEnds.
  ///
  /// In es, this message translates to:
  /// **'Principio o final del historial'**
  String get shortcutHistoryEnds;

  /// No description provided for @shortcutHistoryPage.
  ///
  /// In es, this message translates to:
  /// **'Subir o bajar una página del historial'**
  String get shortcutHistoryPage;

  /// No description provided for @shortcutHosts.
  ///
  /// In es, this message translates to:
  /// **'Todos los hosts, en su página'**
  String get shortcutHosts;

  /// No description provided for @shortcutLastTab.
  ///
  /// In es, this message translates to:
  /// **'Ir a la última pestaña'**
  String get shortcutLastTab;

  /// No description provided for @shortcutLocal.
  ///
  /// In es, this message translates to:
  /// **'Abre un terminal local'**
  String get shortcutLocal;

  /// No description provided for @shortcutMenu.
  ///
  /// In es, this message translates to:
  /// **'Abrir el menú'**
  String get shortcutMenu;

  /// No description provided for @shortcutNewHost.
  ///
  /// In es, this message translates to:
  /// **'Crea un nuevo host'**
  String get shortcutNewHost;

  /// No description provided for @shortcutNextTab.
  ///
  /// In es, this message translates to:
  /// **'Pestaña siguiente'**
  String get shortcutNextTab;

  /// No description provided for @shortcutPalette.
  ///
  /// In es, this message translates to:
  /// **'Buscar en todo: hosts, pestañas y acciones'**
  String get shortcutPalette;

  /// No description provided for @shortcutPermissions.
  ///
  /// In es, this message translates to:
  /// **'Permisos'**
  String get shortcutPermissions;

  /// No description provided for @shortcutPreviousTab.
  ///
  /// In es, this message translates to:
  /// **'Pestaña anterior'**
  String get shortcutPreviousTab;

  /// No description provided for @shortcutProfile.
  ///
  /// In es, this message translates to:
  /// **'Atajos de'**
  String get shortcutProfile;

  /// No description provided for @shortcutProfileHelp.
  ///
  /// In es, this message translates to:
  /// **'Los de Mac van con ⌘ (en Windows y Linux, la tecla del sistema); los de PC, con Ctrl+Mayús.'**
  String get shortcutProfileHelp;

  /// No description provided for @shortcutProfileMac.
  ///
  /// In es, this message translates to:
  /// **'Mac'**
  String get shortcutProfileMac;

  /// No description provided for @shortcutProfilePc.
  ///
  /// In es, this message translates to:
  /// **'PC'**
  String get shortcutProfilePc;

  /// No description provided for @shortcutProfileSystem.
  ///
  /// In es, this message translates to:
  /// **'Este equipo'**
  String get shortcutProfileSystem;

  /// No description provided for @shortcutRegions.
  ///
  /// In es, this message translates to:
  /// **'Ir a la cabecera, el pie y la cola'**
  String get shortcutRegions;

  /// No description provided for @shortcutSearch.
  ///
  /// In es, this message translates to:
  /// **'Busca entre tus hosts'**
  String get shortcutSearch;

  /// No description provided for @shortcutSettings.
  ///
  /// In es, this message translates to:
  /// **'Abre los ajustes'**
  String get shortcutSettings;

  /// No description provided for @shortcutSidebar.
  ///
  /// In es, this message translates to:
  /// **'barra lateral'**
  String get shortcutSidebar;

  /// No description provided for @shortcutSwitchSide.
  ///
  /// In es, this message translates to:
  /// **'Pasar al otro lado'**
  String get shortcutSwitchSide;

  /// No description provided for @shortcutTextBigger.
  ///
  /// In es, this message translates to:
  /// **'Texto más grande en la pestaña'**
  String get shortcutTextBigger;

  /// No description provided for @shortcutTextReset.
  ///
  /// In es, this message translates to:
  /// **'Tamaño del texto de siempre'**
  String get shortcutTextReset;

  /// No description provided for @shortcutTextSmaller.
  ///
  /// In es, this message translates to:
  /// **'Texto más pequeño en la pestaña'**
  String get shortcutTextSmaller;

  /// No description provided for @shortcutsForms.
  ///
  /// In es, this message translates to:
  /// **'Editores y diálogos'**
  String get shortcutsForms;

  /// No description provided for @shortcutsNone.
  ///
  /// In es, this message translates to:
  /// **'Ningún atajo con «{query}»'**
  String shortcutsNone(String query);

  /// No description provided for @shortcutsPanes.
  ///
  /// In es, this message translates to:
  /// **'Paneles'**
  String get shortcutsPanes;

  /// No description provided for @shortcutsSearch.
  ///
  /// In es, this message translates to:
  /// **'Buscar una acción o una tecla'**
  String get shortcutsSearch;

  /// No description provided for @shortcutsTabs.
  ///
  /// In es, this message translates to:
  /// **'Pestañas'**
  String get shortcutsTabs;

  /// No description provided for @shortcutsTerminal.
  ///
  /// In es, this message translates to:
  /// **'Terminal'**
  String get shortcutsTerminal;

  /// No description provided for @shortcutsTitle.
  ///
  /// In es, this message translates to:
  /// **'Atajos de teclado'**
  String get shortcutsTitle;

  /// No description provided for @shortcutsWindow.
  ///
  /// In es, this message translates to:
  /// **'Ventana'**
  String get shortcutsWindow;

  /// No description provided for @showHiddenFiles.
  ///
  /// In es, this message translates to:
  /// **'Mostrar los ocultos'**
  String get showHiddenFiles;

  /// No description provided for @showQueue.
  ///
  /// In es, this message translates to:
  /// **'Ver la cola'**
  String get showQueue;

  /// No description provided for @showRest.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Ver el que falta} other{Ver los {count} restantes}}'**
  String showRest(int count);

  /// No description provided for @showSidebar.
  ///
  /// In es, this message translates to:
  /// **'Abrir la barra lateral'**
  String get showSidebar;

  /// No description provided for @sidebarHelp.
  ///
  /// In es, this message translates to:
  /// **'Se recuerda al cerrar Vaelik. Oculta, se asoma al dejar el ratón en el borde izquierdo de la ventana.'**
  String get sidebarHelp;

  /// No description provided for @sidebarHidden.
  ///
  /// In es, this message translates to:
  /// **'Oculta'**
  String get sidebarHidden;

  /// No description provided for @sidebarOnSession.
  ///
  /// In es, this message translates to:
  /// **'Con un terminal delante'**
  String get sidebarOnSession;

  /// No description provided for @sidebarOnSessionHelp.
  ///
  /// In es, this message translates to:
  /// **'Con un terminal o un SFTP delante, la barra puede plegarse sola. En el inicio y en las páginas vuelve a como esté arriba.'**
  String get sidebarOnSessionHelp;

  /// No description provided for @sidebarOpen.
  ///
  /// In es, this message translates to:
  /// **'Abierta'**
  String get sidebarOpen;

  /// No description provided for @sidebarRail.
  ///
  /// In es, this message translates to:
  /// **'Raíl'**
  String get sidebarRail;

  /// No description provided for @sidebarSearchHint.
  ///
  /// In es, this message translates to:
  /// **'Buscar o conectar…'**
  String get sidebarSearchHint;

  /// No description provided for @sidebarSetting.
  ///
  /// In es, this message translates to:
  /// **'Barra lateral'**
  String get sidebarSetting;

  /// No description provided for @sidebarWidth.
  ///
  /// In es, this message translates to:
  /// **'Ancho de la barra'**
  String get sidebarWidth;

  /// No description provided for @sidebarWidthHelp.
  ///
  /// In es, this message translates to:
  /// **'Arrastra el borde de la barra para cambiarlo, entre 220 y 420 px. Un doble clic en el borde lo restablece.'**
  String get sidebarWidthHelp;

  /// No description provided for @skCannotVerify.
  ///
  /// In es, this message translates to:
  /// **'la llave no sabe hacer claves que pidan siempre su PIN (le falta credProtect)'**
  String get skCannotVerify;

  /// No description provided for @skLocked.
  ///
  /// In es, this message translates to:
  /// **'la llave está bloqueada por demasiados PIN incorrectos: desconéctala y vuelve a conectarla'**
  String get skLocked;

  /// No description provided for @skNoAccess.
  ///
  /// In es, this message translates to:
  /// **'Windows no deja a Vaelik hablar con la llave: usa el agente de OpenSSH de Windows (ssh-add) para las llaves de seguridad'**
  String get skNoAccess;

  /// No description provided for @skNoAccessLinux.
  ///
  /// In es, this message translates to:
  /// **'Linux no deja a Vaelik abrir la llave: falta la regla de udev que da acceso a /dev/hidraw* (la instalan los paquetes libfido2 o u2f-udev)'**
  String get skNoAccessLinux;

  /// No description provided for @skNoKey.
  ///
  /// In es, this message translates to:
  /// **'no hay ninguna llave de seguridad conectada'**
  String get skNoKey;

  /// No description provided for @skNotThisKey.
  ///
  /// In es, this message translates to:
  /// **'la llave conectada no es la de esta clave'**
  String get skNotThisKey;

  /// No description provided for @skNotTouched.
  ///
  /// In es, this message translates to:
  /// **'no se tocó la llave a tiempo'**
  String get skNotTouched;

  /// No description provided for @skOther.
  ///
  /// In es, this message translates to:
  /// **'la llave de seguridad ha fallado (más en «Detalles»)'**
  String get skOther;

  /// No description provided for @skPinNotSet.
  ///
  /// In es, this message translates to:
  /// **'la llave no tiene PIN: ponle uno con su programa y vuelve a probar'**
  String get skPinNotSet;

  /// No description provided for @skPinRequired.
  ///
  /// In es, this message translates to:
  /// **'la llave pide su PIN'**
  String get skPinRequired;

  /// No description provided for @skTooManyKeys.
  ///
  /// In es, this message translates to:
  /// **'hay más de una llave de seguridad conectada: deja solo la de esta clave'**
  String get skTooManyKeys;

  /// No description provided for @skWrongPin.
  ///
  /// In es, this message translates to:
  /// **'el PIN no es el de la llave'**
  String get skWrongPin;

  /// No description provided for @skipGuide.
  ///
  /// In es, this message translates to:
  /// **'Saltar la guía'**
  String get skipGuide;

  /// No description provided for @snippetDeleted.
  ///
  /// In es, this message translates to:
  /// **'Snippet «{name}» eliminado'**
  String snippetDeleted(String name);

  /// No description provided for @snippetEditorHint.
  ///
  /// In es, this message translates to:
  /// **'Comandos que envías a un terminal; lo que va entre llaves se pregunta.'**
  String get snippetEditorHint;

  /// No description provided for @snippetNeedsCommand.
  ///
  /// In es, this message translates to:
  /// **'Escribe el comando.'**
  String get snippetNeedsCommand;

  /// No description provided for @snippetNeedsName.
  ///
  /// In es, this message translates to:
  /// **'Ponle un nombre.'**
  String get snippetNeedsName;

  /// No description provided for @snippetNoSecrets.
  ///
  /// In es, this message translates to:
  /// **'El comando se guarda tal como está escrito. Lo que escribas al ejecutarlo no se guarda.'**
  String get snippetNoSecrets;

  /// No description provided for @snippetScriptExample.
  ///
  /// In es, this message translates to:
  /// **'sudo systemctl restart {open}servicio{close}'**
  String snippetScriptExample(String open, String close);

  /// No description provided for @snippetSendAgain.
  ///
  /// In es, this message translates to:
  /// **'Repetir ahí'**
  String get snippetSendAgain;

  /// No description provided for @snippetTypeOnlyNote.
  ///
  /// In es, this message translates to:
  /// **'Se deja escrito, sin pulsar Intro.'**
  String get snippetTypeOnlyNote;

  /// No description provided for @snippetWithEnter.
  ///
  /// In es, this message translates to:
  /// **'Con Intro al final.'**
  String get snippetWithEnter;

  /// No description provided for @snippets.
  ///
  /// In es, this message translates to:
  /// **'Snippets'**
  String get snippets;

  /// No description provided for @snippetsCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 snippet} other{{count} snippets}}'**
  String snippetsCount(int count);

  /// No description provided for @snippetsEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Snippets…'**
  String get snippetsEllipsis;

  /// No description provided for @snippetsHowToRun.
  ///
  /// In es, this message translates to:
  /// **'En un terminal: {shortcut} o el botón «Snippets» de la barra de estado. Con la difusión encendida, van a todos los paneles que reciben.'**
  String snippetsHowToRun(String shortcut);

  /// No description provided for @snippetsIntro.
  ///
  /// In es, this message translates to:
  /// **'Comandos guardados que envías a un terminal con un atajo. Lo que va entre {braces} se pregunta al ejecutarlo.'**
  String snippetsIntro(String braces);

  /// No description provided for @sortByModified.
  ///
  /// In es, this message translates to:
  /// **'Ordenar por fecha'**
  String get sortByModified;

  /// No description provided for @sortByName.
  ///
  /// In es, this message translates to:
  /// **'Ordenar por nombre'**
  String get sortByName;

  /// No description provided for @sortBySize.
  ///
  /// In es, this message translates to:
  /// **'Ordenar por tamaño'**
  String get sortBySize;

  /// No description provided for @splitDown.
  ///
  /// In es, this message translates to:
  /// **'Dividir abajo'**
  String get splitDown;

  /// No description provided for @splitRight.
  ///
  /// In es, this message translates to:
  /// **'Dividir a la derecha'**
  String get splitRight;

  /// No description provided for @splitWith.
  ///
  /// In es, this message translates to:
  /// **'Dividir con {name}'**
  String splitWith(String name);

  /// No description provided for @splitWithNote.
  ///
  /// In es, this message translates to:
  /// **'a la derecha del panel activo'**
  String get splitWithNote;

  /// No description provided for @stageAuthenticating.
  ///
  /// In es, this message translates to:
  /// **'Autenticando en {label}{hop}…'**
  String stageAuthenticating(String label, String hop);

  /// No description provided for @stageConnecting.
  ///
  /// In es, this message translates to:
  /// **'Conectando con {label}{hop}…'**
  String stageConnecting(String label, String hop);

  /// No description provided for @stageOpeningSftp.
  ///
  /// In es, this message translates to:
  /// **'Abriendo SFTP en {label}…'**
  String stageOpeningSftp(String label);

  /// No description provided for @stageOpeningShell.
  ///
  /// In es, this message translates to:
  /// **'Abriendo el shell en {label}…'**
  String stageOpeningShell(String label);

  /// No description provided for @stageTouchKey.
  ///
  /// In es, this message translates to:
  /// **'Toca la llave de seguridad ({key})…'**
  String stageTouchKey(String key);

  /// No description provided for @start.
  ///
  /// In es, this message translates to:
  /// **'Empezar'**
  String get start;

  /// No description provided for @startAction.
  ///
  /// In es, this message translates to:
  /// **'Empezar'**
  String get startAction;

  /// No description provided for @startColDuration.
  ///
  /// In es, this message translates to:
  /// **'Duración'**
  String get startColDuration;

  /// No description provided for @startHere.
  ///
  /// In es, this message translates to:
  /// **'Empieza aquí'**
  String get startHere;

  /// No description provided for @startShortcutHosts.
  ///
  /// In es, this message translates to:
  /// **'todos los hosts'**
  String get startShortcutHosts;

  /// No description provided for @startShortcutLocal.
  ///
  /// In es, this message translates to:
  /// **'terminal local'**
  String get startShortcutLocal;

  /// No description provided for @startShortcutNewHost.
  ///
  /// In es, this message translates to:
  /// **'nuevo host'**
  String get startShortcutNewHost;

  /// No description provided for @startShortcutSearch.
  ///
  /// In es, this message translates to:
  /// **'buscar'**
  String get startShortcutSearch;

  /// No description provided for @startTitle.
  ///
  /// In es, this message translates to:
  /// **'Inicio'**
  String get startTitle;

  /// No description provided for @starting.
  ///
  /// In es, this message translates to:
  /// **'Arrancando…'**
  String get starting;

  /// No description provided for @startupElsewhereBody.
  ///
  /// In es, this message translates to:
  /// **'Otro Vaelik tiene abiertos estos datos (otra copia de la app, o una compilación de desarrollo). Ciérralo y vuelve a abrir este; no se ha cambiado nada en {folder}.'**
  String startupElsewhereBody(String folder);

  /// No description provided for @startupErrorBody.
  ///
  /// In es, this message translates to:
  /// **'Puede que los escribiera una versión más nueva de Vaelik, que la carpeta no tenga permisos o que el archivo esté dañado. No se ha borrado ni cambiado nada en {folder}.'**
  String startupErrorBody(String folder);

  /// No description provided for @startupErrorDetails.
  ///
  /// In es, this message translates to:
  /// **'Detalles'**
  String get startupErrorDetails;

  /// No description provided for @startupErrorTitle.
  ///
  /// In es, this message translates to:
  /// **'Vaelik no ha podido abrir sus datos'**
  String get startupErrorTitle;

  /// No description provided for @startupNewerBody.
  ///
  /// In es, this message translates to:
  /// **'Tus datos los guardó una versión más nueva de Vaelik. Vuelve a abrirlos con esa versión: no se ha borrado ni cambiado nada en {folder}.'**
  String startupNewerBody(String folder);

  /// No description provided for @startupBeforeRenameBody.
  ///
  /// In es, this message translates to:
  /// **'Estos datos los cifró OpenWard, el nombre de Vaelik hasta la 0.4, y Vaelik no los abre. Ábrelos con OpenWard y exporta una copia en JSON desde Ajustes → Seguridad (si el vault no tiene contraseña, pulsa antes allí «Crear contraseña y kit»). Después mueve a otro sitio todo lo que hay en {folder}, menos settings.json, abre Vaelik y restaura la copia. No se ha borrado ni cambiado nada.'**
  String startupBeforeRenameBody(String folder);

  /// No description provided for @startupNoFolderBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik no ha podido encontrar ni crear la carpeta donde guarda sus datos. Puede que falten permisos en tu carpeta personal. No se ha borrado ni cambiado nada.'**
  String get startupNoFolderBody;

  /// No description provided for @startupQuit.
  ///
  /// In es, this message translates to:
  /// **'Salir'**
  String get startupQuit;

  /// No description provided for @startupShowFolder.
  ///
  /// In es, this message translates to:
  /// **'Mostrar la carpeta de datos'**
  String get startupShowFolder;

  /// No description provided for @startupSnippet.
  ///
  /// In es, this message translates to:
  /// **'Snippet al conectar'**
  String get startupSnippet;

  /// No description provided for @startupSnippetGone.
  ///
  /// In es, this message translates to:
  /// **'Un snippet que ya no está, o que ahora pregunta algo'**
  String get startupSnippetGone;

  /// No description provided for @startupSnippetNone.
  ///
  /// In es, this message translates to:
  /// **'Ninguno'**
  String get startupSnippetNone;

  /// No description provided for @startupSnippetNote.
  ///
  /// In es, this message translates to:
  /// **'Se escribe en cada shell nuevo en cuanto está listo: al conectar y al reconectar, no al volver a una sesión persistente tal como estaba, ni en los hosts por Telnet, donde caería en el inicio de sesión. Solo los que no preguntan nada.'**
  String get startupSnippetNote;

  /// No description provided for @startupSnippetTelnet.
  ///
  /// In es, this message translates to:
  /// **'Por Telnet no se escribe: caería en el inicio de sesión del equipo y quedaría en sus registros. Ejecútalo desde Snippets cuando hayas entrado.'**
  String get startupSnippetTelnet;

  /// No description provided for @state.
  ///
  /// In es, this message translates to:
  /// **'Estado'**
  String get state;

  /// No description provided for @statusConnected.
  ///
  /// In es, this message translates to:
  /// **'Conectado'**
  String get statusConnected;

  /// No description provided for @statusConnecting.
  ///
  /// In es, this message translates to:
  /// **'Conectando'**
  String get statusConnecting;

  /// No description provided for @statusError.
  ///
  /// In es, this message translates to:
  /// **'Error: {error}'**
  String statusError(String error);

  /// No description provided for @statusFailed.
  ///
  /// In es, this message translates to:
  /// **'Ha fallado la conexión'**
  String get statusFailed;

  /// No description provided for @statusIdle.
  ///
  /// In es, this message translates to:
  /// **'Sin conectar'**
  String get statusIdle;

  /// No description provided for @statusKeyChanged.
  ///
  /// In es, this message translates to:
  /// **'Clave de host cambiada'**
  String get statusKeyChanged;

  /// No description provided for @statusNotAnswering.
  ///
  /// In es, this message translates to:
  /// **'Sin respuesta'**
  String get statusNotAnswering;

  /// No description provided for @statusStalled.
  ///
  /// In es, this message translates to:
  /// **'Sin respuesta · {seconds} s · comprobando…'**
  String statusStalled(int seconds);

  /// No description provided for @statusUnencrypted.
  ///
  /// In es, this message translates to:
  /// **'Sin cifrar'**
  String get statusUnencrypted;

  /// No description provided for @stepAppearance.
  ///
  /// In es, this message translates to:
  /// **'Apariencia'**
  String get stepAppearance;

  /// No description provided for @stepAuthenticating.
  ///
  /// In es, this message translates to:
  /// **'autenticando…'**
  String get stepAuthenticating;

  /// No description provided for @stepConnecting.
  ///
  /// In es, this message translates to:
  /// **'conectando…'**
  String get stepConnecting;

  /// No description provided for @stepImport.
  ///
  /// In es, this message translates to:
  /// **'Importar'**
  String get stepImport;

  /// No description provided for @stepOpeningSftp.
  ///
  /// In es, this message translates to:
  /// **'abriendo SFTP…'**
  String get stepOpeningSftp;

  /// No description provided for @stepOpeningShell.
  ///
  /// In es, this message translates to:
  /// **'abriendo el shell…'**
  String get stepOpeningShell;

  /// No description provided for @stepReady.
  ///
  /// In es, this message translates to:
  /// **'Listo'**
  String get stepReady;

  /// No description provided for @stepTouchKey.
  ///
  /// In es, this message translates to:
  /// **'toca la llave de seguridad…'**
  String get stepTouchKey;

  /// No description provided for @stopAction.
  ///
  /// In es, this message translates to:
  /// **'Detener'**
  String get stopAction;

  /// No description provided for @swapWith.
  ///
  /// In es, this message translates to:
  /// **'Intercambiar con {name}'**
  String swapWith(String name);

  /// No description provided for @systemByBanner.
  ///
  /// In es, this message translates to:
  /// **'Por el mensaje del servidor:'**
  String get systemByBanner;

  /// No description provided for @systemByOsRelease.
  ///
  /// In es, this message translates to:
  /// **'Por /etc/os-release:'**
  String get systemByOsRelease;

  /// No description provided for @systemContrast.
  ///
  /// In es, this message translates to:
  /// **'Alto contraste si lo pide el sistema'**
  String get systemContrast;

  /// No description provided for @systemContrastHelp.
  ///
  /// In es, this message translates to:
  /// **'Usa el tema Alto contraste mientras el sistema tenga activado el aumento de contraste.'**
  String get systemContrastHelp;

  /// No description provided for @systemContrastHelpAndroid.
  ///
  /// In es, this message translates to:
  /// **'Usa el tema Alto contraste mientras el sistema tenga activado el aumento de contraste. En Android, desde la versión 14.'**
  String get systemContrastHelpAndroid;

  /// No description provided for @systemDetectAgain.
  ///
  /// In es, this message translates to:
  /// **'Volver a deducirlo al conectar'**
  String get systemDetectAgain;

  /// No description provided for @systemIcon.
  ///
  /// In es, this message translates to:
  /// **'Icono del sistema'**
  String get systemIcon;

  /// No description provided for @systemManual.
  ///
  /// In es, this message translates to:
  /// **'Elegido a mano'**
  String get systemManual;

  /// No description provided for @systemNotTold.
  ///
  /// In es, this message translates to:
  /// **'«{name}» no dice su sistema al conectar.'**
  String systemNotTold(String name);

  /// No description provided for @systemNotYet.
  ///
  /// In es, this message translates to:
  /// **'Se sabrá al conectar, por el mensaje del servidor.'**
  String get systemNotYet;

  /// No description provided for @systemOnNextConnection.
  ///
  /// In es, this message translates to:
  /// **'Se leerá al conectar a «{name}».'**
  String systemOnNextConnection(String name);

  /// No description provided for @systemStillUnknown.
  ///
  /// In es, this message translates to:
  /// **'«{name}» tampoco lo dice en /etc/os-release.'**
  String systemStillUnknown(String name);

  /// No description provided for @systemTold.
  ///
  /// In es, this message translates to:
  /// **'«{name}» es {system}.'**
  String systemTold(String name, String system);

  /// No description provided for @systemUnknown.
  ///
  /// In es, this message translates to:
  /// **'Desconocido'**
  String get systemUnknown;

  /// No description provided for @systemUnknownYet.
  ///
  /// In es, this message translates to:
  /// **'Aún sin saber'**
  String get systemUnknownYet;

  /// No description provided for @tabMenuHint.
  ///
  /// In es, this message translates to:
  /// **'También puedes arrastrar la pestaña sobre un terminal para dividirlo, o a otro sitio de la barra para ordenarla.'**
  String get tabMenuHint;

  /// No description provided for @tags.
  ///
  /// In es, this message translates to:
  /// **'Etiquetas'**
  String get tags;

  /// No description provided for @telnetUnencrypted.
  ///
  /// In es, this message translates to:
  /// **'Telnet, sin cifrar'**
  String get telnetUnencrypted;

  /// No description provided for @telnetUnencryptedNote.
  ///
  /// In es, this message translates to:
  /// **'Telnet no cifra nada: lo que escribes, contraseñas incluidas, viaja tal cual por la red. Para los equipos que no admiten SSH.'**
  String get telnetUnencryptedNote;

  /// No description provided for @terminalAlwaysDark.
  ///
  /// In es, this message translates to:
  /// **'Siempre oscuro'**
  String get terminalAlwaysDark;

  /// No description provided for @terminalAsTheme.
  ///
  /// In es, this message translates to:
  /// **'Como el tema'**
  String get terminalAsTheme;

  /// No description provided for @terminalColors.
  ///
  /// In es, this message translates to:
  /// **'Colores del terminal'**
  String get terminalColors;

  /// No description provided for @terminalCursorLine.
  ///
  /// In es, this message translates to:
  /// **'Línea del cursor'**
  String get terminalCursorLine;

  /// No description provided for @terminalFont.
  ///
  /// In es, this message translates to:
  /// **'Fuente del terminal'**
  String get terminalFont;

  /// No description provided for @terminalKeysFirst.
  ///
  /// In es, this message translates to:
  /// **'Las teclas, para el terminal'**
  String get terminalKeysFirst;

  /// No description provided for @terminalKeysFirstHelp.
  ///
  /// In es, this message translates to:
  /// **'En un terminal, Ctrl+Tab, Ctrl+=, Ctrl+−, Ctrl+0, Ctrl+, y Ctrl+Alt+número llegan al programa. Los atajos con Ctrl+Mayús siguen siendo de la ventana.'**
  String get terminalKeysFirstHelp;

  /// No description provided for @terminalMenuHint.
  ///
  /// In es, this message translates to:
  /// **'Arrastra aquí una pestaña o un host para abrirlo en una mitad de este panel.'**
  String get terminalMenuHint;

  /// No description provided for @terminalPadding.
  ///
  /// In es, this message translates to:
  /// **'Margen del terminal'**
  String get terminalPadding;

  /// No description provided for @terminalPaddingHelp.
  ///
  /// In es, this message translates to:
  /// **'Espacio alrededor del texto, en cada panel.'**
  String get terminalPaddingHelp;

  /// No description provided for @terminalScheme.
  ///
  /// In es, this message translates to:
  /// **'Esquema propio'**
  String get terminalScheme;

  /// No description provided for @terminalSchemeApp.
  ///
  /// In es, this message translates to:
  /// **'Los del tema de la app'**
  String get terminalSchemeApp;

  /// No description provided for @terminalSchemeLabel.
  ///
  /// In es, this message translates to:
  /// **'Colores del terminal'**
  String get terminalSchemeLabel;

  /// No description provided for @terminalSchemeNote.
  ///
  /// In es, this message translates to:
  /// **'Otros colores para este host, sea cual sea el tema: para reconocer de un vistazo, por ejemplo, los de producción.'**
  String get terminalSchemeNote;

  /// No description provided for @terminalShortcuts.
  ///
  /// In es, this message translates to:
  /// **'{find} busca en el terminal y su historial. {bigger} y {smaller} cambian el tamaño de la letra de la pestaña, y {reset} lo devuelve. Con {link} pulsado, un clic abre un enlace.'**
  String terminalShortcuts(
    String find,
    String bigger,
    String smaller,
    String reset,
    String link,
  );

  /// No description provided for @termType.
  ///
  /// In es, this message translates to:
  /// **'Tipo de terminal (TERM)'**
  String get termType;

  /// No description provided for @termiusBrings.
  ///
  /// In es, this message translates to:
  /// **'Se trae'**
  String get termiusBrings;

  /// No description provided for @termiusBringsHosts.
  ///
  /// In es, this message translates to:
  /// **'Hosts, también los de Telnet, y grupos anidados, con sus ajustes'**
  String get termiusBringsHosts;

  /// No description provided for @termiusBringsIdentities.
  ///
  /// In es, this message translates to:
  /// **'Identidades: usuario y clave'**
  String get termiusBringsIdentities;

  /// No description provided for @termiusBringsSnippets.
  ///
  /// In es, this message translates to:
  /// **'Snippets, etiquetas y hosts conocidos'**
  String get termiusBringsSnippets;

  /// No description provided for @termiusBringsTunnels.
  ///
  /// In es, this message translates to:
  /// **'Túneles y proxy'**
  String get termiusBringsTunnels;

  /// No description provided for @termiusIntro.
  ///
  /// In es, this message translates to:
  /// **'Termius guarda tus hosts cifrados en este equipo, con la clave en el llavero. Para leerlos, el sistema te va a pedir permiso: con «Permitir» basta para esta vez.'**
  String get termiusIntro;

  /// No description provided for @termiusIntroLinux.
  ///
  /// In es, this message translates to:
  /// **'Termius guarda tus hosts cifrados en este equipo, con la clave en el llavero del sistema. Si el llavero está cerrado, te pedirá su contraseña; si está abierto, la entrega sin preguntar. Vaelik solo la lee si pulsas «Continuar».'**
  String get termiusIntroLinux;

  /// No description provided for @termiusIntroWindows.
  ///
  /// In es, this message translates to:
  /// **'Termius guarda tus hosts cifrados en este equipo, con la clave en el Administrador de credenciales de Windows. Windows la entrega sin preguntar: Vaelik solo la lee si pulsas «Continuar».'**
  String get termiusIntroWindows;

  /// No description provided for @termiusLeaves.
  ///
  /// In es, this message translates to:
  /// **'No se trae'**
  String get termiusLeaves;

  /// No description provided for @termiusLeavesChains.
  ///
  /// In es, this message translates to:
  /// **'Saltos entre hosts: añádelos a mano'**
  String get termiusLeavesChains;

  /// No description provided for @termiusLeavesKeys.
  ///
  /// In es, this message translates to:
  /// **'Claves privadas: se busca la misma en ~/.ssh, o se guarda allí si lo pides'**
  String get termiusLeavesKeys;

  /// No description provided for @termiusLeavesPasswords.
  ///
  /// In es, this message translates to:
  /// **'Contraseñas y frases de paso'**
  String get termiusLeavesPasswords;

  /// No description provided for @termiusLeavesSerial.
  ///
  /// In es, this message translates to:
  /// **'Hosts de puerto serie; los de Mosh entran como SSH'**
  String get termiusLeavesSerial;

  /// No description provided for @termiusReadOnly.
  ///
  /// In es, this message translates to:
  /// **'Es una lectura sin cambios: Termius no se modifica y puede seguir abierto.'**
  String get termiusReadOnly;

  /// No description provided for @termiusTitle.
  ///
  /// In es, this message translates to:
  /// **'Leer los datos de Termius'**
  String get termiusTitle;

  /// No description provided for @termiusUnofficial.
  ///
  /// In es, this message translates to:
  /// **'No es una función de Termius: Vaelik entiende su formato, y una versión nueva de Termius puede cambiarlo. Si algo no se entiende, te decimos qué hosts llegan incompletos y podrás completarlos al volver a importar.'**
  String get termiusUnofficial;

  /// No description provided for @textSize.
  ///
  /// In es, this message translates to:
  /// **'Tamaño del texto'**
  String get textSize;

  /// No description provided for @textSizeHelp.
  ///
  /// In es, this message translates to:
  /// **'De la interfaz, sobre el del sistema. El terminal tiene el suyo.'**
  String get textSizeHelp;

  /// No description provided for @theHost.
  ///
  /// In es, this message translates to:
  /// **'el host'**
  String get theHost;

  /// No description provided for @theLocalNetwork.
  ///
  /// In es, this message translates to:
  /// **'Toda la red local'**
  String get theLocalNetwork;

  /// No description provided for @theServerNetwork.
  ///
  /// In es, this message translates to:
  /// **'La red del servidor'**
  String get theServerNetwork;

  /// No description provided for @theme.
  ///
  /// In es, this message translates to:
  /// **'Tema'**
  String get theme;

  /// No description provided for @themeDark.
  ///
  /// In es, this message translates to:
  /// **'Oscuro'**
  String get themeDark;

  /// No description provided for @themeForDark.
  ///
  /// In es, this message translates to:
  /// **'Tema en oscuro'**
  String get themeForDark;

  /// No description provided for @themeForLight.
  ///
  /// In es, this message translates to:
  /// **'Tema en claro'**
  String get themeForLight;

  /// No description provided for @themeLight.
  ///
  /// In es, this message translates to:
  /// **'Claro'**
  String get themeLight;

  /// No description provided for @themeSlotHiddenDark.
  ///
  /// In es, this message translates to:
  /// **'Se verá cuando el sistema esté en oscuro.'**
  String get themeSlotHiddenDark;

  /// No description provided for @themeSlotHiddenLight.
  ///
  /// In es, this message translates to:
  /// **'Se verá cuando el sistema esté en claro.'**
  String get themeSlotHiddenLight;

  /// No description provided for @themeSystem.
  ///
  /// In es, this message translates to:
  /// **'Seguir al sistema'**
  String get themeSystem;

  /// No description provided for @themeSystemContrast.
  ///
  /// In es, this message translates to:
  /// **'Ahora ves Alto contraste porque lo pide el sistema. Puedes evitarlo más abajo, en Accesibilidad.'**
  String get themeSystemContrast;

  /// No description provided for @themeVariant.
  ///
  /// In es, this message translates to:
  /// **'{name} ({variant})'**
  String themeVariant(String name, String variant);

  /// No description provided for @thisComputer.
  ///
  /// In es, this message translates to:
  /// **'Este equipo'**
  String get thisComputer;

  /// No description provided for @timeLeft.
  ///
  /// In es, this message translates to:
  /// **'quedan {time}'**
  String timeLeft(String time);

  /// No description provided for @tmuxMissing.
  ///
  /// In es, this message translates to:
  /// **'sin tmux'**
  String get tmuxMissing;

  /// No description provided for @tmuxMissingTip.
  ///
  /// In es, this message translates to:
  /// **'tmux no está en este servidor: el terminal no sobrevive a un corte. Instálalo para tener la sesión persistente.'**
  String get tmuxMissingTip;

  /// No description provided for @tmuxTip.
  ///
  /// In es, this message translates to:
  /// **'El terminal está en tmux en el servidor: sigue tras un corte. La rueda recorre su historial; Mayús y arrastrar selecciona texto. Lo que escribes no se guarda en el historial de comandos, y no hay sugerencias ni resaltado.'**
  String get tmuxTip;

  /// No description provided for @tmuxUnknownTip.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido saber si tmux está en este servidor: el terminal no sobrevive a un corte. Al volver a conectar se pregunta otra vez.'**
  String get tmuxUnknownTip;

  /// No description provided for @toStart.
  ///
  /// In es, this message translates to:
  /// **'Para empezar'**
  String get toStart;

  /// No description provided for @todayAt.
  ///
  /// In es, this message translates to:
  /// **'hoy {time}'**
  String todayAt(String time);

  /// No description provided for @toggleSidebar.
  ///
  /// In es, this message translates to:
  /// **'Plegar o abrir la barra lateral'**
  String get toggleSidebar;

  /// No description provided for @touchKeyNow.
  ///
  /// In es, this message translates to:
  /// **'Toca la llave de seguridad…'**
  String get touchKeyNow;

  /// No description provided for @transfers.
  ///
  /// In es, this message translates to:
  /// **'Transferencias'**
  String get transfers;

  /// No description provided for @tookToConnect.
  ///
  /// In es, this message translates to:
  /// **'Tardó en conectar'**
  String get tookToConnect;

  /// No description provided for @trust.
  ///
  /// In es, this message translates to:
  /// **'Confianza'**
  String get trust;

  /// No description provided for @trustAndConnect.
  ///
  /// In es, this message translates to:
  /// **'Confiar y conectar'**
  String get trustAndConnect;

  /// No description provided for @trustCertified.
  ///
  /// In es, this message translates to:
  /// **'certificada por la CA {ca}'**
  String trustCertified(String ca);

  /// No description provided for @trustKnown.
  ///
  /// In es, this message translates to:
  /// **'conocida'**
  String get trustKnown;

  /// No description provided for @trustNew.
  ///
  /// In es, this message translates to:
  /// **'nueva, guardada ahora'**
  String get trustNew;

  /// No description provided for @trustNewKey.
  ///
  /// In es, this message translates to:
  /// **'Confiar en la clave nueva'**
  String get trustNewKey;

  /// No description provided for @trustNewKeyEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Confiar en la clave nueva…'**
  String get trustNewKeyEllipsis;

  /// No description provided for @trustedOn.
  ///
  /// In es, this message translates to:
  /// **'confiada el {date}'**
  String trustedOn(String date);

  /// No description provided for @tryAgain.
  ///
  /// In es, this message translates to:
  /// **'Reintentar'**
  String get tryAgain;

  /// No description provided for @tryAnother.
  ///
  /// In es, this message translates to:
  /// **'Probar otro'**
  String get tryAnother;

  /// No description provided for @tunnelBadAddress.
  ///
  /// In es, this message translates to:
  /// **'Esa dirección no existe en este equipo.'**
  String get tunnelBadAddress;

  /// No description provided for @tunnelClosed.
  ///
  /// In es, this message translates to:
  /// **'Detenido'**
  String get tunnelClosed;

  /// No description provided for @tunnelDeleted.
  ///
  /// In es, this message translates to:
  /// **'Túnel «{name}» eliminado'**
  String tunnelDeleted(String name);

  /// No description provided for @tunnelDidNotOpen.
  ///
  /// In es, this message translates to:
  /// **'No se abrió «{name}» al conectar: {why}'**
  String tunnelDidNotOpen(String name, String why);

  /// No description provided for @tunnelEditorHint.
  ///
  /// In es, this message translates to:
  /// **'Un puerto de este equipo que lleva a un servicio que solo ve el servidor, o al revés.'**
  String get tunnelEditorHint;

  /// No description provided for @tunnelFailed.
  ///
  /// In es, this message translates to:
  /// **'No se abrió'**
  String get tunnelFailed;

  /// No description provided for @tunnelForWhoReaches.
  ///
  /// In es, this message translates to:
  /// **'Para quien llegue a {address}'**
  String tunnelForWhoReaches(String address);

  /// No description provided for @tunnelLost.
  ///
  /// In es, this message translates to:
  /// **'Se cortó'**
  String get tunnelLost;

  /// No description provided for @tunnelLostBody.
  ///
  /// In es, this message translates to:
  /// **'Se perdió la conexión con {host}. Vuelve a abrirlo cuando haya conexión.'**
  String tunnelLostBody(String host);

  /// No description provided for @tunnelNeedsDest.
  ///
  /// In es, this message translates to:
  /// **'Falta el destino o su puerto.'**
  String get tunnelNeedsDest;

  /// No description provided for @tunnelNeedsHost.
  ///
  /// In es, this message translates to:
  /// **'Elige el host por el que va.'**
  String get tunnelNeedsHost;

  /// No description provided for @tunnelNeedsName.
  ///
  /// In es, this message translates to:
  /// **'Ponle un nombre.'**
  String get tunnelNeedsName;

  /// No description provided for @tunnelOpen.
  ///
  /// In es, this message translates to:
  /// **'Abierto'**
  String get tunnelOpen;

  /// No description provided for @tunnelOpenWith.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Abierto · 1 conexión} other{Abierto · {count} conexiones}}'**
  String tunnelOpenWith(int count);

  /// No description provided for @tunnelOpening.
  ///
  /// In es, this message translates to:
  /// **'Abriendo…'**
  String get tunnelOpening;

  /// No description provided for @tunnelOutOfFiles.
  ///
  /// In es, this message translates to:
  /// **'Vaelik no puede tener abiertos más archivos ni conexiones: las que lleguen ahora esperan o se cortan. Cierra algo de lo que tienes abierto.'**
  String get tunnelOutOfFiles;

  /// No description provided for @tunnelPortBusy.
  ///
  /// In es, this message translates to:
  /// **'el puerto {port} de este equipo está ocupado.'**
  String tunnelPortBusy(int port);

  /// No description provided for @tunnelPortNeedsAdmin.
  ///
  /// In es, this message translates to:
  /// **'el puerto {port} necesita permisos de administrador; usa uno por encima de 1023.'**
  String tunnelPortNeedsAdmin(int port);

  /// No description provided for @tunnelPortNotAllowed.
  ///
  /// In es, this message translates to:
  /// **'el sistema no deja usar el puerto {port}: está reservado o lo tiene otro programa. Prueba con otro.'**
  String tunnelPortNotAllowed(int port);

  /// No description provided for @tunnelRefusedHere.
  ///
  /// In es, this message translates to:
  /// **'Este equipo no pudo conectar con {destination}.'**
  String tunnelRefusedHere(String destination);

  /// No description provided for @tunnelRefusedNotAllowed.
  ///
  /// In es, this message translates to:
  /// **'{host} no dejó conectar con {destination} (puede que no lo permita).'**
  String tunnelRefusedNotAllowed(String host, String destination);

  /// No description provided for @tunnelRefusedOther.
  ///
  /// In es, this message translates to:
  /// **'{host} no abrió la conexión con {destination}.'**
  String tunnelRefusedOther(String host, String destination);

  /// No description provided for @tunnelRefusedTimes.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Falló 1 conexión, {when}.} other{Fallaron {count} conexiones; la última, {when}.}}'**
  String tunnelRefusedTimes(int count, String when);

  /// No description provided for @tunnelRefusedUnreachable.
  ///
  /// In es, this message translates to:
  /// **'{host} no pudo conectar con {destination}.'**
  String tunnelRefusedUnreachable(String host, String destination);

  /// No description provided for @tunnelRemotePortBusy.
  ///
  /// In es, this message translates to:
  /// **'{host} no abrió el puerto {port} (en uso o no permitido).'**
  String tunnelRemotePortBusy(int port, String host);

  /// No description provided for @tunnelType.
  ///
  /// In es, this message translates to:
  /// **'Tipo'**
  String get tunnelType;

  /// No description provided for @tunnelVia.
  ///
  /// In es, this message translates to:
  /// **'por {host}'**
  String tunnelVia(String host);

  /// No description provided for @tunnelWaiting.
  ///
  /// In es, this message translates to:
  /// **'Esperando al host'**
  String get tunnelWaiting;

  /// No description provided for @tunnelWaitingBody.
  ///
  /// In es, this message translates to:
  /// **'Se cortó, y entrar en {host} pide algo que solo puedes responder tú. Se abrirá cuando conectes con el host, o ábrelo ahora.'**
  String tunnelWaitingBody(String host);

  /// No description provided for @tunnels.
  ///
  /// In es, this message translates to:
  /// **'Túneles'**
  String get tunnels;

  /// No description provided for @tunnelsCount.
  ///
  /// In es, this message translates to:
  /// **'{total, plural, =1{1 túnel} other{{total} túneles}} · {open, plural, =1{1 abierto} other{{open} abiertos}}'**
  String tunnelsCount(int total, int open);

  /// No description provided for @tunnelsIntro.
  ///
  /// In es, this message translates to:
  /// **'Reenvíos de puertos guardados, cada uno con un host. Se abren a mano o al conectar al host, por la misma conexión que el terminal.'**
  String get tunnelsIntro;

  /// No description provided for @tunnelsKeepConnection.
  ///
  /// In es, this message translates to:
  /// **'Un túnel abierto mantiene la conexión con su host aunque cierres la pestaña. Se cierra al cerrarlo aquí o al salir de Vaelik.'**
  String get tunnelsKeepConnection;

  /// No description provided for @tunnelsOf.
  ///
  /// In es, this message translates to:
  /// **'Túneles de {host}'**
  String tunnelsOf(String host);

  /// No description provided for @tunnelsOpenCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 túnel abierto} other{{count} túneles abiertos}}'**
  String tunnelsOpenCount(int count);

  /// No description provided for @tunnelsStayOpen.
  ///
  /// In es, this message translates to:
  /// **'Siguen abiertos si cierras esta pestaña. Todos en Biblioteca › Túneles.'**
  String get tunnelsStayOpen;

  /// No description provided for @twoNames.
  ///
  /// In es, this message translates to:
  /// **'{a} y {b}'**
  String twoNames(String a, String b);

  /// No description provided for @typeAndFingerprint.
  ///
  /// In es, this message translates to:
  /// **'Tipo y huella'**
  String get typeAndFingerprint;

  /// No description provided for @typeOnly.
  ///
  /// In es, this message translates to:
  /// **'Solo escribe'**
  String get typeOnly;

  /// No description provided for @uiColors.
  ///
  /// In es, this message translates to:
  /// **'Colores de la interfaz'**
  String get uiColors;

  /// No description provided for @uiFont.
  ///
  /// In es, this message translates to:
  /// **'Fuente de la interfaz'**
  String get uiFont;

  /// No description provided for @uncopiedAndMore.
  ///
  /// In es, this message translates to:
  /// **'Y {count} más.'**
  String uncopiedAndMore(int count);

  /// No description provided for @uncopiedHint.
  ///
  /// In es, this message translates to:
  /// **'El resto está copiado. Si arreglas alguno, copia otra vez lo que falte.'**
  String get uncopiedHint;

  /// No description provided for @uncopiedShow.
  ///
  /// In es, this message translates to:
  /// **'Ver cuáles'**
  String get uncopiedShow;

  /// No description provided for @uncopiedTitle.
  ///
  /// In es, this message translates to:
  /// **'Sin copiar de «{name}»'**
  String uncopiedTitle(String name);

  /// No description provided for @undo.
  ///
  /// In es, this message translates to:
  /// **'Deshacer'**
  String get undo;

  /// No description provided for @unknownKeyType.
  ///
  /// In es, this message translates to:
  /// **'Tipo desconocido'**
  String get unknownKeyType;

  /// No description provided for @unreadableItems.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Un elemento lo guardó una versión más nueva de Vaelik: no se ve aquí, pero sigue en tus datos tal cual.} other{{count} elementos los guardó una versión más nueva de Vaelik: no se ven aquí, pero siguen en tus datos tal cual.}}'**
  String unreadableItems(int count);

  /// No description provided for @unsavedEditsBody.
  ///
  /// In es, this message translates to:
  /// **'Al cerrar se borra la copia de este ordenador, y con ella los cambios que el servidor no tiene.'**
  String get unsavedEditsBody;

  /// No description provided for @unsavedEditsKeep.
  ///
  /// In es, this message translates to:
  /// **'Guardar en otra carpeta…'**
  String get unsavedEditsKeep;

  /// No description provided for @unsavedEditsKeepFailed.
  ///
  /// In es, this message translates to:
  /// **'No se han podido guardar: {reason}'**
  String unsavedEditsKeepFailed(String reason);

  /// No description provided for @unsavedEditsTitle.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 archivo tiene cambios sin subir} other{{count} archivos tienen cambios sin subir}}'**
  String unsavedEditsTitle(int count);

  /// No description provided for @unsavedEditsUpload.
  ///
  /// In es, this message translates to:
  /// **'Subir ahora'**
  String get unsavedEditsUpload;

  /// No description provided for @upOneLevel.
  ///
  /// In es, this message translates to:
  /// **'Subir un nivel'**
  String get upOneLevel;

  /// No description provided for @updateWithOpenTabs.
  ///
  /// In es, this message translates to:
  /// **'Cambiar por las pestañas abiertas'**
  String get updateWithOpenTabs;

  /// No description provided for @upload.
  ///
  /// In es, this message translates to:
  /// **'Subida'**
  String get upload;

  /// No description provided for @uploadToArrow.
  ///
  /// In es, this message translates to:
  /// **'Subir a {where} →'**
  String uploadToArrow(String where);

  /// No description provided for @uploadToHost.
  ///
  /// In es, this message translates to:
  /// **'Subir a {host}'**
  String uploadToHost(String host);

  /// No description provided for @useIdentityHint.
  ///
  /// In es, this message translates to:
  /// **'Marca grupos o hosts. Un grupo la pasa a todos sus hosts, también a los que añadas después.'**
  String get useIdentityHint;

  /// No description provided for @useIdentityOn.
  ///
  /// In es, this message translates to:
  /// **'Usar «{name}» en…'**
  String useIdentityOn(String name);

  /// No description provided for @useIdentitySummary.
  ///
  /// In es, this message translates to:
  /// **'{changed, plural, =0{No cambia ningún host} =1{Cambia 1 host} other{Cambian {changed} hosts}} · {using, plural, =0{no la usará ninguno} =1{la usará 1} other{la usarán {using}}}'**
  String useIdentitySummary(int changed, int using);

  /// No description provided for @useOn.
  ///
  /// In es, this message translates to:
  /// **'Usar en…'**
  String get useOn;

  /// No description provided for @usePort.
  ///
  /// In es, this message translates to:
  /// **'Usar el {port}'**
  String usePort(int port);

  /// No description provided for @usedBy.
  ///
  /// In es, this message translates to:
  /// **'La usan'**
  String get usedBy;

  /// No description provided for @usedByNobody.
  ///
  /// In es, this message translates to:
  /// **'Nadie la usa todavía'**
  String get usedByNobody;

  /// No description provided for @usedNotSaved.
  ///
  /// In es, this message translates to:
  /// **'ya te conectaste, sin guardar · {ago}'**
  String usedNotSaved(String ago);

  /// No description provided for @user.
  ///
  /// In es, this message translates to:
  /// **'Usuario'**
  String get user;

  /// No description provided for @usualKeys.
  ///
  /// In es, this message translates to:
  /// **'las habituales'**
  String get usualKeys;

  /// No description provided for @variantDark.
  ///
  /// In es, this message translates to:
  /// **'oscuro'**
  String get variantDark;

  /// No description provided for @variantLight.
  ///
  /// In es, this message translates to:
  /// **'claro'**
  String get variantLight;

  /// No description provided for @verificationTitle.
  ///
  /// In es, this message translates to:
  /// **'Verificación'**
  String get verificationTitle;

  /// No description provided for @verifyRequired.
  ///
  /// In es, this message translates to:
  /// **'Pedir el PIN cada vez que se use'**
  String get verifyRequired;

  /// No description provided for @verifyRequiredNote.
  ///
  /// In es, this message translates to:
  /// **'Lo exigirá la propia llave. Las claves que hiciste así con la versión 0.4.0-beta.7 o una anterior solo lo llevan escrito en su archivo: hazlas de nuevo.'**
  String get verifyRequiredNote;

  /// No description provided for @via.
  ///
  /// In es, this message translates to:
  /// **'vía {hops}'**
  String via(String hops);

  /// No description provided for @waitingAnswer.
  ///
  /// In es, this message translates to:
  /// **'Esperando respuesta…'**
  String get waitingAnswer;

  /// No description provided for @waitingForYou.
  ///
  /// In es, this message translates to:
  /// **'Espera tu respuesta'**
  String get waitingForYou;

  /// No description provided for @warnAgentForward.
  ///
  /// In es, this message translates to:
  /// **'{host} reenviaba el agente SSH, con el que ese servidor puede usar tus claves mientras estás conectado; no se ha traído, para no hacerlo porque lo diga el archivo de otro programa.'**
  String warnAgentForward(String host);

  /// No description provided for @warnBadValue.
  ///
  /// In es, this message translates to:
  /// **'Valor no válido en {subject}{at}: {detail}.'**
  String warnBadValue(String subject, String at, String detail);

  /// No description provided for @warnBrokenTunnel.
  ///
  /// In es, this message translates to:
  /// **'El túnel {tunnel} no se ha traído: le falta el destino o el puerto, o no se ha podido leer entero.'**
  String warnBrokenTunnel(String tunnel);

  /// No description provided for @warnDenied.
  ///
  /// In es, this message translates to:
  /// **'No hay permiso para leer {file}.'**
  String warnDenied(String file);

  /// No description provided for @warnFeature.
  ///
  /// In es, this message translates to:
  /// **'{host}: no se ha traído {feature}.'**
  String warnFeature(String host, String feature);

  /// No description provided for @warnFeatureGeneral.
  ///
  /// In es, this message translates to:
  /// **'No se ha traído {feature}.'**
  String warnFeatureGeneral(String feature);

  /// No description provided for @warnGroupCycle.
  ///
  /// In es, this message translates to:
  /// **'El grupo {group} estaba dentro de sí mismo: queda en el primer nivel.'**
  String warnGroupCycle(String group);

  /// No description provided for @warnHostChain.
  ///
  /// In es, this message translates to:
  /// **'Los saltos entre hosts de Termius no se han traído: añádelos a mano en cada host.'**
  String get warnHostChain;

  /// No description provided for @warnIncludeTooDeep.
  ///
  /// In es, this message translates to:
  /// **'Include anidado demasiado hondo, en bucle o con demasiados archivos{at}.'**
  String warnIncludeTooDeep(String at);

  /// No description provided for @warnIncomplete.
  ///
  /// In es, this message translates to:
  /// **'{host}: parte de sus datos no se ha podido leer y llega incompleto. Revisa su puerto, usuario y clave.'**
  String warnIncomplete(String host);

  /// No description provided for @warnJumpItself.
  ///
  /// In es, this message translates to:
  /// **'{alias} salta a través de sí mismo: se guarda sin ese salto.'**
  String warnJumpItself(String alias);

  /// No description provided for @warnJumpLossy.
  ///
  /// In es, this message translates to:
  /// **'{alias} salta por {jump}, que no es un host importado: se guarda como dirección, sin sus claves ni su ruta.'**
  String warnJumpLossy(String alias, String jump);

  /// No description provided for @warnMatch.
  ///
  /// In es, this message translates to:
  /// **'Bloque Match{at}: Vaelik no lo evalúa y sus líneas se han saltado.'**
  String warnMatch(String at);

  /// No description provided for @warnMosh.
  ///
  /// In es, this message translates to:
  /// **'{host} usaba Mosh: se conectará por SSH.'**
  String warnMosh(String host);

  /// No description provided for @warnOpenTunnel.
  ///
  /// In es, this message translates to:
  /// **'El túnel {tunnel} escuchaba en {address}, abierto a otros equipos; llega cerrado a la red, para no abrirlo porque lo diga el archivo de otro programa. Si confías en él, ábrelo en «Quién puede usarlo».'**
  String warnOpenTunnel(String tunnel, String address);

  /// No description provided for @warnPartlyUnreadable.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{Un elemento de los datos no se ha podido leer.} other{{count} elementos de los datos no se han podido leer.}}'**
  String warnPartlyUnreadable(int count);

  /// No description provided for @warnProxyCommand.
  ///
  /// In es, this message translates to:
  /// **'{host} usaba un ProxyCommand, que ejecuta un programa en este equipo; no se ha importado para no ejecutar lo que dice el archivo de otro programa. Si confías en él, ponlo en el host a mano: {command}'**
  String warnProxyCommand(String host, String command);

  /// No description provided for @warnShared.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 elemento compartido de un equipo no se puede leer en este ordenador.} other{{count} elementos compartidos de un equipo no se pueden leer en este ordenador.}}'**
  String warnShared(int count);

  /// No description provided for @warnStartupCommand.
  ///
  /// In es, this message translates to:
  /// **'{host} ejecutaba un comando al conectar; Vaelik aún no lo hace solo.'**
  String warnStartupCommand(String host);

  /// No description provided for @warnStricter.
  ///
  /// In es, this message translates to:
  /// **'StrictHostKeyChecking no{at}: se importa como «aceptar nuevas»; una clave que cambia nunca se acepta sin preguntar.'**
  String warnStricter(String at);

  /// No description provided for @warnTunnelAutostart.
  ///
  /// In es, this message translates to:
  /// **'El túnel {tunnel} se iniciaba automáticamente. Queda detenido hasta que lo inicies. Revisa su dirección y destino antes de activar el inicio automático.'**
  String warnTunnelAutostart(String tunnel);

  /// No description provided for @warnUnreadable.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido leer {file}.'**
  String warnUnreadable(String file);

  /// No description provided for @warnUnsupported.
  ///
  /// In es, this message translates to:
  /// **'{subject}: no se importa{at}.'**
  String warnUnsupported(String subject, String at);

  /// No description provided for @warnValue.
  ///
  /// In es, this message translates to:
  /// **'{host}: no se ha traído {field}, porque «{value}» no es un valor válido.'**
  String warnValue(String host, String field, String value);

  /// No description provided for @warnFolderLeftOut.
  ///
  /// In es, this message translates to:
  /// **'La carpeta «{folder}» se ha dejado fuera: su nombre es muy largo o está dentro de demasiadas. Lo que tenía queda en la de encima.'**
  String warnFolderLeftOut(String folder);

  /// No description provided for @valueAddress.
  ///
  /// In es, this message translates to:
  /// **'la dirección'**
  String get valueAddress;

  /// No description provided for @valueDataBits.
  ///
  /// In es, this message translates to:
  /// **'el número de bits de datos'**
  String get valueDataBits;

  /// No description provided for @valueFlowControl.
  ///
  /// In es, this message translates to:
  /// **'el control de flujo'**
  String get valueFlowControl;

  /// No description provided for @valueForwarding.
  ///
  /// In es, this message translates to:
  /// **'un reenvío de puertos'**
  String get valueForwarding;

  /// No description provided for @valueParity.
  ///
  /// In es, this message translates to:
  /// **'la paridad'**
  String get valueParity;

  /// No description provided for @valuePort.
  ///
  /// In es, this message translates to:
  /// **'el puerto'**
  String get valuePort;

  /// No description provided for @valueSpeed.
  ///
  /// In es, this message translates to:
  /// **'la velocidad'**
  String get valueSpeed;

  /// No description provided for @valueStopBits.
  ///
  /// In es, this message translates to:
  /// **'el número de bits de parada'**
  String get valueStopBits;

  /// No description provided for @welcomeNoConfig.
  ///
  /// In es, this message translates to:
  /// **'No hemos encontrado hosts en ~/.ssh/config. Podrás añadirlos a mano en un momento.'**
  String get welcomeNoConfig;

  /// No description provided for @welcomeTitle.
  ///
  /// In es, this message translates to:
  /// **'Te damos la bienvenida a Vaelik'**
  String get welcomeTitle;

  /// No description provided for @whatsNew.
  ///
  /// In es, this message translates to:
  /// **'Qué hay de nuevo'**
  String get whatsNew;

  /// No description provided for @whatsNewAll.
  ///
  /// In es, this message translates to:
  /// **'Ver también lo anterior'**
  String get whatsNewAll;

  /// No description provided for @whatsNewIntro.
  ///
  /// In es, this message translates to:
  /// **'Lo nuevo de Vaelik. Está también en Ajustes › General.'**
  String get whatsNewIntro;

  /// No description provided for @whatsNewReport.
  ///
  /// In es, this message translates to:
  /// **'¿Algo no va? Ajustes › General › Informar de un problema copia lo que hace falta para contarlo.'**
  String get whatsNewReport;

  /// No description provided for @whereItIs.
  ///
  /// In es, this message translates to:
  /// **'Dónde está'**
  String get whereItIs;

  /// No description provided for @whoCanUse.
  ///
  /// In es, this message translates to:
  /// **'Quién puede usarlo'**
  String get whoCanUse;

  /// No description provided for @withCertificate.
  ///
  /// In es, this message translates to:
  /// **'con certificado'**
  String get withCertificate;

  /// No description provided for @withEnter.
  ///
  /// In es, this message translates to:
  /// **'Intro al final'**
  String get withEnter;

  /// No description provided for @withPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Con frase de paso'**
  String get withPassphrase;

  /// No description provided for @withoutPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Sin frase de paso'**
  String get withoutPassphrase;

  /// No description provided for @workspaceNameTaken.
  ///
  /// In es, this message translates to:
  /// **'Ya hay un espacio de trabajo con ese nombre.'**
  String get workspaceNameTaken;

  /// No description provided for @workspaceNumbered.
  ///
  /// In es, this message translates to:
  /// **'Espacio {number}'**
  String workspaceNumbered(int number);

  /// No description provided for @workspaceSaved.
  ///
  /// In es, this message translates to:
  /// **'«{name}» guardado.'**
  String workspaceSaved(String name);

  /// No description provided for @workspaceSessions.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 sesión} other{{count} sesiones}}'**
  String workspaceSessions(int count);

  /// No description provided for @workspaceTabs.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 pestaña} other{{count} pestañas}}'**
  String workspaceTabs(int count);

  /// No description provided for @workspaceUpdated.
  ///
  /// In es, this message translates to:
  /// **'«{name}» tiene ahora las pestañas abiertas.'**
  String workspaceUpdated(String name);

  /// No description provided for @workspaces.
  ///
  /// In es, this message translates to:
  /// **'Espacios de trabajo'**
  String get workspaces;

  /// No description provided for @workspacesIntro.
  ///
  /// In es, this message translates to:
  /// **'Pestañas y paneles guardados con un nombre, para abrirlos otra vez juntos. Se guarda a qué se conecta cada panel, nunca lo que mostraba.'**
  String get workspacesIntro;

  /// No description provided for @wrongAnswer.
  ///
  /// In es, this message translates to:
  /// **'Respuesta incorrecta.'**
  String get wrongAnswer;

  /// No description provided for @wrongPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Frase incorrecta.'**
  String get wrongPassphrase;

  /// No description provided for @wrongPassword.
  ///
  /// In es, this message translates to:
  /// **'Contraseña incorrecta.'**
  String get wrongPassword;

  /// No description provided for @wrongPin.
  ///
  /// In es, this message translates to:
  /// **'El PIN no es el de la llave.'**
  String get wrongPin;

  /// No description provided for @yes.
  ///
  /// In es, this message translates to:
  /// **'Sí'**
  String get yes;

  /// No description provided for @yesterdayAt.
  ///
  /// In es, this message translates to:
  /// **'ayer {time}'**
  String yesterdayAt(String time);

  /// No description provided for @historyReviewTitle.
  ///
  /// In es, this message translates to:
  /// **'Revisar comando del historial'**
  String get historyReviewTitle;

  /// No description provided for @historyReviewFrom.
  ///
  /// In es, this message translates to:
  /// **'Historial de {place}'**
  String historyReviewFrom(String place);

  /// No description provided for @historyReviewTo.
  ///
  /// In es, this message translates to:
  /// **'Enviar a:'**
  String get historyReviewTo;

  /// No description provided for @historyOriginOwn.
  ///
  /// In es, this message translates to:
  /// **'Escrito en este dispositivo.'**
  String get historyOriginOwn;

  /// No description provided for @historyOriginScreen.
  ///
  /// In es, this message translates to:
  /// **'Reconstruido de la salida del terminal; puede incluir texto del servidor.'**
  String get historyOriginScreen;

  /// No description provided for @historyOriginUnknown.
  ///
  /// In es, this message translates to:
  /// **'Se desconoce el origen de esta entrada antigua del historial.'**
  String get historyOriginUnknown;

  /// No description provided for @vaultSecurity.
  ///
  /// In es, this message translates to:
  /// **'Seguridad'**
  String get vaultSecurity;

  /// No description provided for @vaultLocked.
  ///
  /// In es, this message translates to:
  /// **'Vault bloqueado'**
  String get vaultLocked;

  /// No description provided for @vaultPassword.
  ///
  /// In es, this message translates to:
  /// **'Contraseña maestra'**
  String get vaultPassword;

  /// No description provided for @vaultUnlock.
  ///
  /// In es, this message translates to:
  /// **'Desbloquear'**
  String get vaultUnlock;

  /// No description provided for @vaultLock.
  ///
  /// In es, this message translates to:
  /// **'Bloquear ahora'**
  String get vaultLock;

  /// No description provided for @vaultBusy.
  ///
  /// In es, this message translates to:
  /// **'Autenticando…'**
  String get vaultBusy;

  /// No description provided for @vaultPasswordHint.
  ///
  /// In es, this message translates to:
  /// **'Usa al menos 12 caracteres y una contraseña única.'**
  String get vaultPasswordHint;

  /// No description provided for @vaultEnable.
  ///
  /// In es, this message translates to:
  /// **'Cifrar este vault'**
  String get vaultEnable;

  /// No description provided for @vaultLegacy.
  ///
  /// In es, this message translates to:
  /// **'Este vault está sin cifrar. Puedes protegerlo con una contraseña maestra y un kit de recuperación.'**
  String get vaultLegacy;

  /// No description provided for @vaultRecovery.
  ///
  /// In es, this message translates to:
  /// **'Usar kit de recuperación'**
  String get vaultRecovery;

  /// No description provided for @vaultKit.
  ///
  /// In es, this message translates to:
  /// **'Kit de recuperación'**
  String get vaultKit;

  /// No description provided for @vaultKitWarning.
  ///
  /// In es, this message translates to:
  /// **'Guarda este kit fuera de Vaelik. Quien lo tenga puede abrir esta copia del vault. Si pierdes la contraseña, el kit y todos tus dispositivos, no podremos recuperar tus datos.'**
  String get vaultKitWarning;

  /// No description provided for @vaultSaved.
  ///
  /// In es, this message translates to:
  /// **'He guardado el kit en un lugar seguro'**
  String get vaultSaved;

  /// No description provided for @vaultGroup3.
  ///
  /// In es, this message translates to:
  /// **'Grupo 3 del kit'**
  String get vaultGroup3;

  /// No description provided for @vaultGroup12.
  ///
  /// In es, this message translates to:
  /// **'Grupo 12 del kit'**
  String get vaultGroup12;

  /// No description provided for @vaultConfirmKit.
  ///
  /// In es, this message translates to:
  /// **'Confirmar kit y cifrar'**
  String get vaultConfirmKit;

  /// No description provided for @vaultConfirmPassword.
  ///
  /// In es, this message translates to:
  /// **'Repetir contraseña'**
  String get vaultConfirmPassword;

  /// No description provided for @vaultMismatch.
  ///
  /// In es, this message translates to:
  /// **'Las contraseñas no coinciden.'**
  String get vaultMismatch;

  /// No description provided for @vaultNativeError.
  ///
  /// In es, this message translates to:
  /// **'La protección del sistema no está disponible o se ha cancelado. Puedes seguir usando la contraseña.'**
  String get vaultNativeError;

  /// No description provided for @vaultTouchId.
  ///
  /// In es, this message translates to:
  /// **'Touch ID'**
  String get vaultTouchId;

  /// No description provided for @vaultHello.
  ///
  /// In es, this message translates to:
  /// **'Windows Hello'**
  String get vaultHello;

  /// No description provided for @vaultKeyring.
  ///
  /// In es, this message translates to:
  /// **'Llavero de la sesión'**
  String get vaultKeyring;

  /// No description provided for @vaultNativeExplain.
  ///
  /// In es, this message translates to:
  /// **'Opcional y apagado por defecto. El sistema protege una clave local para abrir este vault; la contraseña no se guarda. Al cambiar la biometría puede ser necesario volver a configurarlo.'**
  String get vaultNativeExplain;

  /// No description provided for @vaultLinuxWarning.
  ///
  /// In es, this message translates to:
  /// **'En Linux, el llavero puede liberar la clave con la sesión abierta sin pedir otra autenticación. Actívalo solo si aceptas esa protección.'**
  String get vaultLinuxWarning;

  /// No description provided for @vaultLinuxAccept.
  ///
  /// In es, this message translates to:
  /// **'Acepto usar la protección de mi sesión'**
  String get vaultLinuxAccept;

  /// No description provided for @vaultNativeEnable.
  ///
  /// In es, this message translates to:
  /// **'Activar desbloqueo del sistema'**
  String get vaultNativeEnable;

  /// No description provided for @vaultAutoLock.
  ///
  /// In es, this message translates to:
  /// **'Bloqueo automático por inactividad'**
  String get vaultAutoLock;

  /// No description provided for @vaultNever.
  ///
  /// In es, this message translates to:
  /// **'Nunca'**
  String get vaultNever;

  /// No description provided for @vaultSessions.
  ///
  /// In es, this message translates to:
  /// **'Las sesiones siguen conectadas. Su contenido y entrada permanecen bloqueados hasta desbloquear.'**
  String get vaultSessions;

  /// No description provided for @vaultPaused.
  ///
  /// In es, this message translates to:
  /// **'La configuración se interrumpió. El vault anterior sigue sin cifrar.'**
  String get vaultPaused;

  /// No description provided for @vaultResume.
  ///
  /// In es, this message translates to:
  /// **'Volver a la configuración'**
  String get vaultResume;

  /// No description provided for @vaultStrength.
  ///
  /// In es, this message translates to:
  /// **'Robustez de la contraseña'**
  String get vaultStrength;

  /// No description provided for @vaultCancel.
  ///
  /// In es, this message translates to:
  /// **'Cancelar'**
  String get vaultCancel;

  /// No description provided for @vaultKitContinue.
  ///
  /// In es, this message translates to:
  /// **'Ya lo he guardado'**
  String get vaultKitContinue;

  /// No description provided for @vaultScope.
  ///
  /// In es, this message translates to:
  /// **'El vault cifrado protege los ítems, los secretos guardados y el historial, los recientes y los registros de Vaelik. Los archivos SSH externos solo se copian al vault cuando lo solicitas.'**
  String get vaultScope;

  /// No description provided for @vaultCloseSessions.
  ///
  /// In es, this message translates to:
  /// **'Antes de activar el cifrado, cierra las sesiones abiertas.'**
  String get vaultCloseSessions;

  /// No description provided for @vaultCompatibility.
  ///
  /// In es, this message translates to:
  /// **'Después de cifrar, las versiones antiguas no podrán abrir este vault. Conserva el kit; no se crea una copia nueva en claro.'**
  String get vaultCompatibility;

  /// No description provided for @vaultChangePassword.
  ///
  /// In es, this message translates to:
  /// **'Cambiar la contraseña'**
  String get vaultChangePassword;

  /// No description provided for @vaultRegenerateKit.
  ///
  /// In es, this message translates to:
  /// **'Regenerar el kit de recuperación'**
  String get vaultRegenerateKit;

  /// No description provided for @vaultCurrentPassword.
  ///
  /// In es, this message translates to:
  /// **'Contraseña actual'**
  String get vaultCurrentPassword;

  /// No description provided for @vaultNewPassword.
  ///
  /// In es, this message translates to:
  /// **'Contraseña nueva'**
  String get vaultNewPassword;

  /// No description provided for @vaultChangeExplain.
  ///
  /// In es, this message translates to:
  /// **'Autoriza el cambio con la contraseña actual o el kit. Se conservan los datos y el kit; tendrás que volver a activar el desbloqueo nativo.'**
  String get vaultChangeExplain;

  /// No description provided for @vaultPasswordChanged.
  ///
  /// In es, this message translates to:
  /// **'Contraseña cambiada. El kit sigue siendo válido.'**
  String get vaultPasswordChanged;

  /// No description provided for @vaultRotateWarning.
  ///
  /// In es, this message translates to:
  /// **'La contraseña actual es necesaria. El kit anterior seguirá funcionando hasta confirmar el nuevo. Guarda la nueva hoja antes de confirmar.'**
  String get vaultRotateWarning;

  /// No description provided for @vaultKitCopies.
  ///
  /// In es, this message translates to:
  /// **'El kit no contiene tus datos. Conserva una copia cifrada del vault. La regeneración no invalida los kits de copias antiguas.'**
  String get vaultKitCopies;

  /// No description provided for @vaultSavePdf.
  ///
  /// In es, this message translates to:
  /// **'Guardar PDF para imprimir…'**
  String get vaultSavePdf;

  /// No description provided for @vaultPdfError.
  ///
  /// In es, this message translates to:
  /// **'No se guardó el PDF. Elige un archivo .pdf nuevo y una carpeta con permiso de escritura.'**
  String get vaultPdfError;

  /// No description provided for @vaultQrLabel.
  ///
  /// In es, this message translates to:
  /// **'QR del kit de recuperación. Contiene el mismo secreto que el texto.'**
  String get vaultQrLabel;

  /// No description provided for @vaultUseKit.
  ///
  /// In es, this message translates to:
  /// **'Usar el kit de recuperación'**
  String get vaultUseKit;

  /// No description provided for @vaultConfirmReplacement.
  ///
  /// In es, this message translates to:
  /// **'Activar el nuevo kit'**
  String get vaultConfirmReplacement;

  /// No description provided for @vaultStoreKey.
  ///
  /// In es, this message translates to:
  /// **'Guardar en el vault'**
  String get vaultStoreKey;

  /// No description provided for @vaultStoredKey.
  ///
  /// In es, this message translates to:
  /// **'Clave privada en el vault'**
  String get vaultStoredKey;

  /// No description provided for @storedKeyAdded.
  ///
  /// In es, this message translates to:
  /// **'«{name}» guardada.'**
  String storedKeyAdded(String name);

  /// No description provided for @storedKeyDamagedWarning.
  ///
  /// In es, this message translates to:
  /// **'Una clave de esta identidad está dañada en el vault. {count, plural, =0{Quítala o elige una distinta antes de usarla.} =1{El host que la usa no podrá entrar hasta que la quites o elijas una distinta.} other{Los {count} hosts que la usan no podrán entrar hasta que la quites o elijas una distinta.}}'**
  String storedKeyDamagedWarning(int count);

  /// No description provided for @storedKeyMissing.
  ///
  /// In es, this message translates to:
  /// **'Ya no está en el vault'**
  String get storedKeyMissing;

  /// No description provided for @storedKeyMissingWarning.
  ///
  /// In es, this message translates to:
  /// **'Una clave de esta identidad ya no está en el vault. {count, plural, =0{Crea otra o elige una distinta antes de usarla.} =1{El host que la usa no podrá entrar con ella: crea otra o elige una distinta.} other{Los {count} hosts que la usan no podrán entrar con ella: crea otra o elige una distinta.}}'**
  String storedKeyMissingWarning(int count);

  /// No description provided for @storedKeyNameInvalid.
  ///
  /// In es, this message translates to:
  /// **'Ese nombre no vale: no puede estar vacío ni ser tan largo.'**
  String get storedKeyNameInvalid;

  /// No description provided for @storedKeyNameTaken.
  ///
  /// In es, this message translates to:
  /// **'Ya hay una clave guardada que se llama {name}. Elige otro nombre.'**
  String storedKeyNameTaken(String name);

  /// No description provided for @vaultRememberCredential.
  ///
  /// In es, this message translates to:
  /// **'Guardar en el vault después de verificar'**
  String get vaultRememberCredential;

  /// No description provided for @vaultImportPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso del archivo, si hace falta para importarlo'**
  String get vaultImportPassphrase;

  /// No description provided for @vaultMoveKeyExplain.
  ///
  /// In es, this message translates to:
  /// **'Se guardará una copia cifrada y se actualizarán las referencias directas de hosts, grupos e identidades. El archivo original se conserva salvo que elijas eliminarlo.'**
  String get vaultMoveKeyExplain;

  /// No description provided for @vaultRemoveSource.
  ///
  /// In es, this message translates to:
  /// **'Eliminar el archivo privado original después de verificar la copia'**
  String get vaultRemoveSource;

  /// No description provided for @vaultExportKeyWarning.
  ///
  /// In es, this message translates to:
  /// **'Se creará un archivo de clave privada fuera del vault. Protégelo; ya no dependerá del bloqueo de Vaelik.'**
  String get vaultExportKeyWarning;

  /// No description provided for @vaultSavedCredentials.
  ///
  /// In es, this message translates to:
  /// **'Credenciales guardadas'**
  String get vaultSavedCredentials;

  /// No description provided for @vaultCredentialExplain.
  ///
  /// In es, this message translates to:
  /// **'Solo se guardan cuando lo solicitas y la autenticación las verifica. Las contraseñas se vinculan al servidor, puerto, usuario y clave de host. PIN, 2FA y contraseñas de proxy no se guardan.'**
  String get vaultCredentialExplain;

  /// No description provided for @vaultCredentialPassword.
  ///
  /// In es, this message translates to:
  /// **'Contraseña SSH'**
  String get vaultCredentialPassword;

  /// No description provided for @vaultCredentialPassphrase.
  ///
  /// In es, this message translates to:
  /// **'Frase de paso de una clave'**
  String get vaultCredentialPassphrase;

  /// No description provided for @vaultCredentialsEmpty.
  ///
  /// In es, this message translates to:
  /// **'Todavía no hay credenciales guardadas.'**
  String get vaultCredentialsEmpty;

  /// No description provided for @vaultShowPassword.
  ///
  /// In es, this message translates to:
  /// **'Mostrar contraseña'**
  String get vaultShowPassword;

  /// No description provided for @vaultHidePassword.
  ///
  /// In es, this message translates to:
  /// **'Ocultar contraseña'**
  String get vaultHidePassword;

  /// No description provided for @logsEncrypted.
  ///
  /// In es, this message translates to:
  /// **'Los metadatos y las grabaciones se guardan cifrados. Cada sesión tiene su propia clave y puede seguir grabándose con el vault bloqueado. Las exportaciones que elijas guardar fuera quedan en claro.'**
  String get logsEncrypted;

  /// No description provided for @vaultLocalDataError.
  ///
  /// In es, this message translates to:
  /// **'No se pudo completar la protección de los datos locales. El vault sigue bloqueado y no se ha borrado. Comprueba el espacio y los permisos; si hay archivos dañados, restáuralos desde una copia y vuelve a intentarlo.'**
  String get vaultLocalDataError;

  /// No description provided for @backupTitle.
  ///
  /// In es, this message translates to:
  /// **'Copias de seguridad del vault'**
  String get backupTitle;

  /// No description provided for @backupScope.
  ///
  /// In es, this message translates to:
  /// **'Incluye los elementos del vault, las claves privadas y las credenciales guardadas. Los archivos por ruta, ajustes, historial, recientes y grabaciones son locales y no se incluyen.'**
  String get backupScope;

  /// No description provided for @backupUnlockFirst.
  ///
  /// In es, this message translates to:
  /// **'Primero activa el cifrado y desbloquea el vault.'**
  String get backupUnlockFirst;

  /// No description provided for @backupExportEncrypted.
  ///
  /// In es, this message translates to:
  /// **'Exportar .vaelik'**
  String get backupExportEncrypted;

  /// No description provided for @backupExportJson.
  ///
  /// In es, this message translates to:
  /// **'Exportar JSON en claro'**
  String get backupExportJson;

  /// No description provided for @backupRestore.
  ///
  /// In es, this message translates to:
  /// **'Restaurar copia'**
  String get backupRestore;

  /// No description provided for @backupPlaintextWarning.
  ///
  /// In es, this message translates to:
  /// **'El JSON no está cifrado. Quien lo lea puede obtener claves privadas, contraseñas y los demás datos del vault. Guárdalo en un lugar seguro y bórralo cuando ya no lo necesites.'**
  String get backupPlaintextWarning;

  /// No description provided for @backupAcknowledge.
  ///
  /// In es, this message translates to:
  /// **'Entiendo que este archivo deja expuestos los datos del vault.'**
  String get backupAcknowledge;

  /// No description provided for @backupRestoreExplain.
  ///
  /// In es, this message translates to:
  /// **'El vault seguirá usando su propia contraseña y su kit de recuperación.'**
  String get backupRestoreExplain;

  /// No description provided for @backupUseKit.
  ///
  /// In es, this message translates to:
  /// **'Abrirla con su kit de recuperación'**
  String get backupUseKit;

  /// No description provided for @backupCredentialExplain.
  ///
  /// In es, this message translates to:
  /// **'Escribe la contraseña que tenía el vault cuando hiciste la copia, o usa su kit.'**
  String get backupCredentialExplain;

  /// No description provided for @backupPreview.
  ///
  /// In es, this message translates to:
  /// **'Comprobar copia'**
  String get backupPreview;

  /// No description provided for @backupNeedsEmpty.
  ///
  /// In es, this message translates to:
  /// **'Este vault no está vacío. Empieza con un vault nuevo para restaurar en él la copia: el de ahora se aparta entero, sin borrar nada.'**
  String get backupNeedsEmpty;

  /// No description provided for @backupConfirmRestore.
  ///
  /// In es, this message translates to:
  /// **'Restaurar los datos comprobados en este vault vacío.'**
  String get backupConfirmRestore;

  /// No description provided for @backupFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido completar: {why}. Lo que ya tenías sigue igual.'**
  String backupFailed(String why);

  /// No description provided for @backupExported.
  ///
  /// In es, this message translates to:
  /// **'Copia guardada. Conserva su contraseña o kit de recuperación por separado.'**
  String get backupExported;

  /// No description provided for @backupRestored.
  ///
  /// In es, this message translates to:
  /// **'Vault restaurado. Comprueba los hosts y claves antes de conectar.'**
  String get backupRestored;

  /// No description provided for @backupSave.
  ///
  /// In es, this message translates to:
  /// **'Guardar copia'**
  String get backupSave;

  /// No description provided for @backupSummary.
  ///
  /// In es, this message translates to:
  /// **'{items} elementos, {secrets} secretos guardados, {unreadable} elementos conservados para una versión posterior.'**
  String backupSummary(int items, int secrets, int unreadable);

  /// No description provided for @backupStrength.
  ///
  /// In es, this message translates to:
  /// **'Esta copia lleva lo necesario para probar contraseñas sin conexión: es tan fuerte como tu contraseña maestra. Si vas a subirla a la nube o a enviarla, haz que solo se abra con el kit.'**
  String get backupStrength;

  /// No description provided for @backupKitOnly.
  ///
  /// In es, this message translates to:
  /// **'Que solo se abra con el kit de recuperación'**
  String get backupKitOnly;

  /// No description provided for @backupKitOnlyExplain.
  ///
  /// In es, this message translates to:
  /// **'Nadie podrá probar contraseñas con ella. Sin el kit no se abre.'**
  String get backupKitOnlyExplain;

  /// No description provided for @backupExportedKitOnly.
  ///
  /// In es, this message translates to:
  /// **'Copia guardada. Solo se abre con el kit de recuperación: consérvalo aparte.'**
  String get backupExportedKitOnly;

  /// No description provided for @backupOnlyKitOpens.
  ///
  /// In es, this message translates to:
  /// **'Esta copia solo se abre con el kit de recuperación que tenía su vault.'**
  String get backupOnlyKitOpens;

  /// No description provided for @backupJsonOpens.
  ///
  /// In es, this message translates to:
  /// **'Es una copia en claro: no necesita contraseña ni kit.'**
  String get backupJsonOpens;

  /// No description provided for @backupExists.
  ///
  /// In es, this message translates to:
  /// **'Ya hay un archivo con ese nombre y no se ha reemplazado. Elige otro nombre.'**
  String get backupExists;

  /// No description provided for @restoreCopy.
  ///
  /// In es, this message translates to:
  /// **'Restaurar una copia de Vaelik…'**
  String get restoreCopy;

  /// No description provided for @restoreCopySetup.
  ///
  /// In es, this message translates to:
  /// **'Primero pondrás una contraseña a este vault y guardarás su kit. Después elegirás la copia.'**
  String get restoreCopySetup;

  /// No description provided for @vaultKeysStay.
  ///
  /// In es, this message translates to:
  /// **'Esto no cambia las claves del vault: una copia antigua se sigue abriendo con la contraseña o el kit de entonces. Si crees que alguien los conoce, empieza con un vault nuevo en Ajustes → Seguridad.'**
  String get vaultKeysStay;

  /// No description provided for @startOver.
  ///
  /// In es, this message translates to:
  /// **'Empezar con un vault nuevo…'**
  String get startOver;

  /// No description provided for @startOverTitle.
  ///
  /// In es, this message translates to:
  /// **'Empezar con un vault nuevo'**
  String get startOverTitle;

  /// No description provided for @startOverWhy.
  ///
  /// In es, this message translates to:
  /// **'Una copia solo se restaura en un vault vacío, y este tiene datos. Un vault nuevo tiene también claves nuevas: es lo que hace falta si crees que alguien ha podido leer este.'**
  String get startOverWhy;

  /// No description provided for @startOverBody.
  ///
  /// In es, this message translates to:
  /// **'Cuando vuelvas a abrir Vaelik, este vault se apartará entero en una carpeta, con su historial, sus recientes y sus registros. No se borra nada. Después crearás uno vacío, con su contraseña y su kit, y podrás restaurar en él una copia.'**
  String get startOverBody;

  /// No description provided for @startOverExposed.
  ///
  /// In es, this message translates to:
  /// **'Las copias antiguas se siguen abriendo con la contraseña y el kit que tenían. Si alguien ha podido leer el vault, cambia también las claves SSH y las contraseñas que guardaba.'**
  String get startOverExposed;

  /// No description provided for @startOverSaveCopy.
  ///
  /// In es, this message translates to:
  /// **'Guardar una copia…'**
  String get startOverSaveCopy;

  /// No description provided for @startOverReady.
  ///
  /// In es, this message translates to:
  /// **'Tengo una copia reciente y sé con qué se abre.'**
  String get startOverReady;

  /// No description provided for @startOverGo.
  ///
  /// In es, this message translates to:
  /// **'Preparar el vault nuevo'**
  String get startOverGo;

  /// No description provided for @startOverPending.
  ///
  /// In es, this message translates to:
  /// **'La próxima vez que abras Vaelik empezarás con un vault nuevo. Cierra la app del todo y vuelve a abrirla.'**
  String get startOverPending;

  /// No description provided for @startOverQuit.
  ///
  /// In es, this message translates to:
  /// **'Cerrar Vaelik'**
  String get startOverQuit;

  /// No description provided for @startOverCancel.
  ///
  /// In es, this message translates to:
  /// **'Seguir con este vault'**
  String get startOverCancel;

  /// No description provided for @startOverFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido completar: {why}.'**
  String startOverFailed(String why);

  /// No description provided for @previousVault.
  ///
  /// In es, this message translates to:
  /// **'Vault anterior, apartado el {date}'**
  String previousVault(String date);

  /// No description provided for @previousVaultBody.
  ///
  /// In es, this message translates to:
  /// **'Sigue entero en su carpeta. Cuando compruebes que en este está todo, puedes eliminarlo.'**
  String get previousVaultBody;

  /// No description provided for @previousVaultDelete.
  ///
  /// In es, this message translates to:
  /// **'Eliminar…'**
  String get previousVaultDelete;

  /// No description provided for @previousVaultDeleteTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Eliminar el vault apartado el {date}?'**
  String previousVaultDeleteTitle(String date);

  /// No description provided for @previousVaultDeleteBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra del disco con su historial, sus recientes y sus registros. Solo podrás recuperar lo que tengas en una copia.'**
  String get previousVaultDeleteBody;

  /// No description provided for @errExists.
  ///
  /// In es, this message translates to:
  /// **'ya hay un archivo con ese nombre'**
  String get errExists;

  /// No description provided for @backupNotKept.
  ///
  /// In es, this message translates to:
  /// **'No se ha guardado la copia.'**
  String get backupNotKept;

  /// No description provided for @vaultPdfNotKept.
  ///
  /// In es, this message translates to:
  /// **'No se ha guardado el PDF.'**
  String get vaultPdfNotKept;

  /// No description provided for @vaultOnboardingTitle.
  ///
  /// In es, this message translates to:
  /// **'Protege tu vault'**
  String get vaultOnboardingTitle;

  /// No description provided for @vaultOnboardingBody.
  ///
  /// In es, this message translates to:
  /// **'Elige cómo se guardan aquí tus hosts, tus claves y tus credenciales.'**
  String get vaultOnboardingBody;

  /// No description provided for @vaultContinuePlaintext.
  ///
  /// In es, this message translates to:
  /// **'Continuar sin cifrar'**
  String get vaultContinuePlaintext;

  /// No description provided for @vaultLater.
  ///
  /// In es, this message translates to:
  /// **'Cifrar con la cuenta de este dispositivo'**
  String get vaultLater;

  /// No description provided for @vaultDeviceWarning.
  ///
  /// In es, this message translates to:
  /// **'Protección temporal: cifrado con una clave del llavero de esta cuenta del sistema. Quien acceda a esa cuenta podrá desbloquearlo. Mover o perder el llavero puede impedir recuperar el vault. Crea una contraseña y guarda el kit para recuperarlo en otro equipo y hacer copias.'**
  String get vaultDeviceWarning;

  /// No description provided for @vaultDeviceReminder.
  ///
  /// In es, this message translates to:
  /// **'Contraseña y kit pendientes · protegido solo por esta cuenta del sistema'**
  String get vaultDeviceReminder;

  /// No description provided for @vaultFinishSetup.
  ///
  /// In es, this message translates to:
  /// **'Crear contraseña y kit'**
  String get vaultFinishSetup;

  /// No description provided for @vaultDeviceUnlock.
  ///
  /// In es, this message translates to:
  /// **'Desbloquear con esta cuenta del sistema'**
  String get vaultDeviceUnlock;

  /// No description provided for @vaultDeviceError.
  ///
  /// In es, this message translates to:
  /// **'Clave del equipo no disponible. Desbloquea el llavero original del sistema y reinténtalo. La configuración no ha terminado; tus datos no se muestran.'**
  String get vaultDeviceError;

  /// No description provided for @vaultProtectedStatus.
  ///
  /// In es, this message translates to:
  /// **'Cifrado · contraseña y kit configurados'**
  String get vaultProtectedStatus;

  /// No description provided for @newsNameTitle.
  ///
  /// In es, this message translates to:
  /// **'OpenWard ahora se llama Vaelik'**
  String get newsNameTitle;

  /// No description provided for @newsNameBody.
  ///
  /// In es, this message translates to:
  /// **'Es la misma app, con otro nombre. Para tu equipo es una nueva: puede volver a pedirte permisos, y si desbloqueabas con Touch ID, Windows Hello o el llavero, tienes que activarlo otra vez en Ajustes › Seguridad. OpenWard sigue instalado, con sus datos, hasta que lo quites.'**
  String get newsNameBody;

  /// No description provided for @newsKnownTitle.
  ///
  /// In es, this message translates to:
  /// **'Una clave cambiada ya no parece nueva'**
  String get newsKnownTitle;

  /// No description provided for @newsKnownBody.
  ///
  /// In es, this message translates to:
  /// **'Un known_hosts con un acento de un editor antiguo se leía como vacío, y la clave cambiada de un servidor se preguntaba como la de uno nuevo. Ya no. Si el archivo no se puede leer, salvo por falta de permiso, la conexión falla y lo dice.'**
  String get newsKnownBody;

  /// No description provided for @newsTunnelRoomTitle.
  ///
  /// In es, this message translates to:
  /// **'Túneles que esperan a tener sitio'**
  String get newsTunnelRoomTitle;

  /// No description provided for @newsTunnelRoomBody.
  ///
  /// In es, this message translates to:
  /// **'Con cientos de conexiones a la vez, un túnel que no puede abrir más lo dice y espera, en lugar de cerrarse con las que ya iban.'**
  String get newsTunnelRoomBody;

  /// No description provided for @newsTunnelRoomMac.
  ///
  /// In es, this message translates to:
  /// **'En macOS caben muchas más: la app puede tener abiertos 10.240 archivos y conexiones, y no 256.'**
  String get newsTunnelRoomMac;

  /// No description provided for @newsDialogTitle.
  ///
  /// In es, this message translates to:
  /// **'Un diálogo abierto se queda con el teclado'**
  String get newsDialogTitle;

  /// No description provided for @newsDialogBody.
  ///
  /// In es, this message translates to:
  /// **'Si el terminal se reconecta por debajo, lo que escribas sigue yendo al diálogo, y no al servidor.'**
  String get newsDialogBody;

  /// No description provided for @newsAgentTitle.
  ///
  /// In es, this message translates to:
  /// **'El agente SSH de Windows, siempre a mano'**
  String get newsAgentTitle;

  /// No description provided for @newsAgentBody.
  ///
  /// In es, this message translates to:
  /// **'Si está ocupado un instante, se le espera. Reenviado a un servidor, ya no deja de contestar tras muchos usos en la misma conexión.'**
  String get newsAgentBody;

  /// No description provided for @newsNoWaitTitle.
  ///
  /// In es, this message translates to:
  /// **'La ventana ya no espera'**
  String get newsNoWaitTitle;

  /// No description provided for @newsNoWaitBody.
  ///
  /// In es, this message translates to:
  /// **'Aparece antes de abrir tus datos, y con un programa que escribe sin parar las teclas van primero. En reposo, los registros, los túneles y el SFTP ya no despiertan al equipo a cada momento para mirar si hay algo.'**
  String get newsNoWaitBody;

  /// No description provided for @newsHugeLogsTitle.
  ///
  /// In es, this message translates to:
  /// **'Registros enormes, sin cargarlos enteros'**
  String get newsHugeLogsTitle;

  /// No description provided for @newsHugeLogsBody.
  ///
  /// In es, this message translates to:
  /// **'Se abren, se recorren y se exportan sin llenar la memoria, y la lista de comandos sigue lo que suena. Copiar 8 MB o más ofrece exportarlo a un archivo.'**
  String get newsHugeLogsBody;

  /// No description provided for @newsRulesTitle.
  ///
  /// In es, this message translates to:
  /// **'Reglas de resaltado con un límite'**
  String get newsRulesTitle;

  /// No description provided for @newsRulesBody.
  ///
  /// In es, this message translates to:
  /// **'Una regla tuya que tarda demasiado se apaga hasta que cierres la app, y lo dice en Ajustes. Algunas poco comunes pueden colorear distinto.'**
  String get newsRulesBody;

  /// No description provided for @newsRoomTitle.
  ///
  /// In es, this message translates to:
  /// **'Más sitio en la barra lateral'**
  String get newsRoomTitle;

  /// No description provided for @newsRoomBody.
  ///
  /// In es, this message translates to:
  /// **'La Biblioteca se pliega desde su título y deja sitio a lo abierto y a los favoritos.'**
  String get newsRoomBody;

  /// No description provided for @newsRoomLocal.
  ///
  /// In es, this message translates to:
  /// **'«+» abre Hosts, y allí hay un botón para un terminal local, que también se abre con {keys}.'**
  String newsRoomLocal(String keys);

  /// No description provided for @newsReturnTitle.
  ///
  /// In es, this message translates to:
  /// **'Tras un corte vuelve todo, también los túneles'**
  String get newsReturnTitle;

  /// No description provided for @newsReturnBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik lo intenta durante horas mientras no haya red, y enseguida cuando vuelve. Un host que pregunta algo al entrar lo pregunta una sola vez para todos sus paneles; si solo tenías un túnel, espera a que conectes con él.'**
  String get newsReturnBody;

  /// No description provided for @newsRsaTitle.
  ///
  /// In es, this message translates to:
  /// **'Claves RSA, sin SHA-1'**
  String get newsRsaTitle;

  /// No description provided for @newsRsaBody.
  ///
  /// In es, this message translates to:
  /// **'Si un servidor antiguo deja de aceptar tu clave RSA, activa «{setting}» en ese host.'**
  String newsRsaBody(String setting);

  /// No description provided for @newsScrollTitle.
  ///
  /// In es, this message translates to:
  /// **'Lo que ya pasó, desde el teclado'**
  String get newsScrollTitle;

  /// No description provided for @newsScrollBody.
  ///
  /// In es, this message translates to:
  /// **'{keys} sube una página en el historial del terminal. En Mac y en Linux funciona también en los terminales locales persistentes, y ahí también con la rueda. En tmux y por Mosh, la tecla va al programa.'**
  String newsScrollBody(String keys);

  /// No description provided for @newsLogGapsTitle.
  ///
  /// In es, this message translates to:
  /// **'Registros que dicen lo que les falta'**
  String get newsLogGapsTitle;

  /// No description provided for @newsLogGapsBody.
  ///
  /// In es, this message translates to:
  /// **'Si un registro se detiene o pierde una parte, dice por qué. Borrar uno en marcha lo borra de verdad, y pausarlo ya no descoloca lo que se reproduce después.'**
  String get newsLogGapsBody;

  /// No description provided for @newsTransfersTitle.
  ///
  /// In es, this message translates to:
  /// **'Las copias siguen solas tras un corte'**
  String get newsTransfersTitle;

  /// No description provided for @newsTransfersBody.
  ///
  /// In es, this message translates to:
  /// **'Cuando vuelve la conexión, lo que se cortó sigue donde iba. Abrir una carpeta mientras se copia algo grande ya no se atasca, y un servidor lento no frena a los demás.'**
  String get newsTransfersBody;

  /// No description provided for @newsBigFoldersTitle.
  ///
  /// In es, this message translates to:
  /// **'Carpetas enormes, según llegan'**
  String get newsBigFoldersTitle;

  /// No description provided for @newsBigFoldersBody.
  ///
  /// In es, this message translates to:
  /// **'Una carpeta del servidor con miles de archivos se puede usar mientras termina de llegar, o pararla. Allí, eliminar y cambiar permisos dicen cuánto llevan y se pueden cancelar.'**
  String get newsBigFoldersBody;

  /// No description provided for @newsSftpKeysTitle.
  ///
  /// In es, this message translates to:
  /// **'SFTP sin ratón'**
  String get newsSftpKeysTitle;

  /// No description provided for @newsSftpKeysBody.
  ///
  /// In es, this message translates to:
  /// **'Copiar, renombrar, eliminar y cambiar de carpeta, todo con el teclado. {path} escribe una ruta, y F6 va a la cabecera, al pie y a la cola.'**
  String newsSftpKeysBody(String path);

  /// No description provided for @newsReimportTitle.
  ///
  /// In es, this message translates to:
  /// **'Volver a importar trae lo que falta'**
  String get newsReimportTitle;

  /// No description provided for @newsReimportBody.
  ///
  /// In es, this message translates to:
  /// **'Los túneles nuevos de los hosts que ya tenías, las claves que marques y lo que llegue incompleto desde esta versión, sin tocar tus cambios. Y antes de importar se ve qué no llegará igual.'**
  String get newsReimportBody;

  /// No description provided for @newsImportedTitle.
  ///
  /// In es, this message translates to:
  /// **'Lo que trae un host importado, a la vista'**
  String get newsImportedTitle;

  /// No description provided for @newsImportedBody.
  ///
  /// In es, this message translates to:
  /// **'El reenvío del agente, los certificados, las variables y el tipo de terminal se ven y se cambian en el editor. Si el agente se reenvía, lo dicen también los detalles de la conexión.'**
  String get newsImportedBody;

  /// No description provided for @newsLockTitle.
  ///
  /// In es, this message translates to:
  /// **'Bloquear no cierra lo que estabas editando'**
  String get newsLockTitle;

  /// No description provided for @newsLockBody.
  ///
  /// In es, this message translates to:
  /// **'Un editor a medias vuelve con lo escrito al desbloquear. Solo se cierra lo que enseña o pide un secreto. El bloqueo automático cuenta también el tiempo suspendido.'**
  String get newsLockBody;

  /// No description provided for @newsPasswordTitle.
  ///
  /// In es, this message translates to:
  /// **'Tu contraseña, desde cualquier teclado'**
  String get newsPasswordTitle;

  /// No description provided for @newsPasswordBody.
  ///
  /// In es, this message translates to:
  /// **'Una contraseña con tildes o eñes abre el vault aunque otro sistema las escriba de otra forma.'**
  String get newsPasswordBody;

  /// No description provided for @newsKitCopyTitle.
  ///
  /// In es, this message translates to:
  /// **'Copias que solo abre el kit'**
  String get newsKitCopyTitle;

  /// No description provided for @newsKitCopyBody.
  ///
  /// In es, this message translates to:
  /// **'Para subir una copia a la nube o enviarla: solo la abre el kit, y no lleva nada con lo que probar contraseñas. Y si tu vault con contraseña y kit ya tiene datos, Ajustes › Seguridad te lleva a uno nuevo donde restaurar una copia, sin borrar el de ahora.'**
  String get newsKitCopyBody;

  /// No description provided for @newsKitTitle.
  ///
  /// In es, this message translates to:
  /// **'Saber qué hoja del kit vale'**
  String get newsKitTitle;

  /// No description provided for @newsKitBody.
  ///
  /// In es, this message translates to:
  /// **'Las hojas nuevas llevan la fecha y una huella corta, y Ajustes › Seguridad dice cuál es la del kit en uso. Si te equivocas al confirmarlo, puedes corregirlo con la misma hoja.'**
  String get newsKitBody;

  /// No description provided for @newsStoredKeysTitle.
  ///
  /// In es, this message translates to:
  /// **'Claves SSH guardadas en el vault'**
  String get newsStoredKeysTitle;

  /// No description provided for @newsStoredKeysBody.
  ///
  /// In es, this message translates to:
  /// **'Identidades las reconoce, y al borrar una se quita de los hosts, grupos e identidades que la usaban. Subir una a un servidor deja lo demás de authorized_keys como estaba.'**
  String get newsStoredKeysBody;

  /// No description provided for @newsTunnelScopeTitle.
  ///
  /// In es, this message translates to:
  /// **'Mira en qué red escuchan tus túneles'**
  String get newsTunnelScopeTitle;

  /// No description provided for @newsTunnelScopeBody.
  ///
  /// In es, this message translates to:
  /// **'Editar un túnel ya no cambia la dirección en la que escucha. Antes, uno importado solo para este equipo podía quedar abierto a la red al editarlo. Si en Túneles alguno dice «Toda la red local» y no lo querías así, edítalo y elige «Solo este equipo».'**
  String get newsTunnelScopeBody;

  /// No description provided for @newsDamagedTitle.
  ///
  /// In es, this message translates to:
  /// **'Un registro dañado ya no cierra el vault'**
  String get newsDamagedTitle;

  /// No description provided for @newsDamagedBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik aparta lo que está dañado, dice qué es y abre lo demás. Lo encontrarás en Ajustes › Seguridad.'**
  String get newsDamagedBody;

  /// No description provided for @newsCopiesTitle.
  ///
  /// In es, this message translates to:
  /// **'Copias y ediciones por SFTP'**
  String get newsCopiesTitle;

  /// No description provided for @newsCopiesBody.
  ///
  /// In es, this message translates to:
  /// **'Una carpeta con un enlace roto se copia y dice qué ha quedado fuera. Si cierras con cambios sin subir en un archivo remoto, Vaelik pregunta antes de descartarlos.'**
  String get newsCopiesBody;

  /// No description provided for @newsAwaitTitle.
  ///
  /// In es, this message translates to:
  /// **'Reconexión y terminal local'**
  String get newsAwaitTitle;

  /// No description provided for @newsAwaitBody.
  ///
  /// In es, this message translates to:
  /// **'Una conexión que se corta con el vault bloqueado espera a que lo abras y sigue sola. Pegar un texto largo en un terminal local ya no congela la ventana.'**
  String get newsAwaitBody;

  /// No description provided for @newsScreenTitle.
  ///
  /// In es, this message translates to:
  /// **'Reconexión con GNU Screen'**
  String get newsScreenTitle;

  /// No description provided for @newsScreenBody.
  ///
  /// In es, this message translates to:
  /// **'Al reabrir un terminal local persistente, puedes seguir escribiendo en el mismo proceso desde la primera pulsación.'**
  String get newsScreenBody;

  /// No description provided for @newsDesktopTitle.
  ///
  /// In es, this message translates to:
  /// **'Pestañas y menús de escritorio'**
  String get newsDesktopTitle;

  /// No description provided for @newsDesktopBody.
  ///
  /// In es, this message translates to:
  /// **'La pestaña activa se distingue mejor. En macOS puedes abrir una pestaña desde Archivo y mostrar u ocultar la barra lateral desde Ver.'**
  String get newsDesktopBody;

  /// No description provided for @newsVaultTitle.
  ///
  /// In es, this message translates to:
  /// **'Elige cómo guardar tu vault'**
  String get newsVaultTitle;

  /// No description provided for @newsVaultBody.
  ///
  /// In es, this message translates to:
  /// **'Al abrir un perfil sin cifrar puedes seguir en claro o elegir protección con contraseña o con el llavero del dispositivo. Puedes activar el cifrado más adelante en Ajustes › Seguridad.'**
  String get newsVaultBody;

  /// No description provided for @newsRecoveryTitle.
  ///
  /// In es, this message translates to:
  /// **'Recuperación y copias portables'**
  String get newsRecoveryTitle;

  /// No description provided for @newsRecoveryBody.
  ///
  /// In es, this message translates to:
  /// **'Guarda el kit fuera del equipo, cambia la contraseña y exporta o restaura copias .vaelik. La exportación JSON está en claro y requiere contraseña y confirmación.'**
  String get newsRecoveryBody;

  /// No description provided for @vaultMissingKitStatus.
  ///
  /// In es, this message translates to:
  /// **'Cifrado · kit de recuperación pendiente'**
  String get vaultMissingKitStatus;

  /// No description provided for @enclaveCreate.
  ///
  /// In es, this message translates to:
  /// **'Crear en Secure Enclave (Touch ID)'**
  String get enclaveCreate;

  /// No description provided for @enclaveNote.
  ///
  /// In es, this message translates to:
  /// **'Clave ECDSA P-256 no exportable, protegida por Touch ID. Solo funciona en este Mac. Las copias del vault guardan su referencia, pero no permiten recuperar la clave privada. Conserva otra forma de entrar en tus servidores.'**
  String get enclaveNote;

  /// No description provided for @enclaveStored.
  ///
  /// In es, this message translates to:
  /// **'Secure Enclave · vinculada al Mac'**
  String get enclaveStored;

  /// No description provided for @enclaveName.
  ///
  /// In es, this message translates to:
  /// **'Nombre de la clave'**
  String get enclaveName;

  /// No description provided for @enclaveDelete.
  ///
  /// In es, this message translates to:
  /// **'La clave privada se eliminará de este Mac y no se puede recuperar desde una copia del vault. Revoca también la clave pública en los servidores donde la instalaste.'**
  String get enclaveDelete;

  /// No description provided for @enclaveBusy.
  ///
  /// In es, this message translates to:
  /// **'Autoriza la firma con Touch ID…'**
  String get enclaveBusy;

  /// No description provided for @stageTouchId.
  ///
  /// In es, this message translates to:
  /// **'Autoriza con Touch ID la firma SSH de {key}…'**
  String stageTouchId(Object key);

  /// No description provided for @chooseSshKey.
  ///
  /// In es, this message translates to:
  /// **'Elegir clave SSH'**
  String get chooseSshKey;

  /// No description provided for @chooseSshKeyFile.
  ///
  /// In es, this message translates to:
  /// **'Elegir archivo de clave…'**
  String get chooseSshKeyFile;

  /// No description provided for @keyBarCtrl.
  ///
  /// In es, this message translates to:
  /// **'Control (se mantiene para la siguiente tecla)'**
  String get keyBarCtrl;

  /// No description provided for @keyBarAlt.
  ///
  /// In es, this message translates to:
  /// **'Alt (se mantiene para la siguiente tecla)'**
  String get keyBarAlt;

  /// No description provided for @keyBarLeft.
  ///
  /// In es, this message translates to:
  /// **'Flecha izquierda'**
  String get keyBarLeft;

  /// No description provided for @keyBarUp.
  ///
  /// In es, this message translates to:
  /// **'Flecha arriba'**
  String get keyBarUp;

  /// No description provided for @keyBarDown.
  ///
  /// In es, this message translates to:
  /// **'Flecha abajo'**
  String get keyBarDown;

  /// No description provided for @keyBarRight.
  ///
  /// In es, this message translates to:
  /// **'Flecha derecha'**
  String get keyBarRight;

  /// No description provided for @keyBarHome.
  ///
  /// In es, this message translates to:
  /// **'Inicio'**
  String get keyBarHome;

  /// No description provided for @keyBarEnd.
  ///
  /// In es, this message translates to:
  /// **'Fin'**
  String get keyBarEnd;

  /// No description provided for @keyBarPageUp.
  ///
  /// In es, this message translates to:
  /// **'RePág'**
  String get keyBarPageUp;

  /// No description provided for @keyBarPageDown.
  ///
  /// In es, this message translates to:
  /// **'AvPág'**
  String get keyBarPageDown;

  /// No description provided for @keyBarHideKeyboard.
  ///
  /// In es, this message translates to:
  /// **'Ocultar el teclado'**
  String get keyBarHideKeyboard;

  /// No description provided for @keyBarShowKeyboard.
  ///
  /// In es, this message translates to:
  /// **'Mostrar el teclado'**
  String get keyBarShowKeyboard;

  /// No description provided for @mobileHostsMenu.
  ///
  /// In es, this message translates to:
  /// **'Hosts y biblioteca'**
  String get mobileHostsMenu;

  /// No description provided for @mobileTabs.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 pestaña abierta} other{{count} pestañas abiertas}}'**
  String mobileTabs(int count);

  /// No description provided for @mobileSftpHere.
  ///
  /// In es, this message translates to:
  /// **'Abrir SFTP de este host'**
  String get mobileSftpHere;

  /// No description provided for @mobileBiggerText.
  ///
  /// In es, this message translates to:
  /// **'Letra más grande'**
  String get mobileBiggerText;

  /// No description provided for @mobileSmallerText.
  ///
  /// In es, this message translates to:
  /// **'Letra más pequeña'**
  String get mobileSmallerText;

  /// No description provided for @vaultFaceId.
  ///
  /// In es, this message translates to:
  /// **'Face ID o Touch ID'**
  String get vaultFaceId;

  /// No description provided for @vaultBiometricAndroid.
  ///
  /// In es, this message translates to:
  /// **'Huella o rostro'**
  String get vaultBiometricAndroid;

  /// No description provided for @mobileSaveFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido guardar {name} ahí.'**
  String mobileSaveFailed(String name);

  /// No description provided for @mobileSavedTo.
  ///
  /// In es, this message translates to:
  /// **'Guardado: {name}.'**
  String mobileSavedTo(String name);

  /// No description provided for @mobileSaveTo.
  ///
  /// In es, this message translates to:
  /// **'Guardar en…'**
  String get mobileSaveTo;

  /// No description provided for @mobileImportFiles.
  ///
  /// In es, this message translates to:
  /// **'Importar archivos del teléfono…'**
  String get mobileImportFiles;

  /// No description provided for @vaultDeviceWarningMobile.
  ///
  /// In es, this message translates to:
  /// **'Protección temporal: cifrado con una clave guardada en el llavero de este teléfono (Keychain en iOS, Keystore en Android). Quien pueda desbloquear el teléfono podrá abrirlo. Si borras la app o cambias de teléfono sin contraseña ni kit, no podrás recuperar el vault. Crea una contraseña y guarda el kit para recuperarlo en otro equipo y hacer copias.'**
  String get vaultDeviceWarningMobile;

  /// No description provided for @vaultDeviceReminderMobile.
  ///
  /// In es, this message translates to:
  /// **'Contraseña y kit pendientes · protegido solo por este teléfono'**
  String get vaultDeviceReminderMobile;

  /// No description provided for @welcomeNoConfigMobile.
  ///
  /// In es, this message translates to:
  /// **'Añade tus hosts a mano en un momento, o impórtalos de un archivo exportado de otro programa.'**
  String get welcomeNoConfigMobile;

  /// No description provided for @vaultDeviceUnlockMobile.
  ///
  /// In es, this message translates to:
  /// **'Desbloquear con este teléfono'**
  String get vaultDeviceUnlockMobile;

  /// No description provided for @importFromFile.
  ///
  /// In es, this message translates to:
  /// **'Importar desde un archivo exportado (PuTTY, MobaXterm, SecureCRT, CSV…)'**
  String get importFromFile;

  /// No description provided for @errDamaged.
  ///
  /// In es, this message translates to:
  /// **'está dañado y Vaelik lo ha apartado'**
  String get errDamaged;

  /// No description provided for @errCredential.
  ///
  /// In es, this message translates to:
  /// **'la contraseña o el kit no son correctos'**
  String get errCredential;

  /// No description provided for @vaultWrongPassword.
  ///
  /// In es, this message translates to:
  /// **'La contraseña no es correcta.'**
  String get vaultWrongPassword;

  /// No description provided for @vaultWrongPasswordTryKit.
  ///
  /// In es, this message translates to:
  /// **'Si no la recuerdas, usa el kit de recuperación.'**
  String get vaultWrongPasswordTryKit;

  /// No description provided for @vaultWrongKit.
  ///
  /// In es, this message translates to:
  /// **'El kit de recuperación no es correcto: comprueba que lo has escrito entero y que es el de este vault.'**
  String get vaultWrongKit;

  /// No description provided for @quarantineNotice.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{Un elemento está dañado y se ha apartado. Todo lo demás funciona.} other{{n} elementos están dañados y se han apartado. Todo lo demás funciona.}}'**
  String quarantineNotice(int n);

  /// No description provided for @quarantineTitle.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{1 elemento dañado} other{{n} elementos dañados}}'**
  String quarantineTitle(int n);

  /// No description provided for @quarantineBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik no puede abrirlos con las claves de este vault. Siguen en el disco tal como estaban: no se usan, no se borran y no se cambian. Si tienes una copia sana de los archivos, ponla en su sitio y reintenta.'**
  String get quarantineBody;

  /// No description provided for @quarantineHostKeys.
  ///
  /// In es, this message translates to:
  /// **'Un registro dañado podría ser la clave de un host, o su revocación. Mientras haya alguno, Vaelik pregunta antes de confiar en una clave que no hayas aceptado aquí.'**
  String get quarantineHostKeys;

  /// No description provided for @quarantineRecord.
  ///
  /// In es, this message translates to:
  /// **'Registro del vault'**
  String get quarantineRecord;

  /// No description provided for @quarantineHistory.
  ///
  /// In es, this message translates to:
  /// **'Historial de comandos'**
  String get quarantineHistory;

  /// No description provided for @quarantineRecent.
  ///
  /// In es, this message translates to:
  /// **'Conexiones recientes'**
  String get quarantineRecent;

  /// No description provided for @quarantineTabs.
  ///
  /// In es, this message translates to:
  /// **'Sesiones por recuperar'**
  String get quarantineTabs;

  /// No description provided for @quarantineRecording.
  ///
  /// In es, this message translates to:
  /// **'Registro de una sesión'**
  String get quarantineRecording;

  /// No description provided for @quarantineRecordings.
  ///
  /// In es, this message translates to:
  /// **'Carpeta de registros'**
  String get quarantineRecordings;

  /// No description provided for @damageUnauthenticated.
  ///
  /// In es, this message translates to:
  /// **'El contenido no es el que se guardó'**
  String get damageUnauthenticated;

  /// No description provided for @damageMissingKey.
  ///
  /// In es, this message translates to:
  /// **'Falta su clave'**
  String get damageMissingKey;

  /// No description provided for @damageMalformed.
  ///
  /// In es, this message translates to:
  /// **'No tiene el formato que debería'**
  String get damageMalformed;

  /// No description provided for @damageRefused.
  ///
  /// In es, this message translates to:
  /// **'No es un archivo normal o es demasiado grande'**
  String get damageRefused;

  /// No description provided for @damageUnsealed.
  ///
  /// In es, this message translates to:
  /// **'Está sin cifrar y no se ha podido cifrar'**
  String get damageUnsealed;

  /// No description provided for @damageUnreadable.
  ///
  /// In es, this message translates to:
  /// **'No se puede leer'**
  String get damageUnreadable;

  /// No description provided for @quarantineRetry.
  ///
  /// In es, this message translates to:
  /// **'Reintentar'**
  String get quarantineRetry;

  /// No description provided for @quarantineStill.
  ///
  /// In es, this message translates to:
  /// **'Siguen sin abrirse.'**
  String get quarantineStill;

  /// No description provided for @quarantineFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido terminar: {why}.'**
  String quarantineFailed(String why);

  /// No description provided for @quarantineDiscard.
  ///
  /// In es, this message translates to:
  /// **'Descartar'**
  String get quarantineDiscard;

  /// No description provided for @quarantineDiscardEllipsis.
  ///
  /// In es, this message translates to:
  /// **'Descartar…'**
  String get quarantineDiscardEllipsis;

  /// No description provided for @quarantineDiscardAll.
  ///
  /// In es, this message translates to:
  /// **'Descartar todos…'**
  String get quarantineDiscardAll;

  /// No description provided for @quarantineDiscardTitle.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{¿Descartar este elemento?} other{¿Descartar {n} elementos?}}'**
  String quarantineDiscardTitle(int n);

  /// No description provided for @quarantineDiscardBody.
  ///
  /// In es, this message translates to:
  /// **'Se borra del disco y no se puede recuperar.'**
  String get quarantineDiscardBody;

  /// No description provided for @quarantineDiscardRecords.
  ///
  /// In es, this message translates to:
  /// **'No se sabe qué guardaba un registro dañado. Si era la clave conocida o revocada de un host, Vaelik tratará ese host como nuevo: comprueba su huella la próxima vez que te conectes.'**
  String get quarantineDiscardRecords;

  /// No description provided for @quarantineNone.
  ///
  /// In es, this message translates to:
  /// **'No hay elementos dañados'**
  String get quarantineNone;

  /// No description provided for @quarantineNoneBody.
  ///
  /// In es, this message translates to:
  /// **'Todo lo de este vault se abre.'**
  String get quarantineNoneBody;

  /// No description provided for @backupWithoutDamaged.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{Un registro está dañado: no irá en la copia.} other{{n} registros están dañados: no irán en la copia.}}'**
  String backupWithoutDamaged(int n);

  /// No description provided for @backupExportedPartial.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{Copia guardada sin un registro dañado, que sigue en este vault.} other{Copia guardada sin {n} registros dañados, que siguen en este vault.}} Conserva aparte su contraseña o su kit.'**
  String backupExportedPartial(int n);

  /// No description provided for @awaitingUnlock.
  ///
  /// In es, this message translates to:
  /// **'A la espera de desbloqueo. Se reconecta sola.'**
  String get awaitingUnlock;

  /// No description provided for @announceAwaitingUnlock.
  ///
  /// In es, this message translates to:
  /// **'{name}: se cortó, a la espera de desbloqueo'**
  String announceAwaitingUnlock(String name);

  /// No description provided for @failureHostDeleted.
  ///
  /// In es, this message translates to:
  /// **'«{label}» ya no está entre tus hosts: no hay adónde volver a conectar.'**
  String failureHostDeleted(String label);

  /// No description provided for @failureDamaged.
  ///
  /// In es, this message translates to:
  /// **'«{label}» usa un registro dañado del vault. Mira cuáles son en Ajustes → Seguridad.'**
  String failureDamaged(String label);

  /// No description provided for @hostKeyInDoubtTitle.
  ///
  /// In es, this message translates to:
  /// **'¿Confiar en la clave de {label}?'**
  String hostKeyInDoubtTitle(String label);

  /// No description provided for @hostKeyInDoubtBody.
  ///
  /// In es, this message translates to:
  /// **'El vault tiene registros dañados, y uno de ellos podría ser la clave de {where} o su revocación. Vaelik no puede saber si esta clave es la de siempre: compara la huella con la que te dé quien administra el servidor.'**
  String hostKeyInDoubtBody(String where);

  /// No description provided for @editDamaged.
  ///
  /// In es, this message translates to:
  /// **'No se puede editar: depende de un registro dañado del vault. Mira cuáles son en Ajustes → Seguridad.'**
  String get editDamaged;

  /// No description provided for @errWeakPassword.
  ///
  /// In es, this message translates to:
  /// **'la contraseña es más fácil de adivinar de lo que admite el vault'**
  String get errWeakPassword;

  /// No description provided for @errKitGroups.
  ///
  /// In es, this message translates to:
  /// **'esos no son los grupos de este kit'**
  String get errKitGroups;

  /// No description provided for @errSetupExpired.
  ///
  /// In es, this message translates to:
  /// **'el kit que se había preparado ya no vale'**
  String get errSetupExpired;

  /// No description provided for @errKitMissing.
  ///
  /// In es, this message translates to:
  /// **'este vault es de una versión que no guardaba el kit; regenéralo antes con la contraseña actual, o autoriza el cambio con el que tienes'**
  String get errKitMissing;

  /// No description provided for @errSessionsOpen.
  ///
  /// In es, this message translates to:
  /// **'hay sesiones abiertas que se están registrando; ciérralas antes'**
  String get errSessionsOpen;

  /// No description provided for @errBusy.
  ///
  /// In es, this message translates to:
  /// **'hay otro cambio del vault en marcha'**
  String get errBusy;

  /// No description provided for @errSystemKey.
  ///
  /// In es, this message translates to:
  /// **'el sistema no ha entregado la clave que guarda'**
  String get errSystemKey;

  /// No description provided for @errBeforeRename.
  ///
  /// In es, this message translates to:
  /// **'lo cifró OpenWard, el nombre de Vaelik hasta la 0.4: restaura la copia con OpenWard, exporta ese vault en JSON y restaura aquí el JSON'**
  String get errBeforeRename;

  /// No description provided for @errNotABackup.
  ///
  /// In es, this message translates to:
  /// **'el archivo no es una copia de Vaelik, o está dañado'**
  String get errNotABackup;

  /// No description provided for @errBackupChanged.
  ///
  /// In es, this message translates to:
  /// **'la copia ya no es la que comprobaste'**
  String get errBackupChanged;

  /// No description provided for @errNotEmpty.
  ///
  /// In es, this message translates to:
  /// **'este vault ya tiene datos'**
  String get errNotEmpty;

  /// No description provided for @vaultFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido completar: {why}.'**
  String vaultFailed(String why);

  /// No description provided for @vaultStrengthLeast.
  ///
  /// In es, this message translates to:
  /// **'mínimo'**
  String get vaultStrengthLeast;

  /// No description provided for @vaultStrengthShort.
  ///
  /// In es, this message translates to:
  /// **'{n, plural, =1{Falta 1 carácter para el mínimo.} other{Faltan {n} caracteres para el mínimo.}}'**
  String vaultStrengthShort(int n);

  /// No description provided for @vaultStrengthWeak.
  ///
  /// In es, this message translates to:
  /// **'Fácil de adivinar: todavía no vale. Hazla más larga o menos previsible.'**
  String get vaultStrengthWeak;

  /// No description provided for @vaultStrengthGood.
  ///
  /// In es, this message translates to:
  /// **'Buena: ya vale.'**
  String get vaultStrengthGood;

  /// No description provided for @vaultStrengthStrong.
  ///
  /// In es, this message translates to:
  /// **'Muy buena.'**
  String get vaultStrengthStrong;

  /// No description provided for @vaultKitGroupsWrong.
  ///
  /// In es, this message translates to:
  /// **'Esos no son los grupos 3 y 12 de este kit. Compáralos con la hoja y vuelve a intentarlo.'**
  String get vaultKitGroupsWrong;

  /// No description provided for @vaultSetupExpired.
  ///
  /// In es, this message translates to:
  /// **'Ese kit ya no vale. Tira la hoja que has guardado y empieza de nuevo: el siguiente será otro.'**
  String get vaultSetupExpired;

  /// No description provided for @vaultOldKitWorks.
  ///
  /// In es, this message translates to:
  /// **'Tu kit de antes sigue funcionando.'**
  String get vaultOldKitWorks;

  /// No description provided for @vaultPreparingKit.
  ///
  /// In es, this message translates to:
  /// **'Preparando el kit…'**
  String get vaultPreparingKit;

  /// No description provided for @vaultEncrypting.
  ///
  /// In es, this message translates to:
  /// **'Cifrando el vault…'**
  String get vaultEncrypting;

  /// No description provided for @vaultActivatingKit.
  ///
  /// In es, this message translates to:
  /// **'Activando el kit…'**
  String get vaultActivatingKit;

  /// No description provided for @vaultChangingPassword.
  ///
  /// In es, this message translates to:
  /// **'Cambiando la contraseña…'**
  String get vaultChangingPassword;

  /// No description provided for @vaultWorking.
  ///
  /// In es, this message translates to:
  /// **'Un momento…'**
  String get vaultWorking;

  /// No description provided for @vaultLockSection.
  ///
  /// In es, this message translates to:
  /// **'Bloqueo'**
  String get vaultLockSection;

  /// No description provided for @vaultNativeSection.
  ///
  /// In es, this message translates to:
  /// **'Desbloqueo del sistema'**
  String get vaultNativeSection;

  /// No description provided for @vaultLockAction.
  ///
  /// In es, this message translates to:
  /// **'Bloquear'**
  String get vaultLockAction;

  /// No description provided for @vaultChangeAction.
  ///
  /// In es, this message translates to:
  /// **'Cambiar…'**
  String get vaultChangeAction;

  /// No description provided for @vaultRegenerateAction.
  ///
  /// In es, this message translates to:
  /// **'Regenerar…'**
  String get vaultRegenerateAction;

  /// No description provided for @vaultPasswordHelp.
  ///
  /// In es, this message translates to:
  /// **'El kit sigue valiendo cuando la cambias.'**
  String get vaultPasswordHelp;

  /// No description provided for @vaultKitHelp.
  ///
  /// In es, this message translates to:
  /// **'Abre el vault si olvidas la contraseña. Huella del kit en uso: {fingerprint}; compárala con la de tu hoja.'**
  String vaultKitHelp(String fingerprint);

  /// No description provided for @vaultKitPurpose.
  ///
  /// In es, this message translates to:
  /// **'Abre el vault si olvidas la contraseña.'**
  String get vaultKitPurpose;

  /// No description provided for @vaultPlainStatus.
  ///
  /// In es, this message translates to:
  /// **'Sin cifrar'**
  String get vaultPlainStatus;

  /// No description provided for @backupEncryptedHelp.
  ///
  /// In es, this message translates to:
  /// **'Cifrada: se abre con la contraseña o el kit del vault.'**
  String get backupEncryptedHelp;

  /// No description provided for @backupJsonHelp.
  ///
  /// In es, this message translates to:
  /// **'Sin cifrar: quien lea el archivo lee también las claves y contraseñas.'**
  String get backupJsonHelp;

  /// No description provided for @backupRestoreHelp.
  ///
  /// In es, this message translates to:
  /// **'Solo en un vault vacío, que conserva su contraseña y su kit.'**
  String get backupRestoreHelp;

  /// No description provided for @backupRestoreAction.
  ///
  /// In es, this message translates to:
  /// **'Restaurar…'**
  String get backupRestoreAction;

  /// No description provided for @vaultRecommended.
  ///
  /// In es, this message translates to:
  /// **'Recomendado'**
  String get vaultRecommended;

  /// No description provided for @vaultOptionPassword.
  ///
  /// In es, this message translates to:
  /// **'Con contraseña y kit de recuperación'**
  String get vaultOptionPassword;

  /// No description provided for @vaultOptionPasswordBody.
  ///
  /// In es, this message translates to:
  /// **'Solo se abre con tu contraseña. El kit te lo devuelve si la olvidas o cambias de equipo.'**
  String get vaultOptionPasswordBody;

  /// No description provided for @vaultOptionDevice.
  ///
  /// In es, this message translates to:
  /// **'Con la cuenta de este equipo'**
  String get vaultOptionDevice;

  /// No description provided for @vaultOptionDeviceMobile.
  ///
  /// In es, this message translates to:
  /// **'Con la protección de este teléfono'**
  String get vaultOptionDeviceMobile;

  /// No description provided for @vaultOptionDeviceBody.
  ///
  /// In es, this message translates to:
  /// **'Se abre con tu sesión del sistema, sin contraseña. Si pierdes su llavero, pierdes el vault. Podrás crear la contraseña y el kit después.'**
  String get vaultOptionDeviceBody;

  /// No description provided for @vaultOptionDeviceBodyMobile.
  ///
  /// In es, this message translates to:
  /// **'Se abre al desbloquear el teléfono. Si borras la app o cambias de teléfono, pierdes el vault. Podrás crear la contraseña y el kit después.'**
  String get vaultOptionDeviceBodyMobile;

  /// No description provided for @vaultOptionPlainBody.
  ///
  /// In es, this message translates to:
  /// **'Quien pueda leer los archivos de tu usuario leerá también tus datos. Podrás cifrarlo después en Ajustes → Seguridad.'**
  String get vaultOptionPlainBody;

  /// No description provided for @hostKeyInDoubtNewerBody.
  ///
  /// In es, this message translates to:
  /// **'El vault tiene registros de una versión más nueva de Vaelik que esta no sabe leer, y uno de ellos podría ser la clave de {where} o su revocación. Actualiza Vaelik, o compara la huella con la que te dé quien administra el servidor.'**
  String hostKeyInDoubtNewerBody(String where);

  /// No description provided for @keysIntroVault.
  ///
  /// In es, this message translates to:
  /// **'Las claves de ~/.ssh, que se quedan ahí, y las que guardas cifradas en el vault. Aquí puedes crear claves, traer las que tengas y subir la parte pública a un servidor.'**
  String get keysIntroVault;

  /// No description provided for @logsGoToSecurity.
  ///
  /// In es, this message translates to:
  /// **'Ir a Seguridad'**
  String get logsGoToSecurity;

  /// No description provided for @vaultSection.
  ///
  /// In es, this message translates to:
  /// **'Vault'**
  String get vaultSection;

  /// No description provided for @vaultNativeUnsupported.
  ///
  /// In es, this message translates to:
  /// **'Este equipo no ofrece una protección que Vaelik pueda usar.'**
  String get vaultNativeUnsupported;

  /// No description provided for @togetherAnswer.
  ///
  /// In es, this message translates to:
  /// **'Hay {count} conexiones esperando a este servidor: lo que escribas sirve para todas. Si cancelas, solo se cierra esta.'**
  String togetherAnswer(int count);

  /// No description provided for @togetherTrust.
  ///
  /// In es, this message translates to:
  /// **'Hay {count} conexiones esperando a este servidor: lo que respondas sirve para todas.'**
  String togetherTrust(int count);

  /// No description provided for @announcePromptTogether.
  ///
  /// In es, this message translates to:
  /// **'{name} pregunta algo antes de seguir; la respuesta sirve para {count} conexiones'**
  String announcePromptTogether(String name, int count);

  /// No description provided for @sharedConnection.
  ///
  /// In es, this message translates to:
  /// **'Compartida'**
  String get sharedConnection;

  /// No description provided for @sharedConnectionInfo.
  ///
  /// In es, this message translates to:
  /// **'Las sesiones de este servidor van por esta misma conexión, sin volver a preguntar en cada una'**
  String get sharedConnectionInfo;

  /// No description provided for @vigiaSessions.
  ///
  /// In es, this message translates to:
  /// **'Sesiones'**
  String get vigiaSessions;

  /// No description provided for @vigiaTools.
  ///
  /// In es, this message translates to:
  /// **'Herramientas'**
  String get vigiaTools;

  /// No description provided for @vigiaSpaces.
  ///
  /// In es, this message translates to:
  /// **'Espacios'**
  String get vigiaSpaces;

  /// No description provided for @vigiaNoSessions.
  ///
  /// In es, this message translates to:
  /// **'Aún no hay sesiones abiertas'**
  String get vigiaNoSessions;

  /// No description provided for @vigiaNoSessionsBody.
  ///
  /// In es, this message translates to:
  /// **'Abre un terminal local o elige un host para empezar. Aquí verás los terminales y las ventanas de archivos que dejes abiertos.'**
  String get vigiaNoSessionsBody;

  /// No description provided for @vigiaProtect.
  ///
  /// In es, this message translates to:
  /// **'Proteger el vault'**
  String get vigiaProtect;

  /// No description provided for @vigiaFiles.
  ///
  /// In es, this message translates to:
  /// **'Archivos'**
  String get vigiaFiles;

  /// No description provided for @vigiaRecent.
  ///
  /// In es, this message translates to:
  /// **'Recientes'**
  String get vigiaRecent;

  /// No description provided for @vigiaActive.
  ///
  /// In es, this message translates to:
  /// **'Sesión activa'**
  String get vigiaActive;

  /// No description provided for @vigiaClosed.
  ///
  /// In es, this message translates to:
  /// **'Sesión finalizada'**
  String get vigiaClosed;

  /// No description provided for @vigiaReconnecting.
  ///
  /// In es, this message translates to:
  /// **'Reconectando'**
  String get vigiaReconnecting;

  /// No description provided for @vigiaQuickAction.
  ///
  /// In es, this message translates to:
  /// **'Conexión rápida'**
  String get vigiaQuickAction;

  /// No description provided for @vigiaViewHosts.
  ///
  /// In es, this message translates to:
  /// **'Ver hosts'**
  String get vigiaViewHosts;

  /// No description provided for @vigiaViewSpaces.
  ///
  /// In es, this message translates to:
  /// **'Ver espacios'**
  String get vigiaViewSpaces;

  /// No description provided for @vigiaSuggested.
  ///
  /// In es, this message translates to:
  /// **'Para empezar'**
  String get vigiaSuggested;

  /// No description provided for @vigiaLastHost.
  ///
  /// In es, this message translates to:
  /// **'Última conexión'**
  String get vigiaLastHost;

  /// No description provided for @vigiaWelcomeTitle.
  ///
  /// In es, this message translates to:
  /// **'Bienvenido a Vaelik'**
  String get vigiaWelcomeTitle;

  /// No description provided for @vigiaFirstSteps.
  ///
  /// In es, this message translates to:
  /// **'Guarda un host, importa tu configuración SSH o abre un terminal local.'**
  String get vigiaFirstSteps;

  /// No description provided for @vigiaNothingSaved.
  ///
  /// In es, this message translates to:
  /// **'Marca un host como favorito para tenerlo a mano aquí.'**
  String get vigiaNothingSaved;

  /// No description provided for @vigiaNothingRecent.
  ///
  /// In es, this message translates to:
  /// **'Aquí aparecerán tus conexiones recientes.'**
  String get vigiaNothingRecent;

  /// No description provided for @vigiaInSession.
  ///
  /// In es, this message translates to:
  /// **'En sesión'**
  String get vigiaInSession;

  /// No description provided for @vigiaDetails.
  ///
  /// In es, this message translates to:
  /// **'Detalles del host'**
  String get vigiaDetails;

  /// No description provided for @vigiaHideDetails.
  ///
  /// In es, this message translates to:
  /// **'Ocultar detalles'**
  String get vigiaHideDetails;

  /// No description provided for @vigiaHostImage.
  ///
  /// In es, this message translates to:
  /// **'Cambiar paisaje'**
  String get vigiaHostImage;

  /// No description provided for @vigiaAutoImage.
  ///
  /// In es, this message translates to:
  /// **'Según el entorno'**
  String get vigiaAutoImage;

  /// No description provided for @vigiaLandscapeSummit.
  ///
  /// In es, this message translates to:
  /// **'Cumbre'**
  String get vigiaLandscapeSummit;

  /// No description provided for @vigiaLandscapeBeacon.
  ///
  /// In es, this message translates to:
  /// **'Faro'**
  String get vigiaLandscapeBeacon;

  /// No description provided for @vigiaLandscapeSunset.
  ///
  /// In es, this message translates to:
  /// **'Ocaso'**
  String get vigiaLandscapeSunset;

  /// No description provided for @vigiaLandscapeObservatory.
  ///
  /// In es, this message translates to:
  /// **'Observatorio'**
  String get vigiaLandscapeObservatory;

  /// No description provided for @vigiaLandscapeIsland.
  ///
  /// In es, this message translates to:
  /// **'Isla'**
  String get vigiaLandscapeIsland;

  /// No description provided for @vigiaLandscapeIce.
  ///
  /// In es, this message translates to:
  /// **'Glaciar'**
  String get vigiaLandscapeIce;

  /// No description provided for @vigiaCopySsh.
  ///
  /// In es, this message translates to:
  /// **'Copiar destino SSH'**
  String get vigiaCopySsh;

  /// No description provided for @vigiaCopiedSsh.
  ///
  /// In es, this message translates to:
  /// **'Destino SSH copiado'**
  String get vigiaCopiedSsh;

  /// No description provided for @vigiaMoreSessions.
  ///
  /// In es, this message translates to:
  /// **'Ver sesiones'**
  String get vigiaMoreSessions;

  /// No description provided for @vigiaFavoriteHost.
  ///
  /// In es, this message translates to:
  /// **'Host favorito'**
  String get vigiaFavoriteHost;

  /// No description provided for @vigiaOpenTab.
  ///
  /// In es, this message translates to:
  /// **'Ir a la pestaña'**
  String get vigiaOpenTab;

  /// No description provided for @vigiaHostCount.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 host} other{{count} hosts}}'**
  String vigiaHostCount(int count);

  /// No description provided for @vigiaQuickHint.
  ///
  /// In es, this message translates to:
  /// **'usuario@servidor:puerto'**
  String get vigiaQuickHint;

  /// No description provided for @vigiaImport.
  ///
  /// In es, this message translates to:
  /// **'Importar'**
  String get vigiaImport;

  /// No description provided for @vigiaNoSpace.
  ///
  /// In es, this message translates to:
  /// **'Guarda varias pestañas juntas para abrirlas en un solo paso.'**
  String get vigiaNoSpace;

  /// No description provided for @vigiaLocalHost.
  ///
  /// In es, this message translates to:
  /// **'Shell de este equipo'**
  String get vigiaLocalHost;

  /// No description provided for @vigiaResumeFiles.
  ///
  /// In es, this message translates to:
  /// **'Volver a archivos'**
  String get vigiaResumeFiles;

  /// No description provided for @vigiaHostsSearch.
  ///
  /// In es, this message translates to:
  /// **'Nombre, usuario o destino'**
  String get vigiaHostsSearch;

  /// No description provided for @vigiaHostSort.
  ///
  /// In es, this message translates to:
  /// **'Ordenar hosts'**
  String get vigiaHostSort;

  /// No description provided for @vigiaLibraryOrder.
  ///
  /// In es, this message translates to:
  /// **'Orden de la biblioteca'**
  String get vigiaLibraryOrder;

  /// No description provided for @vigiaAddress.
  ///
  /// In es, this message translates to:
  /// **'Servidor'**
  String get vigiaAddress;

  /// No description provided for @vigiaNotConnected.
  ///
  /// In es, this message translates to:
  /// **'Sin conexiones anteriores'**
  String get vigiaNotConnected;

  /// No description provided for @vigiaShowFilters.
  ///
  /// In es, this message translates to:
  /// **'Filtrar hosts'**
  String get vigiaShowFilters;

  /// No description provided for @vigiaAllEnvs.
  ///
  /// In es, this message translates to:
  /// **'Todos los entornos'**
  String get vigiaAllEnvs;

  /// No description provided for @vigiaNoMatches.
  ///
  /// In es, this message translates to:
  /// **'Ajusta los filtros o prueba otra búsqueda.'**
  String get vigiaNoMatches;

  /// No description provided for @vigiaNameAsc.
  ///
  /// In es, this message translates to:
  /// **'Nombre de A a Z'**
  String get vigiaNameAsc;

  /// No description provided for @vigiaNameDesc.
  ///
  /// In es, this message translates to:
  /// **'Nombre de Z a A'**
  String get vigiaNameDesc;

  /// No description provided for @vigiaByEnvironment.
  ///
  /// In es, this message translates to:
  /// **'Por entorno'**
  String get vigiaByEnvironment;

  /// No description provided for @vigiaNewConnection.
  ///
  /// In es, this message translates to:
  /// **'Nueva conexión'**
  String get vigiaNewConnection;

  /// No description provided for @vigiaCopyFailed.
  ///
  /// In es, this message translates to:
  /// **'No se ha podido copiar el destino.'**
  String get vigiaCopyFailed;

  /// No description provided for @vigiaShowTools.
  ///
  /// In es, this message translates to:
  /// **'Mostrar herramientas'**
  String get vigiaShowTools;

  /// No description provided for @vigiaHideTools.
  ///
  /// In es, this message translates to:
  /// **'Ocultar herramientas'**
  String get vigiaHideTools;

  /// No description provided for @vigiaFocus.
  ///
  /// In es, this message translates to:
  /// **'Modo concentración'**
  String get vigiaFocus;

  /// No description provided for @vigiaLeaveFocus.
  ///
  /// In es, this message translates to:
  /// **'Salir de concentración'**
  String get vigiaLeaveFocus;

  /// No description provided for @vigiaToolsTitle.
  ///
  /// In es, this message translates to:
  /// **'Herramientas del terminal'**
  String get vigiaToolsTitle;

  /// No description provided for @vigiaManage.
  ///
  /// In es, this message translates to:
  /// **'Gestionar snippets'**
  String get vigiaManage;

  /// No description provided for @vigiaHistoryEmpty.
  ///
  /// In es, this message translates to:
  /// **'Los comandos de este destino aparecerán aquí.'**
  String get vigiaHistoryEmpty;

  /// No description provided for @vigiaInsert.
  ///
  /// In es, this message translates to:
  /// **'Insertar en el terminal'**
  String get vigiaInsert;

  /// No description provided for @vigiaInsertOnly.
  ///
  /// In es, this message translates to:
  /// **'Se inserta sin pulsar Intro.'**
  String get vigiaInsertOnly;

  /// No description provided for @vigiaReview.
  ///
  /// In es, this message translates to:
  /// **'Revisar antes de insertar'**
  String get vigiaReview;

  /// No description provided for @vigiaReviewLines.
  ///
  /// In es, this message translates to:
  /// **'Revisa los saltos de línea. El shell podría ejecutar parte del texto al pegarlo.'**
  String get vigiaReviewLines;

  /// No description provided for @vigiaNoHistory.
  ///
  /// In es, this message translates to:
  /// **'Sin comandos recientes'**
  String get vigiaNoHistory;

  /// No description provided for @vigiaToolsWait.
  ///
  /// In es, this message translates to:
  /// **'Las herramientas estarán disponibles cuando la sesión esté lista.'**
  String get vigiaToolsWait;

  /// No description provided for @vigiaHistoryOff.
  ///
  /// In es, this message translates to:
  /// **'El historial está desactivado en este equipo.'**
  String get vigiaHistoryOff;

  /// No description provided for @vigiaConnectionInfo.
  ///
  /// In es, this message translates to:
  /// **'Datos de conexión'**
  String get vigiaConnectionInfo;

  /// No description provided for @vigiaSessionActions.
  ///
  /// In es, this message translates to:
  /// **'Acciones de la sesión'**
  String get vigiaSessionActions;

  /// No description provided for @vigiaNoSnippetBody.
  ///
  /// In es, this message translates to:
  /// **'Guarda los comandos que usas a menudo para tenerlos a mano.'**
  String get vigiaNoSnippetBody;

  /// No description provided for @vigiaTerminalSize.
  ///
  /// In es, this message translates to:
  /// **'Tamaño de letra'**
  String get vigiaTerminalSize;

  /// No description provided for @vigiaShortHistory.
  ///
  /// In es, this message translates to:
  /// **'Historial'**
  String get vigiaShortHistory;

  /// No description provided for @vigiaWorkspacesActions.
  ///
  /// In es, this message translates to:
  /// **'Acciones del espacio'**
  String get vigiaWorkspacesActions;

  /// No description provided for @vigiaSettingsTerminal.
  ///
  /// In es, this message translates to:
  /// **'Ajustes del terminal'**
  String get vigiaSettingsTerminal;

  /// No description provided for @vigiaNewSpace.
  ///
  /// In es, this message translates to:
  /// **'Nuevo espacio'**
  String get vigiaNewSpace;

  /// No description provided for @vigiaOpenSpace.
  ///
  /// In es, this message translates to:
  /// **'Abrir espacio'**
  String get vigiaOpenSpace;

  /// No description provided for @vigiaChooseTargets.
  ///
  /// In es, this message translates to:
  /// **'Elige los hosts que se abrirán en pestañas nuevas. Guardar el espacio no inicia ninguna conexión.'**
  String get vigiaChooseTargets;

  /// No description provided for @vigiaWorkspacesIntro.
  ///
  /// In es, this message translates to:
  /// **'Organiza sesiones en pestañas y paneles. Comprueba los destinos y sus entornos antes de abrirlos juntos.'**
  String get vigiaWorkspacesIntro;

  /// No description provided for @vigiaReviewSpace.
  ///
  /// In es, this message translates to:
  /// **'Se abrirán sesiones nuevas junto a las que ya tienes. Comprueba los destinos antes de continuar.'**
  String get vigiaReviewSpace;

  /// No description provided for @vigiaSpaceMissing.
  ///
  /// In es, this message translates to:
  /// **'Los hosts eliminados no se conectarán. Sus paneles quedarán vacíos y sus pestañas de archivos se omitirán.'**
  String get vigiaSpaceMissing;

  /// No description provided for @vigiaSpaceChanged.
  ///
  /// In es, this message translates to:
  /// **'El espacio ha cambiado. Vuelve a abrirlo para revisar los destinos.'**
  String get vigiaSpaceChanged;

  /// No description provided for @vigiaSpaceNumber.
  ///
  /// In es, this message translates to:
  /// **'Pestaña {number}'**
  String vigiaSpaceNumber(int number);

  /// No description provided for @vigiaAdditionalTargets.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 destino más} other{{count} destinos más}}'**
  String vigiaAdditionalTargets(int count);

  /// No description provided for @vigiaSaveTabs.
  ///
  /// In es, this message translates to:
  /// **'Guardar pestañas'**
  String get vigiaSaveTabs;

  /// No description provided for @vigiaSpacesEmpty.
  ///
  /// In es, this message translates to:
  /// **'Crea un espacio con los hosts de tu biblioteca o guarda las pestañas abiertas para recuperar su disposición.'**
  String get vigiaSpacesEmpty;

  /// No description provided for @vigiaNoTargets.
  ///
  /// In es, this message translates to:
  /// **'Añade un host a tu biblioteca para poder elegirlo aquí.'**
  String get vigiaNoTargets;

  /// No description provided for @vigiaFavoriteNote.
  ///
  /// In es, this message translates to:
  /// **'muestra este host en Inicio'**
  String get vigiaFavoriteNote;

  /// No description provided for @vigiaSnippetGuide.
  ///
  /// In es, this message translates to:
  /// **'Usa {keys} para elegir un snippet. Al ejecutarlo, revisa el destino y si se añadirá Intro. El panel lateral del terminal solo inserta el texto.'**
  String vigiaSnippetGuide(String keys);

  /// No description provided for @vigiaSnippetChanged.
  ///
  /// In es, this message translates to:
  /// **'La sesión elegida ya no está activa. Vuelve a seleccionar un destino.'**
  String get vigiaSnippetChanged;

  /// No description provided for @vigiaInsertText.
  ///
  /// In es, this message translates to:
  /// **'Insertar'**
  String get vigiaInsertText;

  /// No description provided for @vigiaSendText.
  ///
  /// In es, this message translates to:
  /// **'Enviar'**
  String get vigiaSendText;

  /// No description provided for @vigiaOnboardTitle.
  ///
  /// In es, this message translates to:
  /// **'Tu terminal SSH'**
  String get vigiaOnboardTitle;

  /// No description provided for @vigiaOnboardIntro.
  ///
  /// In es, this message translates to:
  /// **'El vault es tu almacén de claves y conexiones. Elige cómo protegerlo en este equipo.'**
  String get vigiaOnboardIntro;

  /// No description provided for @vigiaPlainConfirm.
  ///
  /// In es, this message translates to:
  /// **'¿Continuar sin cifrar el vault?'**
  String get vigiaPlainConfirm;

  /// No description provided for @vigiaPlainWarning.
  ///
  /// In es, this message translates to:
  /// **'Cualquiera con acceso a los archivos de tu usuario podrá leer tus datos. Puedes volver y elegir una opción con cifrado.'**
  String get vigiaPlainWarning;

  /// No description provided for @vigiaStartRecovery.
  ///
  /// In es, this message translates to:
  /// **'Recuperar con el kit'**
  String get vigiaStartRecovery;

  /// No description provided for @vigiaLockedBody.
  ///
  /// In es, this message translates to:
  /// **'Introduce la contraseña de tu vault para volver a Vaelik.'**
  String get vigiaLockedBody;

  /// No description provided for @vigiaRecoveryHelp.
  ///
  /// In es, this message translates to:
  /// **'Usa el kit de recuperación que guardaste al proteger tu vault.'**
  String get vigiaRecoveryHelp;

  /// No description provided for @vigiaAccountPreview.
  ///
  /// In es, this message translates to:
  /// **'Cuenta y Sync · Demo'**
  String get vigiaAccountPreview;

  /// No description provided for @vigiaRecipients.
  ///
  /// In es, this message translates to:
  /// **'Destinos de difusión'**
  String get vigiaRecipients;

  /// No description provided for @vigiaBroadcastCount.
  ///
  /// In es, this message translates to:
  /// **'Difusión · {on}/{total}'**
  String vigiaBroadcastCount(int on, int total);

  /// No description provided for @vigiaLeaveBroadcast.
  ///
  /// In es, this message translates to:
  /// **'Salir'**
  String get vigiaLeaveBroadcast;

  /// No description provided for @vigiaOrganization.
  ///
  /// In es, this message translates to:
  /// **'Organización'**
  String get vigiaOrganization;

  /// No description provided for @vigiaAnotherLocal.
  ///
  /// In es, this message translates to:
  /// **'Otra terminal local'**
  String get vigiaAnotherLocal;

  /// No description provided for @vigiaMoreSettings.
  ///
  /// In es, this message translates to:
  /// **'Más opciones'**
  String get vigiaMoreSettings;

  /// No description provided for @vigiaMoveHere.
  ///
  /// In es, this message translates to:
  /// **'Mover una pestaña aquí'**
  String get vigiaMoveHere;

  /// No description provided for @vigiaRepeatSession.
  ///
  /// In es, this message translates to:
  /// **'Repetir el origen'**
  String get vigiaRepeatSession;

  /// No description provided for @vigiaSplitTitle.
  ///
  /// In es, this message translates to:
  /// **'Abrir en este panel'**
  String get vigiaSplitTitle;

  /// No description provided for @vigiaResumeSession.
  ///
  /// In es, this message translates to:
  /// **'Volver a la sesión'**
  String get vigiaResumeSession;

  /// No description provided for @vigiaPalettePrompt.
  ///
  /// In es, this message translates to:
  /// **'Busca un host, una pestaña o un comando…'**
  String get vigiaPalettePrompt;

  /// No description provided for @vigiaNewTo.
  ///
  /// In es, this message translates to:
  /// **'Nueva conexión a {host}'**
  String vigiaNewTo(String host);

  /// No description provided for @vigiaPaletteRun.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar'**
  String get vigiaPaletteRun;

  /// No description provided for @vigiaPaletteNoMatch.
  ///
  /// In es, this message translates to:
  /// **'Prueba con otro nombre o dirección.'**
  String get vigiaPaletteNoMatch;

  /// No description provided for @vigiaTabAt.
  ///
  /// In es, this message translates to:
  /// **'Pestaña {n}'**
  String vigiaTabAt(int n);

  /// No description provided for @vigiaCancelled.
  ///
  /// In es, this message translates to:
  /// **'Conexión cancelada'**
  String get vigiaCancelled;

  /// No description provided for @vigiaUntrusted.
  ///
  /// In es, this message translates to:
  /// **'Has rechazado la clave de {host}. Vaelik ha cancelado la conexión sin guardar la clave.'**
  String vigiaUntrusted(String host);

  /// No description provided for @vigiaBackHosts.
  ///
  /// In es, this message translates to:
  /// **'Volver a Hosts'**
  String get vigiaBackHosts;

  /// No description provided for @vigiaCheckTarget.
  ///
  /// In es, this message translates to:
  /// **'Revisar destino'**
  String get vigiaCheckTarget;

  /// No description provided for @vigiaCheckAddress.
  ///
  /// In es, this message translates to:
  /// **'Comprueba la dirección y el puerto antes de volver a conectar.'**
  String get vigiaCheckAddress;

  /// No description provided for @vigiaDenied.
  ///
  /// In es, this message translates to:
  /// **'No se ha verificado la identidad'**
  String get vigiaDenied;

  /// No description provided for @vigiaCancelledNote.
  ///
  /// In es, this message translates to:
  /// **'Se detuvo el intento. Puedes volver a conectar cuando quieras.'**
  String get vigiaCancelledNote;

  /// No description provided for @vigiaCloseGroup.
  ///
  /// In es, this message translates to:
  /// **'Cerrar la pestaña y sus {count} paneles'**
  String vigiaCloseGroup(int count);

  /// No description provided for @vigiaCloseTabNamed.
  ///
  /// In es, this message translates to:
  /// **'Cerrar pestaña «{tab}»'**
  String vigiaCloseTabNamed(String tab);

  /// No description provided for @vigiaWholeTabNamed.
  ///
  /// In es, this message translates to:
  /// **'Cerrar pestaña «{tab}» con {count} paneles'**
  String vigiaWholeTabNamed(String tab, int count);

  /// No description provided for @vigiaClosePrompt.
  ///
  /// In es, this message translates to:
  /// **'¿Cerrar {count, plural, =1{esta pestaña} other{las {count} pestañas}}?'**
  String vigiaClosePrompt(int count);

  /// No description provided for @vigiaCloseAffected.
  ///
  /// In es, this message translates to:
  /// **'{panes, plural, =1{Se cerrará 1 panel} other{Se cerrarán {panes} paneles}} con {sessions, plural, =1{1 sesión activa} other{{sessions} sesiones activas}}.'**
  String vigiaCloseAffected(int panes, int sessions);

  /// No description provided for @vigiaReopenNotice.
  ///
  /// In es, this message translates to:
  /// **'Al reabrir la disposición se crean conexiones nuevas. Los procesos en curso pueden detenerse.'**
  String get vigiaReopenNotice;

  /// No description provided for @vigiaReopenLayout.
  ///
  /// In es, this message translates to:
  /// **'Reabrir con conexiones nuevas'**
  String get vigiaReopenLayout;

  /// No description provided for @vigiaCloseShortcut.
  ///
  /// In es, this message translates to:
  /// **'Cerrar el panel activo o la pestaña si no hay división'**
  String get vigiaCloseShortcut;

  /// No description provided for @vigiaClosePanePrompt.
  ///
  /// In es, this message translates to:
  /// **'¿Cerrar el panel «{name}»?'**
  String vigiaClosePanePrompt(String name);

  /// No description provided for @vigiaCloseTabPrompt.
  ///
  /// In es, this message translates to:
  /// **'¿Cerrar la pestaña «{name}»?'**
  String vigiaCloseTabPrompt(String name);

  /// No description provided for @vigiaMenuSession.
  ///
  /// In es, this message translates to:
  /// **'Sesión'**
  String get vigiaMenuSession;

  /// No description provided for @vigiaMenuPane.
  ///
  /// In es, this message translates to:
  /// **'Panel'**
  String get vigiaMenuPane;

  /// No description provided for @vigiaMoveTabLeft.
  ///
  /// In es, this message translates to:
  /// **'Mover pestaña a la izquierda'**
  String get vigiaMoveTabLeft;

  /// No description provided for @vigiaMoveTabRight.
  ///
  /// In es, this message translates to:
  /// **'Mover pestaña a la derecha'**
  String get vigiaMoveTabRight;

  /// No description provided for @vigiaGoLeft.
  ///
  /// In es, this message translates to:
  /// **'Ir al panel izquierdo'**
  String get vigiaGoLeft;

  /// No description provided for @vigiaGoRight.
  ///
  /// In es, this message translates to:
  /// **'Ir al panel derecho'**
  String get vigiaGoRight;

  /// No description provided for @vigiaGoUp.
  ///
  /// In es, this message translates to:
  /// **'Ir al panel superior'**
  String get vigiaGoUp;

  /// No description provided for @vigiaGoDown.
  ///
  /// In es, this message translates to:
  /// **'Ir al panel inferior'**
  String get vigiaGoDown;

  /// No description provided for @vigiaLocalPort.
  ///
  /// In es, this message translates to:
  /// **'Puerto local'**
  String get vigiaLocalPort;

  /// No description provided for @vigiaServerPort.
  ///
  /// In es, this message translates to:
  /// **'Puerto remoto'**
  String get vigiaServerPort;

  /// No description provided for @vigiaDestinationPort.
  ///
  /// In es, this message translates to:
  /// **'Puerto de destino'**
  String get vigiaDestinationPort;

  /// No description provided for @vigiaTunnelIntroLocal.
  ///
  /// In es, this message translates to:
  /// **'Abre un puerto en este equipo para acceder a un servicio a través de SSH.'**
  String get vigiaTunnelIntroLocal;

  /// No description provided for @vigiaTunnelIntroRemote.
  ///
  /// In es, this message translates to:
  /// **'Expón en el servidor un servicio accesible desde este equipo.'**
  String get vigiaTunnelIntroRemote;

  /// No description provided for @vigiaTunnelIntroProxy.
  ///
  /// In es, this message translates to:
  /// **'Crea un proxy SOCKS5 en este equipo. El host SSH se conecta a los destinos que elija cada aplicación.'**
  String get vigiaTunnelIntroProxy;

  /// No description provided for @vigiaTunnelHost.
  ///
  /// In es, this message translates to:
  /// **'Host SSH'**
  String get vigiaTunnelHost;

  /// No description provided for @vigiaTunnelComplete.
  ///
  /// In es, this message translates to:
  /// **'Elige un host e indica los dos puertos y el destino.'**
  String get vigiaTunnelComplete;

  /// No description provided for @vigiaTunnelPorts.
  ///
  /// In es, this message translates to:
  /// **'Indica los dos puertos y el destino.'**
  String get vigiaTunnelPorts;

  /// No description provided for @vigiaTunnelProxy.
  ///
  /// In es, this message translates to:
  /// **'Elige un host y completa el puerto local.'**
  String get vigiaTunnelProxy;

  /// No description provided for @vigiaTunnelListen.
  ///
  /// In es, this message translates to:
  /// **'Indica el puerto local para el proxy.'**
  String get vigiaTunnelListen;

  /// No description provided for @vigiaOpenWithHost.
  ///
  /// In es, this message translates to:
  /// **'Abrir al conectar con el host'**
  String get vigiaOpenWithHost;

  /// No description provided for @vigiaSnippetEditor.
  ///
  /// In es, this message translates to:
  /// **'Elige cómo enviar el comando. Guardarlo no lo ejecuta.'**
  String get vigiaSnippetEditor;

  /// No description provided for @vigiaSnippetMode.
  ///
  /// In es, this message translates to:
  /// **'Al enviar'**
  String get vigiaSnippetMode;

  /// No description provided for @vigiaSnippetReview.
  ///
  /// In es, this message translates to:
  /// **'Insertar para revisar'**
  String get vigiaSnippetReview;

  /// No description provided for @vigiaSnippetExecute.
  ///
  /// In es, this message translates to:
  /// **'Ejecutar al enviar'**
  String get vigiaSnippetExecute;

  /// No description provided for @vigiaSnippetReviewNote.
  ///
  /// In es, this message translates to:
  /// **'Vaelik inserta el texto sin añadir Intro. Revisa los saltos de línea antes de pegarlo.'**
  String get vigiaSnippetReviewNote;

  /// No description provided for @vigiaSnippetExecuteNote.
  ///
  /// In es, this message translates to:
  /// **'Vaelik añade Intro al final del comando. Comprueba los destinatarios antes de enviarlo.'**
  String get vigiaSnippetExecuteNote;

  /// No description provided for @vigiaSnippetNoTargets.
  ///
  /// In es, this message translates to:
  /// **'El destino se elige al enviar. Ahora solo se guardará el snippet.'**
  String get vigiaSnippetNoTargets;

  /// No description provided for @vigiaSnippetPreview.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 destinatario en la sesión actual} other{{count} destinatarios en la sesión actual}}'**
  String vigiaSnippetPreview(int count);

  /// No description provided for @vigiaCommandExample.
  ///
  /// In es, this message translates to:
  /// **'uptime'**
  String get vigiaCommandExample;

  /// No description provided for @vigiaLogSessions.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 sesión} other{{count} sesiones}}'**
  String vigiaLogSessions(int count);

  /// No description provided for @vigiaRecordings.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 grabación} other{{count} grabaciones}}'**
  String vigiaRecordings(int count);

  /// No description provided for @vigiaWithRecording.
  ///
  /// In es, this message translates to:
  /// **'Con grabación'**
  String get vigiaWithRecording;

  /// No description provided for @vigiaLogsRecords.
  ///
  /// In es, this message translates to:
  /// **'Cada sesión conserva el destino, la hora y la duración. Solo las grabaciones guardan lo que aparece en pantalla.'**
  String get vigiaLogsRecords;

  /// No description provided for @vigiaLogsSeparate.
  ///
  /// In es, this message translates to:
  /// **'El historial de comandos se gestiona por separado. Las exportaciones de grabaciones pueden contener datos visibles en el terminal y quedan fuera del vault.'**
  String get vigiaLogsSeparate;

  /// No description provided for @vigiaLogsDelete.
  ///
  /// In es, this message translates to:
  /// **'Se borrarán las entradas cerradas y sus grabaciones, incluidas las guardadas. Se conservan las sesiones abiertas, el historial de comandos y los archivos exportados. No se puede deshacer.'**
  String get vigiaLogsDelete;

  /// No description provided for @vigiaLogsNoRecording.
  ///
  /// In es, this message translates to:
  /// **'Solo se guardaron los datos de la sesión. No hay grabación para reproducir o exportar.'**
  String get vigiaLogsNoRecording;

  /// No description provided for @vigiaEmptyTunnels.
  ///
  /// In es, this message translates to:
  /// **'Conecta un puerto de este equipo con un servicio a través de un host SSH.'**
  String get vigiaEmptyTunnels;

  /// No description provided for @vigiaNoTunnelHosts.
  ///
  /// In es, this message translates to:
  /// **'Añade un host SSH o importa tu configuración para crear el primer túnel.'**
  String get vigiaNoTunnelHosts;

  /// No description provided for @vigiaEmptyIdentity.
  ///
  /// In es, this message translates to:
  /// **'Guarda el usuario y las claves que compartan varios hosts.'**
  String get vigiaEmptyIdentity;

  /// No description provided for @vigiaEmptyKeys.
  ///
  /// In es, this message translates to:
  /// **'Crea un par de claves o importa una clave que ya uses para conectarte.'**
  String get vigiaEmptyKeys;

  /// No description provided for @vigiaNoSpaceHosts.
  ///
  /// In es, this message translates to:
  /// **'Añade un host o abre una sesión para guardar tu primer espacio.'**
  String get vigiaNoSpaceHosts;

  /// No description provided for @vigiaSaveLayout.
  ///
  /// In es, this message translates to:
  /// **'Guarda ahora las pestañas y los paneles que tienes abiertos.'**
  String get vigiaSaveLayout;

  /// No description provided for @vigiaSnippetVariables.
  ///
  /// In es, this message translates to:
  /// **'Usa {example} para pedir un valor al enviar el comando.'**
  String vigiaSnippetVariables(String example);

  /// No description provided for @vigiaBuiltins.
  ///
  /// In es, this message translates to:
  /// **'Variables del destino'**
  String get vigiaBuiltins;

  /// No description provided for @vigiaSnippetSecrets.
  ///
  /// In es, this message translates to:
  /// **'Evita guardar secretos en el comando. Vaelik guarda el texto tal como lo escribes.'**
  String get vigiaSnippetSecrets;

  /// No description provided for @vigiaBuild.
  ///
  /// In es, this message translates to:
  /// **'{version} · Compilación {build}'**
  String vigiaBuild(String version, int build);

  /// No description provided for @vigiaNewsTitle.
  ///
  /// In es, this message translates to:
  /// **'Tu espacio de trabajo'**
  String get vigiaNewsTitle;

  /// No description provided for @vigiaNewsBody.
  ///
  /// In es, this message translates to:
  /// **'Retoma una sesión desde Inicio. En Hosts, selecciona una fila para ver el servidor y su entorno antes de conectar. En el terminal, abre Herramientas para insertar un snippet o consultar el historial.'**
  String get vigiaNewsBody;

  /// No description provided for @vigiaNewsReport.
  ///
  /// In es, this message translates to:
  /// **'Para informar de un problema, abre Ajustes › Acerca de Vaelik. Podrás revisar y copiar un informe de diagnóstico.'**
  String get vigiaNewsReport;

  /// No description provided for @vigiaNewsOlder.
  ///
  /// In es, this message translates to:
  /// **'Ver cambios anteriores'**
  String get vigiaNewsOlder;

  /// No description provided for @vigiaLogsOff.
  ///
  /// In es, this message translates to:
  /// **'Sin grabación'**
  String get vigiaLogsOff;

  /// No description provided for @vigiaLogsPlay.
  ///
  /// In es, this message translates to:
  /// **'Abrir grabación'**
  String get vigiaLogsPlay;

  /// No description provided for @vigiaLogsHere.
  ///
  /// In es, this message translates to:
  /// **'Abrir en este punto'**
  String get vigiaLogsHere;

  /// No description provided for @vigiaLogsSearch.
  ///
  /// In es, this message translates to:
  /// **'Busca comandos y texto en las grabaciones'**
  String get vigiaLogsSearch;

  /// No description provided for @vigiaLogsSearchNote.
  ///
  /// In es, this message translates to:
  /// **'La búsqueda solo incluye el texto de las grabaciones. Las sesiones grabadas en tmux, GNU Screen o Mosh se pueden reproducir, pero no se pueden buscar por texto.'**
  String get vigiaLogsSearchNote;

  /// No description provided for @vigiaLogsSaved.
  ///
  /// In es, this message translates to:
  /// **'Las sesiones marcadas como guardadas se conservan aunque se supere el límite de tiempo o espacio.'**
  String get vigiaLogsSaved;

  /// No description provided for @vigiaLogsExpiry.
  ///
  /// In es, this message translates to:
  /// **'El límite de espacio puede adelantar la eliminación de las sesiones más antiguas. Las guardadas se conservan.'**
  String get vigiaLogsExpiry;

  /// No description provided for @vigiaImportIntro.
  ///
  /// In es, this message translates to:
  /// **'Revisa los hosts antes de guardarlos. El archivo de origen queda intacto y las contraseñas se omiten.'**
  String get vigiaImportIntro;

  /// No description provided for @vigiaImportFile.
  ///
  /// In es, this message translates to:
  /// **'Elegir archivo…'**
  String get vigiaImportFile;

  /// No description provided for @vigiaImportDrop.
  ///
  /// In es, this message translates to:
  /// **'También puedes arrastrar aquí un archivo o una carpeta. Vaelik reconoce el formato.'**
  String get vigiaImportDrop;

  /// No description provided for @vigiaImportFormats.
  ///
  /// In es, this message translates to:
  /// **'CSV, PuTTY, KiTTY, MobaXterm, SecureCRT y Tabby'**
  String get vigiaImportFormats;

  /// No description provided for @vigiaImportGuide.
  ///
  /// In es, this message translates to:
  /// **'Cómo exportar los datos'**
  String get vigiaImportGuide;

  /// No description provided for @vigiaImportBackups.
  ///
  /// In es, this message translates to:
  /// **'Para restaurar una copia .vaelik, abre Ajustes › Seguridad. La restauración requiere un vault vacío.'**
  String get vigiaImportBackups;

  /// No description provided for @vigiaImportOne.
  ///
  /// In es, this message translates to:
  /// **'Selecciona un solo archivo o una sola carpeta para revisar su contenido.'**
  String get vigiaImportOne;

  /// No description provided for @vigiaImportUnavailable.
  ///
  /// In es, this message translates to:
  /// **'No se pudo abrir el selector del sistema. Vuelve a intentarlo o arrastra el archivo aquí.'**
  String get vigiaImportUnavailable;

  /// No description provided for @vigiaImportNone.
  ///
  /// In es, this message translates to:
  /// **'No se han encontrado configuraciones compatibles en este equipo.'**
  String get vigiaImportNone;

  /// No description provided for @vigiaPreviewPick.
  ///
  /// In es, this message translates to:
  /// **'{selected} de {total} para importar'**
  String vigiaPreviewPick(int selected, int total);

  /// No description provided for @vigiaContrastText.
  ///
  /// In es, this message translates to:
  /// **'Texto normal del terminal sobre su fondo · {ratio}:1. Cumple el objetivo de 4,5:1.'**
  String vigiaContrastText(String ratio);

  /// No description provided for @vigiaContrastLow.
  ///
  /// In es, this message translates to:
  /// **'Texto normal del terminal sobre su fondo · {ratio}:1. Está por debajo de 4,5:1.'**
  String vigiaContrastLow(String ratio);

  /// No description provided for @vigiaSnippetParameters.
  ///
  /// In es, this message translates to:
  /// **'{count, plural, =1{1 variable} other{{count} variables}}'**
  String vigiaSnippetParameters(int count);

  /// No description provided for @vigiaGuideStart.
  ///
  /// In es, this message translates to:
  /// **'Primeros pasos'**
  String get vigiaGuideStart;

  /// No description provided for @vigiaGuideGo.
  ///
  /// In es, this message translates to:
  /// **'Ir a Inicio'**
  String get vigiaGuideGo;

  /// No description provided for @vigiaGuideConnect.
  ///
  /// In es, this message translates to:
  /// **'Escribe la dirección de un servidor o guarda un host.'**
  String get vigiaGuideConnect;

  /// No description provided for @vigiaGuideImport.
  ///
  /// In es, this message translates to:
  /// **'Importar hosts'**
  String get vigiaGuideImport;

  /// No description provided for @vigiaGuideImportHint.
  ///
  /// In es, this message translates to:
  /// **'Revisa tu configuración SSH o un archivo de otra aplicación.'**
  String get vigiaGuideImportHint;

  /// No description provided for @vigiaGuideRestore.
  ///
  /// In es, this message translates to:
  /// **'Restaurar una copia'**
  String get vigiaGuideRestore;

  /// No description provided for @vigiaGuideRestoreHint.
  ///
  /// In es, this message translates to:
  /// **'Recupera tus datos de Vaelik antes de añadir hosts.'**
  String get vigiaGuideRestoreHint;

  /// No description provided for @vigiaGuidePersonalize.
  ///
  /// In es, this message translates to:
  /// **'Elegir aspecto'**
  String get vigiaGuidePersonalize;

  /// No description provided for @vigiaGuideTheme.
  ///
  /// In es, this message translates to:
  /// **'Elige el aspecto de Vaelik'**
  String get vigiaGuideTheme;

  /// No description provided for @vigiaGuideShortcuts.
  ///
  /// In es, this message translates to:
  /// **'Atajos de teclado'**
  String get vigiaGuideShortcuts;

  /// No description provided for @vigiaSetupVault.
  ///
  /// In es, this message translates to:
  /// **'Crear contraseña y kit'**
  String get vigiaSetupVault;

  /// No description provided for @vigiaPrepareKit.
  ///
  /// In es, this message translates to:
  /// **'Preparar kit'**
  String get vigiaPrepareKit;

  /// No description provided for @vigiaCheckKit.
  ///
  /// In es, this message translates to:
  /// **'Comprueba tu kit'**
  String get vigiaCheckKit;

  /// No description provided for @vigiaCheckKitHint.
  ///
  /// In es, this message translates to:
  /// **'Escribe los grupos 3 y 12 de la copia que guardaste. Esta comprobación confirma que puedes leerla.'**
  String get vigiaCheckKitHint;

  /// No description provided for @vigiaVaultScope.
  ///
  /// In es, this message translates to:
  /// **'El vault protege tus hosts, claves, credenciales, historial, conexiones recientes y registros. Vaelik solo copia archivos SSH externos si se lo pides.'**
  String get vigiaVaultScope;

  /// No description provided for @vigiaVaultCompatibility.
  ///
  /// In es, this message translates to:
  /// **'Al confirmar el kit se activará el cifrado. Las versiones antiguas no podrán abrir el vault y Vaelik no creará una copia sin cifrar.'**
  String get vigiaVaultCompatibility;

  /// No description provided for @vigiaSystemBody.
  ///
  /// In es, this message translates to:
  /// **'Vaelik ejecutará un comando en «{name}» para leer /etc/os-release e identificar el sistema. Lo hará ahora si hay una sesión y en las próximas conexiones. Puedes desactivarlo en los ajustes del host.'**
  String vigiaSystemBody(String name);

  /// No description provided for @vigiaSystemEnable.
  ///
  /// In es, this message translates to:
  /// **'Activar lectura'**
  String get vigiaSystemEnable;

  /// No description provided for @vigiaHostChanged.
  ///
  /// In es, this message translates to:
  /// **'El host ha cambiado. Vuelve a abrir la ficha para revisar el destino.'**
  String get vigiaHostChanged;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'es'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
