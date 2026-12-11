// SPDX-License-Identifier: Apache-2.0
#if !targetEnvironment(simulator)
import Foundation
import Flutter
import UIKit

final class HeyCyanPreview {
  let id = UUID().uuidString
  private let device: String, profile: ValidationProfile, textures: FlutterTextureRegistry
  private let emit: (NativeEvent) -> Void, closed: (Error?) -> Void
  private var network: HeyCyanMediaTransfer?, client: RTSPClient?, renderer: H264Texture?
  private var textureId: Int64?, timer: DispatchWorkItem?, observer: NSObjectProtocol?
  private var reply: ((Result<NativePreview, Error>) -> Void)?
  private var terminal = false, lastFrame = Date()
  init(device: String, profile: ValidationProfile, textures: FlutterTextureRegistry, emit: @escaping (NativeEvent) -> Void, closed: @escaping (Error?) -> Void) {
    self.device = device; self.profile = profile; self.textures = textures; self.emit = emit; self.closed = closed
  }
  private func status(_ phase: String) -> NativeMaintenanceStatus {
    NativeMaintenanceStatus(id: id, profileId: profile.id, deviceId: device, phase: phase, requiresRecovery: true, cancellable: false, message: "External device exit and operator acknowledgement are required.")
  }
  func begin(ssid: String?, password: String?, timeout: TimeInterval, completion: @escaping (Result<NativePreview, Error>) -> Void) {
    reply = completion
    do {
      let spec = try profile.feature("preview")
      guard ssid == (try MaintenancePolicy.text(spec, "ssid")) else { throw bridgeError("configuration_error", "Use the exact validated externally activated hotspot SSID.") }
      try MaintenanceJournal().write(status("preview_external_exit_required"))
      observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in self.finish(bridgeError("foreground_required", "Preview stopped when the app backgrounded.")) }
      let timer = DispatchWorkItem { [weak self] in self?.finish(bridgeError("timeout", "No decoded preview frame before deadline.")) }
      self.timer = timer; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
      let network = HeyCyanMediaTransfer(emit: emit) { error in if let error = error { self.finish(error) } }
      self.network = network
      network.beginNetwork(timeout, mode: nil, ssid: ssid, password: password, ready: { ip in
        do {
          let local = try maintenanceLocalAddress(peer: ip)
          var components = URLComponents(); components.scheme = "rtsp"; components.host = ip
          components.port = Int(try MaintenancePolicy.number(spec, "port")); components.path = try MaintenancePolicy.text(spec, "path")
          guard let url = components.url else { throw bridgeError("preview_protocol", "Invalid RTSP URL.") }
          let renderer = H264Texture(frame: { [weak owner = self] in DispatchQueue.main.async { owner?.frame() } }, failed: { [weak owner = self] error in DispatchQueue.main.async { owner?.finish(error) } })
          self.renderer = renderer; self.textureId = self.textures.register(renderer)
          let client = RTSPClient(url: url, local: local, decoder: renderer) { [weak owner = self] error in owner?.finish(error) }
          self.client = client; client.start()
        } catch { self.finish(error) }
      }, failed: { result in if case .failure(let error) = result { self.finish(error) } })
    } catch { finish(error) }
  }
  private func frame() {
    guard !terminal, let texture = textureId else { return }
    lastFrame = Date(); textures.textureFrameAvailable(texture)
    if let reply = reply {
      self.reply = nil; timer?.cancel()
      emit(NativeEvent(kind: .maintenance, maintenance: status("preview_playing")))
      reply(.success(NativePreview(id: id, textureId: texture))); monitor()
    }
  }
  private func monitor() {
    let timer = DispatchWorkItem { [weak self] in
      guard let self = self, !self.terminal else { return }
      if Date().timeIntervalSince(self.lastFrame) > 15 { self.finish(bridgeError("timeout", "Decoded preview frames stalled.")) }
      else { self.monitor() }
    }
    self.timer = timer; DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timer)
  }
  func end(_ completion: @escaping (Result<Void, Error>) -> Void) { finish(nil, completion) }
  func interrupted(_ error: Error) { finish(error) }
  private func finish(_ error: Error?, _ completion: ((Result<Void, Error>) -> Void)? = nil) {
    guard !terminal else { completion?(.success(())); return }; terminal = true; timer?.cancel(); timer = nil
    if let observer = observer { NotificationCenter.default.removeObserver(observer) }; observer = nil
    let pending = reply; reply = nil
    let complete = {
      if let texture = self.textureId { self.textures.unregisterTexture(texture) }; self.textureId = nil; self.renderer = nil
      self.network?.closeNetwork { _ in }; self.network = nil
      if let error = error { self.emit(NativeEvent(kind: .error, code: (error as? PigeonError)?.code ?? "preview_error", message: (error as? PigeonError)?.message ?? error.localizedDescription)) }
      pending?(.failure(error ?? bridgeError("cancelled", "Preview closed.")))
      self.emit(NativeEvent(kind: .maintenance, maintenance: self.status("preview_external_exit_required")))
      completion?(error.map { .failure($0) } ?? .success(())); self.closed(error)
    }
    if let client = client { self.client = nil; client.close(complete) } else { complete() }
  }
}
#endif
