import SwiftUI
import AVFoundation

struct ContentView: View {
  @State private var coordinator = RecordingCoordinator()

  var body: some View {
    HStack(spacing: 0) {
      // MARK: - Main Preview Area
      ZStack {
        Color.black

        /// Show composite view when region is selected, camera-only otherwise
        if coordinator.regionSelector.selectedRegion != nil {
          CompositePreviewView(
            layout: coordinator.selectedLayout,
            pipCorner: coordinator.pipCorner,
            pipSize: coordinator.pipSize,
            cameraZoom: Binding(
              get: { coordinator.cameraZoom },
              set: { coordinator.cameraZoom = $0 }
            ),
            cameraPanX: Binding(
              get: { coordinator.cameraPanX },
              set: { coordinator.cameraPanX = $0 }
            ),
            cameraPanY: Binding(
              get: { coordinator.cameraPanY },
              set: { coordinator.cameraPanY = $0 }
            ),
            screenImage: coordinator.screenCapture.previewImage,
            cameraPreviewLayer: coordinator.cameraCapture.previewLayer,
            isCameraFlipped: coordinator.cameraCapture.isPreviewFlipped,
            hasCamera: coordinator.cameraCapture.selectedCamera != nil
          )
        } else {
          /// Camera only (no region selected)
          CameraPreviewView(previewLayer: coordinator.cameraCapture.previewLayer)
            .scaleEffect(x: coordinator.cameraCapture.isPreviewFlipped ? -1 : 1, y: 1)
            .opacity(coordinator.cameraCapture.previewLayer == nil ? 0 : 1)

          /// Placeholder when no camera
          if coordinator.cameraCapture.previewLayer == nil {
            VStack(spacing: 12) {
              Image(systemName: "video.slash")
                .font(.system(size: 48))
                .foregroundStyle(.white.opacity(0.2))
              Text("No Camera Selected")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.3))
            }
          }
        }

        /// Overlay Controls
        VStack {
          HStack {
            StatusPill(
              isRecording: coordinator.isRecording,
              hasPermissions: coordinator.screenCapture.hasPermission && coordinator.cameraCapture.hasCameraPermission
            )
            Spacer()
          }
          .padding(16)

          Spacer()

          /// Recording Timer
          if coordinator.isRecording {
            Text(coordinator.formattedDuration)
              .font(.system(size: 64, weight: .medium, design: .monospaced))
              .foregroundStyle(.white)
              .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
              .padding(.bottom, 40)
              .transition(.opacity)
          }
        }
      }
      .frame(minWidth: 480)

      Divider()

