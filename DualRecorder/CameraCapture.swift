import Foundation
import AVFoundation
import CoreMedia

/// Handles camera video and microphone audio capture via AVFoundation
@Observable
@MainActor
final class CameraCapture {
  var availableCameras: [AVCaptureDevice] = []
  var availableMicrophones: [AVCaptureDevice] = []
  var selectedCamera: AVCaptureDevice? {
    didSet {
      if oldValue?.uniqueID != selectedCamera?.uniqueID {
        if let id = selectedCamera?.uniqueID {
          UserDefaults.standard.set(id, forKey: "selectedCameraID")
        }
        if captureSession != nil {
          reconfigureSession()
        }
      }
    }
  }
  var selectedMicrophone: AVCaptureDevice? {
    didSet {
      if oldValue?.uniqueID != selectedMicrophone?.uniqueID {
        if let id = selectedMicrophone?.uniqueID {
          UserDefaults.standard.set(id, forKey: "selectedMicrophoneID")
        }
        if captureSession != nil {
          reconfigureSession()
        }
      }
    }
  }
  var isCapturing = false
  var hasCameraPermission = false
  var hasMicrophonePermission = false
  var previewLayer: AVCaptureVideoPreviewLayer?
  var micLevel: Float = 0.0
  var isPreviewRunning = false
  var isPreviewFlipped: Bool = UserDefaults.standard.bool(forKey: "isPreviewFlipped") {
    didSet {
      UserDefaults.standard.set(isPreviewFlipped, forKey: "isPreviewFlipped")
    }
  }

  private var captureSession: AVCaptureSession?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var audioOutput: AVCaptureAudioDataOutput?
  private var sampleBufferDelegate: SampleBufferDelegate?

  /// Writers
  private var videoWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var audioWriter: AVAssetWriter?
  private var audioInput: AVAssetWriterInput?

  private var videoURL: URL?
  private var audioURL: URL?

  private var isWritingVideo = false
  private var isWritingAudio = false
  private var audioBufferCount = 0

  private let sessionQueue = DispatchQueue(label: "com.dualrecorder.camera.session")
  private let videoOutputQueue = DispatchQueue(label: "com.dualrecorder.camera.video")
  private let audioOutputQueue = DispatchQueue(label: "com.dualrecorder.camera.audio")

  init() {
    Log.info("CameraCapture initialized", category: Log.camera)
  }

  /// Toggle horizontal flip on preview
  func togglePreviewFlip() {
    isPreviewFlipped.toggle()
    Log.info("Preview flip toggled: \(isPreviewFlipped)", category: Log.camera)
  }

  /// Check and request camera/microphone permissions
  func checkPermissions() async {
    Log.info("Checking camera and microphone permissions...", category: Log.camera)

    /// Camera permission
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      hasCameraPermission = true
      Log.info("Camera permission already granted", category: Log.camera)

    case .notDetermined:
      hasCameraPermission = await AVCaptureDevice.requestAccess(for: .video)
      Log.info("Camera permission request result: \(hasCameraPermission)", category: Log.camera)

    default:
      hasCameraPermission = false
      Log.error("Camera permission denied", category: Log.camera)
    }

    /// Microphone permission
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      hasMicrophonePermission = true
      Log.info("Microphone permission already granted", category: Log.audio)

    case .notDetermined:
      hasMicrophonePermission = await AVCaptureDevice.requestAccess(for: .audio)
      Log.info("Microphone permission request result: \(hasMicrophonePermission)", category: Log.audio)

