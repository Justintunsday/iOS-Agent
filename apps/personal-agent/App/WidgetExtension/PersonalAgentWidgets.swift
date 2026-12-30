#if canImport(WidgetKit) && canImport(SwiftUI) && os(iOS)
import WidgetKit
import SwiftUI
import UIKit
import PersonalAgentWidgetShared
import PersonalAgentAdapters

#if canImport(ActivityKit)
import ActivityKit
#endif

#if PERSONAL_AGENT_IOS26 && canImport(AlarmKit)
import AlarmKit
#endif

@main
enum PersonalAgentWidgetEntrypoint {
    static func main() {
        #if PERSONAL_AGENT_IOS26 && canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            PersonalAgentIOS26WidgetBundle.main()
            return
        }
        #endif
        PersonalAgentLegacyWidgetBundle.main()
    }
}

struct PersonalAgentLegacyWidgetBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        PersonalAgentStatusWidget()
        #if canImport(ActivityKit)
        PersonalAgentTaskLiveActivity()
        #endif
    }
}

#if PERSONAL_AGENT_IOS26 && canImport(AlarmKit)
@available(iOS 26.0, *)
struct PersonalAgentIOS26WidgetBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        PersonalAgentStatusWidget()
        #if canImport(ActivityKit)
        PersonalAgentTaskLiveActivity()
        #endif
        PersonalAgentAlarmLiveActivity()
    }
}
#endif

private enum WidgetPalette {
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .systemBackground
            : UIColor(red: 0.980, green: 0.980, blue: 0.980, alpha: 1.0)
    })

    static let badgeFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .secondarySystemBackground
            : UIColor(red: 0.949, green: 0.949, blue: 0.957, alpha: 1.0)
    })

    static let accentBlue = Color(red: 0.0, green: 0.60, blue: 1.0)
}

// MARK: - 1. Minimal Light Status Widget (1-2 glanceable items, lock-screen redacted)

struct PersonalAgentStatusEntry: TimelineEntry {
    let date: Date
    let snapshot: PersonalAgentWidgetSnapshot
}

struct PersonalAgentStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> PersonalAgentStatusEntry {
        PersonalAgentStatusEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (PersonalAgentStatusEntry) -> Void) {
        let snap = PersonalAgentWidgetSnapshotStore.load()
        completion(PersonalAgentStatusEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PersonalAgentStatusEntry>) -> Void) {
        let now = Date()
        let snap = PersonalAgentWidgetSnapshotStore.load()
        let entry = PersonalAgentStatusEntry(date: now, snapshot: snap)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

struct PersonalAgentStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PersonalAgentStatusEntry

    private var primaryCountText: String {
        if entry.snapshot.pendingApprovalCount > 0 {
            return "\(entry.snapshot.pendingApprovalCount) 项待确认"
        }
        return "\(entry.snapshot.activeTaskCount) 项进行中"
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 3) {
                    Text(primaryCountText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text(entry.snapshot.lockScreenSafeText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            default:
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: entry.snapshot.pendingApprovalCount > 0 ? "hand.raised" : "bubble.left")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(entry.snapshot.pendingApprovalCount > 0 ? WidgetPalette.accentBlue : Color.primary)
                            .frame(width: 28, height: 28)
                            .background(WidgetPalette.badgeFill, in: Circle())
                        Spacer()
                        Text(primaryCountText)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(entry.snapshot.pendingApprovalCount > 0 ? WidgetPalette.accentBlue : Color.secondary)
                    }

                    Spacer(minLength: 0)

                    Text(entry.snapshot.lockScreenSafeText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(2)
            }
        }
        .modifier(WidgetContainerBackgroundCompat())
        .widgetURL(URL(string: entry.snapshot.pendingApprovalCount > 0 ? "personalagent://approvals" : "personalagent://tasks"))
    }
}

private struct WidgetContainerBackgroundCompat: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(WidgetPalette.surface, for: .widget)
        } else {
            content
                .padding()
                .background(WidgetPalette.surface)
        }
    }
}

struct PersonalAgentStatusWidget: Widget {
    let kind: String = "PersonalAgentStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PersonalAgentStatusProvider()) { entry in
            PersonalAgentStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Personal 状态")
        .description("简洁显示待确认与进行中任务计数（锁屏已脱敏）。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: - 2. Minimal Task & Approval Live Activity (Dynamic Island + Lock Screen)

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct PersonalAgentTaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PersonalAgentTaskAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.pendingApprovalsCount > 0 ? "hand.raised" : "bubble.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(context.state.pendingApprovalsCount > 0 ? WidgetPalette.accentBlue : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(WidgetPalette.badgeFill, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.stateLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(context.state.lockScreenSafeSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text("\(max(context.state.pendingApprovalsCount, context.state.activeTasksCount))")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding()
            .activityBackgroundTint(WidgetPalette.surface)
            .widgetURL(URL(string: context.state.pendingApprovalsCount > 0 ? "personalagent://approvals" : "personalagent://tasks"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.stateLabel, systemImage: context.state.pendingApprovalsCount > 0 ? "hand.raised" : "bubble.left")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.activeTasksCount) 项")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.lockScreenSafeSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: context.state.pendingApprovalsCount > 0 ? "hand.raised" : "bubble.left")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(context.state.pendingApprovalsCount > 0 ? WidgetPalette.accentBlue : Color.primary)
            } compactTrailing: {
                Text("\(max(context.state.pendingApprovalsCount, context.state.activeTasksCount))")
                    .font(.caption2.monospacedDigit().weight(.semibold))
            } minimal: {
                Image(systemName: context.state.pendingApprovalsCount > 0 ? "hand.raised" : "bubble.left")
                    .font(.system(size: 12, weight: .medium))
            }
            .widgetURL(URL(string: context.state.pendingApprovalsCount > 0 ? "personalagent://approvals" : "personalagent://tasks"))
        }
    }
}
#endif

// MARK: - 3. iOS 26 AlarmKit Countdown / Paused Live Activity (Weak-Linked Preserved)

#if PERSONAL_AGENT_IOS26 && canImport(AlarmKit)
@available(iOS 26.0, *)
struct PersonalAgentAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<PersonalAgentAlarmMetadata>.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "alarm")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(WidgetPalette.badgeFill, in: Circle())

                Text(context.attributes.metadata?.label ?? "闹钟")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                PersonalAgentAlarmTimeLabel(state: context.state)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding()
            .activityBackgroundTint(WidgetPalette.surface)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "alarm")
                        .font(.system(size: 15, weight: .medium))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PersonalAgentAlarmTimeLabel(state: context.state)
                        .font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.metadata?.label ?? "闹钟")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "alarm")
                    .font(.system(size: 12, weight: .medium))
            } compactTrailing: {
                PersonalAgentAlarmTimeLabel(state: context.state)
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "alarm")
                    .font(.system(size: 12, weight: .medium))
            }
            .keylineTint(context.attributes.tintColor)
        }
    }
}

@available(iOS 26.0, *)
private struct PersonalAgentAlarmTimeLabel: View {
    let state: AlarmPresentationState

    var body: some View {
        switch state.mode {
        case .countdown(let info):
            Text(info.fireDate, style: .timer)
        case .paused(let info):
            let remaining = max(0, info.totalCountdownDuration - info.previouslyElapsedDuration)
            Text(Duration.seconds(remaining), format: .time(pattern: .minuteSecond))
        case .alert(let info):
            Text("\(info.time.hour):\(String(format: "%02d", info.time.minute))")
        @unknown default:
            Text("--:--")
        }
    }
}
#endif
#endif
