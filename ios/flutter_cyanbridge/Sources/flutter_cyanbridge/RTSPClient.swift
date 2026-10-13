// SPDX-License-Identifier: Apache-2.0
import Foundation
import Network

/// Restricted local H264 RTSP/1.0 over interleaved TCP. No redirects/auth/UDP fallback.
final class RTSPClient {
  private let queue = DispatchQueue(label: "com.devsolux.cyanbridge.rtsp")
  private let url: URL, local: String, decoder: H264Texture, failed: (Error) -> Void
  private var connection: NWConnection?, framer = RTSPFramer(), assembler = H264RtpAssembler()
  private var sequence = 0, pending: (Int, String)?
  private var session: RTSPSession?, track: URL?, playing = false, stopped = false
  private var lastRtp = Date(), deadline = Date()
  private var lastRequest = Date()
  private var ticker: DispatchWorkItem?
  init(url: URL, local: String, decoder: H264Texture, failed: @escaping (Error) -> Void) { self.url = url; self.local = local; self.decoder = decoder; self.failed = failed }
  func start() {
    queue.async {
      guard let host = self.url.host, let port = NWEndpoint.Port(rawValue: UInt16(self.url.port ?? 554)), let local = IPv4Address(self.local), DevicePolicy.ipv4(host) else { self.fail(bridgeError("preview_protocol", "Invalid local RTSP endpoint.")); return }
      let parameters = NWParameters.tcp; parameters.requiredInterfaceType = .wifi
      parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(local), port: .any)
      let client = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters); self.connection = client
      client.stateUpdateHandler = { state in
        guard !self.stopped else { return }
        switch state {
        case .ready: self.request("DESCRIBE", self.url, extra: "Accept: application/sdp\r\n"); self.receive()
        case .failed(let error): self.fail(error)
        case .waiting(let error): self.fail(error)
        default: break
        }
      }
      client.start(queue: self.queue); self.tick()
    }
  }
  private func request(_ method: String, _ target: URL, extra: String = "") {
    guard !stopped, pending == nil else { return }
    sequence += 1; pending = (sequence, method); lastRequest = Date(); deadline = lastRequest.addingTimeInterval(15)
    let text = "\(method) \(target.absoluteString) RTSP/1.0\r\nCSeq: \(sequence)\r\nUser-Agent: flutter_cyanbridge/1.0.0\r\n\(session.map { "Session: \($0.id)\r\n" } ?? "")\(extra)\r\n"
    connection?.send(content: Data(text.utf8), completion: .contentProcessed { error in if let error = error { self.fail(error) } })
  }
  private func receive() {
    connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
      guard !self.stopped else { return }
      do {
        if let data = data {
          for message in try self.framer.append(data) {
            switch message {
            case .response(let status, let sequence, let headers, let body): try self.response(status, sequence, headers, body)
            case .packet(let channel, let bytes):
              guard channel == 0 || channel == 1 else { throw bridgeError("preview_protocol", "Unexpected RTP channel.") }
              if channel == 0 && self.playing {
                self.lastRtp = Date()
                if let units = try self.assembler.append(bytes) { try self.decoder.decode(units) }
              }
            }
          }
        }
        if let error = error { throw error }
        if complete { throw bridgeError("preview_ended", "RTSP connection ended.") }
        self.receive()
      } catch { self.fail(error) }
    }
  }
  private func response(_ code: Int, _ cseq: Int, _ headers: [String: String], _ body: Data) throws {
    guard let pending = pending, pending.0 == cseq, code == 200 else { throw bridgeError("preview_protocol", "Unexpected RTSP status/CSeq (\(code)).") }
    self.pending = nil
    switch pending.1 {
    case "DESCRIBE":
      guard let base = headers["content-base"].flatMap(URL.init(string:)) ?? URL(string: url.absoluteString + "/") else { throw bridgeError("preview_protocol", "Invalid SDP base.") }
      guard base.scheme == url.scheme, base.host == url.host, base.port == url.port, base.user == nil, base.password == nil else { throw bridgeError("preview_protocol", "Cross-device SDP base rejected.") }
      let description = try RTSPDescription.parse(body, base: base)
      track = description.control; assembler.payloadType = description.payload
      try decoder.decode(description.parameterSets)
      request("SETUP", description.control, extra: "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n")
    case "SETUP":
      let value = try RTSPSession.parse(headers["session"])
      guard headers["transport"]?.lowercased().contains("rtp/avp/tcp") == true,
        headers["transport"]?.lowercased().contains("interleaved=0-1") == true else { throw bridgeError("preview_protocol", "Server did not accept interleaved TCP.") }
      session = value; request("PLAY", url, extra: "Range: npt=0.000-\r\n"); tick()
    case "PLAY": playing = true; lastRtp = Date()
    case "OPTIONS": break
    default: throw bridgeError("preview_protocol", "Unexpected RTSP operation.")
    }
  }
  private func tick() {
    ticker?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self = self, !self.stopped else { return }
      if self.pending != nil && Date() >= self.deadline { self.fail(bridgeError("timeout", "RTSP command timed out.")); return }
      if self.playing && Date().timeIntervalSince(self.lastRtp) > 15 { self.fail(bridgeError("timeout", "RTSP video stalled.")); return }
      if self.playing && self.pending == nil && self.session?.keepAliveDue(lastRequest: self.lastRequest, now: Date()) == true { self.request("OPTIONS", self.url) }
      self.tick()
    }
    ticker = work
    queue.asyncAfter(deadline: .now() + min(1, session?.keepAliveInterval ?? 1), execute: work)
  }
  private func fail(_ error: Error) {
    guard !stopped else { return }; stopped = true
    ticker?.cancel(); ticker = nil
    connection?.cancel(); connection = nil; decoder.close()
    DispatchQueue.main.async { self.failed(error) }
  }
  func close(_ completion: @escaping () -> Void) {
    queue.async {
      guard !self.stopped else { DispatchQueue.main.async(execute: completion); return }
      self.stopped = true; self.decoder.close()
      self.ticker?.cancel(); self.ticker = nil
      let connection = self.connection; self.connection = nil
      if let session = self.session {
        let text = "TEARDOWN \(self.url.absoluteString) RTSP/1.0\r\nCSeq: \(self.sequence + 1)\r\nSession: \(session.id)\r\n\r\n"
        connection?.send(content: Data(text.utf8), completion: .contentProcessed { _ in connection?.cancel() })
        self.queue.asyncAfter(deadline: .now() + 1) { connection?.cancel() }
      } else { connection?.cancel() }
      DispatchQueue.main.async(execute: completion)
    }
  }
}
