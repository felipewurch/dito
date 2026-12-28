import AudioToolbox
import AVFoundation
import CoreAudio

/// Records what the Mac plays, such as the other people in a call, even with headphones on. It goes to its own file, next
/// to the microphone's, and `mix` joins the two. If anything here fails, the microphone recording isn't affected.
@available(macOS 14.4, *)
final class CallAudio: @unchecked Sendable {
    private var tap = AudioObjectID(kAudioObjectUnknown), device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?
    private var file: ExtAudioFileRef?
    private var format = AudioStreamBasicDescription()
    private var output = AudioObjectID(kAudioObjectUnknown)
    private var written = 0.0
    private var peak: Float = 0
    private let began: Double
    private let queue = DispatchQueue(label: "local.dito.call", qos: .userInteractive)

    /// `began` is when the microphone started, so both files line up.
    init(_ url: URL, began: Double) throws {
        self.began = began
        var kind = AudioStreamBasicDescription(mSampleRate: 16000, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                               mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2,
                                               mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        try check(ExtAudioFileCreateWithURL(url as CFURL, kAudioFileWAVEType, &kind, nil, AudioFileFlags.eraseFile.rawValue, &file))
        do { try connect() } catch { stop(); throw error }
    }

    /// The loudest sound since the last time it was asked.
    func level() -> Float { queue.sync { defer { peak = 0 }; return peak } }

    /// Headphones that connect or disconnect change the output, and with it the format of the sound.
    func followOutput() {
        guard Self.defaultOutput() != output || currentFormat()?.mSampleRate != format.mSampleRate else { return }
        disconnect()
        try? connect()
    }

    func stop() {
        disconnect()
        queue.sync { if let file { ExtAudioFileDispose(file) }; file = nil }
    }

    private func connect() throws {
        let about = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        about.name = "Dito"
        about.isPrivate = true
        about.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(about, &tap))
        guard var kind = currentFormat() else { throw WhisperError(message: "No sound format") }
        format = kind
        output = Self.defaultOutput()
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Dito", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: about.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device))
        guard let file else { throw WhisperError(message: "No file") }
        try check(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: kind)), &kind))
        try check(AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue) { [weak self] _, input, time, _, _ in
            self?.write(input, at: Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime)) / 1e9)
        })
        try check(AudioDeviceStart(device, reader))
    }

    private func disconnect() {
        if let reader { AudioDeviceStop(device, reader); AudioDeviceDestroyIOProcID(device, reader) }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        (reader, device, tap) = (nil, AudioObjectID(kAudioObjectUnknown), AudioObjectID(kAudioObjectUnknown))
        queue.sync {}
    }

    private func write(_ input: UnsafePointer<AudioBufferList>, at time: Double) {
        let buffer = input.pointee.mBuffers
        guard let file, let data = buffer.mData, buffer.mDataByteSize > 0, format.mBytesPerFrame > 0 else { return }
        // Nothing arrives while nothing plays: fill the gap with silence to stay in step with the microphone.
        let gap = time - began - written
        if gap > 0.15 { silence(gap, file) }
        let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4)
        peak = max(peak, samples.reduce(0) { max($0, abs($1)) })
        let frames = buffer.mDataByteSize / format.mBytesPerFrame
        if ExtAudioFileWrite(file, frames, input) == noErr { written += Double(frames) / format.mSampleRate }
    }

    private func silence(_ seconds: Double, _ file: ExtAudioFileRef) {
        var left = Int(seconds * format.mSampleRate)
        let size = 4096 * Int(format.mBytesPerFrame), zeros = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { zeros.deallocate() }
        memset(zeros, 0, size)
        while left > 0 {
            let n = min(4096, left)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: format.mChannelsPerFrame, mDataByteSize: UInt32(n) * format.mBytesPerFrame, mData: zeros))
            guard ExtAudioFileWrite(file, UInt32(n), &list) == noErr else { return }
            written += Double(n) / format.mSampleRate
            left -= n
        }
    }

    private func currentFormat() -> AudioStreamBasicDescription? {
        var kind = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var what = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tap, &what, 0, nil, &size, &kind) == noErr, kind.mSampleRate > 0,
              kind.mFormatFlags & kAudioFormatFlagIsFloat != 0, kind.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 else { return nil }
        return kind
    }

    private static func defaultOutput() -> AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var what = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &what, 0, nil, &size, &id)
        return id
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw WhisperError(message: "Couldn't record the call (\(status))") }
    }
}

enum CallMix {
    /// Adds the call's sound to the microphone's file. The original is only replaced when the new one is complete.
    static func join(_ mic: URL, _ call: URL) throws {
        Store.repair(call)
        let a = try AVAudioFile(forReading: mic, commonFormat: .pcmFormatInt16, interleaved: true)
        let b = try AVAudioFile(forReading: call, commonFormat: .pcmFormatInt16, interleaved: true)
        guard a.processingFormat == b.processingFormat, a.processingFormat.channelCount == 1 else { throw WhisperError(message: "The two recordings don't match.") }
        let new = mic.deletingPathExtension().appendingPathExtension("mix.wav")
        try? FileManager.default.removeItem(at: new)
        do {
            let out = try AVAudioFile(forWriting: new, settings: a.fileFormat.settings, commonFormat: .pcmFormatInt16, interleaved: true)
            let size: AVAudioFrameCount = 65536
            guard let x = AVAudioPCMBuffer(pcmFormat: a.processingFormat, frameCapacity: size),
                  let y = AVAudioPCMBuffer(pcmFormat: a.processingFormat, frameCapacity: size) else { throw WhisperError(message: "Not enough memory.") }
            while a.framePosition < a.length || b.framePosition < b.length {
                (x.frameLength, y.frameLength) = (0, 0)
                if a.framePosition < a.length { try a.read(into: x, frameCount: size) }
                if b.framePosition < b.length { try b.read(into: y, frameCount: size) }
                let p = x.int16ChannelData![0], q = y.int16ChannelData![0], n = Int(max(x.frameLength, y.frameLength))
                for i in 0..<n {
                    let sum = (i < x.frameLength ? Int(p[i]) : 0) + (i < y.frameLength ? Int(q[i]) : 0)
                    p[i] = Int16(max(-32768, min(32767, sum)))
                }
                x.frameLength = AVAudioFrameCount(n)
                try out.write(from: x)
            }
        }
        _ = try FileManager.default.replaceItemAt(mic, withItemAt: new)
        try? FileManager.default.removeItem(at: call)
    }
}
