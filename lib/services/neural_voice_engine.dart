import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../core/utils/logger.dart';
import 'edge_tts_client.dart';

/// Motor de voz neuronal de Microsoft Edge para web, movil y escritorio.
///
/// El audio se genera en el dispositivo (conexion directa con el servicio de
/// Edge) y se reproduce desde memoria, sin escribir archivos.
class NeuralVoiceEngine {
  /// Voces neuronales en español, de más natural a menos.
  ///
  /// Dalia (México) y Elvira (España) suenan muy humanas; Jenny (USA) es la
  /// reserva por si el servicio no ofrece las dos primeras.
  static const List<String> vocesEspanol = [
    'es-MX-DaliaNeural',
    'es-ES-ElviraNeural',
    'es-US-JennyNeural',
  ];

  /// Prosodia por defecto: un poco más pausada y con un toque de tono, que
  /// suena más natural que la velocidad por defecto.
  static const String velocidadPorDefecto = '0.92';
  static const String tonoPorDefecto = '+2Hz';
  static const String volumenPorDefecto = '100';

  /// Reproductor de audio. Se crea la primera vez que se usa para no
  /// levantar canales de plataforma al abrir la app.
  AudioPlayer? _player;

  AudioPlayer get _reproductor => _player ??= AudioPlayer();

  final ValueNotifier<bool> _hablando = ValueNotifier<bool>(false);
  StreamSubscription<void>? _suscripcionFin;

  bool get hayVozNeural => true;

  ValueListenable<bool> get hablando => _hablando;

  /// Genera el MP3 con la voz neural y lo reproduce.
  ///
  /// Si el texto está vacío no hace nada. Si ya sonaba, se detiene.
  Future<void> hablar(String texto) async {
    if (texto.trim().isEmpty) return;
    if (_hablando.value) {
      await detener();
      return;
    }

    _hablando.value = true;
    try {
      final voz = await _mejorVoz();
      final audio = await EdgeTtsClient.sintetizar(
        texto: texto,
        voz: voz,
        velocidad: velocidadPorDefecto,
        tono: tonoPorDefecto,
        volumen: volumenPorDefecto,
      );

      if (audio.isEmpty) {
        _hablando.value = false;
        return;
      }

      await _reproductor.play(
        BytesSource(audio, mimeType: 'audio/mpeg'),
      );
      _escucharFin();
    } catch (e) {
      logger.e('Error con la voz neuronal de Edge', error: e);
      _hablando.value = false;
    }
  }

  /// Detiene la reproducción.
  Future<void> detener() async {
    try {
      await _reproductor.stop();
    } catch (e) {
      logger.e('Error deteniendo la voz neuronal', error: e);
    }
    _hablando.value = false;
  }

  /// Libera el reproductor.
  void dispose() {
    _suscripcionFin?.cancel();
    _player?.dispose();
    _hablando.dispose();
  }

  /// Elige la mejor voz neural en español disponible.
  ///
  /// Se consultan las voces del servicio y se prefieren las de la lista
  /// [vocesEspanol]; si no hay ninguna disponible se usa la primera.
  Future<String> _mejorVoz() async {
    try {
      final voces = await EdgeTtsClient.listarVocesEspanol();
      return elegirVoz(voces);
    } catch (e) {
      logger.w('No se pudo elegir la voz de Edge', error: e);
    }
    return vocesEspanol.first;
  }

  /// Elige la mejor voz de una lista de voces.
  ///
  /// Prioriza [vocesEspanol] (las más naturales) y, si ninguna está
  /// disponible, escoge la primera en español por orden alfabético. Si no
  /// hay ninguna voz en español, se usa la de por defecto.
  static String elegirVoz(List<String> voces) {
    final enEspanol = voces
        .where((voz) => voz.toLowerCase().startsWith('es-'))
        .toList();

    for (final preferida in vocesEspanol) {
      if (enEspanol.contains(preferida)) return preferida;
    }
    if (enEspanol.isNotEmpty) return (enEspanol..sort()).first;
    return vocesEspanol.first;
  }

  /// Cuando termina el audio se actualiza el estado.
  void _escucharFin() {
    _suscripcionFin?.cancel();
    _suscripcionFin = _reproductor.onPlayerComplete.listen((_) {
      _hablando.value = false;
    });
  }
}
