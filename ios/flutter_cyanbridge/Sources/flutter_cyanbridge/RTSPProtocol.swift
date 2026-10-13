// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Validated session identity and deterministic keepalive policy, consumed by RTSPClient.
struct RTSPSession {
  let id: String
  let keepAliveInterval: TimeInterval
  static func parse(_ header: String?) throws -> RTSPSession {
    guard let header = header, header.utf8.count <= 512 else {
      throw bridgeError("preview_protocol", "Missing or oversized RTSP session.")
    }
    let parts = header.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
    let id = parts[0]
    guard !id.isEmpty, id.count <= 256,
      id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0) }),
      parts.count <= 2 else {
      throw bridgeError("preview_protocol", "Invalid RTSP session.")
    }
    var timeout: UInt64 = 60 // RTSP/1.0 default, RFC 2326 section 12.37.
    if parts.count == 2 {
      let parameter = parts[1].components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespaces) }
      guard parameter.count == 2, parameter[0].lowercased() == "timeout",
        !parameter[1].isEmpty, parameter[1].utf8.allSatisfy({ (48...57).contains($0) }),
        let seconds = UInt64(parameter[1]), seconds > 0 else {
        throw bridgeError("preview_protocol", "Invalid RTSP session timeout.")
      }
      timeout = seconds
    }
    return RTSPSession(id: id, keepAliveInterval: min(20, TimeInterval(timeout) / 2))
  }
  func keepAliveDue(lastRequest: Date, now: Date) -> Bool {
    now.timeIntervalSince(lastRequest) >= keepAliveInterval
  }
}

/// Bounded RTSP/1.0 response and interleaved RTP parser (RFC 2326 section 10.12).
enum RTSPMessage {
  case response(Int, Int, [String: String], Data)
  case packet(UInt8, Data)
}
struct RTSPFramer {
  private var buffer = Data()
  mutating func append(_ data: Data) throws -> [RTSPMessage] {
    buffer.append(data)
    guard buffer.count <= 262144 else { throw bridgeError("preview_protocol", "RTSP buffer exceeds limit.") }
    var result: [RTSPMessage] = []
    while !buffer.isEmpty {
      // Normalize indices after consuming a previous Data prefix.
      buffer = Data(buffer)
      if buffer[0] == 36 {
        guard buffer.count >= 4 else { break }
        let size = Int(buffer[2]) * 256 + Int(buffer[3])
        guard size > 0 else { throw bridgeError("preview_protocol", "Empty interleaved packet.") }
        guard buffer.count >= size + 4 else { break }
        result.append(.packet(buffer[1], Data(buffer[4..<size+4]))); buffer.removeFirst(size+4)
      } else {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
          guard buffer.count <= 32768 else { throw bridgeError("preview_protocol", "Oversized RTSP headers.") }; break
        }
        guard end.upperBound <= 32768, let text = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { throw bridgeError("preview_protocol", "Invalid RTSP headers.") }
        let lines = text.components(separatedBy: "\r\n"), status = lines[0].split(separator: " ")
        guard status.count >= 2, status[0] == "RTSP/1.0", let code = Int(status[1]) else { throw bridgeError("preview_protocol", "Unexpected RTSP response.") }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
          guard let colon = line.firstIndex(of: ":") else { throw bridgeError("preview_protocol", "Malformed RTSP header.") }
          let key = line[..<colon].lowercased(), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
          guard headers[key] == nil else { throw bridgeError("preview_protocol", "Duplicate RTSP header.") }; headers[key] = value
        }
        guard let cseq = headers["cseq"].flatMap(Int.init) else { throw bridgeError("preview_protocol", "Missing RTSP CSeq.") }
        let length: Int
        if let value = headers["content-length"] {
          guard let parsed = Int(value), parsed >= 0, parsed <= 131072 else { throw bridgeError("preview_protocol", "Invalid SDP size.") }; length = parsed
        } else { length = 0 }
        guard buffer.count >= end.upperBound + length else { break }
        result.append(.response(code, cseq, headers, Data(buffer[end.upperBound..<end.upperBound+length])))
        buffer.removeFirst(end.upperBound + length)
      }
    }
    return result
  }
}

