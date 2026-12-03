import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../domain/scheduled_reminder.dart';

enum NotificationPermission { granted, denied, notDetermined, unsupported }

/// One notification to show: already formatted text.
final class NotificationContent {
  const NotificationContent({
    required this.reminder,
    required this.title,
    required this.body,
  });

  final ScheduledReminder reminder;
  final String title;
  final String body;
}

/// Platform notifications. Android and Windows schedule with the OS so
/// reminders fire while the app is closed; browsers cannot schedule, so the
/// web build shows reminders while a tab is open (see ReminderController).
abstract class NotificationService {
  /// The OS delivers scheduled notifications (Android, Windows).
  bool get canSchedule;

  /// Any notifications at all on this platform.
  bool get isSupported;

  Future<void> initialize();
  Future<NotificationPermission> permission();
  Future<NotificationPermission> requestPermission();

  /// Replaces all scheduled notifications with [items].
  Future<void> replaceAll(List<NotificationContent> items);

  Future<void> showNow(NotificationContent item);
}

/// No notifications (unsupported platforms, tests).
class NoNotifications implements NotificationService {
  const NoNotifications();

  @override
  bool get canSchedule => false;
  @override
  bool get isSupported => false;
  @override
  Future<void> initialize() async {}
  @override
  Future<NotificationPermission> permission() async =>
      NotificationPermission.unsupported;
  @override
  Future<NotificationPermission> requestPermission() async =>
      NotificationPermission.unsupported;
  @override
  Future<void> replaceAll(List<NotificationContent> items) async {}
  @override
  Future<void> showNow(NotificationContent item) async {}
}

/// `flutter_local_notifications` implementation.
class LocalNotificationService implements NotificationService {
  LocalNotificationService({required this.channelName});

  /// Android channel name shown in system settings.
  final String channelName;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _exact = false;

  static const _channelId = 'event_reminders';

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  bool get canSchedule => _android || _windows;

  @override
  bool get isSupported => canSchedule || kIsWeb;

  @override
  Future<void> initialize() async {
    if (_initialized || !isSupported) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'WCalendar',
          appUserModelId: 'Wikaar.WCalendar',
          guid: '797fec87-a091-45bb-9e77-2d18859fb698',
        ),
      ),
    );
    _initialized = true;
    if (_android) {
      _exact = await _androidPlugin?.canScheduleExactNotifications() ?? false;
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  WebFlutterLocalNotificationsPlugin? get _webPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        WebFlutterLocalNotificationsPlugin
      >();

  @override
  Future<NotificationPermission> permission() async {
    await initialize();
    if (_android) {
      final enabled = await _androidPlugin?.areNotificationsEnabled();
      return enabled == true
          ? NotificationPermission.granted
          : NotificationPermission.notDetermined;
    }
    if (kIsWeb) {
      return switch (_webPlugin?.permissionStatus) {
        WebNotificationPermission.granted => NotificationPermission.granted,
        WebNotificationPermission.denied => NotificationPermission.denied,
        null => NotificationPermission.unsupported,
        _ => NotificationPermission.notDetermined,
      };
    }
    if (_windows) return NotificationPermission.granted;
    return NotificationPermission.unsupported;
  }

  @override
  Future<NotificationPermission> requestPermission() async {
    await initialize();
    if (_android) {
      final granted = await _androidPlugin?.requestNotificationsPermission();
      _exact = await _androidPlugin?.canScheduleExactNotifications() ?? false;
      return granted == true
          ? NotificationPermission.granted
          : NotificationPermission.denied;
    }
    if (kIsWeb) {
      await _webPlugin?.requestNotificationsPermission();
    }
    return permission();
  }

  NotificationDetails get _details => NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      channelName,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    windows: const WindowsNotificationDetails(),
  );

  @override
  Future<void> replaceAll(List<NotificationContent> items) async {
    if (!canSchedule) return;
    await initialize();
    await _plugin.cancelAllPendingNotifications();
    for (final item in items) {
      await _plugin.zonedSchedule(
        id: item.reminder.notificationId,
        title: item.title,
        body: item.body,
        scheduledDate: tz.TZDateTime.from(item.reminder.fireAtUtc, tz.UTC),
        notificationDetails: _details,
        androidScheduleMode: _exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: item.reminder.occurrence.event.id,
      );
    }
  }

  @override
  Future<void> showNow(NotificationContent item) async {
    if (!isSupported) return;
    await initialize();
    await _plugin.show(
      id: item.reminder.notificationId,
      title: item.title,
      body: item.body,
      notificationDetails: _details,
      payload: item.reminder.occurrence.event.id,
    );
  }
}
