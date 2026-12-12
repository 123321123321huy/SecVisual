import AVFoundation
import CoreMedia
import Foundation

// SecureLink delivers video packets in order. Parse their H.264 format and build
// sample buffers on one worker so allocations do not block touch input or SwiftUI.
private final class VideoSampleBuilder {
    private let queue = DispatchQueue(label: "SecVisual.VideoSampleBuilder")
    private var format: CMVideoFormatDescription?

    func reset() {
        queue.async { self.format = nil }
    }

    func receive(_ packet: Data, deliver: @escaping (CMSampleBuffer) -> Void) {
        queue.async {
            guard let type = packet.first else { return }
            let body = Data(packet.dropFirst())
            if type == Packet.format.rawValue {
                self.readFormat(body)
            } else if type == Packet.video.rawValue, let sample = self.makeSample(body) {
                deliver(sample)
            }
        }
    }

    private func readFormat(_ data: Data) {
        let bytes = Array(data)
        guard bytes.count >= 4 else { return }
        let firstLength = Int(bytes[0]) << 8 | Int(bytes[1])
        guard firstLength > 0, bytes.count >= 2 + firstLength + 2 else { return }
        let secondOffset = 2 + firstLength
        let secondLength = Int(bytes[secondOffset]) << 8 | Int(bytes[secondOffset + 1])
        guard secondLength > 0, bytes.count == secondOffset + 2 + secondLength else { return }
        let sps = Array(bytes[2..<secondOffset])
        let pps = Array(bytes[(secondOffset + 2)...])
        var newFormat: CMVideoFormatDescription?
        sps.withUnsafeBufferPointer { spsBuffer in
            pps.withUnsafeBufferPointer { ppsBuffer in
                var pointers = [spsBuffer.baseAddress!, ppsBuffer.baseAddress!]
                var sizes = [sps.count, pps.count]
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
                    parameterSetCount: 2, parameterSetPointers: &pointers,
                    parameterSetSizes: &sizes, nalUnitHeaderLength: 4,
                    formatDescriptionOut: &newFormat)
            }
        }
        format = newFormat
    }

    private func makeSample(_ bytes: Data) -> CMSampleBuffer? {
        guard let format, !bytes.isEmpty else { return nil }
        var block: CMBlockBuffer?
        let create = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault,
            memoryBlock: nil, blockLength: bytes.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count,
            flags: 0, blockBufferOut: &block)
        guard create == kCMBlockBufferNoErr, let block else { return nil }
        let copied = bytes.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: bytes.count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid,
                                        decodeTimeStamp: .invalid)
        var sampleSize = bytes.count
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
            formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize, sampleBufferOut: &sample)
        guard status == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

@MainActor
final class VideoRenderer {
    weak var layer: AVSampleBufferDisplayLayer?
    private let builder = VideoSampleBuilder()
    private var generation = 0
    private(set) var frames = 0 // Enqueued samples, not confirmed displayed frames.

    func receive(_ packet: Data) {
        guard let type = packet.first else { return }
        if type == Packet.format.rawValue {
            generation &+= 1
            layer?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        }
        let currentGeneration = generation
        builder.receive(packet) { [weak self] sample in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == currentGeneration,
                      let renderer = self.layer?.sampleBufferRenderer else { return }
                if renderer.status == .failed { renderer.flush() }
                renderer.enqueue(sample)
                self.frames += 1
            }
        }
    }

    func reset() {
        generation &+= 1
        builder.reset()
        frames = 0
        layer?.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }
}
