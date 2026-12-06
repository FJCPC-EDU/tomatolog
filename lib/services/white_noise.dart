import 'dart:math' as math;
import 'dart:typed_data';

/// Synthesized white noise, so no audio asset has to be shipped.
///
/// A 2 second mono 22.05 kHz 16-bit buffer loops without an audible seam
/// because the noise is random: the loop point carries no tonal content.
Uint8List whiteNoiseWav({int seconds = 2, int sampleRate = 22050}) {
  final samples = seconds * sampleRate;
  final data = ByteData(44 + samples * 2);

  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + samples * 2, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);

  final random = math.Random(20240508);
  // One-pole low pass keeps it a soft hiss instead of an aggressive static.
  var previous = 0.0;
  for (var i = 0; i < samples; i++) {
    final raw = random.nextDouble() * 2 - 1;
    previous = previous * 0.55 + raw * 0.45;
    data.setInt16(44 + i * 2, (previous * 26000).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}
