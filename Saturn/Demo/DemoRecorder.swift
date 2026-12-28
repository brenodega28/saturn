#if DEBUG
import AppKit
import AVFoundation
import CoreMedia
import SaturnCore
import ScreenCaptureKit

enum DemoRecorderError: LocalizedError {
    case permissionDenied
    case windowNotFound
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "Saturn needs Screen Recording permission. Allow it in System Settings ▸ Privacy & Security ▸ Screen Recording, then try again."
        case .windowNotFound: "Saturn couldn’t find its main window to record."
        case .writerFailed(let reason): "The movie couldn’t be written: \(reason)"
        }
    }
}

final class DemoRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let framesPerSecond: Int32 = 60

    let outputURL: URL
    private let queue = DispatchQueue(label: "dev.monoliti.saturn.demo-recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var hasStartedSession = false
    private var isFinished = false

    init(outputURL: URL) {
        self.outputURL = outputURL
    }

    static func defaultOutputURL(at date: Date = .now) -> URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Movies")
        return movies.appending(path: DemoScript.movieName(at: date))
    }

    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
    }

    @MainActor
    func start(recording window: NSWindow) async throws {
        guard Self.hasPermission() else { throw DemoRecorderError.permissionDenied }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { throw DemoRecorderError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let scale = CGFloat(filter.pointPixelScale)
        let width = Self.even(filter.contentRect.width * scale)
        let height = Self.even(filter.contentRect.height * scale)
        try makeWriter(width: width, height: height)
        let stream = SCStream(filter: filter, configuration: Self.configuration(width: width, height: height), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async -> URL? {
        if let stream {
            try? await stream.stopCapture()
            self.stream = nil
        }
        return await withCheckedContinuation { continuation in
            queue.async { self.finishWriting { continuation.resume(returning: $0) } }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !isFinished, sampleBuffer.isValid, Self.isCompleteFrame(sampleBuffer), let writer, let input else { return }
        if !hasStartedSession {
            writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
            hasStartedSession = true
        }
        if input.isReadyForMoreMediaData { input.append(sampleBuffer) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.finishWriting { _ in } }
    }

    private func makeWriter(width: Int, height: Int) throws {
        try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: width, height: height))
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw DemoRecorderError.writerFailed("the H.264 track was refused") }
        writer.add(input)
        guard writer.startWriting() else { throw DemoRecorderError.writerFailed(writer.error?.localizedDescription ?? "it wouldn’t start") }
        self.writer = writer
        self.input = input
    }

    private func finishWriting(_ completion: @escaping @Sendable (URL?) -> Void) {
        let url = outputURL
        guard !isFinished, let writer, let input else {
            return completion(FileManager.default.fileExists(atPath: url.path) ? url : nil)
        }
        isFinished = true
        guard hasStartedSession, writer.status == .writing else {
            writer.cancelWriting()
            return completion(nil)
        }
        input.markAsFinished()
        writer.finishWriting { completion(self.writer?.status == .completed ? url : nil) }
    }

    private static func configuration(width: Int, height: Int) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: framesPerSecond)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 8
        configuration.capturesAudio = false
        return configuration
    }

    private static func videoSettings(width: Int, height: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 6,
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
    }

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int else { return false }
        return SCFrameStatus(rawValue: rawStatus) == .complete
    }

    private static func even(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded()) / 2 * 2)
    }
}
#endif
