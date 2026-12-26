import 'dart:async';

import 'package:web/web.dart' as web;

/// Three short beeps. Browsers allow sound only after the person has clicked
/// somewhere on the page, which signing in already is.
void playAlertTone() {
  try {
    final audio = web.AudioContext();
    final volume = audio.createGain()..gain.value = 0.2;
    volume.connect(audio.destination);
    for (final (delay, pitch) in const [(0.0, 880), (0.25, 660), (0.5, 880)]) {
      final beep = audio.createOscillator()..frequency.value = pitch;
      beep.connect(volume);
      beep.start(audio.currentTime + delay);
      beep.stop(audio.currentTime + delay + 0.2);
    }
    Timer(const Duration(seconds: 2), () => audio.close());
  } catch (_) {
    // Sound is an extra. The pop-up is what has to appear.
  }
}
