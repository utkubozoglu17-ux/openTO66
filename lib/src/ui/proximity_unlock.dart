/// Yaklaşınca kilidi açma (yalnızca iPhone, varsayılan kapalı).
///
/// Aracın yaklaştığını native taraf anlar (`ios/Runner/ProximityUnlock.swift`).
/// Burada güvenli bağlantı kurulur ve kilit BİR kez açılır.
///
/// Güvenlik:
///  * Yalnızca kilit açılır; bagaj ve çalıştırma buradan gönderilemez.
///  * Araç imzalı durumunda "kilitli" demiyorsa komut gitmez.
///  * İstek [sendWindow] içinde tamamlanmazsa komut gitmez.
///  * Sonuç ne olursa olsun yinelenmez; her açılışta bildirim gösterilir.
///  * Eşleştirme başlatılmaz: yalnızca daha önce bağlanılan araç açılır.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_controller.dart';
import '../ble/ble.dart';
import '../ble/smart_access_providers.dart';
import '../core/app_config.dart';
import '../notifications/notification_content.dart';
import '../notifications/notification_providers.dart';
import '../theme/app_theme.dart';
import '../watch/watch_wake.dart' show openHeadless;
import '../widgets/glass_dialog.dart';
import 'appearance/appearance_providers.dart' show sharedPreferencesProvider;
import 'car_pose.dart';
import 'offline_access.dart';
import 'ui_providers.dart';
import 'vehicle_link.dart';

const MethodChannel proximityChannel = MethodChannel('dev.opento66/proximity');

/// Ne kadar yaklaşınca? Değer, aranan en düşük Bluetooth sinyal gücüdür (dBm).
/// Metre karşılığı ortama ve telefonun yerine göre değişir.
enum ProximityMode {
  off('Kapalı', 0),
  touching('Çok yakın', -58),
  near('Yakın', -66),
  early('Erken', -74);

  const ProximityMode(this.label, this.threshold);

  final String label;
  final int threshold;

  static ProximityMode fromName(String? name) {
    for (final m in values) {
      if (m.name == name) return m;
    }
    return off;
  }
}

class ProximityNotifier extends StateNotifier<ProximityMode> {
  ProximityNotifier(this._ref, this._prefs)
    : super(ProximityMode.fromName(_prefs?.getString(key)));

  static const key = 'ui.proximityUnlock';

  final Ref _ref;
  final SharedPreferences? _prefs;

  /// Açmak için bu telefonun araca en az bir kez bağlanmış olması gerekir;
  /// değilse `false`.
  Future<bool> set(ProximityMode mode) async {
    if (mode == ProximityMode.off) {
      await disable();
      return true;
    }
    if (await _deviceId() == null) return false;
    state = mode;
    await _prefs?.setString(key, mode.name);
    await sync();
    return true;
  }

  Future<void> disable() async {
    if (state == ProximityMode.off) return;
    state = ProximityMode.off;
    await _prefs?.remove(key);
    await sync();
  }

  /// Seçimi native tarafa yazar. Araç bilinmiyorsa bekleme de kapanır.
  Future<void> sync() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    final id = state == ProximityMode.off ? null : await _deviceId();
    await proximityChannel.invokeMethod<void>('configure', <String, Object?>{
      'deviceId': id,
      'threshold': state.threshold,
    });
  }

  Future<String?> _deviceId() async {
    final accountId = _ref.read(accountIdProvider);
    final car = await _ref.read(offlineAccessProvider).storedVehicle();
    if (accountId == null || car == null) return null;
    final paired = await _ref
        .read(offlineVaultProvider)
        .readPairedCar(accountId, car.vin);
    return paired?.deviceId;
  }
}

final proximityProvider =
    StateNotifierProvider<ProximityNotifier, ProximityMode>(
      (ref) => ProximityNotifier(ref, ref.watch(sharedPreferencesProvider)),
    );

/// Native istekten sonra kilidin açılabileceği en uzun süre.
@visibleForTesting
const Duration sendWindow = Duration(seconds: 20);

/// Yaklaşma isteğini yürütür. Kilit açma komutu gönderildiyse `true`.
Future<bool> unlockOnApproach(
  ProviderContainer container, {
  required String deviceId,
  required Duration age,
}) async {
  final waited = Stopwatch()..start();
  bool expired() => age + waited.elapsed > sendWindow;

  if (container.read(proximityProvider) == ProximityMode.off) return false;
  if (!container.read(authControllerProvider).isAuthenticated) return false;
  final accountId = container.read(accountIdProvider);
  if (accountId == null) return false;

  // Yalnızca bu telefonun daha önce bağlandığı araç.
  final car = await container.read(offlineAccessProvider).storedVehicle();
  if (car == null) return false;
  final paired = await container
      .read(offlineVaultProvider)
      .readPairedCar(accountId, car.vin);
  if (paired?.deviceId?.toUpperCase() != deviceId.toUpperCase()) return false;

  final selected = container.read(selectedVehicleProvider);
  if (selected == null) {
    container.read(selectedVehicleProvider.notifier).state = car;
  } else if (selected.vin != car.vin) {
    return false;
  }

  final link = container.read(vehicleLinkProvider.notifier);
  final controller = container.read(smartAccessControllerProvider);
  try {
    if (controller.state != SmartAccessState.ready) {
      link.allowQuiet();
      await link.connectQuietly();
    }
    if (controller.state != SmartAccessState.ready || expired()) return false;
    // 1 kilitli, 2 açık (gerçek araçta gözlendi). Başka değerde dokunulmaz.
    if (controller.lastStatus?.status.vehLockState != 1) return false;
    if (container.read(proximityProvider) == ProximityMode.off) return false;

    await controller.sendCommand(
      CarCommand.doorOpen,
      // Kullanıcı bu özelliği açarken onayladı; yalnızca kilit için geçerlidir.
      approval: const CommandApproval(
        userConfirmed: true,
        safeConditionConfirmed: true,
      ),
    );
    container
        .read(carPoseProvider.notifier)
        .applyConfirmed(CarCommand.doorOpen);
    await _notify(
      container,
      'Kilit açma isteği gönderildi',
      'Araca yaklaştığınız algılandı. Beklemiyorduysanız aracı kontrol '
          'edip kilitleyin.',
    );
    return true;
  } on CommandFailedException {
    await _notify(
      container,
      'Kilidi kontrol edin',
      'Araca yaklaşınca kilit açma denendi ama araçtan onay gelmedi.',
    );
    return false;
  } catch (_) {
    return false;
  } finally {
    await link.release();
  }
}

