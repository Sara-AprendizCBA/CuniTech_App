import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'notification_stub.dart'
    if (dart.library.html) 'notification_web.dart';

/// Notificaciones nativas del sistema operativo (Android, Windows y Web).
///
/// * Android: usa `flutter_local_notifications` + permiso `POST_NOTIFICATIONS`.
/// * Windows: registra el AppUserModelID mediante `WindowsInitializationSettings`.
/// * Web: usa la API `Notification` del navegador (ver [notification_web.dart]).
///
/// El permiso se solicita en [init] y su resultado queda en [permissionGranted].
class NotificationService {
  static const String _dbg = '[CuniTech][Notif]';

  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();

  final List<Timer> _webTimers = [];

  bool _initialized = false;

  /// `true` cuando el sistema permite mostrar notificaciones.
  bool permissionGranted = false;

  bool get initialized => _initialized;

  Future<void> init() async {
    if (_initialized) return;

    if (kIsWeb) {
      // En web no hay inicializaci\u00f3n nativa: el permiso se pide bajo demanda
      // (los navegadores solo aceptan el di\u00e1logo tras un gesto del usuario).
      _initialized = true;
      permissionGranted = true;
      debugPrint('$_dbg init: modo web, el permiso se pide bajo demanda');
      return;
    }

    tz.initializeTimeZones();

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@drawable/ic_notification');

    const DarwinInitializationSettings iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    // Windows: registrar el AppUserModelID tal como indica el paquete.
    const WindowsInitializationSettings windowsSettings =
        WindowsInitializationSettings(
      appName: 'CUNITECH',
      appUserModelId: 'com.example.cunitech',
      guid: 'c1c2b0a4-4a4c-4f9b-8b1c-2f5f3f7a1e01',
    );

    const InitializationSettings initializationSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
      windows: windowsSettings,
    );

