import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
  nonisolated static let isTesting = CommandLine.arguments.contains("enable-testing")
  var panel: FloatingPanel!

  @objc
  private lazy var statusItem: NSStatusItem = {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.behavior = .removalAllowed
    statusItem.button?.action = #selector(performStatusItemClick)
    statusItem.button?.image = Defaults[.menuIcon].image
    statusItem.button?.imagePosition = .imageLeft
    statusItem.button?.target = self
    statusItem.button?.toolTip = "Cliptern"
    return statusItem
  }()

  // Base accessibility label for the status item; kept separate from the optional
  // dynamic `title` (recent copy text) so VoiceOver always announces something
  // meaningful even when that preference is off or the app is disabled.
  private func updateStatusItemAccessibilityLabel() {
    var accessibilityLabel = NSLocalizedString("status_item_accessibility_label", comment: "")
    if isStatusItemDisabled {
      accessibilityLabel += " — \(NSLocalizedString("status_item_disabled_accessibility_suffix", comment: ""))"
    }
    statusItem.button?.setAccessibilityLabel(accessibilityLabel)
  }

  private var isStatusItemDisabled: Bool {
    Defaults[.ignoreEvents] || Defaults[.enabledPasteboardTypes].isEmpty
  }

  private var statusItemVisibilityObserver: NSKeyValueObservation?

  private static var hasEarlierInstance: Bool {
    #if DEBUG
    if isTesting { return false }
    #endif
    guard let identifier = Bundle.main.bundleIdentifier else { return false }
    let current = NSRunningApplication.current
    return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains { other in
      guard other != current, !other.isTerminated else { return false }
      if other.isFinishedLaunching { return true }

      // Concurrent launches must agree on the winner, even when launched outside Launch Services.
      let otherLaunch = other.launchDate ?? .distantFuture
      let currentLaunch = current.launchDate ?? .distantFuture
      return (otherLaunch, other.processIdentifier) < (currentLaunch, current.processIdentifier)
    }
  }

  func applicationWillFinishLaunching(_ notification: Notification) { // swiftlint:disable:this function_body_length
    // Stop before opening the shared store or registering shortcuts. Normal termination can clear history.
    if Self.hasEarlierInstance { exit(EXIT_SUCCESS) }

    #if DEBUG
    if Self.isTesting {
      // Start from a clean slate for the isolated testing preferences.
      UserDefaults.standard.removePersistentDomain(forName: Defaults.Keys.testingSuiteName)
    }
    #endif

    // Apply the app appearance to the shelf, preview, queue and preferences together.
    Task {
      for await theme in Defaults.updates(.shelfTheme) {
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
      }
    }

    AppState.shared.appDelegate = self

    Clipboard.shared.onNewCopy { item in
      History.shared.add(item, copiedFrom: item.fromCliptern ? nil : item.application)
    }
    Clipboard.shared.start()

    Task {
      for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
        Clipboard.shared.restart()
      }
    }

    statusItemVisibilityObserver = observe(\.statusItem.isVisible, options: .new) { _, change in
      if let newValue = change.newValue, Defaults[.showInStatusBar] != newValue {
        Defaults[.showInStatusBar] = newValue
      }
    }

    Task {
      for await value in Defaults.updates(.showInStatusBar) {
        statusItem.isVisible = value
      }
    }

    Task {
      for await value in Defaults.updates(.menuIcon, initial: false) {
        statusItem.button?.image = value.image
      }
    }

    synchronizeMenuIconText()
    Task {
      for await value in Defaults.updates(.showRecentCopyInMenuBar) {
        if value {
          statusItem.button?.title = AppState.shared.menuIconText
        } else {
          statusItem.button?.title = ""
        }
      }
    }

    updateStatusItemAccessibilityLabel()

    Task {
      for await _ in Defaults.updates(.ignoreEvents) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }

    Task {
      for await _ in Defaults.updates(.enabledPasteboardTypes) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }
  }

  func applicationDidFinishLaunching(_ aNotification: Notification) {
    migrateUserDefaults()
    disableUnusedGlobalHotkeys()
    Task { try? await AppState.shared.history.load() }

    panel = FloatingPanel(shelfHeight: Defaults[.shelfHeight])
    ClipternUpdater.shared.start()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    panel.toggle()
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    if Defaults[.clearOnQuit] {
      AppState.shared.history.clear()
    }
  }

  private func ensureMigration(key: String, _ action: () -> Void) {
    if Defaults[.migrations][key] != true {
      action()
      Defaults[.migrations][key] = true
    }
  }

  @MainActor
  private func migrateUserDefaults() {
    ensureMigration(key: "2025-07-04-add-jpeg-heic") {
      var types = Defaults[.enabledPasteboardTypes]
      if !types.isDisjoint(with: StorageType.images.types) {
        types.formUnion(StorageType.images.types)
      }
      Defaults[.enabledPasteboardTypes] = types
    }

    ensureMigration(key: "2026-08-12-cleanup-orphaned-history-item-contents") {
      _ = try? Storage.shared.cleanupOrphanedContents()
    }

    ensureMigration(key: "2026-08-31-sanitize-history-item-titles") {
      _ = try? Storage.shared.sanitizeTitles()
    }

    ensureMigration(key: "2026-09-15-remove-unpersistable-contents") {
      _ = try? Storage.shared.removeUnpersistableContents()
    }
  }

  @objc
  private func performStatusItemClick() {
    let modifierFlags = (NSApp.currentEvent?.modifierFlags ?? [])
      .union(NSEvent.modifierFlags)
      .intersection(.deviceIndependentFlagsMask)

    if modifierFlags.contains(.option) {
      Defaults[.ignoreEvents].toggle()

      if modifierFlags.contains(.shift) {
        Defaults[.ignoreOnlyNextEvent] = Defaults[.ignoreEvents]
      }

      return
    }

    panel.toggle(fromMenuBar: true)
  }

  private func synchronizeMenuIconText() {
    _ = withObservationTracking {
      AppState.shared.menuIconText
    } onChange: {
      DispatchQueue.main.async {
        if Defaults[.showRecentCopyInMenuBar] {
          self.statusItem.button?.title = AppState.shared.menuIconText
        }
        self.synchronizeMenuIconText()
      }
    }
  }

  private func disableUnusedGlobalHotkeys() {
    let names: [KeyboardShortcuts.Name] = [.delete, .pin, .togglePreview]
    KeyboardShortcuts.disable(names)

    NotificationCenter.default.addObserver(
      forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
      object: nil,
      queue: nil
    ) { notification in
      guard let name = notification.userInfo?["name"] as? KeyboardShortcuts.Name,
            names.contains(name) else { return }
      MainActor.assumeIsolated {
        KeyboardShortcuts.disable(name)
      }
    }
  }
}