/// RFC 6184 single NAL, STAP-A and FU-A. Loss discards incomplete access units.
struct H264RtpAssembler {
  var payloadType: UInt8 = 96
  private var sequence: UInt16?, timestamp: UInt32?, ssrc: UInt32?
  private var units: [Data] = [], fragment = Data(), total = 0
  private var fragmentType: UInt8 = 0
  private var awaitingIdr = true
  mutating func append(_ packet: Data) throws -> [Data]? {
    let b = [UInt8](packet)
    guard b.count >= 12, b[0] >> 6 == 2, b[1] & 127 == payloadType else { throw bridgeError("preview_protocol", "Invalid RTP version/payload.") }
    func u32(_ i: Int) -> UInt32 { UInt32(b[i]) << 24 | UInt32(b[i+1]) << 16 | UInt32(b[i+2]) << 8 | UInt32(b[i+3]) }
    let seq = UInt16(b[2]) << 8 | UInt16(b[3]), ts = u32(4), source = u32(8)
    if (sequence.map { seq != $0 &+ 1 } ?? false) || (ssrc != nil && ssrc != source) {
      units.removeAll(); fragment.removeAll(); total = 0; awaitingIdr = true
    }
    sequence = seq; ssrc = source
    if timestamp != ts {
      // A timestamp change before the marker discarded a reference picture.
      // Its dependent pictures cannot be decoded safely until a new IDR.
      if !units.isEmpty || !fragment.isEmpty { awaitingIdr = true }
      units.removeAll(); fragment.removeAll(); total = 0; timestamp = ts
    }
    var offset = 12 + Int(b[0] & 15) * 4, end = b.count
    guard offset <= end else { throw bridgeError("preview_protocol", "Truncated RTP CSRC list.") }
    if b[0] & 16 != 0 {
      guard offset + 4 <= end else { throw bridgeError("preview_protocol", "Truncated RTP extension.") }
      let size = (Int(b[offset+2]) * 256 + Int(b[offset+3])) * 4; offset += 4 + size
    }
    if b[0] & 32 != 0 { let padding = Int(b.last ?? 0); guard padding > 0 && padding <= end-offset else { throw bridgeError("preview_protocol", "Invalid RTP padding.") }; end -= padding }
    guard offset < end else { throw bridgeError("preview_protocol", "Empty/truncated RTP payload.") }
    let payload = Array(b[offset..<end]), type = payload[0] & 31
    guard payload[0] & 128 == 0 else { throw bridgeError("preview_protocol", "Invalid H264 forbidden bit.") }
    func validNal(_ value: [UInt8]) -> Bool { !value.isEmpty && (1...23).contains(value[0] & 31) && value[0] & 128 == 0 }
    if (1...23).contains(type) {
      guard fragment.isEmpty else { throw bridgeError("preview_protocol", "Interrupted H264 fragment.") }; units.append(Data(payload)); total += payload.count
    } else if type == 24 {
      guard fragment.isEmpty else { throw bridgeError("preview_protocol", "Invalid aggregate during fragmentation.") }
      var index = 1
      while index < payload.count {
        guard index + 2 <= payload.count else { throw bridgeError("preview_protocol", "Truncated STAP-A size.") }
        let size = Int(payload[index]) * 256 + Int(payload[index+1]); index += 2
        guard size > 0 && index + size <= payload.count else { throw bridgeError("preview_protocol", "Invalid STAP-A NAL size.") }
        let value = Array(payload[index..<index+size]); guard validNal(value) else { throw bridgeError("preview_protocol", "Invalid STAP-A NAL.") }
        units.append(Data(value)); total += size; index += size
      }
    } else if type == 28 {
      guard payload.count >= 3, payload[1] & 32 == 0, (1...23).contains(payload[1] & 31) else { throw bridgeError("preview_protocol", "Invalid FU-A header.") }
      let start = payload[1] & 128 != 0, finish = payload[1] & 64 != 0
      guard !(start && finish) else { throw bridgeError("preview_protocol", "Invalid FU-A flags.") }
      if start {
        guard fragment.isEmpty else { throw bridgeError("preview_protocol", "Overlapping H264 fragments.") }
        fragmentType = (payload[0] & 224) | (payload[1] & 31); fragment = Data([fragmentType])
      } else if fragment.isEmpty { return nil }
      guard fragmentType == ((payload[0] & 224) | (payload[1] & 31)) else { throw bridgeError("preview_protocol", "FU-A type changed.") }
      fragment.append(contentsOf: payload.dropFirst(2))
      if finish { total += fragment.count; units.append(fragment); fragment.removeAll() }
    } else { throw bridgeError("unsupported", "H264 interleaved packetization modes are unsupported.") }
    guard total + fragment.count <= 8 * 1024 * 1024, units.count <= 512 else { throw bridgeError("preview_protocol", "H264 access unit exceeds limit.") }
    guard b[1] & 128 != 0, fragment.isEmpty else { return nil }
    let value = units; units.removeAll(); total = 0
    if value.contains(where: { $0.first.map { $0 & 31 == 5 } ?? false }) { awaitingIdr = false }
    if awaitingIdr && value.contains(where: { $0.first.map { (1...5).contains($0 & 31) } ?? false }) { return nil }
    return value
  }
}

