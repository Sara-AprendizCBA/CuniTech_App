// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'package:flutter/foundation.dart';

/// Muestra una notificación nativa del navegador. Devuelve `true` si se
/// mostró (pide permiso antes si hace falta).
Future<bool> showWebNotification(String title, String body) async {
  if (!html.Notification.supported) return false;

  // Depuracion: ver que permiso devuelve el navegador.
  debugPrint('Permiso web actual: ${html.Notification.permission}');

  if (html.Notification.permission != 'granted') {
    final granted = await requestWebPermission();
    if (!granted) return false;
  }

  // Depuracion: confirmar que se intenta lanzar la notificacion.
  debugPrint('Lanzando notificación web: $title');
  try {
    html.Notification(title, body: body);
  } catch (e) {
    debugPrint('Error lanzando notificación web: ${e.toString()}');
    return false;
  }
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
