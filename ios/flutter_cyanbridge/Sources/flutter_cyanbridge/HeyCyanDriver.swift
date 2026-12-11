// SPDX-License-Identifier: Apache-2.0
#if !targetEnvironment(simulator)
import Foundation
import CoreBluetooth
import UIKit
import Flutter
import QCSDK

/// Adapts the actual QCSDK peripheral registration and command callbacks.
final class HeyCyanDriver: NSObject, CBCentralManagerDelegate, QCSDKManagerDelegate {
  private let emit: (NativeEvent) -> Void
  private var central: CBCentralManager?
  private var peripherals: [String: CBPeripheral] = [:]
  private var peripheral: CBPeripheral?
  private var initialized = false
  private var state: NativeConnectionState = .disconnected
  private var scanDeadline: DispatchWorkItem?
  private var permissionReply: ((Result<NativeAvailability, Error>) -> Void)?
  private var connectReply: ((Result<Void, Error>) -> Void)?
  private var connectDeadline: DispatchWorkItem?
  private var connectId: UUID?
  private var commandId: UUID?
  private var commandReply: ((Result<NativeCommandReply, Error>) -> Void)?
  private var commandDeadline: DispatchWorkItem?
  private var transfer: HeyCyanMediaTransfer?
  private let textures: FlutterTextureRegistry
  private var firmware: HeyCyanFirmwareUpdate?, preview: HeyCyanPreview?
  private var maintenanceToken: UUID?, maintenanceDeadline: DispatchWorkItem?
  private var maintenanceCancel: ((Error) -> Void)?
  private var maintenanceReconnect = false

