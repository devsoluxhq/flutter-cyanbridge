// SPDX-License-Identifier: Apache-2.0
import Foundation

struct DevicePolicy {
  static func macAddress(_ value: String) -> String? {
    guard value.range(of: "^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$", options: .regularExpression) != nil else { return nil }
    return value.uppercased()
  }
  static func currentTask(_ callback: URLSessionTask, active: URLSessionTask?) -> Bool {
    active === callback
  }
  static func safeName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 255 && name != "." && name != ".." &&
      !name.unicodeScalars.contains { $0.value < 32 || $0.value == 127 || $0 == "/" || $0 == "\\" }
  }
  static func manifest(_ data: Data) throws -> [String] {
    guard data.count <= 1_048_576, let text = String(data: data, encoding: .utf8) else { throw bridgeError("invalid_manifest", "Invalid or oversized UTF-8 manifest.") }
    let names = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard names.count <= 5000, names.allSatisfy(safeName) else { throw bridgeError("invalid_manifest", "Unsafe or excessive media filenames.") }
    var seen = Set<String>()
    return names.filter { seen.insert($0).inserted }
  }
  static func ipv4(_ text: String) -> Bool {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    // Canonical dotted decimal only: "0" is valid, leading zeros such as "01" are not.
    guard parts.count == 4, parts.allSatisfy({ !$0.isEmpty && ($0 == "0" || $0.first != "0") && $0.allSatisfy(\.isNumber) && (0...255).contains(Int($0) ?? -1) }), let first = Int(parts[0]), let second = Int(parts[1]) else { return false }
    return first == 10 || (first == 192 && second == 168) || (first == 172 && (16...31).contains(second)) || (first == 169 && second == 254)
  }
  static func timeout(_ milliseconds: Int64) throws -> TimeInterval {
    guard (1000...120000).contains(milliseconds) else { throw bridgeError("invalid_argument", "Timeout must be 1–120 seconds.") }
    return Double(milliseconds) / 1000
  }
}

/// A process-wide vendor singleton can have only one owning engine.
final class VendorOwnership {
  static let shared = VendorOwnership()
  private weak var owner: AnyObject?
  func acquire(_ candidate: AnyObject) -> Bool {
    guard owner == nil || owner === candidate else { return false }
    owner = candidate; return true
  }
  func owns(_ candidate: AnyObject) -> Bool { owner === candidate }
  func release(_ candidate: AnyObject) { if owner === candidate { owner = nil } }
}
