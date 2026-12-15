"""signed_build.py のうち、Mac が無くても確かめられる部分のテスト。

    python3 -m unittest discover -s scripts/release/tests
"""

from __future__ import annotations

import hashlib
import json
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from datetime import datetime, timedelta
from pathlib import Path
from unittest import mock

RELEASE = Path(__file__).resolve().parents[1]
ROOT = RELEASE.parents[1]
sys.path.insert(0, str(RELEASE))

import signed_build as sb  # noqa: E402

NOW = datetime(2026, 12, 14, 0, 0, 0)
TEAM = "ABCDE12345"
BUNDLE = "jp.example.sample"
GROUP = "group.jp.example.sample"
CERT = b"certificate-one"
CERT_SHA1 = hashlib.sha1(CERT).hexdigest().upper()
APP_UUID = "11111111-2222-3333-4444-555555555555"
WIDGETS_UUID = "66666666-7777-8888-9999-000000000000"
COMMIT = "0123456789abcdef0123456789abcdef01234567"
# リポジトリにある必須理由 API の申告。配布物に入るのは、これと同じ中身のはず。
PRIVACY = plistlib.loads((ROOT / "Shared" / "PrivacyInfo.xcprivacy").read_bytes())


def macho_bytes(platform: int = 2, cpu: int = 0x0100000C, magic: int = 0xFEEDFACF) -> bytes:
    """実行ファイルの先頭（ヘッダと、対象を示すロードコマンド）をまねたバイト列を作る。"""
    other = struct.pack("<II", 0x19, 16) + b"\x00" * 8  # 関係のないコマンドを先に1つ置く
    build = struct.pack("<IIIIII", 0x32, 24, platform, 0x001A0000, 0x001B0200, 0)
    commands = other + build
    header = struct.pack("<IIIIIIII", magic, cpu, 0, 2, 2, len(commands), 0, 0)
    return header + commands + b"\x00" * 64


def profile_bytes(**changes) -> bytes:
    """プロファイルの形（署名つきの入れ物の中に plist）をまねたバイト列を作る。"""
    rights = {
        "application-identifier": f"{TEAM}.{BUNDLE}",
        "com.apple.developer.team-identifier": TEAM,
        "get-task-allow": False,
        "beta-reports-active": True,
        "com.apple.security.application-groups": [GROUP],
    }
    rights.update(changes.pop("rights", {}))
    for key in changes.pop("drop_rights", []):
        rights.pop(key)
    raw = {
        "UUID": APP_UUID,
        "Name": "Sample App Store",
        "TeamIdentifier": [TEAM],
        "ExpirationDate": NOW + timedelta(days=200),
        "DeveloperCertificates": [CERT],
        "Entitlements": rights,
    }
    raw.update(changes)
    return b"\x30\x82\x1f\x00junk" + plistlib.dumps(raw) + b"\x00trailing-signature"


def app_profile(**changes) -> sb.Profile:
    return sb.parse_profile(profile_bytes(**changes))


def widgets_profile(**changes) -> sb.Profile:
    rights = {"application-identifier": f"{TEAM}.{BUNDLE}.widgets"}
    rights.update(changes.pop("rights", {}))
    changes.setdefault("UUID", WIDGETS_UUID)
    return sb.parse_profile(profile_bytes(rights=rights, **changes))


class ProfileTests(unittest.TestCase):
    def test_reads_identifiers_from_profile(self):
        profile = app_profile()
        self.assertEqual(profile.team, TEAM)
        self.assertEqual(profile.bundle_id, BUNDLE)
        self.assertEqual(profile.groups, (GROUP,))
        self.assertEqual(profile.certificates, (CERT_SHA1,))
        self.assertEqual(sb.profile_problems(profile, NOW), [])

    def test_rejects_data_without_plist(self):
        for data in (b"", b"not a profile", b"<?xml version='1.0'?><plist>broken"):
            with self.assertRaises(sb.ReleaseError):
                sb.parse_profile(data)

    def test_rejects_plist_that_is_not_a_dictionary(self):
        with self.assertRaises(sb.ReleaseError):
            sb.parse_profile(plistlib.dumps(["a"]))

    def test_each_unusable_profile_is_reported(self):
        cases = {
            "期限": app_profile(ExpirationDate=NOW - timedelta(seconds=1)),
            "1日以内": app_profile(ExpirationDate=NOW + timedelta(hours=23)),
            "端末を限定": app_profile(ProvisionedDevices=["0000"]),
            "App Store 用ではない": app_profile(ProvisionsAllDevices=True),
            "get-task-allow": app_profile(rights={"get-task-allow": True}),
            "beta-reports-active": app_profile(drop_rights=["beta-reports-active"]),
            "バンドル ID": app_profile(rights={"application-identifier": f"{TEAM}.*"}),
            "ワイルドカード": app_profile(rights={"application-identifier": f"{TEAM}.jp.example.*"}),
            "接頭辞": app_profile(rights={"application-identifier": f"ZZZZZ99999.{BUNDLE}"}),
            "App Group": app_profile(rights={"com.apple.security.application-groups": []}),
            "ちょうど1つ": app_profile(rights={"com.apple.security.application-groups": [GROUP, GROUP + "2"]}),
            "証明書": app_profile(DeveloperCertificates=[]),
            "チーム ID": app_profile(TeamIdentifier=["short"]),
            "UUID": app_profile(UUID="not-a-uuid"),
        }
        for word, profile in cases.items():
            with self.subTest(word):
                problems = sb.profile_problems(profile, NOW)
                self.assertTrue(problems, word)
                self.assertTrue(any(word in text for text in problems), problems)

    def test_expiry_boundary(self):
        self.assertTrue(sb.profile_problems(app_profile(ExpirationDate=NOW + timedelta(days=1)), NOW))
        later = app_profile(ExpirationDate=NOW + timedelta(days=1, seconds=1))
        self.assertEqual(sb.profile_problems(later, NOW), [])

    def test_group_must_look_like_a_group(self):
        profile = app_profile(rights={"com.apple.security.application-groups": ["jp.example.sample"]})
        self.assertTrue(sb.profile_problems(profile, NOW))

    def test_app_id_prefix_may_differ_from_the_team(self):
        """古い App ID は、チーム ID と違う接頭辞を持つことがある。"""
        profile = app_profile(
            ApplicationIdentifierPrefix=["FGHIJ67890"],
            rights={"application-identifier": f"FGHIJ67890.{BUNDLE}"},
        )
        self.assertEqual((profile.team, profile.prefix, profile.bundle_id), (TEAM, "FGHIJ67890", BUNDLE))
        self.assertEqual(sb.profile_problems(profile, NOW), [])
        widgets = widgets_profile(
            ApplicationIdentifierPrefix=["FGHIJ67890"],
            rights={"application-identifier": f"FGHIJ67890.{BUNDLE}.widgets"},
        )
        signing = sb.plan_signing(profile, widgets, {CERT_SHA1}, NOW)
        self.assertEqual(signing.app_id, f"FGHIJ67890.{BUNDLE}")
        self.assertEqual(signing.widgets_app_id, f"FGHIJ67890.{BUNDLE}.widgets")
        self.assertTrue(any("接頭辞" in text for text in sb.pair_problems(profile, widgets_profile())))
        odd = app_profile(ApplicationIdentifierPrefix=["short"], rights={"application-identifier": f"short.{BUNDLE}"})
        self.assertTrue(any("接頭辞の形" in text for text in sb.profile_problems(odd, NOW)))

    def test_missing_fields_do_not_crash(self):
        profile = sb.parse_profile(plistlib.dumps({"Entitlements": "wrong type"}))
        self.assertTrue(sb.profile_problems(profile, NOW))


class PairTests(unittest.TestCase):
    def test_matching_pair_has_no_problems(self):
        self.assertEqual(sb.pair_problems(app_profile(), widgets_profile()), [])

    def test_each_mismatch_is_reported(self):
        app = app_profile()
        cases = {
            "チームが違う": widgets_profile(
                TeamIdentifier=["ZZZZZ99999"], rights={"application-identifier": f"ZZZZZ99999.{BUNDLE}.widgets"}
            ),
            "足したもの": widgets_profile(rights={"application-identifier": f"{TEAM}.{BUNDLE}.widget"}),
            "App Group が違う": widgets_profile(rights={"com.apple.security.application-groups": [GROUP + ".x"]}),
            "同じプロファイル": widgets_profile(UUID=APP_UUID),
            "共通の証明書": widgets_profile(DeveloperCertificates=[b"another"]),
        }
        for word, widgets in cases.items():
            with self.subTest(word):
                self.assertTrue(any(word in text for text in sb.pair_problems(app, widgets)))

    def test_swapped_profiles_are_rejected(self):
        self.assertTrue(sb.pair_problems(widgets_profile(), app_profile()))


class SigningPlanTests(unittest.TestCase):
    def test_plan_takes_everything_from_profiles(self):
        signing = sb.plan_signing(app_profile(), widgets_profile(), {CERT_SHA1, "F" * 40}, NOW)
        self.assertEqual(signing.team, TEAM)
        self.assertEqual(signing.bundle_id, BUNDLE)
        self.assertEqual(signing.widgets_bundle_id, BUNDLE + ".widgets")
        self.assertEqual(signing.app_group, GROUP)
        self.assertEqual((signing.app_profile, signing.widgets_profile), (APP_UUID, WIDGETS_UUID))
        self.assertEqual(signing.certificate, CERT_SHA1)

    def test_identity_must_be_in_keychain(self):
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.plan_signing(app_profile(), widgets_profile(), {"F" * 40}, NOW)
        self.assertEqual(caught.exception.code, "identity.missing")

    def test_two_matching_identities_are_ambiguous(self):
        other = b"certificate-two"
        both = [CERT, other]
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.plan_signing(
                app_profile(DeveloperCertificates=both),
                widgets_profile(DeveloperCertificates=both),
                {CERT_SHA1, hashlib.sha1(other).hexdigest().upper()},
                NOW,
            )
        self.assertEqual(caught.exception.code, "identity.ambiguous")

    def test_invalid_profile_stops_before_identity_lookup(self):
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.plan_signing(app_profile(ProvisionedDevices=["x"]), widgets_profile(), {CERT_SHA1}, NOW)
        self.assertEqual(caught.exception.code, "profile.invalid")
        self.assertIn("本体用", str(caught.exception))

    def test_parse_identities(self):
        text = (
            '  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Apple Distribution: Someone (ABCDE12345)"\n'
            '  2) FEDCBA9876543210FEDCBA9876543210FEDCBA98 "Apple Development: Someone (ZZZZZ99999)"\n'
            "     2 valid identities found\n"
        )
        self.assertEqual(
            sb.parse_identities(text),
            {"0123456789ABCDEF0123456789ABCDEF01234567", "FEDCBA9876543210FEDCBA9876543210FEDCBA98"},
        )
        self.assertEqual(sb.parse_identities("     0 valid identities found\n"), set())


