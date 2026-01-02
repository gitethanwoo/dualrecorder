import Foundation
import SwiftUI

/// Layout options for the preview
enum PreviewLayout: String, CaseIterable, Identifiable {
  case pip = "Picture in Picture"
  case split = "Side by Side"

  var id: String { rawValue }

  var icon: String {
    switch self {
    case .pip: return "pip"
    case .split: return "rectangle.split.2x1"
    }
  }
}

/// Corner positions for PiP camera
enum PiPCorner: String, CaseIterable, Identifiable {
  case topLeft
  case topRight
  case bottomLeft
  case bottomRight

  var id: String { rawValue }

  var alignment: Alignment {
    switch self {
    case .topLeft: return .topLeading
    case .topRight: return .topTrailing
    case .bottomLeft: return .bottomLeading
    case .bottomRight: return .bottomTrailing
    }
  }
}

/// Info about a completed recording
struct RecentRecording: Codable, Identifiable {
  let id: UUID
  let date: Date
  let duration: TimeInterval
  let screenVideoPath: String
  let cameraVideoPath: String
  let micAudioPath: String
  let systemAudioPath: String

  var formattedDate: String {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter.string(from: date)
  }

  var formattedDuration: String {
    let minutes = Int(duration) / 60
    let seconds = Int(duration) % 60
    return String(format: "%d:%02d", minutes, seconds)
  }

  var folderURL: URL? {
    URL(fileURLWithPath: screenVideoPath).deletingLastPathComponent()
  }
}

/// Coordinates screen and camera capture, managing state and file output
@Observable
@MainActor
final class RecordingCoordinator {
  var isRecording = false
  var recordingDuration: TimeInterval = 0
  var outputDirectory: URL
  var statusMessage: String = "Ready"
  var lastError: String?
  var recentRecordings: [RecentRecording] = []

  /// Preview layout (only relevant when screen region is selected)
  var selectedLayout: PreviewLayout = .pip {
    didSet {
      UserDefaults.standard.set(selectedLayout.rawValue, forKey: "selectedLayout")
    }
  }

  /// PiP corner position
  var pipCorner: PiPCorner = .bottomRight {
    didSet {
      UserDefaults.standard.set(pipCorner.rawValue, forKey: "pipCorner")
    }
  }

  /// PiP size preset
  enum PiPSize: String, CaseIterable, Identifiable {
    case small = "Small"
    case large = "Large"

    var id: String { rawValue }
    var scale: CGFloat {
      switch self {
      case .small: return 0.22
      case .large: return 0.35
      }
    }
  }

  var pipSize: PiPSize = .small {
    didSet {
      UserDefaults.standard.set(pipSize.rawValue, forKey: "pipSize")
    }
  }

  /// Camera zoom/crop settings
  var cameraZoom: CGFloat = 1.0 {
    didSet {
      UserDefaults.standard.set(cameraZoom, forKey: "cameraZoom")
    }
  }

  var cameraPanX: CGFloat = 0 {
    didSet {
      UserDefaults.standard.set(cameraPanX, forKey: "cameraPanX")
    }
  }

  var cameraPanY: CGFloat = 0 {
    didSet {
      UserDefaults.standard.set(cameraPanY, forKey: "cameraPanY")
    }
  }

  /// Reset camera crop to defaults
  func resetCameraCrop() {
    cameraZoom = 1.0
    cameraPanX = 0
    cameraPanY = 0
  }

  let screenCapture = ScreenCapture()
  let cameraCapture = CameraCapture()
  let regionSelector = RegionSelectorController()

  private var recordingTimer: Timer?
  private var recordingStartTime: Date?
  private var currentRecordingPaths: (screen: String, camera: String, mic: String, system: String)?

  /// Computed property that checks if recording can start
  var canRecord: Bool {
    let hasRegion = regionSelector.selectedRegion != nil
    let hasScreen = screenCapture.hasPermission
    let hasCam = cameraCapture.hasCameraPermission
    return hasRegion && hasScreen && hasCam
  }

  init() {
    /// Default to Movies folder
    let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first!
    let outputFolder = movies.appending(path: "DualRecorder")

    /// Create folder if needed
    try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

    outputDirectory = outputFolder
    Log.info("RecordingCoordinator initialized. Output: \(outputFolder.path)", category: Log.general)

    /// Load saved layout preference
    if let savedLayout = UserDefaults.standard.string(forKey: "selectedLayout"),
       let layout = PreviewLayout(rawValue: savedLayout)
    {
      selectedLayout = layout
    }

    /// Load saved PiP corner
    if let savedCorner = UserDefaults.standard.string(forKey: "pipCorner"),
       let corner = PiPCorner(rawValue: savedCorner)
    {
      pipCorner = corner
    }

    /// Load saved PiP size
    if let savedPipSize = UserDefaults.standard.string(forKey: "pipSize"),
       let size = PiPSize(rawValue: savedPipSize)
    {
      pipSize = size
    }

    /// Load saved camera zoom/pan
    let savedZoom = UserDefaults.standard.double(forKey: "cameraZoom")
    if savedZoom > 0 {
      cameraZoom = savedZoom
    }
    cameraPanX = UserDefaults.standard.double(forKey: "cameraPanX")
    cameraPanY = UserDefaults.standard.double(forKey: "cameraPanY")

    /// Load recent recordings from UserDefaults
    loadRecentRecordings()
  }

