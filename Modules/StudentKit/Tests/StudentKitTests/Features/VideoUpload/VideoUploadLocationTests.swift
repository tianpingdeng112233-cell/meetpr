import AVFoundation
import Foundation
import Testing

@testable import StudentKit

@Suite struct VideoUploadLocationTests {
  @Test @MainActor func chatPreviewHandsOffOnlyTheRedactedCopy() async throws {
    let source = try #require(
      Bundle.module.url(forResource: "cam.mov", withExtension: nil, subdirectory: "VideoLocation"))
    let original = try Data(contentsOf: source)
    let copy = FileManager.default.temporaryDirectory.appending(path: "chat-video-\(UUID()).mov")
    try FileManager.default.copyItem(at: source, to: copy)
    defer { try? FileManager.default.removeItem(at: copy) }

    let video = try await StudentChatVideoPicker.prepareVideo(at: copy)
    #expect(video.fileURL == copy)
    #expect(video.contentType == "video/quicktime")
    #expect(video.byteCount == original.count)
    let metadata = try await AVURLAsset(url: video.fileURL).load(.metadata)
    #expect(!metadata.contains { $0.identifier == .quickTimeMetadataLocationISO6709 })
    let outgoing = try Data(contentsOf: video.fileURL)
    #expect(outgoing.range(of: Data("+30.2741".utf8)) == nil)
    #expect(try Data(contentsOf: source) == original)
  }

  @Test func trainingStripsLocationEvenIfTheExporterPreservesIt() async throws {
    let source = try #require(
      Bundle.module.url(forResource: "gps.mp4", withExtension: nil, subdirectory: "VideoLocation"))
    let harness = VideoUploadHarness(exporter: CopyExporter())
    defer { try? FileManager.default.removeItem(at: harness.filesDirectory) }
    let original = try Data(contentsOf: source)
    try original.write(to: harness.sourceURL)
    let record = try await harness.manager.enqueue(
      sourceURL: harness.sourceURL, setLogID: UUID(), studentID: UUID())
    let uploaded = try await waitForStatus(harness.repository, id: record.id, oneOf: [.uploaded])
    let fileName = try #require(uploaded.localFileName)
    let result = try Data(contentsOf: harness.filesDirectory.appending(path: fileName))
    #expect(result.count == original.count)
    #expect(result.range(of: Data("loci".utf8)) == nil)
  }

  private struct CopyExporter: VideoExporting {
    func durationSeconds(of sourceURL: URL) async throws -> Double { 4 }

    func export(from sourceURL: URL, to destinationURL: URL) async throws {
      try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    }
  }
}
