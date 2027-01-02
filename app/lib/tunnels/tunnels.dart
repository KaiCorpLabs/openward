import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/connection.dart';
import '../core/providers.dart';
import '../core/vault_changes.dart';
import '../src/rust/api/app.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/tunnels.dart';
import '../tabs/connection_panels.dart';
import '../tabs/prompt_card.dart';

/// The saved tunnels and how they stand: asked again when the core says a
/// tunnel changed, and with the vault.
class TunnelBoard extends ChangeNotifier {
  TunnelBoard(this.app) {
    _changes = app.watchTunnels().listen((_) => _soon());
    _read();
  }

  final Vaelik app;
  List<TunnelView> tunnels = const [];
  StreamSubscription<bool>? _changes;

  /// A burst of changes (connections coming and going) asks once.
  Timer? _pending;
  bool _disposed = false;

  void _soon() {
    _pending ??= Timer(const Duration(milliseconds: 50), () {
      _pending = null;
      _read();
    });
  }

  /// Asks again now.
  void _read() {
    if (_disposed || !vaultOpen(app)) return;
    final next = app.tunnels();
    if (!_same(next, tunnels)) {
      tunnels = next;
      notifyListeners();
    }
  }

  static bool _same(List<TunnelView> a, List<TunnelView> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  int get open => tunnels.where((t) => t.state == TunnelStateKind.open).length;

  List<TunnelView> ofHost(String hostId) => [
    for (final t in tunnels)
      if (t.spec.hostId == hostId) t,
  ];

  TunnelView? byId(String id) => tunnels.where((t) => t.id == id).firstOrNull;

  void close(String id) {
    app.closeTunnel(id: id);
    _read();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes?.cancel());
    _pending?.cancel();
    super.dispose();
  }
}

/// Where a tunnel listens, as it was saved: `localhost`, `127.0.0.1`,
/// `[::1]`, `192.168.1.20`; `*` for every address.
String listenText(TunnelView t) {
  if (t.scope == TunnelScope.network) return '*';
  final address = (t.spec.listenAddress ?? '').trim();
  if (address.isEmpty) return 'localhost';
  return address.contains(':') && !address.startsWith('[')
      ? '[$address]'
      : address;
}

final tunnelBoardProvider = Provider<TunnelBoard>((ref) {
  final board = TunnelBoard(ref.watch(vaelikProvider));
  ref
    ..onDispose(board.dispose)
    // Deleting a host takes its tunnels with it.
    ..listen(vaultChangesProvider, (_, _) => board._read());
  return board;
});

/// Opening a tunnel: when its host is not connected, the connection's
/// questions (a password, a new host key) show in a dialog.
class _Opening extends ConnectionController {
  _Opening(this.id, {required super.app, required super.label});

  final String id;

  @override
  Stream<SessionEvent> open() => app.openTunnel(id: id);

  @override
  void stop() => app.closeTunnel(id: id);
}

/// Opens tunnel `id`, asking in a dialog whatever its connection needs.
/// The dialog goes on the app's own navigator: the page that opened the
/// tunnel may be gone by the time a question comes.
Future<void> openTunnel(
  BuildContext context,
  WidgetRef ref,
  TunnelView tunnel,
) async {
  final board = ref.read(tunnelBoardProvider);
  final navigator = Navigator.of(context, rootNavigator: true);
  final c = _Opening(
    tunnel.id,
    app: ref.read(vaelikProvider),
    label: tunnel.hostLabel,
  );
  // Done when it connected (and listens) or gave up.
  final done = Completer<void>();
  var asking = false;
  void onChange() {
    if (c.phase == Phase.connected || c.phase == Phase.closed) {
      if (!done.isCompleted) done.complete();
    } else if (c.prompts.isNotEmpty && !asking && navigator.mounted) {
      asking = true;
      unawaited(
        showDialog<void>(
          context: navigator.context,
          barrierDismissible: false,
          builder: (context) => _AskDialog(controller: c),
        ).whenComplete(() => asking = false),
      );
    }
  }

  c.addListener(onChange);
  c.start();
  board._read();
  await done.future;
  c.removeListener(onChange);
  board._read();
  // Let the dialog see the end before the controller goes.
  await Future<void>.delayed(const Duration(milliseconds: 100));
  c.dispose();
}

/// The questions of a tunnel's connection, until it is up or gives up.
class _AskDialog extends StatelessWidget {
  const _AskDialog({required this.controller});

  final ConnectionController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        if (c.phase == Phase.connected || c.phase == Phase.closed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) Navigator.of(context).maybePop();
          });
        }
        final prompt = c.prompts.isEmpty ? null : c.prompts.first;
        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: SingleChildScrollView(
            // The card's shadow.
            clipBehavior: Clip.none,
            child: prompt != null
                ? PromptCard(
                    key: ObjectKey(prompt),
                    controller: c,
                    prompt: prompt,
                  )
                : ConnectingCard(controller: c),
          ),
        );
      },
    );
  }
}