      // MARK: - Sidebar
      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 24) {

            /// Sources
            VStack(alignment: .leading, spacing: 16) {
              SidebarHeader(title: "Video & Audio")

              /// Camera Row
              ControlRow(icon: "video.fill", label: "Camera") {
                HStack {
                  Picker("", selection: Binding(
                    get: { coordinator.cameraCapture.selectedCamera },
                    set: { coordinator.cameraCapture.selectedCamera = $0 }
                  )) {
                    Text("None").tag(nil as AVCaptureDevice?)
                    ForEach(coordinator.cameraCapture.availableCameras, id: \.uniqueID) { device in
                      Text(device.localizedName).tag(device as AVCaptureDevice?)
                    }
                  }
                  .labelsHidden()
                  .disabled(coordinator.isRecording)

                  Button {
                    coordinator.cameraCapture.togglePreviewFlip()
                  } label: {
                    Image(systemName: coordinator.cameraCapture.isPreviewFlipped
                      ? "arrow.left.and.right.righttriangle.left.righttriangle.right.fill"
                      : "arrow.left.and.right.righttriangle.left.righttriangle.right")
                      .font(.system(size: 12))
                  }
                  .buttonStyle(.bordered)
                  .controlSize(.small)
                  .help("Flip Preview")
                  .disabled(coordinator.cameraCapture.selectedCamera == nil)
                }
              }

              /// Mic Row
              ControlRow(icon: "mic.fill", label: "Microphone") {
                VStack(alignment: .leading, spacing: 8) {
                  Picker("", selection: Binding(
                    get: { coordinator.cameraCapture.selectedMicrophone },
                    set: { coordinator.cameraCapture.selectedMicrophone = $0 }
                  )) {
                    Text("None").tag(nil as AVCaptureDevice?)
                    ForEach(coordinator.cameraCapture.availableMicrophones, id: \.uniqueID) { mic in
                      Text(mic.localizedName).tag(mic as AVCaptureDevice?)
                    }
                  }
                  .labelsHidden()
                  .disabled(coordinator.isRecording)

                  /// Level Meter
                  if coordinator.cameraCapture.selectedMicrophone != nil {
                    LevelMeter(level: coordinator.cameraCapture.micLevel)
                      .frame(height: 4)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
            }

            Divider()

            /// Region
            VStack(alignment: .leading, spacing: 16) {
              SidebarHeader(title: "Screen Region")

              if let region = coordinator.regionSelector.selectedRegion {
                VStack(spacing: 12) {
                  HStack {
                    VStack(alignment: .leading, spacing: 4) {
                      Label("Selected", systemImage: "checkmark.circle.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 11, weight: .medium))
                      Text("\(Int(region.width)) × \(Int(region.height))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Change") {
                      coordinator.regionSelector.startSelection()
                    }
                    .controlSize(.small)
                    .disabled(coordinator.isRecording)
                  }

                  /// Layout Picker
                  Picker("Layout", selection: Binding(
                    get: { coordinator.selectedLayout },
                    set: { coordinator.selectedLayout = $0 }
                  )) {
                    ForEach(PreviewLayout.allCases) { layout in
                      Label(layout.rawValue, systemImage: layout.icon)
                        .tag(layout)
                    }
                  }
                  .pickerStyle(.segmented)
                  .labelsHidden()

                  /// PiP options (only for PiP layout)
                  if coordinator.selectedLayout == .pip {
                    HStack(spacing: 12) {
                      /// Size picker
                      HStack(spacing: 4) {
                        Text("Size")
                          .font(.system(size: 11))
                          .foregroundStyle(.secondary)
                        Picker("", selection: Binding(
                          get: { coordinator.pipSize },
                          set: { coordinator.pipSize = $0 }
                        )) {
                          ForEach(RecordingCoordinator.PiPSize.allCases) { size in
                            Text(size.rawValue).tag(size)
                          }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 100)
                      }

                      /// Corner picker
                      PiPCornerPicker(selectedCorner: Binding(
                        get: { coordinator.pipCorner },
                        set: { coordinator.pipCorner = $0 }
                      ))
                    }
                  }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
              } else {
                Button {
                  coordinator.regionSelector.startSelection()
                } label: {
                  Label("Select Screen Area", systemImage: "crop")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.isRecording)
              }
            }

            Divider()

            /// Output
            VStack(alignment: .leading, spacing: 16) {
              SidebarHeader(title: "Output")

              HStack {
                Image(systemName: "folder.fill")
                  .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                  Text(coordinator.outputDirectory.lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                Spacer()
                Menu {
                  Button("Show in Finder") { coordinator.openOutputDirectory() }
                  Divider()
                  Button("Change Folder...") { coordinator.selectOutputDirectory() }
                } label: {
                  Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(coordinator.isRecording)
              }
              .padding(10)
              .background(Color.secondary.opacity(0.05), in: .rect(cornerRadius: 8))
            }

            /// Recent
            if !coordinator.recentRecordings.isEmpty {
              Divider()
              VStack(alignment: .leading, spacing: 12) {
                SidebarHeader(title: "Recent")

                ForEach(coordinator.recentRecordings.prefix(5)) { recording in
                  HStack {
                    VStack(alignment: .leading, spacing: 2) {
                      Text(recording.formattedDate)
                        .font(.system(size: 11, weight: .medium))
                      Text(recording.formattedDuration)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                      coordinator.revealRecordingInFinder(recording)
                    } label: {
                      Image(systemName: "folder")
                        .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                  }
                  .padding(.vertical, 2)
                }
              }
            }
          }
          .padding(20)
        }

        /// Pinned Bottom Bar
        VStack(spacing: 10) {
          Divider()

          if let error = coordinator.lastError {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
              Image(systemName: "exclamationmark.triangle.fill")
              Text(error)
            }
            .font(.caption)
            .foregroundStyle(.red)
            .padding(.horizontal, 20)
          }

          RecordButton(
            isRecording: coordinator.isRecording,
            canRecord: coordinator.canRecord,
            onStart: { Task { await coordinator.startRecording() } },
            onStop: { Task { await coordinator.stopRecording() } }
          )
          .padding(.horizontal, 20)
          .padding(.bottom, 16)
        }
        .background(.bar)
      }
      .frame(width: 260)
      .background(.regularMaterial)
    }
    .frame(minWidth: 760, minHeight: 480)
    .task {
      await coordinator.initialize()
    }
    .onChange(of: coordinator.regionSelector.selectedRegion) { _, newRegion in
      Task {
        if newRegion != nil {
          await coordinator.startScreenPreview()
        } else {
          await coordinator.stopScreenPreview()
        }
      }
    }
  }
}

// MARK: - Sidebar Components

struct SidebarHeader: View {
  let title: String

  var body: some View {
    Text(title.uppercased())
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(.secondary)
  }
}

struct ControlRow<Content: View>: View {
  let icon: String
  let label: String
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: icon)
          .font(.system(size: 10))
          .foregroundStyle(.secondary)
        Text(label)
          .font(.system(size: 12, weight: .medium))
      }
      content
    }
  }
}

