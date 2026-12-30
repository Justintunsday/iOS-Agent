enum AvatarState: String {
    case idle = "已连接"
    case sending = "发送中"
    case thinking = "处理中"
    case speaking = "正在播报"
    #if DOT_ONLY
    case offline = "Dot 未连接"
    #else
    case offline = "本地服务未连接"
    #endif

    static func resolve(connected: Bool, sending: Bool, processing: Bool, speaking: Bool) -> Self {
        if !connected { return .offline }
        if speaking { return .speaking }
        if processing { return .thinking }
        return sending ? .sending : .idle
    }

    func animates(visible: Bool, reduceMotion: Bool) -> Bool {
        #if DOT_ONLY
        // Even disconnected, the character breathes. The offline badge remains visible.
        visible && !reduceMotion
        #else
        visible && !reduceMotion && self != .offline
        #endif
    }
}
