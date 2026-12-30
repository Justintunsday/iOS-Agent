for mask in 0..<16 {
    let connected = mask & 1 != 0
    let sending = mask & 2 != 0
    let processing = mask & 4 != 0
    let speaking = mask & 8 != 0
    let state = AvatarState.resolve(connected: connected, sending: sending, processing: processing, speaking: speaking)
    let expected: [AvatarState] = [.idle, .sending, .thinking, .thinking, .speaking, .speaking, .speaking, .speaking]
    precondition(state == (connected ? expected[mask >> 1] : .offline))
    precondition(!state.animates(visible: false, reduceMotion: false))
    precondition(!state.animates(visible: true, reduceMotion: true))
    precondition(state.animates(visible: true, reduceMotion: false) == connected)
}
print("Avatar state and motion checks passed")
