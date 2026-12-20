import Foundation
import CoreFoundation
import HookHackStore

nonisolated enum HookEnvironment {
    static let lockTitleKey = "showPlanNameOnLockScreen"
    static var group: String? { Bundle.main.object(forInfoDictionaryKey: "HookHackAppGroup") as? String }
    static var defaults: UserDefaults {
        group.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    static func storeDirectory() throws -> URL {
        let manager = FileManager.default
        let directory: URL
        if let group, let shared = manager.containerURL(forSecurityApplicationGroupIdentifier: group) {
            directory = shared
        } else {
            #if HOOK_WIDGET_EXTENSION
            throw CocoaError(.fileNoSuchFile)
            #else
            directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
            #endif
        }
        return directory
    }

    static func openStore(calendar: Calendar = .autoupdatingCurrent) throws -> HookStore {
        try HookStore(fileURL: storeDirectory().appendingPathComponent("HookHack.sqlite"), calendar: calendar)
    }
}

/// ウィジェットから本体の画面を開くためのリンク。
nonisolated enum HookLink {
    private static let scheme = "hookhack"
    private static let recordHost = "record"
    /// 記録の画面を開く。
    static let record = URL(string: "\(scheme)://\(recordHost)")

    static func opensRecord(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme && url.host() == recordHost
    }
}

nonisolated struct PendingRoute: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case pause, ritual, today, scratch }
    let kind: Kind
    let planID: String
    let runID: String?
    let id: UUID
    let createdAt: Date
    private static let prefix = "hook.pendingRoute."
    static let changed = Notification.Name("hook.pendingRoute.changed")

    init(_ kind: Kind, planID: String, runID: String? = nil) {
        self.kind = kind
        self.planID = planID
        self.runID = runID
        id = UUID()
        createdAt = Date()
    }

    func save(in defaults: UserDefaults = HookEnvironment.defaults) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.prefix + id.uuidString)
        NotificationCenter.default.post(name: Self.changed, object: nil)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue: HookStore.darwinNotificationName as CFString), nil, nil, true)
    }

    static func take(from defaults: UserDefaults) -> Self? {
        // 同時に届いた新しい経路まで消さないよう、読んだキーだけを取り除く。
        let keys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }
        let routes = keys.compactMap { key -> Self? in
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }
        for key in keys { defaults.removeObject(forKey: key) }
        return routes.max { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }
}
