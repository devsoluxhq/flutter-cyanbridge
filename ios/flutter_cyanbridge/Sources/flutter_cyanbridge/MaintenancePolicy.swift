// SPDX-License-Identifier: Apache-2.0
import Foundation
import CryptoKit

struct ValidationProfile {
  let data: [String: Any]
  var id: String { data["id"] as? String ?? "" }
  func feature(_ name: String) throws -> [String: Any] {
    guard let value = data[name] as? [String: Any] else { throw bridgeError("hardware_validation_required", "No validated \(name) capability in this profile.") }; return value
  }
}
struct MaintenancePolicy {
  static let sdkHash = "a6b8b9f8158d38de1fe26e8fbd153a6bb6cd6f780d8a2a5903f2cc695b9696a6"
  static func profiles() throws -> [ValidationProfile] {
    guard let url = Bundle.main.url(forResource: "cyanbridge-validation", withExtension: "json") else { return [] }
    let bytes = try Data(contentsOf: url)
    guard bytes.count <= 262144 else { throw bridgeError("validation_invalid", "Validation bundle exceeds 256 KiB.") }
    return try parse(bytes, platform: "ios", hash: sdkHash)
  }
  static func parse(_ bytes: Data, platform: String, hash: String) throws -> [ValidationProfile] {
    guard let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any], try number(root, "schemaVersion") == 1,
      root["platform"] as? String == platform, root["sdkSha256"] as? String == hash,
      let values = root["profiles"] as? [[String: Any]], values.count <= 100 else { throw bridgeError("validation_invalid", "Validation bundle does not match this SDK/platform.") }
    let result = values.map { ValidationProfile(data: $0) }
    guard Set(result.map(\.id)).count == result.count else { throw bridgeError("validation_invalid", "Duplicate profile ID.") }; return result
  }
  static func profile(_ id: String, _ feature: String) throws -> ValidationProfile {
    guard let p = try profiles().first(where: { $0.id == id }) else { throw bridgeError("hardware_validation_required", "Bundle an exact, reviewed cyanbridge-validation.json hardware profile first.") }
    try validate(p, feature: feature); return p
  }
  static func text(_ data: [String: Any], _ key: String) throws -> String {
    guard let value = data[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.count <= 4096 else { throw bridgeError("validation_invalid", "Missing or oversized \(key).") }; return value
  }
  static func number(_ data: [String: Any], _ key: String) throws -> Int64 {
    guard let n = data[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue.rounded() == n.doubleValue, n.doubleValue >= -9223372036854775808, n.doubleValue < 9223372036854775808 else { throw bridgeError("validation_invalid", "Invalid integer \(key).") }; return n.int64Value
  }
  static func validate(_ p: ValidationProfile, feature: String, now: Date = Date()) throws {
    guard try text(p.data, "id").range(of: "^[A-Za-z0-9_.-]{1,128}$", options: .regularExpression) != nil else { throw bridgeError("validation_invalid", "Invalid profile ID.") }
    _ = try text(p.data, "model"); _ = try text(p.data, "validationEvidence")
    guard try number(p.data, "expiresAtMillis") > Int64(now.timeIntervalSince1970 * 1000), let device = p.data["device"] as? [String: Any] else { throw bridgeError("hardware_validation_required", "Validation expired or has no device versions.") }
    guard let ids = p.data["deviceIds"] as? [String], (1...100).contains(ids.count), ids.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw bridgeError("validation_invalid", "Validated physical iOS peripheral identifiers are required.") }
    for key in ["hardware", "firmware", "wifiHardware", "wifiFirmware"] { _ = try text(device, key) }
    let f = try p.feature(feature)
    if feature == "firmware" {
      for key in ["recoveryEvidence", "compatibilityEvidence", "authenticityEvidence", "protocolEvidence", "targetWifi", "targetBle"] { _ = try text(f, key) }
      guard f["targetWifi"] as? String != device["wifiFirmware"] as? String, f["targetBle"] as? String != device["firmware"] as? String else { throw bridgeError("validation_invalid", "Both paired target versions must differ from their base versions so readback can distinguish partial updates.") }
      for chip in ["wifi", "ble"] {
        let hash = try text(f, "\(chip)Sha256"), size = try number(f, "\(chip)Bytes")
        guard hash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
          size > 0, size <= (chip == "ble" ? 12288000 : 512 * 1024 * 1024) else { throw bridgeError("validation_invalid", "Invalid firmware size/hash.") }
      }
      guard try (1...100).contains(number(f, "minimumBattery")), f["chargingRequired"].map({ CFGetTypeID($0 as CFTypeRef) == CFBooleanGetTypeID() }) == true,
        try (0...1).contains(number(f, "dfuBandType")) else { throw bridgeError("validation_invalid", "Power policy and validated DFU bank type are required.") }
    } else {
      for key in ["activationEvidence", "exitEvidence", "networkEvidence", "ssid"] { _ = try text(f, key) }
      let path = try text(f, "path")
      guard f["activation"] as? String == "external", f["codec"] as? String == "H264", f["transport"] as? String == "tcp",
        path.range(of: "^/[A-Za-z0-9_./-]*$", options: .regularExpression) != nil, !path.contains(".."),
        try (1...65535).contains(number(f, "port")) else { throw bridgeError("unsupported", "Only validated external H264 RTSP/TCP preview is supported.") }
    }
  }
  static func matches(_ p: ValidationProfile, _ v: NativeDeviceInfo, target: Bool = false) -> Bool {
    guard let d = p.data["device"] as? [String: Any] else { return false }
    let f = p.data["firmware"] as? [String: Any] ?? [:]
    return d["hardware"] as? String == v.hardware && d["wifiHardware"] as? String == v.wifiHardware &&
      (target ? f["targetBle"] : d["firmware"]) as? String == v.firmware &&
      (target ? f["targetWifi"] : d["wifiFirmware"]) as? String == v.wifiFirmware
  }
  static func recoveryAcknowledgement(_ saved: NativeMaintenanceStatus, target: Bool, id: String?) throws {
    if let id = id, id != saved.id { throw bridgeError("invalid_update", "Recovery acknowledgement belongs to another operation.") }
    if saved.requiresRecovery && !target && id == nil { throw bridgeError("recovery_confirmation_required", "Original versions do not prove OTA stopped. Perform the validated recovery procedure, then explicitly acknowledge it.") }
  }
  static func requireDevice(_ p: ValidationProfile, _ id: String) throws {
    guard let ids = p.data["deviceIds"] as? [String], ids.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else { throw bridgeError("hardware_validation_required", "This physical device has no acceptance record in the selected profile.") }
  }
  static func stage(_ path: String, to target: URL, bytes: Int64, hash: String) throws {
    let source = URL(fileURLWithPath: path)
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard path.hasPrefix("/"), values.isRegularFile == true, Int64(values.fileSize ?? -1) == bytes else { throw bridgeError("artifact_invalid", "Artifact size/type differs from the approved file.") }
    guard FileManager.default.createFile(atPath: target.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { throw bridgeError("io_error", "Cannot create staged image.") }
    do {
      let input = try FileHandle(forReadingFrom: source), output = try FileHandle(forWritingTo: target)
      defer { try? input.close(); try? output.close() }
      var digest = SHA256(), total: Int64 = 0
      while let block = try input.read(upToCount: 65536), !block.isEmpty {
        total += Int64(block.count)
        guard total <= bytes else { throw bridgeError("artifact_invalid", "Artifact changed while staging.") }
        digest.update(data: block); try output.write(contentsOf: block)
      }
      try output.synchronize()
      guard total == bytes, digest.finalize().map({ String(format: "%02x", $0) }).joined() == hash else { throw bridgeError("artifact_invalid", "Artifact hash does not match the approved image.") }
    } catch { try? FileManager.default.removeItem(at: target); throw error }
  }
  static func crc16(_ bytes: Data) -> UInt16 {
    var crc: UInt16 = 0xffff
    for byte in bytes { crc ^= UInt16(byte); for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xa001 : crc >> 1 } }
    return crc
  }
}
final class MaintenanceJournal {
  static var directory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CyanBridgeMaintenance", isDirectory: true)
  }
  private let storage: URL
  init(directory: URL = MaintenanceJournal.directory) { storage = directory }
  private var file: URL { storage.appendingPathComponent("journal.json") }
  func read() throws -> NativeMaintenanceStatus? {
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    do {
      let bytes = try Data(contentsOf: file)
      guard bytes.count <= 16384, let d = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
        let id = d["id"] as? String, UUID(uuidString: id) != nil, let profile = d["profileId"] as? String,
        let device = d["deviceId"] as? String, let phase = d["phase"] as? String,
        !profile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !device.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !phase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let recovery = d["requiresRecovery"] as? NSNumber, CFGetTypeID(recovery) == CFBooleanGetTypeID() else { throw bridgeError("recovery_required", "Invalid maintenance journal.") }
      return NativeMaintenanceStatus(id: id, profileId: profile, deviceId: device, phase: phase, requiresRecovery: recovery.boolValue, cancellable: false, message: d["message"] as? String)
    } catch { throw bridgeError("recovery_required", "Unreadable journal; preserve it and use the documented recovery procedure.") }
  }
  func write(_ s: NativeMaintenanceStatus) throws {
    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    var directory = storage; var values = URLResourceValues(); values.isExcludedFromBackup = true; try directory.setResourceValues(values)
    let d: [String: Any] = ["id": s.id, "profileId": s.profileId, "deviceId": s.deviceId, "phase": s.phase, "requiresRecovery": s.requiresRecovery, "message": s.message ?? ""]
    try JSONSerialization.data(withJSONObject: d).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
  func clear() throws { if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) } }
}
