/// tracker-core.js CONST at 81031cb. Keep distinct thresholds separate even when equal.
enum Constants {
  // FaceTracker
  static let faceMinAxisPx = 24
  static let gammaLost = 0.4
  static let gammaSoft = 0.6
  static let anchorFull = 0.8
  static let anchorRange = 0.2
  static let keepKey = 0.93
  static let psrSoft = 3.0
  static let maskAspect = 0.85
  static let maskRadius = 0.92
  static let searchX = 5
  static let searchY = 7
  static let seedSearch = 4
  static let minPatchStd = 0.5
  static let minPatchVariance = minPatchStd * minPatchStd
  static let abortLostSeconds = 1.5
  static let circleAspectMin = 0.45
  static let circleSeedAnchoredLocalContrastMin = 1.8

  // analyze / derivative
  static let phaseDeltaM = 0.0
  static let windowSeconds = 0.30
  static let halfWindow = windowSeconds / 2
  static let polyOrder = 3
  static let minSpeedOn = 0.08
  static let dwellStillRatio = 0.25
  static let stillSpeed = minSpeedOn * dwellStillRatio
  static let accelLimit = 30.0
  static let excursionWindowSeconds = 0.08
  static let qualityCollapseRel = 0.6
  static let qualityBaselineSeconds = 0.5
  static let hampelHalf = 2
  static let hampelNSigma = 3.0
  static let physSpeedLimit = 5.0
  static let clockEpsilon = 1e-9

  // segmentReps
  static let romMinM = 0.15
  static let phaseMin = 0.15
  static let phaseMax = 10.0
  static let phaseDuration = phaseMin...phaseMax
  static let maxRepSpeed = 4.0
  static let tMerge = 0.25
  static let dMerge = 0.02
  static let snapWindowSeconds = 0.20
  static let romRelLow = 0.5
  static let romRelHigh = 1.6
  static let relGateMinCandidates = 3
  static let rackStopSeconds = 0.08

  // computeRepMetrics
  static let deviceOn = 0.02
  static let deviceOff = 0.10
  static let deviceSustainSeconds = 0.08
  static let pullSpeed = 0.11
  static let pullNoiseMps = 0.01
  static let eccAsymmetry = 0.40
  static let lockoutReturnRatio = 0.90
  static let lockoutPeakRatio = 0.20
  static let lockoutTravelRatio = 0.20
  static let lockoutMeanRatio = 0.50

  // confidenceForSet
  static let confRomMinReps = 3
  static let confRomSpread = 0.15
  static let confRomDeviation = 0.075
  static let confWindowRatio = 0.88
}