    bool? ok;
    try {
      ok = await flutterLocalNotificationsPlugin.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse details) {
          debugPrint('$_dbg Notificaci\u00f3n tocada: ${details.payload}');
        },
      );
    } catch (e) {
      // _initialized queda en false: se reintentar\u00e1 en el pr\u00f3ximo evento.
      debugPrint('$_dbg init ERROR en initialize(): $e');
      return;
    }

    debugPrint(
      '$_dbg init: initialize() => $ok (plataforma: ${defaultTargetPlatform.name})',
    );

    if (ok == false) {
      debugPrint('$_dbg init: el plugin nativo NO qued\u00f3 listo, se reintentar\u00e1');
      return;
    }

    _initialized = true;
    await requestPermission();
  }

  /// Pide el permiso de notificaciones y actualiza [permissionGranted].
  ///
  /// Devuelve `true` si el sistema permite mostrar notificaciones.
  Future<bool> requestPermission() async {
    if (kIsWeb) {
      permissionGranted = await requestWebPermission();
      debugPrint('$_dbg Permiso nativo otorgado: $permissionGranted (web)');
      return permissionGranted;
    }

    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final status = await Permission.notification.request();
        permissionGranted = status.isGranted;
      } catch (e) {
        // Respaldo: API nativa del propio plugin (Android 13+).
        debugPrint('$_dbg permission_handler no respondi\u00f3, usando el plugin: $e');
        final androidPlugin = flutterLocalNotificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        permissionGranted =
            await androidPlugin?.requestNotificationsPermission() ?? false;
      }
      debugPrint(
        '$_dbg Permiso nativo otorgado: $permissionGranted (plataforma: ${defaultTargetPlatform.name})',
      );
      return permissionGranted;
    }

    // Windows / Linux / macOS: no existen di\u00e1logos de permiso en tiempo de
    // ejecuci\u00f3n, el sistema muestra las notificaciones directamente.
    permissionGranted = true;
    debugPrint(
      '$_dbg Permiso nativo otorgado: $permissionGranted (plataforma: ${defaultTargetPlatform.name})',
    );
    return true;
  }

  /// Muestra una notificaci\u00f3n inmediata. Devuelve `true` si se envi\u00f3.
  Future<bool> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    debugPrint(
      '$_dbg showNotification #$id "$title" — initialized: $_initialized | permiso: $permissionGranted',
    );

    if (!_initialized) await init();

    if (kIsWeb) {
      final ok = await showWebNotification(title, body);
      debugPrint('$_dbg showNotification [web Notification API] => $ok');
      permissionGranted = ok;
      return ok;
    }

    if (!permissionGranted) {
      debugPrint(
        '$_dbg showNotification #$id CANCELADO — Permiso nativo otorgado: false',
      );
      return false;
    }

    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      'cunitech_channel',
      'CUNITECH Alertas',
      importance: Importance.high,
      priority: Priority.high,
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails();

    // Ruta Windows expl\u00edcita: sin esto el plugin recibe details nulos.
    const WindowsNotificationDetails windowsDetails =
        WindowsNotificationDetails();

    const NotificationDetails details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      windows: windowsDetails,
    );

    try {
      await flutterLocalNotificationsPlugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
      debugPrint(
        '$_dbg showNotification #$id enviada OK (${defaultTargetPlatform.name})',
      );
      return true;
    } catch (e) {
      debugPrint('$_dbg showNotification #$id ERROR: $e');
      return false;
    }
  }

  Future<void> programarNotificacion(
    DateTime fecha,
    String titulo,
    String cuerpo,
  ) async {
    if (fecha.isBefore(DateTime.now())) return;

    await scheduleNotification(
      id: _notificationId(titulo, cuerpo),
      title: titulo,
      body: cuerpo,
      scheduledDate: fecha,
    );
  }

  /// Programa una notificaci\u00f3n futura. Devuelve `true` si se program\u00f3.
  Future<bool> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
    AndroidScheduleMode androidScheduleMode = AndroidScheduleMode.inexactAllowWhileIdle,
  }) async {
    final delay = scheduledDate.difference(DateTime.now());
    if (delay.isNegative) return false;

    if (kIsWeb) {
      _webTimers.add(
        Timer(delay, () => unawaited(showWebNotification(title, body))),
      );
      return true;
    }

    if (!_initialized) await init();
    if (!permissionGranted) return false;

    if (androidScheduleMode == AndroidScheduleMode.exactAllowWhileIdle) {
      await _requestExactAlarmPermission();
    }

    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      'cunitech_channel',
      'CUNITECH Alertas',
      importance: Importance.high,
      priority: Priority.high,
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails();

    const NotificationDetails details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    try {
      await flutterLocalNotificationsPlugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.from(scheduledDate, tz.local),
        notificationDetails: details,
        androidScheduleMode: androidScheduleMode,
      );
      return true;
    } catch (e) {
      debugPrint('No se pudo programar la notificaci\u00f3n: $e');
      return false;
    }
  }

  /// Programa notificaciones para parttos y palpaciones proximas.
  ///
  /// Consulta `conejo` buscando conejas `Gestante` (por `estado` o por
  /// `reproductive_status`). Si faltan exactamente 1 o 2 dias para
  /// `expected_birth_date` (parto) o `palpation_date` (palpacion), programa
  /// una notificacion. Cancela las anteriores y usa IDs unicos por conejo
  /// para no duplicar al reabrir la app.
  Future<void> programarAlertasPendientes() async {
    final supabase = Supabase.instance.client;
    if (supabase.auth.currentUser == null) return;

    try {
      // Evitar duplicados: limpiar lo programado antes.
      await cancelAll();

      final rows = await supabase
          .from('conejo')
          .select(
            'id_conejo, chapeta, estado, reproductive_status, '
            'expected_birth_date, palpation_date',
          )
          .not('estado', 'eq', 'Muerto');

      final hoy = _dateOnly(DateTime.now());

      for (final raw in (rows as List).cast<Map<String, dynamic>>()) {
        if (!_esGestante(raw)) continue;

        final chapeta = raw['chapeta']?.toString().trim();
        final chapetaVisible = (chapeta == null || chapeta.isEmpty) ? 'Sin ID' : chapeta;
        final idConejo = raw['id_conejo'];
        final parto = _parseDate(raw['expected_birth_date']);
        final palpacion = _parseDate(raw['palpation_date']);

        await _programarSiProximo(
          idConejo: idConejo,
          chapeta: chapetaVisible,
          fecha: parto,
          hoy: hoy,
          kind: 'parto',
          titulo: 'Parto Pr\u00f3ximo',
          accion: 'parto',
        );
        await _programarSiProximo(
          idConejo: idConejo,
          chapeta: chapetaVisible,
          fecha: palpacion,
          hoy: hoy,
          kind: 'palpacion',
          titulo: 'Palpaci\u00f3n Pr\u00f3xima',
          accion: 'palpaci\u00f3n',
        );
      }
    } catch (e) {
      debugPrint('programarAlertasPendientes ERROR: ${e.toString()}');
    }
  }

  bool _esGestante(Map<String, dynamic> raw) {
    final estado = raw['estado']?.toString().trim().toLowerCase();
    final repro = raw['reproductive_status']?.toString().trim().toLowerCase();
    if (estado == 'muerto') return false;
    return estado == 'gestante' || repro == 'gestante';
  }

  Future<void> _programarSiProximo({
    required dynamic idConejo,
    required String chapeta,
    required DateTime? fecha,
    required DateTime hoy,
    required String kind,
    required String titulo,
    required String accion,
  }) async {
    if (fecha == null) return;

    final eventDate = _dateOnly(fecha);
    final dias = eventDate.difference(hoy).inDays;
    if (dias != 1 && dias != 2) return;

    // Hora exacta de la notificacion (zonedSchedule, incluso con la app cerrada).
    const hora = 8; // 8:00 AM
    final now = DateTime.now();
    final DateTime scheduledDate;
    if (dias == 2) {
      // Faltan 2 dias -> sonar manana a las 8:00 AM (1 dia antes del evento).
      final manana = hoy.add(const Duration(days: 1));
      scheduledDate = DateTime(manana.year, manana.month, manana.day, hora);
    } else {
      // Falta 1 dia -> sonar hoy a las 8:00 AM; si ya paso, de inmediato.
      final hoy8 = DateTime(hoy.year, hoy.month, hoy.day, hora);
      scheduledDate = now.isBefore(hoy8)
          ? hoy8
          : now.add(const Duration(seconds: 1));
    }

    final cuerpo = 'La coneja $chapeta tiene $accion en $dias d\u00edas';
    await scheduleNotification(
      id: _alertaId(idConejo, chapeta, kind, dias),
      title: titulo,
      body: cuerpo,
      scheduledDate: scheduledDate,
    );
  }

  int _alertaId(dynamic idConejo, String chapeta, String kind, int dias) {
    final base = idConejo?.toString() ?? chapeta;
    final kindSalt = kind == 'parto' ? 0 : 1;
    var hash = 17;
    for (final code in '$base|$kind|$dias'.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return (hash + kindSalt) & 0x7fffffff;
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTime? _parseDate(dynamic v) =>
      v == null ? null : DateTime.tryParse(v.toString())?.toLocal();



  Future<void> _requestExactAlarmPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final android = flutterLocalNotificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestExactAlarmsPermission();
    } catch (e) {
      debugPrint('No se pudo solicitar permiso de alarma exacta: $e');
    }
  }

  Future<void> cancelAll() async {
    if (kIsWeb) {
      for (final timer in _webTimers) {
        timer.cancel();
      }
      _webTimers.clear();
      return;
    }

    await flutterLocalNotificationsPlugin.cancelAll();
  }

  int _notificationId(String title, String body) {
    var hash = 17;
    for (final code in '$title|$body'.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return hash;
  }
}
