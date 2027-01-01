import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/l10n/app_localizations_en.dart';
import 'package:vaelik/core/providers.dart';
import 'package:vaelik/hosts/editor/environment_fields.dart';
import 'package:vaelik/l10n/app_localizations_es.dart';
import 'package:vaelik/src/rust/api/vault.dart';
import 'package:vaelik/ui/environment.dart';
import 'package:vaelik/ui/themes.dart';

import 'host_address_test.dart' show EditedHost, openEditor, saveEditor;
import 'phone.dart';

/// WCAG 2 contrast ratio.
double _contrast(Color a, Color b) {
  double lum(Color c) {
    double ch(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) * 1.0;
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  final (x, y) = (lum(a), lum(b));
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

HostView _host(
  String label, {
  int? favorite,
  String? groupId,
  EnvironmentView? environment,
}) => HostView(
  id: label,
  label: label,
  address: '$label.example.com',
  tags: const [],
  user: 'ops',
  port: 22,
  protocol: ProtocolKind.ssh,
  terminalScheme: '',
  startupSnippet: '',
  favorite: favorite,
  groupId: groupId,
  environment: environment,
);

const _client = EnvironmentView(name: 'Cliente', short: 'cli', color: 'green');

void main() {
  setUpAll(initPhone);

  for (final theme in OwThemes.all.values) {
    test('${theme.id}: every mark reads on its chip and on the surface', () {
      final c = theme.colors;
      for (final name in envColorNames) {
        final colors = envColors(c, name);
        expect(
          _contrast(colors.fg, colors.soft),
          greaterThanOrEqualTo(4.5),
          reason: '$name on its chip',
        );
        expect(
          _contrast(colors.fg, c.surface),
          greaterThanOrEqualTo(3),
          reason: '$name line on the surface',
        );
      }
    });
  }

  test('an unknown color is drawn gray', () {
    final c = OwThemes.grafito.colors;
    expect(envColors(c, 'teal').fg, envColors(c, 'gray').fg);
  });

  test('every install offers four marks, each with its own color', () {
    final presets = envPresets(AppLocalizationsEs());
    expect(
      [for (final p in presets) p.short],
      ['prod', 'pre', 'pruebas', 'casa'],
    );
    expect({for (final p in presets) p.color}.length, 4);
  });

  test('favorites come in their order, the rest are not among them', () {
    final library = Library(
      hosts: [
        _host('a', favorite: 2),
        _host('b'),
        _host('c', favorite: 0),
        _host('d', favorite: 1),
      ],
      groups: const [],
    );
    expect([for (final h in library.favorites) h.label], ['c', 'd', 'a']);
  });

  /// A mark of the four, made in Spanish, reads in English in English;
  /// one of the user's own stays as they wrote it.
  test('the built-in marks read in the interface\'s language', () {
    final es = AppLocalizationsEs(), en = AppLocalizationsEn();
    final made = envPresets(es).first;
    expect(made.name, 'Producción');
    expect(shownEnv(en, made).name, envPresets(en).first.name);
    expect(shownEnv(es, made), made);
    const own = EnvironmentView(name: 'Cliente', short: 'cli', color: 'red');
    expect(shownEnv(en, own), own);
  });

  group('the marks of one\'s own', () {
    final es = AppLocalizationsEs();
    const lab = EnvironmentView(name: 'banco', short: 'lab', color: 'pink');

    test('are each there once, by name, without the four', () {
      final library = Library(
        hosts: [
          _host('a', environment: _client, groupId: 'g'),
          _host('b', environment: _client),
          _host('c', environment: lab),
          _host('d', environment: envPresets(es).first),
          // Made with the app in English.
          _host('e', environment: envPresets(AppLocalizationsEn()).first),
          _host('f'),
        ],
        groups: const [GroupView(id: 'g', name: 'g', environment: _client)],
      );
      expect(ownMarks(library, es), [lab, _client]);
    });

    test('leave out those that only what is edited has', () {
      final library = Library(
        hosts: [
          _host('a', environment: lab),
          _host('b', environment: _client, groupId: 'sub'),
        ],
        groups: const [
          GroupView(id: 'g', name: 'g', environment: _client),
          GroupView(
            id: 'sub',
            name: 'sub',
            parentId: 'g',
            environment: _client,
          ),
        ],
      );
      expect(ownMarks(library, es, except: 'a'), [_client]);
      expect(ownMarks(library, es, except: 'g'), [lab]);
      // The group still has it.
      expect(ownMarks(library, es, except: 'b'), [lab, _client]);
    });

    /// The marks of the host «web», with «db» marked as the client's.
    Future<EditedHost> pick(WidgetTester tester) async {
      final core = EditedHost()
        ..hostList = [_host('web'), _host('db', environment: _client)];
      await openEditor(tester, core);
      await tester.tap(find.byKey(const ValueKey('setting.environment')));
      await tester.pumpAndSettle();
      return core;
    }

    testWidgets('are offered to the other hosts', (tester) async {
      final core = await pick(tester);
      await tester.tap(find.byKey(const ValueKey('env.Cliente.cli.green')));
      await tester.pumpAndSettle();
      await saveEditor(tester);
      final kept = core.kept!.settings;
      expect(kept.environment, EnvironmentKind.mark);
      expect(
        (kept.environmentName, kept.environmentShort, kept.environmentColor),
        ('Cliente', 'cli', 'green'),
      );
      await endPhone(tester);
    });

    testWidgets('say when two have one name and not one color', (tester) async {
      await pick(tester);
      await tester.tap(find.byKey(const ValueKey('env.other')));
      await tester.pumpAndSettle();
      final name = find.byKey(const ValueKey('envDialog.name'));
      Future<void> color(String color) async {
        await tester.tap(find.byKey(ValueKey('envDialog.color.$color')));
        await tester.pumpAndSettle();
      }

      await tester.enterText(name, 'Cliente');
      await color('green');
      expect(find.text(es.envSameName('Cliente')), findsNothing);
      await color('red');
      expect(find.text(es.envSameName('Cliente')), findsOneWidget);
      await tester.enterText(name, 'Cliente B');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('envDialog.sameName')), findsNothing);
      // One of the four counts too, and nothing stops it.
      await tester.enterText(name, es.envProduction);
      await color('green');
      expect(find.text(es.envSameName(es.envProduction)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('envDialog.ok')));
      await tester.pumpAndSettle();
      expect(name, findsNothing);
      await endPhone(tester);
    });
  });
}
