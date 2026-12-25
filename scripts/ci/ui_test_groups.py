#!/usr/bin/env python3
"""CI の画面のテストを、並べて回す組に分ける。

使い方:
  ui_test_groups.py args <組>   その組のテストを選ぶ xcodebuild の引数を書き出す
  ui_test_groups.py check       どのテストも、ちょうど1つの組で走ることを確かめる

rest は「ほかの組に書いたもの以外の全部」なので、足したテストは何もしなくても rest で走る。
rest が長くなったら、GROUPS へ移して長さをそろえる。
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UI = "HookHackUITests"
MAIN = f"{UI}/HookHackUITests"

# 動きの録画のテスト。rest のジョブが、録画しながら別に走らせる。
RECORDED = f"{UI}/MotionTourUITests"

GROUPS = {
    "first": [
        f"{MAIN}/testCompletedRitualLetsYouResolveItsScratchNote",
        f"{MAIN}/testCreatePlanFromEmptyToday",
        f"{MAIN}/testExpandedReviewShowsWeeklyChartsAndMissingAnswers",
        f"{MAIN}/testHeldSkeletons",
        f"{MAIN}/testHistoryEditsAnEarlierDay",
        f"{MAIN}/testHookReceivesTestSignal",
        f"{MAIN}/testMorningWorkTemplateFillsCueFromPlans",
        f"{MAIN}/testPauseFromPlanCardAndResumeFromDetail",
        f"{MAIN}/testPendingScratchAcceptsTextWithoutATapAndClosesAfterAdding",
        f"{MAIN}/testPlanAlarmStaysOnAfterSavingAndHidesForThinnedReminders",
    ],
    "second": [
        f"{UI}/AccessibilityScreensUITests",
        f"{MAIN}/testPlanAlarmTurnsOffAndExplainsWhenPermissionIsDenied",
        f"{MAIN}/testReadingOffersBedtimeUntilHiddenToday",
        f"{MAIN}/testRecordLinkOpensRecordSheetForFirstUnstartedPlan",
        f"{MAIN}/testRehearsalFromDetailLeavesTodayResultUnchanged",
        f"{MAIN}/testReminderTrialShowsItsOwnDatesAndCountsAfterRelaunch",
        f"{MAIN}/testReviewPeriodsAndReflection",
        f"{MAIN}/testSampleScreens",
        f"{MAIN}/testSaveAndRehearseThenCloseFromToolbar",
        f"{MAIN}/testSettingsAndScratchNotes",
        f"{MAIN}/testSmallerActionsReplaceOnlyTheChosenFields",
        f"{MAIN}/testStartAndEditAmount",
        f"{MAIN}/testStartReadingWithFallbackCue",
    ],
}
# ci.yml の matrix と同じ並び。
MATRIX = [*GROUPS, "rest"]


def xcodebuild_args(group):
    if group in GROUPS:
        return [f"-only-testing:{name}" for name in GROUPS[group]]
    if group == "rest":
        listed = [name for names in GROUPS.values() for name in names]
        return [f"-skip-testing:{name}" for name in [RECORDED, *listed]]
    # 手動の実行で only_testing を指定したとき。テストの名前は ci.yml が足す。
    if group == "only":
        return [f"-skip-testing:{RECORDED}"]
    sys.exit(f"知らない組: {group}")


def source_tests(root=ROOT):
    """画面のテストをソースから数える。ほかのテストのターゲットは、まとめて1つと数える。"""
    tests = []
    for path in sorted((root / "UITests").glob("**/*.swift")):
        owner = None
        for line in path.read_text(encoding="utf-8").splitlines():
            if found := re.match(r"(?:[@\w]+ )*(?:class|extension) (\w+)", line):
                owner = found.group(1)
            elif found := re.match(r"\s*(?:@\w+ )*func (test\w*)\(\)", line):
                tests.append(f"{UI}/{owner}/{found.group(1)}")
    project = (root / "project.yml").read_text(encoding="utf-8")
    targets = re.findall(r"^  (\w+):\n    type: bundle\.(?:unit-test|ui-testing)$", project, re.M)
    return tests + [name for name in targets if name != UI]


def covers(name, test):
    return test == name or test.startswith(f"{name}/")


def selects(args, test):
    """xcodebuild と同じ決まりで、引数がそのテストを選ぶかを返す。"""
    only = [arg.split(":", 1)[1] for arg in args if arg.startswith("-only-testing:")]
    skip = [arg.split(":", 1)[1] for arg in args if arg.startswith("-skip-testing:")]
    return (not only or any(covers(name, test) for name in only)) and not any(covers(name, test) for name in skip)


def problems(root=ROOT):
    tests = source_tests(root)
    found = []
    for test in tests:
        runs = [group for group in MATRIX if selects(xcodebuild_args(group), test)]
        if covers(RECORDED, test):
            runs.append("録画")
        if len(runs) != 1:
            found.append(f"{test} が走る組が1つでない: {runs}")
    for name in [RECORDED, *(name for names in GROUPS.values() for name in names)]:
        if not any(covers(name, test) for test in tests):
            found.append(f"{name} がソースに無い（名前を変えたか消した）")
    workflow = (root / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    if f"'{json.dumps(MATRIX)}'" not in workflow:
        found.append(f"ci.yml の matrix が {json.dumps(MATRIX)} でない")
    return found


def main():
    if sys.argv[1:2] == ["args"] and len(sys.argv) == 3:
        print("\n".join(xcodebuild_args(sys.argv[2])))
    elif sys.argv[1:] == ["check"]:
        found = problems()
        if found:
            sys.exit("\n".join(found))
        tests = source_tests()
        for group in MATRIX:
            print(f"{group}: {sum(selects(xcodebuild_args(group), test) for test in tests)} 件")
        print(f"録画: {sum(covers(RECORDED, test) for test in tests)} 件")
        print(f"合わせて {len(tests)} 件。どれも1つの組だけで走る")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
