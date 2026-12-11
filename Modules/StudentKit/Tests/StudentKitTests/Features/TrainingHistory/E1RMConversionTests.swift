import Testing

@testable import StudentKit

struct ConversionExample: Sendable {
  let reps: Int
  let effort: Double
  let percent: Double
  let estimate: Double
}

@Test(arguments: [
  ConversionExample(reps: 5, effort: 8, percent: 81.1, estimate: 123.3),
  ConversionExample(reps: 5, effort: 9.5, percent: 85, estimate: 117.6),
  ConversionExample(reps: 12, effort: 10, percent: 68, estimate: 147.1),
  ConversionExample(reps: 1, effort: 6, percent: 86.3, estimate: 115.9),
])
func conversionSelectsTheMatchingTableCell(example: ConversionExample) throws {
  let result = E1RMConversion(weightKg: 100, reps: example.reps, effort: example.effort)
  #expect(result.row == example.reps)
  #expect(result.column == example.effort)
  #expect(abs(result.percent - example.percent) < 0.0001)
  #expect(((try #require(result.estimateKg)) * 10).rounded() / 10 == example.estimate)
}
