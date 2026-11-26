import 'package:flutter_test/flutter_test.dart';

import 'package:cunitech/services/edge_tts_client.dart';
import 'package:cunitech/services/neural_voice.dart';
import 'package:cunitech/services/neural_voice_engine.dart';

void main() {
  group('token de autenticacion de Edge (Sec-MS-GEC v2)', () {
    test('coincide con el token que genera el servicio de Edge', () {
      // Valor de referencia calculado con la implementacion oficial
      // (paquete npm `msedge-tts`) para la misma entrada.
      const entrada = '133000000000000006A5AA1D4EAFF4E9FB37E23D68491D6F4';
      const esperado =
          '26719FD76271E03B-05519AC1904AAFA44AD5025C7C91EFAE6F31CED2769CA8A210BF70F07FCA2712';

      expect(EdgeTtsClient.generarSecMsGecPara(entrada), esperado);
    });

    test('el token tiene el formato <checksum>-<sha256>', () async {
      final token = await EdgeTtsClient.generarSecMsGec();
      final partes = token.split('-');
      expect(partes.length, 2);
      expect(partes[0].length, 16, reason: 'checksum CS64 de 8 bytes');
      expect(partes[1].length, 64, reason: 'SHA-256 de 32 bytes');
      expect(token, matches(RegExp(r'^[0-9A-F]{16}-[0-9A-F]{64}$')));
    });

    test('el token cambia con el tiempo (ventana de 5 minutos)', () async {
      final ahora = DateTime.now();
      final t1 = await EdgeTtsClient.generarSecMsGec(ahora: ahora);
      final t2 = await EdgeTtsClient.generarSecMsGec(
        ahora: ahora.add(const Duration(minutes: 5)),
      );
      expect(t1, isNot(t2));
    });
  });

  group('eleccion de la voz neural', () {
    test('el motor neuronal esta disponible', () {
      expect(NeuralVoice.instance.hayVozNeural, isTrue);
    });

    test('elige la voz preferida en espanol', () {
      expect(
        NeuralVoiceEngine.elegirVoz([
          'en-US-JennyNeural',
          'es-ES-ElviraNeural',
          'es-MX-DaliaNeural',
        ]),
        'es-MX-DaliaNeural',
      );
    });

    test('si no hay la preferida, usa la que haya en espanol', () {
      expect(
        NeuralVoiceEngine.elegirVoz([
          'es-AR-ElenaNeural',
          'es-CL-CamilaNeural',
        ]),
        'es-AR-ElenaNeural',
      );
    });

    test('si no hay ninguna en espanol, usa la de por defecto', () {
      expect(
        NeuralVoiceEngine.elegirVoz(['en-US-JennyNeural', 'fr-FR-DeniseNeural']),
        NeuralVoiceEngine.vocesEspanol.first,
      );
    });

    test('las voces por defecto son neurales de Microsoft Edge', () {
      for (final voz in NeuralVoiceEngine.vocesEspanol) {
        expect(voz.startsWith('es-'), isTrue);
        expect(voz.endsWith('Neural'), isTrue);
      }
    });
  });
}
