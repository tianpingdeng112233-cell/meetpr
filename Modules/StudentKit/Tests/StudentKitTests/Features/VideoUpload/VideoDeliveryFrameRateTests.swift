import Testing

@testable import StudentKit

@Test(arguments: [
  (26.9, "other"), (27, "30"), (29.97, "30"), (30, "30"), (33, "30"), (33.1, "other"),
  (53.9, "other"), (54, "60"), (59.94, "60"), (60, "60"), (66, "60"), (66.1, "other"),
  (0, "unknown"), (-1, "unknown"), (Double.nan, "unknown"), (.infinity, "unknown"),
  (-Double.infinity, "unknown"),
])
func deliveryFrameRateBuckets(rate: Double, expected: String) {
  #expect(VideoDeliveryFrameRate.bucket(rate).rawValue == expected)
}