// MARK: - Status Pill

struct StatusPill: View {
  let isRecording: Bool
  let hasPermissions: Bool

  var body: some View {
    HStack(spacing: 8) {
      Circle()
        .fill(statusColor)
        .frame(width: 8, height: 8)
        .shadow(color: statusColor.opacity(0.5), radius: 4)

      Text(statusText)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.ultraThinMaterial, in: .capsule)
    .overlay(
      Capsule().stroke(.white.opacity(0.15), lineWidth: 1)
    )
  }

  private var statusColor: Color {
    if isRecording { return .red }
    if hasPermissions { return .green }
    return .orange
  }

  private var statusText: String {
    if isRecording { return "Recording" }
    if hasPermissions { return "Ready" }
    return "Setup"
  }
}

// MARK: - PiP Corner Picker

struct PiPCornerPicker: View {
  @Binding var selectedCorner: PiPCorner

  var body: some View {
    HStack(spacing: 4) {
      Text("Corner")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)

      Spacer()

      /// 2x2 grid of corner buttons
      VStack(spacing: 2) {
        HStack(spacing: 2) {
          cornerButton(.topLeft)
          cornerButton(.topRight)
        }
        HStack(spacing: 2) {
          cornerButton(.bottomLeft)
          cornerButton(.bottomRight)
        }
      }
    }
  }

  private func cornerButton(_ corner: PiPCorner) -> some View {
    Button {
      selectedCorner = corner
    } label: {
      RoundedRectangle(cornerRadius: 2)
        .fill(selectedCorner == corner ? Color.accentColor : Color.secondary.opacity(0.3))
        .frame(width: 16, height: 12)
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Level Meter

struct LevelMeter: View {
  let level: Float

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.secondary.opacity(0.2))

        Capsule()
          .fill(LinearGradient(
            colors: [.green, .yellow, .red],
            startPoint: .leading,
            endPoint: .trailing
          ))
          .frame(width: max(0, geo.size.width * CGFloat(level)))
          .animation(.linear(duration: 0.08), value: level)
      }
    }
  }
}

// MARK: - Record Button

struct RecordButton: View {
  let isRecording: Bool
  let canRecord: Bool
  let onStart: () -> Void
  let onStop: () -> Void

  var body: some View {
    Button {
      if isRecording { onStop() } else { onStart() }
    } label: {
      HStack(spacing: 8) {
        Image(systemName: isRecording ? "stop.fill" : "record.circle.fill")
          .font(.system(size: 15))
        Text(isRecording ? "Stop Recording" : "Start Recording")
          .font(.system(size: 13, weight: .semibold))
      }
      .foregroundStyle(.white)
      .frame(maxWidth: .infinity)
      .frame(height: 40)
      .background(
        isRecording ? Color.red : (canRecord ? Color.red : Color.gray),
        in: .rect(cornerRadius: 10)
      )
      .shadow(
        color: (isRecording || canRecord) ? Color.red.opacity(0.3) : .clear,
        radius: 8,
        y: 2
      )
    }
    .buttonStyle(.plain)
    .disabled(!isRecording && !canRecord)
    .opacity((!isRecording && !canRecord) ? 0.6 : 1)
  }
}

