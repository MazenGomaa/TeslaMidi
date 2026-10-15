/// Live MIDI byte stream → messages (M3: USB and Bluetooth LE input). Handles
/// running status, real-time bytes inside messages, and skips SysEx. Pure
/// Dart; Android delivers the bytes (BLE MIDI already decoded by the OS).
library;

sealed class LiveMidiMessage {
  final int channel; // 0-based
  const LiveMidiMessage(this.channel);
}

class LiveNoteOn extends LiveMidiMessage {
  final int note;
  final int velocity; // 1..127
  const LiveNoteOn(super.channel, this.note, this.velocity);
}

class LiveNoteOff extends LiveMidiMessage {
  final int note;
  const LiveNoteOff(super.channel, this.note);
}

class LiveControl extends LiveMidiMessage {
  final int controller;
  final int value;
  const LiveControl(super.channel, this.controller, this.value);
}

class LivePitchBend extends LiveMidiMessage {
  final int value; // −8192..8191
  const LivePitchBend(super.channel, this.value);
}

/// Feed bytes as they arrive; complete messages come out in order.
class MidiStreamParser {
  int? _status; // running status (channel messages only)
  final List<int> _data = [];
  bool _inSysex = false;

  static int _dataLength(int status) => switch (status & 0xF0) {
    0xC0 || 0xD0 => 1,
    _ => 2,
  };

  List<LiveMidiMessage> add(List<int> bytes) {
    final out = <LiveMidiMessage>[];
    for (final raw in bytes) {
      final b = raw & 0xFF;
      if (b >= 0xF8) continue; // real-time: clock, start, active sensing…
      if (b == 0xF0) {
        _inSysex = true;
        _status = null;
        _data.clear();
        continue;
      }
      if (b == 0xF7) {
        _inSysex = false;
        continue;
      }
      if (_inSysex) {
        if (b < 0x80) continue;
        _inSysex = false; // a status byte ends a broken SysEx
      }
      if (b >= 0xF0) {
        // System common: cancels running status; its data is ignored.
        _status = null;
        _data.clear();
        continue;
      }
      if (b >= 0x80) {
        _status = b;
        _data.clear();
        continue;
      }
      final status = _status;
      if (status == null) continue; // data with no status: ignore
      _data.add(b);
      if (_data.length < _dataLength(status)) continue;
      final ch = status & 0x0F;
      final d1 = _data[0], d2 = _data.length > 1 ? _data[1] : 0;
      _data.clear();
      switch (status & 0xF0) {
        case 0x90:
          out.add(d2 == 0 ? LiveNoteOff(ch, d1) : LiveNoteOn(ch, d1, d2));
        case 0x80:
          out.add(LiveNoteOff(ch, d1));
        case 0xB0:
          out.add(LiveControl(ch, d1, d2));
        case 0xE0:
          out.add(LivePitchBend(ch, ((d2 << 7) | d1) - 8192));
        default:
          break; // aftertouch, program change: not used
      }
    }
    return out;
  }
}