Future<void> _notify(
  ProviderContainer container,
  String title,
  String body,
) async {
  try {
    final notifier = container.read(notifierProvider);
    await notifier.initialize();
    await notifier.show(
      NotificationContent(
        id: 1200,
        title: title,
        body: body,
        channel: NotifyChannel.alerts,
        target: NotifyTarget.key,
      ),
    );
  } catch (_) {
    // Bildirim izni kapalı olabilir; komut yine gönderilmiştir.
  }
}

/// Native istekleri dinler. [ready] tamamlanmadan istek alınmaz.
Future<void> _listen(ProviderContainer container) async {
  proximityChannel.setMethodCallHandler((call) async {
    if (call.method != 'unlock') throw MissingPluginException();
    final args = call.arguments as Map<Object?, Object?>;
    return unlockOnApproach(
      container,
      deviceId: args['deviceId']! as String,
      age: Duration(milliseconds: args['ageMs']! as int),
    );
  });
  await proximityChannel.invokeMethod<void>('ready');
}

/// Ekransız açılış; motoru native taraf kapatır.
Future<void> runProximityWake() async {
  final container = await openHeadless(const []);
  if (container != null) await _listen(container);
}

/// Uygulama kökünde görünmez bağlantı noktası.
class ProximityHost extends ConsumerStatefulWidget {
  const ProximityHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ProximityHost> createState() => _ProximityHostState();
}

class _ProximityHostState extends ConsumerState<ProximityHost> {
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    ref.listenManual(
      authControllerProvider.select((s) => s.isAuthenticated),
      (_, signedIn) {
        if (signedIn) unawaited(Future<void>.microtask(_begin));
      },
      fireImmediately: true,
    );
    // Başka bir araca geçilince eski araç beklenmez.
    ref.listenManual(selectedVehicleProvider.select((v) => v?.vin), (_, vin) {
      if (vin != null) unawaited(Future<void>.microtask(_sync));
    });
  }

  Future<void> _begin() async {
    if (!mounted || _listening) return;
    _listening = true;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await _listen(container);
    } catch (_) {
      // Eklenti yoksa (test) özellik çalışmaz, uygulama etkilenmez.
    }
    await _sync();
  }

  Future<void> _sync() async {
    if (!mounted) return;
    final notifier = ref.read(proximityProvider.notifier);
    if (ref.read(proximityProvider) == ProximityMode.off) return;
    try {
      await notifier.sync();
    } catch (_) {
      // Bir sonraki açılışta yeniden denenir.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Ayarlar satırı: seçenekler ve ne anlama geldikleri.
Future<void> chooseProximity(BuildContext context, WidgetRef ref) async {
  final current = ref.read(proximityProvider);
  final mode = await showGlassDialog<ProximityMode>(
    context,
    builder: (ctx) => GlassDialog(
      title: 'Yaklaşınca kilidi aç',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Telefon arka planda aracı bekler ve yaklaşınca kilidi bir kez '
            'açar. Aracı kendiliğinden kilitlemez.\n\n'
            'Uzaklık kabaca ölçülür: araç evinize yakınsa siz içerideyken de '
            'açılabilir. Sinyali uzatan hırsızlık yöntemlerine karşı koruma '
            'yoktur. Uygulamayı yukarı kaydırıp kapatırsanız çalışmaz.',
            textAlign: TextAlign.center,
            style: ctx.tokens.dialogMessage,
          ),
          const SizedBox(height: 8),
          for (final m in ProximityMode.values)
            TextButton.icon(
              key: Key('proximity_${m.name}'),
              onPressed: () => Navigator.of(ctx).pop(m),
              icon: Icon(
                m == current
                    ? CupertinoIcons.checkmark_circle_fill
                    : CupertinoIcons.circle,
                size: 18,
              ),
              label: Text(m.label),
            ),
        ],
      ),
      actions: [
        GlassDialogButton(
          autofocus: true,
          label: 'Vazgeç',
          onPressed: () => Navigator.of(ctx).pop(),
        ),
      ],
    ),
  );
  if (mode == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (mode != ProximityMode.off) {
    // Her açılış haber verilir; izin bu yüzden burada istenir.
    try {
      await ref.read(notifierProvider).initialize();
      await ref.read(notifierProvider).requestPermission();
    } catch (_) {
      // İzin verilmese de özellik çalışır.
    }
  }
  if (!context.mounted) return;
  final ok = await ref.read(proximityProvider.notifier).set(mode);
  if (!ok) {
    messenger?.showSnackBar(
      const SnackBar(
        content: Text(
          'Önce dijital anahtarla araca bir kez bağlanın, sonra yeniden açın.',
        ),
      ),
    );
  }
}
