import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/utils/logger.dart';
import 'edge_tts_socket.dart';

/// Cliente de las voces neuronales de Microsoft Edge (gratis y sin API key).
///
/// Implementa el protocolo "Edge TTS" (WebSocket contra el servicio de
/// lectura en voz alta de Edge) con el DRM vigente `Sec-MS-GEC v2`.
///
/// Usa `web_socket_channel` a proposito: en el navegador usa el WebSocket
/// nativo (y por eso la voz funciona tambien en Web) y en movil/escritorio
/// usa el de `dart:io`. Asi hay un unico camino de codigo para todas las
/// plataformas.
///
/// Nota: el servicio de Edge no es una API oficial de Microsoft; si deja de
/// responder, la app sigue funcionando con el motor de voz del dispositivo
/// (ver `NeuralVoice`).
class EdgeTtsClient {
  const EdgeTtsClient._();

  static const String _token = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';
  static const String _gecVersion = '2-143.0.3650.96';
  static const String _copyright =
      'Copyright (C) Microsoft Corporation. All rights reserved.';
  static const int _winEpoch = 11644473600;

  /// Separador que marca el inicio del audio en cada frame binario.
  static const String _marcadorAudio = 'Path:audio\r\n';

  /// Constantes del checksum CS64.
  static const List<int> _swapPrimero = [0xEF0569FB, 0x76F50F34, 0xC3EFEA97];
  static const List<int> _swapSegundo = [0xC31713DB, 0x1881CE3C, 0x35BD1EC9];
  static const List<int> _mezclaPrimero = [
    0xCF98B111,
    0x87085B9F,
    0x12CEB96D,
    0x257E1D83,
  ];
  static const List<int> _mezclaSegundo = [
    0xA27416F5,
    0xD38396FF,
    0x7C932B89,
    0xBFA49F69,
  ];

  /// Lista de voces disponibles en el servicio (solo las de español).
  ///
  /// Se usa para elegir la mejor voz antes de sintetizar.
  static Future<List<String>> listarVocesEspanol() async {
    try {
      final respuesta = await http.get(
        Uri.parse(
          'https://speech.platform.bing.com/consumer/speech/synthesize/'
          'readaloud/voices/list?trustedclienttoken=$_token',
        ),
      );
      if (respuesta.statusCode != 200) return const [];

      final datos = jsonDecode(respuesta.body);
      if (datos is! List) return const [];

      return datos
          .whereType<Map>()
          .map((voz) => (voz['ShortName'] ?? '').toString())
          .where((nombre) => nombre.toLowerCase().startsWith('es-'))
          .toList();
    } catch (e) {
      logger.w('No se pudo listar las voces de Edge', error: e);
      return const [];
    }
  }

  /// Genera el audio MP3 de un texto con la voz neural indicada.
  ///
  /// [velocidad], [tono] y [volumen] ajustan la prosodia (valores SSML).
  static Future<Uint8List> sintetizar({
    required String texto,
    required String voz,
    String velocidad = '1',
    String tono = '+0Hz',
    String volumen = '100',
  }) async {
    final uri = Uri.parse(
      'wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/'
      'edge/v1?TrustedClientToken=$_token'
      '&Sec-MS-GEC=${await generarSecMsGec()}'
      '&Sec-MS-GEC-Version=$_gecVersion'
      '&ConnectionId=${_hexAleatorio(32)}',
    );

    final canal = conectarEdgeTts(uri);
    await canal.ready;

    // 1. Configuracion de la sintesis.
    canal.sink.add(
      'Content-Type:application/json; charset=utf-8\r\n'
      'Path:speech.config\r\n\r\n'
      '{"context":{"synthesis":{"audio":{"metadataoptions":{'
      '"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},'
      '"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}',
    );

    // 2. El texto a leer.
    final ssml = '<speak version="1.0" '
        'xmlns="http://www.w3.org/2001/10/synthesis" '
        'xmlns:mstts="https://www.w3.org/2001/mstts" xml:lang="es-MX">'
        '<voice name="$voz">'
        '<prosody pitch="$tono" rate="$velocidad" volume="$volumen">'
        '${_escapar(texto)}'
        '</prosody></voice></speak>';

    canal.sink.add(
      'X-RequestId:${_hexAleatorio(32)}\r\n'
      'Content-Type:application/ssml+xml\r\n'
      'Path:ssml\r\n\r\n'
      '$ssml',
    );

    // 3. Recogida del audio.
    final audio = BytesBuilder(copy: false);
    await for (final mensaje in canal.stream) {
      if (mensaje is Uint8List) {
        final inicio = _buscarMarcador(mensaje, _marcadorAudio);
        if (inicio < 0) continue;
        audio.add(mensaje.sublist(inicio + _marcadorAudio.length));
      } else if (mensaje.toString().contains('Path:turn.end')) {
        break;
      }
    }

    await canal.sink.close();
    return audio.takeBytes();
  }

