import CoreBluetooth
import Flutter
import UIKit
import os

/// Yaklaşınca kilit açma: aracın yaklaştığını arka planda anlar, işi Dart'a verir.
///
/// Burada araca hiçbir şey yazılmaz. Yalnızca bilinen araca bağlanılıp sinyal
/// gücü okunur; yeterince güçlüyse bağlantı bırakılır ve Dart kendi güvenli
/// bağlantısını kurup kilidi açar (lib/src/ui/proximity_unlock.dart).
///
/// Kurallar:
///  - Kullanıcı açmadıkça çalışmaz.
///  - Her yaklaşmada en çok BİR kez dener. Yeniden kurulması için araç en az
///    `awayTime` boyunca menzil dışında kalmalıdır.
///  - Araç menzile girdikten sonra `maxRounds` tur içinde yaklaşılmazsa vazgeçer:
///    evde, aracın yakınında oturan birinin kapısı saatler sonra açılmaz.
///  - Uygulama ekrandayken çalışmaz; orada düğme vardır.
///
/// Araç kimliği ve sinyal değerleri loglanmaz. Durum ana iş parçacığında değişir.
final class ProximityUnlock: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  static let shared = ProximityUnlock()

  private static let awayTime: TimeInterval = 120
  private static let roundTime: TimeInterval = 20
  private static let maxRounds = 20
  private static let samplesNeeded = 3
  private static let workTime: TimeInterval = 26
  private static let sceneGrace: TimeInterval = 2

  private enum Key {
    static let device = "proximity.device"
    static let threshold = "proximity.threshold"
    static let armed = "proximity.armed"
    static let lostAt = "proximity.lostAt"
    static let rounds = "proximity.rounds"
  }

  private let log = Logger(subsystem: "dev.opento66", category: "yaklasma")
  private let store = UserDefaults.standard
  private var central: CBCentralManager?
  private var car: CBPeripheral?
  private var samples: [Int] = []
  private var round = 0
  private var isPolling = false
  private var channel: FlutterMethodChannel?
  private var engine: FlutterEngine?
  private var isUnlocking = false
  private var pendingAt: Date?
  private var work = UIBackgroundTaskIdentifier.invalid

  private var deviceId: UUID? { store.string(forKey: Key.device).flatMap(UUID.init(uuidString:)) }

  /// `didFinishLaunching` içinde çağrılır: iOS uygulamayı aracı gördüğü için
  /// açtıysa yönetici aynı kimlikle hemen yeniden kurulmalıdır.
  func start() {
    guard deviceId != nil else { return }
    observeApp()
    openCentral()
  }

  /// Uygulamanın kendi (ekranlı) motoru hazır.
  func attach(to messenger: FlutterBinaryMessenger) {
    closeOwnEngine()
    connect(to: messenger)
  }

  // MARK: - Dart tarafı

  private func connect(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "dev.opento66/proximity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "configure":
        let args = call.arguments as? [String: Any] ?? [:]
        self.configure(
          device: args["deviceId"] as? String, threshold: args["threshold"] as? Int ?? -66)
        result(nil)
      case "ready":
        // Dart dinlemeye başladı; bu arada araç yaklaştıysa istek verilir.
        result(nil)
        self.deliver()
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private func configure(device: String?, threshold: Int) {
    guard let device = device, let id = UUID(uuidString: device) else {
      dropLink()
      for key in [Key.device, Key.threshold, Key.armed, Key.lostAt, Key.rounds] {
        store.removeObject(forKey: key)
      }
      car = nil
      central = nil
      log.info("Yaklaşınca açma kapalı.")
      return
    }
    store.set(threshold, forKey: Key.threshold)
    guard id != deviceId || central == nil else { return }
    dropLink()
    car = nil
    store.set(id.uuidString, forKey: Key.device)
    // Kullanıcı büyük olasılıkla aracın yanında; önce uzaklaşması gerekir.
    store.set(false, forKey: Key.armed)
    store.set(Date().timeIntervalSince1970, forKey: Key.lostAt)
    observeApp()
    openCentral()
    log.info("Yaklaşınca açma açık.")
  }

  // MARK: - Uygulama durumu

  private var isObserving = false

  private func observeApp() {
    guard !isObserving else { return }
    isObserving = true
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didBecomeActive),
      name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  /// Ekran açıkken bağlantı uygulamanındır; ikisi birbirine karışmasın.
  @objc private func didBecomeActive() { dropLink() }

  @objc private func didEnterBackground() {
    // Uygulama açıkken aracın yanında olunabilir; süre şimdi başlar.
    markLost()
    wait()
  }

  // MARK: - Aracı bekleme

  private func openCentral() {
    if central == nil {
      central = CBCentralManager(
        delegate: self, queue: .main,
        options: [
          CBCentralManagerOptionRestoreIdentifierKey: "dev.opento66.proximity",
          CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    } else {
      wait()
    }
  }

  /// Süresiz bağlantı isteği: araç menzile girince iOS uygulamayı uyandırır.
  private func wait() {
    guard let central = central, central.state == .poweredOn, let id = deviceId,
      !isUnlocking, UIApplication.shared.applicationState != .active
    else { return }
    if car?.identifier != id {
      car = central.retrievePeripherals(withIdentifiers: [id]).first
    }
    guard let car = car else { return }
    car.delegate = self
    switch car.state {
    case .connected: reached()
    case .connecting: break
    default:
      // Kurulu değilken sık bağlanmak yalnızca pil harcar.
      let isArmed = store.bool(forKey: Key.armed)
      central.connect(
        car, options: isArmed ? nil : [CBConnectPeripheralOptionStartDelayKey: 30])
    }
  }

  private func dropLink() {
    isPolling = false
    round += 1
    samples.removeAll()
    guard let car = car, car.state != .disconnected else { return }
    central?.cancelPeripheralConnection(car)
  }

  private func markLost() {
    guard store.object(forKey: Key.lostAt) == nil else { return }
    store.set(Date().timeIntervalSince1970, forKey: Key.lostAt)
  }

  /// Araca ulaşıldı. Yeterince uzak kalındıysa yeni bir yaklaşma başlar.
  private func reached() {
    guard UIApplication.shared.applicationState != .active, !isUnlocking else { return }
    if let lost = store.object(forKey: Key.lostAt) as? Double {
      if Date().timeIntervalSince1970 - lost >= Self.awayTime {
        store.set(true, forKey: Key.armed)
        store.set(0, forKey: Key.rounds)
      }
      store.removeObject(forKey: Key.lostAt)
    }
    guard store.bool(forKey: Key.armed) else { return }
    let rounds = store.integer(forKey: Key.rounds) + 1
    guard rounds <= Self.maxRounds else {
      store.set(false, forKey: Key.armed)
      log.info("Araç menzilde ama yaklaşılmadı; vazgeçildi.")
      return
    }
    store.set(rounds, forKey: Key.rounds)
    startPolling()
  }

  private func startPolling() {
    stayAwake()
    samples.removeAll()
    isPolling = true
    round += 1
    let current = round
    car?.readRSSI()
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.roundTime) { [weak self] in
      guard let self = self, self.isPolling, self.round == current, let car = self.car else {
        return
      }
      // Süre bitiyor. Yeniden bağlanmak iOS'tan yeni çalışma süresi alır.
      self.isPolling = false
      self.central?.cancelPeripheralConnection(car)
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    guard isPolling else { return }
    let value = RSSI.intValue
    // 127 "okunamadı" demektir.
    if error == nil, value < 0 {
      samples.append(value)
      if samples.count > Self.samplesNeeded { samples.removeFirst() }
      let limit = store.integer(forKey: Key.threshold)
      let middle = samples.sorted()[samples.count / 2]
      if samples.count == Self.samplesNeeded, limit < 0, middle >= limit {
        unlock()
        return
      }
    }
    let current = round
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard let self = self, self.isPolling, self.round == current else { return }
      self.car?.readRSSI()
    }
  }

  // MARK: - Kilit açma

  private func unlock() {
    // Sonuç ne olursa olsun bu yaklaşma için bir kez denenir.
    store.set(false, forKey: Key.armed)
    isUnlocking = true
    pendingAt = Date()
    // Dart temiz bir bağlantıyla başlamalı: el sıkışmayı araç, yeni bağlantıda başlatır.
    dropLink()
    log.info("Araç yaklaştı; kilit açma isteniyor.")
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.workTime) { [weak self] in
      self?.finish()
    }
    if channel != nil {
      // Eski bağlantı kapanmadan kurulan yenisinde araç el sıkışmayı başlatmaz.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.deliver() }
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.sceneGrace) { [weak self] in
        self?.openOwnEngineIfNeeded()
      }
    }
  }

  private func deliver() {
    guard let pending = pendingAt, let channel = channel, let id = deviceId else { return }
    // `ready` gelmeden yapılan çağrı yanıtsız kalırsa istek saklı kalır.
    let age = Int(Date().timeIntervalSince(pending) * 1000)
    channel.invokeMethod("unlock", arguments: ["deviceId": id.uuidString, "ageMs": age]) {
      [weak self] answer in
      guard let self = self else { return }
      if let object = answer as? NSObject, object === FlutterMethodNotImplemented { return }
      self.pendingAt = nil
      // Motor kendi yanıtının içinde kapatılmaz.
      DispatchQueue.main.async { self.finish() }
    }
  }

  private func finish() {
    guard isUnlocking else { return }
    isUnlocking = false
    pendingAt = nil
    closeOwnEngine()
    // Buradan sonra uzaklaşma ölçülür; yeterince uzaklaşınca yeniden kurulur.
    markLost()
    wait()
    sleep()
  }

  // MARK: - Ekransız motor

  private func openOwnEngineIfNeeded() {
    guard channel == nil, pendingAt != nil else { return }
    let engine = FlutterEngine(name: "yaklasma", project: nil, allowHeadlessExecution: true)
    guard engine.run(withEntrypoint: "proximityWakeMain") else {
      log.error("Kilit açma için motor açılamadı.")
      return
    }
    GeneratedPluginRegistrant.register(with: engine)
    if let registrar = engine.registrar(forPlugin: "SmartAccessKeyPlugin") {
      SmartAccessKeyPlugin.register(with: registrar)
    }
    if let registrar = engine.registrar(forPlugin: "BluetoothAccessPlugin") {
      BluetoothAccessPlugin.register(with: registrar)
    }
    // Eklenti kaydı saat oturumunun temsilcisini değiştirir.
    WatchInbox.shared.reclaim()
    self.engine = engine
    connect(to: engine.binaryMessenger)
  }

  private func closeOwnEngine() {
    guard let engine = engine else { return }
    channel = nil
    self.engine = nil
    engine.destroyContext()
  }

  // MARK: - Arka plan süresi

  private func stayAwake() {
    guard work == .invalid else { return }
    work = UIApplication.shared.beginBackgroundTask(withName: "yaklasma") { [weak self] in
      self?.sleep()
    }
  }

  private func sleep() {
    guard work != .invalid else { return }
    let ending = work
    work = .invalid
    UIApplication.shared.endBackgroundTask(ending)
  }

  // MARK: - CBCentralManagerDelegate

  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]
    car = restored?.first { $0.identifier == deviceId }
    car?.delegate = self
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state == .poweredOn { wait() }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    if UIApplication.shared.applicationState == .active {
      dropLink()
    } else {
      reached()
    }
  }

  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    ended()
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    ended()
  }

  private func ended() {
    isPolling = false
    guard !isUnlocking else { return }
    markLost()
    wait()
    sleep()
  }
}
