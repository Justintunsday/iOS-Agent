#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit
import PersonalAgentContracts

/// Floating pure-white capsule input bar matching native iMessage proportions.
/// Left `+` button, center borderless input, right microphone icon, and blue circular upward send arrow when non-empty.
@MainActor
struct ComposerView: View {
    @EnvironmentObject private var store: AgentAppStore
    @Binding var showingAttachmentMenu: Bool
    @FocusState private var composing: Bool
    let focusRequest: Int

    let onSend: () -> Void
    let onMicTap: () -> Void

    private var hasText: Bool {
        !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSend: Bool {
        store.connected && !store.sending && hasText
    }

    var body: some View {
        GlassContainerCompat(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        showingAttachmentMenu.toggle()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(.primary)
                        .rotationEffect(.degrees(showingAttachmentMenu ? 45 : 0))
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("附件与选项")

                TextField("询问 TUTU", text: $store.draft, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...5)
                    .focused($composing)
                    .onChange(of: focusRequest) { _ in composing = true }
                    .padding(.vertical, 6)
                    .accessibilityIdentifier("personal_agent.composer.draft")
                    .task(id: store.draft) {
                        do { try await Task.sleep(nanoseconds: 400_000_000) }
                        catch { return }
                        if !Task.isCancelled { store.saveDraft() }
                    }

                Button(action: onMicTap) {
                    Image(systemName: "mic")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("语音输入")

                if let generation = store.currentGeneration {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        Task { await store.cancelTask(id: generation.id) }
                    } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 33))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("停止生成")
                    .accessibilityIdentifier("personal_agent.composer.stop")
                } else if hasText || store.sending {
                    Button(action: triggerSend) {
                        ZStack {
                            Circle()
                                .fill(canSend ? AgentPalette.userBubble : AgentPalette.userBubble.opacity(0.45))
                                .frame(width: 34, height: 34)

                            if store.sending {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .transition(.scale(scale: 0.72).combined(with: .opacity))
                    .accessibilityLabel("发送消息")
                    .accessibilityIdentifier("personal_agent.composer.send")
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .floatingComposerSurface(cornerRadius: 26)
            .animation(.spring(response: 0.24, dampingFraction: 0.84), value: hasText)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
    }

    private func triggerSend() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSend()
        Task { await store.sendCurrentDraft() }
    }
}

/// Floating frosted-glass attachment popover anchored directly above the `+` button.
@MainActor
struct AttachmentPopoverMenu: View {
    @EnvironmentObject private var store: AgentAppStore
    let onPickCamera: () -> Void
    let onPickPhotos: () -> Void
    let onPickFiles: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            menuRow(symbol: "camera", title: "拍照识字", action: onPickCamera)
            menuRow(symbol: "photo", title: "照片识字", action: onPickPhotos)
            menuRow(symbol: "paperclip", title: "文本文件", action: onPickFiles)

            Divider()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)

            toggleRow(
                symbol: "lock",
                title: "仅本机处理",
                isOn: $store.preferences.localOnly
            )
            toggleRow(
                symbol: "eye.slash",
                title: "不保存记忆",
                isOn: $store.preferences.doNotSaveMemory
            )
        }
        .padding(12)
        .frame(width: 236)
        .floatingGlassPopover(cornerRadius: 28)
    }

    private func menuRow(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(AgentPalette.iconBacking, in: Circle())

                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)

                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(symbol: String, title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isOn.wrappedValue ? AgentPalette.userBubble : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(AgentPalette.iconBacking, in: Circle())

                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Spacer()

                if isOn.wrappedValue {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AgentPalette.userBubble)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
