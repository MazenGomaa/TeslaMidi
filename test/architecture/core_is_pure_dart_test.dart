import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CLAUDE.md rule 9: the synth core is pure Dart, so it runs in tests and in
/// an isolate. Fails if any file under lib/core imports Flutter (or dart:ui).
void main() {
  test('no file under lib/core imports Flutter', () {
    final dir = Directory('lib/core');
    expect(dir.existsSync(), isTrue);
    final offenders = <String>[];
    final pattern = RegExp(
      r'''^\s*(import|export)\s+['"](package:flutter[a-z_]*/|dart:ui)''',
      multiLine: true,
    );
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      if (pattern.hasMatch(f.readAsStringSync())) offenders.add(f.path);
    }
    expect(offenders, isEmpty, reason: 'Flutter imports in core: $offenders');
  });
}