  init(textures: FlutterTextureRegistry, emit: @escaping (NativeEvent) -> Void) { self.textures = textures; self.emit = emit; super.init() }
  private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }
  func availability() -> NativeAvailability {
    let authorization = CBManager.authorization
    let missing = authorization == .allowedAlways ? [] : ["bluetooth"]
    let bluetooth: String
    if authorization == .denied || authorization == .restricted { bluetooth = "unauthorized" }
    else { bluetooth = bluetoothLabel(central?.state ?? .unknown) }
    return NativeAvailability(sdkAvailable: true, bluetoothState: bluetooth, missingPermissions: missing,
      commands: NativeCommand.allCases, mediaTransfer: true)
  }
  private func bluetoothLabel(_ value: CBManagerState) -> String {
    switch value {
    case .poweredOn: return "poweredOn"
    case .poweredOff: return "poweredOff"
    case .unauthorized: return "unauthorized"
    case .unsupported: return "unsupported"
    default: return "unknown"
    }
  }
  private func configuration() throws {
    guard let description = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") as? String, !description.isEmpty else {
      throw bridgeError("configuration_error", "The host app must provide NSBluetoothAlwaysUsageDescription.")
    }
  }
  private func createCentral() throws {
    try configuration()
    if central == nil { central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
  }
  func requestPermissions(_ completion: @escaping (Result<NativeAvailability, Error>) -> Void) {
    do {
      guard permissionReply == nil else { throw bridgeError("busy", "A permission request is pending.") }
      try configuration()
      if central != nil && central?.state != .unknown && central?.state != .resetting { completion(.success(availability())); return }
      permissionReply = completion
      try createCentral()
    } catch { permissionReply = nil; completion(.failure(error)) }
  }
  func initialize() throws {
    try configuration()
    guard CBManager.authorization == .allowedAlways else { throw bridgeError("permission_denied", "Call requestPermissions and grant Bluetooth permission first.") }
    if initialized { return }
    guard VendorOwnership.shared.acquire(self) else { throw bridgeError("bridge_in_use", "Another Flutter engine owns QCSDK.") }
    try createCentral()
    QCSDKManager.shareInstance().delegate = self
    QCSDKManager.shareInstance().debug = false
    initialized = true
  }
  private func ready() throws {
    try initialize()
    guard central?.state == .poweredOn else { throw bridgeError("bluetooth_unavailable", "Bluetooth must be powered on.") }
  }
  private func readyDevice() throws {
    try maintenanceGuard(); try ready()
    guard state == .connected, peripheral != nil else { throw bridgeError("not_connected", "Connect to HeyCyan glasses first.") }
  }
  private func connection(_ value: NativeConnectionState) {
    state = value; emit(NativeEvent(kind: .connection, connection: value))
  }
  func startScan(_ timeoutMillis: Int64) throws {
    let timeout = try DevicePolicy.timeout(timeoutMillis)
    try maintenanceGuard(); try ready()
    guard state == .disconnected && transfer == nil else { throw bridgeError("busy", "A connection or transfer is active.") }
    stopScan(); peripherals.removeAll()
    let services = [CBUUID(string: QCSDKSERVERUUID1), CBUUID(string: QCSDKSERVERUUID2)]
    central?.retrieveConnectedPeripherals(withServices: services).forEach { discovered($0, name: $0.name, rssi: 0) }
    central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    let deadline = DispatchWorkItem { [weak self] in self?.stopScan() }
    scanDeadline = deadline; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
  }
  func stopScan() {
    scanDeadline?.cancel(); scanDeadline = nil
    if central?.isScanning == true { central?.stopScan(); emit(NativeEvent(kind: .scanStopped)) }
  }
  private func discovered(_ value: CBPeripheral, name: String?, rssi: Int64) {
    peripherals[value.identifier.uuidString] = value
    emit(NativeEvent(kind: .discovered, device: NativeDevice(id: value.identifier.uuidString, name: name, rssi: rssi)))
  }
  func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
    guard initialized, central.isScanning else { return }
    discovered(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name, rssi: RSSI.int64Value)
  }
  func connect(_ identifier: String, _ timeoutMillis: Int64, _ completion: @escaping (Result<Void, Error>) -> Void) {
    connectDevice(identifier, timeoutMillis, internalMaintenance: false, completion)
  }
  private func connectDevice(_ identifier: String, _ timeoutMillis: Int64, internalMaintenance: Bool, _ completion: @escaping (Result<Void, Error>) -> Void) {
    do {
      let timeout = try DevicePolicy.timeout(timeoutMillis)
      try ready()
      if !internalMaintenance && maintenanceToken != nil { throw bridgeError("busy", "Maintenance owns this device session.") }
      guard state == .disconnected, connectReply == nil, transfer == nil else { throw bridgeError("busy", "Wait for disconnection before connecting.") }
      guard let uuid = UUID(uuidString: identifier), let value = peripherals[identifier] ?? central?.retrievePeripherals(withIdentifiers: [uuid]).first else {
        throw bridgeError("invalid_argument", "Scan for this iOS peripheral before connecting.")
      }
      stopScan()
      let id = UUID(); connectId = id; connectReply = completion; peripheral = value
      connection(.connecting)
      let deadline = DispatchWorkItem { [weak self] in
        guard let self = self, self.connectId == id else { return }
        self.finishConnection(.failure(bridgeError("timeout", "HeyCyan connection timed out.")))
        self.disconnect()
      }
      connectDeadline = deadline; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
      central?.connect(value, options: nil)
    } catch { completion(.failure(error)) }
  }
  private func finishConnection(_ result: Result<Void, Error>) {
    connectDeadline?.cancel(); connectDeadline = nil; connectId = nil
    let callback = connectReply; connectReply = nil; callback?(result)
  }
  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard initialized, self.peripheral === peripheral, let id = connectId else { central.cancelPeripheralConnection(peripheral); return }
    QCSDKManager.shareInstance().remove(peripheral)
    QCSDKManager.shareInstance().add(peripheral) { [weak self] success in self?.onMain {
      guard let self = self, self.connectId == id, self.peripheral === peripheral else { return }
      if success { self.connection(.connected); self.finishConnection(.success(())) }
      else { self.finishConnection(.failure(bridgeError("device_error", "QCSDK could not register the peripheral."))); self.disconnect() }
    } }
  }
  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    guard self.peripheral === peripheral else { return }
    disconnected(error ?? bridgeError("connection_failed", "Bluetooth connection failed."))
  }
  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    guard self.peripheral === peripheral else { return }
    disconnected(error ?? bridgeError("disconnected", "The glasses disconnected."))
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    emit(NativeEvent(kind: .bluetooth, message: bluetoothLabel(central.state)))
    let reply = permissionReply; permissionReply = nil
    reply?(.success(availability()))
    if central.state != .poweredOn { disconnected(bridgeError("bluetooth_unavailable", "Bluetooth became unavailable.")) }
    // CoreBluetooth invalidates peripheral objects on reset; later lookups use retrievePeripherals.
    if central.state.rawValue < CBManagerState.poweredOff.rawValue { peripherals.removeAll() }
  }
  func disconnect() {
    guard VendorOwnership.shared.owns(self) else { return }
    stopScan()
    let error = bridgeError("cancelled", "Session disconnected by the application.")
    finishConnection(.failure(error)); cancelOperations(error)
    guard let value = peripheral else { connection(.disconnected); return }
    QCSDKManager.shareInstance().remove(value)
    if value.state == .disconnected { peripheral = nil; connection(.disconnected) }
    else { connection(.disconnecting); central?.cancelPeripheralConnection(value) }
  }
  private func cancelOperations(_ error: Error) {
    if !maintenanceReconnect {
      maintenanceCancel?(error)
      firmware?.interrupted(error); preview?.interrupted(error)
    }
    if let id = commandId { finish(id, .failure(error)) }
    let active = transfer; transfer = nil; active?.cancel(error)
  }
  private func disconnected(_ error: Error) {
    finishConnection(.failure(error)); cancelOperations(error)
    if initialized, let value = peripheral { QCSDKManager.shareInstance().remove(value) }
    peripheral = nil; connection(.disconnected)
  }
  func dispose() {
    let permission = permissionReply; permissionReply = nil
    permission?(.failure(bridgeError("cancelled", "Bridge disposed during permission request.")))
    if VendorOwnership.shared.owns(self) {
      firmware?.interrupted(bridgeError("cancelled", "Bridge disposed."), force: true); preview?.interrupted(bridgeError("cancelled", "Bridge disposed."))
      disconnect(); QCSDKManager.shareInstance().delegate = nil
      VendorOwnership.shared.release(self)
    }
    scanDeadline?.cancel(); central?.stopScan(); central?.delegate = nil; central = nil
    peripherals.removeAll(); initialized = false
  }
  private func finish(_ id: UUID, _ result: Result<NativeCommandReply, Error>) {
    onMain { [weak self] in
      guard let self = self, self.commandId == id else { return }
      self.commandId = nil; self.commandDeadline?.cancel(); self.commandDeadline = nil
      let callback = self.commandReply; self.commandReply = nil; callback?(result)
    }
  }
  func execute(_ request: NativeCommandRequest, _ completion: @escaping (Result<NativeCommandReply, Error>) -> Void) {
    var operation: UUID?
    do {
      try readyDevice()
      guard commandId == nil, transfer == nil else { throw bridgeError("busy", "A command or media transfer is active.") }
      let id = UUID(); operation = id; commandId = id; commandReply = completion
      let deadline = DispatchWorkItem { [weak self] in
        guard let self = self, self.commandId == id else { return }
        self.finish(id, .failure(bridgeError("timeout", "Command timed out; reconnect before retrying."))); self.disconnect()
      }
      commandDeadline = deadline
      DispatchQueue.main.asyncAfter(deadline: .now() + (request.command == .thumbnail ? 30 : 15), execute: deadline)
      let success: (NativeCommandReply) -> Void = { [weak self] value in self?.finish(id, .success(value)) }
      let failure: () -> Void = { [weak self] in self?.finish(id, .failure(bridgeError("device_error", "QCSDK rejected the command."))) }
      switch request.command {
      case .getDeviceBluetoothEnabled:
        QCSDKCmdCreator.getBTStatus { enabled, error in
          if error == nil { success(NativeCommandReply(enabled: enabled)) } else { failure() }
        }
      case .setDeviceBluetoothEnabled:
        guard let enabled = request.enabled else { throw bridgeError("invalid_argument", "Enabled is required.") }
        QCSDKCmdCreator.setBTStatus(enabled) { ok, error in if ok && error == nil { success(NativeCommandReply()) } else { failure() } }
      case .sendVoiceHeartbeat:
        QCSDKCmdCreator.sendVoiceHeartbeat { ok, error in if ok && error == nil { success(NativeCommandReply()) } else { failure() } }
      case .setAiSpeakMode:
        guard let code = request.aiSpeakMode, [1,2,3,4,5,6,241].contains(code), let mode = QGAISpeakMode(rawValue: Int(code)) else { throw bridgeError("invalid_argument", "Invalid AI speaking-state hint.") }
        QCSDKCmdCreator.setAISpeekModel(mode) { ok, error in if ok && error == nil { success(NativeCommandReply()) } else { failure() } }
      case .deviceInfo:
        QCSDKCmdCreator.getDeviceVersionInfoSuccess({ hardware, firmware, wifiHardware, wifiFirmware in
          success(NativeCommandReply(info: NativeDeviceInfo(hardware: hardware, firmware: firmware, wifiHardware: wifiHardware, wifiFirmware: wifiFirmware)))
        }, fail: failure)
      case .battery:
        QCSDKCmdCreator.getDeviceBattery({ [weak self] percent, charging in
          guard (0...100).contains(percent) else { failure(); return }
          let battery = NativeBattery(percent: Int64(percent), charging: charging)
          self?.onMain { if self?.commandId == id { self?.emit(NativeEvent(kind: .battery, battery: battery)) } }
          success(NativeCommandReply(battery: battery))
        }, fail: failure)
      case .syncTime:
        QCSDKCmdCreator.setupDeviceDateTime { ok, error in if ok && error == nil { success(NativeCommandReply()) } else { failure() } }
      case .deviceMacAddress:
        QCSDKCmdCreator.getDeviceMacAddressSuccess({ value in
          guard let value = value, let address = DevicePolicy.macAddress(value) else { failure(); return }
          success(NativeCommandReply(address: address))
        }, fail: failure)
      case .mediaSummary:
        QCSDKCmdCreator.getDeviceMedia({ photos, videos, audio, _ in
          guard photos >= 0 && videos >= 0 && audio >= 0 else { failure(); return }
          success(NativeCommandReply(media: NativeMediaSummary(photos: Int64(photos), videos: Int64(videos), audio: Int64(audio))))
        }, fail: failure)
      case .takePhoto, .startVideo, .stopVideo, .startAudio, .stopAudio, .takeAiPhoto,
        .findDevice, .startSpeechRecognition, .stopSpeechRecognition, .startSpeaking, .stopSpeaking, .startTranslation, .stopTranslation:
        let mode: QCOperatorDeviceMode
        switch request.command {
        case .takePhoto: mode = .photo; case .startVideo: mode = .video; case .stopVideo: mode = .videoStop
        case .startAudio: mode = .audio; case .stopAudio: mode = .audioStop; case .takeAiPhoto: mode = .aiPhoto
        case .findDevice: mode = .findDevice; case .startSpeechRecognition: mode = .speechRecognition
        case .stopSpeechRecognition: mode = .speechRecognitionStop; case .startSpeaking: mode = .speakStart
        case .stopSpeaking: mode = .speakStop; case .startTranslation: mode = .translateStart; case .stopTranslation: mode = .translateStop
        default: throw bridgeError("unsupported", "Unsupported device mode.")
        }
        QCSDKCmdCreator.setDeviceMode(mode, success: { success(NativeCommandReply()) }, fail: { [weak self] code in self?.finish(id, .failure(bridgeError("device_error", "Device rejected capture command (mode=\(code))."))) })
      case .thumbnail:
        QCSDKCmdCreator.getThumbnail(0, success: { data, _, _ in
          guard !data.isEmpty && data.count <= 8 * 1024 * 1024 else { failure(); return }
          success(NativeCommandReply(image: FlutterStandardTypedData(bytes: data)))
        }, fail: failure)
      case .getVolume:
        QCSDKCmdCreator.getVolumeWithFinished { ok, error, value in
          guard ok && error == nil, let volume = value as? QCVolumeInfoModel else { failure(); return }
          success(NativeCommandReply(volume: Self.volume(volume)))
        }
      case .setVolume:
        guard let volume = request.volume else { throw bridgeError("invalid_argument", "Volume is required.") }
        try Self.validateVolume(volume)
        let value = QCVolumeInfoModel()
        guard let mode = QCVolumeMode(rawValue: Int(volume.mode)) else { throw bridgeError("invalid_argument", "Unsupported volume mode.") }
        value.mode = mode
        value.musicMin = Int(volume.musicMin); value.musicMax = Int(volume.musicMax); value.musicCurrent = Int(volume.music)
        value.callMin = Int(volume.callMin); value.callMax = Int(volume.callMax); value.callCurrent = Int(volume.call)
        value.systemMin = Int(volume.systemMin); value.systemMax = Int(volume.systemMax); value.systemCurrent = Int(volume.system)
        QCSDKCmdCreator.setVolume(value) { ok, error, _ in if ok && error == nil { success(NativeCommandReply()) } else { failure() } }
      case .getVideoSettings, .getAudioSettings:
        let result: (Int, Int) -> Void = { angle, duration in success(NativeCommandReply(recording: NativeRecordingSettings(durationSeconds: Int64(duration), angle: Int64(angle)))) }
        if request.command == .getVideoSettings { QCSDKCmdCreator.getVideoInfoSuccess(result, fail: failure) }
        else { QCSDKCmdCreator.getAudioInfoSuccess(result, fail: failure) }
      case .setVideoSettings, .setAudioSettings:
        guard let value = request.recording else { throw bridgeError("invalid_argument", "Recording settings are required.") }
        let angle = value.angle ?? 0
        guard (1...65535).contains(value.durationSeconds), (0...255).contains(angle) else { throw bridgeError("invalid_argument", "Invalid recording settings.") }
        if request.command == .setVideoSettings { QCSDKCmdCreator.setVideoInfo(Int(angle), duration: Int(value.durationSeconds), success: { success(NativeCommandReply()) }, fail: failure) }
        else { QCSDKCmdCreator.setAudioInfo(Int(angle), duration: Int(value.durationSeconds), success: { success(NativeCommandReply()) }, fail: failure) }
      case .getVoiceWakeup, .getWearingDetection:
        let result: (Bool, Error?, Any?) -> Void = { ok, error, value in
          guard ok && error == nil, let flag = value as? NSNumber else { failure(); return }
          success(NativeCommandReply(enabled: flag.boolValue))
        }
        if request.command == .getVoiceWakeup { QCSDKCmdCreator.getVoiceWakeup(finished: result) }
        else { QCSDKCmdCreator.getWearingDetection(finished: result) }
      case .setVoiceWakeup, .setWearingDetection:
        guard let enabled = request.enabled else { throw bridgeError("invalid_argument", "Enabled is required.") }
        let result: (Bool, Error?, Any?) -> Void = { ok, error, _ in if ok && error == nil { success(NativeCommandReply(enabled: enabled)) } else { failure() } }
        if request.command == .setVoiceWakeup { QCSDKCmdCreator.setVoiceWakeup(enabled, finished: result) }
        else { QCSDKCmdCreator.setWearingDetection(enabled, finished: result) }
      }
    } catch { if let id = operation { finish(id, .failure(error)) } else { completion(.failure(error)) } }
  }
  private static func volume(_ v: QCVolumeInfoModel) -> NativeVolume {
    NativeVolume(mode: Int64(v.mode.rawValue), musicMin: Int64(v.musicMin), musicMax: Int64(v.musicMax), music: Int64(v.musicCurrent), callMin: Int64(v.callMin), callMax: Int64(v.callMax), call: Int64(v.callCurrent), systemMin: Int64(v.systemMin), systemMax: Int64(v.systemMax), system: Int64(v.systemCurrent))
  }
  private static func validateVolume(_ v: NativeVolume) throws {
    guard (1...3).contains(v.mode), [(v.musicMin, v.musicMax, v.music), (v.callMin, v.callMax, v.call), (v.systemMin, v.systemMax, v.system)].allSatisfy({ min, max, value in min >= 0 && max <= 255 && max >= min && (min...max).contains(value) }) else { throw bridgeError("invalid_argument", "Invalid volume range.") }
  }
  func didUpdateBatteryLevel(_ battery: Int, charging: Bool) {
    onMain { [weak self] in guard let self = self, self.initialized, self.state == .connected, (0...100).contains(battery) else { return }
      self.emit(NativeEvent(kind: .battery, battery: NativeBattery(percent: Int64(battery), charging: charging)))
    }
  }
  func didUpdateMedia(withPhotoCount photo: Int, videoCount video: Int, audioCount audio: Int, type: Int) {
    onMain { [weak self] in guard let self = self, self.initialized, self.state == .connected, photo >= 0, video >= 0, audio >= 0 else { return }
      self.emit(NativeEvent(kind: .mediaChanged, media: NativeMediaSummary(photos: Int64(photo), videos: Int64(video), audio: Int64(audio))))
    }
  }
  func didReceiveAIChatImageData(_ imageData: Data) {
    onMain { [weak self] in
      guard let self = self, self.initialized, self.state == .connected else { return }
      guard !imageData.isEmpty, imageData.count <= 8 * 1024 * 1024 else {
        self.emit(NativeEvent(kind: .error, code: "invalid_response", message: "QCSDK returned an empty or oversized photo payload.")); return
      }
      self.emit(NativeEvent(kind: .photoReady, image: FlutterStandardTypedData(bytes: imageData)))
    }
  }
  func beginTransfer(_ milliseconds: Int64, _ completion: @escaping (Result<NativeTransfer, Error>) -> Void) {
    do {
      let timeout = try DevicePolicy.timeout(milliseconds); try readyDevice()
      guard commandId == nil, transfer == nil else { throw bridgeError("busy", "A command or media transfer is active.") }
      guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") as? String, !usage.isEmpty else { throw bridgeError("configuration_error", "The host must provide NSLocalNetworkUsageDescription and the Hotspot Configuration entitlement.") }
      let manager = HeyCyanMediaTransfer(emit: emit) { [weak self] error in
        // cancelOperations clears transfer before cancelling; skip the re-entrant disconnect.
        guard let self = self, self.transfer != nil else { return }
        self.transfer = nil
        if error != nil { self.disconnect() }
      }
      transfer = manager; manager.begin(timeout, completion)
    } catch { completion(.failure(error)) }
  }
  private func maintenanceGuard() throws {
    if maintenanceToken != nil { throw bridgeError("busy", "Maintenance owns this device session.") }
    if try MaintenanceJournal().read() != nil { throw bridgeError("recovery_required", "Reconcile maintenance or acknowledge validated external preview exit first.") }
  }
  private func foreground() throws {
    guard UIApplication.shared.applicationState == .active else { throw bridgeError("foreground_required", "Maintenance requires the active foreground application.") }
  }
  private func maintenanceReady() throws {
    try readyDevice(); try foreground()
    guard commandId == nil, transfer == nil else { throw bridgeError("busy", "A command or transfer is active.") }
    guard let usage = Bundle.main.object(forInfoDictionaryKey: "NSLocalNetworkUsageDescription") as? String, !usage.isEmpty else { throw bridgeError("configuration_error", "The host must provide local network usage and the signed Hotspot Configuration entitlement.") }
  }
  func prepareFirmware(_ profileId: String, _ wifi: String, _ ble: String, _ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    do {
      let profile = try MaintenancePolicy.profile(profileId, "firmware"); try maintenanceReady()
      guard let device = peripheral?.identifier.uuidString else { throw bridgeError("not_connected", "Device identity unavailable.") }
      try MaintenancePolicy.requireDevice(profile, device)
      let token = UUID(); maintenanceToken = token
      let manager = HeyCyanFirmwareUpdate(device: device, profile: profile, emit: emit, reconnect: reconnectMaintenance) { [weak self] _ in
        guard self?.maintenanceToken == token else { return }; self?.firmware = nil; self?.maintenanceToken = nil
      }
      firmware = manager; manager.prepare(wifiPath: wifi, blePath: ble, completion: completion)
    } catch { completion(.failure(error)) }
  }
  func startFirmware(_ id: String, _ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    do {
      try foreground(); try ready()
      guard let firmware = firmware, firmware.id == id else { throw bridgeError("invalid_update", "No matching prepared update.") }
      firmware.start(completion)
    } catch { completion(.failure(error)) }
  }
  func cancelFirmware(_ id: String, _ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    guard let firmware = firmware, firmware.id == id else { completion(.failure(bridgeError("invalid_update", "No matching update."))); return }
    firmware.cancel(completion)
  }
  private func reconnectMaintenance(_ completion: @escaping (Result<Void, Error>) -> Void) {
    guard let active = firmware else { completion(.failure(bridgeError("not_connected", "Lost update identity."))); return }
    let expected = active.id, device = active.device; maintenanceReconnect = true; disconnect()
    let expires = Date().addingTimeInterval(10)
    func poll() {
      guard self.firmware?.id == expected else { self.maintenanceReconnect = false; return }
      if self.state == .disconnected {
        self.connectDevice(device, 30000, internalMaintenance: true) { result in self.maintenanceReconnect = false; completion(result) }
      } else if Date() >= expires {
        self.maintenanceReconnect = false; completion(.failure(bridgeError("timeout", "BLE disconnection did not complete.")))
      } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll) }
    }
    poll()
  }
  private func freshMaintenanceInfo(_ token: UUID, _ completion: @escaping (Result<NativeDeviceInfo, Error>) -> Void) {
    var resolved = false
    let finish: (Result<NativeDeviceInfo, Error>) -> Void = { result in
      guard !resolved, self.maintenanceToken == token else { return }; resolved = true
      self.maintenanceDeadline?.cancel(); self.maintenanceDeadline = nil; self.maintenanceCancel = nil
      completion(result)
    }
    maintenanceCancel = { finish(.failure($0)) }
    let deadline = DispatchWorkItem { finish(.failure(bridgeError("timeout", "Fresh maintenance versions timed out."))); self.disconnect() }
    maintenanceDeadline = deadline; DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: deadline)
    QCSDKCmdCreator.getDeviceVersionInfoSuccess({ h, f, wh, wf in self.onMain {
      finish(.success(NativeDeviceInfo(hardware: h, firmware: f, wifiHardware: wh, wifiFirmware: wf)))
    } }, fail: { self.onMain { finish(.failure(bridgeError("invalid_response", "Fresh versions unavailable."))) } })
  }
  func reconcile(_ previewExit: String?, recoveryId: String? = nil, _ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    do {
      try ready(); try foreground()
      guard state == .connected, maintenanceToken == nil, commandId == nil, transfer == nil else { throw bridgeError("busy", "Reconnect the same idle device before reconciliation.") }
      guard let saved = try MaintenanceJournal().read() else { throw bridgeError("invalid_update", "No recovery record.") }
      guard peripheral?.identifier.uuidString == saved.deviceId else { throw bridgeError("wrong_device", "Recovery belongs to another device.") }
      guard previewExit == nil ? !saved.phase.hasPrefix("preview") : previewExit == saved.id && saved.phase == "preview_external_exit_required" else { throw bridgeError("invalid_update", "Use the matching firmware recovery or preview acknowledgement.") }
      let profile = try MaintenancePolicy.profile(saved.profileId, previewExit == nil ? "firmware" : "preview")
      try MaintenancePolicy.requireDevice(profile, peripheral?.identifier.uuidString ?? "")
      let token = UUID(); maintenanceToken = token
      freshMaintenanceInfo(token) { result in
        defer { if self.maintenanceToken == token { self.maintenanceToken = nil } }
        do {
          let info = try result.get()
          let target = previewExit == nil && MaintenancePolicy.matches(profile, info, target: true)
          guard target || MaintenancePolicy.matches(profile, info) else { throw bridgeError("recovery_required", "Partial or unknown firmware pair; use the validated recovery procedure.") }
          if previewExit == nil { try MaintenancePolicy.recoveryAcknowledgement(saved, target: target, id: recoveryId) }
          try MaintenanceJournal().clear()
          let directory = MaintenanceJournal.directory.appendingPathComponent(saved.id, isDirectory: true)
          if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
          let status = NativeMaintenanceStatus(id: saved.id, profileId: saved.profileId, deviceId: saved.deviceId, phase: previewExit != nil ? "preview_exit_acknowledged" : target ? "completed" : "reconciled_original", requiresRecovery: false, cancellable: false, message: previewExit != nil ? "Host acknowledged external exit; versions match. Device idle was not independently observed." : "Fresh versions reconciled; recovery was acknowledged when required. Idle was not independently observed; no flash replayed.")
          self.emit(NativeEvent(kind: .maintenance, maintenance: status)); completion(.success(status))
        } catch { completion(.failure(error)) }
      }
    } catch { completion(.failure(error)) }
  }
  func beginPreview(_ profileId: String, _ ssid: String?, _ password: String?, _ milliseconds: Int64, _ completion: @escaping (Result<NativePreview, Error>) -> Void) {
    do {
      let timeout = try DevicePolicy.timeout(milliseconds), profile = try MaintenancePolicy.profile(profileId, "preview"); try maintenanceReady()
      guard let device = peripheral?.identifier.uuidString else { throw bridgeError("not_connected", "Device identity unavailable.") }
      try MaintenancePolicy.requireDevice(profile, peripheral?.identifier.uuidString ?? "")
      let token = UUID(); maintenanceToken = token
      freshMaintenanceInfo(token) { result in
        do {
          guard MaintenancePolicy.matches(profile, try result.get()), self.peripheral?.identifier.uuidString == device else { throw bridgeError("firmware_incompatible", "Exact validated preview versions required.") }
          try self.foreground()
          let manager = HeyCyanPreview(device: device, profile: profile, textures: self.textures, emit: self.emit) { [weak owner = self] _ in
            guard owner?.maintenanceToken == token else { return }; owner?.preview = nil; owner?.maintenanceToken = nil
          }
          self.preview = manager; manager.begin(ssid: ssid, password: password, timeout: timeout, completion: completion)
        } catch { self.maintenanceToken = nil; completion(.failure(error)) }
      }
    } catch { completion(.failure(error)) }
  }
  func endPreview(_ id: String, _ completion: @escaping (Result<Void, Error>) -> Void) {
    guard let preview = preview, preview.id == id else { completion(.failure(bridgeError("invalid_preview", "No matching preview."))); return }
    preview.end(completion)
  }
  func didUpdateWiFiUpgradeProgress(withDownload download: Int, upgrade1: Int, upgrade2: Int) {
    onMain { self.firmware?.wifiProgress(download, upgrade1, upgrade2) }
  }
  func didReceiveWiFiUpgradeResult(_ success: Bool) { onMain { self.firmware?.wifiResult(success) } }
  func download(_ id: String, _ name: String, _ completion: @escaping (Result<NativeMediaFile, Error>) -> Void) {
    guard let transfer = transfer, transfer.id == id else { completion(.failure(bridgeError("invalid_transfer", "No matching media session."))); return }
    transfer.download(name, completion)
  }
  func endTransfer(_ id: String, _ completion: @escaping (Result<Void, Error>) -> Void) {
    guard let transfer = transfer, transfer.id == id else { completion(.failure(bridgeError("invalid_transfer", "No matching media session."))); return }
    transfer.end(completion)
  }
}
#endif
