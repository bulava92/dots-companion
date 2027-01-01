import AppKit
import Foundation

struct ActiveFileTransfer: Identifiable, Equatable {
    let id: String
    let direction: String // "in" | "out"
    let fileName: String
    let totalBytes: Int64
    var transferredBytes: Int64
    let peerName: String

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(transferredBytes) / Double(totalBytes)))
    }
}

final class IncomingFileStream {
    let transferId: String
    let fileName: String
    let totalBytes: Int64
    let partURL: URL
    let handle: FileHandle
    let fromName: String
    let fromPlatform: String
    let isDirect: Bool
    let transportTag: String
    let roomId: String
    let isPublicRoom: Bool
    var receivedBytes: Int64 = 0
    var expectedSeq: Int = 0
    var pendingChunks: [Int: Data] = [:]

    init(
        transferId: String,
        fileName: String,
        totalBytes: Int64,
        partURL: URL,
        handle: FileHandle,
        fromName: String,
        fromPlatform: String,
        isDirect: Bool,
        transportTag: String,
        roomId: String,
        isPublicRoom: Bool
    ) {
        self.transferId = transferId
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.partURL = partURL
        self.handle = handle
        self.fromName = fromName
        self.fromPlatform = fromPlatform
        self.isDirect = isDirect
        self.transportTag = transportTag
        self.roomId = roomId
        self.isPublicRoom = isPublicRoom
    }

    func closeAndCleanupOnError() {
        try? handle.close()
        try? FileManager.default.removeItem(at: partURL)
    }
}

extension PetLinkManager {
    nonisolated static let streamChunkSize = 512 * 1024 // 512 KB raw per chunk -> ~682 KB base64

