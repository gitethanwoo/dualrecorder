import SwiftUI

@main
struct DualRecorderApp: App {
  init() {
    Log.info("=== DualRecorder Starting ===", category: Log.general)
    Log.info("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", category: Log.general)
    Log.info("Process ID: \(ProcessInfo.processInfo.processIdentifier)", category: Log.general)
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 450, height: 700)
    .commands {
      CommandGroup(replacing: .newItem) { }
      CommandMenu("Permissions") {
        Button("Screen Recording...") {
          openPrivacySettings("ScreenCapture")
        }
        Button("Camera...") {
          openPrivacySettings("Camera")
        }
        Button("Microphone...") {
          openPrivacySettings("Microphone")
        }
      }
    }
  }

  private func openPrivacySettings(_ service: String) {
    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(service)")!
    NSWorkspace.shared.open(url)
  }
}