// MARK: - Screen Preview

struct ScreenPreviewView: View {
  let image: CGImage?

  var body: some View {
    if let image {
      Image(decorative: image, scale: 1)
        .resizable()
        .aspectRatio(contentMode: .fit)
    } else {
      Color.black
    }
  }
}

// MARK: - Composite Preview

struct CompositePreviewView: View {
  let layout: PreviewLayout
  let pipCorner: PiPCorner
  let pipSize: RecordingCoordinator.PiPSize
  @Binding var cameraZoom: CGFloat
  @Binding var cameraPanX: CGFloat
  @Binding var cameraPanY: CGFloat
  let screenImage: CGImage?
  let cameraPreviewLayer: AVCaptureVideoPreviewLayer?
  let isCameraFlipped: Bool
  let hasCamera: Bool

  var body: some View {
    GeometryReader { geo in
      switch layout {
      case .pip:
        /// Screen fills the view, camera in corner
        ZStack(alignment: pipCorner.alignment) {
          /// Screen background
          if let screenImage {
            Image(decorative: screenImage, scale: 1)
              .resizable()
              .aspectRatio(contentMode: .fit)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            Color.black
          }

          /// Camera PiP
          if hasCamera {
            let pipWidth = geo.size.width * pipSize.scale
            let pipHeight = pipWidth * 0.75 /// 4:3 aspect

            InteractiveCameraView(
              previewLayer: cameraPreviewLayer,
              isCameraFlipped: isCameraFlipped,
              zoom: $cameraZoom,
              panX: $cameraPanX,
              panY: $cameraPanY
            )
            .frame(width: pipWidth, height: pipHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
              RoundedRectangle(cornerRadius: 12)
                .stroke(.white.opacity(0.3), lineWidth: 2)
            )
            .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
            .padding(16)
          }
        }

      case .split:
        /// Camera left, screen right
        HStack(spacing: 0) {
          /// Camera (cropped to fill vertically)
          if hasCamera {
            ZoomableCameraView(
              previewLayer: cameraPreviewLayer,
              isCameraFlipped: isCameraFlipped,
              cameraZoom: $cameraZoom,
              cameraPanX: $cameraPanX,
              cameraPanY: $cameraPanY
            )
            .frame(width: geo.size.width * 0.4)
          } else {
            Color.black.opacity(0.5)
              .frame(width: geo.size.width * 0.4)
          }

          /// Screen
          if let screenImage {
            Image(decorative: screenImage, scale: 1)
              .resizable()
              .aspectRatio(contentMode: .fit)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            Color.black
          }
        }
      }
    }
    .background(Color.black)
  }
}

// MARK: - Zoomable Camera View

struct ZoomableCameraView: View {
  let previewLayer: AVCaptureVideoPreviewLayer?
  let isCameraFlipped: Bool
  @Binding var cameraZoom: CGFloat
  @Binding var cameraPanX: CGFloat
  @Binding var cameraPanY: CGFloat

  var body: some View {
    InteractiveCameraView(
      previewLayer: previewLayer,
      isCameraFlipped: isCameraFlipped,
      zoom: $cameraZoom,
      panX: $cameraPanX,
      panY: $cameraPanY
    )
  }
}


// MARK: - Interactive Camera View (handles zoom/pan at NSView level)

struct InteractiveCameraView: NSViewRepresentable {
  let previewLayer: AVCaptureVideoPreviewLayer?
  let isCameraFlipped: Bool
  @Binding var zoom: CGFloat
  @Binding var panX: CGFloat
  @Binding var panY: CGFloat

  func makeNSView(context: Context) -> InteractiveCameraNSView {
    let view = InteractiveCameraNSView()
    view.onZoomChanged = { newZoom in
      DispatchQueue.main.async {
        zoom = newZoom
        if newZoom <= 1.0 {
          panX = 0
          panY = 0
        }
      }
    }
    view.onPanChanged = { x, y in
      DispatchQueue.main.async {
        panX = x
        panY = y
      }
    }
    return view
  }

  func updateNSView(_ nsView: InteractiveCameraNSView, context: Context) {
    nsView.setPreviewLayer(previewLayer)
    nsView.isMirrored = isCameraFlipped

    /// Only update values if not actively interacting
    if !nsView.isInteracting {
      nsView.currentZoom = zoom
      nsView.currentPanX = panX
      nsView.currentPanY = panY
      nsView.updateTransform()
    }
  }
}

