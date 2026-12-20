import Testing
import HookHackCore

@Test func planTemplatesHaveUniqueIDsAndRequiredFields() {
    let kinds: [String: PlanKind] = [
        "morningWork": .build, "heavyReply": .build, "returnFromBreak": .ritual, "nightSocial": .replace
    ]
    let ids = PlanTemplate.all.map(\.id)
    #expect(Set(ids).count == ids.count)
    #expect(Set(ids) == Set(kinds.keys))
    for template in PlanTemplate.all {
        let draft = template.draft(defaultReminder: .thinned)
        #expect(kinds[template.id] == template.kind)
        #expect(draft.kind == template.kind)
        #expect(draft.title == template.heading)
        #expect(!draft.title.isEmpty)
        #expect(!draft.cue.text.isEmpty)
        #expect(!draft.firstAction.isEmpty)
        #expect(draft.reminder == .thinned)
    }
}

@Test func returnFromBreakHasDistinctStepsAndShortVersion() throws {
    let template = try #require(PlanTemplate.all.first { $0.id == "returnFromBreak" })
    let steps = template.draft(defaultReminder: .off).steps
    #expect(Set(steps.map(\.id)).count == steps.count)
    #expect(steps.map(\.seconds) == [30, 30, 60])
    #expect(steps.map(\.essential) == [false, true, true])
    #expect(Set(steps.map(\.id)).isDisjoint(with: template.draft(defaultReminder: .off).steps.map(\.id)))
}

@Test func nightSocialUsesPauseReliefAndReplacementStrategies() throws {
    let template = try #require(PlanTemplate.all.first { $0.id == "nightSocial" })
    let draft = template.draft(defaultReminder: .off)
    let relief = try #require(draft.relief)
    #expect(PlanContent.reliefOptions.contains(relief))
    #expect(relief == "退屈")
    #expect(draft.oldBehavior == "寝る前に SNS を見続ける")
    #expect(draft.firstAction == "本を1ページ開く")
    #expect(draft.strategies == [.substitute, .friction])
}
