import JSBridge
import PlacementTestSupport

// The thread-placement matrix: every class isolation (none, @MainActor, nonisolated, actor) with every member
// execution (none, .main, .background, .io). The same declarations are compiled in two test targets, one with
// MainActor and one with nonisolated default actor isolation; keep `Bridges.swift` identical in both, apart from
// the `Sendable` conformance an unannotated class needs where it is not implicitly @MainActor.

@JSBridge
final class UnannotatedBridge: Sendable {
    @JSMethod func implicitMember() { recordPlacement("unannotated.none") }

    @JSProperty var implicitProperty: String {
        recordPlacement("unannotated.property")
        return ""
    }

    @JSMethod @JSRunOn(.main) func mainMember() { recordPlacement("unannotated.main") }
    @JSMethod @JSRunOn(.background) nonisolated func backgroundMember() { recordPlacement("unannotated.background") }
    @JSMethod @JSRunOn(.io) nonisolated func ioMember() { recordPlacement("unannotated.io") }

    @JSMethod @JSRunOn(.background)
    nonisolated func asyncBackgroundMember() async { recordPlacement("unannotated.asyncBackground") }
}

@JSBridge
@MainActor final class MainActorBridge {
    @JSMethod func implicitMember() { recordPlacement("mainActor.none") }
    @JSMethod @JSRunOn(.main) func mainMember() { recordPlacement("mainActor.main") }  // warns: redundant
    @JSMethod @JSRunOn(.background) nonisolated func backgroundMember() { recordPlacement("mainActor.background") }
    @JSMethod @JSRunOn(.io) nonisolated func ioMember() { recordPlacement("mainActor.io") }

    @JSMethod @JSRunOn(.background)
    nonisolated func asyncBackgroundMember() async { recordPlacement("mainActor.asyncBackground") }
}

@JSBridge
nonisolated final class NonisolatedBridge: Sendable {
    @JSMethod func implicitMember() { recordPlacement("nonisolated.none") }
    @JSMethod @JSRunOn(.main) func mainMember() { recordPlacement("nonisolated.main") }
    @JSMethod @JSRunOn(.background) func backgroundMember() { recordPlacement("nonisolated.background") }  // warns
    @JSMethod @JSRunOn(.io) func ioMember() { recordPlacement("nonisolated.io") }
    @JSMethod func asyncMember() async { recordPlacement("nonisolated.async") }
}

@JSBridge
actor ActorBridge {
    @JSMethod func implicitMember() { recordPlacement("actor.none") }
    @JSMethod func serialWork() { placementRecorder.overlappingWork() }
    @JSMethod @JSRunOn(.main) nonisolated func mainMember() { recordPlacement("actor.main") }
    @JSMethod @JSRunOn(.background) nonisolated func backgroundMember() { recordPlacement("actor.background") }
    @JSMethod @JSRunOn(.io) nonisolated func ioMember() { recordPlacement("actor.io") }

    @JSMethod @JSRunOn(.background)
    nonisolated func asyncBackgroundMember() async { recordPlacement("actor.asyncBackground") }
}