  private func loadRecentRecordings() {
    guard let data = UserDefaults.standard.data(forKey: "recentRecordings"),
          let recordings = try? JSONDecoder().decode([RecentRecording].self, from: data)
    else {
      return
    }
    /// Filter out recordings whose files no longer exist
    recentRecordings = recordings.filter { recording in
      FileManager.default.fileExists(atPath: recording.screenVideoPath)
    }
  }

  private func saveRecentRecordings() {
    guard let data = try? JSONEncoder().encode(recentRecordings) else {
      return
    }
    UserDefaults.standard.set(data, forKey: "recentRecordings")
  }

  func revealRecordingInFinder(_ recording: RecentRecording) {
    guard let url = recording.folderURL else {
      return
    }
    NSWorkspace.shared.selectFile(recording.screenVideoPath, inFileViewerRootedAtPath: url.path)
  }

  /// Start screen preview for selected region
  func startScreenPreview() async {
    guard let region = regionSelector.selectedRegion else {
      Log.debug("No region selected, skipping screen preview", category: Log.screen)
      return
    }

    do {
      try await screenCapture.startPreview(region: region)
    } catch {
      Log.error("Failed to start screen preview: \(error.localizedDescription)", category: Log.screen)
      lastError = error.localizedDescription
    }
  }

  /// Stop screen preview
  func stopScreenPreview() async {
    await screenCapture.stopPreview()
  }

  func deleteRecording(_ recording: RecentRecording) {
    recentRecordings.removeAll { $0.id == recording.id }
    saveRecentRecordings()
  }

