import 'dart:js_interop';

import 'package:web/web.dart' as web;

web.AudioContext? _audioCtx;

/// Plays a short Web Audio synthesized warning tone in Chrome / Edge.
Future<void> playPlatformAlarmBeep({required bool isHigh}) async {
  try {
    _audioCtx ??= web.AudioContext();
    final ctx = _audioCtx!;
    if (ctx.state == 'suspended') {
      await ctx.resume().toDart;
    }

    final osc = ctx.createOscillator();
    final gain = ctx.createGain();
    osc.type = 'sine';
    osc.frequency.value = isHigh ? 880.0 : 520.0;

    final now = ctx.currentTime;
    gain.gain.setValueAtTime(0.001, now);
    gain.gain.exponentialRampToValueAtTime(0.18, now + 0.03);
    gain.gain.exponentialRampToValueAtTime(0.001, now + 0.35);

    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start(now);
    osc.stop(now + 0.36);
  } catch (_) {
    // Autoplay/audio restrictions degrade silently; visual alerts remain visible.
  }
}

/// Stops Web Audio playback cleanly (short tones stop automatically).
Future<void> stopPlatformAlarmBeep() async {}
