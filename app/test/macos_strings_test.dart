// What the system asks in the app's name (the local network, Face ID) is
// not in the app's own texts: each language has its file, and the Xcode
// project has to put it in the app.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `"key" = "text";` of a strings file.
Map<String, String> _strings(String path) => {
  for (final m in RegExp(
    r'^"(\w+)"\s*=\s*"(.+)";',
    multiLine: true,
  ).allMatches(File(path).readAsStringSync()))
    m[1]!: m[2]!,
};

void main() {
  for (final system in ['ios', 'macos']) {
    test('what $system asks for is in English and in Spanish', () {
      final asked = [
        for (final m in RegExp(
          r'<key>(\w+UsageDescription)</key>',
        ).allMatches(File('$system/Runner/Info.plist').readAsStringSync()))
          m[1]!,
      ];
      expect(asked, contains('NSLocalNetworkUsageDescription'));
      final en = _strings('$system/Runner/en.lproj/InfoPlist.strings');
      final es = _strings('$system/Runner/es.lproj/InfoPlist.strings');
      expect(en.keys, containsAll(asked));
      expect(es.keys, containsAll(asked));
      for (final key in asked) {
        expect(es[key], isNot(en[key]), reason: key);
      }
    });

    test('the $system app carries both languages', () {
      final project = File('$system/Runner.xcodeproj/project.pbxproj')
          .readAsStringSync();
      final regions = RegExp(r'knownRegions = \(([^)]*)\)')
          .firstMatch(project)![1]!;
      expect(regions, matches(r'\bes,'));
      for (final language in ['en', 'es']) {
        expect(project, contains('path = $language.lproj/InfoPlist.strings;'));
      }
      final resources = RegExp(r'isa = PBXResourcesBuildPhase;[^}]*')
          .allMatches(project)
          .map((m) => m[0]!);
      expect(resources.join(), contains('InfoPlist.strings in Resources'));
    });
  }
}