class InputTests(unittest.TestCase):
    def env(self, **changes):
        values = {
            "HOOKHACK_APPROVAL": "archive-only",
            "HOOKHACK_APPROVED_COMMIT": COMMIT,
            "HOOKHACK_BUILD_NUMBER": "1",
            "HOOKHACK_EXPECTED_BUNDLE_ID": BUNDLE,
            "CM_PULL_REQUEST": "false",
            "CM_BUILD_ID": "build-1",
        }
        values.update(changes)
        return values

    def code(self, purpose="archive", **changes):
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.read_inputs(self.env(**changes), purpose)
        return caught.exception.code

    def test_accepts_approved_run(self):
        inputs = sb.read_inputs(self.env(), "archive")
        self.assertEqual((inputs.commit, inputs.build), (COMMIT, "1"))
        approved = self.env(HOOKHACK_APPROVAL="archive-and-upload")
        self.assertEqual(sb.read_inputs(approved, "upload").purpose, "upload")

    def test_default_is_not_approved(self):
        self.assertEqual(self.code(HOOKHACK_APPROVAL="not-approved"), "approval")
        self.assertEqual(self.code(HOOKHACK_APPROVAL=""), "approval")
        self.assertEqual(self.code(HOOKHACK_APPROVAL=" archive-only"), "approval")
        env = self.env()
        del env["HOOKHACK_APPROVAL"]
        with self.assertRaises(sb.ReleaseError):
            sb.read_inputs(env, "archive")

    def test_approval_for_one_purpose_does_not_cover_the_other(self):
        self.assertEqual(self.code("upload", HOOKHACK_APPROVAL="archive-only"), "approval")
        self.assertEqual(self.code("archive", HOOKHACK_APPROVAL="archive-and-upload"), "approval")

    def test_commit_must_be_full_lowercase_sha(self):
        for value in ("", COMMIT[:39], COMMIT + "0", COMMIT.upper(), "main", COMMIT + "\n", "g" * 40):
            with self.subTest(value):
                self.assertEqual(self.code(HOOKHACK_APPROVED_COMMIT=value), "commit.format")

    def test_build_number_boundaries(self):
        for value in ("1", "9", "10", "999999999"):
            with self.subTest(value):
                self.assertEqual(sb.read_inputs(self.env(HOOKHACK_BUILD_NUMBER=value), "archive").build, value)
        for value in ("", "0", "01", "-1", "1.0", "1 ", " 1", "1000000000", "1e3", "１", "1\n"):
            with self.subTest(value):
                self.assertEqual(self.code(HOOKHACK_BUILD_NUMBER=value), "build.format")

    def test_expected_bundle_id_is_always_required(self):
        upload = dict(HOOKHACK_APPROVAL="archive-and-upload")
        for value in ("", "jp.example.*", "jp example", "-jp.example", "jp.example.sample\n"):
            with self.subTest(value):
                self.assertEqual(self.code("upload", HOOKHACK_EXPECTED_BUNDLE_ID=value, **upload), "bundle.expected")
                self.assertEqual(self.code("archive", HOOKHACK_EXPECTED_BUNDLE_ID=value), "bundle.expected")
        env = self.env()
        del env["HOOKHACK_EXPECTED_BUNDLE_ID"]
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.read_inputs(env, "archive")
        self.assertEqual(caught.exception.code, "bundle.expected")
        inputs = sb.read_inputs(self.env(CM_BUILD_ID="b1", **upload), "upload")
        self.assertEqual((inputs.bundle_id, inputs.run), (BUNDLE, "b1"))

    def test_upload_needs_a_run_id(self):
        """実行の ID が空だと、前の実行の記録と今の実行を見分けられない。"""
        upload = dict(HOOKHACK_APPROVAL="archive-and-upload")
        self.assertEqual(self.code("upload", CM_BUILD_ID="", **upload), "run.missing")
        env = self.env(**upload)
        del env["CM_BUILD_ID"]
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.read_inputs(env, "upload")
        self.assertEqual(caught.exception.code, "run.missing")
        self.assertEqual(sb.read_inputs(self.env(CM_BUILD_ID=""), "archive").run, "")

    def test_pull_request_builds_are_refused(self):
        self.assertEqual(self.code(CM_PULL_REQUEST="true"), "pull_request")
        self.assertEqual(self.code(CM_PULL_REQUEST="12"), "pull_request")
        env = self.env()
        del env["CM_PULL_REQUEST"]
        self.assertEqual(sb.read_inputs(env, "archive").build, "1")


