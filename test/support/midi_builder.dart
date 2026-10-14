import 'dart:typed_data';

/// Builds Standard MIDI File bytes for tests.
class TrackBuilder {
  final List<int> _bytes = [];
  int? _runningStatus;

  /// When true, channel messages reuse the previous status byte if possible.
  final bool runningStatus;

  TrackBuilder({this.runningStatus = false});

  void _delta(int ticks) => _bytes.addAll(vlq(ticks));

  void _channel(int delta, int status, List<int> data) {
    _delta(delta);
    if (!(runningStatus && _runningStatus == status)) _bytes.add(status);
    _runningStatus = status;
    _bytes.addAll(data);
  }

  void noteOn(int delta, int ch, int note, int vel) =>
      _channel(delta, 0x90 | ch, [note, vel]);
  void noteOff(int delta, int ch, int note, [int vel = 64]) =>
      _channel(delta, 0x80 | ch, [note, vel]);
  void cc(int delta, int ch, int controller, int value) =>
      _channel(delta, 0xB0 | ch, [controller, value]);
  void program(int delta, int ch, int program) =>
      _channel(delta, 0xC0 | ch, [program]);

  /// [value] is the 14-bit bend, 0..16383, centre 8192.
  void pitchBend(int delta, int ch, int value) =>
      _channel(delta, 0xE0 | ch, [value & 0x7F, (value >> 7) & 0x7F]);

  void tempo(int delta, int microsPerQuarter) => meta(delta, 0x51, [
    (microsPerQuarter >> 16) & 0xFF,
    (microsPerQuarter >> 8) & 0xFF,
    microsPerQuarter & 0xFF,
  ]);

  void trackName(int delta, String name) => meta(delta, 0x03, name.codeUnits);

  void meta(int delta, int type, List<int> data) {
    _delta(delta);
    _bytes.addAll([0xFF, type, ...vlq(data.length), ...data]);
    _runningStatus = null;
  }

  void sysex(int delta, List<int> data, {bool escaped = false}) {
    _delta(delta);
    _bytes.addAll([escaped ? 0xF7 : 0xF0, ...vlq(data.length), ...data]);
    _runningStatus = null;
  }

  void raw(List<int> bytes) => _bytes.addAll(bytes);

  /// Track chunk bytes. Adds End Of Track unless [endOfTrack] is false.
  List<int> build({bool endOfTrack = true, int endDelta = 0}) {
    final body = [..._bytes];
    if (endOfTrack) body.addAll([...vlq(endDelta), 0xFF, 0x2F, 0x00]);
    return [...ascii('MTrk'), ...u32(body.length), ...body];
  }
}

List<int> ascii(String s) => s.codeUnits;

List<int> u32(int v) => [
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];

List<int> u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];

List<int> le32(int v) => [
  v & 0xFF,
  (v >> 8) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 24) & 0xFF,
];

List<int> vlq(int value) {
  final out = <int>[value & 0x7F];
  value >>= 7;
  while (value > 0) {
    out.insert(0, (value & 0x7F) | 0x80);
    value >>= 7;
  }
  return out;
}

Uint8List smf({
  required int format,
  required int division,
  required List<List<int>> tracks,
  int? declaredTracks,
}) {
  return Uint8List.fromList([
    ...ascii('MThd'),
    ...u32(6),
    ...u16(format),
    ...u16(declaredTracks ?? tracks.length),
    ...u16(division),
    for (final t in tracks) ...t,
  ]);
}

/// Wraps SMF bytes in a RIFF RMID container.
Uint8List rmi(Uint8List smfBytes) {
  final data = [...ascii('data'), ...le32(smfBytes.length), ...smfBytes];
  if (smfBytes.length.isOdd) data.add(0);
  final body = [...ascii('RMID'), ...data];
  return Uint8List.fromList([...ascii('RIFF'), ...le32(body.length), ...body]);
}