struct RTSPDescription {
  let control: URL
  let payload: UInt8
  let parameterSets: [Data]
  static func parse(_ data: Data, base: URL) throws -> RTSPDescription {
    guard let text = String(data: data, encoding: .utf8) else { throw bridgeError("preview_protocol", "SDP is not UTF-8.") }
    var video = false, selected = false, advertised: [UInt8] = [], payloads: [UInt8] = []
    var control: String?, parameters: [UInt8: String] = [:]
    for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
      if line.hasPrefix("m=") {
        video = line.hasPrefix("m=video ") && !selected
        if video {
          selected = true
          let words = line.split(separator: " ")
          guard words.count >= 4, words[2] == "RTP/AVP" else { throw bridgeError("unsupported", "Unsupported SDP transport.") }
          advertised = words.dropFirst(3).compactMap { UInt8($0) }
        }
      }
      if !video { continue }
      if line.hasPrefix("a=rtpmap:") {
        let words = line.dropFirst(9).split(separator: " ")
        if words.count == 2, words[1].uppercased() == "H264/90000", let p = UInt8(words[0]), advertised.contains(p) { payloads.append(p) }
      }
      if line.hasPrefix("a=control:") { control = String(line.dropFirst(10)) }
      if line.hasPrefix("a=fmtp:") {
        let words = line.dropFirst(7).split(separator: " ", maxSplits: 1)
        guard words.count == 2, let p = UInt8(words[0]), parameters[p] == nil else { throw bridgeError("preview_protocol", "Invalid or duplicate SDP parameters.") }
        parameters[p] = String(words[1])
      }
    }
    guard let type = payloads.first, type <= 127, let control = control, control != "*",
      let url = URL(string: control, relativeTo: base)?.absoluteURL,
      url.scheme == "rtsp", url.host == base.host, url.port == base.port, url.user == nil, url.password == nil else { throw bridgeError("preview_protocol", "No same-device H264 video track in SDP.") }
    var sets: [Data] = []
    if let fmtp = parameters[type] {
      for value in fmtp.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
        if value.hasPrefix("packetization-mode="), value != "packetization-mode=0", value != "packetization-mode=1" { throw bridgeError("unsupported", "Unsupported H264 packetization mode.") }
        if value.hasPrefix("sprop-parameter-sets=") {
          for encoded in value.dropFirst(21).split(separator: ",") {
            guard let bytes = Data(base64Encoded: String(encoded)), !bytes.isEmpty, bytes.count <= 65536, let nal = bytes.first, [7,8].contains(nal & 31) else { throw bridgeError("preview_protocol", "Invalid H264 parameter sets.") }
            sets.append(bytes)
          }
          guard !sets.isEmpty, sets.count <= 16 else { throw bridgeError("preview_protocol", "Invalid parameter-set count.") }
        }
      }
    }
    return RTSPDescription(control: url, payload: type, parameterSets: sets)
  }
}