class CommandTests(unittest.TestCase):
    def signing(self):
        return sb.plan_signing(app_profile(), widgets_profile(), {CERT_SHA1}, NOW)

    def test_signed_archive_passes_only_project_variables(self):
        command = sb.archive_command(Path("a.xcarchive"), Path("dd"), sb.signed_settings(self.signing(), "12"))
        settings = dict(item.split("=", 1) for item in command if "=" in item and not item.startswith("generic/"))
        self.assertEqual(settings["HOOKHACK_SIGN_STYLE"], "Manual")
        self.assertEqual(settings["HOOKHACK_TEAM"], TEAM)
        self.assertEqual(settings["HOOKHACK_SIGN_IDENTITY"], CERT_SHA1)
        self.assertEqual(settings["HOOKHACK_APP_PROFILE"], APP_UUID)
        self.assertEqual(settings["HOOKHACK_WIDGETS_PROFILE"], WIDGETS_UUID)
        self.assertEqual(settings["HOOKHACK_BUNDLE_ID"], BUNDLE)
        self.assertEqual(settings["HOOKHACK_APP_GROUP"], GROUP)
        self.assertEqual(settings["CURRENT_PROJECT_VERSION"], "12")
        # Swift パッケージのターゲットまで届く指定を、コマンドラインに置かない。
        for forbidden in ("PROVISIONING_PROFILE", "CODE_SIGN_IDENTITY", "CODE_SIGN_STYLE", "DEVELOPMENT_TEAM"):
            self.assertFalse(any(key.startswith(forbidden) for key in settings), forbidden)
        self.assertEqual(command[:2], ["xcodebuild", "archive"])
        self.assertIn("generic/platform=iOS", command)
        self.assertEqual(command[command.index("-configuration") + 1], "Release")

    def test_rehearsal_never_signs(self):
        settings = sb.rehearsal_settings()
        self.assertEqual(settings["CODE_SIGNING_ALLOWED"], "NO")
        self.assertNotEqual(settings["CURRENT_PROJECT_VERSION"], "1")

    def test_export_options(self):
        options = sb.export_options(self.signing())
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["destination"], "export")
        self.assertEqual(options["signingStyle"], "manual")
        self.assertIs(options["testFlightInternalTestingOnly"], True)
        self.assertIs(options["manageAppVersionAndBuildNumber"], False)
        self.assertEqual(
            options["provisioningProfiles"], {BUNDLE: APP_UUID, BUNDLE + ".widgets": WIDGETS_UUID}
        )
        plistlib.loads(plistlib.dumps(options))

    def test_project_binds_the_variables_to_both_targets(self):
        """スクリプトが渡す変数を project.yml が受けていなければ、署名の指定は届かない。"""
        text = (ROOT / "project.yml").read_text(encoding="utf-8")
        app = text[text.index("  HookHack:\n") : text.index("  HookHackWidgets:\n")]
        widgets = text[text.index("  HookHackWidgets:\n") : text.index("  HookHackStoreTests:\n")]
        shared = (
            'CODE_SIGN_STYLE: "$(HOOKHACK_SIGN_STYLE)"',
            'DEVELOPMENT_TEAM: "$(HOOKHACK_TEAM)"',
            'CODE_SIGN_IDENTITY: "$(HOOKHACK_SIGN_IDENTITY)"',
        )
        for line in shared + ('PROVISIONING_PROFILE_SPECIFIER: "$(HOOKHACK_APP_PROFILE)"',):
            self.assertIn(line, app)
        for line in shared + ('PROVISIONING_PROFILE_SPECIFIER: "$(HOOKHACK_WIDGETS_PROFILE)"',):
            self.assertIn(line, widgets)
        base = text[: text.index("targets:")]
        for key in sb.signed_settings(self.signing(), "1"):
            if key.startswith("HOOKHACK_"):
                self.assertRegex(base, rf"\n    {key}:")
        self.assertEqual(sb.marketing_version(text), re.search(r'MARKETING_VERSION: "(.+)"', text).group(1))

    def test_xcodegen_pin_matches_ci(self):
        text = (ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        self.assertIn(f'XCODEGEN_VERSION: "{sb.XCODEGEN_VERSION}"', text)
        self.assertIn(f"XCODEGEN_SHA256: {sb.XCODEGEN_SHA256}", text)

    def test_marketing_version(self):
        self.assertEqual(sb.marketing_version('    MARKETING_VERSION: "1.2.3"\n'), "1.2.3")
        for text in ("", 'MARKETING_VERSION: "1.2.3-beta"', "MARKETING_VERSION: 1.2"):
            with self.assertRaises(sb.ReleaseError):
                sb.marketing_version(text)


def app_info(**changes):
    info = {
        "CFBundleIdentifier": BUNDLE,
        "CFBundleShortVersionString": "0.1.0",
        "CFBundleVersion": "3",
        "CFBundleExecutable": "HookHack",
        "MinimumOSVersion": "26.0",
        "UIDeviceFamily": [1],
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "HookHackAppGroup": GROUP,
        "ITSAppUsesNonExemptEncryption": False,
        "NSSupportsLiveActivities": True,
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconName": "AppIcon"}},
    }
    info.update(changes)
    return info


def widgets_info(**changes):
    info = {
        "CFBundleIdentifier": BUNDLE + ".widgets",
        "CFBundleShortVersionString": "0.1.0",
        "CFBundleVersion": "3",
        "CFBundleExecutable": "HookHackWidgets",
        "MinimumOSVersion": "26.0",
        "UIDeviceFamily": [1],
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "HookHackAppGroup": GROUP,
        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"},
    }
    info.update(changes)
    return info


EXPECTED = dict(version="0.1.0", build="3", group=GROUP)


class InfoTests(unittest.TestCase):
    def app(self, **changes):
        return sb.info_problems(app_info(**changes), bundle_id=BUNDLE, extension=False, **EXPECTED)

    def widgets(self, **changes):
        return sb.info_problems(widgets_info(**changes), bundle_id=BUNDLE + ".widgets", extension=True, **EXPECTED)

    def test_expected_values_pass(self):
        self.assertEqual(self.app(), [])
        self.assertEqual(self.widgets(), [])

    def test_extension_does_not_need_app_only_keys(self):
        self.assertNotIn("ITSAppUsesNonExemptEncryption", widgets_info())
        self.assertEqual(self.widgets(), [])

    def test_each_wrong_value_is_reported(self):
        cases = {
            "CFBundleIdentifier": "com.example.HookHack",
            "CFBundleShortVersionString": "0.1",
            "CFBundleVersion": "1",
            "MinimumOSVersion": "27.0",
            "UIDeviceFamily": [1, 2],
            "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
            "HookHackAppGroup": "group.com.example.HookHack",
        }
        for key, value in cases.items():
            with self.subTest(key):
                self.assertTrue(any(key in text for text in self.app(**{key: value})))
                self.assertTrue(any(key in text for text in self.widgets(**{key: value})))

    def test_build_number_is_compared_as_text(self):
        self.assertTrue(self.app(CFBundleVersion=3))

    def test_encryption_declaration(self):
        self.assertTrue(self.app(ITSAppUsesNonExemptEncryption=True))
        info = app_info()
        del info["ITSAppUsesNonExemptEncryption"]
        self.assertTrue(sb.info_problems(info, bundle_id=BUNDLE, extension=False, **EXPECTED))

    def test_live_activities_must_stay_enabled_in_the_app(self):
        self.assertTrue(self.app(NSSupportsLiveActivities=False))
        info = app_info()
        del info["NSSupportsLiveActivities"]
        self.assertTrue(sb.info_problems(info, bundle_id=BUNDLE, extension=False, **EXPECTED))
        self.assertNotIn("NSSupportsLiveActivities", widgets_info())

    def test_icon_name(self):
        self.assertTrue(self.app(CFBundleIcons={}))
        self.assertTrue(self.app(CFBundleIcons={"CFBundlePrimaryIcon": {"CFBundleIconName": ""}}))
        self.assertTrue(self.app(CFBundleIcons="AppIcon"))

    def test_extension_point(self):
        self.assertTrue(self.widgets(NSExtension={"NSExtensionPointIdentifier": "com.apple.intents-service"}))
        self.assertTrue(self.widgets(NSExtension="x"))


def make_bundle(folder: Path, info: dict, *, privacy=PRIVACY, executable=macho_bytes()) -> Path:
    folder.mkdir(parents=True)
    with (folder / "Info.plist").open("wb") as handle:
        plistlib.dump(info, handle, fmt=plistlib.FMT_BINARY)
    if executable is not None:
        (folder / str(info["CFBundleExecutable"])).write_bytes(executable)
    if privacy is not None:
        # Xcode は plist を2進の形に変えて入れることがある。中身が同じなら合格にする。
        with (folder / "PrivacyInfo.xcprivacy").open("wb") as handle:
            plistlib.dump(privacy, handle, fmt=plistlib.FMT_BINARY)
    return folder


class BundleTests(unittest.TestCase):
    def make(self, folder: Path, info: dict, **options) -> Path:
        return make_bundle(folder, info, **options)

    def check(self, bundle: Path):
        return sb.bundle_problems(bundle, bundle_id=BUNDLE, extension=False, privacy=PRIVACY, **EXPECTED)

    def test_complete_bundle_passes(self):
        with tempfile.TemporaryDirectory() as temp:
            self.assertEqual(self.check(self.make(Path(temp) / "HookHack.app", app_info())), [])

    def test_missing_pieces_are_reported(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            self.assertTrue(any("PrivacyInfo.xcprivacy が無い" in text for text in self.check(self.make(root / "a.app", app_info(), privacy=None))))
            self.assertTrue(any("実行ファイル" in text for text in self.check(self.make(root / "b.app", app_info(), executable=None))))
            (root / "c.app").mkdir()
            self.assertTrue(any("Info.plist" in text for text in self.check(root / "c.app")))
            broken = self.make(root / "d.app", app_info())
            (broken / "PrivacyInfo.xcprivacy").write_bytes(b"not a plist")
            self.assertTrue(any("申告と違う" in text for text in self.check(broken)))

    def test_privacy_declaration_must_be_the_one_in_the_repository(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for index, shipped in enumerate(({}, {"NSPrivacyTracking": False}, {**PRIVACY, "NSPrivacyAccessedAPITypes": []})):
                with self.subTest(shipped):
                    bundle = self.make(root / f"{index}.app", app_info(), privacy=shipped)
                    self.assertTrue(any("申告と違う" in text for text in self.check(bundle)))

    def test_repository_declaration_names_an_api_and_its_reasons(self):
        declared = sb.privacy_declaration((ROOT / "Shared" / "PrivacyInfo.xcprivacy").read_bytes())
        self.assertEqual(declared, PRIVACY)
        self.assertTrue(declared["NSPrivacyAccessedAPITypes"])
        empty = (
            b"not a plist",
            plistlib.dumps({}),
            plistlib.dumps([]),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": []}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X"}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X", "NSPrivacyAccessedAPITypeReasons": []}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X", "NSPrivacyAccessedAPITypeReasons": [""]}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X", "NSPrivacyAccessedAPITypeReasons": ["CA92.1", "  "]}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X", "NSPrivacyAccessedAPITypeReasons": [1]}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "  ", "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": [{"NSPrivacyAccessedAPIType": "X", "NSPrivacyAccessedAPITypeReasons": "CA92.1"}]}),
            plistlib.dumps({"NSPrivacyAccessedAPITypes": ["X"]}),
        )
        for data in empty:
            with self.subTest(data[:40]):
                with self.assertRaises(sb.ReleaseError) as caught:
                    sb.privacy_declaration(data)
                self.assertEqual(caught.exception.code, "privacy.source")


def facts(**changes):
    value = {
        "verified": True,
        "team": TEAM,
        "certificate": CERT_SHA1,
        "profile": APP_UUID,
        "entitlements": {
            "application-identifier": f"{TEAM}.{BUNDLE}",
            "com.apple.developer.team-identifier": TEAM,
            "get-task-allow": False,
            "beta-reports-active": True,
            "com.apple.security.application-groups": [GROUP],
        },
    }
    rights = dict(value["entitlements"])
    rights.update(changes.pop("rights", {}))
    for key in changes.pop("drop_rights", []):
        rights.pop(key)
    value["entitlements"] = rights
    value.update(changes)
    return value


SIGNED = dict(team=TEAM, app_id=f"{TEAM}.{BUNDLE}", group=GROUP, certificate=CERT_SHA1, profile=APP_UUID)


class SignatureTests(unittest.TestCase):
    def check(self, needs_beta=True, **changes):
        return sb.signature_problems(facts(**changes), needs_beta=needs_beta, **SIGNED)

    def test_expected_signature_passes(self):
        self.assertEqual(self.check(), [])

    def test_each_mismatch_is_reported(self):
        cases = {
            "検証": dict(verified=False),
            "チーム": dict(team="ZZZZZ99999"),
            "証明書": dict(certificate="F" * 40),
            "プロファイル": dict(profile=WIDGETS_UUID),
            "application-identifier": dict(rights={"application-identifier": f"{TEAM}.other"}),
            "team-identifier": dict(rights={"com.apple.developer.team-identifier": "ZZZZZ99999"}),
            "get-task-allow": dict(rights={"get-task-allow": True}),
            "beta-reports-active": dict(drop_rights=["beta-reports-active"]),
            "App Group": dict(rights={"com.apple.security.application-groups": [GROUP, "group.other"]}),
            "権限が入っていない": dict(entitlements={}),
        }
        for word, changes in cases.items():
            with self.subTest(word):
                self.assertTrue(any(word in text for text in self.check(**changes)), word)

    def test_missing_group_entitlement_is_reported(self):
        self.assertTrue(self.check(drop_rights=["com.apple.security.application-groups"]))

    def test_extension_may_lack_beta_entitlement(self):
        self.assertEqual(self.check(needs_beta=False, drop_rights=["beta-reports-active"]), [])

    def test_entitlements_are_read_from_codesign_output(self):
        blob = b"Executable=/path\n" + plistlib.dumps({"get-task-allow": False}) + b"\n"
        self.assertEqual(sb.embedded_plist(blob), {"get-task-allow": False})
        headless = plistlib.dumps({"a": 1}).split(b"?>", 1)[1].split(b">", 1)[1]
        self.assertEqual(sb.embedded_plist(headless.strip()), {"a": 1})


