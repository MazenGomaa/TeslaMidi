import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/output/volume_guard.dart';

import 'player_controller_test.dart' show FakeOutput, FakeSettings;

void main() {
  test('default: warns only at maximum volume', () async {
    final out = FakeOutput()..maxVolume = 15;
    final g = VolumeGuard(out);
    out.volume = 14;
    await g.check();
    expect(g.warning, isFalse);
    out.volume = 15;
    await g.check();
    expect(g.warning, isTrue);
    expect(g.warnStep, 15);
  });

  test('user level 110 of 150: warns from 110, saved and restored', () async {
    final out = FakeOutput()
      ..maxVolume = 150
      ..volume = 109;
    final store = FakeSettings();
    final g = VolumeGuard(out, settings: store);
    await g.load();
    await g.setWarnStep(110);
    expect(g.warning, isFalse);
    out.volume = 110;
    await g.check();
    expect(g.warning, isTrue);

    final g2 = VolumeGuard(out, settings: store);
    await g2.load();
    expect(g2.warnStep, 110);
    expect(g2.warning, isTrue);
  });

  test('fraction carries over when the reported scale is 15 steps', () async {
    // Some phones report 15 steps although their UI shows 150 (UNVERIFIED).
    final out = FakeOutput()
      ..maxVolume = 150
      ..volume = 0;
    final g = VolumeGuard(out);
    await g.check();
    await g.setWarnStep(110); // 73 %
    out
      ..maxVolume = 15
      ..volume = 11;
    await g.check();
    expect(g.warning, isTrue); // 11/15 = 73 %
    out.volume = 10;
    await g.check();
    expect(g.warning, isFalse);
  });
}
