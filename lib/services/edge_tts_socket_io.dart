import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// User-Agent de Edge: el servicio de lectura en voz alta de Microsoft solo
/// acepta conexiones que se identifiquen como Edge (con el token `Edg/`).
const String _userAgentEdge =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0';

/// Abre el WebSocket con las cabeceras que exige el servicio de Edge.
///
/// El `HttpClient` va sin User-Agent propio: si no, `dart:io` añade su
/// "Dart/x.y (dart:io)" delante del de Edge y el servicio ya no nos reconoce.
WebSocketChannel conectarEdgeTts(Uri uri) {
  final httpClient = HttpClient()..userAgent = null;
  return IOWebSocketChannel.connect(
    uri,
    headers: <String, dynamic>{'User-Agent': _userAgentEdge},
    customClient: httpClient,
  );
}
