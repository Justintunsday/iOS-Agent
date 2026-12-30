#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

struct TutuHeader: View {
    let avatar: AvatarDescriptor
    let avatarState: AvatarState
    let visible: Bool
    let open: () -> Void

    #if DOT_ONLY
    private let diameter: CGFloat = 68
    #else
    private let diameter: CGFloat = 46
    #endif

    var body: some View {
        Button {
            open()
        } label: {
            VStack(spacing: -4) {
                TutuAvatar(avatar: avatar, state: avatarState, visible: visible)
                    .frame(width: diameter, height: diameter)
                Text(avatar.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .floatingGlassCapsule(interactive: false)
            }
            .fixedSize(horizontal: true, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(AvatarPressStyle())
        .accessibilityLabel("TUTU 资料")
        .accessibilityValue(avatarState.rawValue)
        .accessibilityIdentifier("chat.tutu.profile")
    }
}
#endif
