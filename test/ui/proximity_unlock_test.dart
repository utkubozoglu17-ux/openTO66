// Yaklaşınca kilit açma: komut ne zaman gider, ne zaman gitmez. Ağ/BLE yok.

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/notifications/notification_content.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/notifications/notifier.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/proximity_unlock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/link_fakes.dart';

class _Auth extends StateNotifier<AuthState> implements AuthController {
  _Auth(AuthStatus s) : super(AuthState(status: s));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Notifier implements AppNotifier {
  final shown = <NotificationContent>[];

  @override
  Future<void> initialize({void Function(String? payload)? onTap}) async {}

  @override
  Future<void> show(NotificationContent content) async => shown.add(content);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

VerifiedCarStatus _status(int lock) => VerifiedCarStatus(
  status: CarStatus.fromBytes(Uint8List(15)..[2] = lock),
  counter: 1,
  receivedAt: DateTime(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LinkEnv env;
  late _Notifier notifier;

  Future<ProviderContainer> open({
    ProximityMode mode = ProximityMode.near,
    AuthStatus auth = AuthStatus.authenticated,
    int lock = 1,
  }) async {
    SharedPreferences.setMockInitialValues({ProximityNotifier.key: mode.name});
    final prefs = await SharedPreferences.getInstance();
    env = LinkEnv()..bonded = null;
    env.controller.status = _status(lock);
    notifier = _Notifier();
    await env.vault.saveVehicle(kLinkAccountId, VinEntry(vin: kLinkVin));
    await env.vault.savePairedCar(
      kLinkAccountId,
      kLinkVin,
      const PairedCar(deviceId: 'fake-device', name: 'Example Car TEST'),
    );
    final c = ProviderContainer(
      overrides: [
        ...env.overrides,
        sharedPreferencesProvider.overrideWithValue(prefs),
        authControllerProvider.overrideWith((ref) => _Auth(auth)),
        notifierProvider.overrideWithValue(notifier),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<bool> approach(
    ProviderContainer c, {
    String device = 'FAKE-DEVICE',
    Duration age = Duration.zero,
  }) => unlockOnApproach(c, deviceId: device, age: age);

  test('kilitli araçta yalnızca kilit açma gider, haber verilir', () async {
    final c = await open();
    expect(await approach(c), isTrue);
    expect(env.controller.commands, [CarCommand.doorOpen]);
    expect(notifier.shown, hasLength(1));
    // Bağlantı bırakılır: sonraki yaklaşma temiz başlar.
    expect(env.controller.state, SmartAccessState.disconnected);
  });

  test('özellik kapalıysa ya da oturum yoksa araca bağlanılmaz', () async {
    for (final c in [
      await open(mode: ProximityMode.off),
      await open(auth: AuthStatus.unauthenticated),
    ]) {
      expect(await approach(c), isFalse);
      expect(env.controller.connects, 0);
      expect(env.controller.commands, isEmpty);
    }
  });

  test('araç zaten açıksa veya kilidi bilinmiyorsa komut gitmez', () async {
    for (final lock in [0, 2, 7]) {
      final c = await open(lock: lock);
      expect(await approach(c), isFalse);
      expect(env.controller.commands, isEmpty);
      expect(notifier.shown, isEmpty);
    }
  });

  test('başka cihaz ve bayat istek yok sayılır', () async {
    expect(await approach(await open(), device: 'baska'), isFalse);
    expect(env.controller.connects, 0);
    expect(
      await approach(await open(), age: const Duration(seconds: 21)),
      isFalse,
    );
    expect(env.controller.commands, isEmpty);
  });

  test('onay gelmezse yinelenmez, kontrol etmesi söylenir', () async {
    final c = await open();
    env.controller.commandError = const CommandFailedException('Test');
    expect(await approach(c), isFalse);
    expect(env.controller.commands, [CarCommand.doorOpen]);
    expect(notifier.shown.single.title, 'Kilidi kontrol edin');
  });

  test('araca hiç bağlanılmamışsa özellik açılamaz', () async {
    final c = await open(mode: ProximityMode.off);
    await env.vault.clear();
    final ok = await c
        .read(proximityProvider.notifier)
        .set(ProximityMode.near);
    expect(ok, isFalse);
    expect(c.read(proximityProvider), ProximityMode.off);
  });

  test('kanal adı native tarafla aynıdır', () {
    expect(
      proximityChannel,
      isA<MethodChannel>().having(
        (m) => m.name,
        'ad',
        'dev.opento66/proximity',
      ),
    );
  });
}
