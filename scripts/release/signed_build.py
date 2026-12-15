#!/usr/bin/env python3
"""署名したビルドを作って検査し、TestFlight へ送る。

チーム、バンドル ID、App Group はリポジトリに置かない。プロビジョニング
プロファイルから読み取り、ビルドのときにだけ使う。手順は docs/testflight.md。

    preflight --purpose archive|upload   承認、コミット、署名の材料を確かめる
    archive   --purpose archive|upload   アーカイブ、書き出し、IPA の検査
    upload                               検査した IPA を1回だけ送る
    rehearsal                            署名なしで同じ道筋を通す（CI 用）
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Mapping, Sequence

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / "build" / "release" / "work"
OUT = ROOT / "build" / "release" / "out"
LOGS = OUT / "logs"
# 実行が始まった時刻の印。WORK と OUT は途中で空にするので、その外に置く。
STARTED = ROOT / "build" / "release" / "started.json"

PROJECT = "HookHack.xcodeproj"
SCHEME = "HookHack"
APP_BUNDLE = "HookHack.app"
WIDGETS_BUNDLE = "HookHackWidgets.appex"
WIDGETS_SUFFIX = ".widgets"
MINIMUM_OS = "26.0"
MINIMUM_XCODE = 26

# .github/workflows/ci.yml と同じ版を使う。食い違いは単体テストが拾う。
XCODEGEN_VERSION = "2.49.1"
XCODEGEN_SHA256 = "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b"
XCODEGEN_URL = (
    "https://github.com/yonaskolb/XcodeGen/releases/download/"
    f"{XCODEGEN_VERSION}/xcodegen.zip"
)

# codemagic-cli-tools は 0.70.1 で、Xcode 27 の altool が成功した送信を失敗と
# 報告される不具合を直した。0.62.0 より前は、失敗を成功と報告することもあった。
MINIMUM_PUBLISHER = (0, 70, 1)

# 各段の制限時間（秒）。ワークフローが先に打ち切られると、送信の結果を記録できない。
# WORKFLOW_SECONDS は codemagic.yaml の max_build_duration と同じ値にする（単体テストが
# 照合する）。送信は、制限時間と記録の余裕を残せるときにだけ始める。
WORKFLOW_SECONDS = 120 * 60
ARCHIVE_SECONDS = 1500
EXPORT_SECONDS = 600
PUBLISH_SECONDS = 900
RECORD_MARGIN_SECONDS = 300

# 実行ファイル（Mach-O）の先頭にある値。
MACHO_MAGIC_64 = 0xFEEDFACF
CPU_ARM64 = 0x0100000C
LC_BUILD_VERSION = 0x32
PLATFORM_IOS = 2  # 実機。シミュレータは 7

PUBLISHER_CREDENTIALS = (
    "APP_STORE_CONNECT_ISSUER_ID",
    "APP_STORE_CONNECT_KEY_IDENTIFIER",
    "APP_STORE_CONNECT_PRIVATE_KEY",
)
# 送信ツールに引き継ぐ環境変数。ツールは APP_STORE_CONNECT_ で始まる変数から既定値を
# 読む（送信を省く、審査へ出す、altool に引数を足す、など）。認証の3つのほかは渡さない。
PUBLISHER_ENVIRONMENT = PUBLISHER_CREDENTIALS + (
    "PATH", "HOME", "TMPDIR", "TMP", "TEMP", "LANG", "LC_ALL", "USER", "LOGNAME", "SHELL",
    "DEVELOPER_DIR", "SDKROOT", "SYSTEM_VERSION_COMPAT", "__CF_USER_TEXT_ENCODING",
)

APPROVALS = {"archive": "archive-only", "upload": "archive-and-upload"}

REHEARSAL_BUNDLE_ID = "com.example.HookHack"
REHEARSAL_APP_GROUP = "group.com.example.HookHack"
# project.yml の既定（1）と違う値にして、外から渡した番号が届くことを確かめる。
REHEARSAL_BUILD = "7"

COMMIT = re.compile(r"[0-9a-f]{40}")
BUILD = re.compile(r"[1-9][0-9]{0,8}")
TEAM = re.compile(r"[A-Z0-9]{10}")
IDENTIFIER = re.compile(r"[A-Za-z0-9][A-Za-z0-9.-]*")
UUID = re.compile(r"[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}")
IDENTITY_LINE = re.compile(r'^\s*\d+\)\s+([0-9A-F]{40})\s+"', re.MULTILINE)
PUBLISHER_VERSION = re.compile(r"app-store-connect ([0-9]+)\.([0-9]+)\.([0-9]+)")
SECRET = re.compile(
    r"-----BEGIN [A-Z ]+-----.*?(-----END [A-Z ]+-----|$)"
    r"|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}",
    re.DOTALL,
)


class ReleaseError(Exception):
    """続けてはいけない状態。code は記録や検索に使う短い名前。"""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code


def stop(code: str, message: str) -> "ReleaseError":
    return ReleaseError(code, message)


def say(text: str) -> None:
    print(text, flush=True)


# ---------------------------------------------------------------- 入力


@dataclass(frozen=True)
class Inputs:
    purpose: str
    commit: str
    build: str
    bundle_id: str  # 人が入力した、本体のバンドル ID
    run: str  # Codemagic の実行の ID。ほかの環境では空（その場合は送れない）


def read_inputs(env: Mapping[str, str], purpose: str) -> Inputs:
    """ビルドを始めるときに人が入れた値を確かめる。"""
    expected = APPROVALS[purpose]
    if env.get("HOOKHACK_APPROVAL", "") != expected:
        raise stop("approval", f"承認の入力が {expected} になっていない")
    commit = env.get("HOOKHACK_APPROVED_COMMIT", "")
    if not COMMIT.fullmatch(commit):
        raise stop("commit.format", "承認したコミットは 40 桁の SHA（小文字）で渡す")
    build = env.get("HOOKHACK_BUILD_NUMBER", "")
    if not BUILD.fullmatch(build):
        raise stop("build.format", "ビルド番号は 1 から 999999999 までの整数で渡す")
    # Codemagic は、プルリクエストでないビルドにも文字列の false を入れる。
    if env.get("CM_PULL_REQUEST", "") not in ("", "false"):
        raise stop("pull_request", "プルリクエストのビルドでは署名しない")
    # 識別子はプロファイルから読むので、プロファイルを取り違えると別のアプリとして
    # 署名される。人が入力した ID と突き合わせる。
    bundle_id = env.get("HOOKHACK_EXPECTED_BUNDLE_ID", "")
    if not IDENTIFIER.fullmatch(bundle_id):
        raise stop("bundle.expected", "本体のバンドル ID が入力されていない、または形が違う")
    # 実行の ID が無いと、前の実行が残した検査の記録と、今の実行の記録を見分けられない。
    run = env.get("CM_BUILD_ID", "")
    if purpose == "upload" and not run:
        raise stop("run.missing", "実行の ID（CM_BUILD_ID）が無い。送信は Codemagic の実行の中でだけ行う")
    return Inputs(purpose, commit, build, bundle_id, run)


# ---------------------------------------------------------------- プロファイル


def embedded_plist(data: bytes) -> dict:
    """署名つきの入れ物（CMS）や codesign の出力から、中の plist を取り出す。"""
    start = data.find(b"<?xml")
    if start < 0:
        start = data.find(b"<plist")
    end = data.find(b"</plist>", start)
    if start < 0 or end < 0:
        raise stop("plist.missing", "plist が見つからない")
    try:
        value = plistlib.loads(data[start : end + len(b"</plist>")])
    except Exception as error:  # plistlib は入力によって別々の例外を出す
        raise stop("plist.format", "plist を読めない") from error
    if not isinstance(value, dict):
        raise stop("plist.format", "plist の中身が辞書ではない")
    return value


@dataclass(frozen=True)
class Profile:
    uuid: str
    name: str
    team: str
    prefix: str  # App ID の接頭辞。古い App ID では、チーム ID と違うことがある
    app_id: str  # 接頭辞がついた application-identifier
    groups: tuple[str, ...]
    expires: datetime
    certificates: tuple[str, ...]  # SHA-1（大文字の 16 進）
    get_task_allow: bool
    beta_reports: bool
    device_bound: bool  # 開発用、Ad Hoc、社内配布のどれか

    @property
    def bundle_id(self) -> str:
        prefix = self.prefix + "."
        return self.app_id[len(prefix) :] if self.app_id.startswith(prefix) else ""


def parse_profile(data: bytes) -> Profile:
    raw = embedded_plist(data)
    rights = raw.get("Entitlements")
    rights = rights if isinstance(rights, dict) else {}
    teams = raw.get("TeamIdentifier")
    team = teams[0] if isinstance(teams, list) and teams else ""
    prefixes = raw.get("ApplicationIdentifierPrefix")
    prefix = prefixes[0] if isinstance(prefixes, list) and prefixes else team
    groups = rights.get("com.apple.security.application-groups")
    expires = raw.get("ExpirationDate")
    certificates = raw.get("DeveloperCertificates")
    return Profile(
        uuid=str(raw.get("UUID", "")),
        name=str(raw.get("Name", "")),
        team=str(team),
        prefix=str(prefix),
        app_id=str(rights.get("application-identifier", "")),
        groups=tuple(str(group) for group in groups) if isinstance(groups, list) else (),
        expires=expires if isinstance(expires, datetime) else datetime.min,
        certificates=tuple(
            hashlib.sha1(item).hexdigest().upper()
            for item in (certificates if isinstance(certificates, list) else [])
            if isinstance(item, bytes)
        ),
        get_task_allow=rights.get("get-task-allow") is True,
        beta_reports=rights.get("beta-reports-active") is True,
        device_bound="ProvisionedDevices" in raw or raw.get("ProvisionsAllDevices") is True,
    )


def profile_problems(profile: Profile, now: datetime) -> list[str]:
    """App Store 用のプロファイルとして使えない点を挙げる。"""
    problems = []
    if not UUID.fullmatch(profile.uuid):
        problems.append("UUID の形が違う")
    if not TEAM.fullmatch(profile.team):
        problems.append("チーム ID の形が違う")
    if not TEAM.fullmatch(profile.prefix):
        problems.append("App ID の接頭辞の形が違う")
    if not IDENTIFIER.fullmatch(profile.bundle_id):
        problems.append("バンドル ID を1つに決められない（ワイルドカード、または接頭辞が違う）")
    if profile.expires <= now + timedelta(days=1):
        problems.append("期限が切れている、または1日以内に切れる")
    if profile.device_bound:
        problems.append("端末を限定するプロファイルで、App Store 用ではない")
    if profile.get_task_allow:
        problems.append("get-task-allow が true（開発用）")
    if not profile.beta_reports:
        problems.append("beta-reports-active が無く、TestFlight に出せない")
    if len(profile.groups) != 1 or not re.fullmatch(r"group\.[A-Za-z0-9.-]+", profile.groups[0]):
        problems.append("App Group がちょうど1つになっていない")
    if not profile.certificates:
        problems.append("証明書が入っていない")
    return problems


def pair_problems(app: Profile, widgets: Profile) -> list[str]:
    """本体用と拡張用の組み合わせとしておかしい点を挙げる。"""
    problems = []
    if app.team != widgets.team:
        problems.append("本体と拡張でチームが違う")
    if app.prefix != widgets.prefix:
        problems.append("本体と拡張で App ID の接頭辞が違う")
    if widgets.bundle_id != app.bundle_id + WIDGETS_SUFFIX:
        problems.append(f"拡張のバンドル ID が、本体の ID に {WIDGETS_SUFFIX} を足したものになっていない")
    if app.groups != widgets.groups:
        problems.append("本体と拡張で App Group が違う")
    if app.uuid == widgets.uuid:
        problems.append("本体と拡張に同じプロファイルが渡されている")
    if not set(app.certificates) & set(widgets.certificates):
        problems.append("本体と拡張のプロファイルに、共通の証明書が無い")
    return problems


@dataclass(frozen=True)
class Signing:
    team: str
    prefix: str
    bundle_id: str
    app_group: str
    app_profile: str  # UUID
    widgets_profile: str  # UUID
    certificate: str  # SHA-1

    @property
    def widgets_bundle_id(self) -> str:
        return self.bundle_id + WIDGETS_SUFFIX

    @property
    def app_id(self) -> str:
        return f"{self.prefix}.{self.bundle_id}"

    @property
    def widgets_app_id(self) -> str:
        return f"{self.prefix}.{self.widgets_bundle_id}"


def parse_identities(text: str) -> set[str]:
    """`security find-identity -v -p codesigning` の出力から SHA-1 を拾う。"""
    return set(IDENTITY_LINE.findall(text))


def plan_signing(app: Profile, widgets: Profile, identities: set[str], now: datetime) -> Signing:
    problems = [f"本体用: {text}" for text in profile_problems(app, now)]
    problems += [f"拡張用: {text}" for text in profile_problems(widgets, now)]
    problems += pair_problems(app, widgets)
    if problems:
        raise stop("profile.invalid", " / ".join(problems))
    usable = sorted(set(app.certificates) & set(widgets.certificates) & identities)
    if not usable:
        raise stop("identity.missing", "プロファイルの証明書と一致する署名 ID が、キーチェーンに無い")
    if len(usable) > 1:
        raise stop("identity.ambiguous", "プロファイルの証明書と一致する署名 ID が、キーチェーンに複数ある")
    return Signing(
        team=app.team,
        prefix=app.prefix,
        bundle_id=app.bundle_id,
        app_group=app.groups[0],
        app_profile=app.uuid,
        widgets_profile=widgets.uuid,
        certificate=usable[0],
    )


# ---------------------------------------------------------------- コマンドの組み立て


def signed_settings(signing: Signing, build: str) -> dict[str, str]:
    """署名の指定は HOOKHACK_ で始まる変数だけで渡す。

    project.yml が、この変数を本体と拡張のターゲットにだけ結びつけている。
    CODE_SIGN_IDENTITY などを直接渡すと、Swift パッケージのターゲットにも及ぶ。
    """
    return {
        "HOOKHACK_SIGN_STYLE": "Manual",
        "HOOKHACK_TEAM": signing.team,
        "HOOKHACK_SIGN_IDENTITY": signing.certificate,
        "HOOKHACK_APP_PROFILE": signing.app_profile,
        "HOOKHACK_WIDGETS_PROFILE": signing.widgets_profile,
        "HOOKHACK_BUNDLE_ID": signing.bundle_id,
        "HOOKHACK_APP_GROUP": signing.app_group,
        "CURRENT_PROJECT_VERSION": build,
    }


def rehearsal_settings() -> dict[str, str]:
    return {
        "CODE_SIGNING_ALLOWED": "NO",
        "HOOKHACK_BUNDLE_ID": REHEARSAL_BUNDLE_ID,
        "HOOKHACK_APP_GROUP": REHEARSAL_APP_GROUP,
        "CURRENT_PROJECT_VERSION": REHEARSAL_BUILD,
    }


def archive_command(archive: Path, derived: Path, settings: Mapping[str, str]) -> list[str]:
    return [
        "xcodebuild",
        "archive",
        "-project",
        PROJECT,
        "-scheme",
        SCHEME,
        "-configuration",
        "Release",
        "-destination",
        "generic/platform=iOS",
        "-archivePath",
        str(archive),
        "-derivedDataPath",
        str(derived),
        *[f"{key}={value}" for key, value in settings.items()],
    ]


def export_options(signing: Signing) -> dict:
    return {
        "method": "app-store-connect",
        "destination": "export",
        "signingStyle": "manual",
        "teamID": signing.team,
        "signingCertificate": signing.certificate,
        "provisioningProfiles": {
            signing.bundle_id: signing.app_profile,
            signing.widgets_bundle_id: signing.widgets_profile,
        },
        # 社内テスト専用。このビルドは外部テストにも App Store にも出せない。
        "testFlightInternalTestingOnly": True,
        "manageAppVersionAndBuildNumber": False,
    }


# ---------------------------------------------------------------- 検査（計算だけ）


def marketing_version(project_yml: str) -> str:
    found = re.search(r'^\s*MARKETING_VERSION:\s*"([0-9]+(\.[0-9]+){0,2})"\s*$', project_yml, re.MULTILINE)
    if not found:
        raise stop("version.missing", "project.yml から版（MARKETING_VERSION）を読めない")
    return found.group(1)


def info_problems(
    info: Mapping[str, object],
    *,
    bundle_id: str,
    version: str,
    build: str,
    group: str,
    extension: bool,
) -> list[str]:
    """Info.plist の中身が、配るつもりの値と合っているかを見る。"""
    problems = []
    expected = {
        "CFBundleIdentifier": bundle_id,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "MinimumOSVersion": MINIMUM_OS,
        "UIDeviceFamily": [1],
        # シミュレータ向けのビルドも arm64 なので、対象の種類はここで見分ける。
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "HookHackAppGroup": group,
    }
    for key, value in expected.items():
        if info.get(key) != value:
            problems.append(f"{key} が {value!r} になっていない（実際は {info.get(key)!r}）")
    if extension:
        extension_info = info.get("NSExtension")
        point = extension_info.get("NSExtensionPointIdentifier") if isinstance(extension_info, dict) else None
        if point != "com.apple.widgetkit-extension":
            problems.append("ウィジェット拡張の種類（NSExtensionPointIdentifier）が違う")
    else:
        if info.get("ITSAppUsesNonExemptEncryption") is not False:
            problems.append("ITSAppUsesNonExemptEncryption が false になっていない")
        if info.get("NSSupportsLiveActivities") is not True:
            problems.append("NSSupportsLiveActivities が true になっていない")
        icons = info.get("CFBundleIcons")
        primary = icons.get("CFBundlePrimaryIcon") if isinstance(icons, dict) else None
        if not (isinstance(primary, dict) and primary.get("CFBundleIconName")):
            problems.append("アイコンの名前（CFBundleIconName）が入っていない")
    return problems


def macho_target(data: bytes) -> tuple[int, int] | None:
    """実行ファイルの先頭から、CPU の種類と対象の種類を読む。読めなければ None。

    対象を示すコマンドが見つからないときは、対象を 0 として返す。
    """
    if len(data) < 32:
        return None
    magic, cpu, _, _, count, size = struct.unpack_from("<IIIIII", data, 0)
    if magic != MACHO_MAGIC_64:
        return None
    offset, end = 32, min(len(data), 32 + size)
    for _ in range(count):
        if offset + 8 > end:
            return None
        command, length = struct.unpack_from("<II", data, offset)
        if length < 8:
            return None
        if command == LC_BUILD_VERSION:
            if offset + 12 > end:
                return None
            return cpu, struct.unpack_from("<I", data, offset + 8)[0]
        offset += length
    return cpu, 0


def privacy_declaration(data: bytes) -> dict:
    """リポジトリにある必須理由 API の申告を読む。空の申告は受け付けない。"""
    try:
        declared = plistlib.loads(data)
    except Exception as error:
        raise stop("privacy.source", "Shared/PrivacyInfo.xcprivacy を読めない") from error
    def written(value: object) -> bool:
        return isinstance(value, str) and bool(value.strip())

    def complete(item: object) -> bool:
        if not isinstance(item, dict) or not written(item.get("NSPrivacyAccessedAPIType")):
            return False
        reasons = item.get("NSPrivacyAccessedAPITypeReasons")
        return isinstance(reasons, list) and bool(reasons) and all(written(reason) for reason in reasons)

    types = declared.get("NSPrivacyAccessedAPITypes") if isinstance(declared, dict) else None
    filled = isinstance(types, list) and bool(types) and all(complete(item) for item in types)
    if not filled:
        raise stop("privacy.source", "Shared/PrivacyInfo.xcprivacy に、使う API と理由が書かれていない")
    return declared


def bundle_problems(bundle: Path, *, privacy: Mapping[str, object], **expected) -> list[str]:
    """.app や .appex の中にあるはずのファイルと Info.plist を見る。"""
    label = bundle.name
    info_path = bundle / "Info.plist"
    if not info_path.is_file():
        return [f"{label}: Info.plist が無い"]
    try:
        with info_path.open("rb") as handle:
            info = plistlib.load(handle)
    except Exception:
        info = None
    if not isinstance(info, dict):
        return [f"{label}: Info.plist を読めない"]
    problems = [f"{label}: {text}" for text in info_problems(info, **expected)]
    executable = info.get("CFBundleExecutable")
    binary = bundle / executable if isinstance(executable, str) and executable else None
    if binary is None or not binary.is_file():
        problems.append(f"{label}: 実行ファイルが無い")
    else:
        # Info.plist の値と別に、実行ファイルそのものが実機向けの arm64 であることを見る。
        with binary.open("rb") as handle:
            target = macho_target(handle.read(1 << 20))
        if target != (CPU_ARM64, PLATFORM_IOS):
            problems.append(f"{label}: 実行ファイルが、iPhone の実機向け（arm64）になっていない")
    shipped = bundle / "PrivacyInfo.xcprivacy"
    if not shipped.is_file():
        problems.append(f"{label}: PrivacyInfo.xcprivacy が無い")
    else:
        try:
            with shipped.open("rb") as handle:
                same = plistlib.load(handle) == privacy
        except Exception:
            same = False
        if not same:
            problems.append(f"{label}: PrivacyInfo.xcprivacy が、リポジトリの申告と違う")
    return problems


def signature_problems(
    facts: Mapping[str, object],
    *,
    team: str,
    app_id: str,
    group: str,
    certificate: str,
    profile: str,
    needs_beta: bool,
) -> list[str]:
    """codesign から読み取った内容が、配るつもりの署名と合っているかを見る。"""
    problems = []
    if facts.get("verified") is not True:
        problems.append("署名の検証に失敗した")
    if facts.get("team") != team:
        problems.append("署名のチームが違う")
    if facts.get("certificate") != certificate:
        problems.append("署名に使われた証明書が違う")
    if facts.get("profile") != profile:
        problems.append("埋め込まれたプロファイルが違う")
    rights = facts.get("entitlements")
    if not isinstance(rights, dict) or not rights:
        return problems + ["署名に権限が入っていない"]
    if rights.get("application-identifier") != app_id:
        problems.append("application-identifier が違う")
    if rights.get("com.apple.developer.team-identifier") != team:
        problems.append("権限のチーム（com.apple.developer.team-identifier）が違う")
    if rights.get("get-task-allow") is True:
        problems.append("get-task-allow が true（開発用の署名）")
    if needs_beta and rights.get("beta-reports-active") is not True:
        problems.append("beta-reports-active が無く、TestFlight に出せない")
    if rights.get("com.apple.security.application-groups") != [group]:
        problems.append("App Group の権限が違う")
    return problems


def parse_version(text: str) -> tuple[int, int, int] | None:
    """`app-store-connect --version` の標準出力から、ツールの版を取る。

    出力は2行で、1行目はツールの置き場所、2行目が「app-store-connect 0.73.2」。
    読むのは最後の行だけで、行の全体がこの形のときに限る。置き場所に入る数字
    （python の版など）を、ツールの版と取り違えない。開発版の印が付いた版
    （0.70.1.dev）は同じ番号の正式版より前なので、版として受け取らない。
    """
    lines = text.splitlines()
    found = PUBLISHER_VERSION.fullmatch(lines[-1]) if lines else None
    return (int(found.group(1)), int(found.group(2)), int(found.group(3))) if found else None


def dotted(version: Sequence[int]) -> str:
    return ".".join(str(part) for part in version)


def parse_xcode(text: str) -> tuple[str, int]:
    """`xcodebuild -version` の出力から、記録用の文字列とメジャー番号を取る。"""
    found = re.search(r"^Xcode (\d+)(\.\d+)*", text, re.MULTILINE)
    if not found:
        raise stop("xcode.unknown", "Xcode の版を読めない")
    build = re.search(r"^Build version (\S+)", text, re.MULTILINE)
    label = found.group(0) + (f" ({build.group(1)})" if build else "")
    return label, int(found.group(1))


def registered_app(output: str, bundle_id: str) -> bool:
    """`app-store-connect apps list --json` の出力に、このバンドル ID のアプリがちょうど1つあるか。"""
    lines = output.splitlines()
    starts = [0] + [index for index, line in enumerate(lines) if line.startswith("[")]
    for start in starts:
        try:
            apps = json.loads("\n".join(lines[start:]))
        except ValueError:
            continue
        if not isinstance(apps, list) or len(apps) != 1 or not isinstance(apps[0], dict):
            return False
        attributes = apps[0].get("attributes")
        return isinstance(attributes, dict) and attributes.get("bundleId") == bundle_id
    return False


def read_record(text: str) -> dict:
    """検査の記録（verification.json）から、送信に使う値だけを取り出す。"""
    try:
        record = json.loads(text)
        values = {
            "commit": record["commit"],
            "build": record["build"],
            "bundleId": record["bundleId"],
            "purpose": record["purpose"],
            "file": record["ipa"]["file"],
            "sha256": record["ipa"]["sha256"],
        }
        run = record["run"]
        internal_only = record["internalOnly"]
    except (ValueError, KeyError, TypeError) as error:
        raise stop("upload.record", "検査の記録を読めない") from error
    if not all(isinstance(value, str) and value for value in values.values()) or not isinstance(run, str):
        raise stop("upload.record", "検査の記録に空の値がある")
    if Path(values["file"]).name != values["file"] or not values["file"].endswith(".ipa"):
        raise stop("upload.record", "検査の記録にある IPA の名前がおかしい")
    if internal_only is not True:
        raise stop("upload.record", "検査の記録が、社内テスト専用の書き出しになっていない")
    values["run"] = run
    return values


def redact(text: str) -> str:
    """鍵の本文やトークンが、道具の出力に混じっても記録に残さない。"""
    return SECRET.sub("<伏せた>", text)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


# ---------------------------------------------------------------- 外の道具を呼ぶ


def capture(
    args: Sequence[str],
    *,
    timeout: int = 120,
    check: bool = True,
    env: Mapping[str, str] | None = None,
) -> subprocess.CompletedProcess:
    try:
        done = subprocess.run(
            list(args), cwd=ROOT, capture_output=True, text=True, errors="replace", timeout=timeout,
            env=None if env is None else dict(env),
        )
    except FileNotFoundError as error:
        raise stop("tool.missing", f"{args[0]} が見つからない") from error
    except subprocess.TimeoutExpired as error:
        raise stop("tool.timeout", f"{args[0]} が {timeout} 秒で終わらなかった") from error
    if check and done.returncode != 0:
        tail = redact((done.stderr or done.stdout).strip())[-600:]
        raise stop("tool.failed", f"{' '.join(args[:2])} が失敗した: {tail}")
    return done


def run_logged(args: Sequence[str], log: Path, *, timeout: int, code: str) -> None:
    """長い出力は記録ファイルへ流し、失敗したときだけ要点を画面に出す。"""
    log.parent.mkdir(parents=True, exist_ok=True)
    say(f"実行: {args[0]} {args[1]}（記録は {log.name}）")
    timed_out = False
    with log.open("w", encoding="utf-8", errors="replace") as handle:
        try:
            done = subprocess.run(
                list(args), cwd=ROOT, stdout=handle, stderr=subprocess.STDOUT, timeout=timeout
            )
        except subprocess.TimeoutExpired:
            timed_out = True
    if not timed_out and done.returncode == 0:
        return
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines()
    errors = list(dict.fromkeys(line for line in lines if "error:" in line))[:40]
    for line in errors or lines[-40:]:
        say(redact(line))
    raise stop(code, f"{args[0]} {args[1]} が" + (f" {timeout} 秒で終わらなかった" if timed_out else "失敗した"))


def require_mac() -> None:
    if sys.platform != "darwin":
        raise stop("platform", "macOS で動かす")


def check_checkout(commit: str) -> None:
    head = capture(["git", "rev-parse", "HEAD"]).stdout.strip()
    if head != commit:
        raise stop("commit.mismatch", f"取り出したコミット {head[:12]} が、承認したコミットと違う")
    if capture(["git", "status", "--porcelain"]).stdout.strip():
        raise stop("commit.dirty", "作業ツリーに変更がある")


def xcode_label() -> str:
    label, major = parse_xcode(capture(["xcodebuild", "-version"]).stdout)
    if major < MINIMUM_XCODE:
        raise stop("xcode.old", f"{label} は古い。Xcode {MINIMUM_XCODE} 以上で動かす")
    return label


def load_profile(env: Mapping[str, str], key: str) -> Profile:
    raw = env.get(key, "")
    if not raw:
        raise stop("profile.missing", f"{key} が渡されていない")
    try:
        data = Path(raw).read_bytes()
    except OSError as error:
        raise stop("profile.unreadable", f"{key} が指すファイルを読めない") from error
    return parse_profile(data)


def prepare_signing(env: Mapping[str, str], inputs: Inputs) -> Signing:
    app = load_profile(env, "HOOKHACK_APP_PROFILE_PATH")
    widgets = load_profile(env, "HOOKHACK_WIDGETS_PROFILE_PATH")
    identities = parse_identities(capture(["security", "find-identity", "-v", "-p", "codesigning"]).stdout)
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    signing = plan_signing(app, widgets, identities, now)
    if inputs.bundle_id and signing.bundle_id != inputs.bundle_id:
        raise stop("bundle.unexpected", "プロファイルのバンドル ID が、入力されたものと違う")
    say(f"プロファイル: 本体 {app.uuid}（期限 {app.expires:%Y-%m-%d}）、拡張 {widgets.uuid}（期限 {widgets.expires:%Y-%m-%d}）")
    say(f"識別子: {signing.bundle_id} / {signing.widgets_bundle_id} / {signing.app_group}")
    return signing


def publisher_environment(env: Mapping[str, str]) -> dict[str, str]:
    for key in PUBLISHER_CREDENTIALS:
        if not env.get(key):
            raise stop("upload.credentials", f"{key} が渡されていない")
    clean = {key: env[key] for key in PUBLISHER_ENVIRONMENT if key in env}
    # ツールは「@env:名前」という形の参照を受け付ける。参照先の変数も渡す（中身は読まない）。
    # ツールの動作を変える変数を、参照のふりをして持ち込ませない。
    for key in PUBLISHER_CREDENTIALS:
        if env[key].startswith("@env:"):
            name = env[key][len("@env:") :]
            if name.startswith("APP_STORE_CONNECT_") or not env.get(name):
                raise stop("upload.credentials", f"{key} が指す変数を渡せない")
            clean[name] = env[name]
    clean.update(CI="true", TERM="dumb", NO_COLOR="1")
    return clean


def check_publisher(env: Mapping[str, str], bundle_id: str) -> tuple[str, str, dict[str, str]]:
    """送信ツールの版、認証、アプリの登録を確かめる。Apple には何も書き込まない。

    返すのは、ツールの場所、版、ツールへ渡す環境変数。鍵は読まない。ツールが
    環境変数から自分で読む。
    """
    publisher = shutil.which("app-store-connect")
    if not publisher:
        raise stop("upload.tool", "送信ツール（app-store-connect）が無い")
    clean = publisher_environment(env)
    # 版は標準出力に出る。標準エラーには毎回、関係のない警告文が出る。
    # 止まるときも、ツールの出力そのものは記録に出さない（置き場所の文字列が混じる）。
    version = parse_version(capture([publisher, "--version"], check=False, env=clean).stdout)
    if version is None:
        raise stop(
            "upload.tool_old",
            "送信ツールの版を読めない。標準出力の最後の行が「app-store-connect 数字.数字.数字」の形と違う",
        )
    if version < MINIMUM_PUBLISHER:
        raise stop(
            "upload.tool_old",
            f"送信ツールが古い（{dotted(version)}）。{dotted(MINIMUM_PUBLISHER)} 以上が要る",
        )
    listed = capture(
        [publisher, "apps", "list", "--bundle-id-identifier", bundle_id,
         "--strict-match-identifier", "--json", "--no-color"],
        timeout=180,
        check=False,
        env=clean,
    )
    if listed.returncode != 0 or not registered_app(listed.stdout, bundle_id):
        say(redact((listed.stderr or listed.stdout).strip())[-600:])
        raise stop("upload.app", "認証に失敗したか、このバンドル ID のアプリが App Store Connect に無い")
    return publisher, dotted(version), clean


def ensure_xcodegen() -> str:
    """決めた版の XcodeGen を返す。無ければ、内容を確かめて取得する。"""
    found = shutil.which("xcodegen")
    if found and XCODEGEN_VERSION in capture([found, "--version"], check=False).stdout:
        return found
    tools = WORK / "tools"
    tools.mkdir(parents=True, exist_ok=True)
    archive = tools / "xcodegen.zip"
    # Python の HTTPS は、Mac の入れ方によって証明書の確認に失敗する。curl に任せる。
    capture(["curl", "-fsSL", "--retry", "3", "-o", str(archive), XCODEGEN_URL], timeout=300)
    if sha256(archive) != XCODEGEN_SHA256:
        raise stop("xcodegen.checksum", "取得した XcodeGen の内容が、決めた版と違う")
    capture(["unzip", "-q", "-o", str(archive), "-d", str(tools)])
    return str(tools / "xcodegen" / "bin" / "xcodegen")


def generate_project() -> None:
    capture([ensure_xcodegen(), "generate"], timeout=300)


def reset_outputs() -> None:
    # 送った記録は、あとから何を送ったかを確かめる唯一の手掛かりなので、上書きしない。
    if (OUT / "upload.json").exists():
        raise stop("output.used", "前の送信の記録が残っている。新しい環境で始める")
    for folder in (WORK, OUT):
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir(parents=True)


def embedded_profile_uuid(bundle: Path) -> str:
    path = bundle / "embedded.mobileprovision"
    return parse_profile(path.read_bytes()).uuid if path.is_file() else ""


def codesign_facts(bundle: Path, scratch: Path) -> dict:
    """codesign に、署名の検証結果・チーム・権限・証明書を訊く。"""
    scratch.mkdir(parents=True, exist_ok=True)
    verify = capture(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(bundle)], check=False)
    details = capture(["codesign", "-d", "--verbose=2", str(bundle)], check=False)
    team = re.search(r"^TeamIdentifier=(\S+)$", details.stderr + details.stdout, re.MULTILINE)
    rights: dict = {}
    for form in (["--entitlements", "-", "--xml"], ["--entitlements", ":-"]):
        answer = subprocess.run(["codesign", "-d", *form, str(bundle)], cwd=ROOT, capture_output=True)
        try:
            rights = embedded_plist(answer.stdout)
            break
        except ReleaseError:
            continue
    # 接頭辞と値は1つの引数にする。分けると codesign が受け取らない。
    prefix = scratch / (bundle.name + ".cert")
    capture(["codesign", "-d", f"--extract-certificates={prefix}", str(bundle)], check=False)
    leaf = Path(str(prefix) + "0")
    return {
        "verified": verify.returncode == 0,
        "team": team.group(1) if team else "",
        "entitlements": rights,
        "certificate": hashlib.sha1(leaf.read_bytes()).hexdigest().upper() if leaf.is_file() else "",
        "profile": embedded_profile_uuid(bundle),
    }


def folder_bytes(folder: Path) -> int:
    return sum(path.stat().st_size for path in folder.rglob("*") if path.is_file())


def inspect_bundles(app: Path, *, bundle_id: str, version: str, build: str, group: str) -> list[str]:
    widgets = app / "PlugIns" / WIDGETS_BUNDLE
    if not app.is_dir() or not widgets.is_dir():
        return ["本体または拡張が、あるはずの場所に無い"]
    privacy = privacy_declaration((ROOT / "Shared" / "PrivacyInfo.xcprivacy").read_bytes())
    shared = dict(version=version, build=build, group=group, privacy=privacy)
    problems = bundle_problems(app, bundle_id=bundle_id, extension=False, **shared)
    problems += bundle_problems(widgets, bundle_id=bundle_id + WIDGETS_SUFFIX, extension=True, **shared)
    extras = sorted(path.name for path in (app / "PlugIns").iterdir() if path.name != WIDGETS_BUNDLE)
    if extras:
        problems.append(f"知らない拡張が入っている: {', '.join(extras)}")
    return problems


def mark_started(run: str) -> None:
    STARTED.parent.mkdir(parents=True, exist_ok=True)
    write_json(STARTED, {"started": time.time(), "run": run})


def seconds_since_start(run: str) -> float:
    """この実行の preflight が残した印から、経過した秒数を出す。"""
    try:
        mark = json.loads(STARTED.read_text(encoding="utf-8"))
        started, marked_run = mark["started"], mark["run"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise stop("upload.unstarted", "実行が始まった時刻の印が無い。preflight から始める") from error
    if isinstance(started, bool) or not isinstance(started, (int, float)) or marked_run != run:
        raise stop("upload.unstarted", "実行が始まった時刻の印が、この実行のものではない")
    return time.time() - started


def write_json(path: Path, value: dict) -> None:
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


# ---------------------------------------------------------------- 入口


def preflight(purpose: str) -> None:
    inputs = read_inputs(os.environ, purpose)
    require_mac()
    mark_started(inputs.run)
    check_checkout(inputs.commit)
    say(f"コミット: {inputs.commit} / ビルド番号: {inputs.build} / {xcode_label()}")
    signing = prepare_signing(os.environ, inputs)
    if purpose == "upload":
        # 送れない状態なら、数分かかるアーカイブの前に止める。
        _, version, _ = check_publisher(os.environ, signing.bundle_id)
        say(f"送信ツール: {version}。認証が通り、アプリは登録済み")
    else:
        publisher = shutil.which("app-store-connect")
        if publisher:
            found = parse_version(capture([publisher, "--version"], check=False).stdout)
            say("送信ツール: " + (dotted(found) if found else "版を読めない"))
    say("事前の確認は通った")


def archive(purpose: str) -> None:
    inputs = read_inputs(os.environ, purpose)
    require_mac()
    check_checkout(inputs.commit)
    xcode = xcode_label()
    signing = prepare_signing(os.environ, inputs)
    version = marketing_version((ROOT / "project.yml").read_text(encoding="utf-8"))
    reset_outputs()
    generate_project()

    archive_path = WORK / "HookHack.xcarchive"
    command = archive_command(archive_path, WORK / "DerivedData", signed_settings(signing, inputs.build))
    run_logged(command, LOGS / "archive.log", timeout=ARCHIVE_SECONDS, code="archive.failed")

    options = WORK / "ExportOptions.plist"
    with options.open("wb") as handle:
        plistlib.dump(export_options(signing), handle)
    export = WORK / "export"
    run_logged(
        ["xcodebuild", "-exportArchive", "-archivePath", str(archive_path), "-exportPath", str(export),
         "-exportOptionsPlist", str(options)],
        LOGS / "export.log",
        timeout=EXPORT_SECONDS,
        code="export.failed",
    )
    packages = sorted(export.glob("*.ipa"))
    if len(packages) != 1:
        raise stop("export.count", f"書き出された IPA が {len(packages)} 個ある")

    # 検査は成果物の置き場所（OUT）の外で行う。途中で止まっても、検査していない IPA が
    # 成果物として残らない。通ったら、検査したファイルそのものを置き場所へ移す。
    staged = WORK / "checking.ipa"
    shutil.copy2(packages[0], staged)
    digest = sha256(staged)
    unpacked = WORK / "unpacked"
    capture(["ditto", "-x", "-k", str(staged), str(unpacked)], timeout=300)
    apps = sorted((unpacked / "Payload").glob("*.app"))
    if len(apps) != 1 or apps[0].name != APP_BUNDLE:
        problems = ["IPA の中に本体がちょうど1つ入っていない"]
    else:
        app = apps[0]
        widgets = app / "PlugIns" / WIDGETS_BUNDLE
        problems = inspect_bundles(
            app, bundle_id=signing.bundle_id, version=version, build=inputs.build, group=signing.app_group
        )
    if not problems:
        targets = (
            (app, signing.app_id, signing.app_profile, True),
            # 拡張に beta-reports-active が入るかは Xcode しだいなので、本体だけで見る。
            (widgets, signing.widgets_app_id, signing.widgets_profile, False),
        )
        for bundle, app_id, profile, needs_beta in targets:
            facts = codesign_facts(bundle, WORK / "certificates")
            problems += [
                f"{bundle.name}: {text}"
                for text in signature_problems(
                    facts, team=signing.team, app_id=app_id, group=signing.app_group,
                    certificate=signing.certificate, profile=profile, needs_beta=needs_beta,
                )
            ]
    if not problems and sha256(staged) != digest:
        problems = ["検査の間に IPA が書き換わった"]
    if problems:
        for text in problems:
            say("不合格: " + text)
        raise stop("ipa.invalid", f"IPA の検査で {len(problems)} 件の食い違いが見つかった")

    package = OUT / f"HookHack-{version}-{inputs.build}.ipa"
    staged.replace(package)
    write_json(
        OUT / "verification.json",
        {
            "commit": inputs.commit,
            "purpose": inputs.purpose,
            "run": inputs.run,
            "xcode": xcode,
            "created": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "team": signing.team,
            "bundleId": signing.bundle_id,
            "widgetsBundleId": signing.widgets_bundle_id,
            "appGroup": signing.app_group,
            "version": version,
            "build": inputs.build,
            "profiles": {"app": signing.app_profile, "widgets": signing.widgets_profile},
            "certificate": signing.certificate,
            "internalOnly": True,
            "ipa": {"file": package.name, "sha256": digest, "bytes": package.stat().st_size},
        },
    )
    say(f"IPA を検査した: {package.name}（{package.stat().st_size} バイト）")


def upload(env: Mapping[str, str] | None = None) -> None:
    env = os.environ if env is None else env
    inputs = read_inputs(env, "upload")
    require_mac()
    check_checkout(inputs.commit)
    record_path = OUT / "verification.json"
    if not record_path.is_file():
        raise stop("upload.unverified", "検査の記録が無い。先に archive を通す")
    record = read_record(record_path.read_text(encoding="utf-8"))
    package = OUT / record["file"]
    # 送ってよいのは、この実行の中で、送るために作って検査した IPA だけ。
    if record["purpose"] != "upload" or record["run"] != inputs.run:
        raise stop("upload.record", "検査の記録が、この送信のために作られたものではない")
    if record["commit"] != inputs.commit or record["build"] != inputs.build:
        raise stop("upload.mismatch", "検査の記録が、承認したコミットやビルド番号と合わない")
    if record["bundleId"] != inputs.bundle_id:
        raise stop("bundle.unexpected", "検査した IPA のバンドル ID が、入力されたものと違う")
    if not package.is_file() or sha256(package) != record["sha256"]:
        raise stop("upload.changed", "IPA が、検査したときの内容と違う")
    if len(list(OUT.glob("*.ipa"))) != 1:
        raise stop("upload.count", "送る IPA がちょうど1つになっていない")
    receipt = OUT / "upload.json"
    if receipt.exists():
        raise stop("upload.repeat", "送信の記録が既にある。App Store Connect でビルドの有無を確かめる")

    publisher, tool_version, clean = check_publisher(env, record["bundleId"])
    # 問い合わせには時間がかかる。その間に入れ替わっていないことを、送る直前にもう一度見る。
    if sha256(package) != record["sha256"]:
        raise stop("upload.changed", "IPA が、検査したときの内容と違う")
    # 送信の途中でワークフローが打ち切られると、結果を記録できない。残り時間が足りなければ始めない。
    if seconds_since_start(inputs.run) > WORKFLOW_SECONDS - PUBLISH_SECONDS - RECORD_MARGIN_SECONDS:
        raise stop("upload.late", "ワークフローの残り時間が足りない。送信を始めない")

    result = {
        "ipa": package.name,
        "sha256": record["sha256"],
        "tool": tool_version,
        "started": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "state": "started",
    }
    # 送る前に記録を作る。途中で止まっても「送ったかもしれない」ことが残る。
    try:
        with receipt.open("x", encoding="utf-8") as handle:
            json.dump(result, handle, ensure_ascii=False, indent=2)
    except FileExistsError as error:
        raise stop("upload.repeat", "送信の記録が既にある。App Store Connect でビルドの有無を確かめる") from error
    say(f"送信を始める: {package.name}")
    try:
        done = subprocess.run(
            [publisher, "publish", "--path", str(package), "--enable-package-validation",
             "--altool-retries", "1", "--no-color"],
            cwd=ROOT, capture_output=True, text=True, errors="replace", timeout=PUBLISH_SECONDS, env=clean,
        )
        output = redact(done.stdout + done.stderr)
        exit_code: int | None = done.returncode
    except subprocess.TimeoutExpired:
        output = "（制限時間までに終わらなかった）"
        exit_code = None
    LOGS.mkdir(parents=True, exist_ok=True)
    (LOGS / "upload.log").write_text(output, encoding="utf-8")
    say(output[-4000:])
    result["finished"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    result["exitCode"] = exit_code
    result["state"] = "uploaded" if exit_code == 0 else "unknown"
    write_json(receipt, result)
    if exit_code != 0:
        raise stop("upload.unknown", "送信の結果が分からない。App Store Connect でビルドの有無を確かめてから、次を決める")
    say("送信が終わった。Apple の処理が済むと TestFlight に出る")


def rehearsal() -> None:
    require_mac()
    xcode = xcode_label()
    version = marketing_version((ROOT / "project.yml").read_text(encoding="utf-8"))
    reset_outputs()
    generate_project()
    archive_path = WORK / "HookHack.xcarchive"
    run_logged(
        archive_command(archive_path, WORK / "DerivedData", rehearsal_settings()),
        LOGS / "archive.log",
        timeout=2100,
        code="archive.failed",
    )
    app = archive_path / "Products" / "Applications" / APP_BUNDLE
    problems = inspect_bundles(
        app, bundle_id=REHEARSAL_BUNDLE_ID, version=version, build=REHEARSAL_BUILD, group=REHEARSAL_APP_GROUP
    )
    if problems:
        for text in problems:
            say("不合格: " + text)
        raise stop("rehearsal.invalid", f"配布物の検査で {len(problems)} 件の食い違いが見つかった")
    widgets = app / "PlugIns" / WIDGETS_BUNDLE
    write_json(
        OUT / "rehearsal.json",
        {
            "xcode": xcode,
            "version": version,
            "build": REHEARSAL_BUILD,
            "bundleId": REHEARSAL_BUNDLE_ID,
            "appBytes": folder_bytes(app),
            "widgetsBytes": folder_bytes(widgets),
        },
    )
    say(f"予行は通った: 本体 {folder_bytes(app)} バイト、拡張 {folder_bytes(widgets)} バイト（{xcode}）")


def main(argv: Sequence[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("preflight", "archive"):
        commands.add_parser(name).add_argument("--purpose", choices=sorted(APPROVALS), required=True)
    commands.add_parser("upload")
    commands.add_parser("rehearsal")
    options = parser.parse_args(argv)
    try:
        if options.command == "preflight":
            preflight(options.purpose)
        elif options.command == "archive":
            archive(options.purpose)
        elif options.command == "upload":
            upload()
        else:
            rehearsal()
    except ReleaseError as error:
        say(f"止めた [{error.code}]: {error}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
