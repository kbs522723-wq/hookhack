import Foundation

extension RitualBreak {
    /// 端末に残す今回の休憩。次に長さを選ぶときの設定とは分ける。
    public struct Reservation: Codable, Equatable, Sendable {
        public let minutes: RitualBreak
        public let fire: Date
        public let useAlarm: Bool?

        public init(minutes: RitualBreak, fire: Date, useAlarm: Bool? = nil) {
            self.minutes = minutes
            self.fire = fire
            self.useAlarm = useAlarm
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            minutes = try fields.decode(RitualBreak.self, forKey: .minutes)
            fire = Date(timeIntervalSince1970: try fields.decode(TimeInterval.self, forKey: .fire))
            useAlarm = try? fields.decodeIfPresent(Bool.self, forKey: .useAlarm)
        }

        public func encode(to encoder: Encoder) throws {
            // 従来の休憩通知の userInfo と同じ単位で終了時刻を持つ。
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(minutes, forKey: .minutes)
            try fields.encode(fire.timeIntervalSince1970, forKey: .fire)
            try fields.encodeIfPresent(useAlarm, forKey: .useAlarm)
        }

        private enum CodingKeys: String, CodingKey { case minutes, fire, useAlarm }
    }

    public static func alarmID(for runID: String) -> UUID {
        if let id = UUID(uuidString: runID) { return id }
        return stableAlarmID(namespace: "hook.break", value: runID)
    }

    static func stableAlarmID(namespace: String, value: String) -> UUID {
        // 読み込んだ実行の ID は任意の文字列。起動ごとに変わる hashValue は使わない。
        // FNV-1a の入力を分け、上位・下位各 64 ビットを固定のバイト順で並べる。
        func hash(_ prefix: String) -> UInt64 {
            (prefix + value).utf8.reduce(14_695_981_039_346_656_037) {
                ($0 ^ UInt64($1)) &* 1_099_511_628_211
            }
        }
        let high = hash("\(namespace).high.")
        let low = hash("\(namespace).low.")
        func byte(_ value: UInt64, _ shift: Int) -> UInt8 { UInt8(truncatingIfNeeded: value >> shift) }
        return UUID(uuid: (
            byte(high, 56), byte(high, 48), byte(high, 40), byte(high, 32),
            byte(high, 24), byte(high, 16), (byte(high, 8) & 0x0f) | 0x80, byte(high, 0),
            (byte(low, 56) & 0x3f) | 0x80, byte(low, 48), byte(low, 40), byte(low, 32),
            byte(low, 24), byte(low, 16), byte(low, 8), byte(low, 0)
        ))
    }

    /// nil は一覧の取得失敗。読み取れなかった予約には触れない。
    public static func alarmsToCancel(scheduled: Set<UUID>?, runs: [RitualRun],
                                      reservations: [String: Reservation], now: Date,
                                      keeping planAlarms: Set<UUID> = []) -> Set<UUID> {
        guard let scheduled else { return [] }
        let kept = runs.compactMap { run -> UUID? in
            guard run.state == .paused, let item = reservations[run.id],
                  item.useAlarm == true, item.fire > now else { return nil }
            return alarmID(for: run.id)
        }
        return scheduled.subtracting(kept).subtracting(planAlarms)
    }
}
