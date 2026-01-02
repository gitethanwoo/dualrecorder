import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia

/// Handles screen capture and system audio via ScreenCaptureKit
@Observable
@MainActor
final class ScreenCapture {
  var availableDisplays: [SCDisplay] = []
  var isCapturing = false
  var hasPermission = false
  var selectedRegion: CGRect?

  /// Preview image updated from stream frames
  var previewImage: CGImage?
  var isPreviewing = false

  private var stream: SCStream?
  private var streamOutput: ScreenCaptureStreamOutput?
  private var streamDelegate: ScreenCaptureStreamDelegate?

  /// Preview-only stream (separate from recording stream)
  private var previewStream: SCStream?
  private var previewStreamOutput: ScreenCaptureStreamOutput?
  private var previewStreamDelegate: ScreenCaptureStreamDelegate?

  /// Writers for video and audio
  private var videoWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var audioWriter: AVAssetWriter?
  private var audioInput: AVAssetWriterInput?

  private var videoURL: URL?
  private var audioURL: URL?

  private var isWritingVideo = false
  private var isWritingAudio = false

  init() {
    Log.info("ScreenCapture initialized", category: Log.screen)
  }

  /// Check and request screen recording permission
  func checkPermission() async {
    Log.info("Checking screen recording permission...", category: Log.screen)

    do {
      /// This will prompt for permission if not granted
      let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
      availableDisplays = content.displays
      hasPermission = true
      Log.info("Screen recording permission granted. Found \(content.displays.count) displays", category: Log.screen)

      for (i, display) in content.displays.enumerated() {
        Log.debug("  Display \(i): \(display.width)x\(display.height)", category: Log.screen)
      }
    } catch {
      hasPermission = false
      Log.error("Screen recording permission denied or error: \(error.localizedDescription)", category: Log.screen)
    }
  }

