import Foundation
import AppKit
import AVFoundation
import Combine
import CoreGraphics
import CoreImage
import ScreenCaptureKit

private nonisolated struct CameraOverlayMetadataFile: Codable, Sendable {
    let version: Int
    let screenFile: String
    let cameraFile: String?
    let coordinateSpace: String
    let generatedAt: String
    let recordingMode: String
    let recordingRect: CodableRect?
    let samples: [CameraOverlayMetadataSample]
}

private nonisolated struct CameraOverlayMetadataSample: Codable, Sendable {
    let time: Double
    let frame: CodableRect
    let shape: String
    let size: String
}

private typealias ResolvedRecordingEditCut = RecordingResolvedCut

private nonisolated struct CodableRect: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ rect: CGRect) {
        x = rect.origin.x
        y = rect.origin.y
        width = rect.width
        height = rect.height
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

private extension CGRect {
    var area: CGFloat {
        max(width, 0) * max(height, 0)
    }
}

private enum AudioType {
    case systemAudio
    case microphone
}

private struct PendingAudioSample {
    let sampleBuffer: CMSampleBuffer
    let type: AudioType
}

@MainActor
class ScreenRecorder: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var canRecord = false
    
    private var stream: SCStream?
    private var videoWriterInput: AVAssetWriterInput?
    private var videoWriter: AVAssetWriter?
    private var pixelBufferAdapter: AVAssetWriterInputPixelBufferAdaptor?

    // 音频录制组件
    private var audioWriterInput: AVAssetWriterInput?
    private var microphoneWriterInput: AVAssetWriterInput?  // macOS 15+ 独立麦克风轨道
    private var avAudioEngineRecorder: AVAudioEngineRecorder?  // AVAudioEngine录制器

    private var recordingStartTime: CMTime = .zero
    private var frameCount: Int64 = 0
    private var firstVideoFrameTime: CMTime?  // 记录第一帧视频的时间戳
    private let audioStartGate = AudioStartGate()
    private var pendingAudioBuffers: [PendingAudioSample] = []
    private let recordingMetrics = RecordingMetricsRecorder()
    private var screenCapturePixelFormat: OSType = kCVPixelFormatType_32BGRA
    
    // 录制配置
    private var outputURL: URL?
    private var recordingRect: CGRect?
    private var isFullScreen: Bool = true
    private var recordingModeName: String = "fullScreen"
    
    // 音频录制配置
    private var systemAudioEnabled: Bool = false
    private var microphoneEnabled: Bool = false
    private var microphoneDeviceID: String? = nil
    private var microphoneAudioDeviceID: AudioDeviceID? = nil
    
    // 摄像头叠加层
    private let cameraManager = CameraManager()
    private var enableCameraOverlay = false
    private var cameraOverlayPosition: CameraOverlayPosition = .topRight
    private var cameraOverlaySize: CameraOverlaySize = .medium
    private var cameraOverlaySnapshotProvider: (() -> CameraOverlaySnapshot?)?

    // 独立摄像头视频轨
    private var cameraWriter: AVAssetWriter?
    private var cameraWriterInput: AVAssetWriterInput?
    private var cameraPixelBufferAdapter: AVAssetWriterInputPixelBufferAdaptor?
    private var isCameraTrackRecording = false
    private var cameraOutputURL: URL?
    private var overlayMetadataURL: URL?
    private var cameraOutputDimensions: (width: Int, height: Int)?
    private var cameraFrameCount: Int64 = 0
    private var postProcessingHandler: (@MainActor (RecordingPostProcessingEvent) -> Void)?
    private var cameraFirstFrameTime: CMTime?
    private var overlayMetadataStartTime: CMTime?
    private var lastCameraElapsedTime: Double?
    private var overlayMetadataSamples: [CameraOverlayMetadataSample] = []
    private let cameraCIContext = CIContext()

    // "No screen recording" source: camera and microphone only, no ScreenCaptureKit.
    private lazy var cameraOnlyRecorder = CameraOnlyRecorder(cameraManager: cameraManager)
    private var isCameraOnlyRecording = false

    /// Seconds into the movie being written, or nil before its first picture.
    var currentMediaTime: TimeInterval? {
        guard let firstVideoFrameTime else { return cameraOnlyRecorder.currentMediaTime }
        return CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), firstVideoFrameTime).seconds
    }

    private nonisolated static let screenTargetFrameRate = 60

    private nonisolated static func rec709VideoColorProperties() -> [String: Any] {
        RecordingVideoColor.rec709Properties
    }

    private nonisolated static func evenPixelDimension(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded(.toNearestOrAwayFromZero)) / 2 * 2)
    }
    
    override init() {
        super.init()
        checkCanRecord()
    }
    
    // MARK: - 权限和能力检查
    private func checkCanRecord() {
        // Asking ScreenCaptureKit for content without Screen Recording permission makes macOS prompt
        // for it as soon as the app opens. Skip the probe until the permission exists: recording the
        // camera alone never needs it, and the screen modes still ask when a recording starts.
        guard CGPreflightScreenCaptureAccess() else { return }

        Task {
            do {
                _ = try await availableContentForRecording()
                print("📺 ScreenCaptureKit 可用: \(canRecord)")
            } catch {
                canRecord = false
                print("❌ ScreenCaptureKit 检查失败: \(error)")
            }
        }
    }

    private func availableContentForRecording() async throws -> SCShareableContent {
        do {
            let availableContent = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            guard !availableContent.displays.isEmpty else {
                canRecord = false
                throw RecordingError.noDisplayFound
            }

            canRecord = true
            return availableContent
        } catch {
            canRecord = false
            throw error
        }
    }
    
    // MARK: - 设置摄像头叠加层
    func setCameraOverlay(enabled: Bool, position: CameraOverlayPosition, size: CameraOverlaySize) {
        enableCameraOverlay = enabled
        cameraOverlayPosition = position
        cameraOverlaySize = size
    }
    
    // MARK: - 获取摄像头管理器
    func getCameraManager() -> CameraManager {
        return cameraManager
    }

    func setCameraOverlaySnapshotProvider(_ provider: @escaping () -> CameraOverlaySnapshot?) {
        cameraOverlaySnapshotProvider = provider
    }
    
    // MARK: - 录制控制
    func startRecording(
        mode: RecordingMode, 
        outputURL: URL, 
        cameraOverlay: Bool = false, 
        cameraPosition: CameraOverlayPosition = .topRight, 
        cameraSize: CameraOverlaySize = .medium,
        systemAudioEnabled: Bool = false,
        microphoneEnabled: Bool = false,
        microphoneDeviceID: String? = nil,
        microphoneAudioDeviceID: AudioDeviceID? = nil,
        displayID: CGDirectDisplayID? = nil
    ) async throws {
        guard !isRecording else {
            throw RecordingError.invalidState
        }

        if case .cameraOnly = mode {
            try await startCameraOnlyRecording(
                outputURL: outputURL,
                microphoneEnabled: microphoneEnabled,
                microphoneDeviceID: microphoneDeviceID
            )
            return
        }
        
        print("🎬 开始屏幕录制...")

        do {
            self.outputURL = outputURL
            self.systemAudioEnabled = systemAudioEnabled
            self.microphoneEnabled = microphoneEnabled
            self.microphoneDeviceID = microphoneDeviceID
            self.microphoneAudioDeviceID = microphoneAudioDeviceID
            pendingAudioBuffers.removeAll()
            frameCount = 0
            firstVideoFrameTime = nil
            setCameraOverlay(enabled: cameraOverlay, position: cameraPosition, size: cameraSize)

            // 启动摄像头（如果需要）
            if enableCameraOverlay {
                // 重新检查摄像头可用性（权限可能刚被授权）
                cameraManager.refreshCameraDevices()
                // 等待一下让权限状态更新
                try await Task.sleep(nanoseconds: 500_000_000) // 0.5秒
                try await cameraManager.startCapture()
            }

            switch mode {
            case .fullScreen:
                try await startFullScreenRecording(displayID: displayID)
            case .selectedArea(let rect):
                try await startAreaRecording(rect: rect)
            case .selectedWindow(let target):
                try await startWindowRecording(target: target)
            case .cameraOnly:
                // Handled before any screen capture setup.
                throw RecordingError.invalidState
            }
        } catch {
            await cleanupAfterFailedStart()
            throw error
        }
        
        isRecording = true
        print("✅ 屏幕录制已开始")
    }
    
    func stopRecording(onCaptureStopped: (() -> Void)? = nil) async throws -> CapturedRecordingOutput? {
        guard isRecording else { return nil }

        if isCameraOnlyRecording {
            return await stopCameraOnlyRecording(onCaptureStopped: onCaptureStopped)
        }
        
        print("⏹️  停止屏幕录制...")
        
        // 停止stream
        if let stream = stream {
            try await stream.stopCapture()
        }
        stream = nil
        
        // 停止AVAudioEngine录制 (仅macOS 13-14)
        if #available(macOS 15.0, *) {
            // macOS 15+使用SCK，无需停止AVAudioEngine
        } else {
            avAudioEngineRecorder?.stopRecording()
            avAudioEngineRecorder = nil
        }
        
        // 停止独立摄像头视频轨，再关闭摄像头采集
        await stopCameraTrackRecording()
        cameraManager.stopCapture()
        onCaptureStopped?()
        
        // 完成视频写入
        let capturedOutput = await finishVideoWriting()
        
        isRecording = false
        frameCount = 0
        firstVideoFrameTime = nil  // 重置首帧视频时间

        print("✅ 屏幕录制已停止")
        return capturedOutput
    }

    func setPostProcessingHandler(_ handler: @escaping @MainActor (RecordingPostProcessingEvent) -> Void) {
        postProcessingHandler = handler
    }

    func renderCapturedRecording(
        _ capturedOutput: CapturedRecordingOutput,
        mode: RecordingRenderMode,
        exportSettings: RecordingExportSettings = .default
    ) {
        Self.startRecordingPostProcessing(
            capturedOutput: capturedOutput,
            mode: mode,
            exportSettings: exportSettings,
            handler: postProcessingHandler
        )
    }

    @discardableResult
    func deleteCapturedRecording(_ capturedOutput: CapturedRecordingOutput) throws -> [URL] {
        try RecordingArtifactOrganizer.deleteArtifacts(for: capturedOutput)
    }

    private func cleanupAfterFailedStart() async {
        print("🧹 清理录制启动失败后的临时资源")

        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil

        if isCameraTrackRecording {
            isCameraTrackRecording = false
            cameraManager.setRecordingFrameHandler(nil)
        }

        cameraManager.stopCapture()
        videoWriter?.cancelWriting()
        cameraWriter?.cancelWriting()

        videoWriter = nil
        videoWriterInput = nil
        audioWriterInput = nil
        microphoneWriterInput = nil
        pixelBufferAdapter = nil
        cameraWriter = nil
        cameraWriterInput = nil
        cameraPixelBufferAdapter = nil
        cameraOutputDimensions = nil
        cameraFirstFrameTime = nil
        overlayMetadataStartTime = nil
        lastCameraElapsedTime = nil
        overlayMetadataSamples = []
        pendingAudioBuffers.removeAll()
        frameCount = 0
        firstVideoFrameTime = nil
        isRecording = false
    }
    
    // MARK: - 仅摄像头录制 ("No screen recording" source)
    private func startCameraOnlyRecording(
        outputURL: URL,
        microphoneEnabled: Bool,
        microphoneDeviceID: String?
    ) async throws {
        print("🎬 Starting camera only recording...")

        do {
            let wasRunning = cameraManager.isCapturing
            cameraManager.refreshCameraDevices()
            try await cameraManager.startCapture()
            // A camera just switched on takes a moment to set its exposure.
            if !wasRunning {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }

            // startCapture returns quietly when the camera is unavailable. Here the camera is the recording.
            guard cameraManager.isCapturing else {
                throw AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                    ? CameraError.deviceNotFound
                    : CameraError.permissionDenied
            }

            try await cameraOnlyRecorder.start(
                outputURL: outputURL,
                microphoneEnabled: microphoneEnabled,
                microphoneDeviceID: microphoneDeviceID
            )
        } catch {
            cameraOnlyRecorder.cancel()
            cameraManager.stopCapture()
            throw error
        }

        let dimensions = cameraOnlyRecorder.outputDimensions
        self.outputURL = outputURL
        frameCount = 0
        recordingModeName = "cameraOnly"
        recordingMetrics.configure(
            mode: recordingModeName,
            displayID: nil,
            recordingRect: nil,
            outputWidth: dimensions?.width ?? 0,
            outputHeight: dimensions?.height ?? 0,
            pixelFormat: kCVPixelFormatType_32BGRA
        )

        isCameraOnlyRecording = true
        isRecording = true
        print("✅ Camera only recording started")
    }

    private func stopCameraOnlyRecording(onCaptureStopped: (() -> Void)?) async -> CapturedRecordingOutput? {
        print("⏹️  Stopping camera only recording...")

        let receivedFrameCount = cameraManager.receivedFrameCount
        let result = await cameraOnlyRecorder.stop()
        cameraManager.stopCapture()
        onCaptureStopped?()

        isCameraOnlyRecording = false
        isRecording = false

        guard let result else { return nil }

        let summary = result.summary
        recordingMetrics.updateCamera(
            received: receivedFrameCount,
            written: summary.videoFramesAppended,
            dropped: Int(summary.videoFramesDropped)
        )
        recordingMetrics.updateAudio(
            queuedBeforeVideo: summary.audioBuffersHeldBeforeVideo,
            droppedBeforeVideo: summary.audioBuffersDroppedBeforeVideo,
            droppedWriterNotReady: summary.audioBuffersDroppedWriterNotReady,
            appendFailed: summary.audioBuffersAppendFailed + summary.audioBuffersRejected
        )
        writeRecordingMetrics(for: result.outputURL, recordingIssues: summary.issues)

        guard result.isComplete else {
            print("❌ Camera only recording did not finish cleanly")
            return nil
        }

        print("✅ Camera only recording saved: \(result.outputURL.lastPathComponent)")
        return CapturedRecordingOutput(outputURL: result.outputURL, cameraURL: nil, overlayMetadataURL: nil)
    }

    // MARK: - 全屏录制
    private func startFullScreenRecording(displayID: CGDirectDisplayID?) async throws {
        print("📺 开始全屏录制...")
        
        let availableContent = try await availableContentForRecording()
        let display: SCDisplay
        if let displayID {
            guard let selectedDisplay = availableContent.displays.first(where: { $0.displayID == displayID }) else {
                let availableIDs = availableContent.displays.map(\.displayID)
                print("❌ 指定显示器不存在: \(displayID), 可用显示器: \(availableIDs)")
                throw RecordingError.noDisplayFound
            }
            display = selectedDisplay
        } else {
            guard let firstDisplay = availableContent.displays.first else {
                throw RecordingError.noDisplayFound
            }
            display = firstDisplay
        }
        
        isFullScreen = true
        recordingModeName = "fullScreen"
        recordingRect = display.frame

        print("📺 全屏录制目标显示器: \(display.displayID)")
        
        try await setupStreamAndWriter(for: display, rect: nil, availableContent: availableContent)
    }
    
    // MARK: - 区域录制  
    private func startAreaRecording(rect: CGRect) async throws {
        print("🔍 开始区域录制: \(rect)")
        
        let availableContent = try await availableContentForRecording()
        guard let display = displayContaining(rect, in: availableContent.displays) ?? availableContent.displays.first else {
            throw RecordingError.noDisplayFound
        }
        
        isFullScreen = false
        recordingModeName = "selectedArea"
        recordingRect = rect
        
        // 保存选择的区域到UserDefaults
        saveSelectedArea(rect)
        
        try await setupStreamAndWriter(for: display, rect: rect, availableContent: availableContent)
    }

    // MARK: - 窗口录制
    private func startWindowRecording(target: WindowRecordingTarget) async throws {
        print("🪟 开始窗口录制: \(target.displayName), id: \(target.windowID), frame: \(target.frame)")

        let availableContent = try await availableContentForRecording()
        guard let display = displayContaining(target.frame, in: availableContent.displays) ?? availableContent.displays.first else {
            throw RecordingError.noDisplayFound
        }
        guard let window = availableContent.windows.first(where: { $0.windowID == target.windowID }) else {
            throw RecordingError.noWindowFound
        }

        isFullScreen = false
        recordingModeName = "selectedWindow"
        recordingRect = target.frame

        try await setupStreamAndWriter(for: display, rect: nil, window: window, availableContent: availableContent)
    }

    private func displayContaining(_ rect: CGRect, in displays: [SCDisplay]) -> SCDisplay? {
        displays.max { first, second in
            first.frame.intersection(rect).area < second.frame.intersection(rect).area
        }
    }

    private func backingScaleFactor(for rect: CGRect?) -> CGFloat {
        guard let rect else {
            return NSScreen.main?.backingScaleFactor ?? 1.0
        }

        return NSScreen.screens
            .max { first, second in
                first.frame.intersection(rect).area < second.frame.intersection(rect).area
            }?
            .backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
    }

    private func nativeDisplayPixelDimensions(
        for filter: SCContentFilter,
        display: SCDisplay
    ) -> (width: Int, height: Int, scaleFactor: CGFloat, source: String) {
        if #available(macOS 14.0, *) {
            let contentRect = filter.contentRect
            let scaleFactor = max(CGFloat(filter.pointPixelScale), 1)
            let width = Self.evenPixelDimension(contentRect.width * scaleFactor)
            let height = Self.evenPixelDimension(contentRect.height * scaleFactor)

            if width > 2, height > 2 {
                return (width, height, scaleFactor, "SCContentFilter.contentRect * pointPixelScale")
            }
        }

        if let screen = NSScreen.screens.first(where: { CGDirectDisplayID($0.displayID) == display.displayID }) {
            let scaleFactor = max(screen.backingScaleFactor, 1)
            let width = Self.evenPixelDimension(screen.frame.width * scaleFactor)
            let height = Self.evenPixelDimension(screen.frame.height * scaleFactor)

            if width > 2, height > 2 {
                return (width, height, scaleFactor, "NSScreen.frame * backingScaleFactor")
            }
        }

        return (
            max(2, display.width / 2 * 2),
            max(2, display.height / 2 * 2),
            1,
            "SCDisplay.width/height fallback"
        )
    }
    
    // MARK: - Stream 和 Writer 设置
    private func setupStreamAndWriter(
        for display: SCDisplay,
        rect: CGRect?,
        window: SCWindow? = nil,
        availableContent: SCShareableContent? = nil
    ) async throws {
        guard let outputURL = outputURL else {
            throw RecordingError.invalidOutputURL
        }
        
        // 设置录制配置
        let config = SCStreamConfiguration()
        
        // 视频质量配置
        let capturePixelFormat = RecordingPixelFormatPolicy.selectedFormat()
        let pixelFormat = capturePixelFormat.osType
        screenCapturePixelFormat = pixelFormat
        config.pixelFormat = pixelFormat
        print("🎥 Capture pixel format: \(capturePixelFormat.displayName)")
        config.showsCursor = true
        config.scalesToFit = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Self.screenTargetFrameRate))
        
        // 音频配置
        config.capturesAudio = self.systemAudioEnabled
        config.excludesCurrentProcessAudio = true  // 避免录制自己应用的声音
        
        // macOS 15+ 麦克风支持
        if #available(macOS 15.0, *) {
            config.captureMicrophone = self.microphoneEnabled
            if let deviceID = self.microphoneDeviceID {
                config.microphoneCaptureDeviceID = deviceID
            }
        }

        // 设置录制内容过滤器。Full screen uses this filter's display-specific
        // pointPixelScale so selected external Retina displays record at native pixels.
        let filter: SCContentFilter
        if let window = window {
            filter = SCContentFilter(desktopIndependentWindow: window)
        } else {
            let excludedWindows = ownShareableWindows(in: availableContent)
            if !excludedWindows.isEmpty {
                print("🪟 Excluding \(excludedWindows.count) Lectern windows from capture")
            }
            filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
        }
        
        if let window = window {
            let targetRect = recordingRect ?? window.frame
            let scaleFactor = backingScaleFactor(for: targetRect)
            let pixelWidth = round(targetRect.width * scaleFactor)
            let pixelHeight = round(targetRect.height * scaleFactor)
            let alignedWidth = max(2, Int(pixelWidth / 2) * 2)
            let alignedHeight = max(2, Int(pixelHeight / 2) * 2)

            config.width = alignedWidth
            config.height = alignedHeight
            config.scalesToFit = false
            config.queueDepth = 5
            config.colorSpaceName = CGColorSpace.sRGB

            print("🪟 窗口录制配置:")
            print("   目标窗口: \(targetRect)")
            print("   缩放因子: \(scaleFactor)")
            print("   输出分辨率: \(alignedWidth)x\(alignedHeight)")
        } else if let rect = rect {
            // 🎯 区域录制配置 - 像素对齐优化
            let scaleFactor = backingScaleFactor(for: rect)
            
            // 1. 像素对齐：确保所有坐标都是整数像素
            let pixelX = round(rect.origin.x * scaleFactor)
            let pixelWidth = round(rect.width * scaleFactor)
            let pixelHeight = round(rect.height * scaleFactor)
            
            // 2. 确保宽高为偶数（H.264编码要求）
            let alignedWidth = Int(pixelWidth / 2) * 2
            let alignedHeight = Int(pixelHeight / 2) * 2
            
            // 3. 转换回点坐标（用于sourceRect）
            let alignedRect = CGRect(
                x: pixelX / scaleFactor,
                y: rect.origin.y,  // 暂时保持Y坐标
                width: CGFloat(alignedWidth) / scaleFactor,
                height: CGFloat(alignedHeight) / scaleFactor
            )
            recordingRect = alignedRect
            
            // 4. 坐标系转换：macOS（左下） -> ScreenCaptureKit（左上）
            let convertedX = alignedRect.origin.x - display.frame.origin.x
            let convertedY = display.frame.maxY - alignedRect.maxY
            let convertedRect = CGRect(
                x: convertedX,
                y: convertedY,
                width: alignedRect.width,
                height: alignedRect.height
            )
            
            // 5. 设置配置：关键是1:1采样，避免缩放
            config.sourceRect = convertedRect
            config.width = alignedWidth
            config.height = alignedHeight
            config.scalesToFit = false  // 关键：禁用缩放
            config.queueDepth = 5
            config.colorSpaceName = CGColorSpace.sRGB
            
            print("🎯 像素对齐优化:")
            print("   原始区域: \(rect)")
            print("   像素对齐后: \(alignedRect)")
            print("   转换后区域: \(convertedRect)")
            print("   输出分辨率: \(alignedWidth)x\(alignedHeight) (1:1采样)")
        } else {
            let nativeDimensions = nativeDisplayPixelDimensions(for: filter, display: display)
            config.width = nativeDimensions.width
            config.height = nativeDimensions.height
            config.queueDepth = 5
            config.colorSpaceName = CGColorSpace.sRGB

            print("📺 显示器信息:")
            print("   Display ID: \(display.displayID)")
            print("   Frame: \(display.frame)")
            print("   ScreenCaptureKit报告: \(display.width)x\(display.height)")
            print("   像素倍率: \(nativeDimensions.scaleFactor)")
            print("   分辨率来源: \(nativeDimensions.source)")
            print("   最终录制分辨率: \(nativeDimensions.width)x\(nativeDimensions.height)")
        }

        recordingMetrics.configure(
            mode: recordingModeName,
            displayID: display.displayID,
            recordingRect: recordingRect,
            outputWidth: config.width,
            outputHeight: config.height,
            pixelFormat: screenCapturePixelFormat
        )
        
        // 创建并配置stream
        stream = SCStream(filter: filter, configuration: config, delegate: self)
        
        // 设置视频写入器
        try setupVideoWriter(width: config.width, height: config.height, outputURL: outputURL)
        
        // 设置音频录制
        if self.systemAudioEnabled || self.microphoneEnabled {
            try setupAudioCapture(
                systemAudioEnabled: self.systemAudioEnabled, 
                microphoneEnabled: self.microphoneEnabled,
                microphoneAudioDeviceID: self.microphoneAudioDeviceID
            )
        }
        
        // 在添加所有输入后，开始写入会话
        guard let writer = videoWriter else {
            throw RecordingError.writerNotFound
        }
        guard writer.startWriting() else {
            print("❌ AVAssetWriter 启动失败: \(writer.error?.localizedDescription ?? "未知错误")")
            print("   输出路径: \(outputURL.path)")
            throw RecordingError.writerSetupFailed
        }
        print("✅ AVAssetWriter 开始写入")
        
        // 添加视频输出回调
        try stream?.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "videoQueue"))
        
        // 开始捕获
        try await stream?.startCapture()

        if enableCameraOverlay {
            startCameraTrackRecording()
        }
        
        // 启动AVAudioEngine麦克风录制 (仅macOS 13-14)
        if #available(macOS 15.0, *) {
            // macOS 15+使用SCK，无需额外启动AVAudioEngine
        } else {
            if let avRecorder = avAudioEngineRecorder,
               let micInput = microphoneWriterInput {
                try avRecorder.startRecording(writerInput: micInput)
                print("🎤 AVAudioEngine开始录制麦克风")
            }
        }
        
        print("📹 Stream配置完成 - 分辨率: \(config.width)x\(config.height)")
    }

    private func ownShareableWindows(in availableContent: SCShareableContent?) -> [SCWindow] {
        guard let availableContent else { return [] }

        let processID = pid_t(ProcessInfo.processInfo.processIdentifier)
        let appWindowIDs = Set(NSApp.windows.map { CGWindowID($0.windowNumber) }.filter { $0 > 0 })

        return availableContent.windows.filter { window in
            window.owningApplication?.processID == processID || appWindowIDs.contains(window.windowID)
        }
    }
    
    // MARK: - 音频录制设置
    private func setupAudioCapture(
        systemAudioEnabled: Bool,
        microphoneEnabled: Bool,
        microphoneAudioDeviceID: AudioDeviceID?
    ) throws {
        print("🎤 设置音频录制 - 系统音频: \(systemAudioEnabled), 麦克风: \(microphoneEnabled)")
        
        guard let videoWriter = videoWriter else {
            throw RecordingError.writerNotFound
        }
        
        // 设置系统音频录制
        if systemAudioEnabled {
            try setupSystemAudioInput(videoWriter: videoWriter)
            try stream?.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "audioQueue"))
            print("✅ 系统音频录制已启用")
        }
        
        // 设置麦克风录制
        if microphoneEnabled {
            if #available(macOS 15.0, *) {
                // macOS 15+: 使用ScreenCaptureKit原生支持
                try setupMicrophoneInput(videoWriter: videoWriter)
                try stream?.addStreamOutput(self, type: .microphone, sampleHandlerQueue: DispatchQueue(label: "microphoneQueue"))
                print("✅ 麦克风录制已启用 (SCK原生支持)")
            } else {
                // macOS 13-14: 使用AVAudioEngine
                try setupAVAudioEngineMicrophone(
                    videoWriter: videoWriter,
                    deviceID: microphoneAudioDeviceID
                )
                print("✅ 麦克风录制已启用 (AVAudioEngine兼容方案)")
            }
        }
    }
    
    private func setupSystemAudioInput(videoWriter: AVAssetWriter) throws {
        // 配置系统音频输入
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192000
        ]
        
        audioWriterInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioWriterInput?.expectsMediaDataInRealTime = true
        
        guard let audioInput = audioWriterInput else {
            throw RecordingError.audioSetupFailed
        }
        
        guard videoWriter.canAdd(audioInput) else {
            throw RecordingError.audioSetupFailed
        }
        
        videoWriter.add(audioInput)
        print("🔊 系统音频输入已配置")
    }
    
    // MARK: - AVAudioEngine麦克风设置
    private func setupAVAudioEngineMicrophone(videoWriter: AVAssetWriter, deviceID: AudioDeviceID?) throws {
        // 配置麦克风音频输入
        let micSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,  // 立体声
            AVEncoderBitRateKey: 192000
        ]
        
        microphoneWriterInput = AVAssetWriterInput(mediaType: .audio, outputSettings: micSettings)
        microphoneWriterInput?.expectsMediaDataInRealTime = true
        
        guard let micInput = microphoneWriterInput else {
            throw RecordingError.audioSetupFailed
        }
        
        guard videoWriter.canAdd(micInput) else {
            throw RecordingError.audioSetupFailed
        }
        
        videoWriter.add(micInput)
        
        // 创建并配置AVAudioEngine录制器
        avAudioEngineRecorder = AVAudioEngineRecorder()
        
        // 设置音频设备
        if let deviceID {
            avAudioEngineRecorder?.setInputDevice(deviceID: deviceID)
        }
        
        print("🎤 AVAudioEngine麦克风录制已配置")
    }
    
    @available(macOS 15.0, *)
    private func setupMicrophoneInput(videoWriter: AVAssetWriter) throws {
        // 配置麦克风音频输入（独立轨道）
        let micSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,  // 麦克风通常是单声道
            AVEncoderBitRateKey: 128000
        ]
        
        microphoneWriterInput = AVAssetWriterInput(mediaType: .audio, outputSettings: micSettings)
        microphoneWriterInput?.expectsMediaDataInRealTime = true
        
        guard let micInput = microphoneWriterInput else {
            throw RecordingError.audioSetupFailed
        }
        
        guard videoWriter.canAdd(micInput) else {
            throw RecordingError.audioSetupFailed
        }
        
        videoWriter.add(micInput)
        print("🎤 SCK麦克风输入已配置")
    }
    
    // MARK: - 视频写入器设置
    private func setupVideoWriter(width: Int, height: Int, outputURL: URL) throws {
        // 删除已存在的文件
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        
        // 创建视频写入器（使用 .mov 以便后续混音和兼容性更好）
        videoWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        
        guard let writer = videoWriter else {
            throw RecordingError.writerSetupFailed
        }
        
        // First quality step: raise the encoder bitrate while keeping the
        // capture pipeline unchanged. This improves text/detail clarity without
        // reintroducing the SCK startup pressure from later experiments.
        let totalPixels = width * height
        let bitsPerPixel: Double
        
        // 🎯 关键优化：区域录制使用更高的单位像素码率
        // 因为区域录制通常包含更多细节内容（如代码、文字）
        if !isFullScreen {
            // 区域录制：提高单位像素码率
            if totalPixels > 1920 * 1080 {
                bitsPerPixel = 0.24  // 更高质量
            } else if totalPixels > 1280 * 720 {
                bitsPerPixel = 0.28
            } else {
                bitsPerPixel = 0.32  // 小区域使用最高质量
            }
        } else {
            // 全屏录制：标准码率
            if totalPixels > 1920 * 1080 {
                bitsPerPixel = 0.18
            } else if totalPixels > 1280 * 720 {
                bitsPerPixel = 0.20
            } else {
                bitsPerPixel = 0.22
            }
        }
        
        let minimumBitRate = isFullScreen ? 12_000_000 : 16_000_000
        let bitRate = max(minimumBitRate, Int(Double(totalPixels) * bitsPerPixel * Double(Self.screenTargetFrameRate)))
        
        print("🎥 编码优化设置:")
        print("   分辨率: \(width)x\(height)")
        print("   像素总数: \(totalPixels)")
        print("   单位像素码率: \(bitsPerPixel) bits/pixel/frame")
        print("   总码率: \(bitRate) bps (\(bitRate/1000000) Mbps)")
        print("   模式: \(isFullScreen ? "全屏" : "区域")")
        
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: Self.rec709VideoColorProperties(),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoMaxKeyFrameIntervalKey: Self.screenTargetFrameRate / 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: Self.screenTargetFrameRate,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                // 额外的质量参数
                AVVideoQualityKey: isFullScreen ? 0.85 : 0.95  // 区域录制使用更高质量
            ]
        ]
        
        videoWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoWriterInput?.expectsMediaDataInRealTime = true
        
        guard let writerInput = videoWriterInput else {
            throw RecordingError.writerSetupFailed
        }
        
        // 像素缓冲适配器
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        
        pixelBufferAdapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )
        
        writer.add(writerInput)
        
        // 注意：不在这里调用 startWriting()，需要先添加音频输入
        
        recordingStartTime = CMTime.zero
        
        print("🎥 视频写入器配置完成")
    }

    // MARK: - 独立摄像头视频轨
    private func startCameraTrackRecording() {
        guard !isCameraTrackRecording, let outputURL else { return }

        cameraOutputURL = Self.siblingOutputURL(for: outputURL, suffix: "camera", extension: "mov")
        overlayMetadataURL = Self.siblingOutputURL(for: outputURL, suffix: "overlay", extension: "json")
        cameraFrameCount = 0
        cameraFirstFrameTime = nil
        cameraOutputDimensions = nil
        overlayMetadataStartTime = nil
        lastCameraElapsedTime = nil
        overlayMetadataSamples = []

        if let cameraOutputURL, FileManager.default.fileExists(atPath: cameraOutputURL.path) {
            try? FileManager.default.removeItem(at: cameraOutputURL)
        }
        if let overlayMetadataURL, FileManager.default.fileExists(atPath: overlayMetadataURL.path) {
            try? FileManager.default.removeItem(at: overlayMetadataURL)
        }

        isCameraTrackRecording = true
        cameraManager.setRecordingFrameHandler { [weak self] frame in
            self?.appendCameraFrame(frame)
        }

        print("📷 独立摄像头视频轨开始: \(cameraOutputURL?.lastPathComponent ?? "")")
    }

    private func appendCameraFrame(_ frame: CameraFrameSample) {
        guard let videoStartTime = firstVideoFrameTime else { return }

        let sourceTime = frame.timestamp.isValid
            ? frame.timestamp
            : CMTime(value: CMTimeValue(frame.sequence), timescale: 30)

        guard sourceTime >= videoStartTime else { return }

        let processedFrame = CameraFrameProcessor.mirroredVisibleImage(from: frame.pixelBuffer)

        do {
            if cameraWriter == nil {
                let dimensions = CameraFrameProcessor.evenDimensions(for: processedFrame.extent.size)
                try setupCameraVideoWriter(width: dimensions.width, height: dimensions.height)
            }
        } catch {
            print("❌ 摄像头视频写入器创建失败: \(error.localizedDescription)")
            isCameraTrackRecording = false
            cameraManager.setRecordingFrameHandler(nil)
            return
        }

        guard let writer = cameraWriter,
              let writerInput = cameraWriterInput,
              let adapter = cameraPixelBufferAdapter,
              let dimensions = cameraOutputDimensions,
              writer.status == .writing else {
            return
        }

        if cameraFirstFrameTime == nil {
            cameraFirstFrameTime = videoStartTime
            overlayMetadataStartTime = videoStartTime
            writer.startSession(atSourceTime: .zero)
        }

        let rawPresentationTime = CMTimeSubtract(sourceTime, videoStartTime)
        let presentationTime = rawPresentationTime.isValid && rawPresentationTime >= .zero
            ? rawPresentationTime
            : .zero
        lastCameraElapsedTime = presentationTime.seconds.isFinite ? presentationTime.seconds : lastCameraElapsedTime

        if cameraFrameCount % 8 == 0 {
            captureOverlayMetadataSample(at: lastCameraElapsedTime)
        }

        guard writerInput.isReadyForMoreMediaData,
              let outputPixelBuffer = renderCameraFrame(
                processedFrame.image,
                sourceExtent: processedFrame.extent,
                width: dimensions.width,
                height: dimensions.height,
                adapter: adapter
              ) else {
            return
        }

        if adapter.append(outputPixelBuffer, withPresentationTime: presentationTime) {
            cameraFrameCount += 1
            recordingMetrics.updateCamera(
                received: cameraManager.receivedFrameCount,
                written: cameraFrameCount,
                dropped: cameraManager.droppedFrameCount
            )
        } else {
            print("⚠️  摄像头帧写入失败: \(cameraFrameCount)")
        }
    }

    private func setupCameraVideoWriter(width: Int, height: Int) throws {
        guard let cameraOutputURL else { return }

        cameraWriter = try AVAssetWriter(outputURL: cameraOutputURL, fileType: .mov)
        guard let writer = cameraWriter else {
            throw RecordingError.writerSetupFailed
        }

        let bitRate = max(4_000_000, width * height * 4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: Self.rec709VideoColorProperties(),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoMaxKeyFrameIntervalKey: 30,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoQualityKey: 0.9
            ]
        ]

        cameraWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        cameraWriterInput?.expectsMediaDataInRealTime = true

        guard let writerInput = cameraWriterInput, writer.canAdd(writerInput) else {
            throw RecordingError.writerSetupFailed
        }

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]

        cameraPixelBufferAdapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw RecordingError.writerSetupFailed
        }

        cameraOutputDimensions = (width, height)
        print("📷 摄像头视频写入器配置完成: \(width)x\(height)")
    }

    private func renderCameraFrame(
        _ image: CIImage,
        sourceExtent: CGRect,
        width: Int,
        height: Int,
        adapter: AVAssetWriterInputPixelBufferAdaptor
    ) -> CVPixelBuffer? {
        guard let pixelBufferPool = adapter.pixelBufferPool else { return nil }

        var outputPixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &outputPixelBuffer)
        guard status == kCVReturnSuccess, let outputPixelBuffer else {
            return nil
        }

        let outputExtent = CGRect(x: 0, y: 0, width: width, height: height)
        let scaledImage = Self.aspectFill(
            image,
            sourceExtent: sourceExtent,
            targetRect: outputExtent
        )

        cameraCIContext.render(
            scaledImage,
            to: outputPixelBuffer,
            bounds: outputExtent,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        return outputPixelBuffer
    }

    private func stopCameraTrackRecording() async {
        isCameraTrackRecording = false
        cameraManager.setRecordingFrameHandler(nil)

        captureOverlayMetadataSample(at: lastCameraElapsedTime)

        if let writer = cameraWriter {
            cameraWriterInput?.markAsFinished()
            await writer.finishWriting()

            switch writer.status {
            case .completed:
                print("✅ 摄像头视频保存成功: \(cameraOutputURL?.lastPathComponent ?? "")")
            case .failed:
                print("❌ 摄像头视频保存失败: \(writer.error?.localizedDescription ?? "未知错误")")
            case .cancelled:
                print("⚠️  摄像头视频写入被取消")
            default:
                print("⚠️  摄像头视频写入状态未知: \(writer.status.rawValue)")
            }
        }

        recordingMetrics.updateCamera(
            received: cameraManager.receivedFrameCount,
            written: cameraFrameCount,
            dropped: cameraManager.droppedFrameCount
        )

        writeOverlayMetadataFile()

        cameraWriter = nil
        cameraWriterInput = nil
        cameraPixelBufferAdapter = nil
        cameraOutputDimensions = nil
        cameraFirstFrameTime = nil
        overlayMetadataStartTime = nil
        lastCameraElapsedTime = nil
        overlayMetadataSamples = []
    }

    private func captureOverlayMetadataSample(at elapsedTime: Double? = nil) {
        guard enableCameraOverlay,
              overlayMetadataStartTime != nil,
              let snapshot = cameraOverlaySnapshotProvider?() else {
            return
        }

        let elapsedTime = elapsedTime ?? lastCameraElapsedTime ?? 0
        let sample = CameraOverlayMetadataSample(
            time: elapsedTime,
            frame: CodableRect(snapshot.frame),
            shape: metadataValue(for: snapshot.shape),
            size: metadataValue(for: snapshot.size)
        )

        if let lastSample = overlayMetadataSamples.last,
           abs(lastSample.time - sample.time) < 0.2,
           lastSample.frame == sample.frame,
           lastSample.shape == sample.shape,
           lastSample.size == sample.size {
            return
        }

        overlayMetadataSamples.append(sample)
    }

    private func writeOverlayMetadataFile() {
        guard let overlayMetadataURL, let outputURL else { return }

        let metadata = CameraOverlayMetadataFile(
            version: 1,
            screenFile: outputURL.lastPathComponent,
            cameraFile: cameraOutputURL?.lastPathComponent,
            coordinateSpace: "macOS global screen points; origin is bottom-left",
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            recordingMode: recordingModeName,
            recordingRect: recordingRect.map(CodableRect.init),
            samples: overlayMetadataSamples
        )

        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(metadata)
            try data.write(to: overlayMetadataURL)
            print("✅ 摄像头叠加元数据保存成功: \(overlayMetadataURL.lastPathComponent)")
        } catch {
            print("❌ 摄像头叠加元数据保存失败: \(error.localizedDescription)")
        }
    }

    private nonisolated static func siblingOutputURL(for outputURL: URL, suffix: String, extension pathExtension: String) -> URL {
        let baseName = outputURL.deletingPathExtension().lastPathComponent
        return outputURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(baseName)_\(suffix)")
            .appendingPathExtension(pathExtension)
    }

    private func metadataValue(for shape: CameraOverlayShape) -> String {
        switch shape {
        case .circle:
            return "circle"
        case .roundedSquare:
            return "roundedRectangle"
        case .roundedBox:
            return "roundedSquare"
        }
    }

    private func metadataValue(for size: CameraOverlaySize) -> String {
        switch size {
        case .small:
            return "small"
        case .medium:
            return "medium"
        case .large:
            return "large"
        }
    }

    // MARK: - 自动合成视频
    /// The frames a second of a take, which the bit rate is scaled by, or what
    /// screen capture aims for when the file does not say.
    /// The shape the export of this take has: the one asked for, or the
    /// recording's own when it already is that shape.
    private nonisolated static func effectiveAspect(
        _ aspect: RecordingExportAspectRatio,
        forVideoAt url: URL,
        framing: RecordingTakeFraming? = nil
    ) async -> RecordingExportAspectRatio {
        guard aspect != .original,
              let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else {
            return .original
        }
        let upright = size.applying(transform)
        // The shape of the picture, without any black bars taken away.
        let source = TakeFraming.framedSourceSize(
            sourceSize: CGSize(width: abs(upright.width), height: abs(upright.height)),
            framing: framing
        )
        return ExportReframe.targetRatio(for: aspect, sourceSize: source) == nil ? .original : aspect
    }

    private nonisolated static func frameRate(ofVideoAt url: URL) async -> Int {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let rate = try? await track.load(.nominalFrameRate),
              rate >= 1
        else {
            return screenTargetFrameRate
        }
        return Int(rate.rounded())
    }

    private nonisolated static func exportCompositedVideoIfNeeded(
        for screenURL: URL,
        cameraURL: URL?,
        overlayMetadataURL: URL?,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportProgressReporter? = nil
    ) async -> URL? {
        guard let cameraURL,
              let overlayMetadataURL,
              FileManager.default.fileExists(atPath: cameraURL.path),
              FileManager.default.fileExists(atPath: overlayMetadataURL.path) else {
            return nil
        }

        let compositedURL = Self.siblingOutputURL(for: screenURL, suffix: "composited", extension: "mov")
        let tempVideoURL = Self.siblingOutputURL(for: screenURL, suffix: "composited_video_tmp", extension: "mov")

        do {
            let metadataData = try Data(contentsOf: overlayMetadataURL)
            let metadata = try JSONDecoder().decode(CameraOverlayMetadataFile.self, from: metadataData)

            try? FileManager.default.removeItem(at: compositedURL)
            try? FileManager.default.removeItem(at: tempVideoURL)

            print("🎞️  开始合成视频: \(compositedURL.lastPathComponent)")
            let rendered = try Self.renderCompositedVideo(
                screenURL: screenURL,
                cameraURL: cameraURL,
                metadata: metadata,
                outputURL: tempVideoURL,
                exportSettings: exportSettings,
                progress: progress?.handler(for: .render)
            )

            guard rendered else {
                print("❌ 合成视频渲染失败")
                return nil
            }

            var unused: [String] = []
            let muxed = await Self.muxAudioFromScreenVideo(
                screenURL: screenURL,
                videoOnlyURL: tempVideoURL,
                outputURL: compositedURL,
                notes: &unused,
                progress: progress?.handler(for: .audio)
            )

            if muxed {
                try? FileManager.default.removeItem(at: tempVideoURL)
                print("✅ 合成视频保存成功: \(compositedURL.lastPathComponent)")
            } else {
                try FileManager.default.moveItem(at: tempVideoURL, to: compositedURL)
                print("✅ 合成视频保存成功（无音频复用）: \(compositedURL.lastPathComponent)")
            }
            return compositedURL
        } catch {
            print("❌ 合成视频失败: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: tempVideoURL)
            return nil
        }
    }

    private nonisolated static func exportTransparentCameraVideoIfNeeded(
        for screenURL: URL,
        cameraURL: URL?,
        overlayMetadataURL: URL?,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportProgressReporter? = nil
    ) async -> URL? {
        guard let cameraURL,
              let overlayMetadataURL,
              FileManager.default.fileExists(atPath: cameraURL.path),
              FileManager.default.fileExists(atPath: overlayMetadataURL.path) else {
            return nil
        }

        let cameraOnlyURL = Self.siblingOutputURL(for: screenURL, suffix: "camera_only", extension: "mov")

        do {
            let metadataData = try Data(contentsOf: overlayMetadataURL)
            let metadata = try JSONDecoder().decode(CameraOverlayMetadataFile.self, from: metadataData)
            guard !metadata.samples.isEmpty else { return nil }

            try? FileManager.default.removeItem(at: cameraOnlyURL)

            print("🎞️  Rendering transparent camera video: \(cameraOnlyURL.lastPathComponent)")
            let frameRate = await Self.frameRate(ofVideoAt: cameraURL)
            let rendered = try Self.renderTransparentCameraVideo(
                screenURL: screenURL,
                cameraURL: cameraURL,
                metadata: metadata,
                frameRate: frameRate,
                outputURL: cameraOnlyURL,
                exportSettings: exportSettings,
                progress: progress?.handler(for: .render)
            )

            guard rendered else {
                print("❌ Transparent camera render failed")
                try? FileManager.default.removeItem(at: cameraOnlyURL)
                return nil
            }

            print("✅ Transparent camera video saved: \(cameraOnlyURL.lastPathComponent)")
            return cameraOnlyURL
        } catch {
            print("❌ Transparent camera render failed: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: cameraOnlyURL)
            return nil
        }
    }

    /// Where the crop goes: around the speaker for a taller or squarer export,
    /// as chosen by hand where the take has a crop for the shape, and to the
    /// real picture where black bars are to be taken away. Nil where the
    /// recording is used as it is.
    private nonisolated static func planReframe(
        screenURL: URL,
        decision: RecordingEditDecision,
        exportSettings: RecordingExportSettings,
        framing: RecordingTakeFraming?,
        notes: inout [String],
        progress: RecordingExportPassProgress?
    ) async -> ReframePath? {
        let asset = AVURLAsset(url: screenURL)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (naturalSize, transform) = try? await track.load(.naturalSize, .preferredTransform),
              let duration = try? await asset.load(.duration).seconds
        else {
            return nil
        }
        let upright = naturalSize.applying(transform)
        let sourceSize = CGSize(width: abs(upright.width), height: abs(upright.height))
        let aspect = exportSettings.aspectRatio
        let content = TakeFraming.contentRect(sourceSize: sourceSize, framing: framing)

        // The stretches the render keeps, which are the ones that matter.
        let keptRanges = Self.resolvedEditCuts(
            decision.cuts,
            order: decision.order,
            totalDuration: duration,
            hasCamera: false
        )
        .map { $0.startSeconds...$0.endSeconds }

        // The speaker is looked for only when the crop follows them.
        var samples: [FaceSample] = []
        let followsSpeaker = framing?.manualFrame(for: aspect) == nil
            && ExportReframe.targetRatio(for: aspect, sourceSize: content.size) != nil
        if followsSpeaker {
            do {
                samples = try await FaceTrackAnalyzer.analyse(videoURL: screenURL, keptRanges: keptRanges, progress: progress)
            } catch {
                print("⚠️  Looking for the speaker failed: \(error)")
            }
        }
        let path = TakeFraming.path(
            sourceSize: sourceSize,
            framing: framing,
            aspect: aspect,
            samples: samples,
            keptRanges: keptRanges
        )
        if followsSpeaker, let note = path?.note { notes.append(note) }
        return path
    }

    private nonisolated static func exportEditedRecordingIfNeeded(
        for screenURL: URL,
        cameraURL: URL?,
        overlayMetadataURL: URL?,
        decision: RecordingEditDecision,
        outputURL editedURL: URL,
        exportSettings: RecordingExportSettings,
        framing: RecordingTakeFraming? = nil,
        gazeSummary: inout GazeExportSummary?,
        notes: inout [String],
        progress: RecordingExportProgressReporter? = nil
    ) async -> URL? {
        // `editedURL` is a name nothing holds yet, so whatever is there after a
        // failure is this run's own half-written file.
        let tempVideoURL = Self.siblingOutputURL(for: screenURL, suffix: "edited_video_tmp", extension: "mov")

        do {
            let metadata = overlayMetadataURL.flatMap { url -> CameraOverlayMetadataFile? in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(CameraOverlayMetadataFile.self, from: data)
            }

            try? FileManager.default.removeItem(at: tempVideoURL)

            // Eye contact works on the picture of the speaker: the whole take
            // when it was recorded without the screen, otherwise the camera.
            let isCameraOnlyTake = CapturedRecordingOutput(
                outputURL: screenURL,
                cameraURL: cameraURL,
                overlayMetadataURL: overlayMetadataURL
            ).isCameraOnlyRecording
            var gazeFilter: GazeFrameFilter?
            if exportSettings.eyeContactEnabled {
                (gazeFilter, gazeSummary) = GazeFrameFilter.forExport(
                    hasCameraPicture: isCameraOnlyTake || cameraURL != nil
                )
            }

            // A taller or squarer export of a take recorded without the screen
            // is cropped around the speaker, who is found first.
            // The black bars of an imported take are taken away, and a crop
            // chosen by hand is used, whatever the shape.
            let takeFraming = isCameraOnlyTake ? framing : nil
            var reframe: ReframePath?
            let isFramed = takeFraming?.activeContent != nil
                || takeFraming?.manualFrame(for: exportSettings.aspectRatio) != nil
            if isCameraOnlyTake, exportSettings.aspectRatio != .original || isFramed {
                reframe = await Self.planReframe(
                    screenURL: screenURL,
                    decision: decision,
                    exportSettings: exportSettings,
                    framing: takeFraming,
                    notes: &notes,
                    progress: progress?.handler(for: .faceFinding)
                )
            }

            // Other takes shown over this one are found and checked first, once.
            // None, and so nothing looked for, in an edit without cutaways.
            var cutawayClips: [ResolvedCutaway] = []
            if !decision.cutaways.isEmpty {
                let project = RecordingTimedImageFiles.sessionDirectory(forRecordingAt: screenURL).deletingLastPathComponent()
                cutawayClips = await CutawayClips.resolve(decision.cutaways, inProject: project, notes: &notes)
            }

            // Clips played in sequence are checked once more here. The editor and
            // the start of the export refuse first, so this is the last stop for
            // one that went missing in between: none is rendered without.
            var sequenceClips: [ResolvedSequenceClip] = []
            if !decision.clips.isEmpty {
                let project = SequenceClips.projectURL(forRecordingAt: screenURL)
                let checked = await SequenceClips.check(decision.clips, inProject: project)
                guard checked.problems.isEmpty else {
                    notes.append(SequenceClips.refusal(for: checked.problems))
                    return nil
                }
                sequenceClips = checked.found
            }

            print("🎞️  Rendering edited recording: \(editedURL.lastPathComponent)")
            let rendered = try Self.renderEditedVideo(
                screenURL: screenURL,
                cameraURL: cameraURL,
                metadata: metadata,
                decision: decision,
                outputURL: tempVideoURL,
                exportSettings: exportSettings,
                gazeFilter: gazeFilter,
                gazeFiltersScreenStream: isCameraOnlyTake,
                reframe: reframe,
                framing: takeFraming,
                cutawayClips: cutawayClips,
                sequenceClips: sequenceClips,
                notes: &notes,
                progress: progress?.handler(for: .render)
            )

            if let gazeFilter {
                gazeSummary = gazeFilter.summary
                print("👁️  \(gazeFilter.summary.logLine)")
            }

            guard rendered else {
                print("❌ Edited recording render failed")
                try? FileManager.default.removeItem(at: tempVideoURL)
                return nil
            }

            let muxed = await Self.muxAudioFromScreenVideo(
                screenURL: screenURL,
                videoOnlyURL: tempVideoURL,
                outputURL: editedURL,
                cuts: decision.cuts,
                cutOrder: decision.order,
                clips: sequenceClips,
                audio: exportSettings.audio,
                isCameraOnlyTake: isCameraOnlyTake,
                notes: &notes,
                progress: progress?.handler(for: .audio)
            )

            if muxed {
                try? FileManager.default.removeItem(at: tempVideoURL)
                print("✅ Edited recording saved: \(editedURL.lastPathComponent)")
            } else {
                try? FileManager.default.removeItem(at: editedURL)
                try FileManager.default.moveItem(at: tempVideoURL, to: editedURL)
                print("✅ Edited recording saved without audio remux: \(editedURL.lastPathComponent)")
            }

            return editedURL
        } catch {
            print("❌ Edited recording render failed: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: tempVideoURL)
            try? FileManager.default.removeItem(at: editedURL)
            return nil
        }
    }

    private nonisolated static func renderCompositedVideo(
        screenURL: URL,
        cameraURL: URL,
        metadata: CameraOverlayMetadataFile,
        outputURL: URL,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportPassProgress? = nil
    ) throws -> Bool {
        let screenAsset = AVURLAsset(url: screenURL)
        let cameraAsset = AVURLAsset(url: cameraURL)

        guard let screenTrack = screenAsset.tracks(withMediaType: .video).first,
              let cameraTrack = cameraAsset.tracks(withMediaType: .video).first else {
            return false
        }

        let screenSize = Self.normalizedVideoSize(for: screenTrack)
        let outputSize = exportSettings.outputSize(for: screenSize)
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)

        let screenReader = try AVAssetReader(asset: screenAsset)
        let cameraReader = try AVAssetReader(asset: cameraAsset)

        let readerSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        let screenOutput = AVAssetReaderTrackOutput(track: screenTrack, outputSettings: readerSettings)
        screenOutput.alwaysCopiesSampleData = false
        guard screenReader.canAdd(screenOutput) else { return false }
        screenReader.add(screenOutput)

        let cameraOutput = AVAssetReaderTrackOutput(track: cameraTrack, outputSettings: readerSettings)
        cameraOutput.alwaysCopiesSampleData = false
        guard cameraReader.canAdd(cameraOutput) else { return false }
        cameraReader.add(cameraOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoColorPropertiesKey: Self.rec709VideoColorProperties(),
            AVVideoCompressionPropertiesKey: exportSettings.videoCompressionProperties(
                for: outputSize,
                keyFrameInterval: Self.screenTargetFrameRate / 2,
                expectedFrameRate: Self.screenTargetFrameRate
            )
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]

        let adapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(writerInput) else { return false }
        writer.add(writerInput)

        guard screenReader.startReading(),
              cameraReader.startReading(),
              writer.startWriting() else {
            return false
        }

        writer.startSession(atSourceTime: .zero)

        let ciContext = CIContext()
        var currentCameraPixelBuffer: CVPixelBuffer?
        var currentCameraTime = CMTime.zero
        var nextCameraSample = cameraOutput.copyNextSampleBuffer()
        var maskCache: [String: CIImage] = [:]
        let outputExtent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)

        func advanceCameraFrame(to screenTime: CMTime) {
            while let sample = nextCameraSample {
                let sampleTime = CMSampleBufferGetPresentationTimeStamp(sample)
                guard sampleTime <= screenTime || currentCameraPixelBuffer == nil else {
                    break
                }

                if let pixelBuffer = CMSampleBufferGetImageBuffer(sample) {
                    currentCameraPixelBuffer = pixelBuffer
                    currentCameraTime = sampleTime
                }

                nextCameraSample = cameraOutput.copyNextSampleBuffer()
            }
        }

        let screenDuration = CMTimeGetSeconds(screenAsset.duration)

        while let screenSample = screenOutput.copyNextSampleBuffer() {
            let screenTime = CMSampleBufferGetPresentationTimeStamp(screenSample)
            advanceCameraFrame(to: screenTime)

            guard let screenPixelBuffer = CMSampleBufferGetImageBuffer(screenSample),
                  let outputPixelBuffer = Self.createPixelBuffer(from: adapter) else {
                continue
            }

            let screenImage = CIImage(cvPixelBuffer: screenPixelBuffer)
            let cameraImage = currentCameraPixelBuffer.map { CIImage(cvPixelBuffer: $0) }
            let seconds = max(0, CMTimeGetSeconds(screenTime))
            let sample = Self.overlaySample(at: seconds, in: metadata.samples)
            let composedImage = Self.composeScreenImage(
                screenImage,
                cameraImage: cameraImage,
                overlaySample: sample,
                metadata: metadata,
                outputExtent: outputExtent,
                maskCache: &maskCache
            )

            ciContext.render(
                composedImage,
                to: outputPixelBuffer,
                bounds: outputExtent,
                colorSpace: RecordingVideoColor.renderColorSpace
            )
            RecordingVideoColor.tag(outputPixelBuffer)

            guard Self.waitForWriter(writer, input: writerInput) else { break }

            let presentationTime = screenTime.isValid ? screenTime : currentCameraTime
            adapter.append(outputPixelBuffer, withPresentationTime: presentationTime)
            if screenDuration > 0 {
                progress?(seconds / screenDuration)
            }
        }

        screenReader.cancelReading()
        cameraReader.cancelReading()
        // A writer that has failed cannot be finished, only given up on.
        guard writer.status == .writing else { return false }
        writerInput.markAsFinished()

        let completed = DispatchSemaphore(value: 0)
        writer.finishWriting {
            completed.signal()
        }
        completed.wait()

        return writer.status == .completed
    }

    private nonisolated static func renderEditedVideo(
        screenURL: URL,
        cameraURL: URL?,
        metadata: CameraOverlayMetadataFile?,
        decision: RecordingEditDecision,
        outputURL: URL,
        exportSettings: RecordingExportSettings,
        gazeFilter: GazeFrameFilter? = nil,
        gazeFiltersScreenStream: Bool = false,
        reframe: ReframePath? = nil,
        framing: RecordingTakeFraming? = nil,
        cutawayClips: [ResolvedCutaway] = [],
        sequenceClips: [ResolvedSequenceClip] = [],
        notes: inout [String],
        progress: RecordingExportPassProgress? = nil
    ) throws -> Bool {
        let screenAsset = AVURLAsset(url: screenURL)
        guard let screenTrack = screenAsset.tracks(withMediaType: .video).first else {
            return false
        }

        let screenSize = Self.normalizedVideoSize(for: screenTrack)
        // The size is that of the real picture, where black bars are taken away.
        let outputSize = exportSettings.editedOutputSize(
            for: TakeFraming.framedSourceSize(sourceSize: screenSize, framing: framing)
        )
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)
        let outputExtent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)

        let readerSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        /// A reader of the screen take, over all of it or one stretch.
        func makeScreenReader(range: CMTimeRange?) throws -> (AVAssetReader, AVAssetReaderTrackOutput)? {
            let reader = try AVAssetReader(asset: screenAsset)
            if let range { reader.timeRange = range }
            let output = AVAssetReaderTrackOutput(track: screenTrack, outputSettings: readerSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            return (reader, output)
        }

        let cameraAsset = cameraURL.map { AVURLAsset(url: $0) }
        let cameraTrack = cameraAsset?.tracks(withMediaType: .video).first

        /// The same for the camera, if the take has one.
        func makeCameraReader(range: CMTimeRange?) throws -> (AVAssetReader, AVAssetReaderTrackOutput)? {
            guard let cameraAsset, let cameraTrack else { return nil }
            let reader = try AVAssetReader(asset: cameraAsset)
            if let range { reader.timeRange = range }
            let output = AVAssetReaderTrackOutput(track: cameraTrack, outputSettings: readerSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return nil }
            reader.add(output)
            return (reader, output)
        }

        guard var (screenReader, screenOutput) = try makeScreenReader(range: nil) else { return false }
        var cameraReader: AVAssetReader?
        var cameraOutput: AVAssetReaderTrackOutput?
        if let camera = try makeCameraReader(range: nil) {
            (cameraReader, cameraOutput) = (camera.0, camera.1)
        }

        // Clips played in sequence push the take's footage later, and a clip in
        // the middle of a stretch splits it. With none, the cuts are as they were.
        let programme = RecordingProgramme.resolve(
            decision.cuts,
            order: decision.order,
            totalDuration: CMTimeGetSeconds(screenAsset.duration),
            hasCamera: cameraOutput != nil,
            insertions: sequenceClips.map(\.clip.insertion)
        )
        let resolvedCuts = programme.resolvedCuts
        guard !resolvedCuts.isEmpty else { return false }

        // A taller or squarer export of a take recorded without the screen is
        // cropped around the speaker, who was found before this began. Other
        // takes are put in the new shape whole, as the layout of each cut says.
        var canvasExtent = outputExtent
        var reframeScale = 1.0
        if let reframe {
            reframeScale = ExportReframe.scale(cropSize: reframe.cropSize, outputSize: outputSize)
            canvasExtent = CGRect(x: 0, y: 0, width: screenSize.width * reframeScale, height: screenSize.height * reframeScale)
        }
        // The take is read once, forwards. A cut that has been moved to play
        // earlier means reading again from where it begins, so each stretch that
        // goes forwards is read by readers of its own. An edit in the order of
        // the recording is one stretch, and takes the readers above.
        let runs = RecordingEditOrder.forwardRuns(of: resolvedCuts.map { ($0.startSeconds, $0.endSeconds) })

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let maxFrameRate = exportSettings.video.maxFrameRate
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoColorPropertiesKey: Self.rec709VideoColorProperties(),
            AVVideoCompressionPropertiesKey: exportSettings.videoCompressionProperties(
                for: outputSize,
                keyFrameInterval: Self.screenTargetFrameRate / 2,
                expectedFrameRate: maxFrameRate ?? Self.screenTargetFrameRate
            )
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]

        let adapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(writerInput) else { return false }
        writer.add(writerInput)

        guard runs.count > 1 || screenReader.startReading(),
              writer.startWriting() else {
            return false
        }

        if runs.count == 1, cameraReader?.startReading() != true {
            cameraReader = nil
            cameraOutput = nil
        }

        writer.startSession(atSourceTime: .zero)

        let ciContext = CIContext()
        var currentCameraPixelBuffer: CVPixelBuffer?
        var currentCameraTime = CMTime.zero
        var nextCameraSample = runs.count == 1 ? cameraOutput?.copyNextSampleBuffer() : nil
        var maskCache: [String: CIImage] = [:]
        var cutIndex = 0
        var gazeCutIndex = 0
        var gazeCameraPixelBuffer: CVPixelBuffer?
        var gazeCameraTime: CMTime?

        // The take's own footage, which eye contact works on, and the whole
        // video with any clips, which the progress and the captions follow.
        let takeSeconds = resolvedCuts.reduce(0) { $0 + ($1.endSeconds - $1.startSeconds) }
        let editedSeconds = programme.outputDuration
        if let gazeFilter,
           let frameRate = gazeFiltersScreenStream
               ? screenTrack.nominalFrameRate
               : cameraOutput?.track.nominalFrameRate {
            gazeFilter.expectedFrameCount = Int(takeSeconds * min(Double(frameRate), Double(maxFrameRate ?? .max)))
        }

        // Drawn once; each frame only picks its opacity and place.
        var lowerThird: LowerThirdOverlay?
        if var configuration = exportSettings.lowerThird {
            // After an intro it starts on the take's own footage, as long after
            // that begins as it would at the start of a take with no intro.
            configuration.startDelay += programme.stretches.first?.outputStart ?? 0
            let made = LowerThirdOverlay.make(
                configuration: configuration,
                frameSize: outputSize,
                captionsEnabled: exportSettings.captionsEnabled,
                captionPlacement: exportSettings.captionPlacement,
                captionSize: exportSettings.captionSize,
                exportDuration: editedSeconds
            )
            lowerThird = made.overlay
            if made.failed {
                notes.append("The name caption could not be drawn, so the export has none.")
            }
        }

        // The logo and the pictures, drawn once. Nil, and so no change to a
        // frame, with none chosen or added.
        let overlayPieces = resolvedCuts.map {
            OverlayTimePiece(sourceStart: $0.startSeconds, sourceEnd: $0.endSeconds, outputStart: $0.outputStartSeconds)
        }
        let sessionDirectory = RecordingTimedImageFiles.sessionDirectory(forRecordingAt: screenURL)
        let frameOverlays = RecordingFrameOverlays.make(
            settings: exportSettings,
            frameSize: outputSize,
            nameCaptionEnabled: lowerThird != nil,
            timedImages: RecordingFrameOverlays.TimedImages(
                images: decision.images,
                pieces: overlayPieces,
                url: { image in
                    RecordingTimedImageFiles.url(forFile: image.file, recordingURL: screenURL, sessionDirectory: sessionDirectory)
                }
            ),
            clipRanges: programme.clips.map { $0.outputStart...$0.outputEnd },
            notes: &notes
        )
        // Other takes' pictures over this one. Nil, and so no change to a frame,
        // in an edit without any that could be found.
        let cutawayFeeder = cutawayClips.isEmpty ? nil : CutawayFeeder(
            items: cutawayClips,
            pieces: overlayPieces,
            outputSize: outputSize,
            aspect: exportSettings.aspectRatio
        )
        defer { cutawayFeeder?.finish() }
        // A still screen sends no frames, so a picture fading over one, or a
        // clip playing over one, is given them. Empty, and so never used,
        // unless one of those is there.
        let fadeWindows = (frameOverlays?.fadeWindows ?? []) + (cutawayFeeder?.activeRanges ?? [])
        let fillRate = Double(min(maxFrameRate ?? 30, 30))
        var heldFrame: CIImage?
        var lastDrawnSeconds: Double?

        func advanceCameraFrame(to screenTime: CMTime) {
            while let sample = nextCameraSample {
                let sampleTime = CMSampleBufferGetPresentationTimeStamp(sample)
                guard sampleTime <= screenTime || currentCameraPixelBuffer == nil else {
                    break
                }

                if let pixelBuffer = CMSampleBufferGetImageBuffer(sample) {
                    currentCameraPixelBuffer = pixelBuffer
                    currentCameraTime = sampleTime
                }

                nextCameraSample = cameraOutput?.copyNextSampleBuffer()
            }
        }

        var frameLimiter = maxFrameRate.map(RecordingExportFrameLimiter.init(maxFrameRate:))
        var writerFailed = false

        /// Frames drawn from the held picture where the take sent none and a
        /// picture is fading or a clip is playing. Nothing when neither is.
        func drawFillFrames(after last: Double, before next: Double, held: CIImage) {
            guard !fadeWindows.isEmpty else { return }
            for fill in RecordingFrameClock.fillTimes(after: last, before: next, rate: fillRate, active: fadeWindows) {
                guard frameLimiter?.shouldKeep(fill) != false,
                      let fillBuffer = Self.createPixelBuffer(from: adapter),
                      Self.waitForWriter(writer, input: writerInput)
                else { continue }
                autoreleasepool {
                    let base = cutawayFeeder?.picture(atOutput: fill) ?? held
                    let image = frameOverlays?.composited(over: base, atOutput: fill) ?? base
                    let finished = lowerThird?.composited(over: image, at: fill) ?? image
                    ciContext.render(finished, to: fillBuffer, bounds: outputExtent, colorSpace: RecordingVideoColor.renderColorSpace)
                    RecordingVideoColor.tag(fillBuffer)
                }
                adapter.append(fillBuffer, withPresentationTime: CMTime(seconds: fill, preferredTimescale: 600))
            }
        }

        // Clips played in sequence, in play order, and the next one still to draw.
        let clipSlots = programme.clips
        let clipsByID = Dictionary(sequenceClips.map { ($0.clip.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextClip = 0

        /// A clip's frames from its own file, each put into the export's frame
        /// and stamped at its place in the export. Only the clip's picture: no
        /// eye contact, layout or crop, and no name caption, which is the
        /// take's. The logo goes over it only if asked to.
        func drawClip(_ slot: RecordingProgramme.ClipSlot) {
            // What the take had on screen is not what comes back after a clip.
            heldFrame = nil
            lastDrawnSeconds = nil
            gazeFilter?.reset()
            gazeCameraTime = nil
            gazeCameraPixelBuffer = nil
            guard let resolved = clipsByID[slot.insertion.id] else { return }
            let clip = resolved.clip
            guard let clipReader = try? AVAssetReader(asset: resolved.asset) else {
                writerFailed = true
                return
            }
            clipReader.timeRange = CMTimeRange(
                start: CMTime(seconds: clip.clipStart, preferredTimescale: 600),
                end: CMTime(seconds: clip.clipEnd, preferredTimescale: 600)
            )
            let clipOutput = AVAssetReaderTrackOutput(track: resolved.track, outputSettings: readerSettings)
            clipOutput.alwaysCopiesSampleData = false
            guard clipReader.canAdd(clipOutput) else {
                writerFailed = true
                return
            }
            clipReader.add(clipOutput)
            guard clipReader.startReading() else {
                writerFailed = true
                return
            }
            defer { clipReader.cancelReading() }

            var isFirstFrame = true
            while let sample = clipOutput.copyNextSampleBuffer() {
                let clipSeconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                guard clipSeconds.isFinite else { continue }
                // The first frame stands for the clip's start, however shortly after it is stamped.
                let into = isFirstFrame ? 0 : max(0, clipSeconds - clip.clipStart)
                guard into < slot.insertion.duration else { break }
                let outputSeconds = slot.outputStart + into
                if frameLimiter?.shouldKeep(outputSeconds) == false { continue }
                guard let clipBuffer = CMSampleBufferGetImageBuffer(sample),
                      let outputPixelBuffer = Self.createPixelBuffer(from: adapter)
                else { continue }
                isFirstFrame = false

                autoreleasepool {
                    let picture = CutawayFeeder.framedPicture(
                        clipBuffer,
                        framing: resolved.framing,
                        fit: clip.fit,
                        outputSize: outputSize,
                        aspect: exportSettings.aspectRatio
                    ) ?? CIImage(color: .black).cropped(to: outputExtent)
                    let finalImage = frameOverlays?.composited(over: picture, atOutput: outputSeconds) ?? picture
                    ciContext.render(
                        finalImage,
                        to: outputPixelBuffer,
                        bounds: outputExtent,
                        colorSpace: RecordingVideoColor.renderColorSpace
                    )
                    RecordingVideoColor.tag(outputPixelBuffer)
                }
                guard Self.waitForWriter(writer, input: writerInput) else {
                    writerFailed = true
                    return
                }
                adapter.append(outputPixelBuffer, withPresentationTime: CMTime(seconds: outputSeconds, preferredTimescale: 600))
                if editedSeconds > 0 {
                    progress?(outputSeconds / editedSeconds)
                }
            }
        }

        for run in runs {
            if runs.count > 1 {
                // From a little before, so that the camera picture in place at
                // the first frame is the one that was current then.
                let first = resolvedCuts[run.lowerBound].startSeconds
                let last = resolvedCuts[run.upperBound - 1].endSeconds
                let screenRange = CMTimeRange(
                    start: CMTime(seconds: max(0, first - 0.05), preferredTimescale: 600),
                    end: CMTime(seconds: last + 0.1, preferredTimescale: 600)
                )
                let cameraRange = CMTimeRange(
                    start: CMTime(seconds: max(0, first - 1), preferredTimescale: 600),
                    end: CMTime(seconds: last + 0.1, preferredTimescale: 600)
                )
                guard let screen = try makeScreenReader(range: screenRange), screen.0.startReading() else {
                    writerFailed = true
                    break
                }
                (screenReader, screenOutput) = (screen.0, screen.1)
                cameraReader = nil
                cameraOutput = nil
                if let camera = try makeCameraReader(range: cameraRange), camera.0.startReading() {
                    (cameraReader, cameraOutput) = (camera.0, camera.1)
                }
                nextCameraSample = cameraOutput?.copyNextSampleBuffer()
                currentCameraPixelBuffer = nil
                currentCameraTime = .zero
            }
            cutIndex = run.lowerBound

            while let screenSample = screenOutput.copyNextSampleBuffer() {
                let screenTime = CMSampleBufferGetPresentationTimeStamp(screenSample)
                let screenSeconds = CMTimeGetSeconds(screenTime)
                guard screenSeconds.isFinite else { continue }

                while cutIndex < run.upperBound,
                      screenSeconds >= resolvedCuts[cutIndex].endSeconds {
                    cutIndex += 1
                }

                guard cutIndex < run.upperBound else { break }

                let resolvedCut = resolvedCuts[cutIndex]
                guard screenSeconds >= resolvedCut.startSeconds,
                      screenSeconds <= resolvedCut.endSeconds else {
                    continue
                }

                // Before any work is done on a frame that is not wanted.
                let outputSeconds = resolvedCut.outputStartSeconds + (screenSeconds - resolvedCut.startSeconds)
                // Clips that play before this footage come first.
                while nextClip < clipSlots.count, clipSlots[nextClip].outputStart <= outputSeconds + 0.000_5 {
                    drawClip(clipSlots[nextClip])
                    nextClip += 1
                    if writerFailed { break }
                }
                if writerFailed { break }
                if let held = heldFrame, let last = lastDrawnSeconds {
                    drawFillFrames(after: last, before: outputSeconds, held: held)
                }
                if frameLimiter?.shouldKeep(outputSeconds) == false {
                    continue
                }

                advanceCameraFrame(to: screenTime)

                guard let screenPixelBuffer = CMSampleBufferGetImageBuffer(screenSample),
                      let outputPixelBuffer = Self.createPixelBuffer(from: adapter) else {
                    continue
                }

                var screenPicture = screenPixelBuffer
                var cameraPicture = currentCameraPixelBuffer
                if let gazeFilter {
                    if gazeCutIndex != cutIndex {
                        // Start tracking afresh only when footage was skipped. A cut that
                        // only changes the layout runs straight on, and a restart there
                        // shows for a few frames when the speaker is looking away.
                        if abs(resolvedCut.startSeconds - resolvedCuts[gazeCutIndex].endSeconds) > 0.001 {
                            gazeFilter.reset()
                        }
                        gazeCutIndex = cutIndex
                    }
                    if gazeFiltersScreenStream {
                        screenPicture = gazeFilter.process(screenPixelBuffer, at: screenSeconds)
                    } else if resolvedCut.cut.layoutMode.requiresCamera, let cameraFrame = currentCameraPixelBuffer {
                        // Once per camera frame: the screen usually runs at twice the camera's rate.
                        if gazeCameraTime != currentCameraTime {
                            gazeCameraTime = currentCameraTime
                            gazeCameraPixelBuffer = gazeFilter.process(cameraFrame, at: CMTimeGetSeconds(currentCameraTime))
                        }
                        cameraPicture = gazeCameraPixelBuffer
                    } else {
                        gazeFilter.reset()
                        gazeCameraTime = nil
                        gazeCameraPixelBuffer = nil
                    }
                }

                // Core Image autoreleases what it is given. Without a pool here every
                // corrected frame (8 MB at 1080p) stays alive until the export ends.
                autoreleasepool {
                    let screenImage = CIImage(cvPixelBuffer: screenPicture)
                    let cameraImage = cameraPicture.map { CIImage(cvPixelBuffer: $0) }
                    let overlaySample = metadata.flatMap { Self.overlaySample(at: screenSeconds, in: $0.samples) }
                    let composedImage = Self.composeEditedImage(
                        screenImage,
                        cameraImage: cameraImage,
                        cut: resolvedCut.cut,
                        overlaySample: overlaySample,
                        outputExtent: canvasExtent,
                        maskCache: &maskCache
                    )

                    // Crop to the speaker, in the one resample the scale
                    // above has already set up.
                    var framedImage = composedImage
                    if let reframe {
                        let rect = reframe.cropRect(atSourceTime: screenSeconds)
                        let scaled = CGRect(
                            x: rect.minX * reframeScale,
                            y: rect.minY * reframeScale,
                            width: rect.width * reframeScale,
                            height: rect.height * reframeScale
                        )
                        let corner = ExportReframe.bottomLeftRect(scaled, inHeight: canvasExtent.height)
                        framedImage = composedImage
                            .clampedToExtent()
                            .transformed(by: CGAffineTransform(translationX: -corner.minX, y: -corner.minY))
                            .cropped(to: outputExtent)
                    }

                    // The logo goes over the picture, then the name caption over
                    // both, last, so that nothing moves it: the picture is final.
                    if !fadeWindows.isEmpty {
                        heldFrame = framedImage
                        lastDrawnSeconds = outputSeconds
                    }
                    // A cutaway replaces the whole picture, and the logo and pictures
                    // go over it. The main picture was still made above, so that
                    // eye contact runs on and there is no seam when it returns.
                    let picture = cutawayFeeder?.picture(atOutput: outputSeconds) ?? framedImage
                    let withOverlays = frameOverlays?.composited(over: picture, atOutput: outputSeconds) ?? picture
                    let finalImage = lowerThird?.composited(over: withOverlays, at: outputSeconds) ?? withOverlays
                    ciContext.render(
                        finalImage,
                        to: outputPixelBuffer,
                        bounds: outputExtent,
                        colorSpace: RecordingVideoColor.renderColorSpace
                    )
                    RecordingVideoColor.tag(outputPixelBuffer)
                }

                guard Self.waitForWriter(writer, input: writerInput) else {
                    writerFailed = true
                    break
                }

                adapter.append(outputPixelBuffer, withPresentationTime: CMTime(seconds: outputSeconds, preferredTimescale: 600))
                // How far through the kept footage this frame is. Counting frames
                // would go astray on screen takes, which skip frames while still.
                if editedSeconds > 0 {
                    progress?(outputSeconds / editedSeconds)
                }
            }

            screenReader.cancelReading()
            cameraReader?.cancelReading()
            if writerFailed { break }
        }

        // Clips that come after all of the take's footage.
        while !writerFailed, nextClip < clipSlots.count {
            drawClip(clipSlots[nextClip])
            nextClip += 1
        }

        // A still screen can end inside a fade or a clip, with no frame left to
        // draw the rest of it on.
        if !writerFailed, let held = heldFrame, let last = lastDrawnSeconds {
            drawFillFrames(after: last, before: editedSeconds, held: held)
        }

        guard writer.status == .writing else { return false }
        writerInput.markAsFinished()

        let completed = DispatchSemaphore(value: 0)
        writer.finishWriting {
            completed.signal()
        }
        completed.wait()

        return writer.status == .completed
    }

    private nonisolated static func renderTransparentCameraVideo(
        screenURL: URL,
        cameraURL: URL,
        metadata: CameraOverlayMetadataFile,
        frameRate: Int,
        outputURL: URL,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportPassProgress? = nil
    ) throws -> Bool {
        let screenAsset = AVURLAsset(url: screenURL)
        let cameraAsset = AVURLAsset(url: cameraURL)

        guard let screenTrack = screenAsset.tracks(withMediaType: .video).first,
              let cameraTrack = cameraAsset.tracks(withMediaType: .video).first else {
            return false
        }

        let screenSize = Self.normalizedVideoSize(for: screenTrack)
        let outputSize = exportSettings.outputSize(for: screenSize)
        let outputWidth = Int(outputSize.width)
        let outputHeight = Int(outputSize.height)

        let cameraReader = try AVAssetReader(asset: cameraAsset)
        let readerSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        let cameraOutput = AVAssetReaderTrackOutput(track: cameraTrack, outputSettings: readerSettings)
        cameraOutput.alwaysCopiesSampleData = false
        guard cameraReader.canAdd(cameraOutput) else { return false }
        cameraReader.add(cameraOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        // Never under 6 Mbit/s: this one is for compositing elsewhere.
        let alphaBitRate = max(
            6_000_000,
            exportSettings.averageBitRate(for: outputSize, frameRate: frameRate)
        )
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoColorPropertiesKey: Self.rec709VideoColorProperties(),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: alphaBitRate,
                AVVideoMaxKeyFrameIntervalKey: Self.screenTargetFrameRate / 2,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: frameRate
            ]
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]

        let adapter = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(writerInput) else { return false }
        writer.add(writerInput)

        guard cameraReader.startReading(),
              writer.startWriting() else {
            return false
        }

        writer.startSession(atSourceTime: .zero)

        let ciContext = CIContext()
        var maskCache: [String: CIImage] = [:]
        let outputExtent = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)

        let cameraDuration = CMTimeGetSeconds(cameraAsset.duration)

        while let cameraSample = cameraOutput.copyNextSampleBuffer() {
            guard let cameraPixelBuffer = CMSampleBufferGetImageBuffer(cameraSample),
                  let outputPixelBuffer = Self.createPixelBuffer(from: adapter) else {
                continue
            }

            let cameraTime = CMSampleBufferGetPresentationTimeStamp(cameraSample)
            let seconds = max(0, CMTimeGetSeconds(cameraTime))
            let sample = Self.overlaySample(at: seconds, in: metadata.samples)
            let composedImage = Self.composeTransparentCameraImage(
                CIImage(cvPixelBuffer: cameraPixelBuffer),
                overlaySample: sample,
                metadata: metadata,
                outputExtent: outputExtent,
                maskCache: &maskCache
            )

            ciContext.render(
                composedImage,
                to: outputPixelBuffer,
                bounds: outputExtent,
                colorSpace: RecordingVideoColor.renderColorSpace
            )
            RecordingVideoColor.tag(outputPixelBuffer)

            guard Self.waitForWriter(writer, input: writerInput) else { break }

            adapter.append(outputPixelBuffer, withPresentationTime: cameraTime.isValid ? cameraTime : .zero)
            if cameraDuration > 0 {
                progress?(seconds / cameraDuration)
            }
        }

        cameraReader.cancelReading()
        guard writer.status == .writing else { return false }
        writerInput.markAsFinished()

        let completed = DispatchSemaphore(value: 0)
        writer.finishWriting {
            completed.signal()
        }
        completed.wait()

        return writer.status == .completed
    }

    /// Waits until the writer wants another frame. False once the writer has
    /// stopped (a full disk, say). A stopped writer owes no more requests, and
    /// waiting on one would leave the export showing as running for good.
    private nonisolated static func waitForWriter(_ writer: AVAssetWriter, input: AVAssetWriterInput) -> Bool {
        while writer.status == .writing {
            if input.isReadyForMoreMediaData { return true }
            Thread.sleep(forTimeInterval: 0.002)
        }
        return false
    }

    /// Runs an export session to its end, passing on how far it has got.
    private nonisolated static func runExport(
        _ exporter: AVAssetExportSession,
        progress: RecordingExportPassProgress?
    ) async -> Bool {
        // Only its progress and status are read from other threads.
        nonisolated(unsafe) let session = exporter
        var timer: DispatchSourceTimer?
        if let progress {
            let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            source.schedule(deadline: .now(), repeating: RecordingExportProgressReporter.minimumInterval)
            source.setEventHandler { progress(Double(session.progress)) }
            source.resume()
            timer = source
        }
        defer { timer?.cancel() }

        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            session.exportAsynchronously {
                continuation.resume(returning: session.status == .completed)
            }
        }
    }

    private nonisolated static func composeScreenImage(
        _ screenImage: CIImage,
        cameraImage: CIImage?,
        overlaySample: CameraOverlayMetadataSample?,
        metadata: CameraOverlayMetadataFile,
        outputExtent: CGRect,
        maskCache: inout [String: CIImage]
    ) -> CIImage {
        let screenBase = Self.aspectFit(
            screenImage,
            sourceExtent: screenImage.extent,
            targetRect: outputExtent
        )
        .cropped(to: outputExtent)

        guard let cameraImage, let overlaySample else {
            return screenBase
        }

        let targetRect = Self.overlayTargetRect(
            from: overlaySample.frame.cgRect,
            metadata: metadata,
            outputExtent: outputExtent
        )

        guard targetRect.width > 1, targetRect.height > 1 else {
            return screenBase
        }

        let scaledCamera = Self.aspectFill(
            cameraImage,
            sourceExtent: cameraImage.extent,
            targetRect: targetRect
        )

        let mask = Self.overlayMask(
            size: targetRect.size,
            shape: overlaySample.shape,
            cache: &maskCache
        ).transformed(by: CGAffineTransform(translationX: targetRect.minX, y: targetRect.minY))

        let blendedImage = scaledCamera.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: screenBase,
            kCIInputMaskImageKey: mask
        ])

        return blendedImage.cropped(to: outputExtent)
    }

    private nonisolated static func composeTransparentCameraImage(
        _ cameraImage: CIImage,
        overlaySample: CameraOverlayMetadataSample?,
        metadata: CameraOverlayMetadataFile,
        outputExtent: CGRect,
        maskCache: inout [String: CIImage]
    ) -> CIImage {
        let transparentBackground = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
            .cropped(to: outputExtent)

        guard let overlaySample else {
            return transparentBackground
        }

        let targetRect = Self.overlayTargetRect(
            from: overlaySample.frame.cgRect,
            metadata: metadata,
            outputExtent: outputExtent
        )

        guard targetRect.width > 1, targetRect.height > 1 else {
            return transparentBackground
        }

        let scaledCamera = Self.aspectFill(
            cameraImage,
            sourceExtent: cameraImage.extent,
            targetRect: targetRect
        )

        let mask = Self.overlayMask(
            size: targetRect.size,
            shape: overlaySample.shape,
            cache: &maskCache
        ).transformed(by: CGAffineTransform(translationX: targetRect.minX, y: targetRect.minY))

        let blendedImage = scaledCamera.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: transparentBackground,
            kCIInputMaskImageKey: mask
        ])

        return blendedImage.cropped(to: outputExtent)
    }

    private nonisolated static func composeEditedImage(
        _ screenImage: CIImage,
        cameraImage: CIImage?,
        cut: RecordingEditCut,
        overlaySample: CameraOverlayMetadataSample?,
        outputExtent: CGRect,
        maskCache: inout [String: CIImage]
    ) -> CIImage {
        let screenBase = Self.aspectFit(
            screenImage,
            sourceExtent: screenImage.extent,
            targetRect: outputExtent
        )
        .cropped(to: outputExtent)

        switch cut.layoutMode {
        case .screenFullScreen:
            return screenBase

        case .cameraFullScreen:
            guard let cameraImage else { return screenBase }
            return Self.aspectFill(
                cameraImage,
                sourceExtent: cameraImage.extent,
                targetRect: outputExtent
            )
            .cropped(to: outputExtent)

        case .screenWithCamera:
            guard let cameraImage else { return screenBase }

            let targetRect = cut.cameraFrame.videoRect(in: outputExtent)
            guard targetRect.width > 1, targetRect.height > 1 else {
                return screenBase
            }

            let scaledCamera = Self.aspectFill(
                cameraImage,
                sourceExtent: cameraImage.extent,
                targetRect: targetRect
            )

            let shape = Self.metadataShapeValue(for: cut.cameraShape)
            let mask = Self.overlayMask(
                size: targetRect.size,
                shape: shape,
                cache: &maskCache
            )
            .transformed(by: CGAffineTransform(translationX: targetRect.minX, y: targetRect.minY))

            let blendedImage = scaledCamera.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: screenBase,
                kCIInputMaskImageKey: mask
            ])

            return blendedImage.cropped(to: outputExtent)
        }
    }

    private nonisolated static func aspectFill(
        _ image: CIImage,
        sourceExtent: CGRect,
        targetRect: CGRect
    ) -> CIImage {
        let scale = max(
            targetRect.width / max(sourceExtent.width, 1),
            targetRect.height / max(sourceExtent.height, 1)
        )
        let scaledWidth = sourceExtent.width * scale
        let scaledHeight = sourceExtent.height * scale
        let translationX = targetRect.midX - scaledWidth / 2 - sourceExtent.minX * scale
        let translationY = targetRect.midY - scaledHeight / 2 - sourceExtent.minY * scale

        return image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: translationX, y: translationY))
    }

    private nonisolated static func aspectFit(
        _ image: CIImage,
        sourceExtent: CGRect,
        targetRect: CGRect
    ) -> CIImage {
        let scale = min(
            targetRect.width / max(sourceExtent.width, 1),
            targetRect.height / max(sourceExtent.height, 1)
        )
        let scaledWidth = sourceExtent.width * scale
        let scaledHeight = sourceExtent.height * scale
        let translationX = targetRect.midX - scaledWidth / 2 - sourceExtent.minX * scale
        let translationY = targetRect.midY - scaledHeight / 2 - sourceExtent.minY * scale

        return image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: translationX, y: translationY))
    }

    private nonisolated static func overlayTargetRect(
        from overlayFrame: CGRect,
        metadata: CameraOverlayMetadataFile,
        outputExtent: CGRect
    ) -> CGRect {
        let sourceRect = metadata.recordingRect?.cgRect ?? outputExtent
        let scaleX = outputExtent.width / max(sourceRect.width, 1)
        let scaleY = outputExtent.height / max(sourceRect.height, 1)
        let uniformScale = min(scaleX, scaleY)
        let center = CGPoint(
            x: (overlayFrame.midX - sourceRect.minX) * scaleX,
            y: (overlayFrame.midY - sourceRect.minY) * scaleY
        )
        let size = CGSize(
            width: overlayFrame.width * uniformScale,
            height: overlayFrame.height * uniformScale
        )

        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private nonisolated static func overlayMask(size: CGSize, shape: String, cache: inout [String: CIImage]) -> CIImage {
        let width = max(2, Int(size.width.rounded()))
        let height = max(2, Int(size.height.rounded()))
        let key = "\(shape)-\(width)x\(height)"

        if let cachedMask = cache[key] {
            return cachedMask
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))

        if shape == "circle" {
            context.fillEllipse(in: rect)
        } else {
            let minSide = min(CGFloat(width), CGFloat(height))
            let radius = min(max(18, minSide * 0.16), minSide * 0.24)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }

        guard let cgImage = context.makeImage() else {
            return CIImage(color: .white).cropped(to: rect)
        }

        let mask = CIImage(cgImage: cgImage)
        cache[key] = mask
        return mask
    }

    private nonisolated static func metadataShapeValue(for shape: CameraOverlayShape) -> String {
        switch shape {
        case .circle:
            return "circle"
        case .roundedSquare:
            return "roundedRectangle"
        case .roundedBox:
            return "roundedSquare"
        }
    }

    /// The cuts as they play: inside the take and not overlapping, in the order
    /// of the recording unless `order` moves them. The picture and the sound
    /// both start from here, so that they cannot disagree.
    private nonisolated static func resolvedEditCuts(
        _ cuts: [RecordingEditCut],
        order: [UUID]? = nil,
        totalDuration: Double,
        hasCamera: Bool,
        insertions: [RecordingProgramme.Insertion] = []
    ) -> [ResolvedRecordingEditCut] {
        RecordingProgramme.resolve(
            cuts,
            order: order,
            totalDuration: totalDuration,
            hasCamera: hasCamera,
            insertions: insertions
        ).resolvedCuts
    }

    private nonisolated static func overlaySample(
        at seconds: Double,
        in samples: [CameraOverlayMetadataSample]
    ) -> CameraOverlayMetadataSample? {
        guard var selectedSample = samples.first else { return nil }

        for sample in samples {
            guard sample.time <= seconds else { break }
            selectedSample = sample
        }

        return selectedSample
    }

    private nonisolated static func createPixelBuffer(from adapter: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
        guard let pixelBufferPool = adapter.pixelBufferPool else { return nil }

        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &pixelBuffer)
        guard status == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    private nonisolated static func normalizedVideoSize(for track: AVAssetTrack) -> CGSize {
        let naturalSize = track.naturalSize.applying(track.preferredTransform)
        return CGSize(width: abs(naturalSize.width), height: abs(naturalSize.height))
    }

    private nonisolated static func muxAudioFromScreenVideo(
        screenURL: URL,
        videoOnlyURL: URL,
        outputURL: URL,
        cuts: [RecordingEditCut]? = nil,
        cutOrder: [UUID]? = nil,
        clips: [ResolvedSequenceClip] = [],
        audio: RecordingExportAudioOptions = RecordingExportAudioOptions(),
        isCameraOnlyTake: Bool = false,
        notes: inout [String],
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        // Mixing the sound is most of the work; joining it to the picture is quick.
        let mixProgress = RecordingExportProgressReporter.slice(progress, from: 0, to: 0.8)
        let joinProgress = RecordingExportProgressReporter.slice(progress, from: 0.8, to: 1)
        let screenAsset = AVURLAsset(url: screenURL)
        let videoAsset = AVURLAsset(url: videoOnlyURL)
        let audioTracks = screenAsset.tracks(withMediaType: .audio)

        // A take with no sound of its own can still lead into a clip that has some.
        guard !audioTracks.isEmpty || !clips.isEmpty,
              let videoTrack = videoAsset.tracks(withMediaType: .video).first else {
            return false
        }

        if let cuts {
            return await Self.muxVideoWithEditedAudio(
                videoAsset: videoAsset,
                videoTrack: videoTrack,
                sourceDuration: screenAsset.duration,
                audioTracks: audioTracks,
                outputURL: outputURL,
                cuts: cuts,
                cutOrder: cutOrder,
                clips: clips,
                audio: audio,
                isCameraOnlyTake: isCameraOnlyTake,
                notes: &notes,
                progress: progress
            )
        }

        if audioTracks.count > 1 {
            let mixedAudioURL = Self.siblingOutputURL(for: screenURL, suffix: "mixed_audio_tmp", extension: "m4a")
            try? FileManager.default.removeItem(at: mixedAudioURL)

            let mixed = await Self.exportSingleMixedAudioTrack(
                audioTracks: audioTracks,
                duration: videoAsset.duration,
                outputURL: mixedAudioURL,
                progress: mixProgress
            )

            if mixed {
                defer { try? FileManager.default.removeItem(at: mixedAudioURL) }
                if await Self.muxVideoWithSingleAudioTrack(
                    videoAsset: videoAsset,
                    videoTrack: videoTrack,
                    audioURL: mixedAudioURL,
                    outputURL: outputURL,
                    progress: joinProgress
                ) {
                    return true
                }
                print("⚠️  Single-track audio mux failed; falling back to passthrough audio tracks")
            } else {
                print("⚠️  Mixed audio export failed; falling back to passthrough audio tracks")
            }
        }

        return await Self.muxVideoWithPassthroughAudioTracks(
            videoAsset: videoAsset,
            videoTrack: videoTrack,
            audioTracks: audioTracks,
            outputURL: outputURL,
            progress: joinProgress
        )
    }

    private nonisolated static func muxVideoWithEditedAudio(
        videoAsset: AVURLAsset,
        videoTrack: AVAssetTrack,
        sourceDuration: CMTime,
        audioTracks: [AVAssetTrack],
        outputURL: URL,
        cuts: [RecordingEditCut],
        cutOrder: [UUID]? = nil,
        clips: [ResolvedSequenceClip] = [],
        audio: RecordingExportAudioOptions,
        isCameraOnlyTake: Bool,
        notes: inout [String],
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        let sourceDurationSeconds = CMTimeGetSeconds(sourceDuration)
        // The take's sound lands where its picture does, after any intro, and
        // each clip's sound plays in its own place.
        let sequence = clips.map(\.clip)
        let programme = RecordingProgramme.resolve(
            cuts,
            order: cutOrder,
            totalDuration: sourceDurationSeconds,
            hasCamera: true,
            insertions: sequence.insertions
        )
        guard !programme.stretches.isEmpty else { return false }
        let segments = programme.soundSegments(clips: sequence)
        var clipSources: [ExportSoundSource] = []
        for (index, clip) in clips.enumerated() {
            let tracks = (try? await clip.asset.loadTracks(withMediaType: .audio)) ?? []
            let clipDuration = (try? await clip.asset.load(.duration))?.seconds ?? 0
            var counts: [Int] = []
            for track in tracks {
                counts.append(await ExportAudioProcessor.channelCount(of: track))
            }
            clipSources.append(ExportSoundSource(
                source: index + 1,
                tracks: tracks,
                duration: clipDuration,
                // A clip with one sound track is its own microphone, or a video
                // with a single mix; one with two is a screen take, with the
                // computer's sound that noise reduction would strip.
                reducesNoise: ExportAudioPlan.canReduceNoise(channelCounts: counts, isCameraOnly: true),
                keepsOwnSound: clip.clip.keepsOwnSound
            ))
        }

        let editedAudioURL = Self.siblingOutputURL(for: outputURL, suffix: "audio_tmp", extension: "m4a")
        try? FileManager.default.removeItem(at: editedAudioURL)

        let mixProgress = RecordingExportProgressReporter.slice(progress, from: 0, to: 0.8)
        var processed: ExportAudioSummary?
        var channelCounts: [Int] = []
        for track in audioTracks {
            channelCounts.append(await ExportAudioProcessor.channelCount(of: track))
        }
        let reducesNoise = audio.noiseReduction > 0
            && ExportAudioPlan.canReduceNoise(channelCounts: channelCounts, isCameraOnly: isCameraOnlyTake)
        // With clips, the sound is always made here: each recording is brought to
        // the same rate and put together, which the mix below cannot do for them.
        if audio.needsProcessing(reducingNoise: reducesNoise) || !clips.isEmpty {
            processed = await ExportAudioProcessor.process(
                audioTracks: audioTracks,
                segments: segments,
                sourceDuration: sourceDurationSeconds,
                clips: clipSources,
                options: audio,
                reducesNoise: reducesNoise,
                outputURL: editedAudioURL,
                progress: mixProgress
            )
            notes += processed?.notes ?? ["The sound could not be processed, so it was left as recorded."]
        }
        var mixedAudio = processed != nil
        if !mixedAudio {
            mixedAudio = await Self.exportEditedSingleMixedAudioTrack(
                audioTracks: audioTracks,
                clipSources: clipSources,
                segments: segments,
                sourceDuration: sourceDurationSeconds,
                outputURL: editedAudioURL,
                progress: mixProgress
            )
        }

        if mixedAudio {
            defer { try? FileManager.default.removeItem(at: editedAudioURL) }
            let muxed = await Self.muxVideoWithSingleAudioTrack(
                videoAsset: videoAsset,
                videoTrack: videoTrack,
                audioURL: editedAudioURL,
                outputURL: outputURL,
                progress: RecordingExportProgressReporter.slice(progress, from: 0.8, to: 1)
            )
            if muxed {
                return true
            }
        }

        print("⚠️  Edited audio mux failed; falling back to direct composition export")

        let composition = AVMutableComposition()
        guard let compositionVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return false
        }

        do {
            try compositionVideoTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: videoAsset.duration),
                of: videoTrack,
                at: .zero
            )
            compositionVideoTrack.preferredTransform = videoTrack.preferredTransform
        } catch {
            print("❌ Edited video mux failed: \(error.localizedDescription)")
            return false
        }

        let mixParameters = RecordingEditedAudio.add(
            sources: Self.soundTracks(of: audioTracks, clips: clipSources),
            segments: segments,
            sourceDuration: sourceDurationSeconds,
            clipDurations: Self.clipDurations(of: clipSources),
            to: composition
        )

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            return false
        }

        if !mixParameters.isEmpty {
            let audioMix = AVMutableAudioMix()
            audioMix.inputParameters = mixParameters
            exporter.audioMix = audioMix
        }

        exporter.outputURL = outputURL
        exporter.outputFileType = .mov
        exporter.shouldOptimizeForNetworkUse = false

        return await Self.runExport(exporter, progress: progress)
    }

    /// The take's sound tracks as source 0 and each clip's as its own number.
    private nonisolated static func soundTracks(
        of audioTracks: [AVAssetTrack],
        clips: [ExportSoundSource]
    ) -> [Int: [AVAssetTrack]] {
        var sources = [0: audioTracks]
        for clip in clips { sources[clip.source] = clip.tracks }
        return sources
    }

    private nonisolated static func clipDurations(of clips: [ExportSoundSource]) -> [Int: Double] {
        Dictionary(clips.map { ($0.source, $0.duration) }, uniquingKeysWith: { first, _ in first })
    }

    private nonisolated static func exportEditedSingleMixedAudioTrack(
        audioTracks: [AVAssetTrack],
        clipSources: [ExportSoundSource] = [],
        segments: [RecordingAudioSegment],
        sourceDuration: Double,
        outputURL: URL,
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        let composition = AVMutableComposition()
        let mixParameters = RecordingEditedAudio.add(
            sources: Self.soundTracks(of: audioTracks, clips: clipSources),
            segments: segments,
            sourceDuration: sourceDuration,
            clipDurations: Self.clipDurations(of: clipSources),
            to: composition
        )

        guard !mixParameters.isEmpty,
              let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            return false
        }

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = mixParameters
        exporter.audioMix = audioMix
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        exporter.shouldOptimizeForNetworkUse = false

        return await Self.runExport(exporter, progress: progress)
    }

    private nonisolated static func exportSingleMixedAudioTrack(
        audioTracks: [AVAssetTrack],
        duration: CMTime,
        outputURL: URL,
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        let composition = AVMutableComposition()
        var mixParameters: [AVAudioMixInputParameters] = []

        for (index, audioTrack) in audioTracks.enumerated() {
            guard let compositionTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                continue
            }

            let insertionTime = audioTrack.timeRange.start.isValid ? audioTrack.timeRange.start : .zero
            let availableDuration = CMTimeSubtract(duration, insertionTime)
            let sourceDuration = CMTimeMinimum(audioTrack.timeRange.duration, availableDuration)
            guard sourceDuration.isValid, sourceDuration > .zero else { continue }

            do {
                try compositionTrack.insertTimeRange(
                    CMTimeRange(start: .zero, duration: sourceDuration),
                    of: audioTrack,
                    at: insertionTime
                )
                let parameters = AVMutableAudioMixInputParameters(track: compositionTrack)
                parameters.setVolume(RecordingEditedAudio.volume(forTrackAt: index, of: audioTracks.count), at: .zero)
                mixParameters.append(parameters)
            } catch {
                print("⚠️  Failed to insert audio track for mix: \(error.localizedDescription)")
            }
        }

        guard !mixParameters.isEmpty,
              let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            return false
        }

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = mixParameters
        exporter.audioMix = audioMix
        exporter.outputURL = outputURL
        exporter.outputFileType = .m4a
        exporter.shouldOptimizeForNetworkUse = false

        print("🎚️  Exporting single mixed audio track from \(audioTracks.count) source tracks")
        return await Self.runExport(exporter, progress: progress)
    }

    private nonisolated static func muxVideoWithSingleAudioTrack(
        videoAsset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioURL: URL,
        outputURL: URL,
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        let audioAsset = AVURLAsset(url: audioURL)
        guard let audioTrack = audioAsset.tracks(withMediaType: .audio).first else {
            return false
        }

        return await muxVideoWithPassthroughAudioTracks(
            videoAsset: videoAsset,
            videoTrack: videoTrack,
            audioTracks: [audioTrack],
            outputURL: outputURL,
            progress: progress
        )
    }

    private nonisolated static func muxVideoWithPassthroughAudioTracks(
        videoAsset: AVURLAsset,
        videoTrack: AVAssetTrack,
        audioTracks: [AVAssetTrack],
        outputURL: URL,
        progress: RecordingExportPassProgress? = nil
    ) async -> Bool {
        let composition = AVMutableComposition()

        guard let compositionVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            return false
        }

        do {
            try compositionVideoTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: videoAsset.duration),
                of: videoTrack,
                at: .zero
            )
            compositionVideoTrack.preferredTransform = videoTrack.preferredTransform

            for audioTrack in audioTracks {
                guard let compositionAudioTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { continue }

                try compositionAudioTrack.insertTimeRange(
                    CMTimeRange(start: .zero, duration: videoAsset.duration),
                    of: audioTrack,
                    at: .zero
                )
            }
        } catch {
            print("❌ 合成视频复用音频失败: \(error.localizedDescription)")
            return false
        }

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }

        exporter.outputURL = outputURL
        exporter.outputFileType = .mov
        exporter.shouldOptimizeForNetworkUse = false

        return await Self.runExport(exporter, progress: progress)
    }
    
    // MARK: - 完成视频写入
    private func finishVideoWriting() async -> CapturedRecordingOutput? {
        guard let writer = videoWriter else { return nil }
        let completedOutputURL = outputURL
        let completedCameraURL = enableCameraOverlay ? cameraOutputURL : nil
        let completedOverlayMetadataURL = enableCameraOverlay ? overlayMetadataURL : nil
        var capturedOutput: CapturedRecordingOutput?
        
        print("🎬 完成视频写入，总帧数: \(frameCount)")
        
        videoWriterInput?.markAsFinished()
        audioWriterInput?.markAsFinished()
        microphoneWriterInput?.markAsFinished()
        
        await writer.finishWriting()
        
        switch writer.status {
        case .completed:
            print("✅ 视频文件保存成功: \(completedOutputURL?.lastPathComponent ?? "")")
            if let url = completedOutputURL {
                let fileSize = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64 ?? 0
                print("📄 文件大小: \(fileSize ?? 0) bytes")
                writeRecordingMetrics(for: url)
                capturedOutput = CapturedRecordingOutput(
                    outputURL: url,
                    cameraURL: Self.existingFileURL(completedCameraURL),
                    overlayMetadataURL: Self.existingFileURL(completedOverlayMetadataURL)
                )
            }
        case .failed:
            print("❌ 视频文件保存失败: \(writer.error?.localizedDescription ?? "未知错误")")
            if let url = completedOutputURL {
                writeRecordingMetrics(for: url)
            }
        case .cancelled:
            print("⚠️  视频写入被取消")
            if let url = completedOutputURL {
                writeRecordingMetrics(for: url)
            }
        default:
            print("⚠️  视频写入状态未知: \(writer.status.rawValue)")
            if let url = completedOutputURL {
                writeRecordingMetrics(for: url)
            }
        }
        
        // 清理资源
        videoWriter = nil
        videoWriterInput = nil
        audioWriterInput = nil
        microphoneWriterInput = nil
        pixelBufferAdapter = nil

        return capturedOutput
    }

    private func writeRecordingMetrics(for outputURL: URL, recordingIssues: [String] = []) {
        let expectedMinimumDuration: TimeInterval
        if frameCount > 0 {
            expectedMinimumDuration = min(0.5, max(0.1, Double(frameCount) / Double(Self.screenTargetFrameRate) * 0.5))
        } else {
            expectedMinimumDuration = 0.1
        }

        let validation = RecordingOutputValidator.validate(
            outputURL: outputURL,
            expectedMinimumDuration: expectedMinimumDuration
        )
        recordingMetrics.applyValidation(validation)
        recordingMetrics.addIssues(recordingIssues)
        recordingMetrics.markFinished()
        recordingMetrics.write(to: outputURL)
    }

    private nonisolated static func existingFileURL(_ url: URL?) -> URL? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private nonisolated static func promoteGeneratedOutputIfNeeded(
        _ generatedOutputURL: URL?,
        sourceOutputURL: URL,
        sessionDirectory: URL,
        keepingExisting: Bool
    ) -> URL? {
        guard let generatedOutputURL else { return nil }

        let sourceDirectory = sourceOutputURL.deletingLastPathComponent()
        guard sourceDirectory.lastPathComponent == RecordingArtifactOrganizer.rawDataDirectoryName else {
            return generatedOutputURL
        }

        let destinationURL = sessionDirectory.appendingPathComponent(generatedOutputURL.lastPathComponent)
        do {
            if keepingExisting {
                return try RecordingTakeOutputName.moveExport(
                    at: generatedOutputURL,
                    toSessionDirectory: sessionDirectory,
                    forRecordingAt: sourceOutputURL
                )
            }
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: generatedOutputURL, to: destinationURL)
            return destinationURL
        } catch {
            print("⚠️  Failed to promote rendered recording from raw_data: \(error.localizedDescription)")
            return generatedOutputURL
        }
    }

    private static func startRecordingPostProcessing(
        capturedOutput: CapturedRecordingOutput,
        mode: RecordingRenderMode,
        exportSettings: RecordingExportSettings,
        handler: (@MainActor (RecordingPostProcessingEvent) -> Void)?
    ) {
        let exportID = UUID()
        let plan: RecordingExportPlan
        switch mode {
        case .all:
            plan = .composited(captions: exportSettings.captionsEnabled)
        case .cameraOnlyTransparent:
            plan = .transparentCamera
        case .edited:
            plan = .edited(
                eyeContact: exportSettings.eyeContactEnabled,
                captions: exportSettings.captionsEnabled,
                reframe: exportSettings.aspectRatio != .original && capturedOutput.isCameraOnlyRecording,
                thumbnail: exportSettings.applyingPreset().thumbnail != .none
            )
        }
        // The main queue keeps the reports in the order they were made.
        let progress = RecordingExportProgressReporter(plan: plan) { pass, fraction in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    handler?(.progress(exportID: exportID, pass: pass, fraction: fraction))
                }
            }
        }

        handler?(.started(exportID: exportID, outputURL: capturedOutput.outputURL, mode: mode))
        Task.detached(priority: .utility) {
            let result = await Self.runRecordingPostProcessing(
                capturedOutput: capturedOutput,
                mode: mode,
                exportSettings: exportSettings,
                progress: progress
            )
            await MainActor.run {
                handler?(.completed(result))
            }
        }
    }

    private nonisolated static func runRecordingPostProcessing(
        capturedOutput: CapturedRecordingOutput,
        mode: RecordingRenderMode,
        exportSettings: RecordingExportSettings,
        progress: RecordingExportProgressReporter? = nil
    ) async -> RecordingPostProcessingResult {
        print("ℹ️  Starting recording post-processing")
        let outputURL = capturedOutput.outputURL
        let outputDirectory = outputURL.deletingLastPathComponent()
        let isSourceInRawData = outputDirectory.lastPathComponent == RecordingArtifactOrganizer.rawDataDirectoryName
        let sessionDirectory = isSourceInRawData ? outputDirectory.deletingLastPathComponent() : outputDirectory
        let exportStart = Date()
        let compositedURL: URL?
        let cameraOnlyURL: URL?
        var gazeSummary: GazeExportSummary?
        var audioNotes: [String] = []
        var exportRecordID: RecordingExportRecord.ID?
        // A preset is for the Export button alone. The history keeps the
        // choices as made, so that a re-export applies the preset again.
        let chosenSettings = exportSettings
        var exportSettings = exportSettings
        if case .edited = mode {
            exportSettings = chosenSettings.applyingPreset()
        }
        // A screen take skips frames while nothing moves, so its average rate
        // says little: it counts as what screen capture runs at.
        exportSettings.takeFrameRate = capturedOutput.isCameraOnlyRecording
            ? await Self.frameRate(ofVideoAt: outputURL)
            : Self.screenTargetFrameRate
        // Worked out now, while the take is still where it was.
        let framing = capturedOutput.isCameraOnlyRecording
            ? RecordingTakeFraming.read(forRecordingAt: outputURL, sessionDirectory: sessionDirectory)
            : nil
        let shape = await Self.effectiveAspect(exportSettings.aspectRatio, forVideoAt: outputURL, framing: framing)
        let namedCopyStem = RecordingExportNaming.stem(
            pageTitle: RecordingExportNaming.pageTitle(forRecordingAt: outputURL, sessionDirectory: sessionDirectory),
            date: RecordingExportNaming.recordingDate(of: outputURL),
            shape: shape.copyNameSuffix
        )

        switch mode {
        case .all:
            compositedURL = await Self.exportCompositedVideoIfNeeded(
                for: outputURL,
                cameraURL: capturedOutput.cameraURL,
                overlayMetadataURL: capturedOutput.overlayMetadataURL,
                exportSettings: exportSettings,
                progress: progress
            )
            cameraOnlyURL = nil
        case .cameraOnlyTransparent:
            compositedURL = nil
            cameraOnlyURL = await Self.exportTransparentCameraVideoIfNeeded(
                for: outputURL,
                cameraURL: capturedOutput.cameraURL,
                overlayMetadataURL: capturedOutput.overlayMetadataURL,
                exportSettings: exportSettings,
                progress: progress
            )
        case .edited(let decision):
            // A clip that is missing would quietly take an intro or an outro out
            // of the video, so the export does not start. This is before the
            // record, the render and the sweep: nothing is written or moved.
            let clipProblems = await SequenceClips.problems(in: decision, forRecordingAt: outputURL)
            if !clipProblems.isEmpty {
                return RecordingPostProcessingResult(
                    finalOutputURL: outputURL,
                    mode: mode,
                    didExportCompositedVideo: false,
                    didExportCameraOnlyVideo: false,
                    movedRawArtifactCount: 0,
                    refusal: SequenceClips.refusal(for: clipProblems)
                )
            }
            // Noted before rendering, so the cuts are on disk from the start.
            let record = RecordingExportRecord(
                settings: chosenSettings,
                cuts: decision.cuts,
                removals: decision.removals,
                order: decision.order,
                images: decision.images,
                cutaways: decision.cutaways,
                clips: decision.clips,
                appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            )
            if RecordingExportHistory.begin(record, forRecordingAt: outputURL, sessionDirectory: sessionDirectory) {
                exportRecordID = record.id
            }
            compositedURL = await Self.exportEditedRecordingIfNeeded(
                for: outputURL,
                cameraURL: capturedOutput.cameraURL,
                overlayMetadataURL: capturedOutput.overlayMetadataURL,
                // Applied here, once, so everything below sees only what is kept.
                decision: decision.flattened(),
                outputURL: RecordingTakeOutputName.nextEditedURL(
                    forRecordingAt: outputURL,
                    sessionDirectory: sessionDirectory,
                    shapeSuffix: shape.fileSuffix
                ),
                exportSettings: exportSettings,
                framing: framing,
                gazeSummary: &gazeSummary,
                notes: &audioNotes,
                progress: progress
            )
            cameraOnlyURL = nil
        }

        let generatedOutputURL = compositedURL ?? cameraOnlyURL
        let isEditedExport: Bool
        if case .edited = mode { isEditedExport = true } else { isEditedExport = false }
        let promotedGeneratedOutputURL = promoteGeneratedOutputIfNeeded(
            generatedOutputURL,
            sourceOutputURL: outputURL,
            sessionDirectory: sessionDirectory,
            keepingExisting: isEditedExport
        )
        if let exportRecordID {
            RecordingExportHistory.finish(
                id: exportRecordID,
                outputFileName: promotedGeneratedOutputURL?.lastPathComponent,
                forRecordingAt: outputURL,
                sessionDirectory: sessionDirectory
            )
        }
        let finalOutputURL = promotedGeneratedOutputURL
            ?? (mode == .cameraOnlyTransparent ? capturedOutput.cameraURL : nil)
            ?? outputURL
        if generatedOutputURL != nil {
            updateMetricsExportDuration(
                for: outputURL,
                duration: Date().timeIntervalSince(exportStart)
            )
        }

        let movedRawArtifactCount: Int
        let finalOutputIsInSessionDirectory = finalOutputURL.deletingLastPathComponent().standardizedFileURL == sessionDirectory.standardizedFileURL
        let didFailEditedExport = isEditedExport && generatedOutputURL == nil
        if !didFailEditedExport, !isSourceInRawData || finalOutputIsInSessionDirectory {
            do {
                let movedURLs = try RecordingArtifactOrganizer.moveRawArtifacts(
                    in: sessionDirectory,
                    keeping: finalOutputURL
                )
                movedRawArtifactCount = movedURLs.count
                if movedRawArtifactCount > 0 {
                    print("✅ Raw recording data moved to \(RecordingArtifactOrganizer.rawDataDirectoryName): \(movedRawArtifactCount) files")
                }
            } catch {
                movedRawArtifactCount = 0
                print("⚠️  Failed to organize raw recording data: \(error.localizedDescription)")
            }
        } else {
            movedRawArtifactCount = 0
        }

        // Before captions, so that the thumbnail has none. It comes from the
        // file as exported, which has the eye contact and the crop.
        var notes = audioNotes
        if case .edited(let decision) = mode, generatedOutputURL != nil, exportSettings.thumbnail != .none {
            let flat = decision.flattened()
            let timeMap = RecordingEditTimeMap(kept: flat.keptPieces(), insertions: flat.clips.insertions)
            // Where a picture is over the video, or another clip plays instead of
            // the take: the automatic choice keeps clear.
            let pictureStretches = flat.images.flatMap { image in
                OverlayTiming.runs(forSource: image.span.start, to: image.span.end, in: timeMap.overlayPieces).map(\.output)
            } + timeMap.clipBlocks.map { $0.outputStart...$0.outputEnd }
            // The name caption comes in on the take's own footage, after any intro.
            var nameCaption = exportSettings.lowerThird
            if let first = timeMap.pieces.first { nameCaption?.startDelay += first.outputStart }
            let thumbnail = await RecordingThumbnailExporter.writeThumbnail(
                forVideoAt: finalOutputURL,
                thumbnail: exportSettings.thumbnail,
                timeMap: timeMap,
                lowerThird: nameCaption,
                alsoAvoiding: pictureStretches,
                progress: progress?.handler(for: .thumbnail)
            )
            notes += thumbnail.notes
        }

        // Captions are a separate pass over whatever was rendered. The
        // transparent camera video has no audio and is meant for compositing
        // elsewhere, so it is left alone, as is an unrendered raw recording.
        if exportSettings.captionsEnabled, generatedOutputURL != nil, mode != .cameraOnlyTransparent {
            notes += await RecordingCaptionExporter.addCaptions(
                toRenderedVideoAt: finalOutputURL,
                recordingURL: outputURL,
                sessionDirectory: sessionDirectory,
                exportSettings: exportSettings,
                progress: progress
            )
        }

        if isEditedExport, generatedOutputURL != nil, exportSettings.video.referenceBitRate != nil,
           await Self.isOverFixedBitRate(videoAt: finalOutputURL, exportSettings: exportSettings) {
            notes.append("This export is larger than the preset's target.")
        }

        // Last, so that the copy has the captions. A raw take is never copied.
        var namedCopyURL: URL?
        if isEditedExport, generatedOutputURL != nil, exportSettings.delivery.savesNamedCopy {
            let delivery = await RecordingDeliveryExporter.deliver(
                videoAt: finalOutputURL,
                stem: namedCopyStem,
                folder: exportSettings.delivery.folder,
                sessionDirectory: sessionDirectory
            )
            namedCopyURL = delivery.videoURL
            notes += delivery.notes
            let sessionPath = sessionDirectory.resolvingSymlinksInPath().path
            let keptHere = delivery.files
                .filter { $0.deletingLastPathComponent().resolvingSymlinksInPath().path == sessionPath }
                .map(\.lastPathComponent)
            if let exportRecordID, delivery.videoURL != nil {
                RecordingExportHistory.addCopies(
                    keptHere,
                    id: exportRecordID,
                    forRecordingAt: outputURL,
                    sessionDirectory: sessionDirectory
                )
            }
        }

        return RecordingPostProcessingResult(
            finalOutputURL: finalOutputURL,
            mode: mode,
            didExportCompositedVideo: compositedURL != nil,
            didExportCameraOnlyVideo: cameraOnlyURL != nil,
            movedRawArtifactCount: movedRawArtifactCount,
            gazeSummary: gazeSummary,
            namedCopyURL: namedCopyURL,
            notes: notes
        )
    }

    private nonisolated static func isOverFixedBitRate(
        videoAt url: URL,
        exportSettings: RecordingExportSettings
    ) async -> Bool {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (dataRate, size) = try? await track.load(.estimatedDataRate, .naturalSize)
        else {
            return false
        }
        return exportSettings.isOverFixedBitRate(Double(dataRate), for: size)
    }

    private nonisolated static func updateMetricsExportDuration(for outputURL: URL, duration: TimeInterval) {
        let metricsURL = RecordingMetricsRecorder.metricsURL(for: outputURL)
        guard FileManager.default.fileExists(atPath: metricsURL.path) else { return }

        do {
            let data = try Data(contentsOf: metricsURL)
            var snapshot = try JSONDecoder().decode(RecordingMetricsSnapshot.self, from: data)
            snapshot.exportDurationSeconds = duration

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snapshot).write(to: metricsURL)
            print("✅ Recording export metrics updated: \(metricsURL.lastPathComponent)")
        } catch {
            print("⚠️  Failed to update export metrics: \(error.localizedDescription)")
        }
    }

    // MARK: - 区域保存和恢复
    private func saveSelectedArea(_ rect: CGRect) {
        let rectDict: [String: Double] = [
            "x": rect.origin.x,
            "y": rect.origin.y,
            "width": rect.width,
            "height": rect.height
        ]
        UserDefaults.standard.set(rectDict, forKey: "lastSelectedArea")
        print("💾 保存选择区域: \(rect)")
    }
}

