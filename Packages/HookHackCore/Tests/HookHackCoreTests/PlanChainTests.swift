import Foundation
import HookHackCore
import Testing

private let start = Date(timeIntervalSinceReferenceDate: 0)

private func plan(_ id: String, next: String? = nil, kind: PlanKind = .build, status: PlanStatus = .active) -> Plan {
    let steps = kind == .ritual ? [RitualStep(id: "step", title: "一手")] : []
    let content = PlanContent(title: id, kind: kind, cue: Cue(), firstAction: "一手", steps: steps, nextPlanID: next)
    return Plan(id: id, status: status, content: content, createdAt: start)
}

@Test func planChainFollowsPausedAndArchivedLinksAndStopsAtUnrelatedCycles() {
    let chain = PlanChain(plans: [
        plan("a"), plan("b", next: "a"), plan("c", next: "b", status: .paused),
        plan("d", next: "c", status: .archived), plan("e", next: "d"),
        plan("f", next: "gone"), plan("g", next: "h"), plan("h", next: "g")
    ])
    #expect(chain.wouldCreateCycle(from: "a", to: "a"))
    #expect(chain.wouldCreateCycle(from: "a", to: "b"))
    #expect(chain.wouldCreateCycle(from: "a", to: "e"))
    #expect(!chain.wouldCreateCycle(from: "e", to: "b"))
    #expect(!chain.wouldCreateCycle(from: "a", to: "f"))
    #expect(!chain.wouldCreateCycle(from: "a", to: "g"))
}

struct PlanSuggestionTests {
    private let day: LocalDay

    init() throws {
        day = try #require(LocalDay("2001-01-01"))
    }

    private func record(_ id: String, outcome: Outcome = .started, after seconds: TimeInterval = 0) -> Opportunity {
        let time = start.addingTimeInterval(seconds)
        return Opportunity(id: "\(id)-\(seconds)", planID: id, revision: 1, localDay: day, origin: .manual,
                           occurredAt: time, outcome: outcome, startedAt: outcome == .started ? time : nil)
    }

    private func suggestions(_ plans: [Plan], _ records: [Opportunity], runs: [RitualRun] = [],
                             hidden: Set<String> = [], pending: Set<String> = []) -> [PlanChain.Suggestion] {
        PlanChain.suggestions(on: day, plans: plans, opportunities: records, runs: runs, hiddenPlanIDs: hidden,
                              pendingPlanIDs: pending)
    }

    @Test func onlyTodaysStartsOfferOneStepOfTheCurrentChain() throws {
        let a = plan("a", next: "b")
        let b = plan("b", next: "c")
        let plans = [a, b, plan("c", next: "a")]
        var yesterday = record("a")
        yesterday.localDay = try #require(day.adding(days: -1))
        #expect(suggestions(plans, []).isEmpty)
        #expect(suggestions(plans, [yesterday]).isEmpty)
        for outcome in [Outcome.unknown, .none, .skipped] {
            #expect(suggestions(plans, [record("a", outcome: outcome)]).isEmpty)
        }
        let started = record("a")
        #expect(suggestions([a], [started]).isEmpty)
        #expect(suggestions(plans, [started]).map(\.target) == [b])
        #expect(suggestions(plans, [started], hidden: ["b"]).isEmpty)
        #expect(suggestions(plans, [started, record("b")]).map(\.target.id) == ["c"])
    }

    @Test func bothPlansMustBeActiveAndAnyTargetRecordBlocksTheSuggestion() throws {
        let a = plan("a", next: "b")
        let b = plan("b")
        let started = record("a")
        for status in [PlanStatus.paused, .archived] {
            #expect(suggestions([plan("a", next: "b", status: status), b], [started]).isEmpty)
            #expect(suggestions([a, plan("b", status: status)], [started]).isEmpty)
        }
        for outcome in [Outcome.unknown, .none, .started, .skipped] {
            var target = record("b", outcome: outcome)
            target.origin = .signal
            #expect(suggestions([a, b], [started, target]).isEmpty)
            target.localDay = try #require(day.adding(days: -1))
            #expect(suggestions([a, b], [started, target]).map(\.target) == [b])
        }
        // 前日に届いて未確認のままの B は「今日」の未確認の機会に残るので、つながりの行は出さない。
        #expect(suggestions([a, b], [started], pending: ["b"]).isEmpty)
        #expect(suggestions([a, b], [started], pending: ["a"]).map(\.target) == [b])
    }

    @Test func aRitualWaitsForCompletionOrAbandonmentOnEitherSide() throws {
        let a = plan("a", next: "b", kind: .ritual)
        let b = plan("b", kind: .ritual)
        let row = record("a")
        let run = try #require(RitualRun.start(id: "source", plan: a, opportunityID: row.id, at: start))
        let prior = try #require(RitualRun.start(id: "target", plan: b, opportunityID: "previous",
                                                at: start.addingTimeInterval(-60)))
        let now = start.addingTimeInterval(10)
        for ongoing in [run, run.pausing(at: now), prior, prior.pausing(at: now)] {
            #expect(suggestions([a, b], [row], runs: [ongoing]).isEmpty)
        }
        for ended in [run.completingStep(at: now), run.abandoning(at: now)] {
            #expect(suggestions([a, b], [row], runs: [ended]).map(\.target) == [b])
        }
    }

    @Test func earliestStartWinsEvenWhenSignalsAndPlansAreInAnotherOrder() {
        let a = plan("a", next: "b")
        let c = plan("c", next: "b")
        let b = plan("b")
        var late = record("a", after: 30)
        late.occurredAt = start
        let early = record("c", after: 10)
        let rows = suggestions([a, b, c], [late, record("c", after: 60), early])
        #expect(rows.map(\.source) == [c])
        #expect(rows.map(\.target) == [b])
        late.startedAt = nil
        #expect(suggestions([c, b, a], [early, late]).map(\.source) == [a])
        #expect(suggestions([c, b, a], [record("c"), record("a")]).map(\.source) == [a])
    }
}
