#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

struct TutuHeader: View {
    let avatar: AvatarDescriptor
    let avatarState: AvatarState
    let visible: Bool
    let open: () -> Void

    var body: some View {
        Button {
            open()
        } label: {
            VStack(spacing: -4) {
                TutuAvatar(avatar: avatar, state: avatarState, visible: visible)
                    .frame(width: 46, height: 46)
                Text(avatar.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .floatingGlassCapsule(interactive: false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AvatarPressStyle())
        .accessibilityLabel("TUTU 资料")
        .accessibilityValue(avatarState.rawValue)
        .accessibilityIdentifier("chat.tutu.profile")
    }
}
#endif
