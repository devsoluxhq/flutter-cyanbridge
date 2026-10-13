// SPDX-License-Identifier: Apache-2.0
import Foundation
import Flutter
import VideoToolbox
import CoreMedia

/// Native hardware decoding and latest-frame texture; no video pixels cross Pigeon.
final class H264Texture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var pixel: CVPixelBuffer?
  private var sps: Data?, pps: Data?, format: CMVideoFormatDescription?, session: VTDecompressionSession?
  private var waitingForIdr = true
  private let frame: () -> Void, failed: (Error) -> Void
  init(frame: @escaping () -> Void, failed: @escaping (Error) -> Void) { self.frame = frame; self.failed = failed }
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock(); defer { lock.unlock() }
    guard let pixel = pixel else { return nil }; return Unmanaged.passRetained(pixel)
  }
  func decode(_ units: [Data]) throws {
    var picture = Data(), idr = false
    for unit in units {
      guard let first = unit.first else { continue }
      switch first & 31 {
      case 7: if sps != unit { sps = unit; resetDecoder() }
      case 8: if pps != unit { pps = unit; resetDecoder() }
      case 1...5:
        idr = idr || first & 31 == 5
        var length = UInt32(unit.count).bigEndian
        withUnsafeBytes(of: &length) { picture.append(contentsOf: $0) }; picture.append(unit)
      default: break
      }
    }
    guard !picture.isEmpty, sps != nil, pps != nil else { return }
    if waitingForIdr && !idr { return }
    if session == nil { try createDecoder() }
    guard let session = session, let format = format else { throw bridgeError("preview_decode", "Missing H264 decoder.") }
    waitingForIdr = false
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: picture.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: picture.count, flags: 0, blockBufferOut: &block) == noErr, let block = block else { throw bridgeError("preview_decode", "Cannot allocate video sample.") }
    let copy = picture.withUnsafeBytes { bytes in CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: picture.count) }
    guard copy == noErr else { throw bridgeError("preview_decode", "Cannot copy encoded sample.") }
    var sample: CMSampleBuffer?, size = picture.count
    guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample = sample else { throw bridgeError("preview_decode", "Cannot create video sample.") }
    let result = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], frameRefcon: nil, infoFlagsOut: nil)
    guard result == noErr else { throw bridgeError("preview_decode", "VideoToolbox rejected H264 frame (\(result)).") }
  }
  private func createDecoder() throws {
    guard let sps = sps, let pps = pps, sps.count <= 65536, pps.count <= 65536 else { throw bridgeError("preview_decode", "Invalid H264 parameter sets.") }
    let result = sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
      let pointers = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
      let sizes = [sps.count, pps.count]
      return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
    } }
    guard result == noErr, let format = format else { throw bridgeError("preview_decode", "Invalid SPS/PPS (\(result)).") }
    let dimensions = CMVideoFormatDescriptionGetDimensions(format)
    guard dimensions.width > 0 && dimensions.width <= 4096 && dimensions.height > 0 && dimensions.height <= 4096 else { throw bridgeError("preview_decode", "Unsupported video dimensions.") }
    var callback = VTDecompressionOutputCallbackRecord(decompressionOutputCallback: { ref, _, status, _, image, _, _ in
      guard let ref = ref else { return }
      let owner = Unmanaged<H264Texture>.fromOpaque(ref).takeUnretainedValue()
      guard status == noErr else { owner.failed(bridgeError("preview_decode", "Hardware decoder failed (\(status)).")); return }
      guard let image = image else { return } // Dropped output is handled by the decoded-frame deadline.
      owner.lock.lock(); owner.pixel = image; owner.lock.unlock(); owner.frame()
    }, decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque())
    let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey: [:]]
    let created = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: attributes as CFDictionary, outputCallback: &callback, decompressionSessionOut: &session)
    guard created == noErr else { throw bridgeError("preview_decode", "Cannot create H264 decoder (\(created)).") }
  }
  private func resetDecoder() {
    if let session = session { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session) }
    session = nil; format = nil; waitingForIdr = true
  }
  func close() { resetDecoder(); lock.lock(); pixel = nil; lock.unlock() }
}
