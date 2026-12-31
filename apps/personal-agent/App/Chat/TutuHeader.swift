#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

struct TutuHeader: View {
    let avatar: AvatarDescriptor
    let avatarState: AvatarState
    let visible: Bool
    let open: () -> Void

    #if DOT_ONLY
    private let overlap: CGFloat = -9
    private let diameter: CGFloat = 70
    #else
    private let overlap: CGFloat = -4
    private let diameter: CGFloat = 46
    #endif

    var body: some View {
        Button {
            open()
        } label: {
            VStack(spacing: overlap) {
                TutuAvatar(avatar: avatar, state: avatarState, visible: visible)
                    .frame(width: diameter, height: diameter)
                    #if DOT_ONLY
                    .zIndex(1)
                    #endif
                Text(avatar.name)
                    #if DOT_ONLY
                    .font(.headline)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    #else
                    .font(.caption.weight(.semibold))
                    #endif
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .floatingGlassCapsule(interactive: false)
            }
            #if DOT_ONLY
            .frame(maxWidth: 180)
            #else
            .fixedSize(horizontal: true, vertical: true)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(AvatarPressStyle())
        .accessibilityLabel("\(avatar.name) 资料")
        .accessibilityValue(avatarState.rawValue)
        .accessibilityIdentifier("chat.tutu.profile")
    }
}
#endif
