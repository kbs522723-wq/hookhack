import SwiftUI
import UserNotifications
import HookHackCore
import HookHackStore

enum HookPreferences {
    static let reminderKey = "defaultReminder"
    static let breakAlarmKey = "useBreakAlarm"
    static let lockTitleKey = HookEnvironment.lockTitleKey
    private static let seeded: UserDefaults = {
        let name = "HookHack.sample"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }()

    static func defaults(_ settings: LaunchSettings) -> UserDefaults {
        if settings.seed != nil { return seeded }
        return HookEnvironment.defaults
    }

    static func reminder(_ settings: LaunchSettings) -> ReminderMode {
        defaults(settings).string(forKey: reminderKey).flatMap(ReminderMode.init(rawValue:)) ?? .off
    }
}

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var status: UNAuthorizationStatus?
    @State private var requesting = false
    @State private var error: String?
    @AppStorage(HookPreferences.reminderKey) private var reminder = ReminderMode.off.rawValue
    @AppStorage(HookPreferences.lockTitleKey) private var showTitle = false

    var body: some View {
        StorePage(key: "settings", load: { db in
            let plans = try await db.plans()
            if !plans.isEmpty { return true }
            let notes = try await db.scratchNotes()
            return !notes.isEmpty
        }, isEmpty: { !$0 }) { _ in
            page(empty: false)
        } placeholder: { page(empty: false) } emptyView: { page(empty: true) }
        .navigationTitle("設定").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "settings.close") }
        .task(id: scene) { await refreshStatus() }
        .onChange(of: showTitle) { Task { await model.refreshHooks() } }
        .operationAlert($error)
    }

    private func page(empty: Bool) -> some View {
        PageColumn(scrollID: "settings.scroll") {
            PaperCard {
                Text("通知").font(.headline).skeletonInk()
                LabeledContent("許可の状態", value: statusLabel).skeletonInk()
                    .accessibilityIdentifier("settings.authorization")
                if status == .denied {
                    Button("iPhoneの設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(HookButton())
                }
                Text("新しい計画の通知").font(.headline).skeletonInk()
                    .accessibilityAddTraits(.isHeader)
                // set へメソッドをそのまま渡すと、Swift 6.3（Xcode 26 系）のコンパイラが異常終了する。クロージャで包む。
                Picker("新しい計画の通知", selection: Binding(get: { reminder }, set: { choose($0) })) {
                    Text("オフ").tag(ReminderMode.off.rawValue)
                    Text("毎回").tag(ReminderMode.every.rawValue)
                    Text("間引く").tag(ReminderMode.thinned.rawValue)
                }
                .pickerStyle(.menu).labelsHidden()
                .frame(minHeight: Space.hit).disabled(requesting).skeletonInk()
                .accessibilityIdentifier("settings.reminder")
                Toggle("ロック画面に計画の名前を出す", isOn: $showTitle)
                    .frame(minHeight: Space.hit).skeletonInk().accessibilityIdentifier("settings.lockTitle")
            }
            AutoExportControls()
            ArchiveControls(empty: empty) {
                reminder = ReminderMode.off.rawValue
                showTitle = false
                HookPreferences.defaults(model.settings).removeObject(forKey: HookPreferences.breakAlarmKey)
                model.autoExport.stop()
            }
            let info = Bundle.main.infoDictionary
            LabeledContent("バージョン", value: "\(info?["CFBundleShortVersionString"] as? String ?? "—")（\(info?["CFBundleVersion"] as? String ?? "—")）")
                .font(.footnote).skeletonInk().accessibilityIdentifier("settings.version")
        }
    }

    private var statusLabel: String {
        guard let status else { return "確認中" }
        switch status {
        case .notDetermined: return "未確認"
        case .denied: return "許可されていません"
        case .authorized: return "許可済み"
        case .provisional: return "仮の許可"
        case .ephemeral: return "一時的な許可"
        @unknown default: return "不明"
        }
    }

    private func refreshStatus() async {
        let value: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings {
                continuation.resume(returning: $0.authorizationStatus)
            }
        }
        if !Task.isCancelled { status = value }
    }

    private func choose(_ raw: String) {
        guard let mode = ReminderMode(rawValue: raw), !requesting else { return }
        if mode == .off { reminder = raw; return }
        requesting = true
        Task {
            defer { requesting = false }
            do {
                if try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
                    reminder = raw
                    await model.refreshHooks()
                } else {
                    error = "通知を使うには、iPhoneの設定で通知を許可してください。"
                }
            } catch { self.error = error.localizedDescription }
            await refreshStatus()
        }
    }
}
