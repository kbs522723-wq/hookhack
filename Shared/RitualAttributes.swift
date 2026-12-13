import ActivityKit
import Foundation

nonisolated struct RitualAttributes: ActivityAttributes {
    let runID: String
    let planName: String

    nonisolated struct ContentState: Codable, Hashable {
        let step: String
        let index: Int
        let total: Int
        let endsAt: Date?
        let pausedSeconds: Int?
        let paused: Bool
        let showName: Bool
    }
}
