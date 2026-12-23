// Copyright 2026 Berthly Contributors
// Licensed under the Apache License, Version 2.0

import ContainerPersistence
import ContainerizationArchive
import Foundation
import Testing
@testable import Berthly

// container 1.8.0's `image load` refuses archives that replace system images
// (apple/container#2628); Berthly loads through `ClientImage`, which doesn't.
struct ImageArchiveIndexTests {

    /// `files` maps a path in the archive to the `ref.name` its index declares.
    private func withArchive(_ files: [String: String], _ body: (URL) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")
        let layout = dir.appendingPathComponent("layout")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: layout, withIntermediateDirectories: true)
        for (path, name) in files {
            let url = layout.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Decoding a `Descriptor` rejects anything but a full sha256 digest.
            let digest = "sha256:" + String(repeating: "a", count: 64)
            let index = """
            {"schemaVersion":2,"manifests":[{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"\(digest)","size":1,\
            "annotations":{"org.opencontainers.image.ref.name":"\(name)"}}]}
            """
            try Data(index.utf8).write(to: url)
        }
        let archive = dir.appendingPathComponent("image.tar")
        let writer = try ArchiveWriter(format: .pax, filter: .none, file: archive)
        try writer.archiveDirectory(layout)
        try writer.finishEncoding()
        try await body(archive)
    }

    @Test func readsNamesFromTheTopLevelIndexOnly() async throws {
        try await withArchive(["index.json": "docker.io/team/web:1", "nested/index.json": "docker.io/team/other:1"]) { archive in
            let names = try await ImageArchiveIndex.imageNames(in: archive)
            #expect(names == ["docker.io/team/web:1"])
        }
    }

    @Test func rejectsACaseVariantIndex() async throws {
        try await withArchive(["Index.json": "docker.io/team/web:1"]) { archive in
            await #expect(throws: (any Error).self) { try await ImageArchiveIndex.imageNames(in: archive) }
        }
    }

    @Test func topLevelNameIgnoresCurrentDirectoryPrefixes() {
        #expect(ImageArchiveIndex.topLevelName("index.json") == "index.json")
        #expect(ImageArchiveIndex.topLevelName("./index.json") == "index.json")
        #expect(ImageArchiveIndex.topLevelName("blobs/index.json") == nil)
        #expect(ImageArchiveIndex.topLevelName("./") == nil)
    }

    @Test func systemImagesCannotBeReplaced() {
        let config = ContainerSystemConfig()
        for image in [config.vminit.image, config.build.image] {
            #expect(throws: ContainerCLIError.self) {
                try LiveContainerService.checkInfraImages(replacedBy: ["docker.io/team/web:1", image], containerSystemConfig: config)
            }
        }
    }

    @Test func ordinaryImagesAreAllowed() throws {
        try LiveContainerService.checkInfraImages(replacedBy: [], containerSystemConfig: ContainerSystemConfig())
        try LiveContainerService.checkInfraImages(replacedBy: ["docker.io/team/web:1"], containerSystemConfig: ContainerSystemConfig())
    }
}
