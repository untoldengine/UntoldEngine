//
//  SkillsInstaller.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Downloads the latest Untold Engine Skills kit release and installs it into a freshly
/// scaffolded project: the kit's `skills/` folder goes into `.claude/skills/`, and
/// `CLAUDE.untoldengine.md` is written as the project's `CLAUDE.md` (never overwriting one
/// that already exists). Mirrors `AssetInstaller`'s download/extract pattern, kept separate
/// since the two features have no shared state and evolve independently.
struct SkillsInstaller {
    private let latestReleaseURL = URL(
        string: "https://api.github.com/repos/untoldengine/UntoldEngineSkills/releases/latest"
    )!

    @discardableResult
    func install(into projectDir: URL) async throws -> Int {
        let assetURL = try await latestZipAssetURL()
        let zipURL = try await download(from: assetURL)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        let extractDir = try extract(zipURL: zipURL)
        defer { try? FileManager.default.removeItem(at: extractDir) }

        let kitRoot = findKitRoot(in: extractDir)
        return try installFiles(from: kitRoot, into: projectDir)
    }

    // MARK: - Latest release lookup

    struct GitHubAsset: Decodable {
        let name: String
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    struct GitHubRelease: Decodable {
        let assets: [GitHubAsset]
    }

    /// Pulled out as a pure function of the response body so it's testable without a live
    /// network call -- the only part of this installer worth unit-testing in isolation.
    static func parseZipAssetURL(from data: Data) throws -> URL {
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard let asset = release.assets.first(where: { $0.name.hasSuffix(".zip") }) else {
            throw SkillsInstallError.releaseLookupFailed("Latest release has no .zip asset")
        }
        guard let url = URL(string: asset.browserDownloadURL) else {
            throw SkillsInstallError.releaseLookupFailed("Invalid asset URL: \(asset.browserDownloadURL)")
        }
        return url
    }

    private func latestZipAssetURL() async throws -> URL {
        let (data, response) = try await URLSession.shared.data(from: latestReleaseURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SkillsInstallError.releaseLookupFailed("GitHub returned a non-200 response")
        }
        return try Self.parseZipAssetURL(from: data)
    }

    // MARK: - Download

    private func download(from url: URL) async throws -> URL {
        printInfo("Downloading Untold Engine Skills kit...")

        let (tempURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SkillsInstallError.downloadFailed("Server returned a non-200 response")
        }

        let zipURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        try FileManager.default.moveItem(at: tempURL, to: zipURL)
        return zipURL
    }

    // MARK: - Extraction

    private func extract(zipURL: URL) throws -> URL {
        let extractDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let errorPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-q", zipURL.path, "-d", extractDir.path]
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let msg = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Unknown error"
            throw SkillsInstallError.extractionFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        return extractDir
    }

    /// Finds the single top-level `untold-engine-skills-vX.Y.Z` folder inside the extracted
    /// directory. Falls back to the extraction root itself if the zip was flat.
    private func findKitRoot(in extractDir: URL) -> URL {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return extractDir
        }

        let dirs = contents.filter { url in
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue && !url.lastPathComponent.hasPrefix("__")
        }

        return dirs.count == 1 ? dirs[0] : extractDir
    }

    // MARK: - Install

    private func installFiles(from kitRoot: URL, into projectDir: URL) throws -> Int {
        let fm = FileManager.default

        let skillsSource = kitRoot.appendingPathComponent("skills")
        guard fm.fileExists(atPath: skillsSource.path) else {
            throw SkillsInstallError.kitLayoutUnexpected("No skills/ folder found in the downloaded kit")
        }

        let skillsDest = projectDir.appendingPathComponent(".claude").appendingPathComponent("skills")
        try fm.createDirectory(at: skillsDest, withIntermediateDirectories: true)

        let skillFolders = try fm.contentsOfDirectory(at: skillsSource, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { url in
                var isDir: ObjCBool = false
                fm.fileExists(atPath: url.path, isDirectory: &isDir)
                return isDir.boolValue
            }

        for folder in skillFolders {
            let dest = skillsDest.appendingPathComponent(folder.lastPathComponent)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: folder, to: dest)
        }

        // Only written when the project has no CLAUDE.md yet -- `untoldengine create` always
        // scaffolds a fresh project, but this guard keeps the installer safe to reuse later
        // (e.g. a future `untoldengine update --with-skills`) without ever clobbering a
        // project's own instructions.
        let claudeManifest = kitRoot.appendingPathComponent("CLAUDE.untoldengine.md")
        let claudeDest = projectDir.appendingPathComponent("CLAUDE.md")
        if fm.fileExists(atPath: claudeManifest.path), !fm.fileExists(atPath: claudeDest.path) {
            try fm.copyItem(at: claudeManifest, to: claudeDest)
        }

        return skillFolders.count
    }
}

// MARK: - Errors

enum SkillsInstallError: LocalizedError {
    case releaseLookupFailed(String)
    case downloadFailed(String)
    case extractionFailed(String)
    case kitLayoutUnexpected(String)

    var errorDescription: String? {
        switch self {
        case let .releaseLookupFailed(msg):
            return "Could not find the latest Untold Engine Skills release: \(msg)"
        case let .downloadFailed(msg):
            return "Download failed: \(msg)"
        case let .extractionFailed(msg):
            return "Extraction failed: \(msg)"
        case let .kitLayoutUnexpected(msg):
            return "Unexpected Untold Engine Skills kit layout: \(msg)"
        }
    }
}
