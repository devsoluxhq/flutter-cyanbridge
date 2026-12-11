import Flutter
import UIKit
import CoreVideo
import XCTest
@testable import flutter_cyanbridge

final class RunnerTests: XCTestCase {
  func testPlatformVersion() {
    let resultReceived = expectation(description: "Native version returned")
    CyanBridgePlugin().handle(FlutterMethodCall(methodName: "getPlatformVersion", arguments: nil)) { result in
      XCTAssertEqual(result as? String, "iOS " + UIDevice.current.systemVersion)
      resultReceived.fulfill()
    }
    waitForExpectations(timeout: 1)
  }

  func testUnknownMethod() {
    let resultReceived = expectation(description: "Unknown method rejected")
    CyanBridgePlugin().handle(FlutterMethodCall(methodName: "unknown", arguments: nil)) { result in
      XCTAssertTrue((result as AnyObject?) === (FlutterMethodNotImplemented as AnyObject))
      resultReceived.fulfill()
    }
    waitForExpectations(timeout: 1)
  }

  func testManifestValidationAndOrder() throws {
    XCTAssertEqual(try DevicePolicy.manifest(Data("one.jpg\r\ntwo.mp4\none.jpg\n".utf8)), ["one.jpg", "two.mp4"])
    for name in ["../one.jpg", "/one.jpg", "..", "one\\two", "one\0two"] {
      XCTAssertThrowsError(try DevicePolicy.manifest(Data(name.utf8)))
    }
    XCTAssertThrowsError(try DevicePolicy.manifest(Data([0xff])))
  }

  func testEndpointValidation() {
    XCTAssertTrue(DevicePolicy.ipv4("192.168.49.2"))
    for value in ["3.192.168.31", "127.0.0.1", "256.1.1.1", "localhost", "192.168.49", "192.168.49.1.evil"] {
      XCTAssertFalse(DevicePolicy.ipv4(value))
    }
  }

  func testEndpointRejectsNonCanonicalOctets() {
    for value in ["10.0.0.1", "192.168.0.10", "172.16.0.0", "169.254.0.1"] {
      XCTAssertTrue(DevicePolicy.ipv4(value), value)
    }
    for value in ["010.0.0.1", "10.00.0.1", "10.0.0.01", "192.168.049.2", "192.168.49.002", "0x0a.0.0.1", "10.0.0.+1", "10.0.0.١"] {
      XCTAssertFalse(DevicePolicy.ipv4(value), value)
      XCTAssertThrowsError(try maintenanceLocalAddress(peer: value), value)
    }
  }

  func testOwnershipIsolation() {
    let first = NSObject(), second = NSObject()
    defer { VendorOwnership.shared.release(first); VendorOwnership.shared.release(second) }
    XCTAssertTrue(VendorOwnership.shared.acquire(first))
    XCTAssertFalse(VendorOwnership.shared.acquire(second))
    VendorOwnership.shared.release(second)
    XCTAssertTrue(VendorOwnership.shared.owns(first))
    VendorOwnership.shared.release(first)
    XCTAssertTrue(VendorOwnership.shared.acquire(second))
  }

  func testSimulatorReportsRealSdkLimitation() throws {
    #if targetEnvironment(simulator)
    let plugin = CyanBridgePlugin()
    let availability = try plugin.getAvailability()
    XCTAssertFalse(availability.sdkAvailable)
    XCTAssertTrue(availability.commands.isEmpty)
    XCTAssertThrowsError(try plugin.initialize())
    #endif
  }

  func testPluginPublishesItsCleanupOwner() {
    let controller = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .compactMap { $0.rootViewController as? FlutterViewController }.first
    guard let engine = controller?.engine,
      let registrar = engine.registrar(forPlugin: "CyanBridgeLifecycleTest") else {
      XCTFail("Missing running application's Flutter registrar"); return
    }
    CyanBridgePlugin.register(with: registrar)
    XCTAssertTrue(engine.valuePublished(byPlugin: "CyanBridgeLifecycleTest") is CyanBridgePlugin)
  }


}