    default:
      hasMicrophonePermission = false
      Log.error("Microphone permission denied", category: Log.audio)
    }

    if hasCameraPermission {
      await discoverDevices()
    }
  }

  /// Discover available cameras and microphones
  func discoverDevices() async {
    Log.info("Discovering capture devices...", category: Log.camera)

    /// Discover cameras
    let videoDiscovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .external],
      mediaType: .video,
      position: .unspecified
    )
    availableCameras = videoDiscovery.devices
    Log.info("Found \(availableCameras.count) cameras:", category: Log.camera)
    for camera in availableCameras {
      Log.debug("  - \(camera.localizedName) (\(camera.uniqueID))", category: Log.camera)
    }

    /// Discover microphones
    let audioDiscovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone],
      mediaType: .audio,
      position: .unspecified
    )
    availableMicrophones = audioDiscovery.devices
    Log.info("Found \(availableMicrophones.count) microphones:", category: Log.audio)
    for mic in availableMicrophones {
      Log.debug("  - \(mic.localizedName) (\(mic.uniqueID))", category: Log.audio)
    }

    /// Restore saved preferences or select defaults
    let savedCameraID = UserDefaults.standard.string(forKey: "selectedCameraID")
    let savedMicID = UserDefaults.standard.string(forKey: "selectedMicrophoneID")

    if selectedCamera == nil {
      if let savedID = savedCameraID,
         let savedCamera = availableCameras.first(where: { $0.uniqueID == savedID })
      {
        selectedCamera = savedCamera
        Log.info("Restored saved camera: \(savedCamera.localizedName)", category: Log.camera)
      } else {
        selectedCamera = availableCameras.first
        if let cam = selectedCamera {
          Log.info("Default camera selected: \(cam.localizedName)", category: Log.camera)
        }
      }
    }

    if selectedMicrophone == nil {
      if let savedID = savedMicID,
         let savedMic = availableMicrophones.first(where: { $0.uniqueID == savedID })
      {
        selectedMicrophone = savedMic
        Log.info("Restored saved microphone: \(savedMic.localizedName)", category: Log.audio)
      } else {
        selectedMicrophone = availableMicrophones.first
        if let mic = selectedMicrophone {
          Log.info("Default microphone selected: \(mic.localizedName)", category: Log.audio)
        }
      }
    }
  }

  /// Setup the capture session (call before startCapture for preview)
  func setupSession() throws {
    Log.info("Setting up capture session...", category: Log.camera)

    guard let camera = selectedCamera else {
      throw CameraCaptureError.noCamera
    }

    let session = AVCaptureSession()
    session.beginConfiguration()
    session.sessionPreset = .high

    /// Add camera input
    let videoInput = try AVCaptureDeviceInput(device: camera)
    if session.canAddInput(videoInput) {
      session.addInput(videoInput)
      Log.debug("Camera input added: \(camera.localizedName)", category: Log.camera)
    } else {
      throw CameraCaptureError.cannotAddInput("camera")
    }

    /// Add microphone input
    if let mic = selectedMicrophone {
      let audioInput = try AVCaptureDeviceInput(device: mic)
      if session.canAddInput(audioInput) {
        session.addInput(audioInput)
        Log.debug("Microphone input added: \(mic.localizedName)", category: Log.audio)
      }
    }

    /// Create delegate for sample buffer callbacks
    let delegate = SampleBufferDelegate { [weak self] sampleBuffer, isVideo in
      Task { @MainActor in
        self?.handleSampleBuffer(sampleBuffer, isVideo: isVideo)
      }
    }
    sampleBufferDelegate = delegate

    /// Add video output
    let videoOut = AVCaptureVideoDataOutput()
    videoOut.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]
    videoOut.setSampleBufferDelegate(delegate, queue: videoOutputQueue)
    if session.canAddOutput(videoOut) {
      session.addOutput(videoOut)
      videoOutput = videoOut
      Log.debug("Video output added", category: Log.camera)
    }

    /// Add audio output
    let audioOut = AVCaptureAudioDataOutput()
    audioOut.setSampleBufferDelegate(delegate, queue: audioOutputQueue)
    if session.canAddOutput(audioOut) {
      session.addOutput(audioOut)
      audioOutput = audioOut
      Log.debug("Audio output added", category: Log.audio)
    }

    session.commitConfiguration()
    captureSession = session

    /// Create preview layer and set it immediately
    let preview = AVCaptureVideoPreviewLayer(session: session)
    preview.videoGravity = .resizeAspectFill
    self.previewLayer = preview
    Log.info("Preview layer created", category: Log.camera)

    /// Start the session for preview
    sessionQueue.async { [weak self] in
      Log.info("Starting capture session on background thread...", category: Log.camera)
      session.startRunning()
      let running = session.isRunning
      Log.info("Session.startRunning() completed, isRunning: \(running)", category: Log.camera)

      Task { @MainActor in
        self?.isPreviewRunning = running
        Log.info("Preview session state updated: \(running)", category: Log.camera)
      }
    }

    Log.info("Capture session configured successfully", category: Log.camera)
  }

  /// Start preview only (no recording)
  func startPreview() {
    guard let session = captureSession,
          !session.isRunning
    else {
      return
    }

    sessionQueue.async { [weak self] in
      session.startRunning()

      Task { @MainActor in
        self?.isPreviewRunning = session.isRunning
        Log.info("Preview started", category: Log.camera)
      }
    }
  }

  /// Stop preview
  func stopPreview() {
    guard let session = captureSession,
          session.isRunning,
          !isCapturing
    else {
      return
    }

    sessionQueue.async { [weak self] in
      session.stopRunning()

      Task { @MainActor in
        self?.isPreviewRunning = false
        Log.info("Preview stopped", category: Log.camera)
      }
    }
  }

  /// Reconfigure session when camera or microphone changes
  private func reconfigureSession() {
    guard let session = captureSession else {
      return
    }

    Log.info("Reconfiguring capture session...", category: Log.camera)

    /// Reset mic level and audio buffer count
    audioBufferCount = 0
    micLevel = 0.0

    sessionQueue.async { [weak self] in
      guard let self else {
        return
      }

      session.beginConfiguration()

      /// Remove all existing inputs
      for input in session.inputs {
        session.removeInput(input)
        Log.debug("Removed input: \(input)", category: Log.camera)
      }

      /// Add camera input if selected
      if let camera = self.selectedCamera {
        do {
          let videoInput = try AVCaptureDeviceInput(device: camera)
          if session.canAddInput(videoInput) {
            session.addInput(videoInput)
            Log.info("Added camera input: \(camera.localizedName)", category: Log.camera)
          }
        } catch {
          Log.error("Failed to add camera input: \(error.localizedDescription)", category: Log.camera)
        }
      }

      /// Add microphone input if selected
      if let mic = self.selectedMicrophone {
        do {
          let audioInput = try AVCaptureDeviceInput(device: mic)
          if session.canAddInput(audioInput) {
            session.addInput(audioInput)
            Log.info("Added microphone input: \(mic.localizedName)", category: Log.audio)
          }
        } catch {
          Log.error("Failed to add microphone input: \(error.localizedDescription)", category: Log.audio)
        }
      }

      session.commitConfiguration()
      Log.info("Session reconfiguration complete", category: Log.camera)
    }
  }

  /// Start the capture session and begin writing to files
  func startCapture(outputDir: URL) throws {
    guard let session = captureSession else {
      throw CameraCaptureError.noSession
    }

    Log.info("Starting camera capture...", category: Log.camera)

    /// Setup output URLs
    let timestamp = ISO8601DateFormatter().string(from: Date()).replacing(":", with: "-")
    videoURL = outputDir.appending(path: "camera_\(timestamp).mp4")
    audioURL = outputDir.appending(path: "mic_audio_\(timestamp).m4a")

    Log.info("Camera video output: \(videoURL?.path ?? "nil")", category: Log.camera)
    Log.info("Mic audio output: \(audioURL?.path ?? "nil")", category: Log.audio)

    /// Get video dimensions from camera
    var videoWidth = 1920
    var videoHeight = 1080
    if let camera = selectedCamera {
      let format = camera.activeFormat
      let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
      videoWidth = Int(dims.width)
      videoHeight = Int(dims.height)
      Log.debug("Camera resolution: \(videoWidth)x\(videoHeight)", category: Log.camera)
    }

    try setupVideoWriter(width: videoWidth, height: videoHeight)
    try setupAudioWriter()

    /// Session should already be running from preview, but ensure it is
    if !session.isRunning {
      sessionQueue.async {
        session.startRunning()
      }
    }

    isCapturing = true
    Log.info("Camera capture started, session running: \(session.isRunning)", category: Log.camera)
  }

  /// Stop capturing (keeps session running for preview)
  func stopCapture() async {
    Log.info("Stopping camera capture...", category: Log.camera)

    /// Don't stop the session - keep it running for preview
    /// Just stop writing to files
    isCapturing = false

    await finalizeWriters()

    Log.info("Camera capture stopped. Frame count: \(recordingStats.cameraFrameCount)", category: Log.camera)
    Log.info("Preview session still running: \(captureSession?.isRunning ?? false)", category: Log.camera)
  }

  private func setupVideoWriter(width: Int, height: Int) throws {
    guard let url = videoURL else {
      return
    }

    try? FileManager.default.removeItem(at: url)

    videoWriter = try AVAssetWriter(url: url, fileType: .mp4)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 8_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        AVVideoMaxKeyFrameIntervalKey: 30
      ]
    ]

    videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput?.expectsMediaDataInRealTime = true

    if let input = videoInput,
       videoWriter?.canAdd(input) == true
    {
      videoWriter?.add(input)
    }

    videoWriter?.startWriting()
    isWritingVideo = false
    Log.info("Camera video writer ready", category: Log.writer)
  }

  private func setupAudioWriter() throws {
    guard let url = audioURL else {
      return
    }

    try? FileManager.default.removeItem(at: url)

    audioWriter = try AVAssetWriter(url: url, fileType: .m4a)

    let audioSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 48000,
      AVNumberOfChannelsKey: 1,
      AVEncoderBitRateKey: 128000
    ]

    audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput?.expectsMediaDataInRealTime = true

    if let input = audioInput,
       audioWriter?.canAdd(input) == true
    {
      audioWriter?.add(input)
    }

    audioWriter?.startWriting()
    isWritingAudio = false
    Log.info("Mic audio writer ready", category: Log.writer)
  }

  private func finalizeWriters() async {
    Log.info("Finalizing camera capture writers...", category: Log.writer)

    videoInput?.markAsFinished()
    audioInput?.markAsFinished()

    if let writer = videoWriter {
      await writer.finishWriting()
      if let error = writer.error {
        Log.error("Camera video writer error: \(error.localizedDescription)", category: Log.writer)
      } else {
        Log.info("Camera video file written: \(videoURL?.path ?? "unknown")", category: Log.writer)
      }
    }

    if let writer = audioWriter {
      await writer.finishWriting()
      if let error = writer.error {
        Log.error("Mic audio writer error: \(error.localizedDescription)", category: Log.writer)
      } else {
        Log.info("Mic audio file written: \(audioURL?.path ?? "unknown")", category: Log.writer)
      }
    }

    videoWriter = nil
    audioWriter = nil
    videoInput = nil
    audioInput = nil
    isWritingVideo = false
    isWritingAudio = false
  }

  // MARK: - Sample Buffer Handling

  private func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer, isVideo: Bool) {
    guard CMSampleBufferDataIsReady(sampleBuffer) else {
      return
    }

    let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

    if isVideo {
      handleVideoBuffer(sampleBuffer, timestamp: timestamp)
    } else {
      handleAudioBuffer(sampleBuffer, timestamp: timestamp)
    }
  }

  private func handleVideoBuffer(_ sampleBuffer: CMSampleBuffer, timestamp: CMTime) {
    guard let videoInput = videoInput,
          let videoWriter = videoWriter
    else {
      return
    }

    if !isWritingVideo {
      videoWriter.startSession(atSourceTime: timestamp)
      isWritingVideo = true
      Log.info("Camera video session started at \(timestamp.seconds)s", category: Log.writer)
    }

    if videoInput.isReadyForMoreMediaData {
      if videoInput.append(sampleBuffer) {
        recordingStats.cameraFrameCount += 1
        Log.frameCount("Camera", count: recordingStats.cameraFrameCount, category: Log.camera)
      } else {
        Log.error("Failed to append camera video buffer", category: Log.writer)
      }
    }
  }

  private func handleAudioBuffer(_ sampleBuffer: CMSampleBuffer, timestamp: CMTime) {
    /// Always update mic level for the meter (even when not recording)
    updateMicLevel(from: sampleBuffer)

    guard let audioInput = audioInput,
          let audioWriter = audioWriter
    else {
      return
    }

    if !isWritingAudio {
      audioWriter.startSession(atSourceTime: timestamp)
      isWritingAudio = true
      Log.info("Mic audio session started at \(timestamp.seconds)s", category: Log.writer)
    }

    if audioInput.isReadyForMoreMediaData {
      if audioInput.append(sampleBuffer) {
        recordingStats.micSampleCount += 1
        if recordingStats.micSampleCount % 100 == 0 {
          Log.debug("Mic audio samples: \(recordingStats.micSampleCount)", category: Log.audio)
        }
      } else {
        Log.error("Failed to append mic audio buffer", category: Log.writer)
      }
    }
  }

  private func updateMicLevel(from sampleBuffer: CMSampleBuffer) {
    audioBufferCount += 1

    /// Log every 50 buffers to see if we're receiving audio
    if audioBufferCount % 50 == 0 {
      Log.debug("Audio buffer received #\(audioBufferCount)", category: Log.audio)
    }

    guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
      Log.debug("No block buffer in audio sample", category: Log.audio)
      return
    }

    var length = 0
    var dataPointer: UnsafeMutablePointer<Int8>?
    let status = CMBlockBufferGetDataPointer(
      blockBuffer,
      atOffset: 0,
      lengthAtOffsetOut: nil,
      totalLengthOut: &length,
      dataPointerOut: &dataPointer
    )

    guard status == kCMBlockBufferNoErr,
          let data = dataPointer,
          length > 0
    else {
      Log.debug("Failed to get audio data pointer, status: \(status), length: \(length)", category: Log.audio)
      return
    }

    /// Get the format description to determine sample format
    guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else {
      Log.debug("No format description", category: Log.audio)
      return
    }

    let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee

    /// Log format info once
    if audioBufferCount == 1 {
      if let asbd = asbd {
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
        Log.info("Audio format: \(asbd.mFormatID), sampleRate: \(asbd.mSampleRate), channels: \(asbd.mChannelsPerFrame), bitsPerChannel: \(asbd.mBitsPerChannel), bytesPerFrame: \(asbd.mBytesPerFrame), formatFlags: \(asbd.mFormatFlags), isFloat: \(isFloat), isNonInterleaved: \(isNonInterleaved), isBigEndian: \(isBigEndian)", category: Log.audio)
      }
      Log.info("Audio buffer length: \(length) bytes", category: Log.audio)
    }

    /// Calculate RMS based on actual format
    var rms: Float = 0

    if let asbd = asbd {
      let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
      let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

      if isNonInterleaved,
         isFloat,
         asbd.mBitsPerChannel == 32
      {
        /// Non-interleaved 32-bit float - each channel in separate plane
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        let sampleCount = min(numSamples, length / 4)

        guard sampleCount > 0 else {
          return
        }

        let samples = UnsafeBufferPointer(
          start: UnsafePointer<Float>(OpaquePointer(data)),
          count: sampleCount
        )
        var sum: Float = 0
        var maxSample: Float = 0
        for sample in samples {
          if sample.isFinite && abs(sample) <= 1.0 {
            sum += sample * sample
            maxSample = max(maxSample, abs(sample))
          }
        }
        rms = sqrt(sum / Float(sampleCount))

        /// Log first few samples once
        if audioBufferCount == 1 {
          let firstFew = Array(samples.prefix(10))
          Log.info("numSamples: \(numSamples), sampleCount: \(sampleCount)", category: Log.audio)
          Log.info("First 10 float samples: \(firstFew), max: \(maxSample)", category: Log.audio)
        }
      } else if isFloat && asbd.mBitsPerChannel == 32 {
        /// Interleaved 32-bit float samples
        let sampleCount = length / 4

        guard sampleCount > 0 else {
          return
        }

        let samples = UnsafeBufferPointer(
          start: UnsafePointer<Float>(OpaquePointer(data)),
          count: sampleCount
        )
        var sum: Float = 0
        for sample in samples {
          sum += sample * sample
        }
        rms = sqrt(sum / Float(sampleCount))
      } else if asbd.mBitsPerChannel == 16 {
        /// 16-bit integer samples
        let sampleCount = length / 2

        guard sampleCount > 0 else {
          return
        }

        let samples = UnsafeBufferPointer(
          start: UnsafePointer<Int16>(OpaquePointer(data)),
          count: sampleCount
        )
        var sum: Float = 0
        for sample in samples {
          let floatSample = Float(sample) / Float(Int16.max)
          sum += floatSample * floatSample
        }
        rms = sqrt(sum / Float(sampleCount))
      } else {
        /// Fallback: assume 16-bit
        let sampleCount = length / 2

        guard sampleCount > 0 else {
          return
        }

        let samples = UnsafeBufferPointer(
          start: UnsafePointer<Int16>(OpaquePointer(data)),
          count: sampleCount
        )
        var sum: Float = 0
        for sample in samples {
          let floatSample = Float(sample) / Float(Int16.max)
          sum += floatSample * floatSample
        }
        rms = sqrt(sum / Float(sampleCount))
      }
    }

    /// Sanity check
    guard rms.isFinite else {
      return
    }

    /// Convert to 0-1 range with some amplification for visibility
    let level = min(1.0, max(0.0, rms * 5.0))

    /// Log level periodically
    if audioBufferCount % 50 == 0 {
      Log.debug("Audio RMS: \(rms), level: \(level), current micLevel: \(self.micLevel)", category: Log.audio)
    }

    /// Smooth the level changes (decay faster than rise)
    if level > self.micLevel {
      self.micLevel = self.micLevel * 0.5 + level * 0.5
    } else {
      self.micLevel = self.micLevel * 0.9 + level * 0.1
    }
  }
}

// MARK: - Sample Buffer Delegate

/// Separate delegate class for AVFoundation callbacks (requires NSObject)
private final class SampleBufferDelegate: NSObject,
  AVCaptureVideoDataOutputSampleBufferDelegate,
  AVCaptureAudioDataOutputSampleBufferDelegate
{
  private let handler: (CMSampleBuffer, Bool) -> Void

  init(handler: @escaping (CMSampleBuffer, Bool) -> Void) {
    self.handler = handler
    super.init()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let isVideo = output is AVCaptureVideoDataOutput
    handler(sampleBuffer, isVideo)
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didDrop sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let isVideo = output is AVCaptureVideoDataOutput
    Log.debug("Dropped frame from \(isVideo ? "camera" : "mic")", category: Log.camera)
  }
}

// MARK: - Errors

enum CameraCaptureError: LocalizedError {
  case noCamera
  case noSession
  case cannotAddInput(String)

  var errorDescription: String? {
    switch self {
    case .noCamera:
      return "No camera selected"

    case .noSession:
      return "Capture session not initialized"

    case .cannotAddInput(let type):
      return "Cannot add \(type) input to session"
    }
  }
}
