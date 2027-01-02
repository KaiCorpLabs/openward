// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get about => 'About';

  @override
  String get accessibility => 'Accessibility';

  @override
  String get add => 'Add';

  @override
  String get addCertificate => '+ Add a certificate';

  @override
  String get addFavorite => 'Add to favorites';

  @override
  String get addKeyEllipsis => 'Add a key…';

  @override
  String get addressInvalid =>
      'Type only the server\'s name or address, without spaces.';

  @override
  String get addressWithPassword =>
      'Take the password out of the address: you are asked for it when connecting. If the user has a “:”, save the host and type it in its own field.';

  @override
  String get addSavedHost => 'Add a saved host';

  @override
  String get addTag => 'Add';

  @override
  String get address => 'Address';

  @override
  String get addressHint => 'server.example.com or 10.0.0.5';

  @override
  String get advanced => 'Advanced';

  @override
  String get advancedList =>
      'proxy, host keys, persistent session, Mosh, terminal, variables, snippet on connect, checks, agent and its forwarding';

  @override
  String get advancedListSerial =>
      'terminal, snippet on connect and session log';

  @override
  String get advancedListTelnet =>
      'proxy, terminal, session log and time to connect';

  @override
  String advancedSetHere(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count set here',
      one: '1 set here',
    );
    return '$_temp0';
  }

  @override
  String get agent => 'SSH agent';

  @override
  String get agentForward => 'Forward the agent';

  @override
  String get agentForwardInfo =>
      'Yes: this server can use your keys while you are connected';

  @override
  String get agentForwardNote =>
      'While you are connected, that server and whoever runs it can use your agent’s keys. Turn it on only if you trust it.';

  @override
  String get agentNone => 'None';

  @override
  String get agentOtherSocket => 'Another socket';

  @override
  String get agentShort => 'Agent';

  @override
  String get agentSocket => 'Another socket…';

  @override
  String get agentSystem => 'The system\'s';

  @override
  String agoDays(int count) {
    return '$count d ago';
  }

  @override
  String agoHours(int count) {
    return '$count h ago';
  }

  @override
  String agoMinutes(int count) {
    return '$count min ago';
  }

  @override
  String get agoNow => 'now';

  @override
  String allCount(int count) {
    return 'All · $count';
  }

  @override
  String get alreadyImported => 'already imported';

  @override
  String get alreadyUses => 'Already uses it';

  @override
  String get alsoOnThisComputer => 'Also on this computer';

  @override
  String announceClosed(String name) {
    return '$name: disconnected';
  }

  @override
  String announceAnswering(String name) {
    return '$name is answering again';
  }

  @override
  String announceConnected(String name) {
    return '$name: connected';
  }

  @override
  String announceLogStopped(String name, String what) {
    return '$name: $what. What appears is no longer kept';
  }

  @override
  String announceFailed(String name, String why) {
    return '$name: could not connect. $why';
  }

  @override
  String get announceOutput => 'Read new output aloud';

  @override
  String get announceOutputHelp =>
      'With a screen reader, says what appears in the terminal once it stops, just as it is shown: a password that a program prints too. Not in full-screen programs.';

  @override
  String announceOutputMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more lines above',
      one: '1 more line above',
    );
    return '$_temp0';
  }

  @override
  String announcePrompt(String name) {
    return '$name asks something before going on';
  }

  @override
  String announceReconnecting(String name) {
    return '$name: dropped, reconnecting';
  }

  @override
  String announceTransferFailed(String name, String why) {
    return '“$name” was not copied: $why';
  }

  @override
  String announceTransfersDone(int failed) {
    String _temp0 = intl.Intl.pluralLogic(
      failed,
      locale: localeName,
      other: 'Transfers finished, $failed failed',
      one: 'Transfers finished, 1 failed',
      zero: 'Transfers finished',
    );
    return '$_temp0';
  }

  @override
  String announceTunnelFailed(String name, String why) {
    return 'The tunnel “$name” did not open: $why';
  }

  @override
  String announceTunnelLost(String name) {
    return 'The tunnel “$name” dropped';
  }

  @override
  String announceTunnelOpen(String name, int port) {
    return 'Tunnel “$name” open on port $port';
  }

  @override
  String announceTunnelWaiting(String name, String host) {
    return 'The tunnel “$name” dropped and is waiting: logging in to $host asks for something only you can answer';
  }

  @override
  String get anyDestination => 'Any destination';

  @override
  String get appearanceStepBody => 'You can change it any time in Settings.';

  @override
  String get appearanceStepTitle => 'How do you want it to look?';

  @override
  String get apply => 'Apply';

  @override
  String get asSystem => 'As the system';

  @override
  String get asTyped => 'as typed, without saving it';

  @override
  String get askedWhenRun => 'Asked when it runs';

  @override
  String get askedWhenRunHint => 'Comes from what you write between braces.';

  @override
  String get asks => 'Asks';

  @override
  String asksNothing(String example) {
    return 'It asks nothing. Write $example where it should ask.';
  }

  @override
  String get autocomplete => 'Suggest as you type';

  @override
  String get autocompleteHelp =>
      'In gray, what comes next: from this host\'s history, the snippets and some common commands. → or End takes it. All on this device, without the network. Nothing in editors, inside tmux, GNU Screen or Mosh, or when a password is asked.';

  @override
  String get autocompleteNeedsHistory =>
      'It needs the command history (Settings › Logs).';

  @override
  String awayFor(String time) {
    return 'away for $time';
  }

  @override
  String get back => 'Back';

  @override
  String backAgain(String host) {
    return 'Connected to $host again';
  }

  @override
  String get backspaceControlH => 'Control-H (^H)';

  @override
  String get backspaceDelete => 'DEL (^?), today\'s';

  @override
  String get backspaceLabel => 'Backspace';

  @override
  String get backspaceNote =>
      'If the server writes ^? or ^H instead of deleting, change this.';

  @override
  String get badgeChanges => 'changes';

  @override
  String get badgeLeaves => 'leaves it';

  @override
  String get badgeNew => 'new';

  @override
  String get bellFlash => 'Flash on bell';

  @override
  String get bellFlashHelp =>
      'When a program rings the bell. A tab in the background is marked anyway.';

  @override
  String get bellRang => 'The bell rang';

  @override
  String get bracesWord => 'braces';

  @override
  String bringsTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'brings $count tunnels',
      one: 'brings 1 tunnel',
    );
    return '$_temp0';
  }

  @override
  String broadcastBanner(int count, int total, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Broadcast: what you type goes to $count of $total panes ($names).',
      one: 'Broadcast: what you type goes to 1 of $total panes ($names).',
    );
    return '$_temp0';
  }

  @override
  String broadcastExit(String keys) {
    return 'Stop $keys';
  }

  @override
  String get broadcastOff => 'Turn broadcast off';

  @override
  String get broadcastOn => 'Broadcast in this tab';

  @override
  String get broadcastPasteAlways =>
      'With broadcast, pasting always asks, even a single line.';

  @override
  String broadcastPasteBody(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'It goes to $names. They are $count lines, and each may run as it arrives.',
      one: 'It goes to $names. It is 1 line.',
    );
    return '$_temp0';
  }

  @override
  String broadcastPasteTitle(int total) {
    return 'Paste in $total panes at once?';
  }

  @override
  String broadcastStatus(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Broadcast · $count panes',
      one: 'Broadcast · 1 pane',
    );
    return '$_temp0';
  }

  @override
  String get bySsh => 'over SSH';

  @override
  String get brokenPanel => 'This part of the window has failed';

  @override
  String get cancel => 'Cancel';

  @override
  String cancelThese(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Don\'t copy these $count',
      one: 'Don\'t copy this one',
    );
    return '$_temp0';
  }

  @override
  String get cancelled => 'Cancelled.';

  @override
  String get certCriticalOptions =>
      'it sets conditions that Vaelik does not know';

  @override
  String checkingCopy(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Checking whether $count items are already at the destination…',
      one: 'Checking whether it is already at the destination…',
    );
    return '$_temp0';
  }

  @override
  String cannotConnect(String label) {
    return 'Could not connect to $label';
  }

  @override
  String certExpiredOn(String date) {
    return 'expired on $date';
  }

  @override
  String certExpiresIn(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days days',
      one: '1 day',
    );
    return 'runs out in $_temp0';
  }

  @override
  String get certForever => 'never expires';

  @override
  String get certNextToKey =>
      'Next to the key (-cert.pub): used without adding it.';

  @override
  String get certNoAuthority =>
      'no @cert-authority in known_hosts covers this host';

  @override
  String get certNotForHost => 'it was not issued for this name';

  @override
  String get certNotHost => 'it is not a host certificate';

  @override
  String get certOutOfDate => 'it has expired or is not valid yet';

  @override
  String certUntil(String date) {
    return 'until $date';
  }

  @override
  String get certUntrusted => 'it is not signed by a trusted authority';

  @override
  String get certificate => 'certificate';

  @override
  String get certificateExpired => 'expired certificate';

  @override
  String get certificateFiles => 'Certificates';

  @override
  String get certificateFilesHelp =>
      'One path per line. Empty: none. The one next to the key (-cert.pub) is used without adding it.';

  @override
  String get certificateFilesNone => 'None';

  @override
  String get certificateTitle => 'Certificate';

  @override
  String get change => 'Change';

  @override
  String get changedMeanwhile =>
      'Another change got there first: close and reopen the editor.';

  @override
  String checkNoAddress(String label) {
    return '$label has no address and was not imported.';
  }

  @override
  String checkNotImported(String label, String protocol) {
    return '$label uses $protocol and was not imported.';
  }

  @override
  String checkTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Check $count things',
      one: 'Check 1 thing',
    );
    return '$_temp0';
  }

  @override
  String checkWithoutKey(String label) {
    return '“$label” has no key now: its key is not in ~/.ssh.';
  }

  @override
  String checkKeyExposed(String path) {
    return '$path: other users of this computer can read this key. Change the permissions of the file.';
  }

  @override
  String get checkedFingerprint => 'I have checked the new fingerprint';

  @override
  String get choiceKeepBoth => 'Keep both';

  @override
  String get choiceNewer => 'Only if mine is newer';

  @override
  String get choiceReplace => 'Replace';

  @override
  String get choiceSkip => 'Skip';

  @override
  String get chooseExportedFile => 'Choose the exported file';

  @override
  String get chooseFile => 'Choose…';

  @override
  String get cipher => 'Cipher';

  @override
  String get clear => 'Reset';

  @override
  String get clearAction => 'Clear';

  @override
  String get clearFilter => 'Clear the filter';

  @override
  String get clearFailed => 'Clear failed';

  @override
  String get clearFinished => 'Clear finished';

  @override
  String clearHistory(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Clear $count commands',
      one: 'Clear 1 command',
      zero: 'Clear the history',
    );
    return '$_temp0';
  }

  @override
  String get clearHistoryBody =>
      'The commands the palette remembers are forgotten, on every host.';

  @override
  String get clearHistoryTitle => 'Clear the command history?';

  @override
  String clearRecent(int count) {
    return 'Clear ($count)';
  }

  @override
  String get clearRecentBody =>
      'The list on the start page and in the palette is emptied. Saved hosts do not change.';

  @override
  String get clearRecentTitle => 'Clear recent connections?';

  @override
  String get clearScrollback => 'Clear the scrollback';

  @override
  String get clearSelection => 'Clear the selection';

  @override
  String get close => 'Close';

  @override
  String get closeAction => 'Close';

  @override
  String closeMarkedMany(int count) {
    return 'Close $count connected sessions?';
  }

  @override
  String closeMarkedManyBody(String names) {
    return 'They are of marked environments: $names.';
  }

  @override
  String closeMarkedOne(String label) {
    return 'Close “$label”?';
  }

  @override
  String closeMarkedOneBody(String env) {
    return 'It is connected to a $env host: whatever runs in it is cut off.';
  }

  @override
  String get closeOtherTabs => 'Close the others';

  @override
  String get closePane => 'Close the pane';

  @override
  String get closeTab => 'Close tab';

  @override
  String closeTabs(int count) {
    return 'Close all $count';
  }

  @override
  String get closeTheTab => 'Close the tab';

  @override
  String get colModified => 'Modified';

  @override
  String get colName => 'Name';

  @override
  String get colPermissions => 'Permissions';

  @override
  String get colSize => 'Size';

  @override
  String get collapse => 'Collapse';

  @override
  String get colorBlue => 'Blue';

  @override
  String get colorBrightBlue => 'Bright blue';

  @override
  String get colorBrightCyan => 'Bright cyan';

  @override
  String get colorBrightGreen => 'Bright green';

  @override
  String get colorBrightMagenta => 'Bright magenta';

  @override
  String get colorBrightRed => 'Bright red';

  @override
  String get colorBrightYellow => 'Bright yellow';

  @override
  String get colorCyan => 'Cyan';

  @override
  String get colorGray => 'Gray';

  @override
  String get colorGreen => 'Green';

  @override
  String get colorMagenta => 'Magenta';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorPink => 'Pink';

  @override
  String get colorRed => 'Red';

  @override
  String get colorViolet => 'Violet';

  @override
  String get colorYellow => 'Yellow';

  @override
  String comebackLine(String time, String away) {
    return 'connected again at $time · away for $away · new terminal';
  }

  @override
  String get comingFromOther => 'Coming from PuTTY, MobaXterm or SecureCRT?';

  @override
  String get command => 'Command';

  @override
  String commandHint(String open, String escaped) {
    return 'Each line is sent as if typed. To write $open as it is, put $escaped.';
  }

  @override
  String get commandHistory => 'Command history';

  @override
  String commandHistoryHelp(String keys) {
    return 'What you run in terminals is kept on this computer (never in the vault), to find and run again with $keys. What the screen does not show, like a password, is never kept, nor what starts with a space. Inside tmux, GNU Screen or Mosh there is no history: Vaelik cannot follow what you type there.';
  }

  @override
  String get commandNotSent =>
      'This command was not sent. If you try again, it will not be sent:';

  @override
  String get commandPalette => 'Command palette';

  @override
  String get commandWaiting => 'Once connected, this command will be sent:';

  @override
  String get commandWaitingTyped =>
      'Once connected, this command will be left typed:';

  @override
  String get conflictChoose => '. Choose what to do with each:';

  @override
  String conflictCopy(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copy $count',
    );
    return '$_temp0';
  }

  @override
  String get conflictFile => 'File';

  @override
  String get conflictFolder => 'folder';

  @override
  String get conflictIn => 'In ';

  @override
  String get conflictLink => 'link';

  @override
  String get conflictMerge => 'the folders are merged';

  @override
  String get conflictMixed => 'a folder and a file cannot replace each other';

  @override
  String conflictReplace(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Replace $count',
    );
    return '$_temp0';
  }

  @override
  String conflictRest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '. The other $count are copied now. Choose what to do with each:',
      one: '. The other one is copied now. Choose what to do with each:',
    );
    return '$_temp0';
  }

  @override
  String get conflictSame => 'same size and date';

  @override
  String conflictSkip(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Skip all $count',
      one: 'Skip, do not copy it',
    );
    return '$_temp0';
  }

  @override
  String conflictSkipped(int count, String where) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count not copied: they were already on $where.',
      one: '1 not copied: it was already on $where.',
    );
    return '$_temp0';
  }

  @override
  String conflictAndSkip(String action, int count) {
    return '$action, skip $count';
  }

  @override
  String conflictTheirs(String where) {
    return 'On $where';
  }

  @override
  String conflictTheirsNewer(String where) {
    return 'the one on $where is newer';
  }

  @override
  String conflictTitle(int count, int total, String where) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count of the $total already exist on $where',
      one: '1 of the $total already exists on $where',
    );
    return '$_temp0';
  }

  @override
  String conflictTitleOne(String where) {
    return 'It already exists on $where';
  }

  @override
  String conflictUnasked(String where) {
    return 'Nothing was copied: something on $where already has the same name.';
  }

  @override
  String get connectionElsewhere =>
      'Nothing was done: the connection is now to another server or as another user.';

  @override
  String get conflictWhat => 'What to do';

  @override
  String get conflictYours => 'Yours';

  @override
  String get conflictYoursNewer => 'yours is newer';

  @override
  String get connect => 'Connect';

  @override
  String connectTimeoutAfter(int seconds) {
    return 'Gives up after $seconds s without an answer';
  }

  @override
  String get connectTimeoutLabel => 'Time to connect';

  @override
  String connectToAddress(String address) {
    return 'Connect to $address';
  }

  @override
  String get connectingEllipsis => 'Connecting…';

  @override
  String connectingTo(String label) {
    return 'Connecting to $label';
  }

  @override
  String get connectionDetails => 'Connection details';

  @override
  String get connectionHint =>
      'What you do not change here is inherited. The host\'s own comes first, then its identity, then its groups and, last, the defaults.';

  @override
  String connectionLost(String label, String why) {
    return 'The connection to $label was lost$why.';
  }

  @override
  String connectionLostTitle(String host) {
    return 'The connection to $host was lost';
  }

  @override
  String get continueLabel => 'Continue';

  @override
  String contrastFails(String ratio) {
    return 'Text contrast $ratio:1. Below AA (4.5:1).';
  }

  @override
  String contrastPasses(String ratio) {
    return 'Text contrast $ratio:1. Meets AA.';
  }

  @override
  String contrastWarning(String ratio) {
    return 'With this combination, some text falls short of the recommended contrast ($ratio:1).';
  }

  @override
  String get copy => 'Copy';

  @override
  String get copyAction => 'Copy';

  @override
  String get copyAddress => 'Copy address';

  @override
  String get copyFingerprint => 'Copy the fingerprint';

  @override
  String copyOfName(String name) {
    return '$name (copy)';
  }

  @override
  String get copyOnSelect => 'Copy on select';

  @override
  String get copyOnSelectHelp =>
      'What you select with the mouse goes to the clipboard, without pressing copy.';

  @override
  String copyPaths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copy $count paths',
      one: 'Copy path',
    );
    return '$_temp0';
  }

  @override
  String get copyPublicKey => 'Copy the public key';

  @override
  String get copyReport => 'Copy the report';

  @override
  String get create => 'Create';

  @override
  String get csvSpreadsheet => 'CSV (spreadsheet)';

  @override
  String get ctrlShiftPrefix => 'Ctrl+Shift+';

  @override
  String get currentPassphrase => 'Current passphrase';

  @override
  String get cursor => 'Cursor';

  @override
  String get cursorBar => 'Bar';

  @override
  String get cursorBlink => 'Blinking cursor';

  @override
  String get cursorBlock => 'Block';

  @override
  String get cursorHelp => 'Unless the program asks for another.';

  @override
  String get cursorUnderline => 'Underline';

  @override
  String customize(String name) {
    return 'Customize $name';
  }

  @override
  String get customizeHint =>
      'Change a layer and the rest stays. Changes apply to this theme only.';

  @override
  String get defaultKeys =>
      '~/.ssh/id_ed25519, id_ecdsa, id_rsa (the usual ones)';

  @override
  String get defaultValueOptional => 'Default value (optional)';

  @override
  String get delete => 'Delete';

  @override
  String get deleteEllipsis => 'Delete…';

  @override
  String deleteFailed(String error) {
    return 'Could not delete: $error';
  }

  @override
  String get deleteGroup => 'Delete group…';

  @override
  String get deleteGroupBody => 'What it holds moves up to its parent group.';

  @override
  String deleteGroupInherit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts will no longer inherit this group\'s settings.',
      one: '1 host will no longer inherit this group\'s settings.',
    );
    return '$_temp0';
  }

  @override
  String deleteGroupMark(String name) {
    return 'They also lose the “$name” mark, except those with their own.';
  }

  @override
  String deleteGroupTitle(String name) {
    return 'Delete the group “$name”?';
  }

  @override
  String deleteHostBody(int tunnels) {
    String _temp0 = intl.Intl.pluralLogic(
      tunnels,
      locale: localeName,
      other: 'It disappears from the list, with its $tunnels tunnels.',
      one: 'It disappears from the list, with its tunnel.',
      zero: 'It disappears from the list.',
    );
    return '$_temp0';
  }

  @override
  String deleteHostTitle(String name) {
    return 'Delete the host “$name”?';
  }

  @override
  String deleteIdentityBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The $count hosts that use it go back to their groups\' user and keys.',
      one: 'The host that uses it goes back to its group\'s user and keys.',
    );
    return '$_temp0';
  }

  @override
  String deleteIdentityTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get deleteIdentityUnused =>
      'Nobody uses it. The keys stay where they are: only the identity goes.';

  @override
  String deleteKeyBody(String path) {
    return '$path and its .pub are removed from this computer. It cannot be undone: without another copy, you cannot log in with it again.';
  }

  @override
  String deleteKeyTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String deleteKeyUsed(String who) {
    return '$who use it: they will still name it and not be able to log in with it.';
  }

  @override
  String deleteSnippetInUse(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts run it on connecting and will stop doing so.',
      one: '1 host runs it on connecting and will stop doing so.',
    );
    return '$_temp0';
  }

  @override
  String deleteSnippetTitle(String name) {
    return 'Delete the snippet “$name”?';
  }

  @override
  String get deleteStoredKeyBody =>
      'It is deleted from the vault. It cannot be undone: without another copy, you cannot log in with it again.';

  @override
  String deleteStoredKeyUsed(String who) {
    return '$who use it: it will no longer be one of their keys.';
  }

  @override
  String get deleteLocalBody =>
      'They are deleted from this computer without going to the trash: this cannot be undone.';

  @override
  String deleteMany(int count) {
    return 'Delete $count items?';
  }

  @override
  String deleteNotText(String path) {
    return 'There is a name inside that is not valid text and cannot be deleted from here: $path';
  }

  @override
  String deleteOne(String name) {
    return 'Delete $name?';
  }

  @override
  String deleteRemoteBody(String host) {
    return 'They are deleted on $host. Servers have no trash: this cannot be undone.';
  }

  @override
  String deleteStopped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Cancelled: $count items already deleted.',
      one: 'Cancelled: 1 item already deleted.',
      zero: 'Cancelled: nothing was deleted.',
    );
    return '$_temp0';
  }

  @override
  String get deleteWorkspaceBody =>
      'Only the saved layout goes: the hosts, and what is open, stay.';

  @override
  String deleteWorkspaceTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get deletedHost => '(deleted host)';

  @override
  String get deletedIdentity => '(deleted identity)';

  @override
  String get deletingDone => 'Deleted.';

  @override
  String get deletingPlain => 'Deleting…';

  @override
  String deletingProgress(int done, int found) {
    return 'Deleting… $done of $found found';
  }

  @override
  String get destination => 'Destination';

  @override
  String get details => 'Details';

  @override
  String get discardChanges => 'Discard';

  @override
  String get discardChangesBody =>
      'What you changed in this panel has not been saved.';

  @override
  String get discardChangesTitle => 'Discard your changes?';

  @override
  String get dividerHint => 'Drag to resize · double-click: half and half';

  @override
  String get dividerLabel => 'Share between panes';

  @override
  String get dontTrust => 'Don\'t trust';

  @override
  String get download => 'Download';

  @override
  String get downloadArrow => '← Download';

  @override
  String downloadTo(String path) {
    return 'Download to $path';
  }

  @override
  String get dragPaneHint =>
      'Drag to move the pane: onto another pane or the tab bar';

  @override
  String get dragToOrder => 'drag to reorder';

  @override
  String dropAbove(String pane) {
    return 'above $pane';
  }

  @override
  String get dropAskFirst =>
      'If something already exists, you are asked before it is touched.';

  @override
  String dropBelow(String pane) {
    return 'below $pane';
  }

  @override
  String get dropBottom => 'below';

  @override
  String get dropHereToMove => 'Drop it to move it here';

  @override
  String dropHostNewTab(String name) {
    return 'Drop here: open $name in a new tab';
  }

  @override
  String get dropLeft => 'on the left';

  @override
  String dropLeftOf(String pane) {
    return 'left of $pane';
  }

  @override
  String dropMove(String name, String where) {
    return 'Drop: $name $where';
  }

  @override
  String dropNewTab(String name) {
    return 'Drop here: $name in a new tab';
  }

  @override
  String dropOpenHost(String name, String where) {
    return 'Drop: open $name $where';
  }

  @override
  String get dropRight => 'on the right';

  @override
  String dropRightOf(String pane) {
    return 'right of $pane';
  }

  @override
  String dropSplitAround(String name, String where, String other) {
    return 'Drop: $name $where; $other, a new pane';
  }

  @override
  String dropTabLast(String name) {
    return 'Drop here: $name at the end';
  }

  @override
  String get dropToDownload => 'Drop to download here';

  @override
  String get dropToImport =>
      'Or drop the file or folder here: it is recognized on its own.';

  @override
  String get dropToUpload => 'Drop to upload here';

  @override
  String get dropTop => 'above';

  @override
  String get duplicate => 'Duplicate';

  @override
  String get duplicateTab => 'Duplicate';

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
  String get durationUnderMinute => 'under 1 min';

  @override
  String dynamicSentence(String here, String host) {
    return 'Use $here as a SOCKS5 proxy: connections leave from $host.';
  }

  @override
  String get editCancelled => 'The copy was cancelled.';

  @override
  String get editElsewhere =>
      'The connection is now to another server or as another user.';

  @override
  String get editEllipsis => 'Edit…';

  @override
  String get editGroup => 'Edit group…';

  @override
  String get editGroupTitle => 'Edit group';

  @override
  String get editHostTitle => 'Edit host';

  @override
  String get editIdentity => 'Edit identity';

  @override
  String get editNoApp =>
      'This computer could not open it with any app. Try “Open with…”.';

  @override
  String editNoProgram(String program) {
    return '“$program” did not start: it may not be installed, or have another name.';
  }

  @override
  String get editSnippet => 'Edit snippet';

  @override
  String get editTheIdentity => 'Edit the identity';

  @override
  String get editTunnel => 'Edit tunnel';

  @override
  String get emptyFolder => 'This folder is empty';

  @override
  String get emptyPane => 'empty pane';

  @override
  String get encodingLabel => 'Character set';

  @override
  String get encodingNote =>
      'For old gear and systems that do not write UTF-8: if odd characters show instead of accents or lines, try Latin-1 or CP437.';

  @override
  String get encodingNoteMosh =>
      'For old gear and systems that do not write UTF-8: if odd characters show instead of accents or lines, try Latin-1 or CP437. Over Mosh it is always UTF-8.';

  @override
  String get envColor => 'Color';

  @override
  String get envDialogTitle => 'Another environment';

  @override
  String get envHint =>
      'Marks these hosts\' tabs and terminals with a color and a short name, so as not to mistake one server for another.';

  @override
  String envInheritors(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The group\'s $count hosts and its subgroups\' inherit it; each host can change it.',
      one: 'The group\'s host inherits it; it can change it.',
    );
    return '$_temp0';
  }

  @override
  String get envName => 'Name';

  @override
  String get envNeedsName => 'Give the environment a name.';

  @override
  String get envNone => 'None';

  @override
  String get envNoneNote => 'no mark';

  @override
  String get envOther => 'Other, with its name and color…';

  @override
  String get envPersonal => 'Personal';

  @override
  String get envPersonalShort => 'home';

  @override
  String envPreview(String name) {
    return 'Preview: a tab and a terminal marked as $name';
  }

  @override
  String get envPreviewHost => 'web-1';

  @override
  String get envProduction => 'Production';

  @override
  String get envProductionShort => 'prod';

  @override
  String envSameName(String name) {
    return 'There is already an environment named “$name” with another color. The Hosts filter shows them as one.';
  }

  @override
  String get envShort => 'Short name';

  @override
  String get envShortHelp => 'On tabs and in the sidebar';

  @override
  String get envStaging => 'Staging';

  @override
  String get envStagingShort => 'stage';

  @override
  String get envTesting => 'Testing';

  @override
  String get envTestingShort => 'test';

  @override
  String get envUse => 'Use';

  @override
  String get envVars => 'Variables';

  @override
  String get envVarsHelp =>
      'One per line: NAME=value. Empty: none. The server only takes those its AcceptEnv allows.';

  @override
  String get envVarsInvalid =>
      'Each variable goes on its own line, as NAME=value.';

  @override
  String envVarSpills(String name) {
    return '“$name” takes several lines, and written here it would break into several variables. Remove all of it, or leave the variables as they were.';
  }

  @override
  String get envVarsNone => 'None';

  @override
  String get environment => 'Environment';

  @override
  String get equalizePanes => 'Equal sizes';

  @override
  String get errConflict => 'it changed meanwhile';

  @override
  String get errCycle => 'a group cannot be inside itself';

  @override
  String get errFileChanged => 'the file changed meanwhile';

  @override
  String get errInUse => 'other hosts jump through it';

  @override
  String get errInternal =>
      'something failed inside Vaelik (more in “Details”)';

  @override
  String get errInvalid => 'what it says does not fit together';

  @override
  String get errNewerFormat =>
      'your data was written by a newer version of Vaelik';

  @override
  String get errNotFound => 'it no longer exists';

  @override
  String get errOpenElsewhere => 'another Vaelik has this data open';

  @override
  String get errStorage => 'the disk did not take it';

  @override
  String get errorDetailsHint =>
      'As the core says it: copy it if you report the problem.';

  @override
  String get errorDetailsTitle => 'Error details';

  @override
  String get exampleVariable => 'name';

  @override
  String get expand => 'Expand';

  @override
  String get exportEllipsis => 'Export…';

  @override
  String failureAuth(String user, String label) {
    return '$user@$label could not sign in.';
  }

  @override
  String failureAuthCertExpired(String user, String host, String path) {
    return 'Could not log in as $user to $host: the certificate $path has run out; ask for a new one.';
  }

  @override
  String failureAuthKeyUnread(String user, String host, String path) {
    return '$user@$host could not sign in, and the key $path was not used: Vaelik could not read it.';
  }

  @override
  String failureAuthKeyUnsupported(
    String user,
    String host,
    String path,
    String what,
  ) {
    return '$user@$host could not sign in, and the key $path was not used: it is made or protected with $what, which Vaelik does not support.';
  }

  @override
  String failureAuthMethods(String user, String label, String methods) {
    return '$user@$label could not sign in (the server accepts: $methods).';
  }

  @override
  String failureAuthOldRsa(String user, String host, String setting) {
    return '$user@$host could not sign in, and the RSA key did not help. If the server is an old one, it may ask for SHA-1 signatures: allow them under “Advanced” in the host, in “$setting”.';
  }

  @override
  String failureAuthSecurityKey(String user, String host, String why) {
    return 'Could not log in as $user to $host: $why.';
  }

  @override
  String failureBadCertificate(String label, String reason) {
    return 'The certificate of $label is not valid: $reason.';
  }

  @override
  String failureHostKeyChanged(String label, String fingerprint) {
    return 'The key of $label has changed (now $fingerprint). It may be an attack: not connected.';
  }

  @override
  String failureHostKeyRejected(String label) {
    return 'The key of $label was not trusted.';
  }

  @override
  String failureHostKeyRevoked(String label, String fingerprint) {
    return '$label uses a revoked key ($fingerprint): it is always refused. If that is wrong, remove it from the known hosts.';
  }

  @override
  String failureNoSftp(String label) {
    return '$label has no SFTP: the server lacks sftp-server.';
  }

  @override
  String get failureOther => 'Something went wrong (more in Details).';

  @override
  String failureSerialBusy(String port) {
    return '$port is open in another program, or in another tab.';
  }

  @override
  String failureSerialDenied(String port) {
    return 'Your user may not open $port.';
  }

  @override
  String failureSerialDeniedLinux(String port) {
    return 'Your user may not open $port: add it to the dialout group (sudo usermod -aG dialout, with your user) and log in again.';
  }

  @override
  String failureSerialGone(String port) {
    return '$port went away: was the cable pulled?';
  }

  @override
  String failureSerialMissing(String port) {
    return 'There is no port $port: is the cable plugged in?';
  }

  @override
  String failureSerialOther(String port) {
    return 'Could not open $port (more in Details).';
  }

  @override
  String failureSerialSettings(String port) {
    return '$port does not take that speed or format.';
  }

  @override
  String get favorite => 'Favorite';

  @override
  String get favoriteLower => 'favorite';

  @override
  String get favoriteNote =>
      'at the top of the sidebar, in the rail and on the start page';

  @override
  String get favorites => 'Favorites';

  @override
  String get favoritesEmpty =>
      'Mark the hosts you use most with ★ (on their page on hover, or in their editor) and they will show here, in the order you give them.';

  @override
  String get favoritesEmptyShort => 'Star the ones you use most in Hosts.';

  @override
  String featureFirewall(String name) {
    return 'SecureCRT’s firewall “$name”';
  }

  @override
  String get featureHardwareKey => 'a security key';

  @override
  String get featureIncompleteProxy => 'a proxy without its address or port';

  @override
  String get featureJumpItself => 'a jump through itself';

  @override
  String get featureJumpNotSsh => 'a jump through a profile that is not SSH';

  @override
  String featureJumpThrough(String target) {
    return 'a jump through $target, which is not there';
  }

  @override
  String get featureMobaCredential => 'a credential saved in MobaXterm';

  @override
  String featureProxy(String kind) {
    return 'a $kind proxy';
  }

  @override
  String get featureSecureCrtGlobalKey => 'SecureCRT’s global key';

  @override
  String get featureSocks4 => 'a SOCKS4 proxy';

  @override
  String get featureTabbyVault => 'a key in Tabby’s vault';

  @override
  String get featureTelnetProxy => 'a Telnet proxy';

  @override
  String get featureX11 => 'X11 forwarding';

  @override
  String fileBadName(String path) {
    return 'Name not allowed at the destination: $path';
  }

  @override
  String fileBroken(String path) {
    return 'Broken link: $path';
  }

  @override
  String fileChanged(String path) {
    return '$path changed while it was being copied.';
  }

  @override
  String fileDenied(String path) {
    return 'Permission denied: $path';
  }

  @override
  String fileExists(String path) {
    return 'Already exists: $path';
  }

  @override
  String get folderContents => 'Folder contents';

  @override
  String get forgetCredentialBody =>
      'It is deleted from the vault and cannot be undone. The next time it is needed, you will have to type it.';

  @override
  String forgetCredentialTitle(String label) {
    return 'Delete “$label”?';
  }

  @override
  String fileFolderLink(String path) {
    return 'A link to a folder, which is not followed: $path';
  }

  @override
  String fileFull(String path) {
    return 'The disk is full: $path';
  }

  @override
  String get fileLost => 'The connection was lost.';

  @override
  String get fileName => 'File';

  @override
  String fileNotFound(String path) {
    return 'Not found: $path';
  }

  @override
  String fileNotText(String path) {
    return 'The name is not valid text and cannot be copied; rename it at the source: $path';
  }

  @override
  String groupDeleted(String name) {
    return 'Group “$name” deleted';
  }

  @override
  String get growPane => 'Make the pane larger';

  @override
  String hostDeleted(String name) {
    return 'Host “$name” deleted';
  }

  @override
  String get hostsFindTag => 'Find a tag';

  @override
  String hostsMoreTags(int count) {
    return '+ $count more';
  }

  @override
  String get hostsNoTagMatches => 'No tags match.';

  @override
  String get hostsPickTags => 'Filter by tag';

  @override
  String get jumpInvalid => 'Type the jump as user@host:port.';

  @override
  String get keyLockedMeanwhile =>
      'The vault locked before this was confirmed. Check the list of keys: the change may have been made.';

  @override
  String get keyMenu => 'Menu';

  @override
  String get logAddressUnclear =>
      'The log does not make clear which address it connected to. Type it yourself to connect.';

  @override
  String logsHitsInLogs(int total, int logs) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total matches',
      one: '1 match',
    );
    String _temp1 = intl.Intl.pluralLogic(
      logs,
      locale: localeName,
      other: '$logs logs',
      one: '1 log',
    );
    return '$_temp0 in $_temp1';
  }

  @override
  String get menuTab => 'Tab';

  @override
  String get nameNotText =>
      'The name is not valid text: it cannot be opened, copied, renamed or deleted from here.';

  @override
  String namesNotText(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items are left out: their names are not valid text.',
      one: '1 item is left out: its name is not valid text.',
    );
    return '$_temp0';
  }

  @override
  String get fileOther =>
      'Something went wrong with the file (more in Details).';

  @override
  String fileOutside(String path) {
    return 'Link out of the folder: $path';
  }

  @override
  String fileQuota(String path) {
    return 'Your disk quota is used up: $path';
  }

  @override
  String fileReadOnly(String path) {
    return 'The disk is read-only: $path';
  }

  @override
  String fileSpecial(String path) {
    return 'Neither a file nor a folder: $path';
  }

  @override
  String get filledInEachPane => 'Also filled in on their own, in each pane:';

  @override
  String get filterFolder => 'Filter this folder';

  @override
  String get filterHostsAndGroups => 'Filter hosts and groups';

  @override
  String get filterIdentities => 'Filter by name, user or key';

  @override
  String get filterSnippets => 'Filter by name or command';

  @override
  String get filterTunnels => 'Filter by name, host or port';

  @override
  String get findASnippet => 'Find a snippet';

  @override
  String get findClose => 'Close the search (Esc)';

  @override
  String findCount(int selected, int total) {
    return '$selected of $total';
  }

  @override
  String get findEllipsis => 'Find…';

  @override
  String get findHint => 'Search the terminal';

  @override
  String get findInTerminal => 'Find in the terminal';

  @override
  String get findNewer => 'Next, further down (Shift+Enter)';

  @override
  String get findOlder => 'Previous, further up (Enter)';

  @override
  String get findOutSystem => 'Find out the system';

  @override
  String get findSearching => 'Searching…';

  @override
  String findTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count results',
      one: '1 result',
      zero: 'No results',
    );
    return '$_temp0';
  }

  @override
  String get fingerprint => 'Fingerprint';

  @override
  String get fingerprintNeedsPublic => 'No .pub: fingerprint unknown';

  @override
  String firstConnectionTo(String label) {
    return 'First connection to $label';
  }

  @override
  String get flowHardware => 'RTS/CTS (hardware)';

  @override
  String get flowNone => 'None';

  @override
  String get flowSoftware => 'XON/XOFF (software)';

  @override
  String get foldSidebar => 'Fold the sidebar';

  @override
  String get fontFromTheme => 'The theme\'s';

  @override
  String get fontOther => 'Another installed font…';

  @override
  String get fontOtherHint => 'Its exact name, like “Fira Code”';

  @override
  String get fontOtherTitle => 'Another installed font';

  @override
  String get fontSize => 'Font size';

  @override
  String get fontSystem => 'The system\'s';

  @override
  String get forAll => 'For all:';

  @override
  String get forgetAction => 'Forget';

  @override
  String get forgetFileKeyBody =>
      'That line goes from the file, which your system\'s ssh uses too, and a copy is kept first in known_hosts.old, as ssh-keygen -R does.';

  @override
  String forgetFileKeyTitle(String name, String file) {
    return 'Remove the key of $name from $file?';
  }

  @override
  String get forgetKeyBody => 'Vaelik stops trusting this key.';

  @override
  String get forgetKeyThen =>
      'Next time you connect its key is asked about again, unless another one you trust is there.';

  @override
  String forgetKeyTitle(String name) {
    return 'Forget the key of $name?';
  }

  @override
  String get forward => 'Forward';

  @override
  String foundMobaXterm(String path) {
    return 'Sessions in $path';
  }

  @override
  String foundSessions(String path) {
    return 'Saved sessions in $path';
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
      other: ' · $existing imported before',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String foundTabby(String path) {
    return 'Its configuration, in $path';
  }

  @override
  String get foundTermius =>
      'Installed: its data is read directly, nothing to export';

  @override
  String get fromDefault => 'Default value';

  @override
  String get fromExportedFile => 'From an exported file';

  @override
  String fromGroup(String name) {
    return 'From the group $name';
  }

  @override
  String get fromHere => 'from here';

  @override
  String fromIdentity(String name) {
    return 'From the identity $name';
  }

  @override
  String get fromNowhere => 'The connection decides';

  @override
  String get fromSshConfig => 'from ~/.ssh/config';

  @override
  String get fromThere => 'from there';

  @override
  String goToPage(String page) {
    return 'Go to $page';
  }

  @override
  String get goToPath => 'Go to a path';

  @override
  String get goToPathEllipsis => 'Go to a path…';

  @override
  String get group => 'Group';

  @override
  String get groupInsideItself => 'A group cannot be inside itself.';

  @override
  String groupNamed(String name) {
    return 'Group $name';
  }

  @override
  String get groupNeedsName => 'The group needs a name.';

  @override
  String get groupSettingsSection => 'Settings for everything inside';

  @override
  String get groups => 'Groups';

  @override
  String get hashedName => 'Hashed name';

  @override
  String get hideHiddenFiles => 'Hide hidden files';

  @override
  String get hideQueue => 'Hide';

  @override
  String get highlightAdd => 'Add a rule…';

  @override
  String get highlightCase => 'Match case';

  @override
  String get highlightColor => 'Color';

  @override
  String get highlightColorNote =>
      'The colors are the terminal\'s: they change with its theme.';

  @override
  String get highlightCostly =>
      'Off until you quit the app: it took too long and slowed the terminal down. To try it again, turn it off and on, or change it.';

  @override
  String get highlightEdit => 'Change';

  @override
  String get highlightEmpty => 'Not in use: it would highlight nothing.';

  @override
  String get highlightError => 'Errors (error, failed, denied…)';

  @override
  String get highlightIp => 'IP addresses';

  @override
  String get highlightMac => 'MAC addresses';

  @override
  String get highlightName => 'Name';

  @override
  String get highlightNewTitle => 'New highlighting rule';

  @override
  String get highlightOk => 'Good (ok, success, done…)';

  @override
  String get highlightOn => 'Highlight words and addresses';

  @override
  String get highlightOnHelp =>
      'Only when painting, and only on text the program leaves uncolored: what comes in, what you copy and the logs stay as they are. Nothing in editors, in less, or inside tmux, GNU Screen or Mosh.';

  @override
  String get highlightPattern => 'What to highlight';

  @override
  String get highlightPatternBad =>
      'It does not read as a regular expression, or it would highlight nothing.';

  @override
  String get highlightPatternBig =>
      'It is too big: it asks for too many repetitions.';

  @override
  String get highlightPatternHelp =>
      'A word or a regular expression. \\b marks the edge of a word.';

  @override
  String get highlightRemove => 'Remove';

  @override
  String get highlightReset => 'Back to the app\'s';

  @override
  String get highlightTooBig =>
      'Not in use: it is too big. Change it to ask for fewer repetitions.';

  @override
  String highlightUnreadable(String message) {
    return 'Not in use: the app cannot read this regular expression ($message).';
  }

  @override
  String get highlightWarning => 'Warnings (warning, deprecated, timeout)';

  @override
  String get host => 'Host';

  @override
  String hostCountText(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts',
      one: '1 host',
      zero: 'no hosts',
    );
    return '$_temp0';
  }

  @override
  String hostInUse(String name) {
    return 'Other hosts jump through “$name”: change them before deleting it.';
  }

  @override
  String get hostKey => 'Host key';

  @override
  String hostKeyOtherTypeBody(String where, String known, String offered) {
    return 'Vaelik knows $where by its $known key, but it now offers a $offered key that Vaelik does not know. The server may have changed its keys, or another machine may be posing as it: trust it only if you know why it changed.';
  }

  @override
  String hostKeyOtherTypeTitle(String label) {
    return 'A different key for $label';
  }

  @override
  String hostKeyUnknownBody(String where) {
    return 'Vaelik does not know the key of $where yet. Compare the fingerprint with the one the server\'s administrator gives you before trusting it.';
  }

  @override
  String get hostKeys => 'New host keys';

  @override
  String get hostNeedsName => 'The host needs a name.';

  @override
  String get hosts => 'Hosts';

  @override
  String get hostsAll => 'All';

  @override
  String get hostsClearFilters => 'Clear the filters';

  @override
  String get hostsColAddress => 'Address';

  @override
  String get hostsColEnvironment => 'Environment';

  @override
  String get hostsColLast => 'Last connection';

  @override
  String get hostsColName => 'Name';

  @override
  String get hostsColSystem => 'System';

  @override
  String get hostsFilters => 'Filters';

  @override
  String get hostsHintConnect => 'connect';

  @override
  String get hostsHintDrag => 'drag one to the tab bar to open it there';

  @override
  String get hostsHintEdit => 'edit';

  @override
  String get hostsHintFavorite => 'favorite';

  @override
  String get hostsNoGroup => 'No group';

  @override
  String get hostsOpenNow => 'open now';

  @override
  String get hostsSearchHint => 'Search by name, address, tag or system';

  @override
  String get hostsSection => 'Hosts';

  @override
  String hostsSummary(int hosts, int groups) {
    String _temp0 = intl.Intl.pluralLogic(
      groups,
      locale: localeName,
      other: '$groups groups',
      one: '1 group',
      zero: 'no groups',
    );
    return '$hosts · $_temp0';
  }

  @override
  String get hostsViewCards => 'Cards';

  @override
  String get hostsViewList => 'List';

  @override
  String get howCsv =>
      'One host a row, with a header: Termius\'s template, or columns such as name, host, port, user and group.';

  @override
  String get howMobaXterm =>
      'Sessions › Export all sessions to file: a .mxtsessions file';

  @override
  String get howPutty =>
      'A .reg exported from the registry (reg export HKCU\\Software\\SimonTatham\\PuTTY\\Sessions putty.reg)';

  @override
  String get howSecureCrt => 'Tools › Export Settings…: an .xml file';

  @override
  String get howTabby => 'Its config.yaml, if it is not on this computer';

  @override
  String get identities => 'Identities';

  @override
  String identitiesCount(int total, int used) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total identities',
      one: '1 identity',
    );
    return '$_temp0 · $used in use';
  }

  @override
  String get identitiesIntro =>
      'A user, keys and an agent with a name, to use on several hosts and groups. Changing an identity changes everything that uses it.';

  @override
  String get identitiesNoSecrets =>
      'An identity carries no passwords or passphrases: they are asked for when connecting and, with the vault encrypted, you can save them there. Of the keys that are files, only the public half (.pub) is read here.';

  @override
  String get identity => 'Identity';

  @override
  String get identityEditorHint =>
      'A user, keys and an agent with a name, to use on several hosts.';

  @override
  String identityKeyMissingHere(String user) {
    return '$user · its key is not on this computer';
  }

  @override
  String identityKeyUnusable(String user) {
    return '$user · its key cannot be used';
  }

  @override
  String get identityNeedsName => 'Give it a name.';

  @override
  String get identityNewNote =>
      'Use it from the editor of a host or a group, or with “Use on…” in the list of identities.';

  @override
  String get identityNone => 'None';

  @override
  String get identityNoneNote => 'Even if one is inherited from above';

  @override
  String identitySaveChanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Saving changes the $count hosts that use it.',
      one: 'Saving changes the host that uses it.',
    );
    return '$_temp0 A host that sets its own user or keys keeps them.';
  }

  @override
  String identityUsedBy(String who) {
    return 'Used by: $who';
  }

  @override
  String get ignore => 'Ignore';

  @override
  String get importAction => 'Import';

  @override
  String get importAnything => 'Import from another program or ~/.ssh/config';

  @override
  String get importEllipsis => 'Import…';

  @override
  String importFailed(String error) {
    return 'Could not import: $error';
  }

  @override
  String importFailedItem(String item, String error) {
    return 'Could not import “$item”: $error. Nothing was brought in.';
  }

  @override
  String importFound(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'We found $count hosts in your ~/.ssh/config.',
      one: 'We found 1 host in your ~/.ssh/config.',
    );
    return '$_temp0';
  }

  @override
  String get importFromSshConfig => 'Import from ~/.ssh/config';

  @override
  String get importHostsTitle => 'Import hosts';

  @override
  String get importIntoGroup =>
      'They go into the group “~/.ssh/config”. A host brings along the hosts it jumps through.';

  @override
  String get importIntro =>
      'Bring your hosts from another program. They are only read: the original does not change.';

  @override
  String get lookingForPrograms => 'Looking for programs on this computer…';

  @override
  String get importKeepsFile =>
      'The file is left as it is, and keys stay where they are: Vaelik keeps the path, never the key.';

  @override
  String get importKey => 'Import a key';

  @override
  String get importKeyAction => 'Import…';

  @override
  String get importKeyIntro =>
      'Paste a private key or choose its file. It is saved as a new file in ~/.ssh; the original stays as it is.';

  @override
  String get importKeyVaultIntro =>
      'Paste a private key or choose its file. It is saved encrypted in the vault; the original stays as it is.';

  @override
  String get importLater => 'You can import later from the sidebar.';

  @override
  String importN(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Import $count hosts',
      one: 'Import 1 host',
      zero: 'Import',
    );
    return '$_temp0';
  }

  @override
  String get importNothing =>
      'There are no new hosts in ~/.ssh/config (or it does not exist).';

  @override
  String get importReportCopied => 'Report copied';

  @override
  String get importScheme => 'Import from iTerm2 or Ghostty…';

  @override
  String importSchemeDone(String name) {
    return '“$name” imported and set on the terminal.';
  }

  @override
  String get importSchemeFailed =>
      'That file is not an iTerm2 (.itermcolors) or Ghostty theme.';

  @override
  String get importSchemeUnnamed => 'Imported';

  @override
  String get importTitle => 'Import ~/.ssh/config';

  @override
  String get importingNow => 'Importing…';

  @override
  String inGroup(String name) {
    return 'in the group $name';
  }

  @override
  String inWhere(String where) {
    return 'in $where';
  }

  @override
  String get inheritAgain => 'Inherit again';

  @override
  String inheritsFrom(String group) {
    return 'Inherits it from $group';
  }

  @override
  String get inputLost =>
      'What you last typed or pasted was not sent: too much text is already waiting for the program to read it.';

  @override
  String get inputNotSent => 'What you type now is not sent.';

  @override
  String get inside => 'Inside';

  @override
  String get installKeyAction => 'Put on a server…';

  @override
  String installKeyAdded(String host) {
    return 'Key added on $host';
  }

  @override
  String get installKeyCancelled =>
      'Cancelled. If the server got to save it, the key is already there.';

  @override
  String installKeyFailed(String host) {
    return 'It could not be put on $host';
  }

  @override
  String get installKeyIntro =>
      'Its public half is added to the server\'s ~/.ssh/authorized_keys, as ssh-copy-id does. You sign in once with what you use now.';

  @override
  String get installKeyNext =>
      'To sign in with it, choose it on the host or on its identity.';

  @override
  String get installKeyNoHosts =>
      'No host matches. Type an address to use it without saving it.';

  @override
  String get installKeySearch => 'Find a host, or type user@address';

  @override
  String installKeyTitle(String name) {
    return 'Put $name on a server';
  }

  @override
  String installKeyToAddress(String address) {
    return 'Put it on $address';
  }

  @override
  String installKeyWasThere(String host) {
    return '$host had this key already';
  }

  @override
  String installKeyWriteFailed(String error) {
    return 'The server did not let ~/.ssh/authorized_keys be written: $error';
  }

  @override
  String installingKey(String host) {
    return 'Adding the key on $host…';
  }

  @override
  String itemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items',
      one: '1 item',
    );
    return '$_temp0';
  }

  @override
  String listingPartial(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Partial list: $count items',
      one: 'Partial list: 1 item',
    );
    return '$_temp0';
  }

  @override
  String listingSoFar(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items so far…',
      one: '1 item so far…',
    );
    return '$_temp0';
  }

  @override
  String get listingStop => 'Stop';

  @override
  String get itsPort => 'Its port';

  @override
  String get jobCancelled => 'Cancelled';

  @override
  String get jobCounting => 'Counting…';

  @override
  String jobDone(String size) {
    return 'Done · $size';
  }

  @override
  String jobDoneUncopied(int count, String size) {
    return 'Done, $count not copied · $size';
  }

  @override
  String get jobFailed => 'Failed';

  @override
  String jobFolder(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'folder, $count files',
      one: 'folder, 1 file',
    );
    return '$_temp0';
  }

  @override
  String jobIncomplete(String path) {
    return 'Half written on the server: $path';
  }

  @override
  String jobLost(String done, String total) {
    return 'The connection dropped with $done of $total copied';
  }

  @override
  String jobLostNoTab(String done, String total, String host) {
    return 'It dropped at $done of $total; open $host in SFTP to go on';
  }

  @override
  String jobLostWaits(String done, String total) {
    return 'The connection dropped at $done of $total; it goes on when it is back';
  }

  @override
  String jobManyNames(String name, int more) {
    return '$name and $more more';
  }

  @override
  String jobNoteNotKept(String path) {
    return 'Copied, but the destination does not keep permissions or dates: $path';
  }

  @override
  String jobNoteSetAside(String path) {
    return 'The previous file could not be deleted and is still there as $path';
  }

  @override
  String jobNoteStillPrivate(String path) {
    return 'This folder was already there and only its owner can open it: $path';
  }

  @override
  String jobPaused(String done, String total) {
    return 'Paused · $done of $total';
  }

  @override
  String jobProgress(String done, String total) {
    return '$done of $total';
  }

  @override
  String jobQueued(String size) {
    return 'Queued · $size';
  }

  @override
  String get jobQueuedNoSize => 'Queued';

  @override
  String jobWaitsHost(String host) {
    return 'Queued: waiting for other copies on $host';
  }

  @override
  String get jobWaitsTurn => 'Queued: waiting its turn';

  @override
  String jobSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count were already there',
      one: '1 was already there',
    );
    return '$_temp0';
  }

  @override
  String jobUncopiedMore(String first, int count) {
    return '$first, and $count more';
  }

  @override
  String get jumpThrough => 'Jump through, in order';

  @override
  String jumpVia(String hosts) {
    return 'Jumping through $hosts';
  }

  @override
  String jumpsVia(String hosts) {
    return 'jumps through $hosts';
  }

  @override
  String get forwardsAgent => 'forwards the agent';

  @override
  String keepaliveEvery(int every, int lost) {
    return 'Every $every s · lost after $lost s';
  }

  @override
  String get keepaliveLabel => 'Check the connection';

  @override
  String get keepaliveOff => 'Never';

  @override
  String keyAdded(String path) {
    return 'Saved as $path.';
  }

  @override
  String get keyDamaged => 'Damaged: it cannot be read';

  @override
  String get keyBackspace => 'Backspace';

  @override
  String get keyBefore => 'Before';

  @override
  String get keyChangedBody =>
      'It may be a reinstalled server or someone intercepting the connection. No password or key has been sent.';

  @override
  String keyChangedDialogBody(String where) {
    return '$where shows a key different from the one you had as good. The server may have been reinstalled or changed its key, but someone may also be intercepting the connection. Do not go on without checking the new fingerprint with the server\'s administrator.';
  }

  @override
  String keyChangedTitle(String label) {
    return 'The key of $label has changed';
  }

  @override
  String get keyColumn => 'Key';

  @override
  String get keyCommentLabel => 'Comment';

  @override
  String get keyDelete => 'Del';

  @override
  String keyDeleted(String name) {
    return '$name deleted.';
  }

  @override
  String get keyExchange => 'Key exchange';

  @override
  String keyExported(String name, String path) {
    return '$name copied to $path.';
  }

  @override
  String keyExportedExposed(String name, String path) {
    return '$name copied to $path, but other users of this computer can read it: that disk does not keep permissions.';
  }

  @override
  String get keyFailed => 'It could not be done (more in Details).';

  @override
  String get keyFileTooBig => 'That file is too big to be a key.';

  @override
  String get keyInKnownHosts => 'in ~/.ssh/known_hosts';

  @override
  String get keyInVaelik => 'saved in Vaelik';

  @override
  String get keyMissing => 'Not on this computer';

  @override
  String keyMissingWarning(String path, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The $count hosts that use it cannot use that key until you copy it or change the path.',
      one: 'The host that uses it cannot use that key until you copy it or change the path.',
      zero: 'Copy it or change the path before using it.',
    );
    return '$path is not on this computer. $_temp0';
  }

  @override
  String get keyNameInvalid =>
      'That name cannot be a key file: use letters, digits, “-”, “_”, “.” or “@”.';

  @override
  String keyNameTaken(String name) {
    return 'There is a file named $name in ~/.ssh already. Choose another name.';
  }

  @override
  String get keyNoPublicHalf =>
      'No .pub next to it: its type shows when connecting';

  @override
  String get keyNotOpenSsh =>
      'This key is not an OpenSSH one: its passphrase is changed with the program that made it.';

  @override
  String get keyNotReadable =>
      'That is not a private key Vaelik can read (OpenSSH, PEM or PuTTY).';

  @override
  String keyNow(String algorithm) {
    return 'Now ($algorithm)';
  }

  @override
  String keyPassphraseChanged(String name) {
    return 'The passphrase of $name has changed.';
  }

  @override
  String get keyPassphraseEllipsis => 'Change the passphrase…';

  @override
  String get keyPassphraseEmpty =>
      'Empty, the key is left without a passphrase: whoever has the file can use it.';

  @override
  String keyPassphraseTitle(String name) {
    return 'Passphrase of $name';
  }

  @override
  String get keyPerHost => 'One per host (it has %h, %r…)';

  @override
  String keyProtected(String key) {
    return 'The key $key is protected.';
  }

  @override
  String get keyReceived => 'Received';

  @override
  String get keyRenameNote =>
      'Its .pub and certificate go with it, and the hosts, groups and identities that use it name it so from now on.';

  @override
  String keyRenameTitle(String name) {
    return 'Rename $name';
  }

  @override
  String get keySaved => 'Saved';

  @override
  String get keyType => 'Type';

  @override
  String get keyTypeEcdsa => 'For servers or rules that ask for NIST curves.';

  @override
  String get keyTypeEd25519 =>
      'The one to choose: short, fast, and taken by servers of the last ten years.';

  @override
  String get keyTypeRsa =>
      'For old servers that take nothing newer. It takes a few seconds to make.';

  @override
  String get keyTypeSecurityEcdsa =>
      'ECDSA P-256 on the key: every FIDO2 key has it.';

  @override
  String get keyTypeSecurityEd25519 =>
      'Ed25519 on the key: the best choice if your key has it (nearly all since 2020).';

  @override
  String keyUnsupported(String what) {
    return 'This key is made or protected with $what, which Vaelik does not support. If that is its cipher, save it in OpenSSH\'s format with the program that made it.';
  }

  @override
  String get keys => 'Keys';

  @override
  String get keysHelp =>
      'One path per line. Vaelik keeps the path, never the key.';

  @override
  String get keysInOrder => 'Tried in this order; drag to change it.';

  @override
  String get keysIntro =>
      'The private keys in ~/.ssh. They stay there: the vault only keeps which key each host uses. Here you can make keys, bring in the ones you have and put the public half on a server.';

  @override
  String get kindDynamic => 'Dynamic (-D)';

  @override
  String get kindDynamicShort => 'Dynamic';

  @override
  String get kindLocal => 'Local (-L)';

  @override
  String get kindLocalShort => 'Local';

  @override
  String get kindRemote => 'Remote (-R)';

  @override
  String get kindRemoteShort => 'Remote';

  @override
  String get knownHosts => 'Known hosts';

  @override
  String get knownHostsFileChanged =>
      'The file changed since it was shown. Look at it again before removing anything.';

  @override
  String knownHostsIntro(String file) {
    return 'The server keys you trust. Connecting looks at Vaelik\'s and those in $file; new ones are kept in Vaelik.';
  }

  @override
  String lanDynamicNote(String host) {
    return 'It is a SOCKS proxy without a password: anyone on your network can go through it to everything $host reaches while it is open.';
  }

  @override
  String get lanLocalNote =>
      'Anyone on your network can use it while it is open.';

  @override
  String get lanRemoteNote =>
      'The server has to allow it (GatewayPorts in sshd); otherwise it listens only on itself.';

  @override
  String get language => 'Language';

  @override
  String get languageSystem => 'As the system';

  @override
  String get latency => 'Latency';

  @override
  String latencyChecks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'the last $count checks',
      one: 'the last check',
    );
    return '$_temp0';
  }

  @override
  String get latencyClick =>
      'A click opens the connection\'s details and its fingerprint.';

  @override
  String latencyHigh(int ms, int times) {
    return '$ms ms: $times times the usual';
  }

  @override
  String latencyHighLabel(int ms) {
    return 'High latency: $ms ms';
  }

  @override
  String latencyLabel(int ms) {
    return 'Latency: $ms ms';
  }

  @override
  String latencyUsual(int ms) {
    return 'usual $ms ms';
  }

  @override
  String latencyWith(String host) {
    return 'Latency to $host';
  }

  @override
  String get legacyHostKeys => 'Old keys (ssh-rsa)';

  @override
  String get legacyHostKeysNote =>
      'Allows SHA-1 signatures from the server\'s key and from your RSA keys. Only old servers need it, such as those before OpenSSH 7.2. OpenSSH stopped accepting it in 8.8.';

  @override
  String get legacyHostKeysOff => 'No';

  @override
  String get legacyHostKeysOn => 'Allow ssh-rsa with SHA-1';

  @override
  String get legendInheritAgain => 'inherits again';

  @override
  String get legendInherited => 'inherited';

  @override
  String get legendSetHere => 'set here';

  @override
  String get library => 'Library';

  @override
  String get licenses => 'Licenses';

  @override
  String get lineHeight => 'Terminal line height';

  @override
  String lineNumber(int line) {
    return 'line $line';
  }

  @override
  String linesCount(int count) {
    return '$count lines';
  }

  @override
  String linkLeadsElsewhere(String url) {
    return 'Careful: the text says otherwise, but it leads to $url';
  }

  @override
  String get linkSheetTitle => 'Open this link?';

  @override
  String linkSheetMisleads(String text) {
    return 'Careful: the text says “$text”, but it leads somewhere else.';
  }

  @override
  String get linkOpen => 'Open';

  @override
  String linkNotOpened(String scheme) {
    return '“$scheme:” links are not opened from the terminal.';
  }

  @override
  String localSentence(String here, String dest, String host) {
    return 'What connects to $here reaches $dest as if it came from $host.';
  }

  @override
  String get keepLocalTerminals => 'Keep local terminals running on quit';

  @override
  String get keepLocalTerminalsHelp =>
      'New local terminals keep running when you quit Vaelik and reopen when you return. Closing their tab or pane ends the session. They run in GNU Screen, which takes over the whole terminal: what you type is not kept in the command history, and there are no suggestions or highlighting. If you keep the log, it can be played back, but not searched or exported as text.';

  @override
  String get keepLocalTerminalsMissing =>
      'Install GNU Screen on this computer to keep local terminals running.';

  @override
  String get localShell => 'Local';

  @override
  String get localTerminal => 'Local terminal';

  @override
  String get localUser => 'your local user';

  @override
  String get logChipStopped => 'Log stopped';

  @override
  String get logCommands => 'Commands';

  @override
  String get logCopied => 'Copied.';

  @override
  String get logCopyCommand => 'Copy the chosen command and its output';

  @override
  String get logCopyLongCommand =>
      'The output of this command is over 8 MB and nothing was copied. You can export it to a file.';

  @override
  String get logCopyLongText =>
      'The text of this session is over 8 MB and nothing was copied. You can export it to a file.';

  @override
  String get logCopyLongTitle => 'Too much text to copy';

  @override
  String get logCopyText => 'Copy as text';

  @override
  String get logDelete => 'Delete the log…';

  @override
  String get logDeleteBody =>
      'What was seen in this session and its entry are deleted. This cannot be undone.';

  @override
  String get logDeleteEntry => 'Delete this entry…';

  @override
  String get logDeleteEntryBody =>
      'When this session was and how long it lasted are deleted. This cannot be undone.';

  @override
  String get logDeleteEntryTitle => 'Delete this entry?';

  @override
  String get logDeleteOpenBody =>
      'The session is still open: it is no longer recorded, and what was recorded so far and its entry are deleted. This cannot be undone.';

  @override
  String get logDeleteOpenEntryBody =>
      'The session stays open, but it will not be in Logs. This cannot be undone.';

  @override
  String get logDeleteTitle => 'Delete this log?';

  @override
  String get logEditNote => 'Edit the note';

  @override
  String get logEndedTooltip => 'This connection\'s log';

  @override
  String get logExportCast => 'Asciicast (.cast)';

  @override
  String get logExportCastHelp => 'With timing and colors; plays in asciinema.';

  @override
  String get logExportCastNamed => 'Export as asciicast (.cast)…';

  @override
  String get logExportNoText => 'This session has no text.';

  @override
  String get logExportText => 'Text (.txt)';

  @override
  String get logExportTextHelp => 'What was seen, without colors or timing.';

  @override
  String get logExportTextNamed => 'Export as text (.txt)…';

  @override
  String logExported(String path) {
    return 'Saved to $path.';
  }

  @override
  String get logIncomplete =>
      'It stops before the end: Vaelik closed suddenly.';

  @override
  String get logMarkBack => 'Connection back';

  @override
  String get logMarkFull => 'Log full';

  @override
  String get logMarkLost => 'Connection lost';

  @override
  String get logMarkOmitted => 'Output left out';

  @override
  String get logMarkPause => 'Paused';

  @override
  String get logMenuEnded => 'This connection\'s log';

  @override
  String get logMenuNeverTyped => 'never what you type';

  @override
  String get logMenuPaused => 'Paused';

  @override
  String get logMenuPausedSub => 'What appears now is not kept';

  @override
  String logMenuSince(String time) {
    return 'Since $time';
  }

  @override
  String get logMenuTitle => 'What appears on screen is kept';

  @override
  String get logMoreActions => 'More actions';

  @override
  String get logNeverExpires => 'Never expires';

  @override
  String get logNoText =>
      'All of this session is inside a program that takes over the whole terminal, such as tmux, GNU Screen or Mosh. It can be played back, but it leaves no text: searches in Session logs do not find it, it cannot be exported as text, and it has no list of commands.';

  @override
  String get logNoteHelp => 'It never expires: it is kept until you remove it.';

  @override
  String get logNoteHint => 'Why you keep it (optional)';

  @override
  String get logNoteTitle => 'Keep this log';

  @override
  String get logOmitted =>
      'Some of it is missing: it came out faster than it could be written.';

  @override
  String get logOpenThis => 'Open this session\'s log';

  @override
  String get logOpening => 'Opening the log…';

  @override
  String get logPause => 'Pause the log';

  @override
  String get logPauseHelp => 'What appears meanwhile is not kept';

  @override
  String get logPausePlayback => 'Pause';

  @override
  String logPausedFor(String duration) {
    return 'Paused · $duration';
  }

  @override
  String logPausedTotal(String duration) {
    return '$duration paused';
  }

  @override
  String get logPlay => 'Play';

  @override
  String get logPosition => 'Moment in the session';

  @override
  String get logReadOnly => 'Read only';

  @override
  String get logRecordingTooltip => 'What appears on screen is kept';

  @override
  String get logResume => 'Resume the log';

  @override
  String get logResumeHelp => 'The log keeps a gap as long as the pause';

  @override
  String get logSaved => 'Saved';

  @override
  String get logSaveWithNote => 'Keep it with a note…';

  @override
  String get logSeeIt => 'See the log';

  @override
  String logSpeed(String speed) {
    return 'Speed: $speed';
  }

  @override
  String get logStillRecording =>
      'Still recording: the last few seconds are not here yet.';

  @override
  String get logStopAndDelete => 'Stop and delete';

  @override
  String get logStopEverywhere =>
      'Turned on for every host; changed in Settings';

  @override
  String get logStopFailed => 'The log stopped';

  @override
  String get logStopFailedText =>
      'It could not be written any more. What came out later is missing.';

  @override
  String logStopFromGroup(String group) {
    return 'Inherited from $group; changed in its editor';
  }

  @override
  String get logStopEncryptingText =>
      'The vault was being encrypted for the first time. There is no recording of this session; the next one will be recorded.';

  @override
  String get logStopFull => 'The log is full';

  @override
  String get logStopFullText =>
      'It reached the most one session may take. What came out later is missing.';

  @override
  String logStopHost(String host) {
    return 'Stop logging $host…';
  }

  @override
  String get logStopNotStarted => 'The log could not start';

  @override
  String get logStopNotStartedText => 'There is no recording of this session.';

  @override
  String get logStopOwn => 'Turned on for this host; changed in its editor';

  @override
  String get logTab => 'Log';

  @override
  String logTabTitle(String label, String when) {
    return '$label · $when';
  }

  @override
  String get logUnsave => 'Stop keeping';

  @override
  String get logUnsaveDeleted =>
      'The log was deleted: it was past the limits in Settings.';

  @override
  String get logUnsaveDeletesAction => 'Stop keeping and delete';

  @override
  String get logUnsaveDeletesBody =>
      'It is past the limits in Settings: if you stop keeping it, it is deleted now. This cannot be undone.';

  @override
  String get logViewerEmpty => 'Open a log from the Session logs page.';

  @override
  String get logs => 'Session logs';

  @override
  String get logsAll => 'All';

  @override
  String get logsAlsoHere => 'Also on this device';

  @override
  String get logsAppQuit => 'App closed';

  @override
  String logsAppQuitAt(String time) {
    return 'Vaelik closed at $time without ending the session. This is the last that was kept.';
  }

  @override
  String logsCommands(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count commands',
      one: '1 command',
    );
    return '$_temp0';
  }

  @override
  String get logsConnectAgain => 'Connect again';

  @override
  String logsBytesOf(String size, String max) {
    return '$size of $max';
  }

  @override
  String logsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count logs',
      one: '1 log',
    );
    return '$_temp0';
  }

  @override
  String get logsCut => 'Cut off';

  @override
  String logsCutAt(String time) {
    return 'The connection was cut at $time. This is the last that was seen.';
  }

  @override
  String get logsDeleteAll => 'Delete every log';

  @override
  String get logsDeleteAllAction => 'Delete all';

  @override
  String get logsDeleteAllEllipsis => 'Delete all…';

  @override
  String logsDeleteAllHelp(String count, String size) {
    return '$count and $size, saved ones and recordings missing from the list too. Open sessions are kept. It cannot be undone.';
  }

  @override
  String get logsDeleteAllTitle => 'Delete every log?';

  @override
  String get logsEmptyBody =>
      'Each connection leaves here when it was and how long it lasted. To keep what was seen too, turn on the session log in a host, a group or Settings.';

  @override
  String get logsEmptyTitle => 'No sessions yet';

  @override
  String get logsEverywhere => 'Keep the log on every host';

  @override
  String get logsEverywhereHelp =>
      'What appears on screen, with its timing, to watch again, search and export. What happens in tmux, GNU Screen or Mosh can be played back, but not searched or exported as text. Never what you type: a password that is not shown is not kept; a cat .env is. On this device only.';

  @override
  String get logsExceptIn => 'Turned off in:';

  @override
  String get logsFolder => 'Folder';

  @override
  String get logsGroup => 'group';

  @override
  String logsHitAt(String time) {
    return '$time into the session';
  }

  @override
  String get logsHost => 'host';

  @override
  String get logsIncomplete => 'Incomplete';

  @override
  String get logsKeep => 'Delete past logs';

  @override
  String get logsKeepAlways => 'Never';

  @override
  String logsKeepDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'After $days days',
      one: 'After a day',
    );
    return '$_temp0';
  }

  @override
  String get logsKeepHelp => 'Saved ones never expire.';

  @override
  String get logsLastCommands => 'Last commands';

  @override
  String get logsLimitAction => 'Change and delete';

  @override
  String logsLimitBody(String size) {
    return 'Changing the limit deletes what is past it: $size. What is saved stays. This cannot be undone.';
  }

  @override
  String logsLimitTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete $count logs?',
      one: 'Delete 1 log?',
    );
    return '$_temp0';
  }

  @override
  String get logsLive => 'Recording';

  @override
  String get logsLocal => 'Local';

  @override
  String get logsLocalHelp => 'Your own computer. Off by default.';

  @override
  String get logsLocalTerminals => 'Local terminals too';

  @override
  String logsMoreHits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'and $count more',
      one: 'and 1 more',
    );
    return '$_temp0';
  }

  @override
  String get logsNoLimit => 'No limit';

  @override
  String get logsNoRecording =>
      'This session has no log: only when it was and how long it lasted.';

  @override
  String get logsNoneOff => 'No host or group turns it off.';

  @override
  String get logsNoneOn => 'No host or group turns it on by itself.';

  @override
  String get logsNoText => 'No text';

  @override
  String get logsNotRecorded => 'Not recorded';

  @override
  String get logsNotStarted => 'Could not record';

  @override
  String get logsNothing => 'No session with these filters.';

  @override
  String get logsNow => 'now';

  @override
  String get logsOnlyIn => 'Turned on only in:';

  @override
  String get logsOpen => 'Open the log';

  @override
  String get logsOpenEntry => 'Open';

  @override
  String get logsOpenHere => 'Open here';

  @override
  String get logsRecorded => 'Recorded';

  @override
  String get logsSaved => 'Saved';

  @override
  String logsSavedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count saved',
      one: '1 saved',
    );
    return '$_temp0';
  }

  @override
  String get logsSearchHint => 'Search what was seen: commands and output';

  @override
  String get logsSearchNone => 'Nothing in the recordings.';

  @override
  String get logsSearchNote =>
      'Only the text of what was recorded is searched. Sessions in tmux, GNU Screen or Mosh can be played back, but have no text. Sessions without a log keep only when they were and how long they lasted.';

  @override
  String get logsSearching => 'Searching…';

  @override
  String get logsSessionTitle => 'Session logs';

  @override
  String logsKeptFor(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'kept $days days',
      one: 'kept 1 day',
    );
    return '$_temp0';
  }

  @override
  String get logsSettings => 'Log settings';

  @override
  String get logsSettingsEllipsis => 'Log settings…';

  @override
  String get logsSpace => 'Most space';

  @override
  String get logsSpaceHelp => 'Once reached, the oldest unsaved ones go first.';

  @override
  String get logsToday => 'Today';

  @override
  String get logsUnencrypted =>
      'They are kept unencrypted, in a folder only your user can read, because the vault is not encrypted either. When you encrypt it, they will be encrypted with it.';

  @override
  String get logsWhereNote =>
      'In each host\'s or group\'s editor, «Session log» under Advanced: inherited like the rest, from the groups to the host.';

  @override
  String get logsYesterday => 'Yesterday';

  @override
  String get lostInLog =>
      'What was seen so far is in its log, even if you close this tab.';

  @override
  String lostKeptInTmux(String host) {
    return 'Your session goes on in tmux on $host: you will find it as it was when it is back. What you type now is not sent.';
  }

  @override
  String lostNewShell(String host) {
    return 'What you type now is not sent. When it is back, a new terminal opens: what was running on $host does not go on.';
  }

  @override
  String madeCompleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts completed',
      one: '1 host completed',
    );
    return '$_temp0';
  }

  @override
  String madeGroups(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count groups, with their settings',
      one: '1 group, with its settings',
    );
    return '$_temp0';
  }

  @override
  String madeIdentities(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count identities',
      one: '1 identity',
    );
    return '$_temp0';
  }

  @override
  String madeKey(String path) {
    return 'Key saved to $path';
  }

  @override
  String madeKeyUsers(int count, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$names use it now',
      one: '$names uses it now',
    );
    return '$_temp0';
  }

  @override
  String madeKnownHosts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count trusted host keys, in Library › Known hosts',
      one: '1 trusted host key, in Library › Known hosts',
    );
    return '$_temp0';
  }

  @override
  String madeSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts were there from before and keep your changes',
      one: '1 host was there from before and keeps your changes',
    );
    return '$_temp0';
  }

  @override
  String madeSnippets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count snippets, in Library › Snippets',
      one: '1 snippet, in Library › Snippets',
    );
    return '$_temp0';
  }

  @override
  String madeTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tunnels, in Library › Tunnels',
      one: '1 tunnel, in Library › Tunnels',
    );
    return '$_temp0';
  }

  @override
  String get makeKey => 'Make the key';

  @override
  String get makingKey => 'Making…';

  @override
  String get manageSnippets => 'Manage snippets…';

  @override
  String get markerCertAuthority =>
      'Certificate authority: trusts the hosts it signs';

  @override
  String get markerRevoked => 'Revoked: always refused';

  @override
  String matchCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count match',
      one: '1 matches',
      zero: 'none match',
    );
    return '$_temp0';
  }

  @override
  String matchesHost(String host) {
    return 'Matches $host';
  }

  @override
  String get maximizePane => 'Maximize the pane';

  @override
  String get menuFile => 'File';

  @override
  String get menuHelp => 'Help';

  @override
  String get menuLockVault => 'Lock vault';

  @override
  String get menuPreferences => 'Settings…';

  @override
  String get menuView => 'View';

  @override
  String get menuWindow => 'Window';

  @override
  String milliseconds(int ms) {
    return '$ms ms';
  }

  @override
  String get minimumContrast => 'Minimum contrast';

  @override
  String get minimumContrastHelp =>
      'Lightens or darkens terminal text that does not read on its background.';

  @override
  String get missingAddress => 'The address is missing.';

  @override
  String get missingJump => 'Add at least one host to jump through.';

  @override
  String get missingProxy => 'The proxy needs a server and a port.';

  @override
  String get missingProxyCommand => 'The ProxyCommand is missing.';

  @override
  String get missingSocket => 'The agent socket path is missing.';

  @override
  String get moreActions => 'More actions';

  @override
  String get moshFallbackNoClient =>
      'no Mosh: mosh-client is missing on this computer (brew install mosh, or apt install mosh) · going on over SSH';

  @override
  String get moshFallbackNoServer =>
      'no Mosh: the server has no mosh-server · going on over SSH';

  @override
  String get moshFallbackNoUdp =>
      'no Mosh: the server\'s UDP does not get through (a firewall, or a network that blocks it) · going on over SSH';

  @override
  String moshFallbackOther(String said) {
    return 'no Mosh: $said · going on over SSH';
  }

  @override
  String get moshFallbackWindows =>
      'no Mosh: not on Windows yet · going on over SSH';

  @override
  String get moshNote =>
      'It needs mosh-server on the server and mosh-client on this computer (macOS: brew install mosh; Linux: apt or dnf install mosh). UDP goes straight there: jumps only start it. If it does not get through, the session goes on over SSH, and in tmux if the server has it. Mosh takes over the whole terminal and brings only what is on view: you cannot go back to what scrolled away, what you type is not kept in the command history, and there are no suggestions or highlighting. If you keep the log, it can be played back, but not searched or exported as text.';

  @override
  String get moshOff => 'Off: SSH';

  @override
  String get moshOn => 'On: over Mosh when it can';

  @override
  String get moshServer => 'Mosh server';

  @override
  String get moshServerHelp =>
      'Where mosh-server is on the server, if not on its PATH: /opt/homebrew/bin/mosh-server';

  @override
  String get moshTip =>
      'The session goes over Mosh: it goes on even if you change networks. You cannot go back to what scrolled away; what you type is not kept in the command history, and there are no suggestions or highlighting.';

  @override
  String get moveEarlier => 'Move earlier';

  @override
  String get moveLater => 'Move later';

  @override
  String get moveToNewTab => 'Move to a new tab';

  @override
  String movedToGroup(String host, String group) {
    return '$host is now in $group.';
  }

  @override
  String get name => 'Name';

  @override
  String nameAndMore(String name, int count) {
    return '$name and $count more';
  }

  @override
  String get nameNoSlash => 'A name cannot contain “/”.';

  @override
  String namesAndMore(String names, int count) {
    return '$names and $count more';
  }

  @override
  String get netKnownHosts => 'known_hosts could not be read.';

  @override
  String get netLost => 'the connection was lost.';

  @override
  String netNoAnswer(int seconds) {
    return 'not responding (no answer in $seconds s).';
  }

  @override
  String get netNotFound => 'host not found.';

  @override
  String get netOther => 'the network failed (more in Details).';

  @override
  String netProxyCommand(String said) {
    return 'the ProxyCommand failed: $said';
  }

  @override
  String get netRefused => 'connection refused.';

  @override
  String get netTimeout => 'timed out.';

  @override
  String get netUnreachable => 'the host cannot be reached.';

  @override
  String get netUnreachableMac =>
      'the host cannot be reached. If it is on your local network, check that Vaelik is allowed in System Settings › Privacy & Security › Local Network.';

  @override
  String get newEllipsis => 'New…';

  @override
  String get newFolder => 'New folder';

  @override
  String get newGroup => 'New group';

  @override
  String get newGroupTitle => 'New group';

  @override
  String get newHost => 'New host';

  @override
  String get newHostHere => 'New host here';

  @override
  String get newHostTitle => 'New host';

  @override
  String get newIdentity => 'New identity';

  @override
  String get newIdentityEllipsis => 'New identity…';

  @override
  String get newKey => 'New key';

  @override
  String get newKeyAction => 'New key…';

  @override
  String newKeyWhere(String private, String public) {
    return 'It is saved as $private (only you can read it), and its public half as $public.';
  }

  @override
  String get newLocalTerminal => 'New local terminal';

  @override
  String get newPane => 'New pane';

  @override
  String get newPassphrase => 'New passphrase';

  @override
  String get newSnippet => 'New snippet';

  @override
  String get newSubgroup => 'New subgroup';

  @override
  String get newTunnel => 'New tunnel';

  @override
  String get newsConnectionBody =>
      'If the server goes away, it shows within seconds and the connection comes back by itself; with a persistent session, you get back to the same terminal in tmux. While connecting and reconnecting, the way to the host, animated.';

  @override
  String get newsConnectionTitle => 'A connection that stays aware';

  @override
  String get newsEditorBody =>
      'Inherited values show with a dashed border and where they come from; type over one to change it, and ↺ inherits it again. Advanced settings stay folded. The same in groups, and the same grid in identities.';

  @override
  String get newsEditorTitle => 'A clearer host editor';

  @override
  String get newsEnvBody =>
      'Mark a group as Production, Testing or with a name and color of your own: its tabs and terminals say so, so as not to type into the wrong server.';

  @override
  String get newsEnvTitle => 'Each server\'s environment in sight';

  @override
  String get newsFavoritesBody =>
      'The star on hover over a host: at the top of the sidebar, in the rail, in the palette and on the start page, in the order you give them.';

  @override
  String get newsFavoritesTitle => 'Favorites';

  @override
  String newsFocusBody(String keys) {
    return 'The sidebar folds to a rail of icons or hides ($keys), by itself when a session opens if you like, and when hidden it shows as the pointer rests on the edge. Drag its edge to change its width; the terminal has more margin. All in Settings › General.';
  }

  @override
  String get newsFocusTitle => 'More room for the terminal';

  @override
  String get newsFresh => 'new';

  @override
  String get newsHopsBody =>
      'Through a jump host, the latency card tells how long each hop takes, to see which part of the route is slow.';

  @override
  String get newsHopsTitle => 'Each hop\'s latency';

  @override
  String get newsIdentitiesBody =>
      'A user, keys and an agent with a name, for a whole group or several hosts at once.';

  @override
  String get newsIdentitiesTitle => 'Identities';

  @override
  String get newsImportBody =>
      'Hosts, groups, identities and tunnels from Termius, PuTTY, KiTTY, MobaXterm, Tabby or SecureCRT, and hosts from a CSV, from “…” › Import… in the sidebar. Passwords do not come along.';

  @override
  String get newsImportTitle => 'Import from your previous client';

  @override
  String get newsKeysBody =>
      'Make Ed25519, ECDSA or RSA keys, import yours, see their fingerprints and put them on a server without leaving Vaelik, as ssh-copy-id does.';

  @override
  String get newsKeysTitle => 'Keys';

  @override
  String get newsLatencyBody =>
      'The status bar shows how long the server takes to answer, with a chart of the last checks; amber when it rises well above the usual. Hover for the route and the cipher.';

  @override
  String get newsLatencyTitle => 'Latency in sight';

  @override
  String get newsLinesBody =>
      'A host can be SSH, Telnet or a serial port of this computer, for a switch\'s or a router\'s console. “Serial port” on the start page opens one by hand. Telnet warns that it is not encrypted.';

  @override
  String get newsLinesTitle => 'Telnet and serial ports';

  @override
  String get newsLogoBody =>
      'A V with a wolf\'s ears and the console\'s >: in the app\'s icon and, inside, on the welcome, the start page, About and here, in your theme\'s colors. The whole wolf shows when you have no hosts yet, while connecting and with the vault locked.';

  @override
  String get newsLogoTitle => 'A new logo';

  @override
  String newsLogsBody(String shortcut) {
    return 'Every connection leaves its entry in Session logs ($shortcut): where, when and how it ended. Where you turn it on (Settings › Logs, or a group or a host), also what appeared on screen, to search it, watch it again command by command and export it. Never what you type; off by default while it is not encrypted.';
  }

  @override
  String get newsLogsTitle => 'Session logs';

  @override
  String get newsManyHostsBody =>
      'A snippet on the hosts you pick, each in its pane; a snippet on connecting, inherited; and in SFTP, “Open with…”: you edit it here and it goes up when you save it.';

  @override
  String get newsManyHostsTitle => 'Snippets on several hosts';

  @override
  String get newsMoreThemesBody =>
      'Monitor, with real green letters; Berenjena, with an aubergine terminal; Búnker, all in one phosphor; Marino, green on navy; and Catppuccin, Dracula and Tokyo Night for the whole window. In Settings › Appearance.';

  @override
  String get newsMoreThemesTitle => 'Seven more theme families';

  @override
  String get newsMoshBody =>
      'In a host\'s “Advanced”: the session goes on when you change networks or the laptop sleeps. It uses the mosh-client you have installed, and without UDP it goes on over SSH.';

  @override
  String get newsMoshTitle => 'Mosh, if you want it';

  @override
  String newsPaletteBody(String shortcut) {
    return 'Everything the window does, your hosts, snippets and the commands you ran, a few letters away ($shortcut). The history stays on this computer and never keeps passwords.';
  }

  @override
  String get newsPaletteTitle => 'Command palette and history';

  @override
  String newsPanesBody(String split, String broadcast) {
    return 'Split a tab ($split) or drag another one, or a host, onto a terminal; type into several panes at once ($broadcast). With exit, the tab closes by itself.';
  }

  @override
  String newsPanesBody2(String keys) {
    return 'Dragging a tab onto a terminal no longer moves the window. Each pane\'s menu moves it to its own tab, swaps it or evens the sizes ($keys); a new pane offers the open tabs, each pane has its name and the border between them shows and can be grabbed.';
  }

  @override
  String get newsPanesTitle => 'Panes and broadcast';

  @override
  String get newsPanesTitle2 => 'Panes without guessing';

  @override
  String newsSearchBody(String keys) {
    return '$keys opens the palette with the open tabs, recent connections, hosts, actions and what you ran before. Start with > for actions only.';
  }

  @override
  String get newsSearchTitle => 'One shortcut to find anything';

  @override
  String get newsSecurityKeysBody =>
      'Keys on a YubiKey or another FIDO2 key: made in “New key”, and on connecting the app asks for the touch and the PIN. Certificates about to run out say so in their last week.';

  @override
  String get newsSecurityKeysTitle => 'Security keys';

  @override
  String newsSftpBody(String shortcut) {
    return 'Drag between this computer and the server, with a queue, resuming, and what already exists settled your way ($shortcut).';
  }

  @override
  String get newsSftpTitle => 'Two-pane SFTP';

  @override
  String newsShortcutsBody(String keys) {
    return '$keys opens the list of shortcuts, with search, and buttons tell theirs on hover.';
  }

  @override
  String get newsShortcutsTitle => 'Every shortcut at hand';

  @override
  String newsSidebarBody(String keys) {
    return 'Every host is in Hosts ($keys), with filters by environment, tag and system. The sidebar keeps what you use every day: what is open, the favorites and the recent ones, with the Library in one row; folded to a rail, what is open fits in a counter.';
  }

  @override
  String get newsSidebarTitle => 'Hosts on their own page';

  @override
  String newsSnippetsBody(String shortcut) {
    return 'Commands with variables one shortcut away ($shortcut), and the keys you trust, with those of ~/.ssh/known_hosts.';
  }

  @override
  String get newsSnippetsTitle => 'Snippets and known hosts';

  @override
  String get newsStartBody =>
      'Quick connect completes with your hosts and the addresses you have used; below, recent connections with how long they lasted, and the open tunnels.';

  @override
  String get newsStartTitle => 'A start page to get back to work';

  @override
  String get newsSuggestBody =>
      'What comes next shows in gray, from that host\'s history, your snippets and common commands; → types it. All on this computer.';

  @override
  String get newsSuggestTitle => 'Suggestions as you type';

  @override
  String get newsSystemBody2 =>
      'Debian, Ubuntu, Fedora, Alpine and 22 more systems, by their logo in the color of their environment; macOS and Windows, by an icon of their own. For the ones that do not say it when connecting, such as those behind Tailscale SSH, “Find out the system” in their menu reads /etc/os-release; or on every host, from Settings › General.';

  @override
  String get newsSystemTitle2 => 'Each server\'s system, by its logo';

  @override
  String get newsTerminalBody =>
      'Copy on select, paste with a right click, errors and addresses in color, a Mac\'s or a PC\'s shortcuts. Per host: the character set (Latin-1, CP437…), Backspace and colors of its own.';

  @override
  String get newsTerminalTitle => 'The terminal your way';

  @override
  String get newsThemesBody =>
      'Five themes in light and dark, layers that mix, text size, minimum contrast and reduced motion.';

  @override
  String get newsThemesTitle => 'Themes and visual accessibility';

  @override
  String get newsTunnelsBody =>
      'Local, remote and SOCKS5, opened on connect; and HTTP and SOCKS5 proxies to reach the server.';

  @override
  String get newsTunnelsTitle => 'Saved tunnels and proxy';

  @override
  String get newsWorkspacesBody =>
      'Save your tabs and panes by name and open them again, connected, from the library or the palette.';

  @override
  String get newsWorkspacesTitle => 'Workspaces';

  @override
  String get next => 'Next';

  @override
  String get no => 'No';

  @override
  String noAnswerFor(int seconds) {
    return 'No answer for $seconds s.';
  }

  @override
  String get noGroup => 'No group';

  @override
  String get noGroupMatches => 'No group matches.';

  @override
  String get noHostsBody => 'Add one or bring them from your ~/⁠.ssh/⁠config.';

  @override
  String get noHostsTitle => 'No hosts yet';

  @override
  String get noIdentities => 'No identities yet';

  @override
  String get noIdentitiesBody =>
      'An identity puts a user, their keys and the agent under a name (“deploy in production”). Put it on a group and all its hosts log in the same way; change it once and they all change.';

  @override
  String get noIdentityInherited => 'No group sets one';

  @override
  String get noIdentityNow => 'No identity';

  @override
  String get noJumpsYet => 'None yet.';

  @override
  String get noKeys => 'No keys in ~/.ssh';

  @override
  String get noKeysBody =>
      'Make one with “New key…”, or bring in one you have with “Import…”.';

  @override
  String get noKeysYet =>
      'No keys: the usual ones in ~/.ssh and the agent\'s are tried.';

  @override
  String get noKnownHosts => 'You trust no keys yet';

  @override
  String get noKnownHostsBody =>
      'Server keys show up here when you connect and trust them.';

  @override
  String noMatches(String filter) {
    return 'Nothing matches “$filter”';
  }

  @override
  String get noParent => 'No group';

  @override
  String get noPostQuantumNote =>
      'The server offers no post-quantum key exchange (mlkem768x25519; OpenSSH has it since 10.0).';

  @override
  String noPublicKey(String name) {
    return '$name has no .pub and is encrypted: its public half cannot be read without the passphrase.';
  }

  @override
  String get noResponse => 'no answer';

  @override
  String get noResults => 'No host matches.';

  @override
  String get noSnippetMatches => 'No snippet matches';

  @override
  String get noSnippets => 'No snippets yet';

  @override
  String noSnippetsBody(String braces) {
    return 'A snippet is a saved command you send to a terminal with a shortcut. What you write between $braces is asked when it runs.';
  }

  @override
  String get noSnippetsYet =>
      'No snippets yet. Make one in Library › Snippets.';

  @override
  String get noTunnels => 'No tunnels yet';

  @override
  String get noTunnelsBody =>
      'A tunnel takes a port of this computer to a service only the server sees (a database, a dashboard), or the other way round. Create one, or bring them from your ~/.ssh/config.';

  @override
  String get noWorkspaces => 'No workspaces yet';

  @override
  String get noWorkspacesBody =>
      'Open the tabs and split the panes as you like them, then keep them with “Save the open tabs…” (also in a tab\'s menu and in the command palette).';

  @override
  String get notNow => 'Not now';

  @override
  String notResponding(String host) {
    return '$host is not responding';
  }

  @override
  String get notSaved => 'not saved';

  @override
  String get notes => 'Notes';

  @override
  String nowIdentity(String identity) {
    return 'Now: $identity';
  }

  @override
  String nowIdentityFromGroup(String identity, String group) {
    return 'Now: $identity, from the group $group';
  }

  @override
  String get nowNoIdentity => 'now: none';

  @override
  String get offerOnlyTheseKeys => 'Offer only these keys';

  @override
  String get offerOnlyTheseKeysNote =>
      'Do not try the agent\'s other keys (IdentitiesOnly). Useful when the server gives up after a few tries.';

  @override
  String get ok => 'OK';

  @override
  String get onConnect => 'On connect';

  @override
  String get onExit => 'When the shell exits';

  @override
  String get onExitAlways => 'Always close';

  @override
  String get onExitClean => 'Close if it ends well';

  @override
  String get onExitHelp =>
      'With exit or logout, the pane (or the tab, if it is the last one) closes by itself. If the program ends with an error, it stays open so you can read what happened, unless “Always close” is on. A connection that drops never closes by itself: it keeps reconnecting.';

  @override
  String get onExitNever => 'Keep it open';

  @override
  String get onSecurityKey => 'On a security key (FIDO2)';

  @override
  String get onSecurityKeyNote =>
      'Touch the key when it blinks. The file keeps no secret: without the key it is useless, and nobody can get the key out of it.';

  @override
  String get onSend => 'On send';

  @override
  String get onSessionHide => 'Hidden';

  @override
  String get onSessionKeep => 'As it is';

  @override
  String get onSessionRail => 'Rail';

  @override
  String get onThisComputer => 'On this computer';

  @override
  String get onlyTheServer => 'Only the server';

  @override
  String get onlyThisComputer => 'Only this computer';

  @override
  String get open => 'Open';

  @override
  String get openAction => 'Open';

  @override
  String openCount(int count) {
    return '$count open';
  }

  @override
  String get openHosts => 'Open Hosts';

  @override
  String get openLocal => 'Open a local terminal';

  @override
  String openOnConnect(String host) {
    return 'Open when connecting to $host';
  }

  @override
  String get openOnConnectNote =>
      'From a terminal or SFTP. If the port is taken, the connection goes on and the tunnel says so.';

  @override
  String get openOtherHere => 'Open something else here…';

  @override
  String get openRemote => 'Open';

  @override
  String openRemoteFailed(String name, String reason) {
    return '$name: could not open. $reason';
  }

  @override
  String openRemoteFollowing(String name) {
    return '$name opened here: it goes up to the server each time you save it.';
  }

  @override
  String get openRemoteWith => 'Open with…';

  @override
  String get openSection => 'Open';

  @override
  String get openSftp => 'Open SFTP';

  @override
  String openSshStillWarns(String command) {
    return 'Vaelik does not change ~/.ssh/known_hosts: ssh will keep warning until you remove the old key from there ($command).';
  }

  @override
  String openTabsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open tabs',
      one: '1 open tab',
    );
    return '$_temp0';
  }

  @override
  String get openTunnels => 'Open tunnels';

  @override
  String get openRunsAction => 'Run it';

  @override
  String openRunsBody(String type) {
    return 'This computer runs .$type files when it opens them, and whoever put this one on the server decided what it does. Open it only if you trust it; to read it, use “Open with…”.';
  }

  @override
  String openRunsTitle(String name) {
    return '“$name” runs instead of opening';
  }

  @override
  String get openWithHelp =>
      'A command, such as code, gedit or kate; the file goes at the end. If its path has spaces, put it in quotes.';

  @override
  String get openWithHelpMac =>
      'An app\'s name (TextEdit, Visual Studio Code) or a command (/usr/local/bin/subl). If the path of a command has spaces, put it in quotes.';

  @override
  String get openWithProgram => 'Program';

  @override
  String openWithTitle(String name) {
    return 'Open “$name” with';
  }

  @override
  String get optionAltBoth => 'Both';

  @override
  String get optionAltLeft => 'The left one';

  @override
  String get optionAltOff => 'Neither';

  @override
  String get optionAltRight => 'The right one';

  @override
  String get optionAsAlt => 'Option as Alt';

  @override
  String get optionAsAltHelp =>
      'The Option that is Alt sends Esc + key, as emacs and readline expect; the other still types symbols such as @ or €.';

  @override
  String get orAnAddress => 'or an address: user@host:port';

  @override
  String get orTypeAPath => 'or type a path: ~, %h, %r and %u work';

  @override
  String ownUserWins(String user) {
    return 'It sets its own user ($user), which still wins.';
  }

  @override
  String get paletteActions => 'Actions';

  @override
  String get paletteBroadcast => 'Broadcast in this tab (on or off)';

  @override
  String get paletteChoose => 'choose';

  @override
  String get paletteClose => 'close';

  @override
  String get paletteCloseOtherTabs => 'Close the other tabs';

  @override
  String get paletteDo => 'do it';

  @override
  String get paletteDuplicateTab => 'Duplicate the tab';

  @override
  String get paletteForget => 'remove from history';

  @override
  String get paletteHere => 'here';

  @override
  String get paletteHint =>
      'Find a host, a tab, an action or a command you ran…';

  @override
  String get paletteHistory => 'History';

  @override
  String get paletteHosts => 'Hosts';

  @override
  String get paletteLockVault => 'Lock vault';

  @override
  String get paletteNothing => 'Nothing matches.';

  @override
  String get paletteOnlyActions => 'actions only';

  @override
  String get paletteOpen => 'open';

  @override
  String get paletteRecent => 'Recent';

  @override
  String get paletteRenameTab => 'Rename the tab…';

  @override
  String get paletteRun => 'run';

  @override
  String get paletteTabs => 'Open tabs';

  @override
  String get paletteTypeOnly => 'type only';

  @override
  String get paneOpenTabs => 'Open tabs';

  @override
  String get paneOpenTabsNote => 'move into this pane';

  @override
  String get paneOptions => 'Pane options';

  @override
  String get paneSearch => 'Search a tab or a host';

  @override
  String get paneWhat => 'What do you open in this pane?';

  @override
  String get parityEven => 'Even';

  @override
  String get parityNone => 'None';

  @override
  String get parityOdd => 'Odd';

  @override
  String get partNote =>
      'Files are copied under a temporary name (.part) and renamed at the end: if it is cut short, the real file is never left half written and the copy can be resumed.';

  @override
  String get passphraseField => 'Passphrase';

  @override
  String get passphraseOptional => 'Passphrase (optional)';

  @override
  String get passphraseTitle => 'Key passphrase';

  @override
  String get passphrasesDiffer => 'The two passphrases differ.';

  @override
  String get passwordTitle => 'Password';

  @override
  String get passwordsNever =>
      'Passwords never come along: Vaelik asks for them when connecting.';

  @override
  String get paste => 'Paste';

  @override
  String get pasteHasHidden =>
      'It holds characters that do not show, in amber: a terminal obeys them even though it does not show them.';

  @override
  String get pasteHiddenTitle => 'Paste with characters that do not show?';

  @override
  String pasteInPanes(int total) {
    return 'Paste in $total panes';
  }

  @override
  String get pasteMultiBody =>
      'The text has line breaks or other sequences that can run commands when pasted.';

  @override
  String get pasteMultiTitle => 'Paste several lines?';

  @override
  String pasteOnlyHere(String name) {
    return 'Paste only in $name';
  }

  @override
  String pasteSendTo(String name) {
    return 'Send to: $name';
  }

  @override
  String get pause => 'Pause';

  @override
  String get pauseAll => 'Pause all';

  @override
  String percent(int number) {
    return '$number%';
  }

  @override
  String permApplied(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Permissions changed on $count items',
      one: 'Permissions changed on 1 item',
    );
    return '$_temp0';
  }

  @override
  String permProgress(int done, int found) {
    return 'Changing permissions… $done of $found found';
  }

  @override
  String get permStopped =>
      'Cancelled: some permissions may already have changed.';

  @override
  String permBefore(String mode) {
    return 'Before: $mode';
  }

  @override
  String get permEnter => 'Enter';

  @override
  String get permExecute => 'Execute';

  @override
  String get permGroup => 'Group';

  @override
  String get permOctal => 'Octal';

  @override
  String get permUnavailable => 'The current permissions could not be read.';

  @override
  String get permLinkTarget => 'These changes apply to the link’s target.';

  @override
  String get permSpecialNote =>
      'Three digits keep special bits; four set them on this item. Recursive changes keep each child’s special bits.';

  @override
  String get permOthers => 'Others';

  @override
  String get permOwner => 'Owner';

  @override
  String get permOwnerNote => 'The owner and the group are not changed here.';

  @override
  String get permRead => 'Read';

  @override
  String get permRecursive => 'Also apply to everything inside';

  @override
  String get permRecursiveNote =>
      'Files keep “Execute” only if they already had it.';

  @override
  String get permWrite => 'Write';

  @override
  String get permissionsEllipsis => 'Permissions…';

  @override
  String permissionsOf(String name) {
    return 'Permissions of $name';
  }

  @override
  String get persistentNote =>
      'tmux takes over the whole terminal. What you type there is not kept in the command history, and there are no suggestions or highlighting. If you keep the log, it can be played back, but not searched or exported as text.';

  @override
  String get persistentOff => 'No';

  @override
  String get persistentOn => 'Yes, resume in tmux when Vaelik reopens';

  @override
  String get persistentSession => 'Persistent session';

  @override
  String get pickIdentity => 'Pick an identity or “None”.';

  @override
  String get pinField => 'PIN';

  @override
  String get pinSidebar => 'Keep the sidebar open';

  @override
  String pixels(int size) {
    return '$size px';
  }

  @override
  String get policyAcceptNew => 'Accept new';

  @override
  String get policyAsk => 'Ask';

  @override
  String get policyStrict => 'Strict';

  @override
  String get port => 'Port';

  @override
  String portBusyNow(int port) {
    return 'Port $port is taken now.';
  }

  @override
  String get portHere => 'Port here';

  @override
  String portOnHost(String host) {
    return 'Port on $host';
  }

  @override
  String portNeedsAdminNow(int port) {
    return 'Port $port needs administrator rights.';
  }

  @override
  String portNotAllowedNow(int port) {
    return 'The system does not allow port $port: it is reserved, or another program has it.';
  }

  @override
  String get portRange => 'The port goes from 1 to 65535.';

  @override
  String get postQuantum => 'post-quantum';

  @override
  String postQuantumKex(String kex) {
    return '$kex (post-quantum)';
  }

  @override
  String get postQuantumTip =>
      'Post-quantum: the key exchange is designed so that whoever records the connection today cannot decrypt it later with a quantum computer.';

  @override
  String get pressEnterAtTheEnd => 'Press Enter at the end';

  @override
  String get pressEnterAtTheEndNote =>
      'Turn it off to leave the command typed and check it before running it.';

  @override
  String get preview => 'Preview';

  @override
  String previewCannotImport(String protocol) {
    return '$protocol: not usable yet';
  }

  @override
  String get previewChanges => 'What changes on the way in';

  @override
  String previewChangeOff(String warning) {
    return 'Not about what is ticked: $warning';
  }

  @override
  String get previewCompletes => 'can be completed';

  @override
  String previewHostsOf(int selected, int total) {
    return '$selected of $total hosts';
  }

  @override
  String previewIdentities(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count identities',
      one: '1 identity',
    );
    return '$_temp0';
  }

  @override
  String get previewIncomplete => 'incomplete';

  @override
  String previewIntoExisting(String name) {
    return 'In “$name”, the group of the earlier import';
  }

  @override
  String get previewIntoGroup => 'In the group';

  @override
  String get previewNoAddress => 'No address: it cannot be imported';

  @override
  String get previewTrustTitle => 'Host keys: review before trusting';

  @override
  String get previewTrustHelp =>
      'Select only keys you have verified. This trust applies to the whole vault, including hosts you do not import. An authority or wildcard pattern can grant trust to many servers.';

  @override
  String previewKeyFound(String path) {
    return '→ $path · the same public key';
  }

  @override
  String previewKeyMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'It is not in ~/.ssh. Without it, the $count that use it have no key.',
      one: 'It is not in ~/.ssh. Without it, what uses it has no key.',
      zero: 'It is not in ~/.ssh.',
    );
    return '$_temp0';
  }

  @override
  String get previewKeyReaches =>
      'Anything you brought before that used it and was left without it will use it too, unless you have set another key or an identity for it or its group.';

  @override
  String get previewKeys => 'Keys';

  @override
  String previewKnownHosts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count known hosts',
      one: '1 known host',
    );
    return '$_temp0';
  }

  @override
  String get previewLive => 'Changes show at once across the window.';

  @override
  String previewNoPasswords(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The $count saved passwords and passphrases do not come along: Vaelik asks for them when connecting.',
      one: 'The saved password or passphrase does not come along: Vaelik asks for it when connecting.',
    );
    return '$_temp0';
  }

  @override
  String previewSaveKey(String path) {
    return 'Save it to $path';
  }

  @override
  String previewShowAll(int count) {
    return 'Show all $count';
  }

  @override
  String get previewKeyUnencrypted =>
      'It has no passphrase: the file will not be encrypted.';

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
      other: ' in $groups groups',
      one: ' in 1 group',
      zero: '',
    );
    return '$_temp0$_temp1';
  }

  @override
  String previewTitle(String program) {
    return 'Import from $program';
  }

  @override
  String previewTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tunnels',
      one: '1 tunnel',
    );
    return '$_temp0';
  }

  @override
  String previewWarnings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count warnings',
      one: '1 warning',
    );
    return '$_temp0';
  }

  @override
  String get privateKey => 'Private key';

  @override
  String promptOldRsa(String setting) {
    return 'The RSA key did not let you in. If the server is an old one, it may ask for SHA-1 signatures: allow them under “Advanced” in the host, in “$setting”.';
  }

  @override
  String get protection => 'Protection';

  @override
  String get protocol => 'Protocol';

  @override
  String get protocolSerial => 'Serial port';

  @override
  String get proxy => 'Proxy';

  @override
  String get proxyHttpNote =>
      'With an HTTP proxy the CONNECT request is not encrypted: the proxy sees which host and port you connect to, not what goes over SSH.';

  @override
  String proxyLoginBody(String proxy) {
    return '$proxy asks for a user and password to let you through. They are not saved.';
  }

  @override
  String get proxyLoginTitle => 'The proxy asks you to log in';

  @override
  String get proxyNone => 'No proxy';

  @override
  String get proxyNotWithCommand =>
      'With a ProxyCommand the proxy is not used.';

  @override
  String get proxyRouteTitle => 'The route becomes';

  @override
  String get proxyServer => 'Proxy server';

  @override
  String get proxyUser => 'Proxy user';

  @override
  String get proxyUserHelp =>
      'Optional. The password is asked for when connecting and not saved.';

  @override
  String publicKeyCopied(String name) {
    return 'Public key of $name copied.';
  }

  @override
  String get queueAllDone => 'All finished';

  @override
  String queueFailed(int count) {
    return '$count failed';
  }

  @override
  String queuePaused(int count) {
    return '$count paused';
  }

  @override
  String queueQueued(int count) {
    return '$count queued';
  }

  @override
  String queueRunning(int count) {
    return '$count running';
  }

  @override
  String queueUncopied(int count) {
    return '$count not copied';
  }

  @override
  String get quickConnectHint => 'user@server:port or a host\'s name';

  @override
  String get quickConnectInvalid => 'Type an address like user@server:port.';

  @override
  String get quit => 'Quit';

  @override
  String quitBody(String what) {
    return 'This cuts off: $what.';
  }

  @override
  String quitLosesEdits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count remote files have changes that were not uploaded and would be lost. Unlock the vault to upload or keep them.',
      one: '1 remote file has changes that were not uploaded and would be lost. Unlock the vault to upload or keep them.',
    );
    return '$_temp0';
  }

  @override
  String quitSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open sessions',
      one: '1 open session',
    );
    return '$_temp0';
  }

  @override
  String get quitTitle => 'Quit Vaelik?';

  @override
  String quitTransfers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count transfers under way',
      one: '1 transfer under way',
    );
    return '$_temp0';
  }

  @override
  String quitTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open tunnels',
      one: '1 open tunnel',
    );
    return '$_temp0';
  }

  @override
  String get readFailedTitle => 'Could not read it';

  @override
  String readFormat(String program) {
    return 'It is $program’s, but not as expected (more in Details).';
  }

  @override
  String get readNotRecognized =>
      'Which program it comes from is not recognized. Choose the one PuTTY (.reg), MobaXterm (.mxtsessions) or SecureCRT (.xml) exports, or Tabby’s config.yaml.';

  @override
  String get readOsRelease => 'Read /etc/os-release';

  @override
  String get readOsReleaseEverywhere => 'Read /etc/os-release on every host';

  @override
  String get readOsReleaseEverywhereHelp =>
      'To tell the system of the servers that do not say it when connecting. It runs a command on each one; a host or a group can turn it off. On this device only.';

  @override
  String get readOsReleaseNote =>
      'To tell the system better; it runs a command on the server. Off, nothing runs.';

  @override
  String get readOsReleaseOff => 'No';

  @override
  String get readOsReleaseOn => 'Yes, when connecting';

  @override
  String get readTermius => 'Read Termius';

  @override
  String get readTermiusKeychain =>
      'The system did not let Vaelik use Termius’s key from the keychain. Try again and choose “Allow”.';

  @override
  String get readTermiusKeychainOther =>
      'Termius’s key could not be read from the system keyring. Check that it is unlocked and try again.';

  @override
  String get readTermiusKeychainWindows =>
      'Termius’s key could not be read from Windows Credential Manager. Try again.';

  @override
  String get readTermiusNoKey =>
      'Termius’s key is not in the keychain. Open Termius once on this computer and try again.';

  @override
  String get readTermiusNoSecretTool =>
      'The program secret-tool, which reads Termius’s key from the keychain, is missing. Install libsecret-tools (Debian, Ubuntu) or libsecret (Fedora, Arch) and try again.';

  @override
  String get readTermiusNotFound =>
      'There is no Termius data on this computer.';

  @override
  String get readTermiusTooBig =>
      'Termius’s data is larger than Vaelik can read at once. Nothing was imported.';

  @override
  String get readTermiusWrongKey =>
      'The keychain’s key does not open Termius’s data; Termius may have changed its format. Nothing was imported.';

  @override
  String get readUnreadable => 'The file could not be read (more in Details).';

  @override
  String get readingFile => 'Reading the file…';

  @override
  String readingProgram(String program) {
    return 'Reading $program’s data…';
  }

  @override
  String get readyBody => 'These shortcuts get you almost everywhere:';

  @override
  String get readyTitle => 'All set';

  @override
  String get receives => 'Receives';

  @override
  String get recentConnections => 'Recent connections';

  @override
  String get recentConnectionsHelp =>
      'The connections you open are kept on this device (never in the vault) to go back to them from the palette. Local terminals are not.';

  @override
  String get recentEmptyBody =>
      'What you open shows here, with when and for how long, to go back with a click.';

  @override
  String get recentEmptyTitle => 'No connections yet';

  @override
  String get reconnect => 'Reconnect';

  @override
  String get reconnectingEllipsis => 'Reconnecting…';

  @override
  String reconnectingStage(String stage) {
    return 'Reconnecting: $stage';
  }

  @override
  String get reduceMotion => 'Reduce motion';

  @override
  String get reimportNote =>
      'If you import again, your changes are kept: only what is new comes in, and what came in incomplete is completed.';

  @override
  String get reload => 'Reload';

  @override
  String get remoteChangedBody =>
      'Someone changed it since you opened it here. If you upload yours, what they changed is lost; if you cancel, your copy stays here and you are asked again on saving.';

  @override
  String remoteChangedTitle(String name) {
    return '“$name” changed on the server';
  }

  @override
  String get remoteChangedUpload => 'Upload mine over it';

  @override
  String remoteEditConflict(String name) {
    return '$name: changed on the server, and yours was not uploaded';
  }

  @override
  String remoteEditFailed(String name, String reason) {
    return '$name: could not upload. $reason';
  }

  @override
  String remoteEditNotUploaded(String name) {
    return '$name: not uploaded';
  }

  @override
  String get remoteEditStop => 'Stop uploading it';

  @override
  String remoteEditUploaded(String name, String time) {
    return '$name: uploaded at $time';
  }

  @override
  String remoteEditUploading(String name) {
    return '$name: uploading…';
  }

  @override
  String remoteEditWatching(String name) {
    return '$name: goes up on saving';
  }

  @override
  String remoteSentence(String host, String port, String dest) {
    return 'What connects on $host to port $port reaches $dest on this computer.';
  }

  @override
  String get remove => 'Remove';

  @override
  String get removeCertificate => 'Remove the certificate';

  @override
  String get removeFavorite => 'Remove from favorites';

  @override
  String get removeKey => 'Remove the key';

  @override
  String replaceFileBody(String path) {
    return 'There is a file at $path already: what it has will be lost.';
  }

  @override
  String replaceFileTitle(String name) {
    return 'Replace $name?';
  }

  @override
  String removeTag(String tag) {
    return 'Remove $tag';
  }

  @override
  String get removeTheLine => 'Remove the line';

  @override
  String get rename => 'Rename';

  @override
  String get renameEllipsis => 'Rename…';

  @override
  String get renameTab => 'Rename…';

  @override
  String get renameTabHelp => 'Empty to go back to the host\'s name';

  @override
  String get renameTabTitle => 'Rename tab';

  @override
  String renameTitle(String name) {
    return 'Rename $name';
  }

  @override
  String get renameWorkspace => 'Rename the workspace';

  @override
  String get reopenTab => 'Reopen closed tab';

  @override
  String get repeatPassphrase => 'Again';

  @override
  String replaceWorkspaceBody(String before, String after) {
    return 'It now keeps $before. It will keep the open tabs instead: $after. This cannot be undone.';
  }

  @override
  String replaceWorkspaceTitle(String name) {
    return 'Replace “$name”?';
  }

  @override
  String get reportCopied => 'Copied. Paste it in your report.';

  @override
  String get reportCore => 'core';

  @override
  String reportCounts(
    int hosts,
    int groups,
    int tunnels,
    int identities,
    int snippets,
  ) {
    return 'Hosts: $hosts · groups: $groups · tunnels: $tunnels · identities: $identities · snippets: $snippets';
  }

  @override
  String reportAgentForwards(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count hosts forward the SSH agent: their servers can use your keys while you are connected.',
      one: '1 host forwards the SSH agent: its server can use your keys while you are connected.',
    );
    return '$_temp0 Change it in each host, under “Advanced”.';
  }

  @override
  String reportCreated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new hosts',
      one: '1 new host',
    );
    return '$_temp0';
  }

  @override
  String get reportErrors =>
      'Errors in this session, by type and place in the code:';

  @override
  String get reportHow =>
      'Paste it in the issue with what you were doing, what you expected and what happened, as the test guide asks.';

  @override
  String get reportNotEverything => 'Not everything could be brought in:';

  @override
  String get reportProblem => 'Report a problem';

  @override
  String get reportProblemEllipsis => 'Report a problem…';

  @override
  String get reportProblemHint =>
      'Copies the version and the system to paste in your report.';

  @override
  String reportSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count were imported before and left as they were',
      one: '1 was imported before and left as it was',
    );
    return '$_temp0';
  }

  @override
  String get reportText => 'text';

  @override
  String get reportTheme => 'Theme';

  @override
  String reportTitle(int count, String program) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hosts imported from $program',
      one: '1 host imported from $program',
      zero: 'Nothing new from $program',
    );
    return '$_temp0';
  }

  @override
  String reportTitleNoHosts(String program) {
    return 'Imported from $program';
  }

  @override
  String reportTunnels(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new tunnels',
      one: '1 new tunnel',
    );
    return '$_temp0';
  }

  @override
  String get reportWhat =>
      'This is what gets copied. It has no hosts, addresses, users or keys.';

  @override
  String get reportWhere => 'They are in the group “~/.ssh/config”.';

  @override
  String reportWhere2(String group) {
    return 'They are in the “$group” group of the sidebar, with its subgroups.';
  }

  @override
  String get resetTheme => 'Reset';

  @override
  String get restart => 'Restart';

  @override
  String get restorePanes => 'Back to the panes';

  @override
  String get resume => 'Resume';

  @override
  String get retry => 'Retry';

  @override
  String retryIn(int attempt, int secs) {
    return 'Try $attempt in $secs s.';
  }

  @override
  String get retryNow => 'Retry now';

  @override
  String downForRetryIn(String away, int secs) {
    return 'Disconnected for $away. Next try in $secs s.';
  }

  @override
  String get noConnection => 'Disconnected.';

  @override
  String get searchGroups => 'Search groups';

  @override
  String get seeTerminal => 'See the terminal';

  @override
  String serverSays(String label) {
    return '“$label” says:';
  }

  @override
  String get unfoldReconnect => 'See the reconnection details';

  @override
  String get revealInExplorer => 'Show in Explorer';

  @override
  String get revealInFinder => 'Show in Finder';

  @override
  String get revealInFolder => 'Show the folder';

  @override
  String get review => 'Review';

  @override
  String get reviewKey => 'Review the key…';

  @override
  String get rightClickPaste => 'Paste with a right click';

  @override
  String get rightClickPasteHelp =>
      'As in PuTTY. The terminal\'s menu is still there with Ctrl and a right click.';

  @override
  String get route => 'How to get there';

  @override
  String get routeDirect => 'Direct';

  @override
  String get routeJump => 'Jumping through another host';

  @override
  String get routeStart => 'this computer';

  @override
  String get runEllipsis => 'Run…';

  @override
  String get runIn => 'Run in…';

  @override
  String runOnHostsAction(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n hosts',
      one: '1 host',
      zero: 'no host',
    );
    return 'Run on $_temp0';
  }

  @override
  String get runOnHostsAll => 'All shown';

  @override
  String get runOnHostsFilter => 'Filter by name, address, group or tag';

  @override
  String runOnHostsMax(int max) {
    return 'Up to $max at a time.';
  }

  @override
  String get runOnHostsMenu => 'On several hosts…';

  @override
  String get runOnHostsNone => 'None';

  @override
  String get runOnHostsNote =>
      'Each host in its pane of a new tab, where its result shows. Those connected already do not log in again.';

  @override
  String get runOnHostsTelnet =>
      'Telnet hosts are not listed: the command would land in their login and stay in their logs.';

  @override
  String runOnHostsTitle(String snippet) {
    return '“$snippet” on several hosts';
  }

  @override
  String runSnippetBroadcast(int count) {
    return 'Goes to the $count panes that receive the broadcast';
  }

  @override
  String get runSnippetHint => 'Fill in what it asks. It is not saved.';

  @override
  String runSnippetIn(String where) {
    return 'In $where';
  }

  @override
  String runSnippetTitle(String name) {
    return 'Run “$name”';
  }

  @override
  String get settingsNotSaved =>
      'The settings could not be saved. The changes last until you quit Vaelik.';

  @override
  String get shrinkPane => 'Make the pane smaller';

  @override
  String get sidebarNarrower => 'Narrower';

  @override
  String get sidebarWider => 'Wider';

  @override
  String snippetNotSentTo(String names) {
    return 'Not sent to $names: the session was not ready, or it changed.';
  }

  @override
  String snippetQueuedNotSent(String name) {
    return 'The command that was waiting for the connection was not sent to $name.';
  }

  @override
  String get snippetReviewHelp =>
      'Exactly this text will be sent. Review every line and destination before continuing.';

  @override
  String get snippetStartupReview => 'Snippet on connection';

  @override
  String get sameHost => 'the same host';

  @override
  String get sampleComment => 'a grey comment';

  @override
  String get sampleError => 'error:';

  @override
  String get sampleErrorText => 'could not read .env';

  @override
  String get sampleWarning => 'warning:';

  @override
  String get sampleWarningText => '2 pending migrations';

  @override
  String get save => 'Save';

  @override
  String get saveAndConnect => 'Save and connect';

  @override
  String get saveAndOpen => 'Save and open';

  @override
  String get saveAs => 'Save as';

  @override
  String get saveAsHost => 'Save as a host…';

  @override
  String saveFailed(String error) {
    return 'Could not save: $error';
  }

  @override
  String saveKeyFailed(String error) {
    return 'Could not save the key: $error';
  }

  @override
  String get saveOpenTabs => 'Save the open tabs…';

  @override
  String get saveTabsNeedsTabs => 'Open a tab to be able to save it.';

  @override
  String get saveWorkspaceIntro =>
      'The open terminal and file tabs, with their panes. When it opens, each pane connects again.';

  @override
  String get saveWorkspaceTitle => 'Save as a workspace';

  @override
  String get savedHost => 'Saved host';

  @override
  String get scrollback => 'Scrollback';

  @override
  String get scrollbackHelp => 'For new tabs.';

  @override
  String scrollbackLines(String lines) {
    return '$lines lines';
  }

  @override
  String get search => 'Search';

  @override
  String get searchHosts => 'Search hosts';

  @override
  String get searchKeys => 'Search by name, fingerprint or host';

  @override
  String get searchKnownHosts => 'Search a host, a fingerprint…';

  @override
  String get sectionConnection => 'Connection';

  @override
  String get sectionEnvironment => 'Environment';

  @override
  String get sectionGeneral => 'General';

  @override
  String get sectionSystem => 'System';

  @override
  String get securityKeyPill => 'Security key';

  @override
  String securityKeyPinBody(String key) {
    return 'The key $key asks for its security key\'s PIN.';
  }

  @override
  String get securityKeyPinMissing =>
      'Type the key\'s PIN: a key that asks for it every time needs it.';

  @override
  String get securityKeyPinOptional => 'Key PIN (if it has one)';

  @override
  String get securityKeyPinTitle => 'Security key PIN';

  @override
  String seenFrom(String host) {
    return 'as $host sees it';
  }

  @override
  String get seenFromHere => 'as this computer sees it';

  @override
  String get selectAll => 'All';

  @override
  String get selectAllText => 'Select all';

  @override
  String selectedCount(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count selected ($size)',
      one: '1 selected ($size)',
    );
    return '$_temp0';
  }

  @override
  String selectedCountOnly(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count selected',
      one: '1 selected',
    );
    return '$_temp0';
  }

  @override
  String selectedOf(int selected, int total) {
    return '$selected of $total';
  }

  @override
  String get sendAction => 'Send';

  @override
  String sendToPanes(int count) {
    return 'Send to $count panes';
  }

  @override
  String get separatePanes => 'Split the panes into tabs';

  @override
  String get serialBaud => 'Speed';

  @override
  String get serialBaudMissing => 'Set a speed.';

  @override
  String serialBaudUnit(int baud) {
    return '$baud baud';
  }

  @override
  String get serialDataBits => 'Data bits';

  @override
  String get serialFlow => 'Flow control';

  @override
  String get serialLine => 'Speed and format';

  @override
  String get serialOpenEllipsis => 'Open a serial port…';

  @override
  String get serialOpenNote =>
      'For a router\'s or a switch\'s console, with its cable: nearly always 9600 baud, 8N1.';

  @override
  String get serialOpenTitle => 'Open a serial port';

  @override
  String get serialParity => 'Parity';

  @override
  String get serialPortMissing => 'Pick the port.';

  @override
  String get serialPortsNone => 'No serial port is connected.';

  @override
  String get serialPortsTooltip => 'This computer\'s ports';

  @override
  String get serialSendBreak => 'Send a break down the serial port';

  @override
  String get serialStopBits => 'Stop bits';

  @override
  String serialSummary(int baud, String frame, String flow) {
    return '$baud baud, $frame, $flow';
  }

  @override
  String get serialSummaryNoFlow => 'no flow control';

  @override
  String get sessionClosed => 'Session closed.';

  @override
  String sessionClosedCode(int code) {
    return 'Session closed (code $code).';
  }

  @override
  String sessionClosedSignal(String signal) {
    return 'Session ended by signal $signal.';
  }

  @override
  String get sessionLog => 'Session log';

  @override
  String get sessionLogNote =>
      'Never what you type. Watched and searched in Session logs. What happens in tmux, GNU Screen or Mosh can be played back, but not searched or exported as text.';

  @override
  String get sessionLogOff => 'No';

  @override
  String get sessionLogOn => 'Yes, what appears on screen';

  @override
  String get sessionResumed => 'tmux session found again';

  @override
  String get setHereHint => 'A click sets it here only';

  @override
  String setHereIdentitySays(String value) {
    return 'Set here; the identity says $value';
  }

  @override
  String setHereWouldInherit(String value) {
    return 'Set here; it would inherit $value';
  }

  @override
  String get settings => 'Settings';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsGeneral => 'General';

  @override
  String get settingsHighlight => 'Highlighting';

  @override
  String get settingsLogs => 'Logs';

  @override
  String get settingsMouse => 'Mouse';

  @override
  String get settingsShortcuts => 'Shortcuts';

  @override
  String get settingsTerminal => 'Terminal';

  @override
  String get settingsWindow => 'Window';

  @override
  String sftpConnected(String label) {
    return 'SFTP on $label';
  }

  @override
  String get sftpKeysApple =>
      'Return opens · ⌘↑ goes up · Tab switches side · F2 renames · ⌘⌫ deletes';

  @override
  String get sftpKeysOther =>
      'Enter opens · Backspace goes up · Tab switches side · F2 renames · Del deletes';

  @override
  String sftpTabTitle(String label) {
    return 'SFTP · $label';
  }

  @override
  String get shape => 'Shape';

  @override
  String get shiftPrefix => 'Shift+';

  @override
  String get shortcutAll => 'all shortcuts';

  @override
  String get shortcutConnectTyped =>
      'Connect to what you typed, on the start page';

  @override
  String get shortcutCopyAcross => 'Copy the selection to the other side';

  @override
  String get shortcutFindNewer => 'Next match, further down';

  @override
  String get shortcutFindOlder => 'Previous match, further up';

  @override
  String get shortcutGoToPane => 'Go to the pane in that direction';

  @override
  String get shortcutGoToTab => 'Go to tab 1 to 8';

  @override
  String get shortcutHidden => 'Show or hide hidden files';

  @override
  String get shortcutHistoryEnds => 'Start or end of the scrollback';

  @override
  String get shortcutHistoryPage => 'Scroll back or forward a page';

  @override
  String get shortcutHosts => 'All hosts, on their page';

  @override
  String get shortcutLastTab => 'Go to the last tab';

  @override
  String get shortcutLocal => 'Opens a local terminal';

  @override
  String get shortcutMenu => 'Open the menu';

  @override
  String get shortcutNewHost => 'Creates a new host';

  @override
  String get shortcutNextTab => 'Next tab';

  @override
  String get shortcutPalette => 'Search everything: hosts, tabs and actions';

  @override
  String get shortcutPermissions => 'Permissions';

  @override
  String get shortcutPreviousTab => 'Previous tab';

  @override
  String get shortcutProfile => 'Shortcuts of';

  @override
  String get shortcutProfileHelp =>
      'A Mac\'s go with ⌘ (on Windows and Linux, the system key); a PC\'s, with Ctrl+Shift.';

  @override
  String get shortcutProfileMac => 'Mac';

  @override
  String get shortcutProfilePc => 'PC';

  @override
  String get shortcutProfileSystem => 'This computer';

  @override
  String get shortcutRegions => 'Go to the header, the footer and the queue';

  @override
  String get shortcutSearch => 'Searches your hosts';

  @override
  String get shortcutSettings => 'Opens the settings';

  @override
  String get shortcutSidebar => 'sidebar';

  @override
  String get shortcutSwitchSide => 'Switch to the other side';

  @override
  String get shortcutTextBigger => 'Larger text in the tab';

  @override
  String get shortcutTextReset => 'Usual text size';

  @override
  String get shortcutTextSmaller => 'Smaller text in the tab';

  @override
  String get shortcutsForms => 'Editors and dialogs';

  @override
  String shortcutsNone(String query) {
    return 'No shortcut matches “$query”';
  }

  @override
  String get shortcutsPanes => 'Panes';

  @override
  String get shortcutsSearch => 'Search an action or a key';

  @override
  String get shortcutsTabs => 'Tabs';

  @override
  String get shortcutsTerminal => 'Terminal';

  @override
  String get shortcutsTitle => 'Keyboard shortcuts';

  @override
  String get shortcutsWindow => 'Window';

  @override
  String get showHiddenFiles => 'Show hidden files';

  @override
  String get showQueue => 'Show queue';

  @override
  String showRest(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show the other $count',
      one: 'Show the other one',
    );
    return '$_temp0';
  }

  @override
  String get showSidebar => 'Show the sidebar';

  @override
  String get sidebarHelp =>
      'Remembered when Vaelik closes. Hidden, it shows when the pointer rests on the window\'s left edge.';

  @override
  String get sidebarHidden => 'Hidden';

  @override
  String get sidebarOnSession => 'With a terminal in front';

  @override
  String get sidebarOnSessionHelp =>
      'With a terminal or file tab in front, the sidebar can fold by itself. On the start page and the library pages it is as set above.';

  @override
  String get sidebarOpen => 'Open';

  @override
  String get sidebarRail => 'Rail';

  @override
  String get sidebarSearchHint => 'Search or connect…';

  @override
  String get sidebarSetting => 'Sidebar';

  @override
  String get sidebarWidth => 'Sidebar width';

  @override
  String get sidebarWidthHelp =>
      'Drag the sidebar\'s edge to change it, between 220 and 420 px. A double click on the edge resets it.';

  @override
  String get skCannotVerify =>
      'the key cannot make keys that always ask for its PIN (it lacks credProtect)';

  @override
  String get skLocked =>
      'the key is locked after too many wrong PINs: unplug it and plug it in again';

  @override
  String get skNoAccess =>
      'Windows does not let Vaelik talk to the key: use Windows\' OpenSSH agent (ssh-add) for security keys';

  @override
  String get skNoAccessLinux =>
      'Linux does not let Vaelik open the key: the udev rule that gives access to /dev/hidraw* is missing (the libfido2 or u2f-udev packages install it)';

  @override
  String get skNoKey => 'no security key is plugged in';

  @override
  String get skNotThisKey => 'the key plugged in is not this key\'s';

  @override
  String get skNotTouched => 'the key was not touched in time';

  @override
  String get skOther => 'the security key failed (more in Details)';

  @override
  String get skPinNotSet =>
      'the key has no PIN: set one with its own program and try again';

  @override
  String get skPinRequired => 'the key asks for its PIN';

  @override
  String get skTooManyKeys =>
      'more than one security key is plugged in: leave only this key\'s';

  @override
  String get skWrongPin => 'that is not the key\'s PIN';

  @override
  String get skipGuide => 'Skip the guide';

  @override
  String snippetDeleted(String name) {
    return 'Snippet “$name” deleted';
  }

  @override
  String get snippetEditorHint =>
      'Commands you send to a terminal; what goes between braces is asked.';

  @override
  String get snippetNeedsCommand => 'Write the command.';

  @override
  String get snippetNeedsName => 'Give it a name.';

  @override
  String get snippetNoSecrets =>
      'The command is kept as it is written. What you type when it runs is not kept.';

  @override
  String snippetScriptExample(String open, String close) {
    return 'sudo systemctl restart ${open}service$close';
  }

  @override
  String get snippetSendAgain => 'Repeat there';

  @override
  String get snippetTypeOnlyNote => 'It is left typed, without pressing Enter.';

  @override
  String get snippetWithEnter => 'With Enter at the end.';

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
    return 'In a terminal: $shortcut or the “Snippets” button of the status bar. With broadcast, they go to every pane that receives.';
  }

  @override
  String snippetsIntro(String braces) {
    return 'Saved commands you send to a terminal with a shortcut. What goes between $braces is asked when it runs.';
  }

  @override
  String get sortByModified => 'Sort by date';

  @override
  String get sortByName => 'Sort by name';

  @override
  String get sortBySize => 'Sort by size';

  @override
  String get splitDown => 'Split down';

  @override
  String get splitRight => 'Split right';

  @override
  String splitWith(String name) {
    return 'Split with $name';
  }

  @override
  String get splitWithNote => 'right of the active pane';

  @override
  String stageAuthenticating(String label, String hop) {
    return 'Signing in to $label$hop…';
  }

  @override
  String stageConnecting(String label, String hop) {
    return 'Connecting to $label$hop…';
  }

  @override
  String stageOpeningSftp(String label) {
    return 'Opening SFTP on $label…';
  }

  @override
  String stageOpeningShell(String label) {
    return 'Opening the shell on $label…';
  }

  @override
  String stageTouchKey(String key) {
    return 'Touch the security key ($key)…';
  }

  @override
  String get start => 'Get started';

  @override
  String get startAction => 'Start';

  @override
  String get startColDuration => 'Duration';

  @override
  String get startHere => 'Start here';

  @override
  String get startShortcutHosts => 'all hosts';

  @override
  String get startShortcutLocal => 'local terminal';

  @override
  String get startShortcutNewHost => 'new host';

  @override
  String get startShortcutSearch => 'search';

  @override
  String get startTitle => 'Start';

  @override
  String get starting => 'Starting…';

  @override
  String startupElsewhereBody(String folder) {
    return 'Another Vaelik has this data open (another copy of the app, or a development build). Quit it and open this one again; nothing was changed in $folder.';
  }

  @override
  String startupErrorBody(String folder) {
    return 'They may have been written by a newer version of Vaelik, the folder may lack permissions, or the file may be damaged. Nothing in $folder was deleted or changed.';
  }

  @override
  String get startupErrorDetails => 'Details';

  @override
  String get startupErrorTitle => 'Vaelik could not open its data';

  @override
  String startupNewerBody(String folder) {
    return 'Your data was saved by a newer version of Vaelik. Open it with that version again: nothing was deleted or changed in $folder.';
  }

  @override
  String startupBeforeRenameBody(String folder) {
    return 'This data was encrypted by OpenWard, Vaelik\'s name until 0.4, and Vaelik does not open it. Open it with OpenWard and export a copy as JSON from Settings → Security (if the vault has no password, press “Set password and recovery kit” there first). Then move everything in $folder except settings.json somewhere else, open Vaelik and restore the copy. Nothing was deleted or changed.';
  }

  @override
  String get startupNoFolderBody =>
      'Vaelik could not find or create the folder where it keeps its data. Your home folder may lack permissions. Nothing was deleted or changed.';

  @override
  String get startupQuit => 'Quit';

  @override
  String get startupShowFolder => 'Show the data folder';

  @override
  String get startupSnippet => 'Snippet on connect';

  @override
  String get startupSnippetGone =>
      'A snippet no longer there, or that now asks something';

  @override
  String get startupSnippetNone => 'None';

  @override
  String get startupSnippetNote =>
      'Typed in each new shell as soon as it is ready: on connecting and reconnecting, not when coming back to a persistent session as it was, nor on Telnet hosts, where it would land in the login. Only those that ask nothing.';

  @override
  String get startupSnippetTelnet =>
      'Not typed over Telnet: it would land in the device\'s login and stay in its logs. Run it from Snippets once you are in.';

  @override
  String get state => 'State';

  @override
  String get statusConnected => 'Connected';

  @override
  String get statusConnecting => 'Connecting';

  @override
  String statusError(String error) {
    return 'Error: $error';
  }

  @override
  String get statusFailed => 'The connection failed';

  @override
  String get statusIdle => 'Not connected';

  @override
  String get statusKeyChanged => 'Host key changed';

  @override
  String get statusNotAnswering => 'Not answering';

  @override
  String statusStalled(int seconds) {
    return 'No answer · $seconds s · checking…';
  }

  @override
  String get statusUnencrypted => 'Unencrypted';

  @override
  String get stepAppearance => 'Appearance';

  @override
  String get stepAuthenticating => 'signing in…';

  @override
  String get stepConnecting => 'connecting…';

  @override
  String get stepImport => 'Import';

  @override
  String get stepOpeningSftp => 'opening SFTP…';

  @override
  String get stepOpeningShell => 'opening the shell…';

  @override
  String get stepReady => 'Done';

  @override
  String get stepTouchKey => 'touch your security key…';

  @override
  String get stopAction => 'Stop';

  @override
  String swapWith(String name) {
    return 'Swap with $name';
  }

  @override
  String get systemByBanner => 'From the server\'s banner:';

  @override
  String get systemByOsRelease => 'From /etc/os-release:';

  @override
  String get systemContrast => 'High contrast when the system asks for it';

  @override
  String get systemContrastHelp =>
      'Uses the Alto contraste theme while the system\'s increased contrast is on.';

  @override
  String get systemContrastHelpAndroid =>
      'Uses the Alto contraste theme while the system\'s increased contrast is on. On Android, from version 14.';

  @override
  String get systemDetectAgain => 'Tell it again when connecting';

  @override
  String get systemIcon => 'System icon';

  @override
  String get systemManual => 'Chosen by hand';

  @override
  String systemNotTold(String name) {
    return '“$name” does not tell its system when connecting.';
  }

  @override
  String get systemNotYet => 'Connecting will tell, from the server\'s banner.';

  @override
  String systemOnNextConnection(String name) {
    return 'It will be read when connecting to “$name”.';
  }

  @override
  String systemStillUnknown(String name) {
    return '“$name” does not say it in /etc/os-release either.';
  }

  @override
  String systemTold(String name, String system) {
    return '“$name” runs $system.';
  }

  @override
  String get systemUnknown => 'Unknown';

  @override
  String get systemUnknownYet => 'Not known yet';

  @override
  String get tabMenuHint =>
      'You can also drag the tab onto a terminal to split it, or elsewhere in the bar to reorder it.';

  @override
  String get tags => 'Tags';

  @override
  String get telnetUnencrypted => 'Telnet, unencrypted';

  @override
  String get telnetUnencryptedNote =>
      'Telnet encrypts nothing: what you type, passwords included, crosses the network as it is. For devices that do not take SSH.';

  @override
  String get terminalAlwaysDark => 'Always dark';

  @override
  String get terminalAsTheme => 'As the theme';

  @override
  String get terminalColors => 'Terminal colors';

  @override
  String get terminalCursorLine => 'Cursor line';

  @override
  String get terminalFont => 'Terminal font';

  @override
  String get terminalKeysFirst => 'Keys go to the terminal';

  @override
  String get terminalKeysFirstHelp =>
      'In a terminal, Ctrl+Tab, Ctrl+=, Ctrl+−, Ctrl+0, Ctrl+, and Ctrl+Alt+number reach the program. Ctrl+Shift shortcuts stay the window\'s.';

  @override
  String get terminalMenuHint =>
      'Drag a tab or a host here to open it in one half of this pane.';

  @override
  String get terminalPadding => 'Terminal margin';

  @override
  String get terminalPaddingHelp => 'Room around the text, in every pane.';

  @override
  String get terminalScheme => 'Own scheme';

  @override
  String get terminalSchemeApp => 'The app theme\'s';

  @override
  String get terminalSchemeLabel => 'Terminal colors';

  @override
  String get terminalSchemeNote =>
      'Other colors for this host, whatever the theme: to tell at a glance, say, the production ones.';

  @override
  String terminalShortcuts(
    String find,
    String bigger,
    String smaller,
    String reset,
    String link,
  ) {
    return '$find searches the terminal and its history. $bigger and $smaller size the tab\'s text, and $reset resets it. Holding $link, a click opens a link.';
  }

  @override
  String get termType => 'Terminal type (TERM)';

  @override
  String get termiusBrings => 'Comes along';

  @override
  String get termiusBringsHosts =>
      'Hosts, Telnet ones too, and nested groups, with their settings';

  @override
  String get termiusBringsIdentities => 'Identities: user and key';

  @override
  String get termiusBringsSnippets => 'Snippets, tags and known hosts';

  @override
  String get termiusBringsTunnels => 'Tunnels and proxy';

  @override
  String get termiusIntro =>
      'Termius keeps your hosts encrypted on this computer, with the key in the keychain. To read them, the system will ask you first: “Allow” is enough for this time.';

  @override
  String get termiusIntroLinux =>
      'Termius keeps your hosts encrypted on this computer, with the key in the system keyring. If the keyring is locked, it will ask for its password; if it is open, it hands the key over without asking. Vaelik only reads it if you choose “Continue”.';

  @override
  String get termiusIntroWindows =>
      'Termius keeps your hosts encrypted on this computer, with the key in Windows Credential Manager. Windows hands it over without asking: Vaelik only reads it if you choose “Continue”.';

  @override
  String get termiusLeaves => 'Does not come along';

  @override
  String get termiusLeavesChains => 'Host chains: add them by hand';

  @override
  String get termiusLeavesKeys =>
      'Private keys: the same one is looked for in ~/.ssh, or saved there if you ask';

  @override
  String get termiusLeavesPasswords => 'Passwords and passphrases';

  @override
  String get termiusLeavesSerial =>
      'Serial port hosts; Mosh ones come in as SSH';

  @override
  String get termiusReadOnly =>
      'It only reads: Termius is not changed and may stay open.';

  @override
  String get termiusTitle => 'Read Termius’s data';

  @override
  String get termiusUnofficial =>
      'This is not a Termius feature: Vaelik understands its format, and a new version of Termius may change it. If something is not understood, you are told which hosts come in incomplete, and you can complete them by importing again.';

  @override
  String get textSize => 'Text size';

  @override
  String get textSizeHelp =>
      'Of the interface, on top of the system\'s. The terminal has its own.';

  @override
  String get theHost => 'the host';

  @override
  String get theLocalNetwork => 'The whole local network';

  @override
  String get theServerNetwork => 'The server\'s network';

  @override
  String get theme => 'Theme';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeForDark => 'Dark theme';

  @override
  String get themeForLight => 'Light theme';

  @override
  String get themeLight => 'Light';

  @override
  String get themeSlotHiddenDark =>
      'You will see it when the system is in dark mode.';

  @override
  String get themeSlotHiddenLight =>
      'You will see it when the system is in light mode.';

  @override
  String get themeSystem => 'Follow the system';

  @override
  String get themeSystemContrast =>
      'You are seeing Alto contraste because the system asks for it. You can turn that off below, under Accessibility.';

  @override
  String themeVariant(String name, String variant) {
    return '$name ($variant)';
  }

  @override
  String get thisComputer => 'This computer';

  @override
  String timeLeft(String time) {
    return '$time left';
  }

  @override
  String get tmuxMissing => 'no tmux';

  @override
  String get tmuxMissingTip =>
      'tmux is not on this server: the terminal does not survive a cut. Install it to keep the session.';

  @override
  String get tmuxTip =>
      'The terminal runs in tmux on the server: it goes on after a cut. The wheel scrolls its history; Shift and drag selects text. What you type is not kept in the command history, and there are no suggestions or highlighting.';

  @override
  String get tmuxUnknownTip =>
      'Could not tell whether tmux is on this server: the terminal does not survive a cut. It is asked again when you reconnect.';

  @override
  String get toStart => 'To start';

  @override
  String todayAt(String time) {
    return 'today $time';
  }

  @override
  String get toggleSidebar => 'Fold or show the sidebar';

  @override
  String get touchKeyNow => 'Touch the security key…';

  @override
  String get transfers => 'Transfers';

  @override
  String get tookToConnect => 'Took to connect';

  @override
  String get trust => 'Trust';

  @override
  String get trustAndConnect => 'Trust and connect';

  @override
  String trustCertified(String ca) {
    return 'certified by the CA $ca';
  }

  @override
  String get trustKnown => 'known';

  @override
  String get trustNew => 'new, saved now';

  @override
  String get trustNewKey => 'Trust the new key';

  @override
  String get trustNewKeyEllipsis => 'Trust the new key…';

  @override
  String trustedOn(String date) {
    return 'trusted on $date';
  }

  @override
  String get tryAgain => 'Try again';

  @override
  String get tryAnother => 'Try another';

  @override
  String get tunnelBadAddress =>
      'That address does not exist on this computer.';

  @override
  String get tunnelClosed => 'Stopped';

  @override
  String tunnelDeleted(String name) {
    return 'Tunnel “$name” deleted';
  }

  @override
  String tunnelDidNotOpen(String name, String why) {
    return '“$name” did not open on connect: $why';
  }

  @override
  String get tunnelEditorHint =>
      'A port of this computer that leads to a service only the server sees, or the other way round.';

  @override
  String get tunnelFailed => 'Did not open';

  @override
  String tunnelForWhoReaches(String address) {
    return 'For whoever reaches $address';
  }

  @override
  String get tunnelLost => 'Dropped';

  @override
  String tunnelLostBody(String host) {
    return 'The connection to $host was lost. Open it again once it is back.';
  }

  @override
  String get tunnelNeedsDest => 'It needs a destination and its port.';

  @override
  String get tunnelNeedsHost => 'Pick the host it goes through.';

  @override
  String get tunnelNeedsName => 'Give it a name.';

  @override
  String get tunnelOpen => 'Open';

  @override
  String tunnelOpenWith(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Open · $count connections',
      one: 'Open · 1 connection',
    );
    return '$_temp0';
  }

  @override
  String get tunnelOpening => 'Opening…';

  @override
  String get tunnelOutOfFiles =>
      'Vaelik cannot have any more files or connections open: new ones wait or are cut off. Close something you have open.';

  @override
  String tunnelPortBusy(int port) {
    return 'port $port on this computer is taken.';
  }

  @override
  String tunnelPortNeedsAdmin(int port) {
    return 'port $port needs administrator rights; use one above 1023.';
  }

  @override
  String tunnelPortNotAllowed(int port) {
    return 'the system does not allow port $port: it is reserved, or another program has it. Try another one.';
  }

  @override
  String tunnelRefusedHere(String destination) {
    return 'This computer could not connect to $destination.';
  }

  @override
  String tunnelRefusedNotAllowed(String host, String destination) {
    return '$host refused the connection to $destination (it may not allow it).';
  }

  @override
  String tunnelRefusedOther(String host, String destination) {
    return '$host did not open the connection to $destination.';
  }

  @override
  String tunnelRefusedTimes(int count, String when) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count connections failed; the last one, $when.',
      one: '1 connection failed, $when.',
    );
    return '$_temp0';
  }

  @override
  String tunnelRefusedUnreachable(String host, String destination) {
    return '$host could not connect to $destination.';
  }

  @override
  String tunnelRemotePortBusy(int port, String host) {
    return '$host did not open port $port (in use or not allowed).';
  }

  @override
  String get tunnelType => 'Type';

  @override
  String tunnelVia(String host) {
    return 'through $host';
  }

  @override
  String get tunnelWaiting => 'Waiting for the host';

  @override
  String tunnelWaitingBody(String host) {
    return 'It dropped, and logging in to $host asks for something only you can answer. It opens when you connect to the host, or open it now.';
  }

  @override
  String get tunnels => 'Tunnels';

  @override
  String tunnelsCount(int total, int open) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total tunnels',
      one: '1 tunnel',
    );
    return '$_temp0 · $open open';
  }

  @override
  String get tunnelsIntro =>
      'Saved port forwards, each with a host. They open by hand or when connecting to the host, over the same connection as the terminal.';

  @override
  String get tunnelsKeepConnection =>
      'An open tunnel keeps its host\'s connection even if you close the tab. It closes when you close it here or quit Vaelik.';

  @override
  String tunnelsOf(String host) {
    return 'Tunnels of $host';
  }

  @override
  String tunnelsOpenCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tunnels open',
      one: '1 tunnel open',
    );
    return '$_temp0';
  }

  @override
  String get tunnelsStayOpen =>
      'They stay open if you close this tab. All of them in Library › Tunnels.';

  @override
  String twoNames(String a, String b) {
    return '$a and $b';
  }

  @override
  String get typeAndFingerprint => 'Type and fingerprint';

  @override
  String get typeOnly => 'Types only';

  @override
  String get uiColors => 'Interface colors';

  @override
  String get uiFont => 'Interface font';

  @override
  String uncopiedAndMore(int count) {
    return 'And $count more.';
  }

  @override
  String get uncopiedHint =>
      'Everything else was copied. If you fix any of these, copy what is missing again.';

  @override
  String get uncopiedShow => 'See which';

  @override
  String uncopiedTitle(String name) {
    return 'Not copied from “$name”';
  }

  @override
  String get undo => 'Undo';

  @override
  String get unknownKeyType => 'Unknown type';

  @override
  String unreadableItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count items were saved by a newer version of Vaelik: they do not show here, but they stay in your data as they are.',
      one: 'One item was saved by a newer version of Vaelik: it does not show here, but it stays in your data as it is.',
    );
    return '$_temp0';
  }

  @override
  String get unsavedEditsBody =>
      'Closing deletes the copy on this computer, and with it the changes the server does not have.';

  @override
  String get unsavedEditsKeep => 'Keep in another folder…';

  @override
  String unsavedEditsKeepFailed(String reason) {
    return 'Could not keep them: $reason';
  }

  @override
  String unsavedEditsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files have changes not uploaded',
      one: '1 file has changes not uploaded',
    );
    return '$_temp0';
  }

  @override
  String get unsavedEditsUpload => 'Upload now';

  @override
  String get upOneLevel => 'Up one level';

  @override
  String get updateWithOpenTabs => 'Replace with the open tabs';

  @override
  String get upload => 'Upload';

  @override
  String uploadToArrow(String where) {
    return 'Upload to $where →';
  }

  @override
  String uploadToHost(String host) {
    return 'Upload to $host';
  }

  @override
  String get useIdentityHint =>
      'Tick groups or hosts. A group passes it on to all its hosts, also those you add later.';

  @override
  String useIdentityOn(String name) {
    return 'Use “$name” on…';
  }

  @override
  String useIdentitySummary(int changed, int using) {
    String _temp0 = intl.Intl.pluralLogic(
      changed,
      locale: localeName,
      other: '$changed hosts change',
      one: '1 host changes',
      zero: 'No host changes',
    );
    String _temp1 = intl.Intl.pluralLogic(
      using,
      locale: localeName,
      other: '$using will use it',
      one: '1 will use it',
      zero: 'none will use it',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String get useOn => 'Use on…';

  @override
  String usePort(int port) {
    return 'Use $port';
  }

  @override
  String get usedBy => 'Used by';

  @override
  String get usedByNobody => 'Nobody uses it yet';

  @override
  String usedNotSaved(String ago) {
    return 'connected before, not saved · $ago';
  }

  @override
  String get user => 'User';

  @override
  String get usualKeys => 'the usual ones';

  @override
  String get variantDark => 'dark';

  @override
  String get variantLight => 'light';

  @override
  String get verificationTitle => 'Verification';

  @override
  String get verifyRequired => 'Ask for the PIN every time it is used';

  @override
  String get verifyRequiredNote =>
      'The key itself will demand it. The ones you made this way with version 0.4.0-beta.7 or earlier only say so in their file: make them again.';

  @override
  String via(String hops) {
    return 'via $hops';
  }

  @override
  String get waitingAnswer => 'Waiting for an answer…';

  @override
  String get waitingForYou => 'Waiting for you';

  @override
  String warnAgentForward(String host) {
    return '$host forwarded the SSH agent, which lets that server use your keys while you are connected; it did not come along, so as not to do it because another program\'s file says so.';
  }

  @override
  String warnBadValue(String subject, String at, String detail) {
    return 'Invalid value in $subject$at: $detail.';
  }

  @override
  String warnBrokenTunnel(String tunnel) {
    return 'The tunnel $tunnel did not come along: it lacks a destination or a port, or could not be read in full.';
  }

  @override
  String warnDenied(String file) {
    return 'There is no permission to read $file.';
  }

  @override
  String warnFeature(String host, String feature) {
    return '$host: $feature did not come along.';
  }

  @override
  String warnFeatureGeneral(String feature) {
    return '$feature did not come along.';
  }

  @override
  String warnGroupCycle(String group) {
    return 'The group $group was inside itself: it is now at the top level.';
  }

  @override
  String get warnHostChain =>
      'Termius’s host chains did not come along: add the jumps by hand on each host.';

  @override
  String warnIncludeTooDeep(String at) {
    return 'Include nested too deep, in a loop or with too many files$at.';
  }

  @override
  String warnIncomplete(String host) {
    return '$host: part of its data could not be read and it comes in incomplete. Check its port, user and key.';
  }

  @override
  String warnJumpItself(String alias) {
    return '$alias jumps through itself: it is kept without that jump.';
  }

  @override
  String warnJumpLossy(String alias, String jump) {
    return '$alias jumps through $jump, which is not an imported host: it is kept as an address, without its keys or its route.';
  }

  @override
  String warnMatch(String at) {
    return 'Match block$at: Vaelik does not evaluate it, and its lines were skipped.';
  }

  @override
  String warnMosh(String host) {
    return '$host used Mosh: it will connect over SSH.';
  }

  @override
  String warnOpenTunnel(String tunnel, String address) {
    return 'The tunnel $tunnel listened on $address, open to other computers; it comes closed to the network, so as not to open it because another program\'s file says so. If you trust it, open it in “Who can use it”.';
  }

  @override
  String warnPartlyUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items of the data could not be read.',
      one: 'One item of the data could not be read.',
    );
    return '$_temp0';
  }

  @override
  String warnProxyCommand(String host, String command) {
    return '$host used a ProxyCommand, which runs a program on this computer; it was not imported so as not to run what another program\'s file says. If you trust it, set it on the host by hand: $command';
  }

  @override
  String warnShared(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items shared from a team cannot be read on this computer.',
      one: '1 item shared from a team cannot be read on this computer.',
    );
    return '$_temp0';
  }

  @override
  String warnStartupCommand(String host) {
    return '$host ran a command on connect; Vaelik does not do that on its own yet.';
  }

  @override
  String warnStricter(String at) {
    return 'StrictHostKeyChecking no$at: imported as “accept new”; a changed key is never accepted without asking.';
  }

  @override
  String warnTunnelAutostart(String tunnel) {
    return 'The tunnel $tunnel used to start automatically. It will stay stopped until you start it. Review its direction and destination before enabling automatic startup.';
  }

  @override
  String warnUnreadable(String file) {
    return '$file could not be read.';
  }

  @override
  String warnUnsupported(String subject, String at) {
    return '$subject: not imported$at.';
  }

  @override
  String warnValue(String host, String field, String value) {
    return '$host: $field did not come along, because “$value” is not a valid value.';
  }

  @override
  String warnFolderLeftOut(String folder) {
    return 'The folder “$folder” was left out: its name is too long, or it is inside too many others. What it had is in the one above.';
  }

  @override
  String get valueAddress => 'the address';

  @override
  String get valueDataBits => 'the number of data bits';

  @override
  String get valueFlowControl => 'the flow control';

  @override
  String get valueForwarding => 'a port forwarding';

  @override
  String get valueParity => 'the parity';

  @override
  String get valuePort => 'the port';

  @override
  String get valueSpeed => 'the speed';

  @override
  String get valueStopBits => 'the number of stop bits';

  @override
  String get welcomeNoConfig =>
      'We found no hosts in ~/.ssh/config. You can add them by hand in a moment.';

  @override
  String get welcomeTitle => 'Welcome to Vaelik';

  @override
  String get whatsNew => 'What\'s new';

  @override
  String get whatsNewAll => 'Show earlier news too';

  @override
  String get whatsNewIntro =>
      'What is new in Vaelik. It is also in Settings › General.';

  @override
  String get whatsNewReport =>
      'Something wrong? Settings › General › Report a problem copies what it takes to tell.';

  @override
  String get whereItIs => 'Where it is';

  @override
  String get whoCanUse => 'Who can use it';

  @override
  String get withCertificate => 'with certificate';

  @override
  String get withEnter => 'Enter at the end';

  @override
  String get withPassphrase => 'Passphrase';

  @override
  String get withoutPassphrase => 'No passphrase';

  @override
  String get workspaceNameTaken =>
      'There is already a workspace with that name.';

  @override
  String workspaceNumbered(int number) {
    return 'Workspace $number';
  }

  @override
  String workspaceSaved(String name) {
    return '“$name” saved.';
  }

  @override
  String workspaceSessions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count sessions',
      one: '1 session',
    );
    return '$_temp0';
  }

  @override
  String workspaceTabs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tabs',
      one: '1 tab',
    );
    return '$_temp0';
  }

  @override
  String workspaceUpdated(String name) {
    return '“$name” now has the open tabs.';
  }

  @override
  String get workspaces => 'Workspaces';

  @override
  String get workspacesIntro =>
      'Tabs and panes saved by name, to open again together. What each pane connects to is kept, never what it showed.';

  @override
  String get wrongAnswer => 'Wrong answer.';

  @override
  String get wrongPassphrase => 'Wrong passphrase.';

  @override
  String get wrongPassword => 'Wrong password.';

  @override
  String get wrongPin => 'That is not the key\'s PIN.';

  @override
  String get yes => 'Yes';

  @override
  String yesterdayAt(String time) {
    return 'yesterday $time';
  }

  @override
  String get historyReviewTitle => 'Review history command';

  @override
  String historyReviewFrom(String place) {
    return 'History from $place';
  }

  @override
  String get historyReviewTo => 'Send to:';

  @override
  String get historyOriginOwn => 'Written on this device.';

  @override
  String get historyOriginScreen =>
      'Reconstructed from terminal output; it may contain text supplied by the server.';

  @override
  String get historyOriginUnknown =>
      'The origin of this older history entry is unknown.';

  @override
  String get vaultSecurity => 'Security';

  @override
  String get vaultLocked => 'Vault locked';

  @override
  String get vaultPassword => 'Master password';

  @override
  String get vaultUnlock => 'Unlock';

  @override
  String get vaultLock => 'Lock now';

  @override
  String get vaultBusy => 'Authenticating…';

  @override
  String get vaultPasswordHint =>
      'Use at least 12 characters and a unique password.';

  @override
  String get vaultEnable => 'Encrypt this vault';

  @override
  String get vaultLegacy =>
      'This vault is unencrypted. You can protect it with a master password and recovery kit.';

  @override
  String get vaultRecovery => 'Use recovery kit';

  @override
  String get vaultKit => 'Recovery kit';

  @override
  String get vaultKitWarning =>
      'Save this kit outside Vaelik. Anyone holding it can open this vault copy. If you lose your password, kit and all devices, we cannot recover your data.';

  @override
  String get vaultSaved => 'I saved the kit in a safe place';

  @override
  String get vaultGroup3 => 'Kit group 3';

  @override
  String get vaultGroup12 => 'Kit group 12';

  @override
  String get vaultConfirmKit => 'Confirm kit and encrypt';

  @override
  String get vaultConfirmPassword => 'Repeat password';

  @override
  String get vaultMismatch => 'Passwords do not match.';

  @override
  String get vaultNativeError =>
      'System protection is unavailable or was cancelled. You can keep using your password.';

  @override
  String get vaultTouchId => 'Touch ID';

  @override
  String get vaultHello => 'Windows Hello';

  @override
  String get vaultKeyring => 'Session keyring';

  @override
  String get vaultNativeExplain =>
      'Optional and off by default. The system protects a local key for this vault; your password is not stored. Changing enrolled biometrics may require setting this up again.';

  @override
  String get vaultLinuxWarning =>
      'On Linux, the keyring may release the key while your session is open without another authentication. Enable only if you accept this protection.';

  @override
  String get vaultLinuxAccept => 'I accept using my session protection';

  @override
  String get vaultNativeEnable => 'Enable system unlock';

  @override
  String get vaultAutoLock => 'Auto-lock after inactivity';

  @override
  String get vaultNever => 'Never';

  @override
  String get vaultSessions =>
      'Sessions stay connected. Their content and input remain locked until you unlock.';

  @override
  String get vaultPaused =>
      'Setup was interrupted. The previous vault remains unencrypted.';

  @override
  String get vaultResume => 'Return to setup';

  @override
  String get vaultStrength => 'Password strength';

  @override
  String get vaultCancel => 'Cancel';

  @override
  String get vaultKitContinue => 'I have saved it';

  @override
  String get vaultScope =>
      'An encrypted vault protects its items, saved secrets and Vaelik history, recents and logs. External SSH files are copied into the vault only on request.';

  @override
  String get vaultCloseSessions =>
      'Close open sessions before activating encryption.';

  @override
  String get vaultCompatibility =>
      'After encryption, older versions cannot open this vault. Keep the kit; no new plaintext copy is created.';

  @override
  String get vaultChangePassword => 'Change password';

  @override
  String get vaultRegenerateKit => 'Regenerate recovery kit';

  @override
  String get vaultCurrentPassword => 'Current password';

  @override
  String get vaultNewPassword => 'New password';

  @override
  String get vaultChangeExplain =>
      'Authorize with the current password or recovery kit. Your data and kit are preserved; native unlock must be enabled again.';

  @override
  String get vaultPasswordChanged =>
      'Password changed. Your recovery kit still works.';

  @override
  String get vaultRotateWarning =>
      'The current password is required. The old kit works until you confirm the new one. Save the new sheet before confirming.';

  @override
  String get vaultKitCopies =>
      'This kit does not contain your data. Keep an encrypted vault backup too. Regeneration does not revoke kits in older copies.';

  @override
  String get vaultSavePdf => 'Save printable PDF…';

  @override
  String get vaultPdfError =>
      'PDF not saved. Choose a new .pdf file and a writable folder.';

  @override
  String get vaultQrLabel =>
      'Recovery kit QR. Contains the same secret as the text.';

  @override
  String get vaultUseKit => 'Use recovery kit';

  @override
  String get vaultConfirmReplacement => 'Activate new kit';

  @override
  String get vaultStoreKey => 'Store in vault';

  @override
  String get vaultStoredKey => 'Private key in vault';

  @override
  String storedKeyAdded(String name) {
    return '“$name” saved.';
  }

  @override
  String storedKeyDamagedWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The $count hosts that use it cannot log in until you remove it or choose a different one.',
      one: 'The host that uses it cannot log in until you remove it or choose a different one.',
      zero: 'Remove it or choose a different one before using it.',
    );
    return 'A key of this identity is damaged in the vault. $_temp0';
  }

  @override
  String get storedKeyMissing => 'No longer in the vault';

  @override
  String storedKeyMissingWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'The $count hosts that use it cannot log in with it: make another or choose a different one.',
      one: 'The host that uses it cannot log in with it: make another or choose a different one.',
      zero: 'Make another or choose a different one before using it.',
    );
    return 'A key of this identity is no longer in the vault. $_temp0';
  }

  @override
  String get storedKeyNameInvalid =>
      'That name will not do: it cannot be empty or that long.';

  @override
  String storedKeyNameTaken(String name) {
    return 'There is a stored key named $name already. Choose another name.';
  }

  @override
  String get vaultRememberCredential => 'Save in vault after verification';

  @override
  String get vaultImportPassphrase => 'File passphrase, if needed for import';

  @override
  String get vaultMoveKeyExplain =>
      'An encrypted copy will be stored and direct host, group and identity references updated. The original file stays unless you choose to remove it.';

  @override
  String get vaultRemoveSource =>
      'Remove the original private file after verifying the copy';

  @override
  String get vaultExportKeyWarning =>
      'A private key file will be created outside the vault. Protect it; Vaelik locking will no longer protect that copy.';

  @override
  String get vaultSavedCredentials => 'Saved credentials';

  @override
  String get vaultCredentialExplain =>
      'Stored only on request after successful verification. Passwords are bound to server, port, user and host key. PIN, 2FA and proxy passwords are never saved.';

  @override
  String get vaultCredentialPassword => 'SSH password';

  @override
  String get vaultCredentialPassphrase => 'Key passphrase';

  @override
  String get vaultCredentialsEmpty => 'No saved credentials yet.';

  @override
  String get vaultShowPassword => 'Show password';

  @override
  String get vaultHidePassword => 'Hide password';

  @override
  String get logsEncrypted =>
      'Metadata and recordings are encrypted. Each session has its own key so recording can continue while the vault is locked. Explicit exports saved outside remain plaintext.';

  @override
  String get vaultLocalDataError =>
      'Local data protection could not finish. The vault remains locked and has not been erased. Check free space and permissions; restore damaged files from a backup and retry.';

  @override
  String get backupTitle => 'Vault backups';

  @override
  String get backupScope =>
      'Includes vault items, saved private keys and credentials. Files referenced by path, settings, history, recent connections and recordings stay local and are not included.';

  @override
  String get backupUnlockFirst =>
      'First enable encryption and unlock the vault.';

  @override
  String get backupExportEncrypted => 'Export .vaelik';

  @override
  String get backupExportJson => 'Export plaintext JSON';

  @override
  String get backupRestore => 'Restore backup';

  @override
  String get backupPlaintextWarning =>
      'JSON is not encrypted. Anyone who can read it can obtain private keys, passwords and other vault data. Store it securely and delete it when no longer needed.';

  @override
  String get backupAcknowledge =>
      'I understand that this file exposes the vault data.';

  @override
  String get backupRestoreExplain =>
      'The vault keeps its own password and recovery kit.';

  @override
  String get backupUseKit => 'Open it with its recovery kit';

  @override
  String get backupCredentialExplain =>
      'Enter the password the vault had when you made the backup, or use its kit.';

  @override
  String get backupPreview => 'Check backup';

  @override
  String get backupNeedsEmpty =>
      'This vault is not empty. Start with a new vault to restore the backup into it: this one is set aside whole, and nothing is deleted.';

  @override
  String get backupConfirmRestore =>
      'Restore the checked data into this empty vault.';

  @override
  String backupFailed(String why) {
    return 'Could not finish: $why. What you already had is unchanged.';
  }

  @override
  String get backupExported =>
      'Backup saved. Keep its password or recovery kit separately.';

  @override
  String get backupRestored =>
      'Vault restored. Verify the hosts and keys before connecting.';

  @override
  String get backupSave => 'Save backup';

  @override
  String backupSummary(int items, int secrets, int unreadable) {
    return '$items items, $secrets saved secrets, $unreadable items preserved for a newer version.';
  }

  @override
  String get backupStrength =>
      'This backup carries what it takes to try passwords offline: it is only as strong as your master password. If you will upload or send it, make it open with the kit alone.';

  @override
  String get backupKitOnly => 'Open with the recovery kit alone';

  @override
  String get backupKitOnlyExplain =>
      'No one can try passwords on it. Without the kit it does not open.';

  @override
  String get backupExportedKitOnly =>
      'Backup saved. Only the recovery kit opens it: keep the kit somewhere else.';

  @override
  String get backupOnlyKitOpens =>
      'Only the recovery kit its vault had opens this backup.';

  @override
  String get backupJsonOpens =>
      'This backup is not encrypted: it needs no password or kit.';

  @override
  String get backupExists =>
      'There is already a file with that name, and it was not replaced. Choose another name.';

  @override
  String get restoreCopy => 'Restore a Vaelik backup…';

  @override
  String get restoreCopySetup =>
      'First you will set a password for this vault and save its kit. Then you will choose the backup.';

  @override
  String get vaultKeysStay =>
      'This does not change the vault’s keys: an old copy still opens with the password or kit it had. If you think someone knows them, start with a new vault in Settings → Security.';

  @override
  String get startOver => 'Start with a new vault…';

  @override
  String get startOverTitle => 'Start with a new vault';

  @override
  String get startOverWhy =>
      'A backup is only restored into an empty vault, and this one has data. A new vault also has new keys, which is what you need if you think someone may have read this one.';

  @override
  String get startOverBody =>
      'When you open Vaelik again, this vault will be set aside whole in a folder, with its history, recent connections and logs. Nothing is deleted. Then you will create an empty one, with its own password and kit, and can restore a backup into it.';

  @override
  String get startOverExposed =>
      'Old backups still open with the password and kit they had. If someone may have read the vault, also change the SSH keys and passwords it held.';

  @override
  String get startOverSaveCopy => 'Save a backup…';

  @override
  String get startOverReady => 'I have a recent backup and know what opens it.';

  @override
  String get startOverGo => 'Prepare the new vault';

  @override
  String get startOverPending =>
      'The next time you open Vaelik you will start with a new vault. Quit the app and open it again.';

  @override
  String get startOverQuit => 'Quit Vaelik';

  @override
  String get startOverCancel => 'Keep this vault';

  @override
  String startOverFailed(String why) {
    return 'Could not finish: $why.';
  }

  @override
  String previousVault(String date) {
    return 'Previous vault, set aside on $date';
  }

  @override
  String get previousVaultBody =>
      'It is still whole in its folder. Once you have checked that this one has everything, you can delete it.';

  @override
  String get previousVaultDelete => 'Delete…';

  @override
  String previousVaultDeleteTitle(String date) {
    return 'Delete the vault set aside on $date?';
  }

  @override
  String get previousVaultDeleteBody =>
      'It is deleted from the disk with its history, recent connections and logs. You can only recover what you have in a backup.';

  @override
  String get errExists => 'there is already a file with that name';

  @override
  String get backupNotKept => 'The backup was not saved.';

  @override
  String get vaultPdfNotKept => 'The PDF was not saved.';

  @override
  String get vaultOnboardingTitle => 'Protect your vault';

  @override
  String get vaultOnboardingBody =>
      'Choose how your hosts, keys and credentials are kept here.';

  @override
  String get vaultContinuePlaintext => 'Continue without encryption';

  @override
  String get vaultLater => 'Encrypt with this device’s account';

  @override
  String get vaultDeviceWarning =>
      'Temporary protection: encrypted with a key in this OS account’s keyring. Anyone with access to that account may unlock it. Moving or losing the keyring can make the vault unrecoverable. Set a password and save a kit for portable recovery and backups.';

  @override
  String get vaultDeviceReminder =>
      'Password and recovery kit pending · protected only by this OS account';

  @override
  String get vaultFinishSetup => 'Set password and recovery kit';

  @override
  String get vaultDeviceUnlock => 'Unlock with this OS account';

  @override
  String get vaultDeviceError =>
      'Device key unavailable. Unlock the original OS keyring and try again. Setup has not completed; your data is not shown.';

  @override
  String get vaultProtectedStatus =>
      'Encrypted · password and recovery kit configured';

  @override
  String get newsNameTitle => 'OpenWard is now called Vaelik';

  @override
  String get newsNameBody =>
      'It is the same app under another name. To your computer it is a new one: it may ask for permissions again, and if you unlocked with Touch ID, Windows Hello or the keychain, you have to turn that on again in Settings › Security. OpenWard stays installed, with its data, until you remove it.';

  @override
  String get newsKnownTitle => 'A changed key no longer looks new';

  @override
  String get newsKnownBody =>
      'A known_hosts with an accent from an old editor was read as empty, and a server\'s changed key was asked about as that of a new one. No longer. If the file cannot be read, other than for lack of permission, the connection fails and says so.';

  @override
  String get newsTunnelRoomTitle => 'Tunnels that wait for room';

  @override
  String get newsTunnelRoomBody =>
      'With hundreds of connections at once, a tunnel that cannot open more says so and waits, instead of closing with those it already had.';

  @override
  String get newsTunnelRoomMac =>
      'On macOS many more fit: the app can have 10,240 files and connections open, and not 256.';

  @override
  String get newsDialogTitle => 'An open dialog keeps the keyboard';

  @override
  String get newsDialogBody =>
      'If the terminal reconnects underneath, what you type still goes to the dialog, and not to the server.';

  @override
  String get newsAgentTitle => 'The Windows SSH agent, always at hand';

  @override
  String get newsAgentBody =>
      'If it is busy for a moment, it is waited for. Forwarded to a server, it no longer stops answering after many uses in the same connection.';

  @override
  String get newsNoWaitTitle => 'The window no longer waits';

  @override
  String get newsNoWaitBody =>
      'It shows before your data opens, and with a program that writes nonstop your keys go first. At rest, logs, tunnels and SFTP no longer keep waking the device to check whether there is anything to do.';

  @override
  String get newsHugeLogsTitle => 'Huge logs, without loading them whole';

  @override
  String get newsHugeLogsBody =>
      'They open, play and export without filling the memory, and the list of commands follows what is playing. Copying 8 MB or more offers to export it to a file.';

  @override
  String get newsRulesTitle => 'Highlighting rules with a limit';

  @override
  String get newsRulesBody =>
      'A rule of yours that takes too long is turned off until you quit the app, and Settings says so. A few uncommon ones may color differently.';

  @override
  String get newsRoomTitle => 'More room in the sidebar';

  @override
  String get newsRoomBody =>
      'The Library folds from its title and leaves its room to what is open and to your favorites.';

  @override
  String newsRoomLocal(String keys) {
    return '“+” opens Hosts, with a button there for a local terminal, which also opens with $keys.';
  }

  @override
  String get newsReturnTitle =>
      'After a cut everything comes back, tunnels too';

  @override
  String get newsReturnBody =>
      'Vaelik keeps trying for hours while there is no network, and at once when it returns. A host that asks something to log in asks once for all its panes; if you only had a tunnel, it waits until you connect to it.';

  @override
  String get newsRsaTitle => 'RSA keys, without SHA-1';

  @override
  String newsRsaBody(String setting) {
    return 'If an old server no longer takes your RSA key, turn on “$setting” in that host.';
  }

  @override
  String get newsScrollTitle => 'What went by, from the keyboard';

  @override
  String newsScrollBody(String keys) {
    return '$keys goes up a page in the terminal\'s history. On Mac and Linux it works in persistent local terminals too, and there with the wheel as well. In tmux and over Mosh the key goes to the program.';
  }

  @override
  String get newsLogGapsTitle => 'Logs that say what they lack';

  @override
  String get newsLogGapsBody =>
      'If a log stops or loses a part, it says why. Deleting one that is running really deletes it, and pausing it no longer garbles what is played after.';

  @override
  String get newsTransfersTitle => 'Copies go on by themselves after a cut';

  @override
  String get newsTransfersBody =>
      'When the connection is back, what was cut goes on from where it was. Opening a folder while something big is copied no longer gets stuck, and a slow server does not hold up the others.';

  @override
  String get newsBigFoldersTitle => 'Huge folders, as they arrive';

  @override
  String get newsBigFoldersBody =>
      'A folder on the server with thousands of files can be used while the rest arrives, or stopped. There, deleting and changing permissions say how far they are, and can be cancelled.';

  @override
  String get newsSftpKeysTitle => 'SFTP without the mouse';

  @override
  String newsSftpKeysBody(String path) {
    return 'Copy, rename, delete and change folder, all from the keyboard. $path types a path, and F6 goes to the header, the footer and the queue.';
  }

  @override
  String get newsReimportTitle => 'Importing again brings what is missing';

  @override
  String get newsReimportBody =>
      'New tunnels of hosts you already had, the keys you tick and whatever comes in incomplete from this version on, leaving your changes alone. And before importing you see what will not arrive the same.';

  @override
  String get newsImportedTitle => 'What an imported host brings, in sight';

  @override
  String get newsImportedBody =>
      'Agent forwarding, certificates, variables and the terminal type can be seen and changed in the editor. If the agent is forwarded, the connection details say so too.';

  @override
  String get newsLockTitle => 'Locking no longer closes what you were editing';

  @override
  String get newsLockBody =>
      'A half-done editor comes back with what you typed when you unlock. Only what shows or asks for a secret is closed. Automatic lock also counts the time the computer sleeps.';

  @override
  String get newsPasswordTitle => 'Your password, from any keyboard';

  @override
  String get newsPasswordBody =>
      'A password with accented letters opens the vault even if another system types them differently.';

  @override
  String get newsKitCopyTitle => 'Backups only the kit opens';

  @override
  String get newsKitCopyBody =>
      'For a backup you upload or send: only the kit opens it, and it carries nothing to try passwords on. And if your vault with a password and kit already has data, Settings › Security takes you to a new one to restore a backup in, without deleting the current one.';

  @override
  String get newsKitTitle => 'Know which kit sheet is the good one';

  @override
  String get newsKitBody =>
      'New sheets have their date and a short fingerprint, and Settings › Security says which one is in use. If you get it wrong when confirming, you can correct it with the same sheet.';

  @override
  String get newsStoredKeysTitle => 'SSH keys stored in the vault';

  @override
  String get newsStoredKeysBody =>
      'Identities recognizes them, and deleting one removes it from the hosts, groups and identities that used it. Putting one on a server leaves the rest of authorized_keys as it was.';

  @override
  String get newsTunnelScopeTitle =>
      'Check which network your tunnels listen on';

  @override
  String get newsTunnelScopeBody =>
      'Editing a tunnel no longer changes the address it listens on. Before, one imported for this computer only could end up open to the network when edited. If one says “The whole local network” in Tunnels and you did not want that, edit it and choose “Only this computer”.';

  @override
  String get newsDamagedTitle => 'A damaged record no longer closes the vault';

  @override
  String get newsDamagedBody =>
      'Vaelik sets aside what is damaged, says what it is and opens the rest. You will find it in Settings › Security.';

  @override
  String get newsCopiesTitle => 'Copies and edits over SFTP';

  @override
  String get newsCopiesBody =>
      'A folder with a broken link is copied, and says what was left out. If you close with changes to a remote file not uploaded yet, Vaelik asks before discarding them.';

  @override
  String get newsAwaitTitle => 'Reconnecting and the local terminal';

  @override
  String get newsAwaitBody =>
      'A connection that drops while the vault is locked waits for you to open it and carries on by itself. Pasting a long text into a local terminal no longer freezes the window.';

  @override
  String get newsScreenTitle => 'Reconnecting to GNU Screen';

  @override
  String get newsScreenBody =>
      'When you reopen a persistent local terminal, your first keystroke goes to the same running process.';

  @override
  String get newsDesktopTitle => 'Desktop tabs and menus';

  @override
  String get newsDesktopBody =>
      'The active tab is easier to spot. On macOS, open a tab from File and show or hide the sidebar from View.';

  @override
  String get newsVaultTitle => 'Choose how to store your vault';

  @override
  String get newsVaultBody =>
      'When you open an unencrypted profile, you can keep it unencrypted, set a master password, or use the device keyring. You can turn encryption on later in Settings › Security.';

  @override
  String get newsRecoveryTitle => 'Recovery and portable backups';

  @override
  String get newsRecoveryBody =>
      'Save your recovery kit offline, change your password, and export or restore .vaelik backups. JSON export is cleartext and asks for your password and confirmation.';

  @override
  String get vaultMissingKitStatus => 'Encrypted · recovery kit pending';

  @override
  String get enclaveCreate => 'Create in Secure Enclave (Touch ID)';

  @override
  String get enclaveNote =>
      'A non-exportable ECDSA P-256 key protected by Touch ID. It only works on this Mac. Vault backups keep its reference but cannot recover the private key. Keep another way to access your servers.';

  @override
  String get enclaveStored => 'Secure Enclave · bound to the Mac';

  @override
  String get enclaveName => 'Key name';

  @override
  String get enclaveDelete =>
      'The private key will be deleted from this Mac and cannot be recovered from a vault backup. Also revoke its public key on the servers where you installed it.';

  @override
  String get enclaveBusy => 'Authorize the signature with Touch ID…';

  @override
  String stageTouchId(Object key) {
    return 'Authorize the SSH signature for $key with Touch ID…';
  }

  @override
  String get chooseSshKey => 'Choose SSH key';

  @override
  String get chooseSshKeyFile => 'Choose key file…';

  @override
  String get keyBarCtrl => 'Control (held for the next key)';

  @override
  String get keyBarAlt => 'Alt (held for the next key)';

  @override
  String get keyBarLeft => 'Left arrow';

  @override
  String get keyBarUp => 'Up arrow';

  @override
  String get keyBarDown => 'Down arrow';

  @override
  String get keyBarRight => 'Right arrow';

  @override
  String get keyBarHome => 'Home';

  @override
  String get keyBarEnd => 'End';

  @override
  String get keyBarPageUp => 'PgUp';

  @override
  String get keyBarPageDown => 'PgDn';

  @override
  String get keyBarHideKeyboard => 'Hide the keyboard';

  @override
  String get keyBarShowKeyboard => 'Show the keyboard';

  @override
  String get mobileHostsMenu => 'Hosts and library';

  @override
  String mobileTabs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count open tabs',
      one: '1 open tab',
    );
    return '$_temp0';
  }

  @override
  String get mobileSftpHere => 'Open SFTP for this host';

  @override
  String get mobileBiggerText => 'Bigger text';

  @override
  String get mobileSmallerText => 'Smaller text';

  @override
  String get vaultFaceId => 'Face ID or Touch ID';

  @override
  String get vaultBiometricAndroid => 'Fingerprint or face';

  @override
  String mobileSaveFailed(String name) {
    return '$name could not be saved there.';
  }

  @override
  String mobileSavedTo(String name) {
    return 'Saved: $name.';
  }

  @override
  String get mobileSaveTo => 'Save to…';

  @override
  String get mobileImportFiles => 'Import files from the phone…';

  @override
  String get vaultDeviceWarningMobile =>
      'Temporary protection: encrypted with a key kept in this phone’s keychain (Keychain on iOS, Keystore on Android). Anyone who can unlock the phone may open it. Deleting the app or changing phones without a password or kit makes the vault unrecoverable. Set a password and save a kit for portable recovery and backups.';

  @override
  String get vaultDeviceReminderMobile =>
      'Password and recovery kit pending · protected only by this phone';

  @override
  String get welcomeNoConfigMobile =>
      'Add your hosts by hand in a moment, or import them from a file another program exported.';

  @override
  String get vaultDeviceUnlockMobile => 'Unlock with this phone';

  @override
  String get importFromFile =>
      'Import from an exported file (PuTTY, MobaXterm, SecureCRT, CSV…)';

  @override
  String get errDamaged => 'it is damaged and Vaelik has set it aside';

  @override
  String get errCredential => 'the password or the kit is not right';

  @override
  String get vaultWrongPassword => 'That is not the right password.';

  @override
  String get vaultWrongPasswordTryKit =>
      'If you do not remember it, use the recovery kit.';

  @override
  String get vaultWrongKit =>
      'That is not the right recovery kit: check that you typed all of it and that it is this vault’s.';

  @override
  String quarantineNotice(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          '$n items are damaged and have been set aside. Everything else works.',
      one: 'One item is damaged and has been set aside. Everything else works.',
    );
    return '$_temp0';
  }

  @override
  String quarantineTitle(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n damaged items',
      one: '1 damaged item',
    );
    return '$_temp0';
  }

  @override
  String get quarantineBody =>
      'Vaelik cannot open them with this vault’s keys. They stay on disk just as they were: they are not used, deleted or changed. If you have a sound copy of the files, put it in place and try again.';

  @override
  String get quarantineHostKeys =>
      'A damaged record could be the key of a host, or its revocation. While there is any, Vaelik asks before trusting a key you have not accepted here.';

  @override
  String get quarantineRecord => 'Vault record';

  @override
  String get quarantineHistory => 'Command history';

  @override
  String get quarantineRecent => 'Recent connections';

  @override
  String get quarantineTabs => 'Sessions to restore';

  @override
  String get quarantineRecording => 'Session log';

  @override
  String get quarantineRecordings => 'Logs folder';

  @override
  String get damageUnauthenticated => 'Its content is not what was saved';

  @override
  String get damageMissingKey => 'Its key is missing';

  @override
  String get damageMalformed => 'It is not in the format it should be';

  @override
  String get damageRefused => 'It is not a regular file, or it is too large';

  @override
  String get damageUnsealed => 'It is not encrypted and could not be encrypted';

  @override
  String get damageUnreadable => 'It cannot be read';

  @override
  String get quarantineRetry => 'Try again';

  @override
  String get quarantineStill => 'They still do not open.';

  @override
  String quarantineFailed(String why) {
    return 'Could not finish: $why.';
  }

  @override
  String get quarantineDiscard => 'Discard';

  @override
  String get quarantineDiscardEllipsis => 'Discard…';

  @override
  String get quarantineDiscardAll => 'Discard all…';

  @override
  String quarantineDiscardTitle(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Discard $n items?',
      one: 'Discard this item?',
    );
    return '$_temp0';
  }

  @override
  String get quarantineDiscardBody =>
      'It is deleted from the disk and cannot be recovered.';

  @override
  String get quarantineDiscardRecords =>
      'There is no telling what a damaged record held. If it was the known or revoked key of a host, Vaelik will treat that host as new: check its fingerprint the next time you connect.';

  @override
  String get quarantineNone => 'No damaged items';

  @override
  String get quarantineNoneBody => 'Everything in this vault opens.';

  @override
  String backupWithoutDamaged(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n records are damaged: they will not be in the backup.',
      one: 'One record is damaged: it will not be in the backup.',
    );
    return '$_temp0';
  }

  @override
  String backupExportedPartial(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other:
          'Backup saved without $n damaged records, which are still in this vault.',
      one: 'Backup saved without one damaged record, which is still in this vault.',
    );
    return '$_temp0 Keep its password or recovery kit separately.';
  }

  @override
  String get awaitingUnlock =>
      'Waiting for the vault to be unlocked. It reconnects by itself.';

  @override
  String announceAwaitingUnlock(String name) {
    return '$name: dropped, waiting for the vault to be unlocked';
  }

  @override
  String failureHostDeleted(String label) {
    return '“$label” is no longer among your hosts: there is nowhere to reconnect to.';
  }

  @override
  String failureDamaged(String label) {
    return '“$label” uses a damaged record of the vault. See which they are in Settings → Security.';
  }

  @override
  String hostKeyInDoubtTitle(String label) {
    return 'Trust the key of $label?';
  }

  @override
  String hostKeyInDoubtBody(String where) {
    return 'The vault has damaged records, and one of them could be the key of $where or its revocation. Vaelik cannot tell whether this key is the usual one: compare the fingerprint with the one the server’s administrator gives you.';
  }

  @override
  String get editDamaged =>
      'It cannot be edited: it depends on a damaged record of the vault. See which they are in Settings → Security.';

  @override
  String get errWeakPassword =>
      'the password is easier to guess than the vault allows';

  @override
  String get errKitGroups => 'those are not this kit’s groups';

  @override
  String get errSetupExpired =>
      'the kit that had been prepared is no longer good';

  @override
  String get errKitMissing =>
      'this vault is from a version that did not keep its kit; regenerate it first with the current password, or authorize the change with the one you have';

  @override
  String get errSessionsOpen =>
      'open sessions are being recorded; close them first';

  @override
  String get errBusy => 'another change to the vault is in progress';

  @override
  String get errSystemKey => 'the system did not hand over the key it keeps';

  @override
  String get errBeforeRename =>
      'it was encrypted by OpenWard, Vaelik\'s name until 0.4: restore the copy with OpenWard, export that vault as JSON and restore the JSON here';

  @override
  String get errNotABackup =>
      'the file is not a Vaelik backup, or it is damaged';

  @override
  String get errBackupChanged => 'the backup is no longer the one you checked';

  @override
  String get errNotEmpty => 'this vault already has data';

  @override
  String vaultFailed(String why) {
    return 'Could not finish: $why.';
  }

  @override
  String get vaultStrengthLeast => 'minimum';

  @override
  String vaultStrengthShort(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n characters short of the minimum.',
      one: '1 character short of the minimum.',
    );
    return '$_temp0';
  }

  @override
  String get vaultStrengthWeak =>
      'Easy to guess: not enough yet. Make it longer or less predictable.';

  @override
  String get vaultStrengthGood => 'Good: this is enough.';

  @override
  String get vaultStrengthStrong => 'Very strong.';

  @override
  String get vaultKitGroupsWrong =>
      'Those are not groups 3 and 12 of this kit. Compare them with the sheet and try again.';

  @override
  String get vaultSetupExpired =>
      'That kit is no longer good. Throw away the sheet you have just saved and start again: the next one will be different.';

  @override
  String get vaultOldKitWorks => 'Your previous kit still works.';

  @override
  String get vaultPreparingKit => 'Preparing the kit…';

  @override
  String get vaultEncrypting => 'Encrypting the vault…';

  @override
  String get vaultActivatingKit => 'Activating the kit…';

  @override
  String get vaultChangingPassword => 'Changing the password…';

  @override
  String get vaultWorking => 'One moment…';

  @override
  String get vaultLockSection => 'Locking';

  @override
  String get vaultNativeSection => 'System unlock';

  @override
  String get vaultLockAction => 'Lock';

  @override
  String get vaultChangeAction => 'Change…';

  @override
  String get vaultRegenerateAction => 'Regenerate…';

  @override
  String get vaultPasswordHelp => 'Your kit still works after you change it.';

  @override
  String vaultKitHelp(String fingerprint) {
    return 'It opens the vault if you forget the password. Fingerprint of the current kit: $fingerprint; compare it with the one on your sheet.';
  }

  @override
  String get vaultKitPurpose =>
      'It opens the vault if you forget the password.';

  @override
  String get vaultPlainStatus => 'Not encrypted';

  @override
  String get backupEncryptedHelp =>
      'Encrypted: the vault’s password or its kit opens it.';

  @override
  String get backupJsonHelp =>
      'Not encrypted: whoever reads the file reads the keys and passwords too.';

  @override
  String get backupRestoreHelp =>
      'Only into an empty vault, which keeps its own password and kit.';

  @override
  String get backupRestoreAction => 'Restore…';

  @override
  String get vaultRecommended => 'Recommended';

  @override
  String get vaultOptionPassword => 'With a password and a recovery kit';

  @override
  String get vaultOptionPasswordBody =>
      'Only your password opens it. The kit gives it back to you if you forget it or change computers.';

  @override
  String get vaultOptionDevice => 'With this computer’s account';

  @override
  String get vaultOptionDeviceMobile => 'With this phone’s protection';

  @override
  String get vaultOptionDeviceBody =>
      'Your system session opens it, with no password. If you lose its keyring, you lose the vault. You can set the password and the kit later.';

  @override
  String get vaultOptionDeviceBodyMobile =>
      'Unlocking the phone opens it. If you delete the app or change phones, you lose the vault. You can set the password and the kit later.';

  @override
  String get vaultOptionPlainBody =>
      'Whoever can read your user’s files can read your data too. You can encrypt it later in Settings → Security.';

  @override
  String hostKeyInDoubtNewerBody(String where) {
    return 'The vault has records of a newer version of Vaelik that this one cannot read, and one of them could be the key of $where or its revocation. Update Vaelik, or compare the fingerprint with the one the server’s administrator gives you.';
  }

  @override
  String get keysIntroVault =>
      'The keys in ~/.ssh, which stay there, and the ones you keep encrypted in the vault. Here you can make keys, bring in the ones you have and put the public half on a server.';

  @override
  String get logsGoToSecurity => 'Go to Security';

  @override
  String get vaultSection => 'Vault';

  @override
  String get vaultNativeUnsupported =>
      'This device offers no protection that Vaelik can use.';

  @override
  String togetherAnswer(int count) {
    return '$count connections are waiting for this server: what you type is used for all of them. Cancel closes only this one.';
  }

  @override
  String togetherTrust(int count) {
    return '$count connections are waiting for this server: your answer is used for all of them.';
  }

  @override
  String announcePromptTogether(String name, int count) {
    return '$name asks something before going on; the answer is used for $count connections';
  }

  @override
  String get sharedConnection => 'Shared';

  @override
  String get sharedConnectionInfo =>
      'The sessions of this server go over this one connection, without asking again in each';

  @override
  String get vigiaSessions => 'Sessions';

  @override
  String get vigiaTools => 'Tools';

  @override
  String get vigiaSpaces => 'Spaces';

  @override
  String get vigiaNoSessions => 'No open sessions yet';

  @override
  String get vigiaNoSessionsBody =>
      'Open a local terminal or choose a host to get started. Terminals and file browsers you leave open will appear here.';

  @override
  String get vigiaProtect => 'Protect the vault';

  @override
  String get vigiaFiles => 'Files';

  @override
  String get vigiaRecent => 'Recent';

  @override
  String get vigiaActive => 'Active session';

  @override
  String get vigiaClosed => 'Session ended';

  @override
  String get vigiaReconnecting => 'Reconnecting';

  @override
  String get vigiaQuickAction => 'Quick connect';

  @override
  String get vigiaViewHosts => 'View hosts';

  @override
  String get vigiaViewSpaces => 'View workspaces';

  @override
  String get vigiaSuggested => 'Get started';

  @override
  String get vigiaLastHost => 'Last connection';

  @override
  String get vigiaWelcomeTitle => 'Welcome to Vaelik';

  @override
  String get vigiaFirstSteps =>
      'Save a host, import your SSH configuration or open a local terminal.';

  @override
  String get vigiaNothingSaved => 'Star a host to keep it handy here.';

  @override
  String get vigiaNothingRecent => 'Your recent connections will appear here.';

  @override
  String get vigiaInSession => 'In session';

  @override
  String get vigiaDetails => 'Host details';

  @override
  String get vigiaHideDetails => 'Hide details';

  @override
  String get vigiaHostImage => 'Change landscape';

  @override
  String get vigiaAutoImage => 'Match environment';

  @override
  String get vigiaLandscapeSummit => 'Summit';

  @override
  String get vigiaLandscapeBeacon => 'Lighthouse';

  @override
  String get vigiaLandscapeSunset => 'Sunset';

  @override
  String get vigiaLandscapeObservatory => 'Observatory';

  @override
  String get vigiaLandscapeIsland => 'Island';

  @override
  String get vigiaLandscapeIce => 'Glacier';

  @override
  String get vigiaCopySsh => 'Copy SSH destination';

  @override
  String get vigiaCopiedSsh => 'SSH destination copied';

  @override
  String get vigiaMoreSessions => 'View sessions';

  @override
  String get vigiaFavoriteHost => 'Favorite host';

  @override
  String get vigiaOpenTab => 'Go to tab';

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
  String get vigiaQuickHint => 'user@server:port';

  @override
  String get vigiaImport => 'Import';

  @override
  String get vigiaNoSpace => 'Save tabs together to open them in one step.';

  @override
  String get vigiaLocalHost => 'Shell on this computer';

  @override
  String get vigiaResumeFiles => 'Resume browsing';

  @override
  String get vigiaHostsSearch => 'Name, user or destination';

  @override
  String get vigiaHostSort => 'Sort hosts';

  @override
  String get vigiaLibraryOrder => 'Library order';

  @override
  String get vigiaAddress => 'Server';

  @override
  String get vigiaNotConnected => 'No previous connections';

  @override
  String get vigiaShowFilters => 'Filter hosts';

  @override
  String get vigiaAllEnvs => 'All environments';

  @override
  String get vigiaNoMatches => 'Change the filters or try a different search.';

  @override
  String get vigiaNameAsc => 'Name A to Z';

  @override
  String get vigiaNameDesc => 'Name Z to A';

  @override
  String get vigiaByEnvironment => 'By environment';

  @override
  String get vigiaNewConnection => 'New connection';

  @override
  String get vigiaCopyFailed => 'Could not copy the destination.';

  @override
  String get vigiaShowTools => 'Show tools';

  @override
  String get vigiaHideTools => 'Hide tools';

  @override
  String get vigiaFocus => 'Focus mode';

  @override
  String get vigiaLeaveFocus => 'Exit focus mode';

  @override
  String get vigiaToolsTitle => 'Terminal tools';

  @override
  String get vigiaManage => 'Manage snippets';

  @override
  String get vigiaHistoryEmpty =>
      'Commands for this destination will appear here.';

  @override
  String get vigiaInsert => 'Insert into terminal';

  @override
  String get vigiaInsertOnly => 'Inserted without pressing Enter.';

  @override
  String get vigiaReview => 'Review before inserting';

  @override
  String get vigiaReviewLines =>
      'Review line breaks. The shell may run part of the text when you paste it.';

  @override
  String get vigiaNoHistory => 'No recent commands';

  @override
  String get vigiaToolsWait =>
      'Tools will be available when the session is ready.';

  @override
  String get vigiaHistoryOff => 'Command history is off on this computer.';

  @override
  String get vigiaConnectionInfo => 'Connection details';

  @override
  String get vigiaSessionActions => 'Session actions';

  @override
  String get vigiaNoSnippetBody =>
      'Keep commands you use frequently within reach.';

  @override
  String get vigiaTerminalSize => 'Font size';

  @override
  String get vigiaShortHistory => 'History';

  @override
  String get vigiaWorkspacesActions => 'Workspace actions';

  @override
  String get vigiaSettingsTerminal => 'Terminal settings';

  @override
  String get vigiaNewSpace => 'New workspace';

  @override
  String get vigiaOpenSpace => 'Open workspace';

  @override
  String get vigiaChooseTargets =>
      'Choose the hosts to open in new tabs. Saving the workspace does not start any connections.';

  @override
  String get vigiaWorkspacesIntro =>
      'Arrange sessions in tabs and panes. Check each destination and environment before opening them together.';

  @override
  String get vigiaReviewSpace =>
      'New sessions will open alongside your existing ones. Check the destinations before continuing.';

  @override
  String get vigiaSpaceMissing =>
      'Deleted hosts will not connect. Their panes will be empty and their file tabs will be skipped.';

  @override
  String get vigiaSpaceChanged =>
      'This workspace has changed. Open it again to review the destinations.';

  @override
  String vigiaSpaceNumber(int number) {
    return 'Tab $number';
  }

  @override
  String vigiaAdditionalTargets(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more destinations',
      one: '1 more destination',
    );
    return '$_temp0';
  }

  @override
  String get vigiaSaveTabs => 'Save tabs';

  @override
  String get vigiaSpacesEmpty =>
      'Create a workspace from your hosts or save your open tabs to restore their layout.';

  @override
  String get vigiaNoTargets => 'Add a host to your library to select it here.';

  @override
  String get vigiaFavoriteNote => 'show this host on Start';

  @override
  String vigiaSnippetGuide(String keys) {
    return 'Use $keys to choose a snippet. Check the destination and whether Enter will be added before running it. The terminal sidebar only inserts text.';
  }

  @override
  String get vigiaSnippetChanged =>
      'The selected session is no longer active. Choose a destination again.';

  @override
  String get vigiaInsertText => 'Insert';

  @override
  String get vigiaSendText => 'Send';

  @override
  String get vigiaOnboardTitle => 'Your SSH terminal';

  @override
  String get vigiaOnboardIntro =>
      'Your vault stores your keys and connections. Choose how to protect it on this computer.';

  @override
  String get vigiaPlainConfirm => 'Continue without encrypting the vault?';

  @override
  String get vigiaPlainWarning =>
      'Anyone with access to your user files will be able to read your data. You can go back and choose an encrypted option.';

  @override
  String get vigiaStartRecovery => 'Recover with your kit';

  @override
  String get vigiaLockedBody =>
      'Enter your vault password to return to Vaelik.';

  @override
  String get vigiaRecoveryHelp =>
      'Use the recovery kit you saved when you protected your vault.';

  @override
  String get vigiaAccountPreview => 'Account and Sync · Demo';

  @override
  String get vigiaRecipients => 'Broadcast recipients';

  @override
  String vigiaBroadcastCount(int on, int total) {
    return 'Broadcast · $on/$total';
  }

  @override
  String get vigiaLeaveBroadcast => 'Exit';

  @override
  String get vigiaOrganization => 'Organization';

  @override
  String get vigiaAnotherLocal => 'Another local terminal';

  @override
  String get vigiaMoreSettings => 'More options';

  @override
  String get vigiaMoveHere => 'Move a tab here';

  @override
  String get vigiaRepeatSession => 'Same destination';

  @override
  String get vigiaSplitTitle => 'Open in this pane';

  @override
  String get vigiaResumeSession => 'Return to session';

  @override
  String get vigiaPalettePrompt => 'Search hosts, tabs or commands…';

  @override
  String vigiaNewTo(String host) {
    return 'New connection to $host';
  }

  @override
  String get vigiaPaletteRun => 'Run';

  @override
  String get vigiaPaletteNoMatch => 'Try a different name or address.';

  @override
  String vigiaTabAt(int n) {
    return 'Tab $n';
  }

  @override
  String get vigiaCancelled => 'Connection cancelled';

  @override
  String vigiaUntrusted(String host) {
    return 'You declined the key for $host. Vaelik cancelled the connection without saving the key.';
  }

  @override
  String get vigiaBackHosts => 'Back to Hosts';

  @override
  String get vigiaCheckTarget => 'Review destination';

  @override
  String get vigiaCheckAddress =>
      'Check the address and port before reconnecting.';

  @override
  String get vigiaDenied => 'Identity could not be verified';

  @override
  String get vigiaCancelledNote =>
      'The attempt was stopped. You can reconnect whenever you like.';

  @override
  String vigiaCloseGroup(int count) {
    return 'Close tab and its $count panes';
  }

  @override
  String vigiaCloseTabNamed(String tab) {
    return 'Close “$tab” tab';
  }

  @override
  String vigiaWholeTabNamed(String tab, int count) {
    return 'Close “$tab” tab with $count panes';
  }

  @override
  String vigiaClosePrompt(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'all $count tabs',
      one: 'this tab',
    );
    return 'Close $_temp0?';
  }

  @override
  String vigiaCloseAffected(int panes, int sessions) {
    String _temp0 = intl.Intl.pluralLogic(
      panes,
      locale: localeName,
      other: '$panes panes',
      one: '1 pane',
    );
    String _temp1 = intl.Intl.pluralLogic(
      sessions,
      locale: localeName,
      other: '$sessions active sessions',
      one: '1 active session',
    );
    return '$_temp0 with $_temp1 will close.';
  }

  @override
  String get vigiaReopenNotice =>
      'Reopening the layout starts new connections. Running processes may stop.';

  @override
  String get vigiaReopenLayout => 'Reopen with new connections';

  @override
  String get vigiaCloseShortcut => 'Close active pane or unsplit tab';

  @override
  String vigiaClosePanePrompt(String name) {
    return 'Close “$name” pane?';
  }

  @override
  String vigiaCloseTabPrompt(String name) {
    return 'Close “$name” tab?';
  }

  @override
  String get vigiaMenuSession => 'Session';

  @override
  String get vigiaMenuPane => 'Pane';

  @override
  String get vigiaMoveTabLeft => 'Move tab left';

  @override
  String get vigiaMoveTabRight => 'Move tab right';

  @override
  String get vigiaGoLeft => 'Focus left pane';

  @override
  String get vigiaGoRight => 'Focus right pane';

  @override
  String get vigiaGoUp => 'Focus pane above';

  @override
  String get vigiaGoDown => 'Focus pane below';

  @override
  String get vigiaLocalPort => 'Local port';

  @override
  String get vigiaServerPort => 'Remote port';

  @override
  String get vigiaDestinationPort => 'Destination port';

  @override
  String get vigiaTunnelIntroLocal =>
      'Open a port on this computer to reach a service through SSH.';

  @override
  String get vigiaTunnelIntroRemote =>
      'Make a service reachable from this computer available on the server.';

  @override
  String get vigiaTunnelIntroProxy =>
      'Create a SOCKS5 proxy on this computer. The SSH host connects to the destinations each app chooses.';

  @override
  String get vigiaTunnelHost => 'SSH host';

  @override
  String get vigiaTunnelComplete =>
      'Choose a host and enter both ports and the destination.';

  @override
  String get vigiaTunnelPorts => 'Enter both ports and the destination.';

  @override
  String get vigiaTunnelProxy => 'Choose a host and enter the local port.';

  @override
  String get vigiaTunnelListen => 'Enter a local port for the proxy.';

  @override
  String get vigiaOpenWithHost => 'Open when connecting to the host';

  @override
  String get vigiaSnippetEditor =>
      'Choose how to send the command. Saving it does not run it.';

  @override
  String get vigiaSnippetMode => 'When sending';

  @override
  String get vigiaSnippetReview => 'Insert for review';

  @override
  String get vigiaSnippetExecute => 'Run when sent';

  @override
  String get vigiaSnippetReviewNote =>
      'Vaelik inserts the text without adding Enter. Check line breaks before pasting.';

  @override
  String get vigiaSnippetExecuteNote =>
      'Vaelik adds Enter to the command. Check the recipients before sending.';

  @override
  String get vigiaSnippetNoTargets =>
      'Choose a destination when sending. This step only saves the snippet.';

  @override
  String vigiaSnippetPreview(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count recipients in the current session',
      one: '1 recipient in the current session',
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
      other: '$count sessions',
      one: '1 session',
    );
    return '$_temp0';
  }

  @override
  String vigiaRecordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count recordings',
      one: '1 recording',
    );
    return '$_temp0';
  }

  @override
  String get vigiaWithRecording => 'Recorded';

  @override
  String get vigiaLogsRecords =>
      'Each session keeps its destination, time and duration. Only recordings store what appears on screen.';

  @override
  String get vigiaLogsSeparate =>
      'Command history is managed separately. Exported recordings may contain data visible in the terminal and are stored outside the vault.';

  @override
  String get vigiaLogsDelete =>
      'Closed session entries and their recordings will be deleted, including saved ones. Open sessions, command history and exported files will remain. This cannot be undone.';

  @override
  String get vigiaLogsNoRecording =>
      'Only session details were saved. There is no recording to play or export.';

  @override
  String get vigiaEmptyTunnels =>
      'Connect a port on this computer to a service through an SSH host.';

  @override
  String get vigiaNoTunnelHosts =>
      'Add an SSH host or import your configuration to create your first tunnel.';

  @override
  String get vigiaEmptyIdentity =>
      'Save a username and keys shared by several hosts.';

  @override
  String get vigiaEmptyKeys =>
      'Generate a key pair or import a key you already use to connect.';

  @override
  String get vigiaNoSpaceHosts =>
      'Add a host or open a session to save your first workspace.';

  @override
  String get vigiaSaveLayout => 'Save the tabs and panes you have open now.';

  @override
  String vigiaSnippetVariables(String example) {
    return 'Use $example to ask for a value when sending the command.';
  }

  @override
  String get vigiaBuiltins => 'Destination variables';

  @override
  String get vigiaSnippetSecrets =>
      'Keep secrets out of the command. Vaelik saves the text exactly as written.';

  @override
  String vigiaBuild(String version, int build) {
    return '$version · Build $build';
  }

  @override
  String get vigiaNewsTitle => 'Your workspace';

  @override
  String get vigiaNewsBody =>
      'Resume a session from Home. In Hosts, select a row to check the server and environment before connecting. In the terminal, open Tools to insert a snippet or check your history.';

  @override
  String get vigiaNewsReport =>
      'To report a problem, go to Settings › About Vaelik. You can review and copy a diagnostic report there.';

  @override
  String get vigiaNewsOlder => 'View earlier changes';

  @override
  String get vigiaLogsOff => 'No recording';

  @override
  String get vigiaLogsPlay => 'Open recording';

  @override
  String get vigiaLogsHere => 'Open at this point';

  @override
  String get vigiaLogsSearch => 'Search commands and text in recordings';

  @override
  String get vigiaLogsSearchNote =>
      'Search covers recorded text only. You can play back recordings from tmux, GNU Screen or Mosh, but you cannot search their text.';

  @override
  String get vigiaLogsSaved =>
      'Saved sessions are kept even when the time or storage limit is reached.';

  @override
  String get vigiaLogsExpiry =>
      'The oldest sessions may be removed sooner if you reach the storage limit. Saved sessions are kept.';

  @override
  String get vigiaImportIntro =>
      'Review the hosts before you save them. The original file stays intact and passwords are skipped.';

  @override
  String get vigiaImportFile => 'Choose file…';

  @override
  String get vigiaImportDrop =>
      'You can also drop a file or folder here. Vaelik detects the format.';

  @override
  String get vigiaImportFormats =>
      'CSV, PuTTY, KiTTY, MobaXterm, SecureCRT and Tabby';

  @override
  String get vigiaImportGuide => 'How to export your data';

  @override
  String get vigiaImportBackups =>
      'To restore a .vaelik backup, go to Settings › Security. Restoring requires an empty vault.';

  @override
  String get vigiaImportOne =>
      'Choose a single file or folder to review its contents.';

  @override
  String get vigiaImportUnavailable =>
      'The system file picker could not open. Try again or drop the file here.';

  @override
  String get vigiaImportNone =>
      'No supported configurations were found on this computer.';

  @override
  String vigiaPreviewPick(int selected, int total) {
    return '$selected of $total to import';
  }

  @override
  String vigiaContrastText(String ratio) {
    return 'Default terminal text against its background · $ratio:1. Meets the 4.5:1 target.';
  }

  @override
  String vigiaContrastLow(String ratio) {
    return 'Default terminal text against its background · $ratio:1. Below the 4.5:1 target.';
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
  String get vigiaGuideStart => 'Getting started';

  @override
  String get vigiaGuideGo => 'Go to Start';

  @override
  String get vigiaGuideConnect => 'Enter a server address or save a host.';

  @override
  String get vigiaGuideImport => 'Import hosts';

  @override
  String get vigiaGuideImportHint =>
      'Review your SSH configuration or an export from another app.';

  @override
  String get vigiaGuideRestore => 'Restore a backup';

  @override
  String get vigiaGuideRestoreHint =>
      'Recover your Vaelik data before adding any hosts.';

  @override
  String get vigiaGuidePersonalize => 'Choose appearance';

  @override
  String get vigiaGuideTheme => 'Choose how Vaelik looks';

  @override
  String get vigiaGuideShortcuts => 'Keyboard shortcuts';

  @override
  String get vigiaSetupVault => 'Create password and kit';

  @override
  String get vigiaPrepareKit => 'Prepare kit';

  @override
  String get vigiaCheckKit => 'Check your kit';

  @override
  String get vigiaCheckKitHint =>
      'Enter groups 3 and 12 from the copy you saved to check that you can read it.';

  @override
  String get vigiaVaultScope =>
      'Your vault protects hosts, keys, credentials, history, recent connections and logs. Vaelik copies external SSH files only at your request.';

  @override
  String get vigiaVaultCompatibility =>
      'Confirming the kit enables encryption. Older versions will be unable to open the vault. Vaelik will not create an unencrypted copy.';

  @override
  String vigiaSystemBody(String name) {
    return 'Vaelik will run a command on “$name” to read /etc/os-release and identify the system. It will run now if connected and on future connections. You can turn this off in the host settings.';
  }

  @override
  String get vigiaSystemEnable => 'Enable detection';

  @override
  String get vigiaHostChanged =>
      'The host changed. Reopen the details to review the destination.';
}