  /// Initialize all capture systems and check permissions
  func initialize() async {
    Log.info("Initializing capture systems...", category: Log.general)
    statusMessage = "Checking permissions..."

    /// Check permissions in parallel
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        await self.screenCapture.checkPermission()
      }
      group.addTask {
        await self.cameraCapture.checkPermissions()
      }
    }

    /// Log permission status
    Log.info("Permissions - Screen: \(screenCapture.hasPermission), Camera: \(cameraCapture.hasCameraPermission), Mic: \(cameraCapture.hasMicrophonePermission)", category: Log.general)

    /// Setup camera for preview if camera permission is granted (independent of screen)
    if cameraCapture.hasCameraPermission {
      do {
        try cameraCapture.setupSession()
        Log.info("Camera session setup complete", category: Log.camera)
      } catch {
        Log.error("Camera setup error: \(error.localizedDescription)", category: Log.camera)
        lastError = error.localizedDescription
      }
    }

    /// Update status based on all permissions
    if screenCapture.hasPermission,
       cameraCapture.hasCameraPermission,
       cameraCapture.hasMicrophonePermission
    {
      statusMessage = "Ready to record"
    } else {
      var missing: [String] = []
      if !screenCapture.hasPermission {
        missing.append("Screen")
      }
      if !cameraCapture.hasCameraPermission {
        missing.append("Camera")
      }
      if !cameraCapture.hasMicrophonePermission {
        missing.append("Mic")
      }
      statusMessage = "Missing: \(missing.joined(separator: ", "))"
      lastError = "Go to System Settings > Privacy & Security and enable: \(missing.joined(separator: ", "))"
      Log.error("Missing permissions: \(missing.joined(separator: ", "))", category: Log.general)
    }
  }

  /// Start recording both screen and camera
  func startRecording() async {
    guard !isRecording else {
      Log.debug("Already recording, ignoring start request", category: Log.general)
      return
    }

    guard let region = regionSelector.selectedRegion else {
      statusMessage = "Please select a screen region first"
      Log.error("No region selected", category: Log.general)
      return
    }

    Log.info("=== STARTING RECORDING ===", category: Log.general)
    Log.info("Region: \(region)", category: Log.general)
    Log.info("Output directory: \(outputDirectory.path)", category: Log.general)

    /// Stop preview stream (recording stream will provide preview frames)
    await screenCapture.stopPreview()

    /// Reset stats
    recordingStats.reset()
    recordingStats.startTime = Date()

    statusMessage = "Starting capture..."
    lastError = nil

    /// Generate timestamp for file names (same format as capture classes)
    let timestamp = ISO8601DateFormatter().string(from: Date()).replacing(":", with: "-")
    currentRecordingPaths = (
      screen: outputDirectory.appending(path: "screen_\(timestamp).mp4").path,
      camera: outputDirectory.appending(path: "camera_\(timestamp).mp4").path,
      mic: outputDirectory.appending(path: "mic_audio_\(timestamp).m4a").path,
      system: outputDirectory.appending(path: "system_audio_\(timestamp).m4a").path
    )

    do {
      /// Start both captures
      try await screenCapture.startCapture(region: region, outputDir: outputDirectory)
      try cameraCapture.startCapture(outputDir: outputDirectory)

      isRecording = true
      recordingStartTime = Date()
      startTimer()
      statusMessage = "Recording..."

      Log.info("Recording started successfully", category: Log.general)
    } catch {
      statusMessage = "Failed to start recording"
      lastError = error.localizedDescription
      Log.error("Failed to start recording: \(error.localizedDescription)", category: Log.general)
      recordingStats.errors.append("Start error: \(error.localizedDescription)")
      currentRecordingPaths = nil

      /// Cleanup partial starts
      await stopRecording()
    }
  }

  /// Stop recording
  func stopRecording() async {
    guard isRecording else {
      Log.debug("Not recording, ignoring stop request", category: Log.general)
      return
    }

    Log.info("=== STOPPING RECORDING ===", category: Log.general)
    statusMessage = "Stopping capture..."

    let finalDuration = recordingDuration
    stopTimer()

    /// Stop both captures
    await screenCapture.stopCapture()
    await cameraCapture.stopCapture()

    isRecording = false
    recordingStartTime = nil

    /// Save to recent recordings
    if let paths = currentRecordingPaths,
       FileManager.default.fileExists(atPath: paths.screen)
    {
      let recording = RecentRecording(
        id: UUID(),
        date: Date(),
        duration: finalDuration,
        screenVideoPath: paths.screen,
        cameraVideoPath: paths.camera,
        micAudioPath: paths.mic,
        systemAudioPath: paths.system
      )
      recentRecordings.insert(recording, at: 0)
      /// Keep only last 10 recordings
      if recentRecordings.count > 10 {
        recentRecordings = Array(recentRecordings.prefix(10))
      }
      saveRecentRecordings()
      Log.info("Recording added to recent list", category: Log.general)
    }
    currentRecordingPaths = nil

    /// Log final stats
    let summary = recordingStats.summary()
    Log.info(summary, category: Log.general)
    print(summary)

    /// Restart screen preview if region is still selected
    if regionSelector.selectedRegion != nil {
      await startScreenPreview()
    }

    statusMessage = "Recording saved"
    Log.info("Recording stopped", category: Log.general)
  }

  /// Select output directory
  func selectOutputDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    panel.message = "Select output folder for recordings"

    if panel.runModal() == .OK,
       let url = panel.url
    {
      outputDirectory = url
      Log.info("Output directory changed to: \(url.path)", category: Log.general)
    }
  }

  /// Open output directory in Finder
  func openOutputDirectory() {
    NSWorkspace.shared.open(outputDirectory)
  }

  private func startTimer() {
    recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self,
              let start = self.recordingStartTime
        else {
          return
        }
        self.recordingDuration = Date().timeIntervalSince(start)
      }
    }
  }

  private func stopTimer() {
    recordingTimer?.invalidate()
    recordingTimer = nil
    recordingDuration = 0
  }

  /// Format duration for display
  var formattedDuration: String {
    let minutes = Int(recordingDuration) / 60
    let seconds = Int(recordingDuration) % 60
    let tenths = Int((recordingDuration.truncatingRemainder(dividingBy: 1)) * 10)
    return String(format: "%02d:%02d.%d", minutes, seconds, tenths)
  }
}

// MARK: - Test Helpers

extension RecordingCoordinator {
  /// Quick test: Record for N seconds and stop
  func testRecording(duration: TimeInterval) async {
    Log.info("=== TEST MODE: Recording for \(duration) seconds ===", category: Log.general)

    await startRecording()

    guard isRecording else {
      Log.error("Test recording failed to start", category: Log.general)
      return
    }

    try? await Task.sleep(for: .seconds(duration))

    await stopRecording()

    Log.info("=== TEST COMPLETE ===", category: Log.general)
  }

  /// Print current state for debugging
  func printDebugState() {
    print("""
    === Debug State ===
    Recording: \(isRecording)
    Duration: \(formattedDuration)
    Screen capturing: \(screenCapture.isCapturing)
    Camera capturing: \(cameraCapture.isCapturing)
    Selected region: \(regionSelector.selectedRegion?.debugDescription ?? "none")
    Output: \(outputDirectory.path)
    Screen permission: \(screenCapture.hasPermission)
    Camera permission: \(cameraCapture.hasCameraPermission)
    Mic permission: \(cameraCapture.hasMicrophonePermission)
    Cameras: \(cameraCapture.availableCameras.map { $0.localizedName })
    Mics: \(cameraCapture.availableMicrophones.map { $0.localizedName })
    ===================
    """)
  }
}
