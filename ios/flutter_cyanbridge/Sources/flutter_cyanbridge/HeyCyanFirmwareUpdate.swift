// SPDX-License-Identifier: Apache-2.0
#if !targetEnvironment(simulator)
import Foundation
import UIKit
import QCSDK

final class HeyCyanFirmwareUpdate {
  let id = UUID().uuidString
  let profile: ValidationProfile
  let device: String
  private(set) var reconnecting = false
  private var phase = "preparing", unsafe = false, terminal = false
  private var deadline: DispatchWorkItem?, overall: DispatchWorkItem?
  private var reply: ((Result<NativeMaintenanceStatus, Error>) -> Void)?
  private var network: HeyCyanMediaTransfer?, server: FirmwareHttpServer?
  private var dfuData = Data(), packetOffset = 0, serial = 1, progressMark = -1
  private var restoredIdleTimer: Bool?
  private var backgroundObserver: NSObjectProtocol?
  private let emit: (NativeEvent) -> Void, closed: (Error?) -> Void
  private let reconnect: (@escaping (Result<Void, Error>) -> Void) -> Void
  private let journal = MaintenanceJournal()
  private let worker = DispatchQueue(label: "com.devsolux.cyanbridge.firmware-staging")
  private var directory: URL { MaintenanceJournal.directory.appendingPathComponent(id, isDirectory: true) }
  private var wifi: URL { directory.appendingPathComponent("firmware.swu") }
  private var ble: URL { directory.appendingPathComponent("firmware.bin") }
  init(device: String, profile: ValidationProfile, emit: @escaping (NativeEvent) -> Void,
    reconnect: @escaping (@escaping (Result<Void, Error>) -> Void) -> Void, closed: @escaping (Error?) -> Void) {
    self.device = device; self.profile = profile; self.emit = emit; self.reconnect = reconnect; self.closed = closed
  }
  private func onMain(_ action: @escaping () -> Void) { if Thread.isMainThread { action() } else { DispatchQueue.main.async(execute: action) } }
  private func status(_ message: String? = nil, progress: Int64? = nil) -> NativeMaintenanceStatus {
    NativeMaintenanceStatus(id: id, profileId: profile.id, deviceId: device, phase: phase, requiresRecovery: unsafe, cancellable: !unsafe && !terminal, progress: progress, message: message)
  }
  /// Advancing flash progress proves the device is still writing, so it re-arms
  /// the overall deadline (and, for Wi-Fi, the phase deadline as an inactivity
  /// limit). A fixed budget would abort a slow but healthy flash mid-write;
  /// deadlines only lengthen while progress advances, and a stall still fails.
  private static let overallSeconds: TimeInterval = 590, wifiFlashSeconds: TimeInterval = 300
  private func armOverall() {
    overall?.cancel()
    let timer = DispatchWorkItem { [weak self] in self?.fail(bridgeError("timeout", "Overall update deadline exceeded.")) }
    overall = timer; DispatchQueue.main.asyncAfter(deadline: .now() + Self.overallSeconds, execute: timer)
  }
  private func stage(_ phase: String, timeout: TimeInterval = 15, _ action: () throws -> Void) {
    guard !terminal else { return }
    do {
      self.phase = phase; progressMark = -1; try journal.write(status()); emit(NativeEvent(kind: .maintenance, maintenance: status()))
      deadline?.cancel()
      let timer = DispatchWorkItem { [weak self] in self?.fail(bridgeError("timeout", "\(phase) timed out; device outcome may require recovery.")) }
      deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timer)
      try action()
    } catch { fail(error) }
  }
  private func info(_ completion: @escaping (NativeDeviceInfo) -> Void) {
    let expected = phase
    QCSDKCmdCreator.getDeviceVersionInfoSuccess({ h, f, wh, wf in self.onMain {
      guard !self.terminal, self.phase == expected else { return }
      completion(NativeDeviceInfo(hardware: h, firmware: f, wifiHardware: wh, wifiFirmware: wf))
    } }, fail: { self.onMain { if !self.terminal && self.phase == expected { self.fail(bridgeError("invalid_response", "Missing fresh firmware versions.")) } } })
  }
  private func battery(_ completion: @escaping () -> Void) {
    let expected = phase
    QCSDKCmdCreator.getDeviceBattery({ percent, charging in self.onMain {
      guard !self.terminal, self.phase == expected else { return }
      do {
        let f = try self.profile.feature("firmware"), minimum = try MaintenancePolicy.number(f, "minimumBattery")
        guard (minimum...100).contains(Int64(percent)), !(f["chargingRequired"] as? Bool == true && !charging) else { throw bridgeError("insufficient_power", "Fresh power state does not meet the validated firmware policy.") }
        completion()
      } catch { self.fail(error) }
    } }, fail: { self.onMain { if !self.terminal && self.phase == expected { self.fail(bridgeError("invalid_response", "Battery state unavailable.")) } } })
  }
  func prepare(wifiPath: String, blePath: String, completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    reply = completion
    stage("preparing") { info { value in
      guard MaintenancePolicy.matches(self.profile, value) else { self.fail(bridgeError("firmware_incompatible", "Exact hardware/base versions do not match.")); return }
      self.battery {
        self.stage("dfu_preflight") {
          QCSDKCmdCreator.getDFUBandTypeInfoSuccess({ band, inDfu in self.onMain {
            guard !self.terminal, self.phase == "dfu_preflight" else { return }
            do {
              let f = try self.profile.feature("firmware")
              guard Int64(band.rawValue) == (try MaintenancePolicy.number(f, "dfuBandType")), !inDfu else { throw bridgeError("recovery_required", "DFU bank mode/state differs from validation.") }
              self.stage("staging", timeout: 120) {
                self.worker.async {
                  do {
                    try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
                    try MaintenancePolicy.stage(wifiPath, to: self.wifi, bytes: MaintenancePolicy.number(f, "wifiBytes"), hash: MaintenancePolicy.text(f, "wifiSha256"))
                    try MaintenancePolicy.stage(blePath, to: self.ble, bytes: MaintenancePolicy.number(f, "bleBytes"), hash: MaintenancePolicy.text(f, "bleSha256"))
                    self.onMain {
                      guard !self.terminal else { try? FileManager.default.removeItem(at: self.directory); return }
                      do {
                        self.phase = "prepared"; try self.journal.write(self.status()); self.deadline?.cancel()
                        let reply = self.reply; self.reply = nil; reply?(.success(self.status()))
                        let timer = DispatchWorkItem { [weak owner = self] in owner?.fail(bridgeError("timeout", "Prepared firmware session expired.")) }
                        self.deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: timer)
                      } catch { self.fail(error) }
                    }
                  } catch { self.onMain { self.fail(error) } }
                }
              }
            } catch { self.fail(error) }
          } }, fail: { self.onMain { self.fail(bridgeError("device_error", "Cannot establish DFU bank mode.")) } })
        }
      }
    } }
  }
  func start(_ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    guard !terminal, phase == "prepared", reply == nil else { completion(.failure(bridgeError("invalid_update", "No prepared firmware session."))); return }
    guard QCSDKCmdCreator.isPeripheralFreeNow() else {
      completion(.failure(bridgeError("busy", "QCSDK is busy; no update was started."))); return
    }
    reply = completion
    stage("rechecking") {
      try MaintenancePolicy.validate(profile, feature: "firmware")
      info { value in
        guard MaintenancePolicy.matches(self.profile, value) else { self.fail(bridgeError("firmware_incompatible", "Versions changed since preflight.")); return }
        self.battery { self.startWifi() }
      }
    }
  }
  private func startWifi() {
    restoredIdleTimer = UIApplication.shared.isIdleTimerDisabled; UIApplication.shared.isIdleTimerDisabled = true
    backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.fail(bridgeError("foreground_required", "App backgrounded during OTA; reconcile before retrying.")) }
    armOverall()
    unsafe = true
    stage("wifi_starting", timeout: 60) {
      let network = HeyCyanMediaTransfer(emit: emit) { error in if let error = error { self.fail(error) } }
      self.network = network
      network.beginNetwork(60, mode: .OTA, ready: { peer in
        self.stage("wifi_flashing", timeout: Self.wifiFlashSeconds) {
          let local = try maintenanceLocalAddress(peer: peer)
          let server = FirmwareHttpServer(file: self.wifi, local: local, peer: peer) { self.fail($0) }
          self.server = server
          server.start { result in
            guard !self.terminal, self.phase == "wifi_flashing" else { return }
            switch result {
            case .failure(let error): self.fail(error)
            case .success(let url): QCSDKCmdCreator.sendOTAFileLink(url) { ok, error in self.onMain {
              guard !self.terminal, self.phase == "wifi_flashing" else { return }
              if !ok || error != nil { self.fail(error ?? bridgeError("device_error", "Device rejected OTA URL.")) }
            } }
            }
          }
        }
      }, failed: { result in if case .failure(let error) = result { self.fail(error) } })
    }
  }
  func wifiProgress(_ download: Int, _ upgrade1: Int, _ upgrade2: Int) {
    guard !terminal, phase == "wifi_flashing" else { return }
    let mark = [download, upgrade1, upgrade2].map { min(100, max(0, $0)) }.reduce(0, +)
    if mark > progressMark {
      progressMark = mark
      deadline?.cancel()
      let timer = DispatchWorkItem { [weak self] in self?.fail(bridgeError("timeout", "wifi_flashing timed out; device outcome may require recovery.")) }
      deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + Self.wifiFlashSeconds, execute: timer)
      armOverall()
    }
    emit(NativeEvent(kind: .maintenance, maintenance: status("Wi-Fi download=\(download), flash1=\(upgrade1), flash2=\(upgrade2)", progress: Int64(min(100, max(0, download))))))
  }
  func wifiResult(_ success: Bool) {
    guard !terminal, phase == "wifi_flashing" else { return }
    guard success else { fail(bridgeError("device_error", "Device reported Wi-Fi OTA failure.")); return }
    stage("wifi_teardown", timeout: 10) {
      server?.close(); server = nil
      let network = self.network; self.network = nil
      if let network = network { network.closeNetwork { error in if let error = error { self.fail(error) } else { self.reconnectAndRead(final: false) } } }
      else { reconnectAndRead(final: false) }
    }
  }
  private func reconnectAndRead(final: Bool) {
    reconnecting = true
    stage(final ? "verifying" : "ble_readiness", timeout: 45) {
      reconnect { result in self.onMain {
        guard !self.terminal else { return }; self.reconnecting = false
        switch result {
        case .failure(let error): self.fail(error)
        case .success:
          self.info { value in
            if final {
              if MaintenancePolicy.matches(self.profile, value, target: true) { self.finish() }
              else { self.fail(bridgeError("version_mismatch", "Both target versions were not observed.")) }
            } else {
              do {
                let f = try self.profile.feature("firmware")
                guard let d = self.profile.data["device"] as? [String: Any], d["hardware"] as? String == value.hardware,
                  d["wifiHardware"] as? String == value.wifiHardware, d["firmware"] as? String == value.firmware,
                  f["targetWifi"] as? String == value.wifiFirmware else { throw bridgeError("version_mismatch", "Unexpected intermediate pair; BLE DFU was not started.") }
                self.battery { self.startBle() }
              } catch { self.fail(error) }
            }
          }
        }
      } }
    }
  }
  private func startBle() {
    stage("dfu_rechecking") {
      QCSDKCmdCreator.getDFUBandTypeInfoSuccess({ band, inDfu in self.onMain {
        guard !self.terminal, self.phase == "dfu_rechecking" else { return }
        do {
          let f = try self.profile.feature("firmware")
          guard Int64(band.rawValue) == (try MaintenancePolicy.number(f, "dfuBandType")), !inDfu else { throw bridgeError("recovery_required", "DFU bank state changed; no BLE flash was started.") }
          self.startBleTransfer()
        } catch { self.fail(error) }
      } }, fail: { self.onMain { if !self.terminal, self.phase == "dfu_rechecking" { self.fail(bridgeError("invalid_response", "DFU bank state unavailable.")) } } })
    }
  }
  private func startBleTransfer() {
    stage("ble_initializing", timeout: 30) {
      dfuData = try Data(contentsOf: ble)
      guard !dfuData.isEmpty, dfuData.count <= 12288000 else { throw bridgeError("artifact_invalid", "Invalid BLE image.") }
      packetOffset = 0; serial = 1
      QCSDKCmdCreator.switch(toDFU: { error in self.onMain {
        guard !self.terminal, self.phase == "ble_initializing" else { return }
        if let error = error { self.fail(error); return }
        self.stage("ble_parameters") {
          let checksum = self.dfuData.reduce(UInt16(0)) { $0 &+ UInt16($1) }
          QCSDKCmdCreator.initDFUFirmwareType(ODM_DFU_FirmwareType_Application, binFileSize: UInt32(self.dfuData.count), checkSum: checksum, crc16: MaintenancePolicy.crc16(self.dfuData)) { error in self.onMain {
            guard !self.terminal, self.phase == "ble_parameters" else { return }
            if let error = error { self.fail(error) } else { self.sendPacket() }
          } }
        }
      } })
    }
  }
  private func sendPacket() {
    if packetOffset == dfuData.count {
      stage("ble_verifying", timeout: 30) {
        QCSDKCmdCreator.checkMyFirmware(with: nil) { error in self.onMain {
          guard !self.terminal, self.phase == "ble_verifying" else { return }
          if let error = error { self.fail(error); return }
          self.stage("ble_finalizing", timeout: 30) {
            QCSDKCmdCreator.finishDFU { error in self.onMain {
              guard !self.terminal, self.phase == "ble_finalizing" else { return }
              if let error = error { self.fail(error) } else { self.dfuData.removeAll(); self.reconnectAndRead(final: true) }
            } }
          }
        } }
      }; return
    }
    let end = min(packetOffset + 1024, dfuData.count), packet = dfuData.subdata(in: packetOffset..<end), sn = serial
    if phase != "ble_flashing" { phase = "ble_flashing"; do { try journal.write(status()) } catch { fail(error); return } }
    deadline?.cancel()
    let timer = DispatchWorkItem { [weak self] in self?.fail(bridgeError("timeout", "BLE DFU packet acknowledgement timed out.")) }
    deadline = timer; DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timer)
    QCSDKCmdCreator.sendFilePacketData(packet, serialNumber: UInt(sn)) { ack, error in self.onMain {
        guard !self.terminal, self.phase == "ble_flashing", self.serial == sn else { return }
        guard error == nil, ack == UInt(sn) else { self.fail(error ?? bridgeError("dfu_error", "Unexpected DFU packet acknowledgement.")); return }
        self.packetOffset = end; self.serial += 1
        let percent = end * 100 / self.dfuData.count
        if percent > self.progressMark { self.progressMark = percent; self.armOverall() }
        self.emit(NativeEvent(kind: .maintenance, maintenance: self.status(progress: Int64(percent))))
        self.sendPacket()
      } }
  }
  func cancel(_ completion: @escaping (Result<NativeMaintenanceStatus, Error>) -> Void) {
    guard !unsafe else { completion(.failure(bridgeError("cancellation_unsafe", "No verified mid-flash abort. Keep power; reconcile any interruption."))); return }
    guard !terminal else { completion(.failure(bridgeError("invalid_update", "Update already ended."))); return }
    phase = "cancelled"; terminal = true
    let pending = reply; reply = nil
    cleanup { do { try self.journal.clear(); pending?(.failure(bridgeError("cancelled", "Preflight cancelled."))); completion(.success(self.status())); self.closed(nil) } catch { pending?(.failure(error)); completion(.failure(error)); self.closed(error) } }
  }
  func interrupted(_ error: Error, force: Bool = false) {
    let expectedReboot = phase == "wifi_teardown" && (error as? PigeonError)?.code == "disconnected"
    if force || (!reconnecting && !expectedReboot) { fail(error) }
  }
  private func finish() {
    phase = "completed"; unsafe = false; terminal = true
    let reply = self.reply; self.reply = nil
    cleanup { do { try self.journal.clear(); self.emit(NativeEvent(kind: .maintenance, maintenance: self.status())); reply?(.success(self.status())); self.closed(nil) } catch { reply?(.failure(error)); self.closed(error) } }
  }
  private func fail(_ error: Error) {
    guard !terminal else { return }; terminal = true; phase = unsafe ? "interrupted" : "failed"
    let value = status((error as? PigeonError)?.message ?? error.localizedDescription), reply = self.reply; self.reply = nil
    do { if unsafe { try journal.write(value) } else { try journal.clear() } }
    catch { emit(NativeEvent(kind: .error, code: "journal_error", message: error.localizedDescription)) }
    cleanup { self.emit(NativeEvent(kind: .maintenance, maintenance: value)); reply?(.failure(error)); self.closed(error) }
  }
  private func cleanup(_ done: @escaping () -> Void) {
    deadline?.cancel(); deadline = nil; overall?.cancel(); overall = nil; server?.close(); server = nil; dfuData.removeAll()
    if let observer = backgroundObserver { NotificationCenter.default.removeObserver(observer) }; backgroundObserver = nil
    if let value = restoredIdleTimer { UIApplication.shared.isIdleTimerDisabled = value }; restoredIdleTimer = nil
    let network = self.network; self.network = nil
    let complete = { if !self.unsafe { try? FileManager.default.removeItem(at: self.directory) }; done() }
    if let network = network { network.closeNetwork { error in if let error = error { self.emit(NativeEvent(kind: .error, code: "network_cleanup", message: error.localizedDescription)) }; complete() } } else { complete() }
  }
}
#endif
