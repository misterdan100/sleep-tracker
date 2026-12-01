import AVFoundation

/// Carries a value that is not `Sendable` to another queue. Safe only when
/// the sender stops using the value, as with the buffers a tap hands over.
struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

enum CaptureError: Error, LocalizedError {
    case noInput(String)

    var errorDescription: String? {
        switch self {
        case .noInput(let detail): "no usable microphone input (\(detail))"
        }
    }
}

/// One run of the microphone: an `AVAudioEngine` with a tap on its input.
/// A new instance is made for every run, so no format from an older route
/// lingers. Not thread-safe: used from the recorder's queue only.
///
/// This type must stay free of actor isolation. The tap block runs on an
/// audio thread; a block created in a main-actor context would trap there.
final class CaptureEngine {
    /// Receives each buffer and its sample time (nil when the engine gives
    /// none). Called on an audio thread: hand the buffer to another queue.
    typealias BufferHandler = @Sendable (UncheckedSendable<AVAudioPCMBuffer>, Int64?) -> Void

    private let engine = AVAudioEngine()
    private var tapInstalled = false

    var engineID: ObjectIdentifier { ObjectIdentifier(engine) }

    /// Starts capturing and returns the format of the buffers.
    /// The audio session must already be active.
    func start(handler: @escaping BufferHandler) throws -> AVAudioFormat {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Installing a tap with an empty format raises an Objective-C
        // exception, which Swift cannot catch.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CaptureError.noInput("\(format.sampleRate) Hz, \(format.channelCount) channels")
        }

        let bufferSize = AVAudioFrameCount(format.sampleRate / 10)
        input.installTap(onBus: 0, bufferSize: bufferSize, format: format) { buffer, when in
            handler(UncheckedSendable(buffer), when.isSampleTimeValid ? when.sampleTime : nil)
        }
        tapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            tapInstalled = false
            throw error
        }
        return format
    }

    func stop() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
    }
}