  /// Token de autenticacion `Sec-MS-GEC` (version 2).
  ///
  /// Es un hash del instante actual (redondeado a 5 minutos) junto con el
  /// token publico de Edge: el servicio lo usa para validar que la peticion
  /// viene de un cliente real.
  static Future<String> generarSecMsGec({DateTime? ahora}) async {
    final instante = (ahora ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final ticks = instante + _winEpoch;
    final redondeado = ticks - (ticks % 300);
    final windowsTicks = redondeado * 10000000;
    return generarSecMsGecPara('$windowsTicks$_token');
  }

  /// Calcula el token a partir de la entrada ya formateada.
  ///
  /// Visible para test: con una entrada fija el resultado es siempre el
  /// mismo, asi que se puede comprobar contra el servicio de Edge.
  static String generarSecMsGecPara(String entrada) {
    final mensaje = utf8.encode('$_copyright$entrada');
    final digest = Uint8List.fromList(sha256.convert(mensaje).bytes);
    return '${_hexMayusculas(_cs64(mensaje, digest))}-${_hexMayusculas(digest)}';
  }

  /// Checksum CS64 de 8 bytes que acompaña al SHA-256 del token.
  static Uint8List _cs64(Uint8List mensaje, Uint8List digest) {
    final vista = ByteData.view(
      digest.buffer,
      digest.offsetInBytes,
      digest.lengthInBytes,
    );
    final clave1 = (vista.getUint32(0, Endian.little) | 1) & 0xFFFFFFFF;
    final clave2 = (vista.getUint32(4, Endian.little) | 1) & 0xFFFFFFFF;

    // El mensaje se lee como pares de palabras de 32 bits en little endian.
    final relleno = Uint8List((mensaje.length + 7) ~/ 8 * 8)
      ..setRange(0, mensaje.length, mensaje);
    final palabras = ByteData.view(relleno.buffer);

    var sumaSwap = 0;
    var ultimoSwap = 0;
    var mezcla = 0;
    var sumaMezcla = 0;

    for (var i = 0; i < relleno.length; i += 8) {
      final palabra1 = palabras.getUint32(i, Endian.little);
      final palabra2 = palabras.getUint32(i + 4, Endian.little);

      final primerSwap = _terminoSwap(palabra1, clave1, _swapPrimero);
      ultimoSwap = _terminoSwap(palabra2, clave2, _swapSegundo);
      sumaSwap = (sumaSwap + primerSwap + ultimoSwap) & 0xFFFFFFFF;

      mezcla = _mezclarMultiplicar((mezcla + palabra1) * clave1, _mezclaPrimero);
      sumaMezcla = (sumaMezcla + mezcla) & 0xFFFFFFFF;
      mezcla = _mezclarMultiplicar((mezcla + palabra2) * clave2, _mezclaSegundo);
      sumaMezcla = (sumaMezcla + mezcla) & 0xFFFFFFFF;
    }

    final salida = ByteData(8)
      ..setUint32(0, (ultimoSwap ^ mezcla) & 0xFFFFFFFF, Endian.little)
      ..setUint32(4, (sumaSwap ^ sumaMezcla) & 0xFFFFFFFF, Endian.little);
    return salida.buffer.asUint8List();
  }

  static int _terminoSwap(int palabra, int clave, List<int> constantes) {
    final suma =
        ((palabra * clave) +
                (_intercambiarMitades(palabra) * constantes[0])) &
            0xFFFFFFFF;
    final producto = (_intercambiarMitades(suma) * constantes[1]) & 0xFFFFFFFF;
    return ((_intercambiarMitades(producto) * constantes[2]) + producto) &
        0xFFFFFFFF;
  }

  static int _mezclarMultiplicar(int valor, List<int> constantes) {
    var resultado = valor & 0xFFFFFFFF;
    for (final constante in constantes) {
      resultado = (_intercambiarMitades(resultado) * constante) & 0xFFFFFFFF;
    }
    return resultado;
  }

  static int _intercambiarMitades(int valor) =>
      (((valor << 16) | (valor >> 16)) & 0xFFFFFFFF);

  static String _hexMayusculas(Uint8List bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();

  /// Busca un marcador dentro de los bytes y devuelve su posicion.
  static int _buscarMarcador(Uint8List datos, String marcador) {
    final firma = utf8.encode(marcador);
    if (firma.isEmpty || datos.length < firma.length) return -1;
    for (var i = 0; i <= datos.length - firma.length; i++) {
      var coincide = true;
      for (var j = 0; j < firma.length; j++) {
        if (datos[i + j] != firma[j]) {
          coincide = false;
          break;
        }
      }
      if (coincide) return i;
    }
    return -1;
  }

  /// Escapa los caracteres que romperian el XML del SSML.
  static String _escapar(String texto) => texto
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// Cadena hexadecimal aleatoria de [longitud] caracteres.
  static String _hexAleatorio(int longitud) {
    final aleatorio = Random.secure();
    return List.generate(
      longitud,
      (_) => aleatorio.nextInt(16).toRadixString(16),
    ).join();
  }
}