final class MaintenanceTests: XCTestCase {
  private func profile() -> ValidationProfile {
    ValidationProfile(data: ["id":"synthetic-test-only", "model":"fixture", "deviceIds":["11111111-1111-1111-1111-111111111111"], "validationEvidence":"fixture", "expiresAtMillis":2000,
      "device":["hardware":"h","firmware":"b0","wifiHardware":"w","wifiFirmware":"w0"],
      "firmware":["recoveryEvidence":"fixture","compatibilityEvidence":"fixture","authenticityEvidence":"fixture","protocolEvidence":"fixture",
        "targetWifi":"w1","targetBle":"b1","wifiSha256":String(repeating:"a",count:64),"bleSha256":String(repeating:"b",count:64),"wifiBytes":10,"bleBytes":10,"minimumBattery":50,"chargingRequired":true,"dfuBandType":0],
      "preview":["activation":"external","codec":"H264","transport":"tcp","activationEvidence":"fixture","exitEvidence":"fixture","networkEvidence":"fixture","ssid":"fixture","port":554,"path":"/validated"]])
  }
  func testFirmwarePolicyExpiryBankAndExactPairs() throws {
    let p = profile(); try MaintenancePolicy.validate(p, feature:"firmware", now:Date(timeIntervalSince1970:1))
    XCTAssertThrowsError(try MaintenancePolicy.validate(p, feature:"firmware", now:Date(timeIntervalSince1970:2)))
    var data = p.data, f = try p.feature("firmware"); f.removeValue(forKey:"dfuBandType"); data["firmware"] = f
    XCTAssertThrowsError(try MaintenancePolicy.validate(ValidationProfile(data:data), feature:"firmware", now:Date(timeIntervalSince1970:1)))
    let partial = NativeDeviceInfo(hardware:"h",firmware:"b0",wifiHardware:"w",wifiFirmware:"w1")
    XCTAssertFalse(MaintenancePolicy.matches(p,partial)); XCTAssertFalse(MaintenancePolicy.matches(p,partial,target:true))
    XCTAssertTrue(MaintenancePolicy.matches(p,NativeDeviceInfo(hardware:"h",firmware:"b1",wifiHardware:"w",wifiFirmware:"w1"),target:true))
  }
  func testPreviewPolicyRejectsGuessedModeAndTraversal() throws {
    let p=profile(); try MaintenancePolicy.validate(p,feature:"preview",now:Date(timeIntervalSince1970:1))
    for (key,value) in [("activation","ble"),("transport","udp"),("path","/../reset")] {
      var d=p.data, f=try p.feature("preview"); f[key]=value; d["preview"]=f
      XCTAssertThrowsError(try MaintenancePolicy.validate(ValidationProfile(data:d),feature:"preview",now:Date(timeIntervalSince1970:1)))
    }
  }
  func testInterruptedOriginalPairRequiresExplicitRecoveryAcknowledgement() throws {
    let saved=NativeMaintenanceStatus(id:"operation",profileId:"fixture",deviceId:"device",phase:"interrupted",requiresRecovery:true,cancellable:false)
    XCTAssertThrowsError(try MaintenancePolicy.recoveryAcknowledgement(saved,target:false,id:nil))
    XCTAssertThrowsError(try MaintenancePolicy.recoveryAcknowledgement(saved,target:false,id:"other"))
    try MaintenancePolicy.recoveryAcknowledgement(saved,target:false,id:"operation")
    try MaintenancePolicy.recoveryAcknowledgement(saved,target:true,id:nil)
  }
  func testAcceptanceBelongsToRecordedUnit() throws {
    try MaintenancePolicy.requireDevice(profile(), "11111111-1111-1111-1111-111111111111")
    XCTAssertThrowsError(try MaintenancePolicy.requireDevice(profile(), "22222222-2222-2222-2222-222222222222"))
  }
  func testChecksumGoldenVectorAndStaging() throws {
    XCTAssertEqual(MaintenancePolicy.crc16(Data("123456789".utf8)),0x4b37)
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    let input=directory.appendingPathComponent("input.bin"), output=directory.appendingPathComponent("output.bin")
    try Data("abc".utf8).write(to:input)
    try MaintenancePolicy.stage(input.path,to:output,bytes:3,hash:"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    XCTAssertEqual(try Data(contentsOf:output),Data("abc".utf8))
    XCTAssertThrowsError(try MaintenancePolicy.stage(input.path,to:output,bytes:3,hash:String(repeating:"0",count:64)))
    XCTAssertFalse(FileManager.default.fileExists(atPath:output.path))
  }
  func testFirmwareServerRequestRestrictions() {
    let p="/private.swu"
    XCTAssertTrue(FirmwareHttpServer.requestAllowed("GET \(p) HTTP/1.1\r\nHost: local\r\n\r\n",path:p))
    for request in ["GET /other HTTP/1.1\r\n\r\n","POST \(p) HTTP/1.1\r\n\r\n","GET \(p) HTTP/1.1\r\nRange: bytes=0-1\r\n\r\n"] {
      XCTAssertFalse(FirmwareHttpServer.requestAllowed(request,path:p))
    }
  }
  func testFramerHandlesPartialAndCoalescedMessages() throws {
    var f=RTSPFramer()
    XCTAssertTrue(try f.append(Data("RTSP/1.0 200 OK\r\nCSeq: 1\r\nContent-Length: 3\r\n\r\na".utf8)).isEmpty)
    let messages=try f.append(Data("bc".utf8)+Data([36,0,0,2,1,2])+Data("RTSP/1.0 200 OK\r\nCSeq: 2\r\n\r\n".utf8))
    XCTAssertEqual(messages.count,3)
    if case .response(200,1,_,let body)=messages[0] { XCTAssertEqual(body,Data("abc".utf8)) } else { XCTFail() }
    if case .packet(0,let packet)=messages[1] { XCTAssertEqual(packet,Data([1,2])) } else { XCTFail() }
  }
  func testFramerRejectsAmbiguousAndOversizedHeaders() {
    for text in ["RTSP/1.0 200 OK\r\nCSeq: 1\r\nCSeq: 2\r\n\r\n","RTSP/1.0 200 OK\r\nCSeq: 1\r\nContent-Length: -1\r\n\r\n",String(repeating:"x",count:32769)] {
      var f=RTSPFramer(); XCTAssertThrowsError(try f.append(Data(text.utf8)))
    }
  }
  private func rtp(_ seq: UInt16,_ timestamp: UInt8,_ payload:[UInt8],marker:Bool=true) -> Data {
    Data([128,marker ? 224:96,UInt8(seq >> 8),UInt8(seq & 255),0,0,0,timestamp,0,0,0,1]+payload)
  }
  func testH264FragmentationLossAndSequenceWrap() throws {
    var a=H264RtpAssembler()
    XCTAssertNil(try a.append(rtp(65535,1,[0x7c,0x85,1,2],marker:false)))
    XCTAssertEqual(try a.append(rtp(0,1,[0x7c,0x45,3])),[Data([0x65,1,2,3])])
    XCTAssertNil(try a.append(rtp(2,2,[0x41,9]))) // Missing seq 1: wait for IDR.
    XCTAssertEqual(try a.append(rtp(3,3,[0x65,7])),[Data([0x65,7])])
    XCTAssertThrowsError(try a.append(rtp(4,4,[0x7c,0xc5,1])))
  }
  func testH264StapAndTruncation() throws {
    var a=H264RtpAssembler()
    XCTAssertEqual(try a.append(rtp(1,1,[24,0,2,0x67,1,0,2,0x68,2])),[Data([0x67,1]),Data([0x68,2])])
    XCTAssertThrowsError(try a.append(rtp(2,2,[24,0,5,0x65,1])))
    XCTAssertThrowsError(try a.append(Data([128,224])))
  }
  func testSdpRejectsCrossDeviceControls() throws {
    let base=try XCTUnwrap(URL(string:"rtsp://192.168.49.2:554/stream/"))
    let valid="v=0\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\na=control:track1\r\n"
    XCTAssertEqual(try RTSPDescription.parse(Data(valid.utf8),base:base).control.absoluteString,"rtsp://192.168.49.2:554/stream/track1")
    XCTAssertThrowsError(try RTSPDescription.parse(Data(valid.replacingOccurrences(of:"track1",with:"rtsp://192.168.49.1:554/other").utf8),base:base))
  }
  func testJournalSurvivesRestartAndRejectsCorruption() throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:directory) }
    let id=UUID().uuidString
    try MaintenanceJournal(directory:directory).write(NativeMaintenanceStatus(id:id,profileId:"fixture",deviceId:"device",phase:"interrupted",requiresRecovery:true,cancellable:false))
    let restarted=MaintenanceJournal(directory:directory)
    XCTAssertEqual(try restarted.read()?.id,id); XCTAssertEqual(try restarted.read()?.requiresRecovery,true)
    try Data("corrupt".utf8).write(to:directory.appendingPathComponent("journal.json"))
    XCTAssertThrowsError(try restarted.read())
    try restarted.clear(); XCTAssertNil(try restarted.read())
  }
  func testNativeH264TextureDecodesAFrameAndReleasesIt() throws {
    // Synthetic 16x16 black baseline frame generated with ffmpeg/libx264.
    let decoded = expectation(description: "VideoToolbox decoded frame")
    let renderer = H264Texture(frame: { decoded.fulfill() }, failed: { error in XCTFail("Decode failed: \(error)") })
    defer { renderer.close() }
    let encoded: [Data?] = [
      Data(base64Encoded: "Z0LACtp7ARAAAAMAEAAAAwAo8SJq"),
      Data(base64Encoded: "aM4PyA=="),
      Data(base64Encoded: "ZYiEOiYoAAkC4A==")
    ]
    try renderer.decode(encoded.map { try XCTUnwrap($0) })
    wait(for: [decoded], timeout: 5)
    let pixel = try XCTUnwrap(renderer.copyPixelBuffer()?.takeRetainedValue())
    XCTAssertEqual(CVPixelBufferGetWidth(pixel),16); XCTAssertEqual(CVPixelBufferGetHeight(pixel),16)
    renderer.close(); XCTAssertNil(renderer.copyPixelBuffer())
  }
  func testSimulatorBlocksFirmwareAndPreview() {
    #if targetEnvironment(simulator)
    let plugin=CyanBridgePlugin()
    plugin.prepareFirmwareUpdate(profileId:"fixture",wifiPath:"/a",blePath:"/b") { result in if case .success = result { XCTFail() } }
    plugin.beginPreview(profileId:"fixture",ssid:nil,password:nil,timeoutMillis:1000) { result in if case .success = result { XCTFail() } }
    #endif
  }
}

