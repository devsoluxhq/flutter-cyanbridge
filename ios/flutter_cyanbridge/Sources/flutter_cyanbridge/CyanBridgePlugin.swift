// SPDX-License-Identifier: Apache-2.0
import Flutter
import UIKit

func bridgeError(_ code: String, _ message: String) -> PigeonError {
  PigeonError(code: code, message: message, details: nil)
}

public final class CyanBridgePlugin: NSObject, FlutterPlugin, CyanBridgeHostApi {
  private var channel: FlutterMethodChannel?
  private var events: CyanBridgeFlutterApi?
  #if !targetEnvironment(simulator)
  private var driver: HeyCyanDriver?
  private var textures: FlutterTextureRegistry!
  private func native() -> HeyCyanDriver {
    if let driver = driver { return driver }
    let driver = HeyCyanDriver(textures: textures) { [weak self] event in self?.emit(event) }
    self.driver = driver
    return driver
  }
  #endif
  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = CyanBridgePlugin()
    let messenger = registrar.messenger()
    #if !targetEnvironment(simulator)
    instance.textures = registrar.textures()
    #endif
    // Flutter only invokes detachFromEngine for a published plugin instance.
    registrar.publish(instance)
    instance.events = CyanBridgeFlutterApi(binaryMessenger: messenger)
    CyanBridgeHostApiSetup.setUp(binaryMessenger: messenger, api: instance)
    let channel = FlutterMethodChannel(name: "com.devsolux.cyanbridge/methods", binaryMessenger: messenger)
    instance.channel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
  }
  private func emit(_ event: NativeEvent) {
    DispatchQueue.main.async { [weak self] in
      self?.events?.onEvent(event: event) { _ in /* The Dart handler can be detached during shutdown. */ }
    }
  }
  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "getPlatformVersion" { result("iOS " + UIDevice.current.systemVersion) }
    else { result(FlutterMethodNotImplemented) }
  }
  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    dispose()
    CyanBridgeHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
    channel?.setMethodCallHandler(nil); channel = nil; events = nil
  }
  func getAvailability() throws -> NativeAvailability {
    #if targetEnvironment(simulator)
    return NativeAvailability(sdkAvailable: false, bluetoothState: "unsupported", missingPermissions: [], commands: [], mediaTransfer: false,
      reason: "The bundled QCSDK supports physical iOS devices only. A genuine vendor simulator binary is required for simulator device transport.")
    #else
    return native().availability()
    #endif
  }
  func requestPermissions(mediaTransfer: Bool, completion: @escaping (Result<NativeAvailability, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(Result { try getAvailability() })
    #else
    native().requestPermissions(completion)
    #endif
  }
  func initialize() throws {
    #if targetEnvironment(simulator)
    throw unavailable()
    #else
    try native().initialize()
    #endif
  }
  func startScan(timeoutMillis: Int64) throws {
    #if targetEnvironment(simulator)
    throw unavailable()
    #else
    try native().startScan(timeoutMillis)
    #endif
  }
  func stopScan() throws {
    #if !targetEnvironment(simulator)
    driver?.stopScan()
    #endif
  }
  func connect(deviceId: String, timeoutMillis: Int64, completion: @escaping (Result<Void, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().connect(deviceId, timeoutMillis, completion)
    #endif
  }
  func disconnect() throws {
    #if !targetEnvironment(simulator)
    driver?.disconnect()
    #endif
  }
  func execute(request: NativeCommandRequest, completion: @escaping (Result<NativeCommandReply, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().execute(request, completion)
    #endif
  }
  func beginMediaTransfer(timeoutMillis: Int64, completion: @escaping (Result<NativeTransfer, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().beginTransfer(timeoutMillis, completion)
    #endif
  }
  func downloadMedia(transferId: String, fileName: String, completion: @escaping (Result<NativeMediaFile, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().download(transferId, fileName, completion)
    #endif
  }
  func endMediaTransfer(transferId: String, completion: @escaping (Result<Void, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().endTransfer(transferId, completion)
    #endif
  }
  func getValidationProfiles() throws -> [String] { try MaintenancePolicy.profiles().map(\.id) }
  func getRecoveryStatus() throws -> NativeMaintenanceStatus? { try MaintenanceJournal().read() }
  func prepareFirmwareUpdate(profileId: String, wifiPath: String, blePath: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().prepareFirmware(profileId, wifiPath, blePath, completion)
    #endif
  }
  func startFirmwareUpdate(id: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().startFirmware(id, completion)
    #endif
  }
  func cancelFirmwareUpdate(id: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().cancelFirmware(id, completion)
    #endif
  }
  func reconcileFirmwareUpdate(completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().reconcile(nil, completion)
    #endif
  }
  func confirmFirmwareRecovery(id: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().reconcile(nil, recoveryId: id, completion)
    #endif
  }
  func confirmPreviewExit(id: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().reconcile(id, completion)
    #endif
  }
  func beginPreview(profileId: String, ssid: String?, password: String?, timeoutMillis: Int64, completion: @escaping (Result<NativePreview, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().beginPreview(profileId, ssid, password, timeoutMillis, completion)
    #endif
  }
  func endPreview(id: String, completion: @escaping (Result<Void, Error>) -> Void) {
    #if targetEnvironment(simulator)
    completion(.failure(unavailable()))
    #else
    native().endPreview(id, completion)
    #endif
  }
  func dispose() {
    #if !targetEnvironment(simulator)
    driver?.dispose(); driver = nil
    #endif
  }
  private func unavailable() -> PigeonError { bridgeError("sdk_unavailable", "HeyCyan device operations require a physical iOS device with the bundled QCSDK.") }
}