class SmallParsers(unittest.TestCase):
    def test_tool_version(self):
        # 実際の出力は2行。1行目はツールの置き場所、2行目が版。
        real = "AppStoreConnect installed at /Users/builder/.local/bin/app-store-connect\napp-store-connect 0.73.2\n"
        self.assertEqual(sb.parse_version(real), (0, 73, 2))
        self.assertEqual(sb.parse_version("app-store-connect 0.73.2"), (0, 73, 2))
        self.assertEqual(sb.parse_version("app-store-connect 0.73.2\r\n"), (0, 73, 2))
        # 置き場所に版のような数字が入っていても、ツールの版の行だけを読む。
        nested = "AppStoreConnect installed at /opt/python/3.13.1/bin/app-store-connect\napp-store-connect 0.62.0\n"
        self.assertEqual(sb.parse_version(nested), (0, 62, 0))
        # 置き場所に改行が入っていても、読むのは最後の行。
        broken = (
            "AppStoreConnect installed at /opt/tools\n"
            "app-store-connect 0.73.2/bin/app-store-connect\n"
            "app-store-connect 0.70.0\n"
        )
        self.assertEqual(sb.parse_version(broken), (0, 70, 0))
        for text in (
            "",
            "\n",
            "unknown",
            "0.73.2",
            "version = 0.62.0\n",
            " app-store-connect 0.73.2",
            "xapp-store-connect 0.73.2",
            "app-store-connect 0.73\n",
            "app-store-connect  0.73.2\n",
            "app-store-connect 0.73.2 \n",
            "app-store-connect 0.73.2\n\n",
            "app-store-connect 0.73.2\nsomething after the version\n",
            "AppStoreConnect installed at /opt/python/3.13.1/bin/app-store-connect\n",
            # 開発版の印が付いた版は、同じ番号の正式版より前。正式版の表記だけを受け取る。
            "app-store-connect 0.70.1.dev\n",
            "app-store-connect 0.73.2.dev\n",
            "app-store-connect 0.73.2rc1\n",
            "app-store-connect 0.73.2.1\n",
        ):
            with self.subTest(text):
                self.assertIsNone(sb.parse_version(text))
        self.assertLess(sb.parse_version("app-store-connect 0.70.0"), sb.MINIMUM_PUBLISHER)
        self.assertGreaterEqual(sb.parse_version("app-store-connect 0.70.1"), sb.MINIMUM_PUBLISHER)
        self.assertGreaterEqual(sb.parse_version("app-store-connect 0.100.0"), sb.MINIMUM_PUBLISHER)

    def test_xcode_version(self):
        self.assertEqual(sb.parse_xcode("Xcode 27.2\nBuild version 27B52\n"), ("Xcode 27.2 (27B52)", 27))
        self.assertEqual(sb.parse_xcode("Xcode 26.0.1\nBuild version 17A400\n")[1], 26)
        self.assertEqual(sb.parse_xcode("Xcode 27\n"), ("Xcode 27", 27))
        with self.assertRaises(sb.ReleaseError):
            sb.parse_xcode("xcode-select: error: tool 'xcodebuild' requires Xcode")

    def test_secrets_are_not_kept_in_logs(self):
        key = "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49\n-----END PRIVATE KEY-----"
        token = "eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJhYmMifQ.c2lnbmF0dXJlLXZhbHVl"
        text = sb.redact(f"before {key} middle {token} after")
        self.assertNotIn("MIGT", text)
        self.assertNotIn("eyJ", text)
        self.assertIn("before", text)
        self.assertIn("after", text)
        self.assertNotIn("MIGT", sb.redact("-----BEGIN EC PRIVATE KEY-----\nMIGTcut-off"))

    def test_sha256(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "a.bin"
            path.write_bytes(b"abc")
            self.assertEqual(sb.sha256(path), hashlib.sha256(b"abc").hexdigest())

    def test_codemagic_workflows_call_the_script_with_matching_purposes(self):
        text = (ROOT / "codemagic.yaml").read_text(encoding="utf-8")
        archive, upload = text.split("\n  testflight:\n")
        self.assertIn("preflight --purpose archive", archive)
        self.assertIn("archive --purpose archive", archive)
        self.assertNotIn("signed_build.py upload", archive)
        self.assertNotIn("integrations:", archive)
        self.assertIn("preflight --purpose upload", upload)
        self.assertIn("archive --purpose upload", upload)
        self.assertIn("signed_build.py upload", upload)
        # 入力は引用符で囲む。囲まないと、並びの中で波括弧が YAML の記号として読まれる。
        for line in text.splitlines():
            if "${{" in line:
                self.assertRegex(line, r'"\$\{\{ inputs\.[a-z_]+ \}\}"\s*$', line)
        self.assertNotIn("triggering:", text)
        self.assertNotIn("publishing:", text)
        # 空の入力は、Codemagic の環境変数として受け付けられない。既定値に空文字を置かない。
        self.assertNotIn('default: ""', text)
        self.assertEqual(text.count('HOOKHACK_EXPECTED_BUNDLE_ID: "${{ inputs.bundle_id }}"'), 2)
        limits = re.findall(r"max_build_duration: (\d+)", text)
        self.assertEqual(limits, [str(sb.WORKFLOW_SECONDS // 60)] * 2)
        self.assertLessEqual(sb.WORKFLOW_SECONDS // 60, 120)
        self.assertGreater(
            sb.WORKFLOW_SECONDS,
            sb.ARCHIVE_SECONDS + sb.EXPORT_SECONDS + sb.PUBLISH_SECONDS + sb.RECORD_MARGIN_SECONDS,
        )
        for option, purpose in (("archive-only", "archive"), ("archive-and-upload", "upload")):
            self.assertEqual(sb.APPROVALS[purpose], option)
            self.assertIn(option, text)


class ExecutableTests(unittest.TestCase):
    def test_reads_cpu_and_platform(self):
        self.assertEqual(sb.macho_target(macho_bytes()), (sb.CPU_ARM64, sb.PLATFORM_IOS))
        self.assertEqual(sb.macho_target(macho_bytes(platform=7)), (sb.CPU_ARM64, 7))
        self.assertEqual(sb.macho_target(macho_bytes(cpu=0x01000007))[0], 0x01000007)

    def test_unreadable_binaries_are_not_accepted(self):
        whole = macho_bytes()
        for data in (b"", b"\xcf\xfa\xed\xfe", whole[:40], macho_bytes(magic=0xCAFEBABE), b"#!/bin/sh\n" + b" " * 64):
            with self.subTest(len(data)):
                self.assertIsNone(sb.macho_target(data))
        # 対象を示すコマンドが無い実行ファイルは、対象を決められない。
        header = struct.pack("<IIIIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 16, 0, 0)
        self.assertEqual(sb.macho_target(header + struct.pack("<II", 0x19, 16) + b"\x00" * 8), (sb.CPU_ARM64, 0))
        broken = struct.pack("<IIIIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 3, 24, 0, 0) + struct.pack("<II", 0x19, 4) + b"\x00" * 40
        self.assertIsNone(sb.macho_target(broken))

    def test_bundle_needs_a_device_binary(self):
        cases = {"simulator": macho_bytes(platform=7), "intel": macho_bytes(cpu=0x01000007), "text": b"hello" * 20}
        with tempfile.TemporaryDirectory() as temp:
            for name, data in cases.items():
                with self.subTest(name):
                    bundle = make_bundle(Path(temp) / f"{name}.app", app_info(), executable=data)
                    problems = sb.bundle_problems(bundle, bundle_id=BUNDLE, extension=False, privacy=PRIVACY, **EXPECTED)
                    self.assertTrue(any("実機向け" in text for text in problems), problems)


class RecordTests(unittest.TestCase):
    def test_registered_app(self):
        one = json.dumps([{"type": "apps", "id": "1", "attributes": {"bundleId": BUNDLE}}], indent=2)
        self.assertTrue(sb.registered_app(one, BUNDLE))
        self.assertTrue(sb.registered_app("Found 1 app\n" + one, BUNDLE))
        self.assertFalse(sb.registered_app(one, BUNDLE + ".widgets"))
        self.assertFalse(sb.registered_app("[]", BUNDLE))
        two = json.dumps([{"attributes": {"bundleId": BUNDLE}}, {"attributes": {"bundleId": BUNDLE}}])
        self.assertFalse(sb.registered_app(two, BUNDLE))
        for text in ("", "not json", "{}", "[1]", '[{"attributes": null}]', "[ERROR] 401"):
            with self.subTest(text):
                self.assertFalse(sb.registered_app(text, BUNDLE))

    def test_read_record(self):
        good = {
            "commit": COMMIT,
            "build": "3",
            "bundleId": BUNDLE,
            "purpose": "upload",
            "run": "",
            "internalOnly": True,
            "ipa": {"file": "a.ipa", "sha256": "ab"},
        }
        self.assertEqual(sb.read_record(json.dumps(good))["file"], "a.ipa")
        self.assertEqual(sb.read_record(json.dumps(good))["run"], "")
        for changes in ({"internalOnly": False}, {"internalOnly": "true"}, {"run": None}, {"purpose": ""}):
            with self.subTest(changes):
                with self.assertRaises(sb.ReleaseError):
                    sb.read_record(json.dumps({**good, **changes}))
        broken = [
            "",
            "[]",
            json.dumps({**good, "build": 3}),
            json.dumps({**good, "commit": ""}),
            json.dumps({**good, "ipa": {"file": "../a.ipa", "sha256": "ab"}}),
            json.dumps({**good, "ipa": {"file": "a.zip", "sha256": "ab"}}),
            json.dumps({key: value for key, value in good.items() if key != "ipa"}),
        ]
        for text in broken:
            with self.subTest(text):
                with self.assertRaises(sb.ReleaseError) as caught:
                    sb.read_record(text)
                self.assertEqual(caught.exception.code, "upload.record")


class UploadTests(unittest.TestCase):
    """送信の道筋を、偽の送信ツールで通す。Apple へは何も送らない。"""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.out = Path(self.temp.name) / "out"
        self.out.mkdir()
        self.package = self.out / "HookHack-0.1.0-3.ipa"
        self.package.write_bytes(b"ipa-bytes")
        self.record = {
            "commit": COMMIT,
            "build": "3",
            "bundleId": BUNDLE,
            "purpose": "upload",
            "internalOnly": True,
            "run": "build-1",
            "ipa": {"file": self.package.name, "sha256": hashlib.sha256(b"ipa-bytes").hexdigest()},
        }
        self.save_record()
        self.started = Path(self.temp.name) / "started.json"
        self.mark_started(time.time() - 600)
        self.env = {
            "HOOKHACK_APPROVAL": "archive-and-upload",
            "HOOKHACK_APPROVED_COMMIT": COMMIT,
            "HOOKHACK_BUILD_NUMBER": "3",
            "HOOKHACK_EXPECTED_BUNDLE_ID": BUNDLE,
            "CM_PULL_REQUEST": "false",
            "CM_BUILD_ID": "build-1",
            "APP_STORE_CONNECT_ISSUER_ID": "issuer",
            "APP_STORE_CONNECT_KEY_IDENTIFIER": "key",
            "APP_STORE_CONNECT_PRIVATE_KEY": "@file:/secret/key.p8",
        }
        self.tool_version = "app-store-connect 0.73.2"
        self.tool_warnings = ""
        self.listing = (0, json.dumps([{"attributes": {"bundleId": BUNDLE}}]))
        self.publish_result = 0
        self.published: list[list[str]] = []
        self.queries: list[list[str]] = []
        self.environments: list = []
        for target, name, value in (
            (sb, "OUT", self.out),
            (sb, "LOGS", self.out / "logs"),
            (sb, "STARTED", self.started),
            (sb, "require_mac", lambda: None),
            (sb, "check_checkout", lambda commit: None),
            (sb, "capture", self.fake_capture),
            (sb, "say", lambda text: None),
            (sb.shutil, "which", lambda name: "/fake/" + name),
            (sb.subprocess, "run", self.fake_publish),
        ):
            patcher = mock.patch.object(target, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def save_record(self):
        (self.out / "verification.json").write_text(json.dumps(self.record), encoding="utf-8")

    def mark_started(self, moment: float, run: str = "build-1"):
        self.started.write_text(json.dumps({"started": moment, "run": run}), encoding="utf-8")

    def fake_capture(self, args, **options):
        self.queries.append(list(args))
        self.environments.append(options.get("env"))
        if "--version" in args:
            return subprocess.CompletedProcess(args, 0, self.tool_version, self.tool_warnings)
        return subprocess.CompletedProcess(args, self.listing[0], self.listing[1], "error text")

    def fake_publish(self, args, **options):
        self.published.append(list(args))
        self.environments.append(options.get("env"))
        if self.publish_result == "timeout":
            raise subprocess.TimeoutExpired(args, 1)
        return subprocess.CompletedProcess(args, self.publish_result, "altool output", "")

    def stopped(self) -> str:
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.upload(self.env)
        return caught.exception.code

    def receipt(self) -> dict:
        return json.loads((self.out / "upload.json").read_text(encoding="utf-8"))

    def assert_nothing_sent(self):
        self.assertEqual(self.published, [])
        self.assertFalse((self.out / "upload.json").exists())

    def test_sends_the_verified_package_once(self):
        sb.upload(self.env)
        self.assertEqual(len(self.published), 1)
        command = self.published[0]
        self.assertEqual(command[:4], ["/fake/app-store-connect", "publish", "--path", str(self.package)])
        self.assertIn("--enable-package-validation", command)
        self.assertEqual(command[command.index("--altool-retries") + 1], "1")
        # 鍵は引数で渡さない。審査への提出やテスターへの配信も頼まない。
        for forbidden in ("--private-key", "--key-id", "--issuer-id", "--testflight", "--beta-group", "--app-store"):
            self.assertNotIn(forbidden, command)
        self.assertNotIn("@file:/secret/key.p8", " ".join(command))
        receipt = self.receipt()
        self.assertEqual((receipt["state"], receipt["exitCode"]), ("uploaded", 0))
        self.assertEqual(receipt["sha256"], self.record["ipa"]["sha256"])
        listing = [query for query in self.queries if "list" in query][0]
        self.assertIn("--strict-match-identifier", listing)
        self.assertEqual(listing[listing.index("--bundle-id-identifier") + 1], BUNDLE)

    def test_failure_is_recorded_as_unknown_and_not_retried(self):
        self.publish_result = 1
        self.assertEqual(self.stopped(), "upload.unknown")
        self.assertEqual(len(self.published), 1)
        self.assertEqual(self.receipt()["state"], "unknown")

    def test_timeout_is_recorded_as_unknown(self):
        self.publish_result = "timeout"
        self.assertEqual(self.stopped(), "upload.unknown")
        self.assertEqual(self.receipt()["state"], "unknown")
        self.assertIsNone(self.receipt()["exitCode"])

    def test_second_run_refuses_while_a_receipt_exists(self):
        sb.upload(self.env)
        self.assertEqual(self.stopped(), "upload.repeat")
        self.assertEqual(len(self.published), 1)

    def test_old_or_unknown_tool_sends_nothing(self):
        for text in ("app-store-connect 0.70.0", "app-store-connect 0.62.0", "no version here"):
            with self.subTest(text):
                self.tool_version = text
                self.assertEqual(self.stopped(), "upload.tool_old")
                self.assert_nothing_sent()

    def test_version_like_text_around_the_tool_is_not_taken_as_its_version(self):
        """置き場所や警告文の数字を版と取り違えると、古いツールが確認をすり抜ける。"""
        where = "AppStoreConnect installed at /opt/python/3.13.1/bin/app-store-connect\n"
        warning = "/lib/python3.13/site-packages/x509.py:1: Warning: removed in cryptography 49.0.0\n"
        for stdout, stderr in (
            (where + "app-store-connect 0.62.0\n", ""),
            (where + "app-store-connect 0.70.0\n", warning),
            (where, warning),
            ("", "app-store-connect 0.73.2\n"),
            # 開発版の印が付いた 0.70.1 は、正式版の 0.70.1 より前。
            (where + "app-store-connect 0.70.1.dev\n", ""),
            # 置き場所に改行が入り、途中の行が版の行のように見える。
            ("AppStoreConnect installed at /opt\napp-store-connect 0.73.2/bin/app-store-connect\napp-store-connect 0.70.0\n", ""),
        ):
            with self.subTest((stdout, stderr)):
                self.tool_version, self.tool_warnings = stdout, stderr
                self.assertEqual(self.stopped(), "upload.tool_old")
                self.assert_nothing_sent()
        self.tool_version, self.tool_warnings = where + "app-store-connect 0.73.2\n", warning
        sb.upload(self.env)
        self.assertEqual(self.receipt()["tool"], "0.73.2")

    def test_stopping_for_the_tool_version_says_why_without_echoing_its_output(self):
        """止まった理由は記録に残す。ツールの出力そのものは出さない（置き場所の文字列が混じる）。"""
        where = "AppStoreConnect installed at /opt/private-name/bin/app-store-connect\n"
        said: list[str] = []
        stops = []
        with mock.patch.object(sb, "say", said.append):
            for output in (where + "app-store-connect 0.70.0\n", where + "unexpected 9.9.9\n", ""):
                self.tool_version = output
                with self.assertRaises(sb.ReleaseError) as caught:
                    sb.upload(self.env)
                stops.append(caught.exception)
        self.assertEqual([error.code for error in stops], ["upload.tool_old"] * 3)
        old, unreadable, empty = (str(error) for error in stops)
        self.assertIn("0.70.0", old)
        self.assertIn("0.70.1", old)
        self.assertNotEqual(old, unreadable)
        self.assertEqual(unreadable, empty)
        for text in said + [old, unreadable]:
            self.assertNotIn("private-name", text)
            self.assertNotIn("9.9.9", text)
        self.assert_nothing_sent()

    def test_unregistered_app_or_failed_authentication_sends_nothing(self):
        registered = json.dumps([{"attributes": {"bundleId": BUNDLE}}])
        other = json.dumps([{"attributes": {"bundleId": "other"}}])
        for listing in ((0, "[]"), (2, ""), (1, registered), (0, "garbage"), (0, other)):
            with self.subTest(listing):
                self.listing = listing
                self.assertEqual(self.stopped(), "upload.app")
                self.assert_nothing_sent()

    def test_changed_package_sends_nothing(self):
        self.package.write_bytes(b"other-bytes")
        self.assertEqual(self.stopped(), "upload.changed")
        self.assert_nothing_sent()
        # 中身が違うと分かっているものについて、Apple へ問い合わせもしない。
        self.assertEqual(self.queries, [])

    def test_record_for_another_commit_or_build_sends_nothing(self):
        for key, value in (("commit", "f" * 40), ("build", "4")):
            with self.subTest(key):
                self.record = {**self.record, key: value}
                self.save_record()
                self.assertEqual(self.stopped(), "upload.mismatch")
                self.assert_nothing_sent()
                self.record = {**self.record, "commit": COMMIT, "build": "3"}

    def test_missing_record_sends_nothing(self):
        (self.out / "verification.json").unlink()
        self.assertEqual(self.stopped(), "upload.unverified")
        self.assert_nothing_sent()

    def test_extra_package_sends_nothing(self):
        (self.out / "Another.ipa").write_bytes(b"x")
        self.assertEqual(self.stopped(), "upload.count")
        self.assert_nothing_sent()

    def test_missing_credentials_send_nothing(self):
        for key in ("APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_KEY_IDENTIFIER", "APP_STORE_CONNECT_PRIVATE_KEY"):
            with self.subTest(key):
                env = dict(self.env)
                del env[key]
                self.env, saved = env, self.env
                self.assertEqual(self.stopped(), "upload.credentials")
                self.assert_nothing_sent()
                self.env = saved

    def test_archive_approval_does_not_allow_sending(self):
        self.env["HOOKHACK_APPROVAL"] = "archive-only"
        self.assertEqual(self.stopped(), "approval")
        self.assert_nothing_sent()
        self.env["HOOKHACK_APPROVAL"] = "not-approved"
        self.assertEqual(self.stopped(), "approval")
        self.assert_nothing_sent()

    def test_publisher_runs_with_a_clean_environment(self):
        """送信ツールは環境変数で動作が変わる。関係のない変数を引き継がせない。"""
        self.env["APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD"] = "true"
        self.env["APP_STORE_CONNECT_ALTOOL_ADDITIONAL_ARGUMENTS"] = "--verbose"
        self.env["PATH"] = "/usr/bin"
        sb.upload(self.env)
        self.assertGreaterEqual(len(self.environments), 3)
        for environment in self.environments:
            self.assertIsNotNone(environment)
            self.assertNotIn("APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD", environment)
            self.assertNotIn("APP_STORE_CONNECT_ALTOOL_ADDITIONAL_ARGUMENTS", environment)
            self.assertNotIn("HOOKHACK_APPROVAL", environment)
            self.assertEqual(environment["APP_STORE_CONNECT_PRIVATE_KEY"], "@file:/secret/key.p8")
            self.assertEqual(environment["PATH"], "/usr/bin")

    def test_record_must_come_from_this_upload_run(self):
        cases = (
            {"purpose": "archive"},
            {"internalOnly": False},
            {"run": "another-build"},
        )
        for changes in cases:
            with self.subTest(changes):
                saved = self.record
                self.record = {**self.record, **changes}
                self.save_record()
                self.assertEqual(self.stopped(), "upload.record")
                self.assert_nothing_sent()
                self.record = saved
        for key in ("purpose", "internalOnly", "run"):
            with self.subTest(key):
                saved = self.record
                self.record = {name: value for name, value in self.record.items() if name != key}
                self.save_record()
                self.assertEqual(self.stopped(), "upload.record")
                self.assert_nothing_sent()
                self.record = saved

    def test_expected_bundle_id_must_match_the_record(self):
        self.env["HOOKHACK_EXPECTED_BUNDLE_ID"] = "jp.example.other"
        self.assertEqual(self.stopped(), "bundle.unexpected")
        self.assert_nothing_sent()
        del self.env["HOOKHACK_EXPECTED_BUNDLE_ID"]
        self.assertEqual(self.stopped(), "bundle.expected")
        self.assert_nothing_sent()

    def test_package_changed_while_checking_is_not_sent(self):
        """問い合わせの間に IPA が入れ替わったら、送らない。"""
        original = self.fake_capture

        def swapping(args, **options):
            if "list" in args:
                self.package.write_bytes(b"swapped")
            return original(args, **options)

        with mock.patch.object(sb, "capture", swapping):
            self.assertEqual(self.stopped(), "upload.changed")
        self.assert_nothing_sent()

    def test_empty_run_id_cannot_reuse_an_old_record(self):
        self.record = {**self.record, "run": ""}
        self.save_record()
        self.mark_started(time.time() - 600, run="")
        self.env["CM_BUILD_ID"] = ""
        self.assertEqual(self.stopped(), "run.missing")
        self.assert_nothing_sent()

    def test_upload_does_not_start_without_enough_time_left(self):
        """ワークフローの上限に先に達すると、送信の結果を記録できない。"""
        limit = sb.WORKFLOW_SECONDS - sb.PUBLISH_SECONDS - sb.RECORD_MARGIN_SECONDS
        self.mark_started(time.time() - limit - 30)
        self.assertEqual(self.stopped(), "upload.late")
        self.assert_nothing_sent()
        self.mark_started(time.time() - limit + 120)
        sb.upload(self.env)
        self.assertEqual(len(self.published), 1)

    def test_upload_needs_the_start_mark_of_this_run(self):
        for write in (lambda: self.started.unlink(), lambda: self.mark_started(time.time(), run="another"),
                      lambda: self.started.write_text("{}", encoding="utf-8"),
                      lambda: self.started.write_text(json.dumps({"started": "now", "run": "build-1"}), encoding="utf-8")):
            with self.subTest():
                self.mark_started(time.time())
                write()
                self.assertEqual(self.stopped(), "upload.unstarted")
                self.assert_nothing_sent()

    def test_key_reference_to_another_variable_is_kept(self):
        self.env["APP_STORE_CONNECT_PRIVATE_KEY"] = "@env:ASC_KEY_PEM"
        self.assertEqual(self.stopped(), "upload.credentials")
        self.assert_nothing_sent()
        self.env["ASC_KEY_PEM"] = "pem-text"
        self.env["APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD"] = "true"
        sb.upload(self.env)
        for environment in self.environments:
            self.assertEqual(environment["ASC_KEY_PEM"], "pem-text")
            self.assertNotIn("APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD", environment)

    def test_key_reference_cannot_smuggle_a_tool_setting(self):
        self.env["APP_STORE_CONNECT_KEY_IDENTIFIER"] = "@env:APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD"
        self.env["APP_STORE_CONNECT_SKIP_PACKAGE_UPLOAD"] = "true"
        self.assertEqual(self.stopped(), "upload.credentials")
        self.assert_nothing_sent()

    def test_tool_output_is_redacted_in_the_log(self):
        token = "eyJhbGciOiJFUzI1NiJ9.eyJpc3MiOiJhYmMifQ.c2lnbmF0dXJlLXZhbHVl"

        def leaky(args, **options):
            self.published.append(list(args))
            return subprocess.CompletedProcess(args, 0, f"token {token}", "")

        with mock.patch.object(sb.subprocess, "run", leaky):
            sb.upload(self.env)
        self.assertNotIn("eyJ", (self.out / "logs" / "upload.log").read_text(encoding="utf-8"))


def settings_from(command) -> dict:
    return dict(item.split("=", 1) for item in command if re.match(r"[A-Z_]+=", item))


def build_products(app: Path, settings: dict, version: str, **changes) -> None:
    """xcodebuild が作るはずの本体と拡張を、渡された指定から組み立てる。"""
    shared = {
        "HookHackAppGroup": settings["HOOKHACK_APP_GROUP"],
        "CFBundleVersion": settings["CURRENT_PROJECT_VERSION"],
        "CFBundleShortVersionString": version,
    }
    shared.update(changes)
    make_bundle(app, app_info(CFBundleIdentifier=settings["HOOKHACK_BUNDLE_ID"], **shared))
    make_bundle(
        app / "PlugIns" / "HookHackWidgets.appex",
        widgets_info(CFBundleIdentifier=settings["HOOKHACK_BUNDLE_ID"] + ".widgets", **shared),
    )


class FlowTests(unittest.TestCase):
    """入口から出口までを、偽の xcodebuild と偽の codesign で通す。

    Mac でしか動かない部分の呼び出し順と、段と段の受け渡しを確かめる。
    """

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.out = root / "out"
        self.version = sb.marketing_version((ROOT / "project.yml").read_text(encoding="utf-8"))
        app_path, widgets_path = root / "app.mobileprovision", root / "widgets.mobileprovision"
        soon = datetime.now() + timedelta(days=200)
        app_path.write_bytes(profile_bytes(ExpirationDate=soon))
        widgets_path.write_bytes(
            profile_bytes(
                UUID=WIDGETS_UUID,
                ExpirationDate=soon,
                rights={"application-identifier": f"{TEAM}.{BUNDLE}.widgets"},
            )
        )
        self.env = {
            "HOOKHACK_APPROVAL": "archive-only",
            "HOOKHACK_APPROVED_COMMIT": COMMIT,
            "HOOKHACK_BUILD_NUMBER": "3",
            "HOOKHACK_EXPECTED_BUNDLE_ID": BUNDLE,
            "HOOKHACK_APP_PROFILE_PATH": str(app_path),
            "HOOKHACK_WIDGETS_PROFILE_PATH": str(widgets_path),
            "CM_BUILD_ID": "build-1",
            "APP_STORE_CONNECT_ISSUER_ID": "issuer",
            "APP_STORE_CONNECT_KEY_IDENTIFIER": "key",
            "APP_STORE_CONNECT_PRIVATE_KEY": "@file:/secret/key.p8",
        }
        self.tool_version = "app-store-connect 0.73.2"
        self.listing = json.dumps([{"attributes": {"bundleId": BUNDLE}}])
        self.commands: list[list[str]] = []
        self.published: list[list[str]] = []
        self.said: list[str] = []
        self.exported = ["HookHack.ipa"]
        self.plist_changes: dict = {}
        self.fact_changes: dict = {}
        self.settings: dict = {}
        for target, name, value in (
            (sb, "WORK", root / "work"),
            (sb, "OUT", self.out),
            (sb, "LOGS", self.out / "logs"),
            (sb, "STARTED", root / "started.json"),
            (sb, "require_mac", lambda: None),
            (sb, "check_checkout", lambda commit: None),
            (sb, "xcode_label", lambda: "Xcode 27.2 (27B52)"),
            (sb, "generate_project", lambda: None),
            (sb, "run_logged", self.fake_run_logged),
            (sb, "capture", self.fake_capture),
            (sb, "codesign_facts", self.fake_facts),
            (sb, "say", self.said.append),
            (sb.shutil, "which", lambda name: "/fake/" + name),
            (sb.subprocess, "run", self.fake_publish),
        ):
            patcher = mock.patch.object(target, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        patcher = mock.patch.dict(sb.os.environ, self.env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def fake_run_logged(self, args, log, *, timeout, code):
        self.commands.append(list(args))
        if args[1] == "archive":
            self.settings = settings_from(args)
            archive = Path(args[args.index("-archivePath") + 1])
            build_products(
                archive / "Products" / "Applications" / "HookHack.app", self.settings, self.version, **self.plist_changes
            )
            return
        self.export_options = plistlib.loads(Path(args[args.index("-exportOptionsPlist") + 1]).read_bytes())
        export = Path(args[args.index("-exportPath") + 1])
        export.mkdir(parents=True)
        for name in self.exported:
            (export / name).write_bytes(b"signed-ipa")

    def fake_capture(self, args, **options):
        self.commands.append(list(args))
        output = ""
        if args[0] == "ditto":
            build_products(Path(args[-1]) / "Payload" / "HookHack.app", self.settings, self.version, **self.plist_changes)
        elif args[0] == "security":
            output = f'  1) {CERT_SHA1} "Apple Distribution: Someone ({TEAM})"\n     1 valid identities found\n'
        elif "--version" in args:
            output = self.tool_version
        elif "list" in args:
            output = self.listing
        return subprocess.CompletedProcess(args, 0, output, "")

    def fake_facts(self, bundle, scratch):
        extension = bundle.name.endswith(".appex")
        value = facts(profile=WIDGETS_UUID if extension else APP_UUID)
        if extension:
            value["entitlements"]["application-identifier"] = f"{TEAM}.{BUNDLE}.widgets"
            del value["entitlements"]["beta-reports-active"]
        value.update(self.fact_changes.get(bundle.name, {}))
        return value

    def fake_publish(self, args, **options):
        self.published.append(list(args))
        return subprocess.CompletedProcess(args, 0, "uploaded", "")

    def stopped(self, action, *arguments) -> str:
        with self.assertRaises(sb.ReleaseError) as caught:
            action(*arguments)
        return caught.exception.code

    def test_rehearsal_checks_what_was_built(self):
        sb.rehearsal()
        self.assertEqual(self.settings["CODE_SIGNING_ALLOWED"], "NO")
        record = json.loads((self.out / "rehearsal.json").read_text(encoding="utf-8"))
        self.assertEqual((record["build"], record["version"]), (sb.REHEARSAL_BUILD, self.version))
        self.assertGreater(record["appBytes"], record["widgetsBytes"])

    def test_rehearsal_stops_on_a_wrong_plist(self):
        self.plist_changes = {"UIDeviceFamily": [1, 2]}
        self.assertEqual(self.stopped(sb.rehearsal), "rehearsal.invalid")
        self.assertFalse((self.out / "rehearsal.json").exists())

    def test_preflight_reads_profiles_and_keychain(self):
        sb.preflight("archive")
        self.assertTrue(any(BUNDLE in text for text in self.said))
        self.assertEqual(self.stopped(sb.preflight, "upload"), "approval")

    def test_preflight_stops_without_profiles(self):
        with mock.patch.dict(sb.os.environ, {"HOOKHACK_APP_PROFILE_PATH": ""}):
            self.assertEqual(self.stopped(sb.preflight, "archive"), "profile.missing")
        with mock.patch.dict(sb.os.environ, {"HOOKHACK_APP_PROFILE_PATH": str(self.out / "nothing")}):
            self.assertEqual(self.stopped(sb.preflight, "archive"), "profile.unreadable")

    def test_archive_writes_a_verified_package(self):
        sb.archive("archive")
        self.assertEqual(self.settings["HOOKHACK_SIGN_STYLE"], "Manual")
        self.assertEqual(self.settings["HOOKHACK_BUNDLE_ID"], BUNDLE)
        self.assertEqual(self.settings["CURRENT_PROJECT_VERSION"], "3")
        self.assertEqual(self.export_options["provisioningProfiles"][BUNDLE + ".widgets"], WIDGETS_UUID)
        record = json.loads((self.out / "verification.json").read_text(encoding="utf-8"))
        package = self.out / record["ipa"]["file"]
        self.assertEqual(package.name, f"HookHack-{self.version}-3.ipa")
        self.assertEqual(record["ipa"]["sha256"], hashlib.sha256(b"signed-ipa").hexdigest())
        self.assertEqual((record["commit"], record["build"], record["bundleId"]), (COMMIT, "3", BUNDLE))
        self.assertIs(record["internalOnly"], True)
        self.assertEqual(self.published, [])
        order = [command[1] for command in self.commands if command[0] == "xcodebuild"]
        self.assertEqual(order, ["archive", "-exportArchive"])

    def test_archive_keeps_nothing_when_the_signature_is_wrong(self):
        self.fact_changes = {"HookHackWidgets.appex": {"team": "ZZZZZ99999"}}
        self.assertEqual(self.stopped(sb.archive, "archive"), "ipa.invalid")
        self.assertEqual(list(self.out.glob("*.ipa")), [])
        self.assertFalse((self.out / "verification.json").exists())
        self.assertTrue(any("HookHackWidgets.appex" in text for text in self.said))

    def test_archive_notices_a_package_rewritten_during_inspection(self):
        original = self.fake_facts

        def rewriting(bundle, scratch):
            for package in sb.WORK.glob("*.ipa"):
                package.write_bytes(b"rewritten")
            return original(bundle, scratch)

        with mock.patch.object(sb, "codesign_facts", rewriting):
            self.assertEqual(self.stopped(sb.archive, "archive"), "ipa.invalid")
        self.assertEqual(list(self.out.glob("*.ipa")), [])
        self.assertFalse((self.out / "verification.json").exists())

    def test_archive_reports_a_package_without_the_app(self):
        original = self.fake_capture

        def empty_package(args, **options):
            if args[0] == "ditto":
                (Path(args[-1]) / "Payload").mkdir(parents=True)
                return subprocess.CompletedProcess(args, 0, "", "")
            return original(args, **options)

        with mock.patch.object(sb, "capture", empty_package):
            self.assertEqual(self.stopped(sb.archive, "archive"), "ipa.invalid")
        self.assertEqual(list(self.out.glob("*.ipa")), [])

    def test_archive_keeps_nothing_when_the_plist_is_wrong(self):
        self.plist_changes = {"MinimumOSVersion": "27.0"}
        self.assertEqual(self.stopped(sb.archive, "archive"), "ipa.invalid")
        self.assertEqual(list(self.out.glob("*.ipa")), [])

    def test_archive_needs_exactly_one_exported_package(self):
        for names in ([], ["HookHack.ipa", "Other.ipa"]):
            with self.subTest(names):
                self.exported = names
                self.assertEqual(self.stopped(sb.archive, "archive"), "export.count")

    def test_archive_refuses_to_overwrite_a_receipt(self):
        self.out.mkdir(parents=True)
        (self.out / "upload.json").write_text("{}", encoding="utf-8")
        self.assertEqual(self.stopped(sb.archive, "archive"), "output.used")
        self.assertEqual([command for command in self.commands if command[0] == "xcodebuild"], [])

    def test_unapproved_run_starts_nothing(self):
        with mock.patch.dict(sb.os.environ, {"HOOKHACK_APPROVAL": "not-approved"}):
            for action, arguments in ((sb.preflight, ("archive",)), (sb.archive, ("archive",)), (sb.upload, ())):
                self.assertEqual(self.stopped(action, *arguments), "approval")
        self.assertEqual(self.commands, [])
        self.assertEqual(self.published, [])

    UPLOAD = {"HOOKHACK_APPROVAL": "archive-and-upload"}

    def xcodebuild_calls(self):
        return [command for command in self.commands if command[0] == "xcodebuild"]

    def test_upload_run_needs_the_expected_bundle_id_to_match_the_profiles(self):
        """プロファイルを取り違えると、別のアプリとして署名して送ることになる。"""
        with mock.patch.dict(sb.os.environ, {**self.UPLOAD, "HOOKHACK_EXPECTED_BUNDLE_ID": ""}):
            self.assertEqual(self.stopped(sb.preflight, "upload"), "bundle.expected")
            self.assertEqual(self.stopped(sb.archive, "upload"), "bundle.expected")
        with mock.patch.dict(sb.os.environ, {**self.UPLOAD, "HOOKHACK_EXPECTED_BUNDLE_ID": "jp.example.other"}):
            self.assertEqual(self.stopped(sb.preflight, "upload"), "bundle.unexpected")
            self.assertEqual(self.stopped(sb.archive, "upload"), "bundle.unexpected")
        self.assertEqual(self.xcodebuild_calls(), [])
        self.assertEqual(self.published, [])

    def test_archive_run_checks_the_expected_bundle_id(self):
        with mock.patch.dict(sb.os.environ, {"HOOKHACK_EXPECTED_BUNDLE_ID": "jp.example.other"}):
            self.assertEqual(self.stopped(sb.archive, "archive"), "bundle.unexpected")
        with mock.patch.dict(sb.os.environ, {"HOOKHACK_EXPECTED_BUNDLE_ID": ""}):
            self.assertEqual(self.stopped(sb.archive, "archive"), "bundle.expected")
        self.assertEqual(self.xcodebuild_calls(), [])
        sb.archive("archive")

    def test_upload_refuses_a_record_from_an_archive_only_run(self):
        sb.archive("archive")
        with mock.patch.dict(sb.os.environ, self.UPLOAD):
            self.assertEqual(self.stopped(sb.upload), "upload.record")
        self.assertEqual(self.published, [])

    def test_upload_preflight_checks_the_publisher_before_archiving(self):
        with mock.patch.dict(sb.os.environ, self.UPLOAD):
            self.tool_version = "app-store-connect 0.70.0"
            self.assertEqual(self.stopped(sb.preflight, "upload"), "upload.tool_old")
            self.tool_version = "app-store-connect 0.73.2"
            self.listing = "[]"
            self.assertEqual(self.stopped(sb.preflight, "upload"), "upload.app")
            self.listing = json.dumps([{"attributes": {"bundleId": BUNDLE}}])
            with mock.patch.dict(sb.os.environ, {"APP_STORE_CONNECT_PRIVATE_KEY": ""}):
                self.assertEqual(self.stopped(sb.preflight, "upload"), "upload.credentials")
            with mock.patch.object(sb.shutil, "which", lambda name: None):
                self.assertEqual(self.stopped(sb.preflight, "upload"), "upload.tool")
            sb.preflight("upload")
        self.assertEqual(self.xcodebuild_calls(), [])

    def test_archive_preflight_reports_the_tool_version(self):
        """送信しない実行でも、記録には読み取った版を出す（警告文の末尾を出さない）。"""
        self.tool_version = (
            "AppStoreConnect installed at /opt/python/3.13.1/bin/app-store-connect\napp-store-connect 0.73.2\n"
        )
        sb.preflight("archive")
        self.assertIn("送信ツール: 0.73.2", self.said)
        self.said.clear()
        self.tool_version = "no version here"
        sb.preflight("archive")
        self.assertIn("送信ツール: 版を読めない", self.said)
        self.assertIn("事前の確認は通った", self.said)

    def test_archive_inspects_the_same_file_it_keeps(self):
        """検査は置き場所の外で行い、通ったファイルそのものを置き場所へ移す。"""
        seen = {}
        original = self.fake_capture

        def watching(args, **options):
            if args[0] == "ditto":
                seen["path"] = Path(args[-2])
                seen["packages"] = list(self.out.glob("*.ipa"))
                seen["bytes"] = seen["path"].read_bytes()
            return original(args, **options)

        with mock.patch.object(sb, "capture", watching):
            sb.archive("archive")
        record = json.loads((self.out / "verification.json").read_text(encoding="utf-8"))
        self.assertEqual(seen["packages"], [])
        self.assertNotEqual(seen["path"].parent, self.out)
        self.assertFalse(seen["path"].exists())
        self.assertEqual((self.out / record["ipa"]["file"]).read_bytes(), seen["bytes"])
        self.assertEqual((record["purpose"], record["run"]), ("archive", "build-1"))

    def test_nothing_is_left_when_inspection_breaks(self):
        """検査の途中で道具が失敗しても、検査していない IPA を成果物の場所に残さない。"""
        original = self.fake_capture

        def failing_ditto(args, **options):
            if args[0] == "ditto":
                raise sb.ReleaseError("tool.failed", "ditto が失敗した")
            return original(args, **options)

        def corrupt_plist(args, **options):
            done = original(args, **options)
            if args[0] == "ditto":
                (Path(args[-1]) / "Payload" / "HookHack.app" / "Info.plist").write_bytes(b"not a plist")
            return done

        with mock.patch.object(sb, "capture", failing_ditto):
            self.assertEqual(self.stopped(sb.archive, "archive"), "tool.failed")
        self.assertEqual(list(self.out.glob("*.ipa")), [])
        with mock.patch.object(sb, "capture", corrupt_plist):
            self.assertEqual(self.stopped(sb.archive, "archive"), "ipa.invalid")
        self.assertEqual(list(self.out.glob("*.ipa")), [])
        self.assertTrue(any("Info.plist を読めない" in text for text in self.said))

    def test_preflight_marks_when_the_run_started(self):
        before = time.time()
        sb.preflight("archive")
        mark = json.loads(sb.STARTED.read_text(encoding="utf-8"))
        self.assertEqual(mark["run"], "build-1")
        self.assertGreaterEqual(mark["started"], before - 1)

    def test_simulator_binary_is_rejected(self):
        original = self.fake_run_logged

        def simulator(args, log, **options):
            original(args, log, **options)
            if args[1] == "archive":
                archive = Path(args[args.index("-archivePath") + 1])
                (archive / "Products" / "Applications" / "HookHack.app" / "HookHack").write_bytes(macho_bytes(platform=7))

        with mock.patch.object(sb, "run_logged", simulator):
            self.assertEqual(self.stopped(sb.rehearsal), "rehearsal.invalid")
        self.assertTrue(any("実機向け" in text for text in self.said))

    def test_archive_then_upload_sends_the_package_that_was_verified(self):
        with mock.patch.dict(sb.os.environ, self.UPLOAD):
            sb.preflight("upload")
            sb.archive("upload")
            sb.upload()
        self.assertEqual(len(self.published), 1)
        sent = Path(self.published[0][self.published[0].index("--path") + 1])
        self.assertEqual(sent.read_bytes(), b"signed-ipa")
        receipt = json.loads((self.out / "upload.json").read_text(encoding="utf-8"))
        self.assertEqual((receipt["state"], receipt["ipa"]), ("uploaded", sent.name))

    def test_upload_after_archive_only_is_refused(self):
        sb.archive("archive")
        self.assertEqual(self.stopped(sb.upload), "approval")
        self.assertEqual(self.published, [])


class ToolTests(unittest.TestCase):
    def test_codesign_facts_uses_one_argument_for_certificates_and_falls_back(self):
        calls: list[list[str]] = []

        def fake_capture(args, **options):
            calls.append(list(args))
            extract = [item for item in args if item.startswith("--extract-certificates=")]
            if extract:
                Path(extract[0].split("=", 1)[1] + "0").write_bytes(CERT)
            if "--verify" in args:
                return subprocess.CompletedProcess(args, 0, "", "valid on disk")
            return subprocess.CompletedProcess(args, 0, "", f"Identifier={BUNDLE}\nTeamIdentifier={TEAM}\n")

        def fake_run(args, **options):
            calls.append(list(args))
            if "--xml" in args:
                return subprocess.CompletedProcess(args, 1, b"", b"unknown option")
            return subprocess.CompletedProcess(args, 0, plistlib.dumps({"get-task-allow": False}), b"")

        with tempfile.TemporaryDirectory() as temp:
            bundle = Path(temp) / "HookHack.app"
            bundle.mkdir()
            (bundle / "embedded.mobileprovision").write_bytes(profile_bytes())
            with mock.patch.object(sb, "capture", fake_capture), mock.patch.object(sb.subprocess, "run", fake_run):
                found = sb.codesign_facts(bundle, Path(temp) / "scratch")
        self.assertEqual(
            found,
            {
                "verified": True,
                "team": TEAM,
                "entitlements": {"get-task-allow": False},
                "certificate": CERT_SHA1,
                "profile": APP_UUID,
            },
        )
        entitlement_calls = [call for call in calls if "--entitlements" in call]
        self.assertEqual(len(entitlement_calls), 2)
        self.assertIn(":-", entitlement_calls[1])
        self.assertTrue(any("--deep" in call and "--strict" in call for call in calls))

    def test_codesign_facts_reports_an_unsigned_bundle(self):
        def fake_capture(args, **options):
            return subprocess.CompletedProcess(args, 1, "", "code object is not signed at all")

        def fake_run(args, **options):
            return subprocess.CompletedProcess(args, 1, b"", b"not signed")

        with tempfile.TemporaryDirectory() as temp:
            bundle = Path(temp) / "HookHack.app"
            bundle.mkdir()
            with mock.patch.object(sb, "capture", fake_capture), mock.patch.object(sb.subprocess, "run", fake_run):
                found = sb.codesign_facts(bundle, Path(temp) / "scratch")
        self.assertEqual(found["verified"], False)
        self.assertEqual((found["team"], found["certificate"], found["profile"], found["entitlements"]), ("", "", "", {}))
        self.assertTrue(sb.signature_problems(found, needs_beta=True, **SIGNED))

    def test_xcodegen_on_path_is_used_only_when_the_version_matches(self):
        def version(text):
            return lambda args, **options: subprocess.CompletedProcess(args, 0, text, "")

        with mock.patch.object(sb.shutil, "which", lambda name: "/opt/xcodegen"):
            with mock.patch.object(sb, "capture", version(f"Version: {sb.XCODEGEN_VERSION}")):
                self.assertEqual(sb.ensure_xcodegen(), "/opt/xcodegen")

    def test_xcodegen_download_is_checked(self):
        calls: list[list[str]] = []

        def fake_capture(args, **options):
            calls.append(list(args))
            if args[0] == "curl":
                Path(args[args.index("-o") + 1]).write_bytes(b"zip-bytes")
            return subprocess.CompletedProcess(args, 0, "Version: 0.0.1", "")

        with tempfile.TemporaryDirectory() as temp:
            patches = (
                mock.patch.object(sb, "WORK", Path(temp)),
                mock.patch.object(sb, "capture", fake_capture),
                mock.patch.object(sb.shutil, "which", lambda name: "/opt/old-xcodegen"),
            )
            for patch in patches:
                patch.start()
            try:
                with self.assertRaises(sb.ReleaseError) as caught:
                    sb.ensure_xcodegen()
                self.assertEqual(caught.exception.code, "xcodegen.checksum")
                self.assertFalse(any(call[0] == "unzip" for call in calls))
                with mock.patch.object(sb, "XCODEGEN_SHA256", hashlib.sha256(b"zip-bytes").hexdigest()):
                    path = sb.ensure_xcodegen()
                self.assertTrue(path.replace("\\", "/").endswith("tools/xcodegen/bin/xcodegen"))
                self.assertTrue(any(call[0] == "unzip" for call in calls))
                self.assertIn(sb.XCODEGEN_URL, [item for call in calls if call[0] == "curl" for item in call])
            finally:
                for patch in patches:
                    patch.stop()

    def test_checkout_must_be_the_approved_clean_commit(self):
        def git(head, status):
            def fake(args, **options):
                return subprocess.CompletedProcess(args, 0, head if "rev-parse" in args else status, "")

            return fake

        with mock.patch.object(sb, "capture", git(COMMIT + "\n", "")):
            sb.check_checkout(COMMIT)
        for head, status, code in (("f" * 40, "", "commit.mismatch"), (COMMIT, " M project.yml\n", "commit.dirty")):
            with mock.patch.object(sb, "capture", git(head, status)):
                with self.assertRaises(sb.ReleaseError) as caught:
                    sb.check_checkout(COMMIT)
                self.assertEqual(caught.exception.code, code)

    def test_capture_reports_failures(self):
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.capture([sys.executable, "-c", "import sys; sys.stderr.write('boom'); sys.exit(2)"])
        self.assertEqual(caught.exception.code, "tool.failed")
        self.assertIn("boom", str(caught.exception))
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.capture(["hookhack-no-such-tool"])
        self.assertEqual(caught.exception.code, "tool.missing")
        with self.assertRaises(sb.ReleaseError) as caught:
            sb.capture([sys.executable, "-c", "import time; time.sleep(5)"], timeout=1)
        self.assertEqual(caught.exception.code, "tool.timeout")
        self.assertEqual(sb.capture([sys.executable, "-c", "import sys; sys.exit(3)"], check=False).returncode, 3)

    def test_run_logged_keeps_the_log_and_shows_errors(self):
        said: list[str] = []
        with tempfile.TemporaryDirectory() as temp, mock.patch.object(sb, "say", said.append):
            log = Path(temp) / "logs" / "a.log"
            sb.run_logged([sys.executable, "-c", "print('fine')"], log, timeout=60, code="x.failed")
            self.assertIn("fine", log.read_text(encoding="utf-8"))
            script = "import sys; print('noise'); print('a.swift:1: error: broken'); sys.exit(65)"
            with self.assertRaises(sb.ReleaseError) as caught:
                sb.run_logged([sys.executable, "-c", script], log, timeout=60, code="x.failed")
            self.assertEqual(caught.exception.code, "x.failed")
            self.assertIn("a.swift:1: error: broken", said)
            self.assertNotIn("noise", said)
            with self.assertRaises(sb.ReleaseError) as caught:
                sb.run_logged([sys.executable, "-c", "import time; time.sleep(5)"], log, timeout=1, code="x.failed")
            self.assertIn("終わらなかった", str(caught.exception))

    def test_xcode_must_be_new_enough(self):
        def xcode(text):
            return lambda args, **options: subprocess.CompletedProcess(args, 0, text, "")

        with mock.patch.object(sb, "capture", xcode("Xcode 27.2\nBuild version 27B52\n")):
            self.assertEqual(sb.xcode_label(), "Xcode 27.2 (27B52)")
        with mock.patch.object(sb, "capture", xcode("Xcode 16.4\nBuild version 16F6\n")):
            with self.assertRaises(sb.ReleaseError) as caught:
                sb.xcode_label()
            self.assertEqual(caught.exception.code, "xcode.old")

    def test_main_turns_a_stop_into_exit_code_1(self):
        with mock.patch.object(sb, "say", lambda text: None), mock.patch.dict(sb.os.environ, {}, clear=True):
            self.assertEqual(sb.main(["preflight", "--purpose", "archive"]), 1)
            self.assertEqual(sb.main(["upload"]), 1)


if __name__ == "__main__":
    unittest.main()
