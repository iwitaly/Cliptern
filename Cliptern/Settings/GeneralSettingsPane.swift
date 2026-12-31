import SwiftUI
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Settings

struct GeneralSettingsPane: View {
  @ObservedObject private var updates = ClipternUpdater.shared
  @Default(.shelfPastePlain) private var shelfPastePlain
  @Default(.shelfSeparator) private var shelfSeparator
  @Default(.searchMode) private var searchMode

  var body: some View {
    Settings.Container(contentWidth: 500) {
      Settings.Section(title: "", bottomDivider: true) {
        LaunchAtLogin.Toggle {
          Text("LaunchAtLogin", tableName: "GeneralSettings")
        }
      }

      Settings.Section(label: { Text("Open", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .popup)
          .help(Text("Toggle shelf (⇧⌘V)", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Open", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Pin", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .pin)
          .help(Text("PinTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Pin", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Delete", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .delete)
          .help(Text("DeleteTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("Delete", tableName: "GeneralSettings"))
      }

      Settings.Section(bottomDivider: true, label: { Text("ShowPreview", tableName: "GeneralSettings") }) {
        KeyboardShortcuts.Recorder(for: .togglePreview)
          .help(Text("ShowPreviewTooltip", tableName: "GeneralSettings"))
          .accessibilityLabel(Text("ShowPreview", tableName: "GeneralSettings"))
      }

      Settings.Section(label: { Text("Search", tableName: "GeneralSettings") }) {
        Picker("", selection: $searchMode) {
          ForEach(Search.Mode.allCases) { mode in
            Text(mode.description)
          }
        }
        .labelsHidden()
        .accessibilityLabel(Text("Search", tableName: "GeneralSettings"))
        .frame(width: 200, alignment: .leading)
      }

      Settings.Section(label: { Text("Paste format", tableName: "GeneralSettings") }) {
        Picker("", selection: $shelfPastePlain) {
          Text("Original", tableName: "GeneralSettings").tag(false)
          Text("Plain text", tableName: "GeneralSettings").tag(true)
        }
        .labelsHidden()
        .accessibilityLabel(Text("Paste format", tableName: "GeneralSettings"))
        .pickerStyle(.segmented)
        .frame(width: 280)

        Text("Return or double-click uses this format. Hold Shift to switch formats. ⌘C copies the original.", tableName: "GeneralSettings")
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: 312, alignment: .leading)
      }

      Settings.Section(bottomDivider: true, label: { Text("Join text clips", tableName: "GeneralSettings") }) {
        Picker("", selection: $shelfSeparator) {
          Text("New line", tableName: "GeneralSettings").tag(ShelfSeparator.newLine.rawValue)
          Text("Space", tableName: "GeneralSettings").tag(ShelfSeparator.space.rawValue)
          Text("Comma", tableName: "GeneralSettings").tag(ShelfSeparator.comma.rawValue)
        }
        .labelsHidden()
        .accessibilityLabel(Text("Join text clips", tableName: "GeneralSettings"))
        .pickerStyle(.segmented)
        .frame(width: 280)
      }

      Settings.Section(label: { Text("Updates", tableName: "GeneralSettings") }) {
        if updates.isPublicRelease {
          Toggle(isOn: $updates.automaticallyChecks) {
            Text("Automatically check for updates", tableName: "GeneralSettings")
          }
          Toggle(isOn: $updates.automaticallyInstalls) {
            Text("Automatically install updates", tableName: "GeneralSettings")
          }
          .disabled(!updates.automaticallyChecks)
        } else {
          Text(
            "To update this local build with the same signing identity, run ./build-local.sh from the project folder.",
            tableName: "GeneralSettings"
          )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 312, alignment: .leading)
        }

        HStack(spacing: 10) {
          if updates.isPublicRelease {
            Button(action: updates.checkForUpdates) {
              Text("Check for Updates…", tableName: "GeneralSettings")
            }
            .disabled(!updates.canCheck)
          }
          if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            Text(verbatim: "Cliptern " + version)
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}

#Preview {
  GeneralSettingsPane()
    .environment(\.locale, .init(identifier: "en"))
}
