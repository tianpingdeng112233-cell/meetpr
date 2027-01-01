import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

struct HDRVideoExportFixture {
  private static let width = 320
  private static let height = 180
  private static let pixelFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

  static func make() async throws -> VideoExportFixture {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fixture = VideoExportFixture(
      directory: directory, sourceURL: directory.appending(path: "hlg.mov"),
      outputURL: directory.appending(path: "sdr.mp4"))
    do {
      try await write(to: fixture.sourceURL)
      return fixture
    } catch {
      fixture.remove()
      throw error
    }
  }

  private static func write(to url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: [
          AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
          AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
          AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
        ],
        AVVideoCompressionPropertiesKey: [
          AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel
        ],
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ])
    writer.add(input)
    guard writer.startWriting() else { throw FixtureError.unavailable("HEVC writer start failed") }
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<10 {
      while writer.status == .writing && !input.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(1))
      }
      guard writer.status == .writing else {
        throw FixtureError.unavailable(
          writer.error?.localizedDescription ?? "HEVC writer stopped before frame \(frame)")
      }
      let buffer = try makeBuffer()
      guard writer.status == .writing,
        adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30))
      else {
        throw FixtureError.unavailable(writer.error?.localizedDescription ?? "HEVC frame failed")
      }
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw FixtureError.unavailable("HEVC fixture did not complete")
    }
  }

  private static func makeBuffer() throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(nil, width, height, pixelFormat, nil, &buffer) == kCVReturnSuccess,
      let buffer
    else { throw FixtureError.unavailable("No 10-bit pixel buffer") }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
      guard let address = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else {
        throw FixtureError.unavailable("Missing pixel plane")
      }
      let count =
        CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
        * CVPixelBufferGetHeightOfPlane(buffer, plane) / 2
      let pixels = address.assumingMemoryBound(to: UInt16.self)
      for index in 0..<count { pixels[index] = UInt16(plane == 0 ? 600 : 512) << 6 }
    }
    CVBufferSetAttachment(
      buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020,
      .shouldPropagate)
    CVBufferSetAttachment(
      buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG,
      .shouldPropagate)
    CVBufferSetAttachment(
      buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020,
      .shouldPropagate)
    return buffer
  }
}
