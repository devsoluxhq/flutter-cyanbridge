// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network
import Darwin

/// Resolves the phone address only on its actual Wi-Fi interface and subnet mask.
func maintenanceLocalAddress(peer: String) throws -> String {
  guard DevicePolicy.ipv4(peer) else { throw bridgeError("network_error", "Invalid device address.") }
  var target = in_addr(); guard inet_pton(AF_INET, peer, &target) == 1 else { throw bridgeError("network_error", "Invalid IPv4 address.") }
  var head: UnsafeMutablePointer<ifaddrs>?
  guard getifaddrs(&head) == 0 else { throw bridgeError("network_error", "Cannot inspect Wi-Fi interface.") }
  defer { freeifaddrs(head) }
  var cursor = head; var candidates: [String] = []
  while let node = cursor {
    defer { cursor = node.pointee.ifa_next }
    guard String(cString: node.pointee.ifa_name) == "en0", let address = node.pointee.ifa_addr,
      address.pointee.sa_family == UInt8(AF_INET), let mask = node.pointee.ifa_netmask else { continue }
    let a = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
    let m = UnsafeRawPointer(mask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
    guard (a.s_addr & m.s_addr) == (target.s_addr & m.s_addr), a.s_addr != target.s_addr else { continue }
    var value = a, buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    if inet_ntop(AF_INET, &value, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil { candidates.append(String(cString: buffer)) }
  }
  guard candidates.count == 1 else { throw bridgeError("network_error", "No unambiguous local Wi-Fi address for the validated glasses hotspot.") }
  return candidates[0]
}

final class FirmwareHttpServer {
  private let file: URL, local: String, peer: String
  private let queue = DispatchQueue(label: "com.devsolux.cyanbridge.firmware-http")
  private var listener: NWListener?
  private var connection: NWConnection?
  private var input: FileHandle?
  private var stopped = false
  private var requests = 0
  private let path = "/\(UUID().uuidString.replacingOccurrences(of: "-", with: "")).swu"
  private let failed: (Error) -> Void
  init(file: URL, local: String, peer: String, failed: @escaping (Error) -> Void) { self.file = file; self.local = local; self.peer = peer; self.failed = failed }
  func start(_ ready: @escaping (Result<String, Error>) -> Void) {
    queue.async {
      do {
        guard let address = IPv4Address(self.local) else { throw bridgeError("network_error", "Invalid local address.") }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        var reported = false
        listener.stateUpdateHandler = { state in
          guard !self.stopped else { return }
          switch state {
          case .ready:
            guard !reported, let port = listener.port else { return }; reported = true
            DispatchQueue.main.async { ready(.success("http://\(self.local):\(port.rawValue)\(self.path)")) }
          case .failed(let error):
            let first = !reported; reported = true
            DispatchQueue.main.async { if first { ready(.failure(error)) } else { self.failed(error) } }
          default: break
          }
        }
        listener.newConnectionHandler = { client in
          guard !self.stopped, self.connection == nil, case .hostPort(let host, _) = client.endpoint,
            host == NWEndpoint.Host(self.peer), self.requests < 16 else { client.cancel(); return }
          self.requests += 1; self.connection = client
          client.start(queue: self.queue)
          self.queue.asyncAfter(deadline: .now() + 10) { if self.connection === client && self.input == nil { client.cancel(); self.connection = nil } }
          self.receive(client, data: Data())
        }
        listener.start(queue: self.queue)
      } catch { DispatchQueue.main.async { ready(.failure(error)) } }
    }
  }
  static func requestAllowed(_ headers: String, path: String) -> Bool {
    let lines = headers.components(separatedBy: "\r\n")
    guard lines.first == "GET \(path) HTTP/1.1" || lines.first == "GET \(path) HTTP/1.0" else { return false }
    return !lines.dropFirst().contains { line in
      let lower = line.lowercased()
      return lower.hasPrefix("range:") || lower.hasPrefix("transfer-encoding:") || (lower.hasPrefix("content-length:") && line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) != "0")
    }
  }
  private func receive(_ client: NWConnection, data: Data) {
    client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { bytes, _, complete, error in
      guard !self.stopped, self.connection === client else { return }
      var data = data; if let bytes = bytes { data.append(bytes) }
      guard data.count <= 16384, error == nil else { self.finish(client, error: error ?? bridgeError("http_error", "Oversized HTTP request.")); return }
      guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
        if complete { self.finish(client, error: bridgeError("http_error", "Incomplete HTTP request.")) }
        else { self.receive(client, data: data) }; return
      }
      do {
        let allowed = Self.requestAllowed(String(decoding: data[..<end.upperBound], as: UTF8.self), path: self.path)
        let size = (try self.file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        if allowed { self.input = try FileHandle(forReadingFrom: self.file) }
        let header = "HTTP/1.1 \(allowed ? "200 OK" : "404 Not Found")\r\nContent-Length: \(allowed ? size : 0)\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
        client.send(content: Data(header.utf8), completion: .contentProcessed { error in
          if let error = error { self.finish(client, error: error) }
          else if allowed { self.stream(client) } else { self.finish(client, error: nil) }
        })
      } catch { self.finish(client, error: error) }
    }
  }
  private func stream(_ client: NWConnection) {
    guard !stopped, connection === client, let input = input else { return }
    do {
      guard let bytes = try input.read(upToCount: 65536), !bytes.isEmpty else { finish(client, error: nil); return }
      client.send(content: bytes, completion: .contentProcessed { error in
        if let error = error { self.finish(client, error: error) } else { self.stream(client) }
      })
    } catch { finish(client, error: error) }
  }
  private func finish(_ client: NWConnection, error: Error?) {
    guard connection === client else { return }
    try? input?.close(); input = nil; client.cancel(); connection = nil
    if let error = error, !stopped { DispatchQueue.main.async { self.failed(error) } }
  }
  func close() { queue.async { self.stopped = true; self.listener?.stateUpdateHandler = nil; self.listener?.newConnectionHandler = nil; self.listener?.cancel(); self.listener = nil; self.connection?.cancel(); self.connection = nil; try? self.input?.close(); self.input = nil } }
}
