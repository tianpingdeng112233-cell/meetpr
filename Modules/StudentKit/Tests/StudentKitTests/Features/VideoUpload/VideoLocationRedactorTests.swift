import AVFoundation
import Foundation
import Testing

@testable import StudentKit

@Suite struct VideoLocationRedactorTests {
  @Test(arguments: ["cam.mov", "gps.mp4"])
  func removesLocationWithoutChangingMedia(name: String) async throws {
    let source = try #require(
      Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "VideoLocation"))
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID())-\(name)")
    try FileManager.default.copyItem(at: source, to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let before = try Data(contentsOf: source)
    let original = AVURLAsset(url: source)
    let duration = try await original.load(.duration)
    let tracks = try await original.load(.tracks)
    if name == "cam.mov" {
      #expect(try await hasLocation(original))
    }
    let changed = try #require(VideoLocationRedactor.redact(at: url))
    #expect(changed == (name == "cam.mov" ? ["keys", "ilst"] : ["loci"]))
    let after = try Data(contentsOf: url)
    #expect(after.count == before.count)
    let media = try #require(before.range(of: Data("mdat".utf8)))
    // Both fixtures contain a single 61,141-byte mdat, including the 8-byte header.
    let range = (media.lowerBound - 4)..<(media.lowerBound - 4 + 61_141)
    #expect(after[range] == before[range])
    #expect(after.range(of: Data("com.apple.quicktime.location".utf8)) == nil)
    #expect(after.range(of: Data("+30.2741".utf8)) == nil)
    #expect(after.range(of: Data("loci".utf8)) == nil)

    let result = AVURLAsset(url: url)
    #expect(try await !hasLocation(result))
    #expect(try await result.load(.duration) == duration)
    #expect(try await result.load(.tracks).count == tracks.count)
    #expect(try await result.load(.isPlayable))
    #expect(VideoLocationRedactor.redact(at: url) == [])
    #expect(try Data(contentsOf: url) == after)
  }

  private func hasLocation(_ asset: AVURLAsset) async throws -> Bool {
    let items = try await asset.load(.metadata)
    return items.contains {
      $0.identifier == .quickTimeMetadataLocationISO6709
        || $0.identifier == .commonIdentifierLocation
        || $0.commonKey == .commonKeyLocation
        || $0.identifier?.rawValue.contains("©xyz") == true
    }
  }

  @Test func removesMovieAndTrackLocationsAndOnlyGPSBearingXMP() throws {
    let coordinates = Data("+30.2741+120.1551/".utf8)
    let identifier = Data([
      0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8,
      0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC,
    ])
    let safe = box("uuid", identifier + Data("<dc:title>Training</dc:title>".utf8))
    let packet = identifier + Data("<exif:GPSLatitude>30.2741</exif:GPSLatitude>".utf8)
    let sensitive = box("uuid", packet)
    let media = box("mdat", coordinates)
    let user = box("udta", box("©xyz", coordinates) + box("loci", coordinates) + Data(count: 4))
    let movie = box("moov", user + box("trak", user + sensitive))
    let url = try temporaryFile(media + safe + sensitive + movie)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(VideoLocationRedactor.redact(at: url) == ["©xyz", "loci", "uuid"])
    let blank = box("free", Data(count: coordinates.count))
    let clean = box("udta", blank + blank + Data(count: 4))
    let cleared = box("free", Data(count: packet.count))
    let expected = media + safe + cleared + box("moov", clean + box("trak", clean + cleared))
    #expect(try Data(contentsOf: url) == expected)
  }

  private func box(_ type: String, _ payload: Data) -> Data {
    var bytes = withUnsafeBytes(of: UInt32(8 + payload.count).bigEndian) { Data($0) }
    bytes.append(contentsOf: type.unicodeScalars.map { UInt8($0.value) })
    bytes.append(payload)
    return bytes
  }

  private func temporaryFile(_ bytes: Data) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try bytes.write(to: url)
    return url
  }

  @Test func leavesCleanFilesAndInvalidStructuresUntouched() throws {
    let clean = box("moov", box("udta", box("name", Data("gym".utf8))))
    let url = try temporaryFile(clean)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(VideoLocationRedactor.redact(at: url) == [])
    #expect(try Data(contentsOf: url) == clean)

    let valid = box("moov", box("udta", box("loci", Data(count: 16))))
    let broken = [
      valid.dropLast(), valid + Data([1, 2]), Data("garbage data".utf8),
      valid + box("meta", Data(count: 8)), valid + box("uuid", Data(count: 15)),
      valid + Data([0, 0, 0, 1]) + Data("mdat".utf8) + Data(repeating: 255, count: 8),
    ]
    for bytes in broken {
      try bytes.write(to: url)
      #expect(VideoLocationRedactor.redact(at: url) == nil)
      #expect(try Data(contentsOf: url) == bytes)
    }
  }

  @Test func matchesFullBoxLocationKeysByIndexAndRejectsMissingValues() throws {
    let prefix = Data(count: 4)
    let make = box("mdta", Data("com.apple.quicktime.make".utf8))
    let location = box("mdta", Data("com.apple.quicktime.location.name".utf8))
    let table = box("keys", prefix + Data([0, 0, 0, 2]) + make + location)
    let safe = box("\0\0\0\u{1}", box("data", Data(count: 8) + Data("Apple".utf8)))
    let value = box("data", Data(count: 8) + Data("PrivateGym".utf8))
    let item = box("\0\0\0\u{2}", value + value)
    let movie = box("moov", box("meta", prefix + table + box("ilst", safe + item)))
    let url = try temporaryFile(movie)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(VideoLocationRedactor.redact(at: url) == ["keys", "ilst"])
    let bytes = try Data(contentsOf: url)
    #expect(bytes.count == movie.count)
    #expect(bytes.range(of: safe) != nil)
    #expect(bytes.range(of: Data("PrivateGym".utf8)) == nil)
    #expect(bytes.range(of: Data("location.name".utf8)) == nil)

    let broken = box("moov", box("meta", prefix + table + box("ilst", safe)))
    try broken.write(to: url)
    #expect(VideoLocationRedactor.redact(at: url) == nil)
    #expect(try Data(contentsOf: url) == broken)
  }

}
