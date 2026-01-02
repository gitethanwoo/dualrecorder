import Foundation
import os.log

/// Centralized logging for DualRecorder
/// Filter in Console.app with: subsystem:com.dualrecorder
enum Log {
  private static let subsystem = "com.dualrecorder"
  private static let logFile = "/tmp/dualrecorder_debug.log"

  static let general = Logger(subsystem: subsystem, category: "general")
  static let screen = Logger(subsystem: subsystem, category: "screen")
  static let camera = Logger(subsystem: subsystem, category: "camera")
  static let audio = Logger(subsystem: subsystem, category: "audio")
  static let writer = Logger(subsystem: subsystem, category: "writer")
  static let ui = Logger(subsystem: subsystem, category: "ui")

  private static func writeToFile(_ message: String) {
    let timestamp = ISO8601DateFormatter().string(from: Date())
    let formatted = "[\(timestamp)] \(message)\n"

    guard let data = formatted.data(using: .utf8) else {
      return
    }

    if FileManager.default.fileExists(atPath: logFile) {
      if let handle = FileHandle(forWritingAtPath: logFile) {
        handle.seekToEndOfFile()
        handle.write(data)
        handle.closeFile()
      }
    } else {
      FileManager.default.createFile(atPath: logFile, contents: data)
    }
  }

  /// Quick debug print that also goes to console (for development)
  static func debug(_ message: String, category: Logger = general) {
    let formatted = "DEBUG: \(message)"
    print(formatted)
    writeToFile(formatted)
    category.debug("\(message)")
  }

  static func info(_ message: String, category: Logger = general) {
    let formatted = "INFO: \(message)"
    print(formatted)
    writeToFile(formatted)
    category.info("\(message)")
  }

  static func error(_ message: String, category: Logger = general) {
    let formatted = "ERROR: \(message)"
    print(formatted)
    writeToFile(formatted)
    category.error("\(message)")
  }

  static func frameCount(_ source: String, count: Int, category: Logger = general) {
    /// Only print every 30 frames (1 second at 30fps) to avoid spam
    if count % 30 == 0 {
      category.debug("\(source) frame count: \(count)")
      print("[\(source)] frames: \(count)")
    }
  }
}

/// Stats tracker for recording sessions
final class RecordingStats {
  var screenFrameCount: Int = 0
  var cameraFrameCount: Int = 0
  var micSampleCount: Int = 0
  var systemAudioSampleCount: Int = 0
  var startTime: Date?
  var errors: [String] = []

  func reset() {
    screenFrameCount = 0
    cameraFrameCount = 0
    micSampleCount = 0
    systemAudioSampleCount = 0
    startTime = nil
    errors = []
  }

  func summary() -> String {
    let duration = startTime.map { Date().timeIntervalSince($0) } ?? 0
    return """
    === Recording Stats ===
    Duration: \(String(format: "%.1f", duration))s
    Screen frames: \(screenFrameCount) (\(String(format: "%.1f", Double(screenFrameCount) / duration)) fps)
    Camera frames: \(cameraFrameCount) (\(String(format: "%.1f", Double(cameraFrameCount) / duration)) fps)
    Mic samples: \(micSampleCount)
    System audio samples: \(systemAudioSampleCount)
    Errors: \(errors.count)
    \(errors.map { "  - \($0)" }.joined(separator: "\n"))
    =======================
    """
  }
}

/// Global stats instance
let recordingStats = RecordingStats()
