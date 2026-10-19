import 'dart:io';

/// Runs file writes one after another (review M8): two writes that share a
/// temp file never overlap, so the rename never finds it gone. A write
/// error never escapes: it is reported as false.
class SerialWriter {
  Future<bool> _last = Future.value(true);
  Future<bool>? _queued;

  /// Runs [write] after every earlier one.
  Future<bool> run(Future<void> Function() write) =>
      _last = _last.then((_) => _guard(write));

  /// Like [run], but while a write is still waiting to start, later calls
  /// join it instead of queueing another: [write] reads the newest state
  /// when it runs (slider drags rewrite the file once, not once per step).
  Future<bool> coalesce(Future<void> Function() write) {
    final q = _queued;
    if (q != null) return q;
    late final Future<bool> f;
    f = _last.then((_) {
      if (identical(_queued, f)) _queued = null;
      return _guard(write);
    });
    _queued = f;
    return _last = f;
  }

  static Future<bool> _guard(Future<void> Function() write) async {
    try {
      await write();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

/// Writes [text] to [file] atomically: a temp file, then a rename.
Future<void> writeAtomic(File file, String text) async {
  await file.parent.create(recursive: true);
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(file.path);
}