final class CommandContractTests: XCTestCase {
  func testStaleMediaCallbacksCannotOwnAReplacementRequest() {
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let url = URL(string: "http://127.0.0.1/test-only")!
    let old = session.downloadTask(with: url), replacement = session.downloadTask(with: url)
    old.cancel()
    XCTAssertFalse(DevicePolicy.currentTask(old, active: replacement))
    XCTAssertFalse(DevicePolicy.currentTask(old, active: nil))
    XCTAssertTrue(DevicePolicy.currentTask(replacement, active: replacement))
    let oldManifest = session.dataTask(with: url), newManifest = session.dataTask(with: url)
    XCTAssertFalse(DevicePolicy.currentTask(oldManifest, active: newManifest))
  }
  func testMacDiagnosticRequiresACompleteAddress() {
    XCTAssertEqual(DevicePolicy.macAddress("c4:e3:bf:c3:a4:02"), "C4:E3:BF:C3:A4:02")
    for value in ["", "not-a-MAC", "C4:E3:BF:C3:A4:02\n"] { XCTAssertNil(DevicePolicy.macAddress(value)) }
  }
  private func rtp(_ seq: UInt8, _ timestamp: UInt8, _ nal: [UInt8], marker: Bool) -> Data {
    Data([128, marker ? 224 : 96, 0, seq, 0, 0, 0, timestamp, 0, 0, 0, 1] + nal)
  }
  func testIncompleteReferencePictureRequiresANewIdr() throws {
    var assembler = H264RtpAssembler()
    XCTAssertNotNil(try assembler.append(rtp(1, 1, [0x65, 1], marker: true)))
    XCTAssertNil(try assembler.append(rtp(2, 2, [0x41, 2], marker: false)))
    XCTAssertNil(try assembler.append(rtp(3, 3, [0x41, 3], marker: true)))
    XCTAssertNotNil(try assembler.append(rtp(4, 4, [0x65, 4], marker: true)))
    XCTAssertNil(try assembler.append(rtp(5, 5, [0x7c, 0x81, 5], marker: false)))
    XCTAssertNil(try assembler.append(rtp(6, 6, [0x41, 6], marker: true)))
    XCTAssertNotNil(try assembler.append(rtp(7, 7, [0x65, 7], marker: true)))
  }
  func testSameVersionTargetsCannotMasqueradeAsACompletePair() throws {
    let base: [String: Any] = ["id":"synthetic-test-only", "model":"fixture", "deviceIds":["11111111-1111-1111-1111-111111111111"], "validationEvidence":"fixture", "expiresAtMillis":2000,
      "device":["hardware":"h","firmware":"b0","wifiHardware":"w","wifiFirmware":"w0"],
      "firmware":["recoveryEvidence":"fixture","compatibilityEvidence":"fixture","authenticityEvidence":"fixture","protocolEvidence":"fixture","targetWifi":"w1","targetBle":"b1","wifiSha256":String(repeating:"a",count:64),"bleSha256":String(repeating:"b",count:64),"wifiBytes":10,"bleBytes":10,"minimumBattery":50,"chargingRequired":true,"dfuBandType":0]]
    try MaintenancePolicy.validate(ValidationProfile(data: base), feature: "firmware", now: Date(timeIntervalSince1970: 1))
    for (key, value) in [("targetWifi", "w0"), ("targetBle", "b0")] {
      var data = base, firmware = base["firmware"] as! [String: Any]
      firmware[key] = value; data["firmware"] = firmware
      XCTAssertThrowsError(try MaintenancePolicy.validate(ValidationProfile(data: data), feature: "firmware", now: Date(timeIntervalSince1970: 1)))
    }
  }
  func testCorruptJournalCannotCoerceARecoveryFlagOrUseEmptyIdentity() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = MaintenanceJournal(directory: directory)
    var record: [String: Any] = ["id":UUID().uuidString,"profileId":"fixture","deviceId":"device","phase":"interrupted","requiresRecovery":true]
    for invalid in [0, 1, "false"] as [Any] {
      record["requiresRecovery"] = invalid
      try JSONSerialization.data(withJSONObject: record).write(to: directory.appendingPathComponent("journal.json"))
      XCTAssertThrowsError(try journal.read())
    }
    record["requiresRecovery"] = true; record["profileId"] = " "
    try JSONSerialization.data(withJSONObject: record).write(to: directory.appendingPathComponent("journal.json"))
    XCTAssertThrowsError(try journal.read())
  }
}

