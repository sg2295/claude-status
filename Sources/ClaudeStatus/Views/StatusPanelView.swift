import AppKit
import ServiceManagement
import SwiftUI

struct StatusPanelView: View {
    let store: StatusStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            cardArea
            Divider()
            footer
        }
        .frame(width: 500)
        .task {
            if store.summary == nil { await store.refreshSummary() }
            await store.refreshUptimeIfStale()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(PageIndicator.color(for: store.summary?.status.indicator ?? ""))
                .frame(width: 10, height: 10)
            Text(store.summary?.status.description ?? "Loading status...")
                .fontWeight(.semibold)
            Spacer()
            // Shown here because an extra footer line would change the panel height.
            if store.uptimeError != nil && store.uptime.isEmpty {
                Text("Uptime history unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let fetchedAt = store.summaryFetchedAt {
                Text("Updated \(fetchedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(12)
    }

    // Hidden placeholder cards set the height, so the area always fits exactly
    // `cardsInView` cards. A MenuBarExtra window sizes to its content's ideal
    // height, and a ScrollView has none of its own.
    private var cardArea: some View {
        cardStack {
            ForEach(0..<Self.cardsInView, id: \.self) { _ in
                ComponentCardView(component: Self.placeholder, uptime: nil)
            }
        }
        .hidden()
        .overlay { content }
    }

    private static let cardsInView = 4
    private static let placeholder = Component(
        id: "", name: "Placeholder", status: .operational, position: 0, showcase: true
    )

    // Wide enough for the bars row, and narrow enough to leave room for a scroll bar
    // that is always shown.
    private static let cardWidth: CGFloat = 468

    // The vertical padding is smaller than the spacing, which keeps the edge of the
    // next card out of view when the list is at either end.
    private func cardStack(@ViewBuilder cards: () -> some View) -> some View {
        VStack(spacing: 10, content: cards)
            .frame(width: Self.cardWidth)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if store.summary == nil {
            ProgressView()
                .controlSize(.small)
        } else if store.visibleComponents.isEmpty && !store.showcaseComponents.isEmpty {
            VStack(spacing: 10) {
                Text("No services selected")
                    .foregroundStyle(.secondary)
                OpenSettingsButton { Text("Open Settings...") }
            }
        } else {
            ScrollView {
                cardStack {
                    ForEach(store.visibleComponents) { component in
                        ComponentCardView(
                            component: component,
                            uptime: store.uptime[component.id]
                        )
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
        }
    }

    private var footer: some View {
        HStack {
            Button {
                Task { await store.refreshAll() }
            } label: {
                // The spinner is taller than the label, so it is overlaid to keep
                // the panel height constant.
                Label("Refresh", systemImage: "arrow.clockwise")
                    .opacity(store.isRefreshing ? 0 : 1)
                    .overlay {
                        if store.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
            }
            Spacer()
            Button("status.claude.com") {
                NSWorkspace.shared.open(URL(string: "https://status.claude.com")!)
            }
            Spacer()
            LaunchAtLoginToggle()
            Spacer()
            OpenSettingsButton { Label("Settings", systemImage: "gearshape") }
                .labelStyle(.iconOnly)
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings")
            Spacer()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(10)
    }
}

// Registers/unregisters the running app bundle as a login item. Works with
// ad-hoc signing for a locally built app; a plain `swift run` binary (no
// bundle) fails to register, in which case the toggle snaps back.
private struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Launch at login", isOn: $enabled)
            .toggleStyle(.checkbox)
            .font(.caption)
            .onChange(of: enabled) { _, newValue in
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    enabled = SMAppService.mainApp.status == .enabled
                }
            }
    }
}
