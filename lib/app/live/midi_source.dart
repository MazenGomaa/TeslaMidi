/// Live MIDI input devices (Android MidiManager, own Kotlin, no plugin).
library;

import 'package:flutter/services.dart';

class MidiDeviceEntry {
  final String id;
  final String name;

  /// usb, bluetooth or virtual.
  final String kind;
  final bool open;
  const MidiDeviceEntry(this.id, this.name, this.kind, this.open);
}

abstract class MidiSource {
  Future<bool> available();
  Future<List<MidiDeviceEntry>> list();

  /// Null when opened, else what went wrong.
  Future<String?> open(String id);
  Future<void> close();

  /// Starts a 10 s Bluetooth LE scan (asks for permission). Null or error.
  Future<String?> scan();
  Future<bool> scanning();

  /// Raw MIDI bytes as they arrive.
  Stream<Uint8List> get bytes;

  /// The device list or scan state changed.
  Stream<void> get changed;
}

class PlatformMidiSource implements MidiSource {
  static const _method = MethodChannel('teslamidi/midi');
  static const _events = EventChannel('teslamidi/midi_events');

  late final Stream<Object?> _all = _events.receiveBroadcastStream();

  @override
  Future<bool> available() async =>
      await _method.invokeMethod<bool>('available') ?? false;

  @override
  Future<List<MidiDeviceEntry>> list() async {
    final raw = await _method.invokeListMethod<Map<Object?, Object?>>('list');
    return [
      for (final m in raw ?? const <Map<Object?, Object?>>[])
        MidiDeviceEntry(
          '${m['id']}',
          '${m['name']}',
          '${m['kind']}',
          m['open'] == true,
        ),
    ];
  }

  @override
  Future<String?> open(String id) => _method.invokeMethod<String>('open', id);

  @override
  Future<void> close() => _method.invokeMethod('close');

  @override
  Future<String?> scan() => _method.invokeMethod<String>('scan');

  @override
  Future<bool> scanning() async =>
      await _method.invokeMethod<bool>('scanning') ?? false;

  @override
  Stream<Uint8List> get bytes => _all.where((e) => e is Uint8List).cast();

  @override
  Stream<void> get changed => _all.where((e) => e == 'changed');
}
