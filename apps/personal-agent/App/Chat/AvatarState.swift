enum AvatarState: String {
    case idle = "已连接"
    case sending = "发送中"
    case thinking = "处理中"
    case speaking = "正在播报"
    case offline = "本地服务未连接"

    static func resolve(connected: Bool, sending: Bool, processing: Bool, speaking: Bool) -> Self {
        if !connected { return .offline }
        if speaking { return .speaking }
        if processing { return .thinking }
        return sending ? .sending : .idle
    }

    func animates(visible: Bool, reduceMotion: Bool) -> Bool {
        visible && !reduceMotion && self != .offline
    }
}