/// Keep a single update session alive even when the shelf releases its SwiftUI views.
@MainActor
final class ClipternUpdater: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
  static let shared = ClipternUpdater()

  private var controller: SPUStandardUpdaterController?
  @Published private(set) var canCheck = false
  @Published private(set) var updateAvailable = false
  @Published private var checksEnabled = false
  @Published private var downloadsEnabled = false

  var isPublicRelease: Bool {
    Bundle.main.object(forInfoDictionaryKey: "ClipternUpdateChannel") as? String == "public"
  }

  func start() {
    // Never replace a personally signed installation with the public release.
    guard isPublicRelease, controller == nil, !AppDelegate.isTesting,
          ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    self.controller = controller
    let updater = controller.updater
    updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksEnabled)
    updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloadsEnabled)
    controller.startUpdater()
  }

  // Sparkle persists these settings and can change them from its own dialogs.
  var automaticallyChecks: Bool {
    get { checksEnabled }
    set { controller?.updater.automaticallyChecksForUpdates = newValue }
  }

  var automaticallyInstalls: Bool {
    get { checksEnabled && downloadsEnabled }
    set { controller?.updater.automaticallyDownloadsUpdates = newValue }
  }

  func checkForUpdates() {
    guard canCheck else { return }
    controller?.checkForUpdates(nil)
  }

  // Cliptern has no Dock icon. Surface a scheduled update on the shelf without
  // stealing focus from the document the user is working in.
  var supportsGentleScheduledUpdateReminders: Bool { true }

  func standardUserDriverWillHandleShowingUpdate(
    _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
  ) {
    updateAvailable = !state.userInitiated
  }

  func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
    updateAvailable = false
  }

  func standardUserDriverWillFinishUpdateSession() {
    updateAvailable = false
  }
}
