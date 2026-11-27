import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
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
      // En web no hay inicialización nativa: el permiso se pide bajo demanda
      // (los navegadores solo aceptan el diálogo tras un gesto del usuario).
      _initialized = true;
      permissionGranted = true;
      return;
    }

    tz.initializeTimeZones();

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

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

    try {
      await flutterLocalNotificationsPlugin.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse details) {
          debugPrint('Notificación tocada: ${details.payload}');
        },
      );
      _initialized = true;
    } catch (e) {
      debugPrint('Error inicializando notificaciones: $e');
      return;
    }

    await requestPermission();
  }

  /// Pide el permiso de notificaciones y actualiza [permissionGranted].
  ///
  /// Devuelve `true` si el sistema permite mostrar notificaciones.
  Future<bool> requestPermission() async {
    if (kIsWeb) {
      permissionGranted = await requestWebPermission();
      return permissionGranted;
    }

    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final status = await Permission.notification.request();
        permissionGranted = status.isGranted;
        return permissionGranted;
      } catch (e) {
        // Respaldo: API nativa del propio plugin (Android 13+).
        debugPrint('permission_handler no respondió, usando el plugin: $e');
        final androidPlugin = flutterLocalNotificationsPlugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        permissionGranted =
            await androidPlugin?.requestNotificationsPermission() ?? false;
        return permissionGranted;
      }
    }

    // Windows / Linux / macOS: no existen diálogos de permiso en tiempo de
    // ejecución, el sistema muestra las notificaciones directamente.
    permissionGranted = true;
    return true;
  }

  /// Muestra una notificación inmediata. Devuelve `true` si se envió.
  Future<bool> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (!_initialized) await init();

    if (kIsWeb) {
      permissionGranted = await showWebNotification(title, body);
      return permissionGranted;
    }

    if (!permissionGranted) return false;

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
      await flutterLocalNotificationsPlugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
      return true;
    } catch (e) {
      debugPrint('No se pudo mostrar la notificación: $e');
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

  /// Programa una notificación futura. Devuelve `true` si se programó.
  Future<bool> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDate,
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
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return true;
    } catch (e) {
      debugPrint('No se pudo programar la notificación: $e');
      return false;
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