  /// Start preview-only stream for the selected region
  func startPreview(region: CGRect) async throws {
    guard hasPermission else {
      throw ScreenCaptureError.noPermission
    }

    guard let display = availableDisplays.first else {
      throw ScreenCaptureError.noDisplay
    }

    /// Stop existing preview if any
    await stopPreview()

    Log.info("Starting screen preview - Region: \(region)", category: Log.screen)
    selectedRegion = region

    /// Create content filter
    let filter = SCContentFilter(display: display, excludingWindows: [])

    /// Configure stream for preview (lower quality is fine)
    let config = SCStreamConfiguration()
    config.width = Int(region.width)
    config.height = Int(region.height)
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.showsCursor = true
    config.capturesAudio = false
    config.sourceRect = region

    /// Create delegate
    previewStreamDelegate = ScreenCaptureStreamDelegate()

    /// Create stream
    previewStream = SCStream(filter: filter, configuration: config, delegate: previewStreamDelegate)

    /// Setup output handler that updates previewImage
    previewStreamOutput = ScreenCaptureStreamOutput { [weak self] sampleBuffer, type in
      guard type == .screen else { return }
      self?.updatePreviewImage(from: sampleBuffer)
    }

    guard let previewStreamOutput else {
      throw ScreenCaptureError.captureStartFailed("Failed to create preview stream output")
    }

    try previewStream?.addStreamOutput(previewStreamOutput, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))
    try await previewStream?.startCapture()
    isPreviewing = true
    Log.info("Screen preview started", category: Log.screen)
  }

  /// Stop preview stream
  func stopPreview() async {
    guard isPreviewing else { return }

    Log.info("Stopping screen preview...", category: Log.screen)

    do {
      try await previewStream?.stopCapture()
    } catch {
      Log.error("Error stopping preview stream: \(error.localizedDescription)", category: Log.screen)
    }

    previewStream = nil
    previewStreamOutput = nil
    previewStreamDelegate = nil
    isPreviewing = false
    previewImage = nil
    Log.info("Screen preview stopped", category: Log.screen)
  }

  /// Update preview image from sample buffer (called on background queue)
  private nonisolated func updatePreviewImage(from sampleBuffer: CMSampleBuffer) {
    guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

    let ciImage = CIImage(cvPixelBuffer: imageBuffer)
    let context = CIContext()
    guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }

    Task { @MainActor [weak self] in
      self?.previewImage = cgImage
    }
  }

  /// Start capturing the selected region
  func startCapture(region: CGRect, outputDir: URL) async throws {
    guard hasPermission else {
      throw ScreenCaptureError.noPermission
    }

    guard let display = availableDisplays.first else {
      throw ScreenCaptureError.noDisplay
    }

    Log.info("Starting screen capture - Region: \(region), Display: \(display.width)x\(display.height)", category: Log.screen)

    selectedRegion = region

    /// Setup output URLs
    let timestamp = ISO8601DateFormatter().string(from: Date()).replacing(":", with: "-")
    videoURL = outputDir.appending(path: "screen_\(timestamp).mp4")
    audioURL = outputDir.appending(path: "system_audio_\(timestamp).m4a")

    Log.info("Screen video output: \(videoURL?.path ?? "nil")", category: Log.screen)
    Log.info("System audio output: \(audioURL?.path ?? "nil")", category: Log.screen)

    /// Setup video writer
    try setupVideoWriter(region: region)
    try setupAudioWriter()

    /// Create content filter for the display with region
    let filter = SCContentFilter(display: display, excludingWindows: [])

    /// Configure stream
    let config = SCStreamConfiguration()
    config.width = Int(region.width)
    config.height = Int(region.height)
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.showsCursor = true
    config.capturesAudio = true
    config.sampleRate = 48000
    config.channelCount = 2

    /// Set source rect for region capture
    config.sourceRect = region

    Log.debug("Stream config - Size: \(config.width)x\(config.height), Audio: \(config.capturesAudio)", category: Log.screen)

    /// Create stream delegate
    streamDelegate = ScreenCaptureStreamDelegate()

    /// Create stream
    stream = SCStream(filter: filter, configuration: config, delegate: streamDelegate)

    /// Setup output handler
    streamOutput = ScreenCaptureStreamOutput { [weak self] sampleBuffer, type in
      Task { @MainActor in
        self?.handleSampleBuffer(sampleBuffer, type: type)
      }
    }

    guard let streamOutput else {
      throw ScreenCaptureError.captureStartFailed("Failed to create stream output")
    }

    try stream?.addStreamOutput(streamOutput, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))
    try stream?.addStreamOutput(streamOutput, type: .audio, sampleHandlerQueue: .global(qos: .userInteractive))

    try await stream?.startCapture()
    isCapturing = true
    Log.info("Screen capture started successfully", category: Log.screen)
  }

  /// Stop capturing
  func stopCapture() async {
    Log.info("Stopping screen capture...", category: Log.screen)

    do {
      try await stream?.stopCapture()
    } catch {
      Log.error("Error stopping stream: \(error.localizedDescription)", category: Log.screen)
    }

    stream = nil
    streamOutput = nil
    streamDelegate = nil
    isCapturing = false

    /// Finalize writers
    await finalizeWriters()

    Log.info("Screen capture stopped. Final frame count: \(recordingStats.screenFrameCount)", category: Log.screen)
  }

  private func setupVideoWriter(region: CGRect) throws {
    guard let url = videoURL else {
      return
    }

    /// Remove existing file
    try? FileManager.default.removeItem(at: url)

    videoWriter = try AVAssetWriter(url: url, fileType: .mp4)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: Int(region.width),
      AVVideoHeightKey: Int(region.height),
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 8_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoMaxKeyFrameIntervalKey: 30
      ]
    ]

    videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput?.expectsMediaDataInRealTime = true

    if let videoInput = videoInput,
       videoWriter?.canAdd(videoInput) == true
    {
      videoWriter?.add(videoInput)
      Log.debug("Video writer input added", category: Log.writer)
    }

    videoWriter?.startWriting()
    isWritingVideo = false
    Log.info("Screen video writer ready", category: Log.writer)
  }

  private func setupAudioWriter() throws {
    guard let url = audioURL else {
      return
    }

    /// Remove existing file
    try? FileManager.default.removeItem(at: url)

    audioWriter = try AVAssetWriter(url: url, fileType: .m4a)

    let audioSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 48000,
      AVNumberOfChannelsKey: 2,
      AVEncoderBitRateKey: 128000
    ]

    audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput?.expectsMediaDataInRealTime = true

    if let audioInput = audioInput,
       audioWriter?.canAdd(audioInput) == true
    {
      audioWriter?.add(audioInput)
      Log.debug("Audio writer input added", category: Log.writer)
    }

    audioWriter?.startWriting()
    isWritingAudio = false
    Log.info("System audio writer ready", category: Log.writer)
  }

  private func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
    guard CMSampleBufferDataIsReady(sampleBuffer) else {
      Log.debug("Sample buffer not ready", category: Log.screen)
      return
    }

    let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

    switch type {
    case .screen:
      handleVideoBuffer(sampleBuffer, timestamp: timestamp)

    case .audio:
      handleSystemAudioBuffer(sampleBuffer, timestamp: timestamp)

    case .microphone:
      /// Mic audio handled by CameraCapture, ignore here
      break

    @unknown default:
      Log.debug("Unknown sample buffer type", category: Log.screen)
    }
  }

  private func handleVideoBuffer(_ sampleBuffer: CMSampleBuffer, timestamp: CMTime) {
    /// Update preview image during recording
    updatePreviewImage(from: sampleBuffer)

    guard let videoInput = videoInput,
          let videoWriter = videoWriter
    else {
      return
    }

    if !isWritingVideo {
      videoWriter.startSession(atSourceTime: timestamp)
      isWritingVideo = true
      Log.info("Screen video session started at \(timestamp.seconds)s", category: Log.writer)
    }

    if videoInput.isReadyForMoreMediaData {
      if videoInput.append(sampleBuffer) {
        recordingStats.screenFrameCount += 1
        Log.frameCount("Screen", count: recordingStats.screenFrameCount, category: Log.screen)
      } else {
        Log.error("Failed to append screen video buffer", category: Log.writer)
        if let error = videoWriter.error {
          Log.error("Writer error: \(error.localizedDescription)", category: Log.writer)
        }
      }
    }
  }

  private func handleSystemAudioBuffer(_ sampleBuffer: CMSampleBuffer, timestamp: CMTime) {
    guard let audioInput = audioInput,
          let audioWriter = audioWriter
    else {
      return
    }

    if !isWritingAudio {
      audioWriter.startSession(atSourceTime: timestamp)
      isWritingAudio = true
      Log.info("System audio session started at \(timestamp.seconds)s", category: Log.writer)
    }

    if audioInput.isReadyForMoreMediaData {
      if audioInput.append(sampleBuffer) {
        recordingStats.systemAudioSampleCount += 1
        if recordingStats.systemAudioSampleCount % 100 == 0 {
          Log.debug("System audio samples: \(recordingStats.systemAudioSampleCount)", category: Log.audio)
        }
      } else {
        Log.error("Failed to append system audio buffer", category: Log.writer)
      }
    }
  }

  private func finalizeWriters() async {
    Log.info("Finalizing screen capture writers...", category: Log.writer)

    videoInput?.markAsFinished()
    audioInput?.markAsFinished()

    if let videoWriter = videoWriter {
      await videoWriter.finishWriting()
      if let error = videoWriter.error {
        Log.error("Video writer finish error: \(error.localizedDescription)", category: Log.writer)
      } else {
        Log.info("Screen video file written: \(videoURL?.path ?? "unknown")", category: Log.writer)
      }
    }

    if let audioWriter = audioWriter {
      await audioWriter.finishWriting()
      if let error = audioWriter.error {
        Log.error("Audio writer finish error: \(error.localizedDescription)", category: Log.writer)
      } else {
        Log.info("System audio file written: \(audioURL?.path ?? "unknown")", category: Log.writer)
      }
    }

    videoWriter = nil
    audioWriter = nil
    videoInput = nil
    audioInput = nil
    isWritingVideo = false
    isWritingAudio = false
  }
}

// MARK: - SCStreamDelegate

/// Separate delegate class for SCStream callbacks (requires NSObject)
private final class ScreenCaptureStreamDelegate: NSObject, SCStreamDelegate {
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    Log.error("Screen stream stopped with error: \(error.localizedDescription)", category: Log.screen)
    recordingStats.errors.append("Screen stream error: \(error.localizedDescription)")
  }
}

// MARK: - Stream Output Handler

/// Separate output handler class for SCStream (requires NSObject)
private final class ScreenCaptureStreamOutput: NSObject, SCStreamOutput {
  private let handler: (CMSampleBuffer, SCStreamOutputType) -> Void

  init(handler: @escaping (CMSampleBuffer, SCStreamOutputType) -> Void) {
    self.handler = handler
    super.init()
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
    handler(sampleBuffer, type)
  }
}

// MARK: - Errors

enum ScreenCaptureError: LocalizedError {
  case noPermission
  case noDisplay
  case captureStartFailed(String)

  var errorDescription: String? {
    switch self {
    case .noPermission:
      return "Screen recording permission not granted"

    case .noDisplay:
      return "No display available for capture"

    case .captureStartFailed(let reason):
      return "Failed to start capture: \(reason)"
    }
  }
}
