// The widget that draws the island. scripts/island.sh builds it into the app; it is not part of the Swift package.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct IslandBundle: WidgetBundle {
    var body: some Widget { IslandWidget() }
}

struct IslandWidget: Widget {
    var body: some WidgetConfiguration {
        // The first view is for places without an island, such as the menu bar and the lock screen.
        ActivityConfiguration(for: IslandAttributes.self) { c in
            Whole(s: c.state).padding(10)
        } dynamicIsland: { c in
            let s = c.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Whole(s: s) }
            } compactLeading: {
                Mark(s: s)
            } compactTrailing: {
                Text(s.kind == .ask ? "Needs you" : s.kind == .screen ? "Your screen" : "Working")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(color(s))
            } minimal: {
                Mark(s: s)
            }
            .keylineTint(color(s))
        }
    }
}

private func color(_ s: IslandState) -> Color { s.kind == .work ? .blue : .orange }

private struct Mark: View {
    let s: IslandState
    var body: some View {
        Image(systemName: s.kind == .ask ? "hand.raised.fill" : s.kind == .screen ? "cursorarrow.motionlines" : "circle.fill")
            .font(.system(size: s.kind == .work ? 8 : 12, weight: .semibold))
            .foregroundStyle(color(s))
            .accessibilityLabel(s.title)
    }
}

private struct Whole: View {
    let s: IslandState

    var body: some View {
        if s.kind == .ask {
            // Allow is only offered where every word of the question can be seen.
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 5) {
                    head
                    words(s.text, 13)
                    if !s.detail.isEmpty { words(s.detail, 11).foregroundStyle(.secondary) }
                    HStack(spacing: 8) {
                        ForEach(s.buttons.indices, id: \.self) { i in
                            if s.buttons[i].strong { press(s.buttons[i].title, i).buttonStyle(.borderedProminent) } else { press(s.buttons[i].title, i) }
                        }
                        Spacer(minLength: 0)
                        if !s.stop.isEmpty { press(s.stop, IslandPressed.stop) }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    head.lineLimit(1)
                    words("This question is too long to show here.", 13)
                    HStack(spacing: 8) {
                        press("Show it", IslandPressed.showInPill).buttonStyle(.borderedProminent)
                        if let i = s.refuse { press(s.buttons[i].title, i) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 150, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    head.lineLimit(1)
                    if !s.text.isEmpty { Text(s.text).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
                    if !s.detail.isEmpty { Text(s.detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if !s.stop.isEmpty { press(s.stop, IslandPressed.stop) }
            }
        }
    }

    private var head: some View {
        HStack(spacing: 6) {
            Mark(s: s)
            Text(s.title).font(.system(size: 12, weight: .semibold))
        }
    }

    private func words(_ t: String, _ size: CGFloat) -> some View {
        Text(verbatim: t).font(.system(size: size)).fixedSize(horizontal: false, vertical: true) // never cut short
    }

    private func press(_ title: String, _ button: Int) -> some View {
        Button(intent: IslandPress(button, s)) { Text(title).lineLimit(1).fixedSize() }.controlSize(.small) // a title is never cut short
    }
}