final class InteractiveCameraNSView: NSView {
  private var previewLayer: AVCaptureVideoPreviewLayer?
  private var contentLayer: CALayer?

  var currentZoom: CGFloat = 1.0
  var currentPanX: CGFloat = 0
  var currentPanY: CGFloat = 0
  var isMirrored: Bool = false

  var onZoomChanged: ((CGFloat) -> Void)?
  var onPanChanged: ((CGFloat, CGFloat) -> Void)?

  private var isDragging = false

  var isInteracting: Bool { isDragging }

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    layer?.masksToBounds = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var acceptsFirstResponder: Bool { true }

  override func scrollWheel(with event: NSEvent) {
    let delta = event.scrollingDeltaY * 0.01
    let newZoom = max(1.0, min(5.0, currentZoom + delta))
    currentZoom = newZoom
    onZoomChanged?(newZoom)
    updateTransform()
  }

  override func mouseDown(with event: NSEvent) {
    guard currentZoom > 1.0 else { return }
    isDragging = true
  }

  override func mouseDragged(with event: NSEvent) {
    guard isDragging, currentZoom > 1.0 else { return }
    let maxPan = (currentZoom - 1) * 80

    /// Accumulate deltas (Y inverted for natural feel)
    currentPanX = max(-maxPan, min(maxPan, currentPanX + event.deltaX))
    currentPanY = max(-maxPan, min(maxPan, currentPanY - event.deltaY))

    onPanChanged?(currentPanX, currentPanY)
    updateTransform()
  }

  override func mouseUp(with event: NSEvent) {
    isDragging = false

    /// Double-click to reset
    if event.clickCount == 2 {
      currentZoom = 1.0
      currentPanX = 0
      currentPanY = 0
      onZoomChanged?(1.0)
      onPanChanged?(0, 0)
      updateTransform()
    }
  }

  func setPreviewLayer(_ layer: AVCaptureVideoPreviewLayer?) {
    guard layer != previewLayer else { return }

    contentLayer?.removeFromSuperlayer()

    guard let layer else {
      previewLayer = nil
      contentLayer = nil
      return
    }

    layer.frame = bounds
    layer.videoGravity = .resizeAspectFill
    self.layer?.addSublayer(layer)
    previewLayer = layer
    contentLayer = layer
    updateTransform()
  }

  func updateTransform() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)

    var transform = CATransform3DIdentity
    transform = CATransform3DScale(transform, currentZoom, currentZoom, 1)
    transform = CATransform3DTranslate(transform, currentPanX / currentZoom, currentPanY / currentZoom, 0)
    if isMirrored {
      transform = CATransform3DScale(transform, -1, 1, 1)
    }

    previewLayer?.transform = transform
    CATransaction.commit()
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    previewLayer?.frame = bounds
    CATransaction.commit()
    updateTransform()
  }
}

extension View {
  func cursor(_ cursor: NSCursor) -> some View {
    onHover { hovering in
      if hovering {
        cursor.push()
      } else {
        NSCursor.pop()
      }
    }
  }
}

// MARK: - Camera Preview

struct CameraPreviewView: NSViewRepresentable {
  let previewLayer: AVCaptureVideoPreviewLayer?

  func makeNSView(context: Context) -> PreviewNSView {
    let view = PreviewNSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor.black.cgColor
    return view
  }

  func updateNSView(_ nsView: PreviewNSView, context: Context) {
    nsView.setPreviewLayer(previewLayer)
  }
}

final class PreviewNSView: NSView {
  private var currentPreviewLayer: AVCaptureVideoPreviewLayer?

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    currentPreviewLayer?.frame = bounds
    CATransaction.commit()
  }

  func setPreviewLayer(_ layer: AVCaptureVideoPreviewLayer?) {
    guard layer != currentPreviewLayer else {
      return
    }
    currentPreviewLayer?.removeFromSuperlayer()
    guard let layer else {
      currentPreviewLayer = nil
      return
    }
    layer.frame = bounds
    layer.videoGravity = .resizeAspectFill
    self.layer?.addSublayer(layer)
    currentPreviewLayer = layer
  }
}

#Preview {
  ContentView()
}
