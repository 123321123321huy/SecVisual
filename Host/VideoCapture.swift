import CoreMedia
import Foundation
import ScreenCaptureKit
import VideoToolbox

enum CaptureError: Error {
    case displayNotFound
    case encoder(OSStatus)
}

final class VideoCapture: NSObject, SCStreamOutput {
    private let displayID: CGDirectDisplayID
    private let preset: StreamPreset
    private let onPacket: (Data, @escaping (Bool) -> Void) -> Void
    private let captureQueue = DispatchQueue(label: "SecVisual.Capture")
    private let frameLock = NSLock()
    private var framesInFlight = 0
    private var stopped = false
    private var stream: SCStream?
    private var encoder: VTCompressionSession?
    private var sentFormat = false

    init(displayID: CGDirectDisplayID, preset: StreamPreset,
         onPacket: @escaping (Data, @escaping (Bool) -> Void) -> Void) {
        self.displayID = displayID
        self.preset = preset
        self.onPacket = onPacket
    }

    func start() async throws {
        let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = available.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(allocator: kCFAllocatorDefault,
            width: Int32(preset.width), height: Int32(preset.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: Self.outputCallback,
            refcon: Unmanaged.passUnretained(self).toOpaque(), compressionSessionOut: &session)
        guard status == noErr, let session else { throw CaptureError.encoder(status) }
        encoder = session
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        // Keep the encoder from holding frames for B-frame reordering. Each held
        // frame adds visible delay to cursor movement on the receiver.
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering,
                             value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: preset.bitRate as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: preset.fps as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: preset.fps as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel,
                             value: kVTProfileLevel_H264_Baseline_AutoLevel)
        let prepared = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepared == noErr else { throw CaptureError.encoder(prepared) }

        let configuration = SCStreamConfiguration()
        configuration.width = preset.width
        configuration.height = preset.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(preset.fps))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.showsCursor = true
        configuration.queueDepth = 3
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async {
        markStopped()
        if let stream { try? await stream.stopCapture() }
        stream = nil
        if let encoder {
            VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(encoder)
        }
        encoder = nil
    }

    private func markStopped() {
        frameLock.lock()
        stopped = true
        frameLock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer), let encoder else { return }
        // Drop raw frames before encoding; dropping compressed P-frames would corrupt H.264 decoding.
        frameLock.lock()
        guard !stopped, framesInFlight < 2 else { frameLock.unlock(); return }
        framesInFlight += 1
        frameLock.unlock()
        let status = VTCompressionSessionEncodeFrame(encoder, imageBuffer: pixelBuffer,
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            duration: CMSampleBufferGetDuration(sampleBuffer), frameProperties: nil,
            sourceFrameRefcon: nil, infoFlagsOut: nil)
        if status != noErr { releaseFrame() }
    }

    private static let outputCallback: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
        guard let refcon else { return }
        let capture = Unmanaged<VideoCapture>.fromOpaque(refcon).takeUnretainedValue()
        guard status == noErr, let sampleBuffer else { capture.releaseFrame(); return }
        capture.encoded(sampleBuffer)
    }

    private func encoded(_ sample: CMSampleBuffer) {
        frameLock.lock()
        let shouldSend = !stopped
        frameLock.unlock()
        guard shouldSend else { releaseFrame(); return }
        if !sentFormat, let description = CMSampleBufferGetFormatDescription(sample) {
            var sets = [Data]()
            for index in 0..<2 {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(description,
                    parameterSetIndex: index, parameterSetPointerOut: &pointer,
                    parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                guard status == noErr, let pointer, size > 0, size <= UInt16.max else {
                    releaseFrame(); return
                }
                sets.append(Data(bytes: pointer, count: size))
            }
            var packet = Data([Packet.format.rawValue])
            for set in sets {
                packet.append(UInt8(set.count >> 8))
                packet.append(UInt8(set.count & 255))
                packet.append(set)
            }
            onPacket(packet) { _ in }
            sentFormat = true
        }
        guard sentFormat, let block = CMSampleBufferGetDataBuffer(sample) else { releaseFrame(); return }
        let size = CMBlockBufferGetDataLength(block)
        guard size > 0, size < 16_000_000 else { releaseFrame(); return }
        var bytes = [UInt8](repeating: 0, count: size)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: &bytes) == noErr else {
            releaseFrame(); return
        }
        onPacket(Data([Packet.video.rawValue]) + bytes) { [weak self] _ in self?.releaseFrame() }
    }

    private func releaseFrame() {
        frameLock.lock()
        framesInFlight = max(0, framesInFlight - 1)
        frameLock.unlock()
    }
}
