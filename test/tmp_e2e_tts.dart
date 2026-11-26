import 'dart:io';

import 'package:cunitech/services/edge_tts_client.dart';

Future<void> main() async {
  try {
    final voces = await EdgeTtsClient.listarVocesEspanol();
    stdout.writeln('Voces en espanol: ${voces.length}');
    stdout.writeln('Primeras: ${voces.take(5).join(", ")}');

    final audio = await EdgeTtsClient.sintetizar(
      texto: 'Hola, soy CUNITECH Insight. Todo va bien en el criadero.',
      voz: 'es-MX-DaliaNeural',
    );

    stdout.writeln('MP3 generado: ${audio.length} bytes');
    stdout.writeln(
      'Cabecera: ${audio.take(3).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}',
    );
    await File('salida_prueba.mp3').writeAsBytes(audio);
    stdout.writeln('Guardado en salida_prueba.mp3');
  } catch (e, st) {
    stdout.writeln('ERROR: $e');
    stdout.writeln(st.toString().split('\n').take(6).join('\n'));
  }
}
