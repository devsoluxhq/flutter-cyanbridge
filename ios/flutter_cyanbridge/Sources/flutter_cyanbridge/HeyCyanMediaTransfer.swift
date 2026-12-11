// SPDX-License-Identifier: Apache-2.0
#if !targetEnvironment(simulator)
import Foundation
import NetworkExtension
import QCSDK

/// Vendor BLE transfer-mode/IP commands with an explicit hotspot join and bounded HTTP.
final class HeyCyanMediaTransfer: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate {
  let id = UUID().uuidString
  private var deviceMode: QCOperatorDeviceMode? = .transfer
  private var networkReady: ((String) -> Void)?
  private let emit: (NativeEvent) -> Void
  private let closed: (Error?) -> Void
  private var beginReply: ((Result<NativeTransfer, Error>) -> Void)?
  private var downloadReply: ((Result<NativeMediaFile, Error>) -> Void)?
  private var endReply: ((Result<Void, Error>) -> Void)?
  private var deadline: DispatchWorkItem?
  private var retry: DispatchWorkItem?
  private var endsAt = Date.distantPast
  private var cancelled = false
  private var ending = false
  private var ssid: String?
  private var ownsHotspotConfiguration = false
  private var applyingHotspot = false
  // Main-thread leases prevent a cancelled OS join from removing a newer session's network.
  private static var hotspotLeases: [String: String] = [:]
  private static var pendingJoinOwner: String?
  private var joined = false
  private var verifyingNetwork = false
  private var ip: String?
  private var files: [String] = []
  private var results: [String: NativeMediaFile] = [:]
  private var manifestData = Data()
  private var manifestTask: URLSessionDataTask?
  private var downloadTask: URLSessionDownloadTask?
  private var downloadName: String?
  private var lastProgress = Date.distantPast
  private lazy var session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.waitsForConnectivity = false
    configuration.allowsCellularAccess = false
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 600
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    // Device URLs are link-local hotspot endpoints; never route them through system/MDM proxies.
    configuration.connectionProxyDictionary = [:]
    return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
  }()
  init(emit: @escaping (NativeEvent) -> Void, closed: @escaping (Error?) -> Void) {
    self.emit = emit; self.closed = closed; super.init()
  }
  private func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }
  func beginNetwork(_ timeout: TimeInterval, mode: QCOperatorDeviceMode?, ssid: String? = nil, password: String? = nil,
    ready: @escaping (String) -> Void, failed: @escaping (Result<NativeTransfer, Error>) -> Void) {
    deviceMode = mode; networkReady = ready
    if mode != nil { begin(timeout, failed); return }
    beginReply = failed; endsAt = Date().addingTimeInterval(timeout)
    let timer = DispatchWorkItem { [weak self] in self?.cancel(bridgeError("timeout", "Passive preview network timed out.")) }
    deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
    guard let ssid = ssid, !ssid.isEmpty, ssid.utf8.count <= 32, let password = password else { cancel(bridgeError("configuration_error", "Validated external hotspot credentials are required.")); return }
    self.ssid = ssid; requestIp(); join(ssid, password)
  }
  func closeNetwork(_ completion: @escaping (Error?) -> Void) { cleanup(nil); completion(nil) }
  func begin(_ timeout: TimeInterval, _ completion: @escaping (Result<NativeTransfer, Error>) -> Void) {
    beginReply = completion
    guard QCSDKCmdCreator.isPeripheralFreeNow() else {
      // Retryable before any device command: release the session without reporting a BLE-fatal error.
      beginReply = nil; cleanup(nil)
      completion(.failure(bridgeError("busy", "QCSDK is busy; wait before entering Wi-Fi mode."))); return
    }
    endsAt = Date().addingTimeInterval(timeout)
    let timer = DispatchWorkItem { [weak self] in self?.cancel(bridgeError("timeout", "Timed out preparing the glasses Wi-Fi transfer.")) }
    deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
    QCSDKCmdCreator.openWifi(with: deviceMode ?? .transfer, success: { [weak self] ssid, password in self?.onMain {
      guard let self = self, !self.cancelled else { return }
      guard !ssid.isEmpty && ssid.utf8.count <= 32 else { self.cancel(bridgeError("invalid_response", "Device returned an invalid SSID.")); return }
      self.ssid = ssid
      self.requestIp()
      self.join(ssid, password)
    } }, fail: { [weak self] code in self?.onMain { self?.cancel(bridgeError("device_error", "Device rejected transfer mode (\(code)).")) } })
  }
  private func requestIp() {
    guard !cancelled, !ending, beginReply != nil else { return }
    QCSDKCmdCreator.getDeviceWifiIPSuccess({ [weak self] value in self?.onMain {
      guard let self = self, !self.cancelled else { return }
      guard let value = value, DevicePolicy.ipv4(value) else { self.retryIp(); return }
      self.ip = value; self.fetchManifest()
    } }, failed: { [weak self] in self?.onMain { self?.retryIp() } })
  }
  private func retryIp() {
    guard !cancelled, beginReply != nil, Date() < endsAt else { return }
    let work = DispatchWorkItem { [weak self] in self?.requestIp() }
    retry = work; DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
  }
  private func join(_ ssid: String, _ password: String) {
    guard password.isEmpty || (8...63).contains(password.utf8.count) else {
      cancel(bridgeError("invalid_response", "Device returned an invalid hotspot passphrase.")); return
    }
    NEHotspotConfigurationManager.shared.getConfiguredSSIDs { [weak self] configured in self?.onMain {
      guard let self = self, !self.cancelled else { return }
      guard Self.hotspotLeases[ssid] == nil, Self.pendingJoinOwner == nil else { self.cancel(bridgeError("busy", "A previous hotspot join is still completing.")); return }
      if configured.contains(ssid) {
        // Do not overwrite or remove a network configuration owned by the host app.
        NEHotspotNetwork.fetchCurrent { [weak self] current in self?.onMain {
          guard let self = self, !self.cancelled else { return }
          guard let current = current else { self.cancel(bridgeError("configuration_error", "To reuse a host-configured hotspot, enable Access WiFi Information and join that network before transfer.")); return }
          guard current.ssid == ssid else { self.cancel(bridgeError("network_in_use", "The host already configured this SSID. Join it before starting transfer.")); return }
          self.joined = true; self.fetchManifest()
        } }
        return
      }
      let configuration = password.isEmpty ? NEHotspotConfiguration(ssid: ssid) : NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
      configuration.joinOnce = true
      guard Self.hotspotLeases[ssid] == nil, Self.pendingJoinOwner == nil else { self.cancel(bridgeError("busy", "A previous hotspot join is still completing.")); return }
      Self.hotspotLeases[ssid] = self.id
      self.ownsHotspotConfiguration = true
      self.applyingHotspot = true; Self.pendingJoinOwner = self.id
      // Retain the cleanup owner until the OS finishes its non-cancellable join request.
      NEHotspotConfigurationManager.shared.apply(configuration) { error in self.onMain {
        self.applyingHotspot = false
        if Self.pendingJoinOwner == self.id { Self.pendingJoinOwner = nil }
        if self.cancelled {
          self.releaseHotspot()
          return
        }
        if let error = error, (error as NSError).code != NEHotspotConfigurationError.alreadyAssociated.rawValue {
          self.cancel(bridgeError("network_error", "Hotspot join failed: \(error.localizedDescription)")); return
        }
        self.joined = true; self.fetchManifest()
      } }
    } }
  }
  private func url(_ name: String) throws -> URL {
    guard let ip = ip, DevicePolicy.ipv4(ip), DevicePolicy.safeName(name) else { throw bridgeError("invalid_argument", "Invalid device endpoint or filename.") }
    var components = URLComponents()
    components.scheme = "http"; components.host = ip; components.path = "/files/\(name)"
    guard let value = components.url else { throw bridgeError("invalid_argument", "Invalid transfer URL.") }
    return value
  }
  private func fetchManifest() {
    guard !cancelled, !ending, joined, ip != nil, beginReply != nil, manifestTask == nil else { return }
    if let ready = networkReady, let ip = ip {
      guard !verifyingNetwork else { return }; verifyingNetwork = true
      NEHotspotNetwork.fetchCurrent { [weak self] current in self?.onMain {
        guard let self = self, !self.cancelled, self.beginReply != nil else { return }
        self.verifyingNetwork = false
        guard let current = current, current.ssid == self.ssid else {
          self.cancel(bridgeError("configuration_error", "Maintenance requires Access WiFi Information and a verified connection to the exact glasses hotspot.")); return
        }
        self.networkReady = nil; self.beginReply = nil; self.deadline?.cancel(); self.deadline = nil
        ready(ip)
      } }
      return
    }
    guard onGlassesNetwork() else { retryManifest(Self.networkLost()); return }
    do {
      manifestData.removeAll(keepingCapacity: true)
      var request = URLRequest(url: try url("media.config"))
      request.timeoutInterval = max(1, min(10, endsAt.timeIntervalSinceNow))
      request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
      let task = session.dataTask(with: request); manifestTask = task; task.resume()
    } catch { cancel(error) }
  }
  /// iOS can drop a joinOnce hotspot (background/sleep) and rejoin another network with the same private range.
  private func onGlassesNetwork() -> Bool {
    guard let ip = ip else { return false }
    return (try? maintenanceLocalAddress(peer: ip)) != nil
  }
  private static func networkLost() -> PigeonError {
    bridgeError("network_lost", "The phone is no longer on the glasses hotspot network.")
  }
  private func retryManifest(_ error: Error) {
    // Retry startup/network warmup only within the original bounded operation.
    if Date().addingTimeInterval(1) < endsAt {
      let work = DispatchWorkItem { [weak self] in self?.fetchManifest() }
      retry = work; DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    } else { cancel(error) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    guard !ending, DevicePolicy.currentTask(dataTask, active: manifestTask) else { completionHandler(.cancel); return }
    guard !cancelled, let http = response as? HTTPURLResponse, http.statusCode == 200, response.expectedContentLength <= 1_048_576 else {
      completionHandler(.cancel); cancel(bridgeError("http_error", "Invalid media manifest HTTP response.")); return
    }
    completionHandler(.allow)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard !cancelled, !ending, DevicePolicy.currentTask(dataTask, active: manifestTask) else { return }
    guard manifestData.count + data.count <= 1_048_576 else { cancel(bridgeError("invalid_manifest", "Manifest exceeds 1 MiB.")); return }
    manifestData.append(data)
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard !cancelled, !ending else { return }
    if task === manifestTask {
      manifestTask = nil
      if let error = error { retryManifest(bridgeError("network_error", error.localizedDescription)); return }
      do {
        files = try DevicePolicy.manifest(manifestData)
        deadline?.cancel(); deadline = nil; retry?.cancel(); retry = nil
        let reply = beginReply; beginReply = nil; reply?(.success(NativeTransfer(id: id, files: files)))
      } catch { cancel(error) }
    } else if task === downloadTask, let error = error {
      downloadTask = nil; downloadName = nil
      let reply = downloadReply; downloadReply = nil; reply?(.failure(bridgeError("download_failed", error.localizedDescription)))
    }
  }
  func download(_ name: String, _ completion: @escaping (Result<NativeMediaFile, Error>) -> Void) {
    do {
      guard !cancelled, !ending, beginReply == nil, files.contains(name), DevicePolicy.safeName(name) else { throw bridgeError("invalid_argument", "Choose a file from the active manifest.") }
      guard downloadReply == nil else { throw bridgeError("busy", "A file download is already active.") }
      if let value = results[name], FileManager.default.fileExists(atPath: value.path) { completion(.success(value)); return }
      guard onGlassesNetwork() else { let error = Self.networkLost(); cancel(error); throw error }
      var request = URLRequest(url: try url(name)); request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
      request.timeoutInterval = 60
      downloadReply = completion; downloadName = name; lastProgress = .distantPast
      let task = session.downloadTask(with: request); downloadTask = task; task.resume()
    } catch { completion(.failure(error)) }
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    guard !cancelled, !ending, DevicePolicy.currentTask(downloadTask, active: self.downloadTask), let name = downloadName else { return }
    guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
      failDownload(bridgeError("http_error", "Glasses returned an unsuccessful download response.")); return
    }
    guard totalBytesWritten <= Self.maxBytes, totalBytesExpectedToWrite <= Self.maxBytes else {
      failDownload(bridgeError("file_too_large", "Media exceeds the 2 GiB download limit.")); return
    }
    if Date().timeIntervalSince(lastProgress) >= 0.1 {
      lastProgress = Date()
      emit(NativeEvent(kind: .transferProgress, transferId: id, fileName: name, bytes: totalBytesWritten, totalBytes: totalBytesExpectedToWrite >= 0 ? totalBytesExpectedToWrite : nil))
    }
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    guard !cancelled, !ending, DevicePolicy.currentTask(downloadTask, active: self.downloadTask), let name = downloadName else { return }
    do {
      guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200 else { throw bridgeError("http_error", "Glasses returned an unsuccessful download response.") }
      let size = ((try FileManager.default.attributesOfItem(atPath: location.path))[.size] as? NSNumber)?.int64Value ?? 0
      let expected = response.expectedContentLength
      guard size > 0 && size <= Self.maxBytes && (expected < 0 || expected == size) else { throw bridgeError("incomplete_download", "Downloaded size differs from the device response.") }
      // Same protection class and backup exclusion as the maintenance journal and staged firmware.
      let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
      let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("cyanbridge", isDirectory: true)
      let directory = root.appendingPathComponent(id, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: protection)
      var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
      var rootURL = root; try rootURL.setResourceValues(excluded)
      var directoryURL = directory; try directoryURL.setResourceValues(excluded)
      try FileManager.default.setAttributes(protection, ofItemAtPath: location.path)
      let output = directory.appendingPathComponent(name)
      // moveItem preserves an existing destination on failure and finalizes the complete file.
      try FileManager.default.moveItem(at: location, to: output)
      let value = NativeMediaFile(name: name, path: output.path, bytes: size); results[name] = value
      emit(NativeEvent(kind: .transferProgress, transferId: id, fileName: name, bytes: size, totalBytes: size))
      self.downloadTask = nil; downloadName = nil
      let reply = downloadReply; downloadReply = nil; reply?(.success(value))
    } catch { failDownload(error) }
  }
  private func failDownload(_ error: Error) {
    let task = downloadTask; downloadTask = nil; task?.cancel(); downloadName = nil
    let reply = downloadReply; downloadReply = nil; reply?(.failure(error))
  }
  func end(_ completion: @escaping (Result<Void, Error>) -> Void) {
    guard !cancelled, !ending else { completion(.failure(bridgeError("invalid_transfer", "Transfer is closed or closing."))); return }
    ending = true; endReply = completion
    failDownload(bridgeError("cancelled", "Media transfer closed."))
    let timer = DispatchWorkItem { [weak self] in self?.finishEnd(bridgeError("timeout", "Network released, but the device did not acknowledge transfer exit.")) }
    deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timer)
    QCSDKCmdCreator.setDeviceMode(.transferStop, success: { [weak self] in self?.onMain { self?.finishEnd(nil) } }, fail: { [weak self] _ in self?.onMain { self?.finishEnd(bridgeError("device_error", "Device did not acknowledge transfer exit.")) } })
  }
  private func finishEnd(_ error: Error?) {
    guard !cancelled else { return }
    let reply = endReply; endReply = nil
    cleanup(error); reply?(error.map { .failure($0) } ?? .success(()))
  }
  func cancel(_ error: Error) {
    guard !cancelled else { return }
    let begin = beginReply; beginReply = nil
    let end = endReply; endReply = nil
    cleanup(error); begin?(.failure(error)); end?(.failure(error))
  }
  private func cleanup(_ error: Error?) {
    guard !cancelled else { return }
    cancelled = true
    failDownload(error ?? bridgeError("cancelled", "Transfer closed."))
    deadline?.cancel(); deadline = nil; retry?.cancel(); retry = nil
    session.invalidateAndCancel(); manifestTask = nil
    releaseHotspot()
    closed(error)
  }
  private func releaseHotspot() {
    guard ownsHotspotConfiguration, let ssid = ssid, Self.hotspotLeases[ssid] == id else { return }
    NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
    if !applyingHotspot { Self.hotspotLeases.removeValue(forKey: ssid); ownsHotspotConfiguration = false }
  }
  private static let maxBytes: Int64 = 2 * 1024 * 1024 * 1024
}
#endif
