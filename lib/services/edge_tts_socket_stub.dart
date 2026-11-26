import 'package:web_socket_channel/web_socket_channel.dart';

/// Abre el WebSocket con las cabeceras que exige el servicio de Edge.
///
/// En movil y escritorio se puede enviar el `User-Agent` de Edge (obligatorio:
/// el servicio rechaza cualquier otro navegador). En Web el navegador pone el
/// suyo y no se puede cambiar, asi que se conecta tal cual.
WebSocketChannel conectarEdgeTts(Uri uri) => WebSocketChannel.connect(uri);
