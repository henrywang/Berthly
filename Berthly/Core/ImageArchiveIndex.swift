// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import ContainerizationArchive
import ContainerizationError
import ContainerizationOCI
import Foundation

/// Reads the image names an OCI archive declares, without extracting it. A port of the CLI's
/// `OCIImageArchive.imageNames` (container 1.8.0, apple/container#2628), which lives in the
/// unlinked `ContainerCommands` target.
nonisolated enum ImageArchiveIndex {
    static let nameAnnotationKeys = [
        AnnotationKeys.openContainersImageName,
        AnnotationKeys.containerdImageName,
        AnnotationKeys.containerizationImageName
    ]

    /// `@concurrent`: this walks the whole archive, which can be gigabytes.
    @concurrent static func imageNames(in archive: URL) async throws -> [String] {
        try indexes(in: archive)
            .flatMap(\.manifests)
            .flatMap { descriptor in nameAnnotationKeys.compactMap { descriptor.annotations?[$0] } }
    }

    /// Returns every top-level `index.json`, not just the first: extraction keeps the last entry
    /// for a duplicated path, so the first could differ from the one that gets loaded.
    private static func indexes(in archive: URL) throws -> [Index] {
        let reader = try ArchiveReader(file: archive)
        var indexes: [Index] = []
        for (entry, dataReader) in reader.makeStreamingIterator() {
            guard let path = entry.path, let name = topLevelName(path) else { continue }
            guard name == "index.json" else {
                // On a case-insensitive volume, extraction would let this overwrite index.json.
                if name.compare("index.json", options: .caseInsensitive) == .orderedSame {
                    throw ContainerizationError(.invalidArgument, message: "archive contains \(name), a case variant of index.json")
                }
                continue
            }
            guard entry.fileType == .regular, entry.hardlink == nil, entry.symlinkTarget == nil else {
                throw ContainerizationError(.invalidArgument, message: "archive index.json must be a regular file")
            }
            indexes.append(try JSONDecoder().decode(Index.self, from: readAll(dataReader)))
        }
        try reader.throwIfStreamFailed()
        return indexes
    }

    static func topLevelName(_ path: String) -> String? {
        let components = path.split(separator: "/").filter { $0 != "." }
        return components.count == 1 ? String(components[0]) : nil
    }

    private static func readAll(_ reader: ArchiveEntryReader) throws -> Data {
        // The loader refuses a larger index.json (`LocalOCILayoutClient.readControlFile`).
        let limit = LocalContent.maxDecodedSize
        let bufferSize = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        var data = Data()
        while true {
            let count = reader.read(buffer, maxLength: bufferSize)
            if count == 0 { return data }
            guard count > 0 else {
                throw ContainerizationError(.invalidArgument, message: "failed to read archive index.json")
            }
            data.append(buffer, count: count)
            guard data.count <= limit else {
                throw ContainerizationError(.invalidArgument, message: "archive index.json exceeds \(limit) bytes")
            }
        }
    }
}