final class TransportPolicyTests: XCTestCase {
  func testNegotiatedRtspTimeoutSchedulesKeepaliveBeforeExpiry() throws {
    let value = try RTSPSession.parse("bench;timeout=10")
    let sent = Date(timeIntervalSince1970: 100)
    XCTAssertEqual(value.id, "bench")
    XCTAssertEqual(value.keepAliveInterval, 5)
    XCTAssertFalse(value.keepAliveDue(lastRequest: sent, now: sent.addingTimeInterval(4.99)))
    XCTAssertTrue(value.keepAliveDue(lastRequest: sent, now: sent.addingTimeInterval(5)))
    XCTAssertEqual(try RTSPSession.parse("bench;timeout=1").keepAliveInterval, 0.5)
  }
  func testRtspSessionRejectsInvalidTimeoutsAndHeaderInjection() {
    for header in [nil, "", "bench;timeout=0", "bench;timeout=-1", "bench;timeout=NaN", "bench;timeout=1.5", "bench;timeout=18446744073709551616", "bench;timeout=5;timeout=5", "bench\n", "bench\r\nInjected: value", "bench;timeout=5\n", "bench;unknown=5"] as [String?] {
      XCTAssertThrowsError(try RTSPSession.parse(header), "Invalid header: \(header ?? "nil")")
    }
  }
  func testDefaultAndLargeRtspTimeoutsRemainBounded() throws {
    XCTAssertEqual(try RTSPSession.parse("bench").keepAliveInterval, 20)
    XCTAssertEqual(try RTSPSession.parse(" bench ; TIMEOUT = 60 ").keepAliveInterval, 20)
    XCTAssertEqual(try RTSPSession.parse("bench;timeout=18446744073709551615").keepAliveInterval, 20)
    XCTAssertThrowsError(try RTSPSession.parse(String(repeating: "a", count: 257)))
  }
}