// MARK: - SCStreamOutput
extension ScreenRecorder: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        Task { @MainActor in
            switch type {
            case .screen:
                await processVideoSampleBuffer(sampleBuffer)
            case .audio:
                await processAudioSampleBuffer(sampleBuffer, type: .systemAudio)
            case .microphone:
                if #available(macOS 15.0, *) {
                    await processAudioSampleBuffer(sampleBuffer, type: .microphone)
                }
            @unknown default:
                break
            }
        }
    }
}

// MARK: - SCStreamDelegate
extension ScreenRecorder: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("❌ Stream意外停止: \(error.localizedDescription)")
        Task { @MainActor in
            isRecording = false
        }
    }
}

// MARK: - 媒体处理
extension ScreenRecorder {
    private func processVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer) async {
        guard let writer = videoWriter,
              let writerInput = videoWriterInput,
              writer.status == .writing else {
            return
        }

        guard isCompleteScreenFrame(sampleBuffer) else { return }

        // 获取当前帧的原始时间戳
        let currentFrameTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // 设置录制开始时间（只设置一次）
        if firstVideoFrameTime == nil {
            firstVideoFrameTime = currentFrameTime
            recordingStartTime = .zero
            writer.startSession(atSourceTime: recordingStartTime)
            flushPendingAudioBuffers()
            print("🎬 录制会话开始，首帧时间: \(CMTimeGetSeconds(currentFrameTime))秒")
        }

        // 计算相对于第一帧的时间差，使用实际时间戳
        guard let firstTime = firstVideoFrameTime else { return }
        let relativeTime = CMTimeSubtract(currentFrameTime, firstTime)
        guard let adjustedBuffer = adjustedVideoSampleBuffer(sampleBuffer, relativeTo: firstTime) else {
            return
        }

        // 调试输出
        if frameCount % 30 == 0 { // 每秒打印一次
            let seconds = CMTimeGetSeconds(relativeTime)
            print("🎬 视频帧 \(frameCount): \(String(format: "%.3f", seconds))秒")
        }

        // 写入帧数据
        if writerInput.isReadyForMoreMediaData {
            let success = writerInput.append(adjustedBuffer)
            if success {
                frameCount += 1
                recordingMetrics.incrementScreenAppended()
            } else {
                print("⚠️  帧写入失败，帧号: \(frameCount)")
            }
        } else {
            recordingMetrics.incrementScreenWriterNotReady()
            print("⚠️  写入器未就绪，跳过帧: \(frameCount)")
        }
    }

    private func isCompleteScreenFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusRawValue = attachments[SCStreamFrameInfo.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRawValue) else {
            return false
        }

        return status == .complete
    }

    private func adjustedVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer, relativeTo firstTime: CMTime) -> CMSampleBuffer? {
        adjustedSampleBuffer(sampleBuffer, relativeTo: firstTime)
    }

    private func adjustedAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        let originalTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)

        switch audioStartGate.decision(
            audioStart: originalTime,
            audioDuration: duration,
            firstVideoStart: firstVideoFrameTime
        ) {
        case .waitForVideo:
            return nil
        case .dropBeforeVideo:
            recordingMetrics.incrementDroppedAudioBeforeVideo()
            return nil
        case .append(let relativeTo, let partialOverlap):
            if partialOverlap > .zero {
                recordingMetrics.addPartialAudioOverlap(partialOverlap)
            }
            return adjustedSampleBuffer(
                sampleBuffer,
                relativeTo: relativeTo,
                clampNegativeTimestamps: partialOverlap > .zero
            )
        }
    }

    private func adjustedSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        relativeTo offset: CMTime,
        clampNegativeTimestamps: Bool = false
    ) -> CMSampleBuffer? {
        var timingEntryCount: CMItemCount = 0
        let entryCountStatus = CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: 0,
            arrayToFill: nil,
            entriesNeededOut: &timingEntryCount
        )

        guard entryCountStatus == noErr, timingEntryCount > 0 else {
            print("❌ 读取样本时间条目数量失败: \(entryCountStatus)")
            return nil
        }

        var timingInfo = [CMSampleTimingInfo](
            repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid),
            count: Int(timingEntryCount)
        )

        let timingStatus = CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer,
            entryCount: timingEntryCount,
            arrayToFill: &timingInfo,
            entriesNeededOut: nil
        )

        if timingStatus != noErr {
            print("❌ 读取样本时间信息失败: \(timingStatus)")
            return nil
        }

        for index in 0..<timingInfo.count {
            if timingInfo[index].presentationTimeStamp.isValid {
                var presentationTimeStamp = CMTimeSubtract(timingInfo[index].presentationTimeStamp, offset)
                if clampNegativeTimestamps, presentationTimeStamp.isValid, presentationTimeStamp < .zero {
                    presentationTimeStamp = .zero
                }
                timingInfo[index].presentationTimeStamp = presentationTimeStamp
            }
            if timingInfo[index].decodeTimeStamp.isValid {
                var decodeTimeStamp = CMTimeSubtract(timingInfo[index].decodeTimeStamp, offset)
                if clampNegativeTimestamps, decodeTimeStamp.isValid, decodeTimeStamp < .zero {
                    decodeTimeStamp = .zero
                }
                timingInfo[index].decodeTimeStamp = decodeTimeStamp
            }
        }

        var adjustedBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: timingInfo.count,
            sampleTimingArray: &timingInfo,
            sampleBufferOut: &adjustedBuffer
        )

        if status != noErr {
            print("❌ 创建调整后的样本缓冲失败: \(status)")
            return nil
        }

        return adjustedBuffer
    }
    
    // MARK: - 音频处理
    private func processAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer, type: AudioType) async {
        guard let writer = videoWriter,
              writer.status == .writing else {
            return
        }

        guard firstVideoFrameTime != nil else {
            queuePendingAudio(sampleBuffer, type: type)
            return
        }

        appendAudioSampleBuffer(sampleBuffer, type: type)
    }

    private func queuePendingAudio(_ sampleBuffer: CMSampleBuffer, type: AudioType) {
        pendingAudioBuffers.append(PendingAudioSample(sampleBuffer: sampleBuffer, type: type))
        recordingMetrics.incrementQueuedAudioBeforeVideo()

        guard let newestAudioStart = pendingAudioBuffers.last.map({ CMSampleBufferGetPresentationTimeStamp($0.sampleBuffer) }) else {
            return
        }

        while pendingAudioBuffers.count > 48 {
            pendingAudioBuffers.removeFirst()
            recordingMetrics.incrementDroppedAudioBeforeVideo()
        }

        while let oldestAudioStart = pendingAudioBuffers.first.map({ CMSampleBufferGetPresentationTimeStamp($0.sampleBuffer) }),
              !audioStartGate.shouldKeepPendingAudio(newestAudioStart: newestAudioStart, oldestAudioStart: oldestAudioStart) {
            pendingAudioBuffers.removeFirst()
            recordingMetrics.incrementDroppedAudioBeforeVideo()
        }
    }

    private func flushPendingAudioBuffers() {
        guard !pendingAudioBuffers.isEmpty else { return }

        let pending = pendingAudioBuffers
        pendingAudioBuffers.removeAll(keepingCapacity: true)
        for sample in pending {
            appendAudioSampleBuffer(sample.sampleBuffer, type: sample.type)
        }
    }

    private func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer, type: AudioType) {
        let writerInput: AVAssetWriterInput?
        
        switch type {
        case .systemAudio:
            writerInput = audioWriterInput
        case .microphone:
            writerInput = microphoneWriterInput
        }
        
        guard let input = writerInput else {
            print("⚠️  音频写入器不可用: \(type)")
            return
        }
        
        // SCK 音频与屏幕帧共享 host-time 时间轴；统一按首个完整视频帧归零。
        guard let adjustedBuffer = adjustedAudioSampleBuffer(sampleBuffer) else {
            return
        }
        
        if input.isReadyForMoreMediaData {
            let success = input.append(adjustedBuffer)
            if success {
                // 音频写入成功
                if frameCount % 300 == 0 {  // 每10秒打印一次
                    print("🔊 音频样本写入成功: \(type)")
                }
            } else {
                recordingMetrics.incrementAudioAppendFailed()
                print("❌ 音频样本写入失败: \(type)")
            }
        } else {
            recordingMetrics.incrementAudioWriterNotReady()
            print("⚠️  音频写入器未就绪: \(type)")
        }
    }
}

// MARK: - 错误类型
enum RecordingError: Error, LocalizedError {
    case invalidState
    case noDisplayFound
    case noWindowFound
    case invalidOutputURL
    case writerSetupFailed
    case writerNotFound
    case audioSetupFailed
    case permissionDenied
    
    var errorDescription: String? {
        switch self {
        case .invalidState:
            return "Invalid recording state"
        case .noDisplayFound:
            return "No recordable display found"
        case .noWindowFound:
            return "No recordable window found"
        case .invalidOutputURL:
            return "Invalid output file path"
        case .writerSetupFailed:
            return "Failed to set up video writer"
        case .writerNotFound:
            return "Video writer not found"
        case .audioSetupFailed:
            return "Failed to set up audio"
        case .permissionDenied:
            return "Screen recording permission denied"
        }
    }
}
