import Observation

/// Publish only finished frames, retaining the visible one through loading and failures.
@MainActor @Observable
final class StreetViewFrameStore<Frame> {
    private(set) var frame: Frame?
    private(set) var isLoading = false
    private(set) var hasAttemptedLoad = false
    @ObservationIgnored private var generation = 0

    func load(_ render: @MainActor () async throws -> Frame) async {
        generation += 1
        let requested = generation
        hasAttemptedLoad = true
        isLoading = true
        defer { if requested == generation { isLoading = false } }
        do {
            let rendered = try await render()
            guard requested == generation, !Task.isCancelled else { return }
            frame = rendered
        } catch {
            // A failed or cancelled render must not clear an already-visible street.
        }
    }

    func cancel() {
        generation += 1
        isLoading = false
    }
}
