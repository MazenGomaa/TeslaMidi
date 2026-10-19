import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/core/tools/wav.dart';

void main() {
  test('WAV: mono 16-bit header and samples', () {
    final mono = Float32List.fromList([0, 0.5, -0.5, 1, -1]);
    final b = encodeWav16(mono, 48000);
    final d = ByteData.sublistView(b);
    expect(String.fromCharCodes(b.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(b.sublist(8, 12)), 'WAVE');
    expect(d.getUint16(22, Endian.little), 1); // mono
    expect(d.getUint32(24, Endian.little), 48000);
    expect(d.getUint32(40, Endian.little), 10);
    expect(d.getInt16(44, Endian.little), 0);
    expect(d.getInt16(46, Endian.little), 16384);
    expect(d.getInt16(52, Endian.little), -32767);
  });
}
