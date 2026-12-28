// StudentKitTests compiles this same fixture via a source link.
#if (DEMO_MODE && DEMO_USER_STUDENT) || SWIFT_PACKAGE
  import CoreModels
  import Foundation
  import Networking
  import StudentKit

  enum SelfDemo: String {
    case new, regular, coached

    static func launch(_ args: [String]) -> Self? {
      guard let index = args.firstIndex(of: "-self-train"), args.indices.contains(index + 1) else {
        return nil
      }
      return Self(rawValue: args[index + 1])
    }

    static func makeClient(_ seed: SelfProfileDTO) -> APIClient {
      let server = SelfDemoServer(seed)
      return APIClient(transport: { try await server.reply($0) })
    }

    func makeSeed(today: String? = nil) -> SelfTrainSeed {
      SelfDemoRoster().seed(self, today: today)
    }
  }

  private struct SelfDemoRoster {
    let squat = UUID()
    let bench = UUID()
    let deadlift = UUID()
    let press = UUID()
    let cable = UUID()
    let row = UUID()
    let narrow = UUID()
    let curl = UUID()
    let incline = UUID()

    func seed(_ persona: SelfDemo, today: String?) -> SelfTrainSeed {
      let resumeVideo =
        persona == .regular
        && ProcessInfo.processInfo.arguments.contains(
          "-self-train-video")
      var state = SelfTrainSeed(
        namespace: resumeVideo ? "video" : persona.rawValue,
        mode: persona == .regular ? .independent : .coached,
        needsChoice: persona == .new, client: { SelfDemo.makeClient($0) })
      func exercise(
        _ id: UUID, _ name: String, _ english: String, _ family: LiftFamily? = nil,
        muscle: MuscleGroup? = nil, equipment: Equipment = .barbell,
        pattern: MovementPattern = .other
      ) {
        let move = Exercise(
          id: id, name: name, nameEn: english,
          exerciseType: family == nil ? .accessory : .mainLift, mainLiftFamily: family,
          isCompetitionLift: family != nil,
          competitionStance: family == .deadlift ? .conventional : nil,
          muscleGroups: muscle.map { [$0] } ?? [],
          equipment: [equipment], movementPattern: [pattern], createdAt: .now)
        state.add(move)
      }
      exercise(squat, "竞技深蹲", "Competition Squat", .squat, pattern: .squat)
      exercise(bench, "竞技卧推", "Competition Bench", .bench, pattern: .horizontalPush)
      exercise(deadlift, "传统硬拉", "Conventional Deadlift", .deadlift, pattern: .hipHinge)
      exercise(row, "杠铃划船", "Barbell Row", muscle: .back, pattern: .horizontalPull)
      exercise(
        incline, "上斜哑铃卧推", "Incline Dumbbell Press", muscle: .chest, equipment: .dumbbell,
        pattern: .horizontalPush)
      exercise(press, "腿举", "Leg Press", muscle: .quad, equipment: .machine, pattern: .squat)
      exercise(curl, "腿弯举", "Leg Curl", muscle: .hamstring, equipment: .machine)
      exercise(narrow, "窄握卧推", "Close-grip Bench", muscle: .triceps, pattern: .horizontalPush)
      exercise(cable, "绳索三头下压", "Triceps Pushdown", muscle: .triceps, equipment: .cable)
      if persona == .new {
        state.addDay([squat, bench])
        state.addDay([deadlift])
        return state
      }
      return populate(state, today: today, persona: persona, resumeVideo: resumeVideo)
    }

    private func set(
      _ completed: Date, _ kilograms: Double, _ count: Int, _ rpe: Double?, warm: Bool = false
    ) -> SelfSetDTO {
      SelfSetDTO(
        isWarmup: warm, weightKg: kilograms, reps: count, rpe: rpe, failed: false,
        completedAt: completed)
    }

    private func warmups(_ id: UUID, _ completed: Date) -> [SelfSetDTO] {
      var warm = [set(completed, 100, 5, nil, warm: true)]
      if id == squat { warm.insert(set(completed, 60, 8, nil, warm: true), at: 0) }
      if id == bench {
        warm = [set(completed, 40, 10, nil, warm: true), set(completed, 70, 5, nil, warm: true)]
      }
      return warm
    }

    private func clips(in state: inout SelfTrainSeed) -> [Int: String] {
      let videos = [0: "warm", 2: "second", 3: "third", 6: "missing"]
      if let url = Bundle.main.url(forResource: "coach-demo-video", withExtension: "mp4") {
        for key in videos.values { state.videos[key] = .movie(url) }
      }
      state.videos["missing"] = .missing
      return videos
    }

    private func populate(
      _ seed: SelfTrainSeed, today: String?, persona: SelfDemo, resumeVideo: Bool
    ) -> SelfTrainSeed {
      var state = seed
      func log(
        _ day: Int, _ id: UUID, _ weight: Double, _ effort: Double, _ minutes: Int,
        _ extra: UUID? = nil, _ load: Double = 0, _ reps: Int = 8
      ) {
        let filmed = day == 25 && persona == .regular
        let offset = filmed && resumeVideo ? 0 : day - 27
        let start = SelfTrainSeed.date(today, offset: offset) + (offset == 0 ? 14400 : 43200)
        let completed = start + Double(minutes * 60)
        let warm = warmups(id, completed)
        let count = id == squat ? 4 : (id == bench ? 5 : 3)
        let sets = (0..<count).map { _ in set(completed, weight, id == deadlift ? 3 : 5, effort) }
        var moves = [SelfExerciseDTO(exerciseId: id, note: nil, sets: warm + sets)]
        if let extra {
          let rating: Double? = extra == cable ? nil : (extra == narrow ? 7 : 8)
          moves.append(
            SelfExerciseDTO(
              exerciseId: extra, note: nil,
              sets: (0..<3).map { _ in set(completed, load, reps, rating) }))
        }
        let videos = filmed ? clips(in: &state) : [:]
        state.addWorkout(
          start: start, end: completed, coached: day <= 11, exercises: moves, videoIDs: videos)
      }
      log(25, deadlift, 170, 8, 52, row, 70)
      log(23, bench, 95, 8, 58, incline, 28, 10)
      if persona == .regular {
        log(21, squat, 140, 8, 64, press, 180, 10)
        log(18, deadlift, 165, 8, 49, row, 70)
        log(16, bench, 92.5, 8, 55, cable, 25, 12)
        log(14, squat, 137.5, 8, 61, press, 170, 10)
      }
      log(11, deadlift, 160, 7.5, 55)
      log(9, bench, 90, 7.5, 60, narrow, 75)
      log(7, squat, 135, 7.5, 66, curl, 40, 12)
      log(4, deadlift, 155, 7, 50)
      log(2, bench, 87.5, 7, 57)
      for week in 0..<23 {
        let day = -7 * week
        let weight = 135 - 2.5 * Double(week / 2)
        log(day, squat, weight, week.isMultiple(of: 3) ? 8 : 7.5, 62, curl, 40, 12)
        if week > 0 {
          log(day + 2, bench, weight - 45, week.isMultiple(of: 2) ? 7.5 : 8, 54)
          log(day + 4, deadlift, weight + 22.5, 7, 51)
        }
      }
      return state
    }
  }

  private actor SelfDemoServer {
    var profile: SelfProfileDTO

    init(_ profile: SelfProfileDTO) { self.profile = profile }

    func reply(_ request: URLRequest) throws -> APIResponse {
      if let url = request.url, let id = UUID(uuidString: url.lastPathComponent) {
        let collection = url.deletingLastPathComponent().lastPathComponent
        if collection == "days" {
          let day: SelfDayDTO? = try decode(request, id: id)
          profile.days.removeAll { $0.id == id }
          if let day { profile.days.append(day) }
        } else if collection == "pr-entries", let entry: SelfPRDTO = try decode(request, id: id) {
          profile.prEntries.removeAll { $0.id == id }
          profile.prEntries.append(entry)
        }
      }
      switch request.url?.lastPathComponent {
      case "mode", "state":
        if let body = request.httpBody {
          let parameters = try JSONDecoder().decode([String: SelfModeDTO].self, from: body)
          profile.trainingMode = parameters["training_mode"] ?? .coached
          profile.needsChoice = false
        }
        return APIResponse(data: try MeetPRCodec.encoder.encode(profile), statusCode: 200)
      case "workouts":
        let page = #"{"workouts":[],"has_more":false,"next":0}"#
        return APIResponse(data: Data(page.utf8), statusCode: 200)
      default: return APIResponse(data: Data(), statusCode: 204)
      }
    }

    private func decode<Value: Decodable>(_ request: URLRequest, id: UUID) throws -> Value? {
      guard let body = request.httpBody,
        var object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
      else { return nil }
      object["id"] = id.uuidString
      return try MeetPRCodec.decoder.decode(
        Value.self, from: JSONSerialization.data(withJSONObject: object))
    }
  }
#endif
