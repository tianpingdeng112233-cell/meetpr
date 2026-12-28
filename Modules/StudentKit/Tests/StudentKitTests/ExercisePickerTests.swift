import CoreModels
import Foundation
import Testing

@testable import StudentKit

struct ExercisePickerTests {
  @Test func categoriesUseFamilyOrFirstMuscleAndExcludeCustomExercises() {
    let lift = exercise("深蹲", family: .squat)
    let row = exercise("划船", muscles: [.back, .biceps])
    let custom = exercise("自建", coach: UUID())
    let catalog = ExercisePickerCatalog([row, lift, custom])
    let result = catalog.results(for: ExercisePickerState())
    #expect(result.rows.map(\.id) == [lift.id, row.id])
    #expect(result.count(.lift(.squat)) == 1)
    #expect(result.count(.muscle(.back)) == 1)
    #expect(result.count(.muscle(.biceps)) == 0)
    #expect(result.count(.muscle(.quad)) == 0)
    #expect(result.category == .all)
  }

  private func exercise(
    _ name: String, family: LiftFamily? = nil, muscles: [MuscleGroup] = [.quad],
    coach: UUID? = nil, stance: CompetitionStance? = nil
  ) -> Exercise {
    Exercise(
      id: UUID(), name: name, exerciseType: family == nil ? .accessory : .mainLift,
      mainLiftFamily: family, isCompetitionLift: family != nil, competitionStance: stance,
      muscleGroups: muscles,
      equipment: [.barbell], createdByCoachID: coach, createdAt: .now)
  }
  @Test func frequentAndAllPinFourLiftsBeforeAccessories() {
    let bench = exercise("竞技卧推", family: .bench)
    let squat = exercise("竞技深蹲", family: .squat)
    let sumo = exercise("相扑硬拉", family: .deadlift, stance: .sumo)
    let conventional = exercise("传统硬拉", family: .deadlift, stance: .conventional)
    let first = exercise("A")
    let second = exercise("B")
    let catalog = ExercisePickerCatalog(
      [first, second, sumo, bench, conventional, squat],
      frequency: [bench.id: 1, second.id: 20, first.id: 3])
    var state = ExercisePickerState()
    let frequent = catalog.results(for: state)
    #expect(frequent.category == .frequent)
    #expect(frequent.rows == [bench, second, first])
    state.category = .all
    #expect(catalog.results(for: state).rows == [squat, bench, conventional, sumo, first, second])
  }
  @Test func filterUsesBothDimensionsAndOffersAllWhenCategoryIsEmpty() {
    let press = Exercise(
      id: UUID(), name: "推胸", exerciseType: .accessory, isCompetitionLift: false,
      muscleGroups: [.chest], equipment: [.machine, .cable],
      movementPattern: [.horizontalPush], createdAt: .now)
    let catalog = ExercisePickerCatalog([exercise("蹲"), press])
    var state = ExercisePickerState(category: .muscle(.quad))
    state.equipment = .cable
    state.pattern = .horizontalPush
    let filtered = catalog.results(for: state)
    #expect(filtered.rows.isEmpty)
    #expect(filtered.count(.muscle(.chest)) == 1)
    #expect(filtered.offersAll)
    state.showAllIfNeeded(filtered)
    #expect(catalog.results(for: state).rows == [press])
    state.pattern = .verticalPush
    #expect(catalog.results(for: state).rows.isEmpty)
    state.clearFilters()
    #expect(catalog.results(for: state).rows.count == 2)
  }
  @Test func searchUsesAllCategoriesChineseEnglishAndAliases() {
    let press = Exercise(
      id: UUID(), name: "窄握卧推", nameEn: "Close grip bench press",
      exerciseType: .mainLiftVariation, mainLiftFamily: .bench, isCompetitionLift: false,
      muscleGroups: [.chest], equipment: [.barbell], createdAt: .now)
    let catalog = ExercisePickerCatalog([press, exercise("划船")])
    var state = ExercisePickerState(category: .lift(.squat))
    for query in ["窄握", " GRIP ", "窄推", "窄握臥推"] {
      state.query = query
      #expect(catalog.results(for: state).rows == [press])
    }
    state.query = "rdl zz"
    #expect(catalog.results(for: state).rows.isEmpty)
    #expect(!catalog.results(for: state).offersAll)
  }
  @Test func orderedSelectionSurvivesSearchAndFiltersAndRejectsUnavailableIDs() {
    let first = exercise("A")
    let second = exercise("B")
    let blocked = exercise("C")
    let catalog = ExercisePickerCatalog(
      [first, second, blocked], blocked: [blocked.id: .init(subtitle: "已加", message: "重复")])
    var state = ExercisePickerState(selected: [second.id, blocked.id, second.id, UUID()])
    #expect(state.toggle(blocked.id, in: catalog) == "重复")
    #expect(state.toggle(first.id, in: catalog) == nil)
    state.category = .lift(.bench)
    state.query = "zzz"
    state.equipment = .band
    let results = catalog.results(for: state)
    #expect(results.selected == [second, first])
    #expect(results.selectedCount(.muscle(.quad)) == 2)
    #expect(results.rows.isEmpty)
    #expect(state.toggle(second.id, in: catalog) == nil)
    #expect(catalog.results(for: state).selected == [first])
  }
  @Test func stanceSpecificSquatVariationsDoNotDisplaceCompetitionLifts() {
    let variation = Exercise(
      id: UUID(), name: "低杠位深蹲", exerciseType: .mainLiftVariation, mainLiftFamily: .squat,
      isCompetitionLift: false, competitionStance: .lowBar, muscleGroups: [.quad],
      equipment: [.barbell], createdAt: .now)
    let bench = exercise("竞技卧推", family: .bench)
    let catalog = ExercisePickerCatalog([variation, bench])
    #expect(catalog.exercises.first?.id == bench.id)
  }

  @Test func searchingFullCatalogDoesNotLoseSelection() async {
    let rows = (1...1_234).map { exercise("动作 \($0)") }
    let catalog = ExercisePickerCatalog(rows)
    let state = ExercisePickerState(selected: [rows[0].id], query: "动作 1234")
    let matches = await catalog.search(state.search)
    let result = catalog.results(for: state, searchIDs: matches)
    #expect(result.rows == [rows[1_233]])
    #expect(result.selected == [rows[0]])
  }
}
