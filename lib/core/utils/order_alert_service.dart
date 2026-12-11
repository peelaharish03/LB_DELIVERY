import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:localbasket_delivery_partner/core/constants/api_constants.dart';
import 'package:localbasket_delivery_partner/core/network/dio_client.dart';
import 'package:localbasket_delivery_partner/data/model/orders/FetchOrders/fetchOrders_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android foreground service that keeps checking the partner's orders while
/// the app is in the background or closed. Today's orders drive the hen sound:
/// a new PREPARING order plays it once, and any READY (not yet accepted) or
/// IN_DELIVERY order loops it until that order moves on.
///
/// While the dashboard is on screen it sends a heartbeat every poll; the
/// service stays silent as long as heartbeats keep coming, so the dashboard's
/// own sound and this one never play together.
class OrderAlertService {
  OrderAlertService._();

  static const partnerIdKey = 'BG_ALERT_PARTNER_ID';

  /// Order ids that already got their one-time chime — shared with the
  /// dashboard so an order never chimes twice when the app goes to or comes
  /// back from the background.
  static const _chimedIdsKey = 'BG_CHIMED_ORDER_IDS';

  /// New order still being prepared → hen sound once.
  static const chimeStatuses = {'PREPARING'};

  /// Ready and waiting for Accept, or in delivery → hen sound loops.
  static const loopStatuses = {
    'READY',
    'READY_FOR_PICKUP',
    'IN_DELIVERY',
    'OUT_FOR_DELIVERY',
  };
  static const _channelId = 'order_alert_service';
  static const _notificationId = 7301;
  static const _title = 'Local Basket HD';
  static const _idleText = 'Waiting for new orders';
  static const _ringingText = 'Order needs you! Open the app';
  static const _newOrderText = 'New order assigned to you';

  /// Starts the service (Android only). Safe to call repeatedly.
  static Future<void> start(String partnerId) async {
    if (!Platform.isAndroid) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(partnerIdKey, partnerId);

    final notifications = FlutterLocalNotificationsPlugin();
    final android = notifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    await android?.createNotificationChannel(const AndroidNotificationChannel(
      _channelId,
      'Order alerts',
      description: 'Keeps checking for new orders while the app is closed',
      importance: Importance.low,
    ));

    final service = FlutterBackgroundService();
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: _onStart,
        autoStart: false,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: _channelId,
        initialNotificationTitle: _title,
        initialNotificationContent: _idleText,
        foregroundServiceNotificationId: _notificationId,
        foregroundServiceTypes: [AndroidForegroundType.specialUse],
      ),
      iosConfiguration: IosConfiguration(autoStart: false),
    );
    if (!await service.isRunning()) {
      await service.startService();
    }
  }

  static Future<void> stop() async {
    if (!Platform.isAndroid) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(partnerIdKey);
    FlutterBackgroundService().invoke('stop');
  }

  static Set<String> loadChimedIds(SharedPreferences prefs) =>
      (prefs.getStringList(_chimedIdsKey) ?? const <String>[]).toSet();

  /// Saves [chimed], dropping ids no longer in [orders] so the list stays
  /// small.
  static Future<void> saveChimedIds(
      SharedPreferences prefs, Set<String> chimed, List<Content> orders) {
    final listed = orders.map((o) => o.id).whereType<String>().toSet();
    return prefs.setStringList(
        _chimedIdsKey, chimed.where(listed.contains).toList());
  }

  /// Dashboard is visible — background alert should stay quiet.
  static void sendHeartbeat() {
    if (!Platform.isAndroid) return;
    FlutterBackgroundService().invoke('heartbeat');
  }

  /// Dashboard went to background — background alert takes over now.
  static void notifyAppBackgrounded() {
    if (!Platform.isAndroid) return;
    FlutterBackgroundService().invoke('background');
  }
}

@pragma('vm:entry-point')
Future<void> _onStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();

  final player = AudioPlayer();
  final client =
      DioClient(Dio(), secureStorage: const FlutterSecureStorage()).dio;

  DateTime? lastHeartbeat;
  var ringing = false;
  var busy = false;
  Timer? timer;

  Future<void> playHen(ReleaseMode mode) async {
    await player.stop();
    await player.setReleaseMode(mode);
    await player.play(AssetSource('images/sounds/hen.mp3'));
  }

  Future<void> setRinging(bool value) async {
    if (value == ringing) return;
    ringing = value;
    if (value) {
      await playHen(ReleaseMode.loop);
    } else {
      await player.stop();
    }
    if (service is AndroidServiceInstance) {
      service.setForegroundNotificationInfo(
        title: OrderAlertService._title,
        content: value
            ? OrderAlertService._ringingText
            : OrderAlertService._idleText,
      );
    }
  }

  Future<void> shutdown() async {
    timer?.cancel();
    await setRinging(false);
    await player.dispose();
    await service.stopSelf();
  }

  bool appVisible() =>
      lastHeartbeat != null &&
      DateTime.now().difference(lastHeartbeat!) < const Duration(seconds: 12);

  Future<void> poll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final token = prefs.getString('TOKEN');
    final partnerId = prefs.getString(OrderAlertService.partnerIdKey);
    if (token == null || token.isEmpty || partnerId == null) {
      // Logged out — nothing to watch.
      await shutdown();
      return;
    }

    if (appVisible()) {
      await setRinging(false);
      return;
    }

    final response =
        await client.get('$baseUrl${fetchOrdersUrl(partnerId, 0, 10)}');
    final now = DateTime.now();
    final orders = (FetchOrdersModel.fromJson(response.data).data?.content ??
            const <Content>[])
        .where((o) {
      final created = o.createdDate?.toLocal();
      return created != null &&
          created.year == now.year &&
          created.month == now.month &&
          created.day == now.day;
    }).toList();

    // The app may have come back while the request was in flight.
    if (appVisible()) {
      await setRinging(false);
      return;
    }

    final chimed = OrderAlertService.loadChimedIds(prefs);
    var chime = false;
    for (final o in orders) {
      final status = (o.status ?? '').toUpperCase();
      if (o.id != null &&
          OrderAlertService.chimeStatuses.contains(status) &&
          chimed.add(o.id!)) {
        chime = true;
      }
    }
    if (chime) await OrderAlertService.saveChimedIds(prefs, chimed, orders);
    final loop = orders.any((o) => OrderAlertService.loopStatuses
        .contains((o.status ?? '').toUpperCase()));

    await setRinging(loop);
    if (!loop && chime) {
      await playHen(ReleaseMode.stop);
      if (service is AndroidServiceInstance) {
        service.setForegroundNotificationInfo(
          title: OrderAlertService._title,
          content: OrderAlertService._newOrderText,
        );
      }
    }
  }

  service.on('heartbeat').listen((_) {
    lastHeartbeat = DateTime.now();
    setRinging(false);
  });
  service.on('background').listen((_) => lastHeartbeat = null);
  service.on('stop').listen((_) => shutdown());

  timer = Timer.periodic(const Duration(seconds: 5), (_) async {
    if (busy) return;
    busy = true;
    try {
      await poll();
    } catch (e) {
      print('[OrderAlertService] poll failed: $e');
    } finally {
      busy = false;
    }
  });
}
