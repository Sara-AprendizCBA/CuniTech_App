import 'package:flutter/foundation.dart';

import 'neural_voice_engine.dart';

/// Voz neuronal de Microsoft Edge (gratis y sin API key) para CUNITECH Insight.
///
/// Habla directamente desde el dispositivo con el servicio de Edge, asi que
/// suena igual de natural en web, en Android y en iOS.
///
/// Si el servicio no esta disponible (sin conexion o Microsoft cambia el
/// protocolo), la app recurre al motor de voz del dispositivo, de modo que la
/// lectura nunca deja de funcionar.
class NeuralVoice {
  static final NeuralVoice instance = NeuralVoice._();

  NeuralVoice._();

  /// Motor de voz de la plataforma actual.
  final NeuralVoiceEngine _motor = NeuralVoiceEngine();

  /// `true` si hay voz neuronal disponible.
  bool get hayVozNeural => _motor.hayVozNeural;

  /// `true` mientras se esta leyendo en voz alta.
  ValueListenable<bool> get hablando => _motor.hablando;

  /// Lee un texto en voz alta (neuronal si se puede, del sistema si no).
  Future<void> hablar(String texto) => _motor.hablar(texto);

  /// Detiene la lectura en voz alta.
  Future<void> detener() => _motor.detener();
}
