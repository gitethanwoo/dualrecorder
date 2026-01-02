import SwiftUI
import AppKit

/// A transparent overlay window for selecting a screen region
final class RegionSelectorWindow: NSWindow {
  var onRegionSelected: ((CGRect) -> Void)?
  private var selectionView: RegionSelectionNSView?

  init() {
    /// Get the combined bounds of all screens
    let allScreensFrame = NSScreen.screens.reduce(NSRect.zero) { result, screen in
      result.union(screen.frame)
    }
    let screenFrame = allScreensFrame.isEmpty
      ? NSRect(x: 0, y: 0, width: 1920, height: 1080)
      : allScreensFrame

    super.init(
      contentRect: screenFrame,
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )

    /// Configure window
    isOpaque = false
    backgroundColor = NSColor.black.withAlphaComponent(0.3)
    level = .screenSaver
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    ignoresMouseEvents = false

    /// Create selection view
    let view = RegionSelectionNSView(frame: screenFrame)
    view.onSelectionComplete = { [weak self] rect in
      self?.handleSelection(rect)
    }
    selectionView = view
    contentView = view

    Log.info("RegionSelectorWindow created with frame: \(screenFrame) (spans \(NSScreen.screens.count) screens)", category: Log.ui)
  }

  override var canBecomeKey: Bool { true }

  func show() {
    Log.info("Showing region selector overlay", category: Log.ui)
    makeKeyAndOrderFront(nil)
    selectionView?.reset()
    /// Make the view first responder to receive key events
    makeFirstResponder(selectionView)
  }

  private func handleSelection(_ rect: CGRect) {
    Log.info("Region selected (view coords): \(rect)", category: Log.ui)

    /// Convert from view coordinates to ScreenCaptureKit coordinates
    /// View: origin at bottom-left, Y up
    /// ScreenCaptureKit: origin at top-left of primary display, Y down

    /// Get the total screen space height for Y-flip
    let allScreensFrame = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }

    /// Convert to screen coordinates (flip Y axis relative to total screen space)
    let screenRect = CGRect(
      x: rect.origin.x,
      y: allScreensFrame.maxY - rect.origin.y - rect.height,
      width: rect.width,
      height: rect.height
    )

    Log.info("Screen coordinates: \(screenRect)", category: Log.ui)

    orderOut(nil)
    onRegionSelected?(screenRect)
  }
}

/// NSView that handles mouse drag for region selection
final class RegionSelectionNSView: NSView {
  var onSelectionComplete: ((CGRect) -> Void)?

  private var startPoint: NSPoint?
  private var currentRect: NSRect?
  private var isDragging = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setupTrackingArea()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupTrackingArea()
  }

  private func setupTrackingArea() {
    let trackingArea = NSTrackingArea(
      rect: bounds,
      options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(trackingArea)
  }

  func reset() {
    startPoint = nil
    currentRect = nil
    isDragging = false
    needsDisplay = true
  }

  override func mouseDown(with event: NSEvent) {
    startPoint = convert(event.locationInWindow, from: nil)
    isDragging = true
    Log.debug("Mouse down at: \(startPoint!)", category: Log.ui)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start = startPoint else {
      return
    }

    let current = convert(event.locationInWindow, from: nil)

    /// Calculate rect from start to current
    let x = min(start.x, current.x)
    let y = min(start.y, current.y)
    let width = abs(current.x - start.x)
    let height = abs(current.y - start.y)

    currentRect = NSRect(x: x, y: y, width: width, height: height)
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    isDragging = false

    guard var rect = currentRect else {
      Log.debug("No selection made", category: Log.ui)
      return
    }

    /// Ensure minimum size
    if rect.width < 100 || rect.height < 100 {
      Log.debug("Selection too small: \(rect.width)x\(rect.height)", category: Log.ui)
      reset()
      return
    }

    /// Round to even numbers for video encoding
    rect.origin.x = floor(rect.origin.x / 2) * 2
    rect.origin.y = floor(rect.origin.y / 2) * 2
    rect.size.width = floor(rect.size.width / 2) * 2
    rect.size.height = floor(rect.size.height / 2) * 2

    Log.info("Selection complete: \(rect)", category: Log.ui)
    onSelectionComplete?(rect)
  }

  override func keyDown(with event: NSEvent) {
    /// ESC to cancel
    if event.keyCode == 53 {
      Log.info("Selection cancelled via ESC", category: Log.ui)
      reset()
      window?.orderOut(nil)
    }
  }

  override var acceptsFirstResponder: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    /// Draw semi-transparent overlay
    NSColor.black.withAlphaComponent(0.3).setFill()
    dirtyRect.fill()

    /// Draw selection rectangle
    if let rect = currentRect {
      /// Clear the selected area
      NSColor.clear.setFill()
      rect.fill()

      /// Draw border
      NSColor.white.setStroke()
      let path = NSBezierPath(rect: rect)
      path.lineWidth = 2
      path.stroke()

      /// Draw dimensions text
      let dimensions = "\(Int(rect.width)) x \(Int(rect.height))"
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14, weight: .medium),
        .foregroundColor: NSColor.white
      ]
      let textSize = dimensions.size(withAttributes: attrs)
      let textPoint = NSPoint(
        x: rect.midX - textSize.width / 2,
        y: rect.maxY + 10
      )
      dimensions.draw(at: textPoint, withAttributes: attrs)
    }

    /// Draw instructions
    let instructions = "Drag to select region. Press ESC to cancel."
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 16, weight: .medium),
      .foregroundColor: NSColor.white
    ]
    let textSize = instructions.size(withAttributes: attrs)
    let textPoint = NSPoint(
      x: bounds.midX - textSize.width / 2,
      y: bounds.height - 50
    )
    instructions.draw(at: textPoint, withAttributes: attrs)
  }
}

/// SwiftUI wrapper for showing the region selector
@Observable
@MainActor
final class RegionSelectorController {
  var selectedRegion: CGRect?
  var isSelecting = false

  private var window: RegionSelectorWindow?

  func startSelection() {
    Log.info("Starting region selection", category: Log.ui)
    isSelecting = true

    window = RegionSelectorWindow()
    window?.onRegionSelected = { [weak self] rect in
      Task { @MainActor in
        self?.selectedRegion = rect
        self?.isSelecting = false
        Log.info("Region stored: \(rect)", category: Log.ui)
      }
    }
    window?.show()
  }

  func cancelSelection() {
    window?.orderOut(nil)
    window = nil
    isSelecting = false
  }
}
