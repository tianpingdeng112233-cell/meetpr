#if DEBUG || DEMO_MODE
  import CoreModels
  import Foundation

  enum CoachedHistoryExercises {
    static let catalog: [Exercise] = [
      exercise("竞技深蹲", "Squat", .quad, .barbell, .squat),
      exercise("竞技卧推", "Bench press", .chest, .barbell, .bench),
      exercise("传统硬拉", "Deadlift", .back, .barbell, .deadlift),
      exercise("相扑硬拉", "Sumo deadlift", .glute, .barbell, .deadlift),
      exercise("腿举", "Leg press", .quad, .machine),
      exercise("腿弯举", "Leg curl", .hamstring, .machine),
      exercise("窄握卧推", "Close grip bench press", .triceps, .barbell, .bench, variation: true),
      exercise("绳索三头下压", "Triceps pushdown", .triceps, .cable),
      exercise("杠铃划船", "Barbell row", .back, .barbell),
      exercise("山羊挺身", "Back extension", .back, .bodyweight),
      exercise("暂停卧推", "Paused bench press", .chest, .barbell, .bench, variation: true),
      exercise("上斜哑铃卧推", "Incline dumbbell press", .chest, .dumbbell),
      exercise("高位下拉", "Lat pulldown", .back, .cable),
      exercise("哑铃侧平举", "Lateral raise", .shoulder, .dumbbell),
      exercise("坐姿腿屈伸", "Leg extension", .quad, .machine),
    ]

    private static func exercise(
      _ name: String, _ english: String, _ muscle: MuscleGroup, _ equipment: Equipment,
      _ family: LiftFamily? = nil, variation: Bool = false
    ) -> Exercise {
      Exercise(
        id: UUID(), name: name, nameEn: english,
        exerciseType: variation ? .mainLiftVariation : family == nil ? .accessory : .mainLift,
        mainLiftFamily: family, isCompetitionLift: family != nil && !variation,
        muscleGroups: [muscle], equipment: [equipment], createdAt: .distantPast)
    }

    private struct Block {
      let count: Int
      let weight: Decimal?
      let reps: Int
      let rpe: Decimal?

      init(_ count: Int, _ weight: Decimal?, _ reps: Int, _ rpe: Decimal?) {
        self.count = count
        self.weight = weight
        self.reps = reps
        self.rpe = rpe
      }
    }

    private struct Move {
      let name: String
      let blocks: [Block]
      let note: String?

      init(_ name: String, _ blocks: [Block], _ note: String? = nil) {
        self.name = name
        self.blocks = blocks
        self.note = note
      }
    }

    static func make(number: Int, level: Int, older: Bool) -> [StudentPlanExercise] {
      let moves = older ? baseline(level - 1) : cycle(level)
      return moves[number - 1].enumerated().compactMap { index, move in
        guard let exercise = catalog.first(where: { $0.name == move.name }) else { return nil }
        var sets = [PrescribedSet]()
        for block in move.blocks {
          for _ in 0..<block.count {
            sets.append(
              PrescribedSet(
                id: UUID(), setIndex: sets.count, weightKg: block.weight,
                reps: block.reps, rpe: block.rpe))
          }
        }
        return StudentPlanExercise(
          id: UUID(), exercise: exercise, sequenceIndex: index,
          prescribedSets: sets, notes: move.note)
      }
    }

    private static func baseline(_ level: Int) -> [[Move]] {
      let step = Double(level)
      func rounded(_ value: Double) -> Decimal { Decimal((value / 2.5).rounded() * 2.5) }
      return [
        [
          .init("竞技深蹲", [.init(4, rounded(122.5 + step), 5, nil)]),
          .init("腿举", [.init(3, 160, 10, nil)]),
        ],
        [
          .init("竞技卧推", [.init(4, rounded(85 + step * 0.8), 5, nil)]),
          .init("杠铃划船", [.init(3, 65, 8, nil)]),
        ],
        [
          .init("传统硬拉", [.init(3, rounded(150 + step), 5, nil)]),
          .init("腿弯举", [.init(3, 37.5, 12, nil)]),
        ],
      ]
    }

    private static func cycle(_ level: Int) -> [[Move]] {
      let step = Decimal(level) * 2.5
      let bench = Decimal(ceil(Double(level) / 2)) * 2.5
      return [
        [
          .init(
            "竞技深蹲", [.init(1, 150 + step, 3, 8), .init(3, 130 + step, 5, 7.5)], "顶组留一次，后面几组下放放慢。"),
          .init("腿举", [.init(3, 170 + step * 2, 10, 8)]), .init("腿弯举", [.init(3, 40, 12, 8)]),
        ],
        [
          .init("竞技卧推", [.init(5, 90 + bench, 5, 8)], "胸口停稳再推。"),
          .init("窄握卧推", [.init(3, 75 + bench, 8, 7)]), .init("绳索三头下压", [.init(3, 25, 12, nil)]),
        ],
        [
          .init("传统硬拉", [.init(1, 180 + step, 2, 8), .init(3, 155 + step, 4, 7.5)], "起杠前把背收紧。"),
          .init("杠铃划船", [.init(3, 70, 8, 8)]), .init("山羊挺身", [.init(3, nil, 12, nil)]),
        ],
        [
          .init("暂停卧推", [.init(4, 80 + bench, 4, 7.5)]),
          .init("上斜哑铃卧推", [.init(3, 28, 10, 8)]), .init("高位下拉", [.init(3, nil, 10, 8)]),
        ],
      ]
    }
  }
#endif
