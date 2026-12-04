import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Android events that must stop output (safety-engine.md §4).
enum OutputEvent {
  focusLoss,
  noisy,
  deviceChange,
  fileOpened,
  notificationStop,

  /// The screen went off (power button): stop and disarm (user 2026-10-19).
  screenOff,
}

enum StartResult { ok, notArmed, noFocus }

/// PCM output. The native side enforces the arm gate too: it refuses writes
/// while disarmed and silences itself before reporting an [OutputEvent].
abstract class AudioOutput {
  Future<int> nativeSampleRate();
  Future<void> setArmed(bool armed);

  /// [lowLatency]: low-latency path, ≈ 50 ms filled (live mode, generator)
  /// instead of ≈ 0.25 s.
  Future<StartResult> start(int sampleRate, {bool lowLatency = false});

  /// Writes interleaved stereo frames. Completes when written (the native
  /// buffer applies back-pressure). False if refused or cut off by a stop.
  Future<bool> write(Float32List interleavedStereo);
  Future<int> playbackFrames();

  /// Times the output buffer ran empty since [start] (each is an audible
  /// gap: the app could not feed audio fast enough).
  Future<int> underruns();

  /// Immediate stop: buffered audio is discarded, no fade.
  Future<void> stop();

  /// Output delay now (seconds): [buffered] = written but not yet played in
  /// the app's own track buffer; [total] = from write to the output device,
  /// from the track's presentation timestamp (includes the Bluetooth delay
  /// only if the phone reports it, UNVERIFIED), or null when unknown.
  Future<({double buffered, double? total})> delay();

  /// Phone media volume: current step and maximum step.
  Future<({int current, int max})> mediaVolume();
  Stream<OutputEvent> get events;
}

class PlatformAudioOutput implements AudioOutput {
  static const _method = MethodChannel('teslamidi/output');
  static const _events = EventChannel('teslamidi/output_events');

  @override
  Future<int> nativeSampleRate() async =>
      await _method.invokeMethod<int>('nativeSampleRate') ?? 48000;

  @override
  Future<void> setArmed(bool armed) => _method.invokeMethod('setArmed', armed);

  @override
  Future<StartResult> start(int sampleRate, {bool lowLatency = false}) async {
    final r = await _method.invokeMethod<String>('start', {
      'rate': sampleRate,
      'lowLatency': lowLatency,
    });
    return switch (r) {
      'ok' => StartResult.ok,
      'noFocus' => StartResult.noFocus,
      _ => StartResult.notArmed,
    };
  }

  @override
  Future<bool> write(Float32List interleavedStereo) async =>
      await _method.invokeMethod<bool>('write', interleavedStereo) ?? false;

  @override
  Future<int> playbackFrames() async =>
      await _method.invokeMethod<int>('playbackFrames') ?? 0;

  @override
  Future<int> underruns() async =>
      await _method.invokeMethod<int>('underruns') ?? 0;

  @override
  Future<void> stop() => _method.invokeMethod('stop');

  @override
  Future<({double buffered, double? total})> delay() async {
    final r = await _method.invokeMapMethod<String, double>('delay');
    return (buffered: r?['buffered'] ?? 0.0, total: r?['total']);
  }

  @override
  Future<({int current, int max})> mediaVolume() async {
    final r = await _method.invokeListMethod<int>('mediaVolume');
    if (r == null || r.length < 2) return (current: 0, max: 0);
    return (current: r[0], max: r[1]);
  }

  @override
  /// Unknown event names (a newer native side) are skipped, not thrown.
  late final Stream<OutputEvent> events = _events
      .receiveBroadcastStream()
      .map((e) => OutputEvent.values.asNameMap()[e])
      .where((e) => e != null)
      .cast<OutputEvent>();
}

class PickedFile {
  final String name;
  final Uint8List bytes;
  const PickedFile(this.name, this.bytes);
}

/// System file picker and "open with" (no storage permission).
abstract class FileSource {
  /// Null when the user cancelled. Throws [FileReadException] on error.
  Future<PickedFile?> pick();

  /// A file passed with "open with", if any.
  Future<PickedFile?> takeIncoming();

  /// Picks a profile JSON file. Null when cancelled.
  Future<PickedFile?> pickJson();

  /// Saves [bytes] where the user chooses. False when cancelled or failed.
  Future<bool> save(String name, String mime, Uint8List bytes);

  /// Picks a folder (read access kept across restarts). Null when cancelled.
  Future<({String uri, String name})?> pickFolder();

  /// The MIDI files directly in the folder [uri], sorted by name. Throws
  /// [FileReadException] when the folder cannot be read (e.g. access lost).
  Future<List<({String name, String uri})>> listFolder(String uri);

  /// Reads one file of a picked folder. Throws [FileReadException].
  Future<PickedFile?> readUri(String uri);
}

class FileReadException implements Exception {
  final String message;
  const FileReadException(this.message);
  @override
  String toString() => message;
}

class PlatformFileSource implements FileSource {
  static const _method = MethodChannel('teslamidi/files');

  @override
  Future<PickedFile?> pick() => _call('pick');

  @override
  Future<PickedFile?> takeIncoming() => _call('takeIncoming');

  @override
  Future<PickedFile?> pickJson() => _call('pickJson');

  @override
  Future<bool> save(String name, String mime, Uint8List bytes) async =>
      await _method.invokeMethod<bool>('save', {
        'name': name,
        'mime': mime,
        'bytes': bytes,
      }) ??
      false;

  @override
  Future<({String uri, String name})?> pickFolder() async {
    final r = await _method.invokeMapMethod<String, Object?>('pickFolder');
    if (r == null) return null;
    return (uri: r['uri']! as String, name: r['name'] as String? ?? 'Folder');
  }

  @override
  Future<List<({String name, String uri})>> listFolder(String uri) async {
    final r = await _method.invokeMapMethod<String, Object?>('listFolder', uri);
    final error = r?['error'];
    if (r == null || error != null) {
      throw FileReadException(error as String? ?? 'Cannot open the folder.');
    }
    return [
      for (final f in (r['files']! as List).cast<Map<Object?, Object?>>())
        (name: f['name'] as String, uri: f['uri'] as String),
    ];
  }

  @override
  Future<PickedFile?> readUri(String uri) => _call('readUri', uri);

  Future<PickedFile?> _call(String name, [Object? args]) async {
    final r = await _method.invokeMapMethod<String, Object?>(name, args);
    if (r == null) return null;
    final error = r['error'];
    if (error != null) throw FileReadException(error as String);
    return PickedFile(r['name'] as String? ?? '', r['bytes']! as Uint8List);
  }
}

/// Small persistent key/value settings (Android SharedPreferences through
/// our own channel; no plugin).
abstract class SettingsStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);

  /// The app's private files folder (profiles, per-song settings).
  Future<String> filesDir();
}

class PlatformSettingsStore implements SettingsStore {
  static const _method = MethodChannel('teslamidi/settings');

  @override
  Future<String?> getString(String key) =>
      _method.invokeMethod<String>('getString', key);

  @override
  Future<void> setString(String key, String value) =>
      _method.invokeMethod('setString', {'key': key, 'value': value});

  @override
  Future<String> filesDir() async =>
      (await _method.invokeMethod<String>('filesDir'))!;
}
