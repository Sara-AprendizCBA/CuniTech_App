import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/utils/logger.dart';
import 'notification_service.dart';

/// Escucha en tiempo real la tabla `notificacion` de Supabase y mantiene
/// una lista reactiva con las alertas del usuario autenticado.
///
/// Nota: el proyecto ya tiene un [NotificationService] para notificaciones
/// locales del sistema operativo. Este servicio es independiente para no
/// romper esa funcionalidad.
class RealtimeNotificationService extends GetxService {
  final SupabaseClient _supabase = Supabase.instance.client;

  RealtimeChannel? _channel;
  String? _userId;

  /// Lista reactiva que la UI puede escuchar con `Obx`.
  final notificaciones = <Map<String, dynamic>>[].obs;

  bool get activo => _channel != null;

  Future<void> inicializar(String userId) async {
    if (_userId == userId && _channel != null) return;

    await _cerrarCanal();
    _userId = userId;

    await _cargarNotificacionesIniciales(userId);

    // Si el usuario cambió mientras se cargaba el historial, no suscribimos
    // un canal con el id anterior.
    if (_userId != userId) return;

    _channel = _supabase
        .channel('notificaciones_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notificacion',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id_usuario',
            value: userId,
          ),
          callback: _onNuevaNotificacion,
        )
        .subscribe();
  }

  void _onNuevaNotificacion(PostgresChangePayload payload) {
    final nueva = payload.newRecord;
    final id = nueva['id_notificacion'];

    // Evita duplicados si el insert llega también por una recarga posterior.
    if (id != null && notificaciones.any((n) => n['id_notificacion'] == id)) {
      return;
    }

    notificaciones.insert(0, nueva);
    _mostrarSnackbar(nueva);
  }

  void _mostrarSnackbar(Map<String, dynamic> notificacion) {
    final mensaje = (notificacion['mensaje'] as String?)?.trim();
    final texto = mensaje != null && mensaje.isNotEmpty
        ? mensaje
        : 'Tienes una nueva notificación';

    // Primero se intenta la notificación nativa del sistema; si el permiso
    // está denegado o algo falla, se recurre al Snackbar de la app.
    final rawId = notificacion['id_notificacion'];
    final id = rawId == null
        ? DateTime.now().millisecondsSinceEpoch & 0x7fffffff
        : rawId.toString().hashCode & 0x7fffffff;

    debugPrint(
      '[CuniTech][Notif] Evento realtime id=$rawId → intento NOTIFICACIÓN NATIVA (antes del fallback)',
    );

    NotificationService()
        .showNotification(id: id, title: 'Nueva Alerta', body: texto)
        .then((ok) {
          debugPrint(
            '[CuniTech][Notif] Resultado nativo: $ok → fallback ${ok ? 'NO' : 'SÍ'}',
          );
          if (!ok) _snackbarFallback(texto);
        })
        .catchError((Object e) {
          debugPrint('[CuniTech][Notif] Excepción en notificación nativa: $e');
          logger.e('No se pudo mostrar la alerta nativa', error: e);
          _snackbarFallback(texto);
        });
  }

  void _snackbarFallback(String texto) {
    try {
      Get.snackbar(
        'Nueva Alerta',
        texto,
        snackPosition: SnackPosition.TOP,
        duration: const Duration(seconds: 5),
      );
    } catch (e) {
      logger.e('No se pudo mostrar la alerta flotante', error: e);
    }
  }

  /// Marca la notificación como leída en Supabase y la quita de la lista
  /// local (el badge se recalcula solo al removerla de [notificaciones]).
  Future<bool> marcarComoLeida(Map<String, dynamic> notificacion) async {
    final id = notificacion['id_notificacion'];

    // Cambio optimista: desaparece del panel y el badge descuenta de inmediato.
    final idx = notificaciones.indexWhere((n) => n['id_notificacion'] == id);
    if (idx >= 0) {
      notificaciones.removeAt(idx);
    }

    if (id == null) return true;

    try {
      await _supabase
          .from('notificacion')
          .update({'leida': true})
          .eq('id_notificacion', id);
      debugPrint('[CuniTech][Notif] notificación $id marcada como leída');
      return true;
    } catch (e) {
      logger.e('No se pudo marcar la notificación como leída', error: e);
      return false;
    }
  }

  Future<void> _cargarNotificacionesIniciales(String userId) async {
    try {
      final response = await _supabase
          .from('notificacion')
          .select()
          .eq('id_usuario', userId)
          .order('fecha_notificacion', ascending: false)
          .limit(50);

      notificaciones.assignAll(response);
    } catch (e) {
      logger.e('Error cargando notificaciones', error: e);
    }
  }

  Future<void> _cerrarCanal() async {
    final channel = _channel;
    _channel = null;

    if (channel != null) {
      await _supabase.removeChannel(channel);
    }
  }

  /// Apaga el canal y limpia la lista cuando el usuario cierra sesión.
  Future<void> cerrarSesion() async {
    _userId = null;
    notificaciones.clear();
    await _cerrarCanal();
  }

  @override
  void onClose() {
    _userId = null;
    unawaited(_cerrarCanal());
    notificaciones.clear();
    super.onClose();
  }
}
