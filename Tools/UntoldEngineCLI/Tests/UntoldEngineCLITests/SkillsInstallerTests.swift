//
//  SkillsInstallerTests.swift
//  UntoldEngineCLI
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
@testable import UntoldEngineCLI
import XCTest

final class SkillsInstallerTests: XCTestCase {
    func testParseZipAssetURLPicksTheZipAmongMultipleAssets() throws {
        let json = """
        {
            "assets": [
                { "name": "untold-engine-skills-v0.0.2.zip.sha256", "browser_download_url": "https://example.com/checksum" },
                { "name": "untold-engine-skills-v0.0.2.zip", "browser_download_url": "https://example.com/kit.zip" }
            ]
        }
        """.data(using: .utf8)!

        let url = try SkillsInstaller.parseZipAssetURL(from: json)
        XCTAssertEqual(url, URL(string: "https://example.com/kit.zip"))
    }

    func testParseZipAssetURLThrowsWhenNoZipAssetPresent() {
        let json = """
        { "assets": [ { "name": "README.md", "browser_download_url": "https://example.com/readme" } ] }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try SkillsInstaller.parseZipAssetURL(from: json)) { error in
            guard case let SkillsInstallError.releaseLookupFailed(message) = error else {
                return XCTFail("Expected releaseLookupFailed, got \(error)")
            }
            XCTAssertEqual(message, "Latest release has no .zip asset")
        }
    }

    func testParseZipAssetURLThrowsOnMalformedResponse() {
        let json = "{ \"not_assets\": [] }".data(using: .utf8)!
        XCTAssertThrowsError(try SkillsInstaller.parseZipAssetURL(from: json))
    }
}
