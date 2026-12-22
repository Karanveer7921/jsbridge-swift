import PlacementTestSupport

// Each placement target has its own recorder: both targets use the same keys with different expected placements,
// and some toolchains run all test targets in one process. Keep this file identical in both targets.

/// The recorder this target's bridges write to.
nonisolated let placementRecorder = PlacementRecorder()

/// Records where the calling member runs.
nonisolated func recordPlacement(_ key: String) { placementRecorder.record(key) }
