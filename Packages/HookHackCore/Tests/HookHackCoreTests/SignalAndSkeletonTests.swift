import Foundation
import Testing
import HookHackCore

@Test func signalsMergeOnlyIntoMostRecentEligibleOpportunity() throws {
    let f = try CoreFixture()
    let candidate = try f.record("candidate", .unknown, seconds: 0)
    let older = try f.record("older", .unknown, seconds: -1)
    let future = try f.record("future", .unknown, seconds: 610)
    let confirmed = try f.record("confirmed", .started, seconds: 400)
    let other = try f.record("other", .unknown, seconds: 400, planID: "other")
    let records = [candidate, confirmed, future, older, other]
    func decision(seconds: Int, isTest: Bool = false) -> SignalDecision {
        let signal = Signal(id: "s", planID: "p", source: .shortcut,
                            receivedAt: f.monday.addingTimeInterval(Double(seconds)),
                            isTest: isTest, operationID: "operation")
        return SignalDecision.resolve(signal, among: records, on: f.week.start)
    }
    #expect(decision(seconds: 599) == .merge(opportunityID: "candidate"))
    #expect(decision(seconds: 600) == .merge(opportunityID: "candidate"))
    #expect(decision(seconds: 601) == .create)
    #expect(decision(seconds: 599, isTest: true) == .testOnly)
    #expect(decision(seconds: 601, isTest: true) == .testOnly)
}

@Test func skeletonHoldsOnlyUntilBothFirstLoadAndMinimumHaveElapsed() throws {
    let opened = Date(timeIntervalSinceReferenceDate: 0)
    func presentation(_ now: Double, loaded: Double?, first: Bool = true) -> SkeletonPresentation {
        SkeletonPolicy.presentation(isFirstOpen: first, openedAt: opened,
                                    loadedAt: loaded.map { opened.addingTimeInterval($0) },
                                    now: opened.addingTimeInterval(now))
    }
    #expect(SkeletonPolicy.minimumVisible == 0.28)
    #expect(presentation(0, loaded: nil) == .skeleton(remaining: nil))
    let early = presentation(0.05, loaded: 0.05)
    guard case let .skeleton(remaining) = early else {
        Issue.record("初回の短い読み込みで骨格が消えた")
        return
    }
    let delay = try #require(remaining)
    #expect(abs(delay - 0.23) < 0.000001)
    #expect(presentation(0.28, loaded: 0.05) == .content)
    #expect(presentation(0.4, loaded: nil) == .skeleton(remaining: nil))
    #expect(presentation(0.5, loaded: 0.5) == .content)
    #expect(presentation(0, loaded: nil, first: false) == .content)
}