    static func compressImageForTransfer(_ image: NSImage, maxSide: CGFloat, maxBytes: Int) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let origW = CGFloat(rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width))
        let origH = CGFloat(rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height))
        guard origW > 0, origH > 0 else { return nil }

        let scale = min(1.0, maxSide / max(origW, origH))
        let targetW = max(1, Int((origW * scale).rounded()))
        let targetH = max(1, Int((origH * scale).rounded()))

        let resizedRep: NSBitmapImageRep
        if scale < 0.999,
           let cg = rep.cgImage,
           let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
           ) {
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            if let scaledCG = ctx.makeImage() {
                resizedRep = NSBitmapImageRep(cgImage: scaledCG)
            } else {
                resizedRep = rep
            }
        } else {
            resizedRep = rep
        }

        for q in [0.78, 0.65, 0.52, 0.38] as [CGFloat] {
            if let data = resizedRep.representation(using: .jpeg, properties: [.compressionFactor: q]),
               data.count <= maxBytes {
                return data
            }
        }
        return resizedRep.representation(using: .jpeg, properties: [.compressionFactor: 0.30])
    }

    nonisolated static func sanitizedFileName(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "file.bin" }
        return String(cleaned.prefix(120))
    }

    func saveReceivedFile(data: Data, fileName: String) -> URL? {
        let dir = effectiveDownloadDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var target = dir.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: target.path) {
            let ext = target.pathExtension
            let stem = target.deletingPathExtension().lastPathComponent
            let suffix = String(Int(Date().timeIntervalSince1970) % 100000)
            let alt = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            target = dir.appendingPathComponent(alt)
        }
        do {
            try data.write(to: target, options: .atomic)
            return target
        } catch {
            return nil
        }
    }

    nonisolated static func formatByteCount(_ bytes: Int) -> String {
        if bytes < 1024 { return L("\(bytes) Б", "\(bytes) B") }
        if bytes < 1024 * 1024 { return String(format: L("%.1f КБ", "%.1f KB"), Double(bytes) / 1024.0) }
        return String(format: L("%.1f МБ", "%.1f MB"), Double(bytes) / (1024.0 * 1024.0))
    }

    func handleIncomingFileStream(
        kind: String,
        body: [String: Any],
        fromPeerId: String,
        fromName: String,
        fromPlatform: String,
        isDirect: Bool,
        transportTag: String,
        at: TimeInterval,
        roomId: String,
        isPublicRoom: Bool
    ) {
        guard let transferId = body["transferId"] as? String, !transferId.isEmpty else { return }
        let roomName = rooms.first(where: { $0.id == roomId })?.name ?? ""
        let roomSuffix = (rooms.count > 1 && roomId != activeRoomId && !roomName.isEmpty) ? " · \(roomName)" : ""
        let senderLabel = (isDirect ? "\(fromName) · \(LT("лично"))" : fromName) + roomSuffix

        switch kind {
        case "file_start":
            if incomingStreams[transferId] != nil { return }
            let rawName = (body["fileName"] as? String) ?? "file.bin"
            let safeName = Self.sanitizedFileName(rawName)
            let totalBytes = (body["fileSize"] as? NSNumber)?.int64Value ?? 0
            if isPublicRoom && totalBytes > PetLinkRoom.publicAutoFileLimitBytes {
                markIncomingUnread(for: roomId)
                recordMessage(PetLinkMessage(
                    id: transferId,
                    direction: "in",
                    kind: "chat",
                    senderName: fromName,
                    senderPlatform: fromPlatform,
                    text: L("Файл «\(safeName)» (\(Self.formatByteCount(Int(min(Int64(Int.max), totalBytes))))) не сохранён: лимит 2 МБ в общей комнате", "File «\(safeName)» (\(Self.formatByteCount(Int(min(Int64(Int.max), totalBytes))))) blocked: 2 MB limit in public room"),
                    title: nil,
                    effect: nil,
                    style: nil,
                    at: at,
                    toPeerId: isDirect ? peerId : nil,
                    toName: isDirect ? effectiveDisplayName : nil,
                    imageBase64: nil,
                    transport: transportTag
                ), roomId: roomId)
                return
            }
            let dir = effectiveDownloadDirectoryURL
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let partURL = dir.appendingPathComponent(".\(transferId).part")
            FileManager.default.createFile(atPath: partURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: partURL) else { return }
            incomingStreams[transferId] = IncomingFileStream(
                transferId: transferId,
                fileName: safeName,
                totalBytes: totalBytes,
                partURL: partURL,
                handle: handle,
                fromName: fromName,
                fromPlatform: fromPlatform,
                isDirect: isDirect,
                transportTag: transportTag,
                roomId: roomId,
                isPublicRoom: isPublicRoom
            )
            upsertTransfer(ActiveFileTransfer(
                id: transferId,
                direction: "in",
                fileName: safeName,
                totalBytes: totalBytes,
                transferredBytes: 0,
                peerName: fromName
            ))

        case "file_chunk":
            guard let stream = incomingStreams[transferId],
                  let b64 = body["data"] as? String,
                  let chunk = Data(base64Encoded: b64) else { return }
            let seq = (body["seq"] as? Int) ?? stream.expectedSeq
            do {
                let pendingBytes = stream.pendingChunks.values.reduce(Int64(0)) { $0 + Int64($1.count) }
                if stream.isPublicRoom && stream.receivedBytes + pendingBytes + Int64(chunk.count) > PetLinkRoom.publicAutoFileLimitBytes {
                    stream.closeAndCleanupOnError()
                    incomingStreams.removeValue(forKey: transferId)
                    removeTransfer(id: transferId)
                    return
                }
                if seq == stream.expectedSeq {
                    try stream.handle.write(contentsOf: chunk)
                    stream.receivedBytes += Int64(chunk.count)
                    stream.expectedSeq += 1
                    while let next = stream.pendingChunks.removeValue(forKey: stream.expectedSeq) {
                        try stream.handle.write(contentsOf: next)
                        stream.receivedBytes += Int64(next.count)
                        stream.expectedSeq += 1
                    }
                } else if seq > stream.expectedSeq {
                    stream.pendingChunks[seq] = chunk
                }
                updateTransferProgress(id: transferId, bytes: stream.receivedBytes)
            } catch {
                stream.closeAndCleanupOnError()
                incomingStreams.removeValue(forKey: transferId)
                removeTransfer(id: transferId)
            }

        case "file_end":
            guard let stream = incomingStreams.removeValue(forKey: transferId) else { return }
            for key in stream.pendingChunks.keys.sorted() {
                if let leftover = stream.pendingChunks[key] {
                    try? stream.handle.write(contentsOf: leftover)
                    stream.receivedBytes += Int64(leftover.count)
                }
            }
            stream.pendingChunks.removeAll()
            try? stream.handle.close()
            removeTransfer(id: transferId)
            let dir = effectiveDownloadDirectoryURL
            var finalURL = dir.appendingPathComponent(stream.fileName)
            if FileManager.default.fileExists(atPath: finalURL.path) {
                let ext = finalURL.pathExtension
                let stem = finalURL.deletingPathExtension().lastPathComponent
                let suffix = String(Int(Date().timeIntervalSince1970) % 100000)
                let alt = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
                finalURL = dir.appendingPathComponent(alt)
            }
            do {
                try FileManager.default.moveItem(at: stream.partURL, to: finalURL)
            } catch {
                try? FileManager.default.removeItem(at: stream.partURL)
                return
            }
            markIncomingUnread(for: stream.roomId)
            if !fromPeerId.isEmpty {
                typingPeersByRoom[stream.roomId]?.removeValue(forKey: fromPeerId)
                if stream.roomId == activeRoomId {
                    typingPeers.removeValue(forKey: fromPeerId)
                }
            }
            let finalSize = Int(min(Int64(Int.max), stream.receivedBytes > 0 ? stream.receivedBytes : stream.totalBytes))
            recordMessage(PetLinkMessage(
                id: transferId,
                direction: "in",
                kind: "file",
                senderName: stream.fromName,
                senderPlatform: stream.fromPlatform,
                text: finalURL.lastPathComponent,
                title: nil,
                effect: nil,
                style: nil,
                at: at,
                toPeerId: stream.isDirect ? peerId : nil,
                toName: stream.isDirect ? effectiveDisplayName : nil,
                imageBase64: nil,
                transport: stream.transportTag,
                fileName: finalURL.lastPathComponent,
                fileSize: finalSize,
                savedFilePath: finalURL.path
            ), roomId: stream.roomId)
            onIncomingFile?(fromPeerId, senderLabel, finalURL.lastPathComponent, finalURL, finalSize, stream.isDirect)

        default:
            break
        }
    }

    func streamFile(url: URL, toPeerId: String? = nil, completion: @escaping @MainActor (Result<String, Error>) -> Void) {
        guard canSendNow else {
            completion(.failure(NSError(domain: "PetLink", code: 1, userInfo: [NSLocalizedDescriptionKey: LT("Нет подключения к Pet Link")])))
            return
        }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let myName = effectiveDisplayName
        let transferId = UUID().uuidString.lowercased()
        let sourceURL = url

        Task.detached(priority: .userInitiated) { [weak self] in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
                await MainActor.run {
                    completion(.failure(NSError(domain: "PetLink", code: 2, userInfo: [NSLocalizedDescriptionKey: LT("Файл не найден")])))
                }
                return
            }

            var sendURL = sourceURL
            var tempZipURL: URL? = nil
            var finalName = sourceURL.lastPathComponent

            if isDir.boolValue {
                let zipName = "\(sourceURL.lastPathComponent).zip"
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dots-\(UUID().uuidString)-\(zipName)")
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sourceURL.path, tmp.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    guard proc.terminationStatus == 0 else {
                        try? FileManager.default.removeItem(at: tmp)
                        await MainActor.run {
                            completion(.failure(NSError(domain: "PetLink", code: 3, userInfo: [NSLocalizedDescriptionKey: LT("Не удалось сжать папку в ZIP")])))
                        }
                        return
                    }
                    sendURL = tmp
                    tempZipURL = tmp
                    finalName = zipName
                } catch {
                    try? FileManager.default.removeItem(at: tmp)
                    await MainActor.run { completion(.failure(error)) }
                    return
                }
            }

            defer {
                if let tempZipURL { try? FileManager.default.removeItem(at: tempZipURL) }
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: sendURL.path)
            let totalBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            guard let handle = try? FileHandle(forReadingFrom: sendURL) else {
                await MainActor.run {
                    completion(.failure(NSError(domain: "PetLink", code: 4, userInfo: [NSLocalizedDescriptionKey: LT("Не удалось открыть файл")])))
                }
                return
            }
            defer { try? handle.close() }

            let cleanName = Self.sanitizedFileName(finalName)
            let totalChunks = max(1, Int((totalBytes + Int64(Self.streamChunkSize) - 1) / Int64(Self.streamChunkSize)))

            await MainActor.run { [weak self] in
                self?.upsertTransfer(ActiveFileTransfer(
                    id: transferId,
                    direction: "out",
                    fileName: cleanName,
                    totalBytes: totalBytes,
                    transferredBytes: 0,
                    peerName: target.name ?? LT("Все")
                ))
            }

            let startBody: [String: Any] = [
                "kind": "file_start",
                "transferId": transferId,
                "fileName": cleanName,
                "fileSize": totalBytes,
                "totalChunks": totalChunks
            ]
            guard let self else { return }
            let startOk = await self.sendStreamPacket(body: startBody, toPeerId: target.peerId)
            guard startOk else {
                await MainActor.run {
                    self.removeTransfer(id: transferId)
                    completion(.failure(NSError(domain: "PetLink", code: 5, userInfo: [NSLocalizedDescriptionKey: LT("Обрыв связи при старте передачи")])))
                }
                return
            }

            var seq = 0
            var sentBytes: Int64 = 0
            while true {
                let chunkData: Data
                do {
                    guard let d = try handle.read(upToCount: Self.streamChunkSize), !d.isEmpty else { break }
                    chunkData = d
                } catch {
                    break
                }
                let chunkBody: [String: Any] = [
                    "kind": "file_chunk",
                    "transferId": transferId,
                    "seq": seq,
                    "data": chunkData.base64EncodedString()
                ]
                let ok = await self.sendStreamPacket(body: chunkBody, toPeerId: target.peerId)
                if !ok {
                    let failedSeq = seq
                    await MainActor.run {
                        self.removeTransfer(id: transferId)
                        completion(.failure(NSError(domain: "PetLink", code: 6, userInfo: [NSLocalizedDescriptionKey: L("Обрыв связи на чанке \(failedSeq)", "Connection lost at chunk \(failedSeq)")])))
                    }
                    return
                }
                sentBytes += Int64(chunkData.count)
                seq += 1
                let currentSent = sentBytes
                await MainActor.run {
                    self.updateTransferProgress(id: transferId, bytes: currentSent)
                }
            }

            let endBody: [String: Any] = [
                "kind": "file_end",
                "transferId": transferId,
                "fileName": cleanName,
                "fileSize": sentBytes
            ]
            _ = await self.sendStreamPacket(body: endBody, toPeerId: target.peerId)

            let finalSize = Int(min(Int64(Int.max), sentBytes))
            let origPath = sourceURL.path
            await MainActor.run {
                self.removeTransfer(id: transferId)
                self.recordMessage(PetLinkMessage(
                    id: transferId,
                    direction: "out",
                    kind: "file",
                    senderName: myName,
                    senderPlatform: "macos",
                    text: cleanName,
                    title: nil,
                    effect: nil,
                    style: nil,
                    at: Date().timeIntervalSince1970,
                    toPeerId: target.peerId,
                    toName: target.name,
                    imageBase64: nil,
                    transport: self.isPureLanTarget(target.peerId) ? "lan" : "relay",
                    fileName: cleanName,
                    fileSize: finalSize,
                    savedFilePath: origPath
                ))
                completion(.success(cleanName))
            }
        }
    }

    private func notifyOutgoingTransferProgress() {
        onOutgoingTransferProgress?(activeTransfers.first(where: { $0.direction == "out" })?.progress)
    }

    private func upsertTransfer(_ item: ActiveFileTransfer) {
        if let idx = activeTransfers.firstIndex(where: { $0.id == item.id }) {
            activeTransfers[idx] = item
        } else {
            activeTransfers.append(item)
        }
        notifyOutgoingTransferProgress()
    }

    private func updateTransferProgress(id: String, bytes: Int64) {
        if let idx = activeTransfers.firstIndex(where: { $0.id == id }) {
            activeTransfers[idx].transferredBytes = bytes
            notifyOutgoingTransferProgress()
        }
    }

    private func removeTransfer(id: String) {
        activeTransfers.removeAll { $0.id == id }
        notifyOutgoingTransferProgress()
    }
}
