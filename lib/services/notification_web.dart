// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

/// Muestra una notificación nativa del navegador. Devuelve `true` si se
/// mostró (pide permiso antes si hace falta).
Future<bool> showWebNotification(String title, String body) async {
  if (!html.Notification.supported) return false;
  if (html.Notification.permission == 'denied') return false;

  if (html.Notification.permission != 'granted') {
    final granted = await requestWebPermission();
    if (!granted) return false;
  }

  html.Notification(title, body: body);
  return true;
}

/// Pide al navegador el permiso de notificaciones.
Future<bool> requestWebPermission() async {
  if (!html.Notification.supported) return false;
  if (html.Notification.permission == 'granted') return true;
  if (html.Notification.permission == 'denied') return false;

  final permission = await html.Notification.requestPermission();
  return permission == 'granted';
}
