import Foundation

/// The wallet page's last line (0.22.5, F-17: "a blinking green dot and 'ms' at a animated moving number of ms
/// ping to mlx server"): the round trip of requests MLX Node already makes to mlx.app (the heartbeat; job and result
/// calls while mining, less any time mlx.app held them on purpose; the wallet's own reads). Never a request of its own.
@MainActor final class NetPing: ObservableObject {
    static let shared = NetPing()

    /// The last round trip, in milliseconds (nil before the first answer).
    @Published private(set) var ms: Int?
    /// The last request to mlx.app got no answer (no network, a timeout): the dot turns red, "no connection".
    @Published private(set) var down = false

    /// A request that started at `start` was answered now. `heldMs` is what mlx.app said it waited on purpose (a free
    /// seat's gap before its next job, the hand-out pacing), so only the trip itself counts.
    func answered(since start: ContinuousClock.Instant, heldMs: Double = 0) {
        let d = ContinuousClock.now - start
        let total = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        note(NetPing.trip(total: total, held: heldMs))
    }

    /// The trip itself: the whole request less the hold, never below 1 ms; nil for nonsense.
    nonisolated static func trip(total: Double, held: Double) -> Int? {
        guard total.isFinite, held.isFinite, total >= 0, held >= 0, total < 30_000 else { return nil }
        return max(1, Int((total - min(held, total)).rounded()))
    }

    func note(_ v: Int?) {
        guard let v else { return }
        if down { down = false }
        if ms != v { ms = v }
    }

    /// The request got no answer at all: a URLError other than our own cancel (an error mlx.app answered with is an answer).
    nonisolated static func isNoAnswer(_ error: Error) -> Bool {
        guard let u = error as? URLError else { return false }
        return u.code != .cancelled
    }

    /// No answer at all (a URLError, not an error mlx.app answered with).
    func noAnswer() { if !down { down = true } }

    /// From code that isn't on the main actor (the wallet's ledger reads).
    nonisolated static func answeredAsync(since start: ContinuousClock.Instant) {
        Task { @MainActor in NetPing.shared.answered(since: start) }
    }
    nonisolated static func noAnswerAsync() {
        Task { @MainActor in NetPing.shared.noAnswer() }
    }
}
