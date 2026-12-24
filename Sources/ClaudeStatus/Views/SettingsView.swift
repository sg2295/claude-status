import SwiftUI

struct SettingsView: View {
    let store: StatusStore

    var body: some View {
        Form {
            Section {
                if store.showcaseComponents.isEmpty {
                    Text("The service list appears once the status page has loaded.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.showcaseComponents) { component in
                        Toggle(component.name, isOn: visibility(of: component))
                    }
                }
            } header: {
                Text("Visible services")
            } footer: {
                Text("Hidden services don't appear in the panel. The menu bar icon always follows claude.ai and Claude Code.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func visibility(of component: Component) -> Binding<Bool> {
        Binding(
            get: { store.isVisible(component) },
            set: { store.setVisible($0, for: component) }
        )
    }
}

// Opens the Settings scene from the panel. The app has no Dock icon and is rarely
// active, so it is activated first to bring the window in front of other apps. The
// panel is dismissed because it neither closes nor resizes while Settings has focus.
struct OpenSettingsButton<Label: View>: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let label: Label

    var body: some View {
        Button {
            NSApplication.shared.activate(ignoringOtherApps: true)
            openSettings()
            dismiss()
        } label: {
            label
        }
    }
}
