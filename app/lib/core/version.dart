/// Shown to users and in reports. `test/version_test.dart` keeps it in step
/// with `version:` in pubspec.yaml.
const appVersion = '0.5.0-beta.1.1';

/// The package build number after the + in pubspec.yaml. Bumped together
/// with appVersion by tool/bump-version.sh.
const manifestBuild = 42;

/// Use Flutter's embedded number when packaging overrides --build-number.
/// Widget tests and source-only builds have no build environment.
const packageBuild = int.fromEnvironment(
  'FLUTTER_BUILD_NUMBER',
  defaultValue: manifestBuild,
);
