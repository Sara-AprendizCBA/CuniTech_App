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

  /// Eventos criticos ya notificados recientemente (anti-spam / no duplicados).
  final Set<String> _notifiedEventIds = <String>{};

  /// Lista reactiva que la UI puede escuchar con `Obx`.
  final notificaciones = <Map<String, dynamic>>[].obs;

  bool get activo => _channel != null;

  Future<void> inicializar(String userId) async {
    if (_userId == userId && _channel != null) return;

    await _cerrarCanal();
    _userId = userId;

    await _cargarNotificacionesIniciales(userId);

    // Si el usuario cambio mientras se cargaba el historial, no suscribimos
    // un canal con el id anterior.
    if (_userId != userId) return;

    _channel = _supabase
        .channel('notificaciones_$userId')
        // Notificaciones internas (tabla `notificacion`).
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
        // BLOQUE 1: conejo -> Saludable => Enfermo / En Tratamiento.
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'conejo',
          callback: _onConejoCritico,
        )
        // BLOQUE 1: parto nuevo por parte de otro usuario.
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'reproduccion',
          callback: _onReproduccionParto,
        )
        // BLOQUE 1: parto nuevo (nacimiento) por parte de otro usuario.
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'births',
          callback: _onBirthParto,
        )
        .subscribe();
  }

  // ------- Bloque `notificacion` (existente) -------

  void _onNuevaNotificacion(PostgresChangePayload payload) {
    final nueva = payload.newRecord;
    final id = nueva['id_notificacion'];

    // Evita duplicados si el insert llega tambien por una recarga posterior.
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
        : 'Tienes una nueva notificaci\u00f3n';

    // Primero se intenta la notificacion nativa del sistema; si el permiso
    // esta denegado o algo falla, se recurre al Snackbar de la app.
    final rawId = notificacion['id_notificacion'];
    final id = rawId == null
        ? DateTime.now().millisecondsSinceEpoch & 0x7fffffff
        : rawId.toString().hashCode & 0x7fffffff;

    debugPrint(
      '[CuniTech][Notif] Evento realtime id=$rawId -> intento NOTIFICACION NATIVA (antes del fallback)',
    );

    NotificationService()
        .showNotification(id: id, title: 'Nueva Alerta', body: texto)
        .then((ok) {
          debugPrint(
            '[CuniTech][Notif] Resultado nativo: $ok -> fallback ${ok ? 'NO' : 'SI'}',
          );
          if (!ok) _snackbarFallback(texto);
        })
        .catchError((Object e) {
          debugPrint('[CuniTech][Notif] Excepcion en notificacion nativa: $e');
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

  // ------- BLOQUE 1 + 2: eventos criticos -------

  void _onConejoCritico(PostgresChangePayload payload) {
    final nuevo = payload.newRecord;
    final viejo = payload.oldRecord;
    final id = nuevo['id_conejo']?.toString() ?? viejo['id_conejo']?.toString();

    final oldEstado = _norm(viejo['estado']);
    final newEstado = _norm(nuevo['estado']);
    final key = 'conejo:${id ?? _norm(nuevo['chapeta'])}:salud-enfermo';

    // Recuperacion: limpiar para poder notificar si vuelve a enfermar.
    if (!_esEnfermo(newEstado)) {
      _notifiedEventIds.remove(key);
    }

    // Solo Saludable => Enfermo / En Tratamiento.
    // Si sigue Enfermo/En Tratamiento y solo cambio otro campo, ignorar.
    if (!_esSaludable(oldEstado)) return;
    if (!_esEnfermo(newEstado)) return;
    if (id == null && _norm(nuevo['chapeta']).isEmpty) return;

    // BLOQUE 2: no notificar el mismo evento dos veces.
    if (!_marcarNuevo(key)) return;

    final chapeta = nuevo['chapeta']?.toString() ?? 'Conejo $id';
    final estadoTxt = _norm(newEstado) == 'en tratamiento'
        ? 'En Tratamiento'
        : 'Enfermo';
    final titulo = _norm(newEstado) == 'en tratamiento'
        ? 'Conejo en tratamiento'
        : 'Conejo enfermo';
    final cuerpo = '$chapeta ahora est\u00e1 $estadoTxt';

    unawaited(_showNative(
      key: key,
      title: titulo,
      body: cuerpo,
      fallback: '$titulo: $cuerpo',
    ));
  }

  void _onReproduccionParto(PostgresChangePayload payload) {
    final r = payload.newRecord;
    if (!_esNuevoPartoReproduccion(r)) return;
    if (!_esOtroUsuario(r)) return; // parto nuevo por parte de OTRO usuario

    final id = r['id_reproduccion']?.toString();
    final reproKey = id ?? _norm(r['id_coneja']) + _norm(r['fecha_parto']);
    final key = 'parto:reproduccion:$reproKey';
    if (!_marcarNuevo(key)) return;

    final chapeta = r['chapeta']?.toString() ?? '';
    final cuerpo = chapeta.isEmpty
        ? 'Otro usuario registr\u00f3 un parto nuevo'
        : 'Otro usuario registr\u00f3 un parto nuevo ($chapeta)';

    unawaited(_showNative(
      key: key,
      title: 'Nuevo parto registrado',
      body: cuerpo,
      fallback: 'Nuevo parto registrado: $cuerpo',
    ));
  }

  void _onBirthParto(PostgresChangePayload payload) {
    final b = payload.newRecord;
    if (!_esOtroUsuario(b)) return; // por parte de OTRO usuario

    final reproId = b['reproduccion_id']?.toString();
    final birthId = b['id']?.toString();
    final key = reproId != null
        ? 'parto:reproduccion:$reproId'
        : 'parto:birth:${birthId ?? _norm(b['mother_id']) + _norm(b['birth_date'])}';
    if (!_marcarNuevo(key)) return;

    final liveKits = b['live_kits']?.toString() ?? b['litter_size']?.toString();
    final cuerpo = liveKits == null || liveKits.isEmpty
        ? 'Otro usuario registr\u00f3 un parto nuevo'
        : 'Otro usuario registr\u00f3 un parto nuevo ($liveKits vivos)';

    unawaited(_showNative(
      key: key,
      title: 'Nuevo parto registrado',
      body: cuerpo,
      fallback: 'Nuevo parto registrado: $cuerpo',
    ));
  }

  bool _esNuevoPartoReproduccion(Map<String, dynamic> r) {
    final estado = _norm(r['estado']);
    final fechaParto = r['fecha_parto']?.toString().trim();
    return (fechaParto != null && fechaParto.isNotEmpty) || estado == 'lactante';
  }

  bool _esOtroUsuario(Map<String, dynamic> r) {
    final current = _userId;
    if (current == null || current.isEmpty) return false;
    final owner = r['user_id']?.toString() ??
        r['id_usuario']?.toString() ??
        r['usuario_id']?.toString();
    if (owner == null || owner.isEmpty) return false; // no se sabe "otro"
    return owner != current;
  }

  bool _esSaludable(String estado) => _norm(estado) == 'saludable';

  bool _esEnfermo(String estado) {
    final e = _norm(estado);
    return e == 'enfermo' || e == 'en tratamiento';
  }

  static String _norm(dynamic v) => v?.toString().trim().toLowerCase() ?? '';

  /// BLOQUE 2: true si es nuevo; false si ya se notifico recientemente.
  bool _marcarNuevo(String key) {
    if (_notifiedEventIds.contains(key)) return false;
    _notifiedEventIds.add(key);
    return true;
  }

  Future<void> _showNative({
    required String key,
    required String title,
    required String body,
    required String fallback,
  }) async {
    try {
      final ok = await NotificationService().showNotification(
        id: key.hashCode & 0x7fffffff,
        title: title,
        body: body,
      );
      debugPrint('[CuniTech][Notif] evento=$key nativo=$ok');
      if (!ok) _snackbarFallback(fallback);
    } catch (e) {
      debugPrint('[CuniTech][Notif] excepcion evento=$key: $e');
      logger.e('No se pudo mostrar la alerta nativa', error: e);
      _snackbarFallback(fallback);
    }
  }

  /// Marca la notificacion como leida en Supabase y la quita de la lista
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
      debugPrint('[CuniTech][Notif] notificacion $id marcada como leida');
      return true;
    } catch (e) {
      logger.e('No se pudo marcar la notificacion como leida', error: e);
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

  /// Apaga el canal y limpia la lista cuando el usuario cierra sesion.
  Future<void> cerrarSesion() async {
    _userId = null;
    notificaciones.clear();
    _notifiedEventIds.clear();
    await _cerrarCanal();
  }

  @override
  void onClose() {
    _userId = null;
    unawaited(_cerrarCanal());
    notificaciones.clear();
    _notifiedEventIds.clear();
    super.onClose();
  }
}
