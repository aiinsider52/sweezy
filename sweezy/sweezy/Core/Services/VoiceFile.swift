import AudioToolbox
import Foundation

/// Writes a recording the way the server wants it: AAC-LC, mono, 24 000 Hz, frame after frame with an ADTS head we write
/// ourselves. It does not matter in which container iOS recorded, and nothing else from that file travels along.
enum VoiceFile {
    static let rate = 24_000.0
    static let samplesPerFrame = 1024
    /// 5 minutes 5 seconds, as at the server.
    static let maximumFrames = 7150
    static let minimumFrames = 24
    private static let maximumFrameBytes = 768

    enum Failure: Error { case unreadable, tooShort }

    static func milliseconds(frames: Int) -> Int { frames * samplesPerFrame * 1000 / Int(rate) }

    /// Reads `source`, writes `target`, and says how long it really is.
    static func rewrite(_ source: URL, to target: URL) throws -> Int {
        var file: AudioFileID?
        guard AudioFileOpenURL(source as CFURL, .readPermission, 0, &file) == noErr, let file else { throw Failure.unreadable }
        defer { AudioFileClose(file) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr,
              format.mFormatID == kAudioFormatMPEG4AAC, format.mSampleRate == rate, format.mChannelsPerFrame == 1 else { throw Failure.unreadable }

        var output = Data()
        var frames = 0
        var next: Int64 = 0
        let packetsAtOnce: UInt32 = 64
        var buffer = [UInt8](repeating: 0, count: Int(packetsAtOnce) * maximumFrameBytes)
        var descriptions = [AudioStreamPacketDescription](repeating: AudioStreamPacketDescription(), count: Int(packetsAtOnce))
        reading: while frames < maximumFrames {
            var bytes = UInt32(buffer.count)
            var packets = packetsAtOnce
            let status = AudioFileReadPacketData(file, false, &bytes, &descriptions, next, &packets, &buffer)
            // A recording that was cut off can end in the middle of a packet. What came before it is fine.
            guard packets > 0 else { break }
            for description in descriptions.prefix(Int(packets)) {
                let start = Int(description.mStartOffset), length = Int(description.mDataByteSize)
                guard length > 0, length <= maximumFrameBytes, start + length <= Int(bytes) else { throw Failure.unreadable }
                output.append(contentsOf: head(length))
                output.append(contentsOf: buffer[start..<(start + length)])
                frames += 1
                if frames == maximumFrames { break reading }
            }
            next += Int64(packets)
            if status != noErr { break }
        }
        guard frames >= minimumFrames else { throw Failure.tooShort }
        try output.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return milliseconds(frames: frames)
    }

    /// Seven bytes: MPEG-4, no checksum, AAC-LC, 24 kHz, one channel, one block.
    private static func head(_ payload: Int) -> [UInt8] {
        let length = payload + 7
        return [
            0xFF, 0xF1,
            0b01_0110_0_0,
            0b01_0000_00 | UInt8(length >> 11),
            UInt8((length >> 3) & 0xFF),
            UInt8((length & 7) << 5) | 0x1F,
            0xFC
        ]
    }

    /// 48 hexadecimal digits: equal parts of the recording, the loudest value of each.
    static func waveform(_ levels: [Int]) -> String {
        let count = ChatMedia.barCount
        guard !levels.isEmpty else { return String(repeating: "0", count: count) }
        return (0..<count).map { part in
            let start = part * levels.count / count
            let end = max((part + 1) * levels.count / count, start + 1)
            let loudest = levels[start..<min(end, levels.count)].max() ?? 0
            return String(min(max(loudest, 0), 15), radix: 16)
        }.joined()
    }

    /// −50 dB and less is silence, 0 dB is as loud as it gets.
    static func level(decibels: Float) -> Int {
        guard decibels.isFinite else { return 0 }
        return Int((min(max((decibels + 50) / 50, 0), 1) * 15).rounded())
    }
}
