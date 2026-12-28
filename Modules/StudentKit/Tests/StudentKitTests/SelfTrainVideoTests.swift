import AVFoundation
import Foundation
import Photos
import SwiftUI
import Testing
import ViewInspector

@testable import StudentKit

@MainActor struct SelfTrainVideoTests {
  @Test func detailAndListShowOnlyWatchableSets() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let seed = SelfDemo.regular.seed(today: "2026-12-27")
    let store = SelfTrainStore(
      student: UUID(), file: folder, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    let day = "2026-12-25"
    let detail = SelfDayDetail(store: store, day: day)
    let list = SelfCalendarList(store: store, day: day)
    func cameras(_ view: some View) throws -> Int {
      try view.inspect().findAll(ViewType.Image.self).filter {
        (try? $0.actualImage().name()) == "video.fill"
      }.count
    }
    #expect(try cameras(detail) == 4)
    #expect(try cameras(list) == 3)
    let workout = try #require(seed.history.first { $0.day == day })
    #expect(workout.exercises.first?.sets.first?.filmed == true)
    #expect(workout.exercises.last?.sets.last?.filmed == true)
  }

  @Test func watchCopyUsesAllThreeLanguages() {
    #expect(selfText("video.watch", language: .english) == "Watch video")
    #expect(selfText("video.needAccess", language: .simplifiedChinese) == "允许访问相册才能看")
    #expect(selfText("video.gone", language: .traditionalChinese) == "相簿裡沒有這條影片了")
  }
}

extension SelfTrainVideoTests {
  @Test func playlistSkipsUnfilmedSetsWithoutRenumbering() throws {
    let workout = try #require(SelfDemo.regular.seed(today: "2026-12-27").history.first)
    let second = workout.sets[2]
    var videos = try #require(SelfVideoPlaylist(workout, selected: second.id))
    #expect(videos.page == "2/4")
    #expect(videos.current.title == selfText("workout.setN", ["n": "2"]) + " · RPE 8")
    videos.step(-1)
    #expect(videos.current.title == selfText("workout.warmupSet"))
    #expect(videos.destination(-1) == nil)
    videos.step(-1)
    #expect(videos.page == "1/4")
    for _ in 0..<4 { videos.step(1) }
    #expect(videos.destination(1) == nil)
    #expect(videos.current.asset == "missing")
    #expect(videos.current.id == workout.exercises.last?.sets.last?.id)
    #expect(videos.page == "4/4")
    #expect(SelfVideoPlaylist(workout, selected: workout.sets[1].id) == nil)
    let one = SelfWorkout(start: .now, exercises: [SelfMove(id: UUID(), sets: [second])])
    let only = try #require(SelfVideoPlaylist(one, selected: second.id))
    #expect(only.page == nil && only.destination(-1) == nil && only.destination(1) == nil)
  }
}

extension SelfTrainVideoTests {
  @Test func onlyFullAccessCanConfirmMissingVideo() {
    #expect(SelfAlbum.unavailable(.authorized) == .gone)
    #expect(SelfAlbum.unavailable(.limited) == .needAccess)
    #expect(SelfAlbum.unavailable(.denied) == .needAccess)
    #expect(SelfAlbum.unavailable(.restricted) == .needAccess)
  }
}

extension SelfTrainVideoTests {
  @Test func greenKeyWatchesAndRetakeTargetsTheDisplayedSet() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var seed = SelfDemo.regular.seed()
    let recorded = SelfSet(reps: 5, videoAssetID: "first")
    let other = SelfSet(reps: 3, videoAssetID: "second")
    let empty = SelfSet(reps: 8)
    let move = SelfMove(id: UUID(), sets: [recorded, other, empty])
    seed.active = SelfWorkout(start: .now, exercises: [move])
    let store = SelfTrainStore(
      student: UUID(), file: folder, api: SelfDemo.client(seed), seed: seed, token: { "demo" })
    defer { store.stop() }
    var watching: SelfVideoPlaylist?
    var filming: SelfCapture?
    func tap(_ row: SelfSet, named name: String) throws {
      let line = SelfSetLine(
        store: store, move: move, row: row, cell: .constant(nil),
        filming: Binding(get: { filming }, set: { filming = $0 }),
        watching: Binding(get: { watching }, set: { watching = $0 }), input: nil)
      let button = try line.inspect().find(ViewType.Button.self) {
        (try? $0.accessibilityLabel().string()) == name
      }
      try button.tap()
    }
    try tap(recorded, named: selfText("video.watch") + " · " + selfText("workout.setN", ["n": "1"]))
    #expect(filming == nil && !store.cameraPresented)
    var playlist = try #require(watching)
    #expect(playlist.current.id == recorded.id)
    playlist.step(1)
    let capture = try #require(store.capture(playlist.current.id))
    #expect(capture.target.set == other.id && store.cameraPresented)
    await store.cameraDismissed()
    #expect(store.active?.sets[1].videoAssetID == "second")
    try tap(empty, named: selfText("workout.camera"))
    #expect(filming?.target.set == empty.id && store.cameraPresented)
  }
}

extension SelfTrainVideoTests {
  @Test func demoMissingDoesNotRequestPhotosOrLoadAnAttachment() async {
    await #expect(throws: SelfVideoFailure.gone) {
      _ = try await SelfAlbum.playerItem("missing", seed: .missing)
    }
  }
}

extension SelfTrainVideoTests {
  @Test func replayFromLastFrameActuallyAdvances() async throws {
    var root = URL(filePath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let url = root.appending(path: "MeetPR/Resources/coach-demo-video.mp4")
    let item = try await SelfAlbum.playerItem("demo", seed: .movie(url))
    let playback = SetEntryVideoPlayer()
    defer { playback.stop() }
    playback.load(item: item)
    let player = try #require(playback.player)
    for _ in 0..<100 where playback.state.duration == 0 {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(playback.state.duration > 0)
    playback.seek(to: playback.state.duration)
    for _ in 0..<100 where player.currentTime().seconds < playback.state.duration - 0.01 {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(player.currentTime().seconds >= playback.state.duration - 0.01)
    playback.togglePlayback()
    // Wait for the facts, not a duration: back near the start, then moving forward again.
    let half = playback.state.duration / 2
    var rewound: Double?
    var advanced = false
    for _ in 0..<400 where !advanced {
      let now = player.currentTime().seconds
      if let start = rewound { advanced = now > start } else if now < half { rewound = now }
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(advanced)
  }
}
