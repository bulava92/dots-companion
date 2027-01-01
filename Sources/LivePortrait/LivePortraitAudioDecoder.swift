import AudioToolbox
import AVFoundation
import Foundation

/// Decodes compressed or PCM audio data directly in memory into 16 kHz mono
/// Float32 samples, avoiding temporary files and duplicate decodes between
/// Ditto and the offline lip-sync timeline.
enum LivePortraitAudioDecoder {
    static let sampleRate: Double = 16_000

    private struct BufferReader {
        let base: UnsafeRawPointer
        let count: Int
    }

    static func fileTypeHint(for data: Data) -> (AudioFileTypeID, String?) {
        guard data.count >= 4 else { return (0, nil) }
        let s = data.startIndex
        let b0 = data[s]
        let b1 = data[data.index(s, offsetBy: 1)]
        let b2 = data[data.index(s, offsetBy: 2)]
        let b3 = data[data.index(s, offsetBy: 3)]

        if b0 == 0x52, b1 == 0x49, b2 == 0x46, b3 == 0x46, data.count >= 12 { // RIFF....WAVE
            let i8 = data.index(s, offsetBy: 8)
            if data[i8] == 0x57, data[data.index(i8, offsetBy: 1)] == 0x41,
               data[data.index(i8, offsetBy: 2)] == 0x56, data[data.index(i8, offsetBy: 3)] == 0x45 {
                return (kAudioFileWAVEType, AVFileType.wav.rawValue)
            }
        }
        if (b0 == 0x49 && b1 == 0x44 && b2 == 0x33) // ID3
            || (b0 == 0xFF && (b1 & 0xE0) == 0xE0) { // MPEG frame sync
            return (kAudioFileMP3Type, AVFileType.mp3.rawValue)
        }
        if b0 == 0x46, b1 == 0x4F, b2 == 0x52, b3 == 0x4D { // FORM (AIFF)
            return (kAudioFileAIFFType, AVFileType.aiff.rawValue)
        }
        if b0 == 0x63, b1 == 0x61, b2 == 0x66, b3 == 0x66 { // caff
            return (kAudioFileCAFType, AVFileType.caf.rawValue)
        }
        if b0 == 0x66, b1 == 0x4C, b2 == 0x61, b3 == 0x43 { // fLaC
            return (kAudioFileFLACType, nil)
        }
        if data.count >= 8 {
            let i4 = data.index(s, offsetBy: 4)
            if data[i4] == 0x66, data[data.index(i4, offsetBy: 1)] == 0x74,
               data[data.index(i4, offsetBy: 2)] == 0x79, data[data.index(i4, offsetBy: 3)] == 0x70 {
                return (kAudioFileM4AType, AVFileType.m4a.rawValue)
            }
        }
        return (0, nil)
    }

    static func decodeMono16k(_ data: Data) -> [Float]? {
        guard !data.isEmpty else { return nil }
        let primaryHint = fileTypeHint(for: data).0
        var hints: [AudioFileTypeID] = [primaryHint]
        if primaryHint != 0 { hints.append(0) }
        if primaryHint != kAudioFileMP3Type { hints.append(kAudioFileMP3Type) }

        return data.withUnsafeBytes { raw -> [Float]? in
            guard let base = raw.baseAddress else { return nil }
            var reader = BufferReader(base: base, count: raw.count)
            return withUnsafeMutablePointer(to: &reader) { readerPtr -> [Float]? in
                var audioFileID: AudioFileID?

                let readProc: AudioFile_ReadProc = { clientData, inPosition, requestCount, buffer, actualCount in
                    let r = clientData.assumingMemoryBound(to: BufferReader.self).pointee
                    if inPosition < 0 { return kAudioFilePositionError }
                    let pos = Int(min(inPosition, Int64(r.count)))
                    let available = r.count - pos
                    let toCopy = min(Int(requestCount), available)
                    if toCopy > 0 {
                        buffer.copyMemory(from: r.base.advanced(by: pos), byteCount: toCopy)
                    }
                    actualCount.pointee = UInt32(toCopy)
                    return noErr
                }
                let sizeProc: AudioFile_GetSizeProc = { clientData in
                    Int64(clientData.assumingMemoryBound(to: BufferReader.self).pointee.count)
                }

                for hint in hints {
                    let status = AudioFileOpenWithCallbacks(readerPtr, readProc, nil, sizeProc, nil, hint, &audioFileID)
                    if status == noErr, audioFileID != nil { break }
                    audioFileID = nil
                }
                guard let afID = audioFileID else { return nil }
                defer { AudioFileClose(afID) }

                var extFileID: ExtAudioFileRef?
                guard ExtAudioFileWrapAudioFileID(afID, false, &extFileID) == noErr,
                      let extID = extFileID else { return nil }
                defer { ExtAudioFileDispose(extID) }

                var clientFmt = AudioStreamBasicDescription(
                    mSampleRate: sampleRate,
                    mFormatID: kAudioFormatLinearPCM,
                    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                    mBytesPerPacket: 4,
                    mFramesPerPacket: 1,
                    mBytesPerFrame: 4,
                    mChannelsPerFrame: 1,
                    mBitsPerChannel: 32,
                    mReserved: 0
                )
                guard ExtAudioFileSetProperty(
                    extID,
                    kExtAudioFileProperty_ClientDataFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                    &clientFmt
                ) == noErr else { return nil }

                var output: [Float] = []
                var fileFrames: Int64 = 0
                var fileFramesSize = UInt32(MemoryLayout<Int64>.size)
                var fileFmt = AudioStreamBasicDescription()
                var fileFmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
                if ExtAudioFileGetProperty(extID, kExtAudioFileProperty_FileLengthFrames, &fileFramesSize, &fileFrames) == noErr,
                   ExtAudioFileGetProperty(extID, kExtAudioFileProperty_FileDataFormat, &fileFmtSize, &fileFmt) == noErr,
                   fileFrames > 0, fileFmt.mSampleRate > 0 {
                    let estimated = Int(ceil(Double(fileFrames) * (sampleRate / fileFmt.mSampleRate))) + 256
                    if estimated > 0 && estimated < 16_000_000 {
                        output.reserveCapacity(estimated)
                    }
                }

                let chunkFrames: UInt32 = 8192
                var chunk = [Float](repeating: 0, count: Int(chunkFrames))
                while true {
                    var framesToRead = chunkFrames
                    let status: OSStatus = chunk.withUnsafeMutableBytes { buf in
                        var abl = AudioBufferList(
                            mNumberBuffers: 1,
                            mBuffers: AudioBuffer(
                                mNumberChannels: 1,
                                mDataByteSize: UInt32(buf.count),
                                mData: buf.baseAddress
                            )
                        )
                        return ExtAudioFileRead(extID, &framesToRead, &abl)
                    }
                    guard status == noErr else { return nil }
                    if framesToRead == 0 { break }
                    output.append(contentsOf: chunk[..<Int(framesToRead)])
                }
                return output.isEmpty ? nil : output
            }
        }
    }
}
