//
//  BuildSystemTests.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
@testable import UntoldEngine
import XCTest
#if canImport(Darwin)
    import Darwin
#endif

@MainActor
final class BuildSystemTests: XCTestCase {
    var tempDirectory: URL!
    var buildSystem: BuildSystem!

    override func setUp() async throws {
        buildSystem = BuildSystem.shared

        // Create a temporary directory for test files
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BuildSystemTests_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        // Clean up temporary directory
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    // MARK: - projectExists Tests

    func testProjectExistsReturnsTrueWhenProjectExists() {
        // Given: A BuildSettings with a project that exists
        let projectName = "TestProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // Create the project directory structure
        let projectDir = tempDirectory.appendingPathComponent(projectName)
        let xcodeProjectPath = projectDir.appendingPathComponent("\(projectName).xcodeproj")
        try? FileManager.default.createDirectory(at: xcodeProjectPath, withIntermediateDirectories: true)

        // When: Checking if project exists
        let result = buildSystem.projectExists(settings: settings)

        // Then: Should return true
        XCTAssertTrue(result, "projectExists should return true when project exists at the specified path")
    }

    func testProjectExistsReturnsFalseWhenNoProjectExists() {
        // Given: A BuildSettings with a project that does not exist
        let projectName = "NonExistentProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Checking if project exists (without creating it)
        let result = buildSystem.projectExists(settings: settings)

        // Then: Should return false
        XCTAssertFalse(result, "projectExists should return false when no project exists at the specified path")
    }

    // MARK: - Claude Code skills directory

    func testEmbeddedTemplateGenerationCreatesClaudeSkillsDirectoryWithGitkeep() throws {
        // Given: Build settings for a fresh project
        let projectName = "ClaudeSkillsProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )
        let projectDir = tempDirectory.appendingPathComponent(projectName)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // When: Generating the project from embedded templates
        try buildSystem.createProjectFromEmbeddedTemplates(at: projectDir, settings: settings)

        // Then: An empty, Git-trackable skills install location exists alongside GameData/Resources/Docs
        let gitkeepPath = projectDir
            .appendingPathComponent(".claude")
            .appendingPathComponent("skills")
            .appendingPathComponent(".gitkeep")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: gitkeepPath.deletingLastPathComponent().path, isDirectory: &isDirectory),
            ".claude/skills should be created for every generated project"
        )
        XCTAssertTrue(isDirectory.boolValue, ".claude/skills should be a directory")
        XCTAssertTrue(FileManager.default.fileExists(atPath: gitkeepPath.path), ".claude/skills/.gitkeep should exist")

        let gitkeepContent = try String(contentsOf: gitkeepPath, encoding: .utf8)
        XCTAssertTrue(gitkeepContent.isEmpty, ".gitkeep should be an empty placeholder file")
    }

    // MARK: - isValidProjectStructure Tests

    func testIsValidProjectStructureReturnsTrueForValidStructure() {
        // Given: A BuildSettings with a valid project structure
        let projectName = "ValidProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // Create the expected directory structure
        let projectDir = tempDirectory.appendingPathComponent(projectName)
        let gameDataDir = projectDir
            .appendingPathComponent("Sources")
            .appendingPathComponent(projectName)
            .appendingPathComponent("GameData")

        try? FileManager.default.createDirectory(at: gameDataDir, withIntermediateDirectories: true)

        // When: Checking if project structure is valid
        let result = buildSystem.isValidProjectStructure(settings: settings)

        // Then: Should return true
        XCTAssertTrue(result, "isValidProjectStructure should return true for a valid project structure")
    }

    func testIsValidProjectStructureReturnsFalseForInvalidStructure() {
        // Given: A BuildSettings with an invalid project structure (missing GameData directory)
        let projectName = "InvalidProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // Create project directory but without GameData subdirectory
        let projectDir = tempDirectory.appendingPathComponent(projectName)
        try? FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        // When: Checking if project structure is valid
        let result = buildSystem.isValidProjectStructure(settings: settings)

        // Then: Should return false
        XCTAssertFalse(result, "isValidProjectStructure should return false for an invalid project structure")
    }

    // MARK: - updateGameData Tests

    func testUpdateGameDataThrowsProjectNotFoundError() async {
        // Given: A BuildSettings for a project that does not exist
        let projectName = "NonExistentProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.app",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When/Then: Calling updateGameData should throw projectNotFound error
        do {
            _ = try await buildSystem.updateGameData(settings: settings)
            XCTFail("updateGameData should throw an error when project does not exist")
        } catch let error as BuildError {
            // Verify it's the correct error type
            if case let .projectNotFound(message) = error {
                XCTAssertTrue(message.contains("Project not found"), "Error message should indicate project not found")
            } else {
                XCTFail("Expected projectNotFound error, got \(error)")
            }
        } catch {
            XCTFail("Expected BuildError.projectNotFound, got \(error)")
        }
    }

    // MARK: - Template Generation Tests

    func testAppDelegateSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for a project
        let projectName = "MyGameProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: AppDelegate.swift should exist in templates
        let appDelegateKey = "Sources/{{PROJECT_NAME}}/AppDelegate.swift"
        XCTAssertNotNil(templateFiles[appDelegateKey], "AppDelegate.swift template should exist")

        guard let appDelegateContent = templateFiles[appDelegateKey] else {
            XCTFail("AppDelegate.swift content should not be nil")
            return
        }

        // Verify expected content
        XCTAssertTrue(appDelegateContent.contains("class AppDelegate: NSObject, NSApplicationDelegate"),
                      "AppDelegate.swift should contain the AppDelegate class declaration")
        XCTAssertTrue(appDelegateContent.contains("@main"),
                      "AppDelegate.swift should contain @main attribute")
        XCTAssertTrue(appDelegateContent.contains("func applicationDidFinishLaunching(_ aNotification: Notification)"),
                      "AppDelegate.swift should contain applicationDidFinishLaunching method")
        XCTAssertTrue(appDelegateContent.contains("func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool"),
                      "AppDelegate.swift should contain applicationShouldTerminateAfterLastWindowClosed method")
        XCTAssertTrue(appDelegateContent.contains("{{PROJECT_NAME}}"),
                      "AppDelegate.swift should contain project name placeholder")
        XCTAssertTrue(appDelegateContent.contains("import Cocoa"),
                      "AppDelegate.swift should import Cocoa")
    }

    func testMacOSGameSceneSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for a macOS project
        let projectName = "MyGameProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: GameScene.swift should exist in templates
        let gameSceneKey = "Sources/{{PROJECT_NAME}}/GameScene.swift"
        XCTAssertNotNil(templateFiles[gameSceneKey], "GameScene.swift template should exist")

        guard let gameSceneContent = templateFiles[gameSceneKey] else {
            XCTFail("GameScene.swift content should not be nil")
            return
        }

        // Verify GameScene content
        XCTAssertTrue(gameSceneContent.contains("class GameScene"),
                      "GameScene.swift should contain GameScene class")
        XCTAssertTrue(gameSceneContent.contains("import UntoldEngine"),
                      "GameScene.swift should import UntoldEngine")
        XCTAssertTrue(gameSceneContent.contains("import Foundation"),
                      "GameScene.swift should import Foundation")
        XCTAssertTrue(gameSceneContent.contains("import simd"),
                      "GameScene.swift should import simd")
        XCTAssertTrue(gameSceneContent.contains("setupAssetPaths()"),
                      "GameScene.swift should call setupAssetPaths in init")
        XCTAssertFalse(gameSceneContent.contains("func setupAssetPaths()"),
                       "GameScene.swift should keep asset helpers in GameSceneUtils.swift")
        XCTAssertTrue(gameSceneContent.contains("func update(deltaTime"),
                      "GameScene.swift should contain update method")
        XCTAssertTrue(gameSceneContent.contains("func handleInput()"),
                      "GameScene.swift should contain handleInput method")
        XCTAssertFalse(gameSceneContent.contains("func loadUntoldScene("),
                       "loadUntoldScene is a public engine API — it must not be redefined in GameScene.swift")

        // Verify GameSceneUtils content for extracted onboarding helpers
        let gameSceneUtilsKey = "Sources/{{PROJECT_NAME}}/GameSceneUtils.swift"
        XCTAssertNotNil(templateFiles[gameSceneUtilsKey], "GameSceneUtils.swift template should exist")

        guard let gameSceneUtilsContent = templateFiles[gameSceneUtilsKey] else {
            XCTFail("GameSceneUtils.swift content should not be nil")
            return
        }

        XCTAssertTrue(gameSceneUtilsContent.contains("extension GameScene"),
                      "GameSceneUtils.swift should extend GameScene")
        XCTAssertTrue(gameSceneUtilsContent.contains("func setupAssetPaths()"),
                      "GameSceneUtils.swift should contain setupAssetPaths")
        XCTAssertTrue(gameSceneUtilsContent.contains("assetBasePath"),
                      "GameSceneUtils.swift should set assetBasePath")
    }

    func testMacOSGameViewControllerSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for a macOS project
        let projectName = "MyGameProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: GameViewController.swift should exist in templates
        let gameViewControllerKey = "Sources/{{PROJECT_NAME}}/GameViewController.swift"
        XCTAssertNotNil(templateFiles[gameViewControllerKey], "GameViewController.swift template should exist")

        guard let gameViewControllerContent = templateFiles[gameViewControllerKey] else {
            XCTFail("GameViewController.swift content should not be nil")
            return
        }

        // Verify GameViewController content (should NOT contain GameScene)
        XCTAssertFalse(gameViewControllerContent.contains("class GameScene"),
                       "GameViewController.swift should NOT contain GameScene class (it's in separate file)")
        XCTAssertTrue(gameViewControllerContent.contains("class GameViewController: NSViewController"),
                      "GameViewController.swift should contain GameViewController class")
        XCTAssertTrue(gameViewControllerContent.contains("import UntoldEngine"),
                      "GameViewController.swift should import UntoldEngine")
        XCTAssertTrue(gameViewControllerContent.contains("import MetalKit"),
                      "GameViewController.swift should import MetalKit")
        XCTAssertTrue(gameViewControllerContent.contains("var renderer: UntoldRenderer!"),
                      "GameViewController.swift should declare renderer property")
        XCTAssertTrue(gameViewControllerContent.contains("var gameScene: GameScene!"),
                      "GameViewController.swift should declare gameScene property")
        XCTAssertTrue(gameViewControllerContent.contains("gameScene = GameScene()"),
                      "GameViewController.swift should initialize GameScene")
    }

    func testMacOSPackageSwiftIncludesShaderSupportDependency() {
        // Given: Build settings for a macOS project
        let settings = BuildSettings(
            projectName: "MyGameProject",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Package.swift should include both the engine and shader support products
        guard let packageContent = templateFiles["Package.swift"] else {
            XCTFail("macOS template should include Package.swift")
            return
        }

        XCTAssertTrue(packageContent.contains(".product(name: \"UntoldEngine\", package: \"UntoldEngine\")"),
                      "Package.swift should depend on UntoldEngine")
        XCTAssertTrue(packageContent.contains(".product(name: \"UntoldEngineShaderSupport\", package: \"UntoldEngine\")"),
                      "Package.swift should depend on UntoldEngineShaderSupport for extension shader includes")
        XCTAssertTrue(packageContent.contains("defaultLocalization: \"en\""),
                      "Package.swift should set a default localization because the template includes Base.lproj")
    }

    func testMainStoryboardGeneratedCorrectly() {
        // Given: Build settings for a project
        let projectName = "MyGameProject"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Main.storyboard should exist in templates
        let storyboardKey = "Sources/{{PROJECT_NAME}}/Base.lproj/Main.storyboard"
        XCTAssertNotNil(templateFiles[storyboardKey], "Main.storyboard template should exist")

        guard let storyboardContent = templateFiles[storyboardKey] else {
            XCTFail("Main.storyboard content should not be nil")
            return
        }

        // Verify expected content
        XCTAssertTrue(storyboardContent.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"),
                      "Main.storyboard should contain XML declaration")
        XCTAssertTrue(storyboardContent.contains("<document type=\"com.apple.InterfaceBuilder3.Cocoa.Storyboard.XIB\""),
                      "Main.storyboard should contain storyboard document type")
        XCTAssertTrue(storyboardContent.contains("customClass=\"AppDelegate\""),
                      "Main.storyboard should reference AppDelegate")
        XCTAssertTrue(storyboardContent.contains("customClass=\"GameViewController\""),
                      "Main.storyboard should reference GameViewController")
        XCTAssertTrue(storyboardContent.contains("customClass=\"MTKView\""),
                      "Main.storyboard should contain MTKView")
        XCTAssertTrue(storyboardContent.contains("{{PROJECT_NAME}}"),
                      "Main.storyboard should contain project name placeholder")
    }

    func testInfoPlistGeneratedWithCorrectBundleIdentifier() {
        // Given: Build settings for a project
        let projectName = "MyGameProject"
        let bundleID = "com.mycompany.mygame"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: bundleID,
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Info.plist should exist in templates
        let infoPlistKey = "Sources/{{PROJECT_NAME}}/Info.plist"
        XCTAssertNotNil(templateFiles[infoPlistKey], "Info.plist template should exist")

        guard let infoPlistContent = templateFiles[infoPlistKey] else {
            XCTFail("Info.plist content should not be nil")
            return
        }

        // Verify expected content
        XCTAssertTrue(infoPlistContent.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"),
                      "Info.plist should contain XML declaration")
        XCTAssertTrue(infoPlistContent.contains("<!DOCTYPE plist PUBLIC"),
                      "Info.plist should contain plist DOCTYPE")
        XCTAssertTrue(infoPlistContent.contains("<key>CFBundleIdentifier</key>"),
                      "Info.plist should contain CFBundleIdentifier key")
        XCTAssertTrue(infoPlistContent.contains("<string>{{BUNDLE_IDENTIFIER}}</string>"),
                      "Info.plist should contain bundle identifier placeholder")
        XCTAssertTrue(infoPlistContent.contains("<key>CFBundleExecutable</key>"),
                      "Info.plist should contain CFBundleExecutable key")
        XCTAssertTrue(infoPlistContent.contains("<key>NSMainStoryboardFile</key>"),
                      "Info.plist should contain NSMainStoryboardFile key")
        XCTAssertTrue(infoPlistContent.contains("<string>Main</string>"),
                      "Info.plist should reference Main storyboard")
        XCTAssertTrue(infoPlistContent.contains("<key>LSApplicationCategoryType</key>"),
                      "Info.plist should contain application category")
        XCTAssertTrue(infoPlistContent.contains("<string>public.app-category.games</string>"),
                      "Info.plist should be categorized as games")
    }

    func testXcodeProjectSpecIncludesBaseLprojAndInfoPlist() throws {
        // Given: Build settings for a project
        let projectName = "MyGameProject"
        let bundleID = "com.mycompany.mygame"
        let settings = BuildSettings(
            projectName: projectName,
            bundleIdentifier: bundleID,
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: Verify the YAML does not add Base.lproj as a raw folder resource.
        // Storyboards are compiled from the Sources tree.
        XCTAssertFalse(yamlContent.contains("path: Sources/\(projectName)/Base.lproj"),
                       "XcodeGen spec should not add Base.lproj as a raw folder resource")
        XCTAssertTrue(yamlContent.contains("type: folder"),
                      "XcodeGen spec should still specify folder type for GameData resources")
        XCTAssertTrue(yamlContent.contains("buildPhase: resources"),
                      "XcodeGen spec should include buildPhase: resources")

        // Verify the YAML references custom Info.plist
        XCTAssertTrue(yamlContent.contains("INFOPLIST_FILE: Sources/\(projectName)/Info.plist"),
                      "XcodeGen spec should reference custom Info.plist location")

        // Verify bundle identifier is set
        XCTAssertTrue(yamlContent.contains("PRODUCT_BUNDLE_IDENTIFIER: \(bundleID)"),
                      "XcodeGen spec should include bundle identifier")

        // Verify GameData is also included as resources, at the project root
        XCTAssertTrue(yamlContent.contains("path: GameData"),
                      "XcodeGen spec should include GameData path")
        XCTAssertFalse(yamlContent.contains("path: Sources/\(projectName)/GameData"),
                       "GameData should no longer be nested under Sources")

        // Verify project structure
        XCTAssertTrue(yamlContent.contains("name: \(projectName)"),
                      "XcodeGen spec should include project name")
        XCTAssertTrue(yamlContent.contains("type: application"),
                      "XcodeGen spec should specify application type")
    }

    func testXcodeProjectSpecIncludesShaderSupportDependency() throws {
        // Given: Build settings for a standard app target
        let settings = BuildSettings(
            projectName: "MyGameProject",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: The app target should depend on shader support alongside UntoldEngine
        XCTAssertTrue(yamlContent.contains("product: UntoldEngine"),
                      "XcodeGen spec should depend on UntoldEngine")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineShaderSupport"),
                      "XcodeGen spec should depend on UntoldEngineShaderSupport for extension shader includes")
        XCTAssertTrue(yamlContent.contains("UNTOLD_ENGINE_PACKAGE_ROOT: \"$(BUILD_DIR)/../../SourcePackages/checkouts/UntoldEngine\""),
                      "XcodeGen spec should expose the engine package root as an overridable build setting")
        XCTAssertTrue(yamlContent.contains("MTL_HEADER_SEARCH_PATHS: \"$(inherited) $(UNTOLD_ENGINE_PACKAGE_ROOT)/Sources/UntoldEngineShaderSupport/include\""),
                      "XcodeGen spec should expose shader support headers to Metal shaders without absolute paths")
    }

    // MARK: - iOS Template Tests

    func testIOSAppDelegateSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: iOS AppDelegate.swift should exist
        let appDelegateKey = "Sources/{{PROJECT_NAME}}/AppDelegate.swift"
        XCTAssertNotNil(templateFiles[appDelegateKey], "iOS AppDelegate.swift template should exist")

        guard let appDelegateContent = templateFiles[appDelegateKey] else {
            XCTFail("iOS AppDelegate.swift content should not be nil")
            return
        }

        // Verify iOS-specific content
        XCTAssertTrue(appDelegateContent.contains("import UIKit"),
                      "iOS AppDelegate should import UIKit")
        XCTAssertTrue(appDelegateContent.contains("class AppDelegate: UIResponder, UIApplicationDelegate"),
                      "iOS AppDelegate should extend UIResponder and UIApplicationDelegate")
        XCTAssertTrue(appDelegateContent.contains("func application(_ application: UIApplication, didFinishLaunchingWithOptions"),
                      "iOS AppDelegate should have didFinishLaunchingWithOptions")
        XCTAssertTrue(appDelegateContent.contains("func applicationWillResignActive"),
                      "iOS AppDelegate should have lifecycle methods")
    }

    func testIOSGameSceneSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: iOS GameScene.swift should exist
        let gameSceneKey = "Sources/{{PROJECT_NAME}}/GameScene.swift"
        XCTAssertNotNil(templateFiles[gameSceneKey], "iOS GameScene.swift should exist")

        guard let gameSceneContent = templateFiles[gameSceneKey] else {
            XCTFail("iOS GameScene.swift content should not be nil")
            return
        }

        // Verify GameScene content
        XCTAssertTrue(gameSceneContent.contains("class GameScene"),
                      "iOS GameScene.swift should contain GameScene class")
        XCTAssertTrue(gameSceneContent.contains("import UntoldEngine"),
                      "iOS GameScene.swift should import UntoldEngine")
        XCTAssertTrue(gameSceneContent.contains("import Foundation"),
                      "iOS GameScene.swift should import Foundation")
        XCTAssertTrue(gameSceneContent.contains("import simd"),
                      "iOS GameScene.swift should import simd")
        XCTAssertTrue(gameSceneContent.contains("setupAssetPaths()"),
                      "iOS GameScene.swift should call setupAssetPaths in init")
        XCTAssertFalse(gameSceneContent.contains("func setupAssetPaths()"),
                       "iOS GameScene.swift should keep asset helpers in GameSceneUtils.swift")
        XCTAssertTrue(gameSceneContent.contains("func update(deltaTime"),
                      "iOS GameScene.swift should contain update method")
        XCTAssertTrue(gameSceneContent.contains("func handleInput()"),
                      "iOS GameScene.swift should contain handleInput method")

        // Verify GameSceneUtils content for extracted onboarding helpers
        let gameSceneUtilsKey = "Sources/{{PROJECT_NAME}}/GameSceneUtils.swift"
        XCTAssertNotNil(templateFiles[gameSceneUtilsKey], "iOS GameSceneUtils.swift should exist")

        guard let gameSceneUtilsContent = templateFiles[gameSceneUtilsKey] else {
            XCTFail("iOS GameSceneUtils.swift content should not be nil")
            return
        }

        XCTAssertTrue(gameSceneUtilsContent.contains("extension GameScene"),
                      "iOS GameSceneUtils.swift should extend GameScene")
        XCTAssertTrue(gameSceneUtilsContent.contains("func setupAssetPaths()"),
                      "iOS GameSceneUtils.swift should contain setupAssetPaths")
        XCTAssertTrue(gameSceneUtilsContent.contains("assetBasePath"),
                      "iOS GameSceneUtils.swift should set assetBasePath")
    }

    func testIOSGameViewControllerSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: iOS GameViewController.swift should exist
        let gameViewControllerKey = "Sources/{{PROJECT_NAME}}/GameViewController.swift"
        XCTAssertNotNil(templateFiles[gameViewControllerKey], "iOS GameViewController.swift should exist")

        guard let gameViewControllerContent = templateFiles[gameViewControllerKey] else {
            XCTFail("iOS GameViewController.swift content should not be nil")
            return
        }

        // Verify iOS-specific content (should NOT contain GameScene)
        XCTAssertFalse(gameViewControllerContent.contains("class GameScene"),
                       "iOS GameViewController should NOT contain GameScene class (it's in separate file)")
        XCTAssertTrue(gameViewControllerContent.contains("import UIKit"),
                      "iOS GameViewController should import UIKit")
        XCTAssertTrue(gameViewControllerContent.contains("class GameViewController: UIViewController"),
                      "iOS GameViewController should extend UIViewController")
        XCTAssertTrue(gameViewControllerContent.contains("UntoldRenderer.createiOS"),
                      "iOS GameViewController should use createiOS method")
        XCTAssertTrue(gameViewControllerContent.contains("var gameScene: GameScene!"),
                      "iOS GameViewController should declare gameScene property")
        XCTAssertTrue(gameViewControllerContent.contains("gameScene = GameScene()"),
                      "iOS GameViewController should initialize GameScene")
        XCTAssertTrue(gameViewControllerContent.contains("prefersStatusBarHidden"),
                      "iOS GameViewController should hide status bar")
        XCTAssertTrue(gameViewControllerContent.contains("supportedInterfaceOrientations"),
                      "iOS GameViewController should define interface orientations")
        XCTAssertTrue(gameViewControllerContent.contains(".landscape"),
                      "iOS GameViewController should support landscape orientation")
    }

    func testIOSARGameViewControllerSwiftGeneratedWithExpectedContent() {
        // When: Getting template files for iOS AR
        let templateFiles = BuildTemplates.getTemplateFilesForIOSAR()

        // Then: iOS AR GameViewController.swift should exist
        let gameViewControllerKey = "Sources/{{PROJECT_NAME}}/GameViewController.swift"
        XCTAssertNotNil(templateFiles[gameViewControllerKey], "iOS AR GameViewController.swift should exist")

        guard let gameViewControllerContent = templateFiles[gameViewControllerKey] else {
            XCTFail("iOS AR GameViewController.swift content should not be nil")
            return
        }

        // Verify iOS AR-specific content
        XCTAssertTrue(gameViewControllerContent.contains("import ARKit"),
                      "iOS AR GameViewController should import ARKit")
        XCTAssertTrue(gameViewControllerContent.contains("ARSessionDelegate"),
                      "iOS AR GameViewController should implement ARSessionDelegate")
        XCTAssertTrue(gameViewControllerContent.contains("import UntoldEngineAR"),
                      "iOS AR GameViewController should import UntoldEngineAR")
        XCTAssertTrue(gameViewControllerContent.contains("import UntoldEngine\n"),
                      "iOS AR GameViewController should import UntoldEngine (needed for Logger and other symbols)")
        XCTAssertTrue(gameViewControllerContent.contains("UntoldEngineAR"),
                      "iOS AR GameViewController should use UntoldEngineAR class")
        XCTAssertTrue(gameViewControllerContent.contains("var arSession: ARSession!"),
                      "iOS AR GameViewController should have arSession property")
        XCTAssertTrue(gameViewControllerContent.contains("arSession = ARSession()"),
                      "iOS AR GameViewController should create AR session")
        XCTAssertTrue(gameViewControllerContent.contains("ARWorldTrackingConfiguration"),
                      "iOS AR GameViewController should use ARWorldTrackingConfiguration")
        XCTAssertTrue(gameViewControllerContent.contains("planeDetection"),
                      "iOS AR GameViewController should enable plane detection")
        XCTAssertFalse(gameViewControllerContent.contains("class GameScene"),
                       "iOS AR GameViewController should NOT contain GameScene class (it's in separate file)")
    }

    func testIOSMainStoryboardGeneratedCorrectly() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: iOS Main.storyboard should exist
        let storyboardKey = "Sources/{{PROJECT_NAME}}/Base.lproj/Main.storyboard"
        XCTAssertNotNil(templateFiles[storyboardKey], "iOS Main.storyboard should exist")

        guard let storyboardContent = templateFiles[storyboardKey] else {
            XCTFail("iOS Main.storyboard content should not be nil")
            return
        }

        // Verify iOS-specific storyboard content
        XCTAssertTrue(storyboardContent.contains("com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB"),
                      "iOS storyboard should be CocoaTouch type")
        XCTAssertTrue(storyboardContent.contains("targetRuntime=\"iOS.CocoaTouch\""),
                      "iOS storyboard should target iOS CocoaTouch runtime")
        XCTAssertTrue(storyboardContent.contains("customClass=\"GameViewController\""),
                      "iOS storyboard should reference GameViewController")
        XCTAssertTrue(storyboardContent.contains("customClass=\"MTKView\""),
                      "iOS storyboard should use MTKView")
    }

    func testIOSInfoPlistContainsRequiredKeys() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: iOS Info.plist should exist
        let infoPlistKey = "Sources/{{PROJECT_NAME}}/Info.plist"
        XCTAssertNotNil(templateFiles[infoPlistKey], "iOS Info.plist should exist")

        guard let infoPlistContent = templateFiles[infoPlistKey] else {
            XCTFail("iOS Info.plist content should not be nil")
            return
        }

        // Verify iOS-specific Info.plist keys
        XCTAssertTrue(infoPlistContent.contains("<key>LSRequiresIPhoneOS</key>"),
                      "iOS Info.plist should contain LSRequiresIPhoneOS")
        XCTAssertTrue(infoPlistContent.contains("<key>UIRequiredDeviceCapabilities</key>"),
                      "iOS Info.plist should contain UIRequiredDeviceCapabilities")
        XCTAssertTrue(infoPlistContent.contains("<string>metal</string>"),
                      "iOS Info.plist should require Metal capability")
        XCTAssertTrue(infoPlistContent.contains("<key>UIMainStoryboardFile</key>"),
                      "iOS Info.plist should reference main storyboard")
        XCTAssertTrue(infoPlistContent.contains("<key>UIStatusBarHidden</key>"),
                      "iOS Info.plist should configure status bar")
        XCTAssertTrue(infoPlistContent.contains("<key>UISupportedInterfaceOrientations</key>"),
                      "iOS Info.plist should define supported orientations")
        XCTAssertTrue(infoPlistContent.contains("UIInterfaceOrientationLandscapeLeft"),
                      "iOS Info.plist should support landscape orientations")

        // Verify bundle identifier uses build setting substitution
        XCTAssertTrue(infoPlistContent.contains("$(PRODUCT_BUNDLE_IDENTIFIER)"),
                      "iOS Info.plist should use $(PRODUCT_BUNDLE_IDENTIFIER) for CFBundleIdentifier")
        XCTAssertFalse(infoPlistContent.contains("{{BUNDLE_IDENTIFIER}}"),
                       "iOS Info.plist should not contain placeholder {{BUNDLE_IDENTIFIER}}")
    }

    func testIOSARInfoPlistContainsARPermissions() {
        // When: Getting template files for iOS AR
        let templateFiles = BuildTemplates.getTemplateFilesForIOSAR()

        // Then: iOS AR Info.plist should exist
        let infoPlistKey = "Sources/{{PROJECT_NAME}}/Info.plist"
        XCTAssertNotNil(templateFiles[infoPlistKey], "iOS AR Info.plist should exist")

        guard let infoPlistContent = templateFiles[infoPlistKey] else {
            XCTFail("iOS AR Info.plist content should not be nil")
            return
        }

        // Verify AR-specific permissions and capabilities
        XCTAssertTrue(infoPlistContent.contains("<key>NSCameraUsageDescription</key>"),
                      "iOS AR Info.plist should contain camera usage description")
        XCTAssertTrue(infoPlistContent.contains("camera access for AR features"),
                      "iOS AR Info.plist should explain camera usage")
        XCTAssertTrue(infoPlistContent.contains("<string>arkit</string>"),
                      "iOS AR Info.plist should require ARKit capability")
        XCTAssertTrue(infoPlistContent.contains("<string>metal</string>"),
                      "iOS AR Info.plist should require Metal capability")

        // Verify bundle identifier uses build setting substitution
        XCTAssertTrue(infoPlistContent.contains("$(PRODUCT_BUNDLE_IDENTIFIER)"),
                      "iOS AR Info.plist should use $(PRODUCT_BUNDLE_IDENTIFIER) for CFBundleIdentifier")
    }

    func testIOSTemplateDoesNotIncludePackageSwift() {
        // Given: Build settings for an iOS project
        let settings = BuildSettings(
            projectName: "MyiOSGame",
            bundleIdentifier: "com.test.iosgame",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        // When: Getting template files for iOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Package.swift should NOT be in the template files
        XCTAssertNil(templateFiles["Package.swift"],
                     "iOS template should not include Package.swift")

        // Verify other expected files are present
        XCTAssertNotNil(templateFiles["README.md"], "iOS template should include README.md")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/AppDelegate.swift"],
                        "iOS template should include AppDelegate.swift")
    }

    func testIOSARTemplateDoesNotIncludePackageSwift() {
        // When: Getting template files for iOS AR
        let templateFiles = BuildTemplates.getTemplateFilesForIOSAR()

        // Then: Package.swift should NOT be in the template files
        XCTAssertNil(templateFiles["Package.swift"],
                     "iOS AR template should not include Package.swift")

        // Verify other expected files are present
        XCTAssertNotNil(templateFiles["README.md"], "iOS AR template should include README.md")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/AppDelegate.swift"],
                        "iOS AR template should include AppDelegate.swift")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/GameScene.swift"],
                        "iOS AR template should include separate GameScene.swift file")
    }

    func testIOSARGameSceneSwiftSeparateFile() {
        // When: Getting template files for iOS AR
        let templateFiles = BuildTemplates.getTemplateFilesForIOSAR()

        // Then: GameScene.swift should exist
        let gameSceneKey = "Sources/{{PROJECT_NAME}}/GameScene.swift"
        XCTAssertNotNil(templateFiles[gameSceneKey], "iOS AR GameScene.swift should exist")

        guard let gameSceneContent = templateFiles[gameSceneKey] else {
            XCTFail("iOS AR GameScene.swift content should not be nil")
            return
        }

        // Verify GameScene.swift content
        XCTAssertTrue(gameSceneContent.contains("import Foundation"),
                      "iOS AR GameScene should import Foundation")
        XCTAssertTrue(gameSceneContent.contains("import UntoldEngine"),
                      "iOS AR GameScene should import UntoldEngine")
        XCTAssertTrue(gameSceneContent.contains("import simd"),
                      "iOS AR GameScene should import simd")
        XCTAssertTrue(gameSceneContent.contains("class GameScene"),
                      "iOS AR GameScene should contain GameScene class")
        XCTAssertTrue(gameSceneContent.contains("func update(deltaTime"),
                      "iOS AR GameScene should have update method")
        XCTAssertTrue(gameSceneContent.contains("func handleInput()"),
                      "iOS AR GameScene should have handleInput method")
        XCTAssertFalse(gameSceneContent.contains("import UIKit"),
                       "iOS AR GameScene should NOT import UIKit")
        XCTAssertFalse(gameSceneContent.contains("import ARKit"),
                       "iOS AR GameScene should NOT import ARKit")
        XCTAssertFalse(gameSceneContent.contains("import UntoldEngineAR"),
                       "iOS AR GameScene should NOT import UntoldEngineAR")

        let gameSceneUtilsKey = "Sources/{{PROJECT_NAME}}/GameSceneUtils.swift"
        XCTAssertNotNil(templateFiles[gameSceneUtilsKey], "iOS AR GameSceneUtils.swift should exist")

        guard let gameSceneUtilsContent = templateFiles[gameSceneUtilsKey] else {
            XCTFail("iOS AR GameSceneUtils.swift content should not be nil")
            return
        }

        XCTAssertTrue(gameSceneUtilsContent.contains("extension GameScene"),
                      "iOS AR GameSceneUtils.swift should extend GameScene")
        XCTAssertTrue(gameSceneUtilsContent.contains("func setupAssetPaths()"),
                      "iOS AR GameSceneUtils.swift should contain setupAssetPaths")
    }

    // MARK: - visionOS Template Tests

    func testVisionOSAppSwiftGeneratedWithExpectedContent() {
        // Given: Build settings for a visionOS project
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.visiongame",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for visionOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: visionOS App.swift should exist
        let appSwiftKey = "Sources/{{PROJECT_NAME}}/{{PROJECT_NAME}}App.swift"
        XCTAssertNotNil(templateFiles[appSwiftKey], "visionOS App.swift should exist")

        guard let appSwiftContent = templateFiles[appSwiftKey] else {
            XCTFail("visionOS App.swift content should not be nil")
            return
        }

        // Verify visionOS-specific content
        XCTAssertTrue(appSwiftContent.contains("import SwiftUI"),
                      "visionOS App should import SwiftUI")
        XCTAssertTrue(appSwiftContent.contains("import CompositorServices"),
                      "visionOS App should import CompositorServices")
        XCTAssertTrue(appSwiftContent.contains("import UntoldEngineXR"),
                      "visionOS App should import UntoldEngineXR")
        XCTAssertTrue(appSwiftContent.contains("import UntoldEngine"),
                      "visionOS App should import UntoldEngine for engine stats helpers")
        XCTAssertTrue(appSwiftContent.contains("UntoldEngineXR"),
                      "visionOS App should use UntoldEngineXR class")
        XCTAssertTrue(appSwiftContent.contains("CompositorLayer"),
                      "visionOS App should use CompositorLayer")
        XCTAssertTrue(appSwiftContent.contains("ImmersiveSpace"),
                      "visionOS App should define ImmersiveSpace")
        XCTAssertTrue(appSwiftContent.contains("setImmersionMode(xrImmersionMode: .mixed)"),
                      "visionOS App should set mixed immersion mode")
        XCTAssertTrue(appSwiftContent.contains("XRHolder"),
                      "visionOS App should use XRHolder pattern")
        XCTAssertFalse(appSwiftContent.contains("class GameScene"),
                       "visionOS App should NOT contain GameScene class (it's in separate file)")
    }

    func testVisionOSInfoPlistContainsRequiredKeys() {
        // Given: Build settings for a visionOS project
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.visiongame",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for visionOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: visionOS Info.plist should exist
        let infoPlistKey = "Sources/{{PROJECT_NAME}}/Info.plist"
        XCTAssertNotNil(templateFiles[infoPlistKey], "visionOS Info.plist should exist")

        guard let infoPlistContent = templateFiles[infoPlistKey] else {
            XCTFail("visionOS Info.plist content should not be nil")
            return
        }

        // Verify visionOS-specific Info.plist keys
        XCTAssertTrue(infoPlistContent.contains("<key>UIRequiredDeviceCapabilities</key>"),
                      "visionOS Info.plist should contain UIRequiredDeviceCapabilities")
        XCTAssertTrue(infoPlistContent.contains("<string>metal</string>"),
                      "visionOS Info.plist should require Metal capability")
        XCTAssertTrue(infoPlistContent.contains("<key>NSWorldSensingUsageDescription</key>"),
                      "visionOS Info.plist should contain world sensing usage description")
        XCTAssertTrue(infoPlistContent.contains("immersive AR experiences"),
                      "visionOS Info.plist should explain world sensing usage")

        // Verify bundle identifier uses build setting substitution
        XCTAssertTrue(infoPlistContent.contains("$(PRODUCT_BUNDLE_IDENTIFIER)"),
                      "visionOS Info.plist should use $(PRODUCT_BUNDLE_IDENTIFIER) for CFBundleIdentifier")
    }

    func testVisionOSTemplateDoesNotIncludePackageSwift() {
        // Given: Build settings for a visionOS project
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.visiongame",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for visionOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Package.swift should NOT be in the template files (visionOS uses Xcode projects)
        XCTAssertNil(templateFiles["Package.swift"],
                     "visionOS template should not include Package.swift")

        // Verify other expected files are present
        XCTAssertNotNil(templateFiles["README.md"], "visionOS template should include README.md")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/{{PROJECT_NAME}}App.swift"],
                        "visionOS template should include App.swift")
    }

    func testVisionOSTemplateUsesSwiftUINotAppDelegate() {
        // Given: Build settings for a visionOS project
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.visiongame",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for visionOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Should not include AppDelegate or GameViewController (uses SwiftUI App)
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/AppDelegate.swift"],
                     "visionOS template should not use AppDelegate")
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/GameViewController.swift"],
                     "visionOS template should not use GameViewController")

        // Should have the SwiftUI App file and separate GameScene file
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/{{PROJECT_NAME}}App.swift"],
                        "visionOS template should include SwiftUI App file")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/GameScene.swift"],
                        "visionOS template should include separate GameScene.swift file")
    }

    func testVisionOSGameSceneSwiftSeparateFile() {
        // Given: Build settings for a visionOS project
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.visiongame",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for visionOS
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: GameScene.swift should exist
        let gameSceneKey = "Sources/{{PROJECT_NAME}}/GameScene.swift"
        XCTAssertNotNil(templateFiles[gameSceneKey], "visionOS GameScene.swift should exist")

        guard let gameSceneContent = templateFiles[gameSceneKey] else {
            XCTFail("visionOS GameScene.swift content should not be nil")
            return
        }

        // Verify GameScene.swift content
        XCTAssertTrue(gameSceneContent.contains("import Foundation"),
                      "GameScene should import Foundation")
        XCTAssertTrue(gameSceneContent.contains("import UntoldEngine"),
                      "GameScene should import UntoldEngine")
        XCTAssertTrue(gameSceneContent.contains("import simd"),
                      "GameScene should import simd")
        XCTAssertTrue(gameSceneContent.contains("class GameScene"),
                      "GameScene should contain GameScene class")
        XCTAssertTrue(gameSceneContent.contains("func update(deltaTime"),
                      "GameScene should have update method")
        XCTAssertTrue(gameSceneContent.contains("func handleInput()"),
                      "GameScene should have handleInput method")
        XCTAssertFalse(gameSceneContent.contains("func loadUntoldScene("),
                       "loadUntoldScene is a public engine API — it must not be redefined in visionOS GameScene.swift")
        XCTAssertFalse(gameSceneContent.contains("import SwiftUI"),
                       "GameScene should NOT import SwiftUI")
        XCTAssertFalse(gameSceneContent.contains("import UntoldEngineXR"),
                       "GameScene should NOT import UntoldEngineXR")

        let gameSceneUtilsKey = "Sources/{{PROJECT_NAME}}/GameSceneUtils.swift"
        XCTAssertNotNil(templateFiles[gameSceneUtilsKey], "visionOS GameSceneUtils.swift should exist")

        guard let gameSceneUtilsContent = templateFiles[gameSceneUtilsKey] else {
            XCTFail("visionOS GameSceneUtils.swift content should not be nil")
            return
        }

        XCTAssertTrue(gameSceneUtilsContent.contains("extension GameScene"),
                      "visionOS GameSceneUtils.swift should extend GameScene")
        XCTAssertTrue(gameSceneUtilsContent.contains("func logBundleInfo()"),
                      "visionOS GameSceneUtils.swift should include logBundleInfo")
        XCTAssertTrue(gameSceneUtilsContent.contains("func setupAssetPaths()"),
                      "visionOS GameSceneUtils.swift should include setupAssetPaths")
        XCTAssertTrue(gameSceneUtilsContent.contains("func listDirectoryRecursively"),
                      "visionOS GameSceneUtils.swift should include directory listing helper")
    }

    func testIOSARSinglePlatformUsesUntoldEngineAROnly() throws {
        // Given: Single-platform iOS AR build settings
        let settings = BuildSettings(
            projectName: "MyIOSARGame",
            bundleIdentifier: "com.test.iosar",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17),
            isIOSAR: true
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: iOS AR should use one package and only the UntoldEngineAR product
        XCTAssertTrue(yamlContent.contains("UntoldEngine:"),
                      "iOS AR single-platform should include UntoldEngine package")
        XCTAssertFalse(yamlContent.contains("UntoldEngineAR:"),
                       "iOS AR single-platform should not declare UntoldEngineAR as a separate package")
        XCTAssertFalse(yamlContent.contains("UntoldEngineXR:"),
                       "iOS AR single-platform should not declare UntoldEngineXR as a separate package")
        XCTAssertTrue(yamlContent.contains("- package: UntoldEngine"),
                      "iOS AR single-platform should depend on UntoldEngine package")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineAR"),
                      "iOS AR single-platform should depend on UntoldEngineAR product")
        XCTAssertFalse(yamlContent.contains("product: UntoldEngineXR"),
                       "iOS AR single-platform should not depend on UntoldEngineXR product")
    }

    func testVisionOSSinglePlatformUsesXRandARDependencies() throws {
        // Given: Single-platform visionOS build settings
        let settings = BuildSettings(
            projectName: "MyVisionGame",
            bundleIdentifier: "com.test.vision",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: visionOS should use one package and depend on XR + AR products
        XCTAssertTrue(yamlContent.contains("UntoldEngine:"),
                      "visionOS single-platform should include UntoldEngine package")
        XCTAssertFalse(yamlContent.contains("UntoldEngineXR:"),
                       "visionOS single-platform should not declare UntoldEngineXR as a separate package")
        XCTAssertFalse(yamlContent.contains("UntoldEngineAR:"),
                       "visionOS single-platform should not declare UntoldEngineAR as a separate package")
        XCTAssertTrue(yamlContent.contains("- package: UntoldEngine"),
                      "visionOS single-platform should depend on UntoldEngine package")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineXR"),
                      "visionOS single-platform should depend on UntoldEngineXR product")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineAR"),
                      "visionOS single-platform should depend on UntoldEngineAR product")
        XCTAssertFalse(yamlContent.contains("product: UntoldEngineShaderSupport"),
                       "visionOS single-platform should not add shader support unless it depends on the base UntoldEngine product")
    }

    // MARK: - Multi-Platform Tests

    func testMultiPlatformTargetProperties() {
        // Given: A multi-platform build target
        let target = BuildTarget.multi(
            macOS: .v14,
            iOS: .v17,
            visionOS: .v2
        )

        // Then: Should have correct platform name
        XCTAssertEqual(target.platformName, "Multi-Platform",
                       "Multi-platform target should have 'Multi-Platform' as platformName")

        // Should contain all three platforms
        let platforms = target.platforms
        XCTAssertEqual(platforms.count, 3, "Multi-platform target should have 3 platforms")
        XCTAssertTrue(platforms.contains("macOS"), "Should include macOS")
        XCTAssertTrue(platforms.contains("iOS"), "Should include iOS")
        XCTAssertTrue(platforms.contains("visionOS"), "Should include visionOS")

        // Should return correct deployment targets for each platform
        XCTAssertEqual(target.deploymentTarget(for: "macOS"), "14.0",
                       "Should return macOS deployment target")
        XCTAssertEqual(target.deploymentTarget(for: "iOS"), "17.0",
                       "Should return iOS deployment target")
        XCTAssertEqual(target.deploymentTarget(for: "visionOS"), "2.0",
                       "Should return visionOS deployment target")
        XCTAssertNil(target.deploymentTarget(for: "tvOS"),
                     "Should return nil for unsupported platform")
    }

    func testMultiPlatformTemplateStructure() {
        // Given: Build settings for a multi-platform project
        let settings = BuildSettings(
            projectName: "MyMultiPlatformGame",
            bundleIdentifier: "com.test.multiplatform",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Should contain platform-specific folders for macOS
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} macOS/AppDelegate.swift"],
                        "Should have macOS-specific AppDelegate")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} macOS/GameViewController.swift"],
                        "Should have macOS-specific GameViewController")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} macOS/Base.lproj/Main.storyboard"],
                        "Should have macOS-specific storyboard")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} macOS/Info.plist"],
                        "Should have macOS-specific Info.plist")

        // Should contain platform-specific folders for iOS
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS/AppDelegate.swift"],
                        "Should have iOS-specific AppDelegate")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS/GameViewController.swift"],
                        "Should have iOS-specific GameViewController")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS/Base.lproj/Main.storyboard"],
                        "Should have iOS-specific storyboard")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS/Info.plist"],
                        "Should have iOS-specific Info.plist")

        // Should contain platform-specific folders for iOS AR
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS AR/AppDelegate.swift"],
                        "Should have iOS AR-specific AppDelegate")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS AR/GameViewController.swift"],
                        "Should have iOS AR-specific GameViewController")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} iOS AR/Info.plist"],
                        "Should have iOS AR-specific Info.plist")

        // Should contain platform-specific folders for visionOS
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} visionOS/{{PROJECT_NAME}}App.swift"],
                        "Should have visionOS-specific App file")
        XCTAssertNotNil(templateFiles["{{PROJECT_NAME}} visionOS/Info.plist"],
                        "Should have visionOS-specific Info.plist")

        // Should contain shared GameScene
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/GameScene.swift"],
                        "Should have shared GameScene in Sources folder")
        XCTAssertNotNil(templateFiles["Sources/{{PROJECT_NAME}}/GameSceneUtils.swift"],
                        "Should have shared GameSceneUtils in Sources folder")

        // Should NOT contain Package.swift (uses XcodeGen)
        XCTAssertNil(templateFiles["Package.swift"],
                     "Multi-platform template should not include Package.swift")
    }

    func testMultiPlatformXcodeGenSpec() throws {
        // Given: Build settings for a multi-platform project
        let settings = BuildSettings(
            projectName: "MyMultiPlatformGame",
            bundleIdentifier: "com.test.multiplatform",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: Should define all platform targets
        XCTAssertTrue(yamlContent.contains("MyMultiPlatformGame macOS:"),
                      "Should define macOS target")
        XCTAssertTrue(yamlContent.contains("MyMultiPlatformGame iOS:"),
                      "Should define iOS target")
        XCTAssertTrue(yamlContent.contains("MyMultiPlatformGame iOS AR:"),
                      "Should define iOS AR target")
        XCTAssertTrue(yamlContent.contains("MyMultiPlatformGame visionOS:"),
                      "Should define visionOS target")

        // Should specify correct platforms
        XCTAssertTrue(yamlContent.contains("platform: macOS"),
                      "Should specify macOS platform")
        XCTAssertTrue(yamlContent.contains("platform: iOS"),
                      "Should specify iOS platform")
        XCTAssertTrue(yamlContent.contains("platform: visionOS"),
                      "Should specify visionOS platform")

        // Should specify correct deployment targets
        XCTAssertTrue(yamlContent.contains("deploymentTarget: 14.0"),
                      "Should specify macOS deployment target")
        XCTAssertTrue(yamlContent.contains("deploymentTarget: 17.0"),
                      "Should specify iOS deployment target")
        XCTAssertTrue(yamlContent.contains("deploymentTarget: 2.0"),
                      "Should specify visionOS deployment target")

        // Should include all necessary packages
        XCTAssertTrue(yamlContent.contains("UntoldEngine:"),
                      "Should include UntoldEngine package")
        XCTAssertFalse(yamlContent.contains("UntoldEngineXR:"),
                       "Should not include duplicate package entries for UntoldEngineXR")
        XCTAssertFalse(yamlContent.contains("UntoldEngineAR:"),
                       "Should not include duplicate package entries for UntoldEngineAR")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineXR"),
                      "Should include UntoldEngineXR product dependency for visionOS")
        XCTAssertTrue(yamlContent.contains("product: UntoldEngineAR"),
                      "Should include UntoldEngineAR product dependency for iOS AR/visionOS")

        // Should specify correct source paths for each target
        XCTAssertTrue(yamlContent.contains("path: MyMultiPlatformGame macOS"),
                      "Should include macOS source path")
        XCTAssertTrue(yamlContent.contains("path: MyMultiPlatformGame iOS"),
                      "Should include iOS source path")
        XCTAssertTrue(yamlContent.contains("path: MyMultiPlatformGame iOS AR"),
                      "Should include iOS AR source path")
        XCTAssertTrue(yamlContent.contains("path: MyMultiPlatformGame visionOS"),
                      "Should include visionOS source path")

        // All targets should share the same Sources folder
        let sourcesPattern = "path: Sources/MyMultiPlatformGame"
        let occurrences = yamlContent.components(separatedBy: sourcesPattern).count - 1
        XCTAssertEqual(occurrences, 4,
                       "All 4 targets should reference shared Sources folder")

        // GameData lives at the project root, a sibling of Sources, referenced once per target
        let gameDataPattern = "- path: GameData"
        let gameDataOccurrences = yamlContent.components(separatedBy: gameDataPattern).count - 1
        XCTAssertEqual(gameDataOccurrences, 4,
                       "All 4 targets should reference the root-level GameData folder")
    }

    func testMultiPlatformWithTeamID() throws {
        // Given: Multi-platform settings with team ID
        let settings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2),
            teamID: "ABC123XYZ"
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: Team ID should be present for all targets
        let teamIDPattern = "DEVELOPMENT_TEAM: ABC123XYZ"
        let occurrences = yamlContent.components(separatedBy: teamIDPattern).count - 1
        XCTAssertGreaterThanOrEqual(occurrences, 4,
                                    "Team ID should be set for all targets")
    }

    func testMultiPlatformBundleIdentifiers() throws {
        // Given: Multi-platform settings
        let bundleID = "com.company.mygame"
        let settings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: bundleID,
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: Bundle identifier should be consistent across non-AR targets
        XCTAssertTrue(yamlContent.contains("PRODUCT_BUNDLE_IDENTIFIER: \(bundleID)"),
                      "Should set bundle identifier for regular targets")

        // iOS AR should have .ar suffix
        XCTAssertTrue(yamlContent.contains("PRODUCT_BUNDLE_IDENTIFIER: \(bundleID).ar"),
                      "iOS AR target should have .ar suffix")
    }

    func testMultiPlatformDependenciesConfiguration() throws {
        // Given: Multi-platform settings
        let settings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2)
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: Each target should have appropriate product dependencies
        let lines = yamlContent.components(separatedBy: "\n")
        var inMacOSTarget = false
        var inIOSTarget = false
        var inIOSARTarget = false
        var inVisionOSTarget = false
        var foundIOSARAR = false
        var foundVisionAR = false
        var foundVisionXR = false
        var foundMacOSEngine = false
        var foundIOSEngine = false
        var foundMacOSShaderSupport = false
        var foundIOSShaderSupport = false

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            if line.contains("MyGame macOS:") {
                inMacOSTarget = true
                inIOSTarget = false
                inIOSARTarget = false
                inVisionOSTarget = false
            } else if line.contains("MyGame iOS AR:") {
                inMacOSTarget = false
                inIOSTarget = false
                inIOSARTarget = true
                inVisionOSTarget = false
            } else if line.contains("MyGame iOS:") {
                inMacOSTarget = false
                inIOSTarget = true
                inIOSARTarget = false
                inVisionOSTarget = false
            } else if line.contains("MyGame visionOS:") {
                inMacOSTarget = false
                inIOSTarget = false
                inIOSARTarget = false
                inVisionOSTarget = true
            }

            // Check that dependencies appear in the right sections
            if trimmedLine == "- package: UntoldEngine" {
                XCTAssertTrue(inMacOSTarget || inIOSTarget || inIOSARTarget || inVisionOSTarget,
                              "UntoldEngine package references should be inside target dependency sections")
            }
            if trimmedLine == "product: UntoldEngine" {
                XCTAssertTrue(inMacOSTarget || inIOSTarget,
                              "UntoldEngine product should only be in macOS or iOS targets")
                if inMacOSTarget { foundMacOSEngine = true }
                if inIOSTarget { foundIOSEngine = true }
            }
            if trimmedLine == "product: UntoldEngineShaderSupport" {
                XCTAssertTrue(inMacOSTarget || inIOSTarget,
                              "UntoldEngineShaderSupport product should only be in base macOS or iOS targets")
                if inMacOSTarget { foundMacOSShaderSupport = true }
                if inIOSTarget { foundIOSShaderSupport = true }
            }
            if trimmedLine == "product: UntoldEngineAR" {
                XCTAssertTrue(inIOSARTarget || inVisionOSTarget,
                              "UntoldEngineAR product should only be in iOS AR or visionOS targets")
                if inIOSARTarget { foundIOSARAR = true }
                if inVisionOSTarget { foundVisionAR = true }
            }
            if trimmedLine == "product: UntoldEngineXR" {
                XCTAssertTrue(inVisionOSTarget, "UntoldEngineXR should only be in visionOS target")
                foundVisionXR = true
            }
        }

        XCTAssertTrue(foundMacOSEngine, "macOS target should include UntoldEngine product")
        XCTAssertTrue(foundIOSEngine, "iOS target should include UntoldEngine product")
        XCTAssertTrue(foundMacOSShaderSupport, "macOS target should include UntoldEngineShaderSupport product")
        XCTAssertTrue(foundIOSShaderSupport, "iOS target should include UntoldEngineShaderSupport product")
        XCTAssertTrue(foundIOSARAR, "iOS AR target should include UntoldEngineAR")
        XCTAssertTrue(foundVisionXR, "visionOS target should include UntoldEngineXR")
        XCTAssertTrue(foundVisionAR, "visionOS target should include UntoldEngineAR")
    }

    func testMultiPlatformOptimizationSettings() throws {
        // Given: Multi-platform settings with specific optimization level
        let settings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2),
            includeDebugInfo: true,
            optimizationLevel: .speed
        )

        // When: Generating XcodeGen YAML spec
        let yamlContent = try XcodeGenProjectSpec.generateYAML(settings: settings)

        // Then: All targets should have the same optimization settings
        let releaseOptPattern = "SWIFT_OPTIMIZATION_LEVEL: -O"
        let debugOptPattern = "SWIFT_OPTIMIZATION_LEVEL: -Onone"
        let debugInfoPattern = "DEBUG_INFORMATION_FORMAT: dwarf-with-dsym"

        XCTAssertTrue(yamlContent.contains(releaseOptPattern),
                      "Should contain speed optimization for release")
        XCTAssertTrue(yamlContent.contains(debugOptPattern),
                      "Should contain no optimization for debug")
        XCTAssertTrue(yamlContent.contains(debugInfoPattern),
                      "Should include debug information")
    }

    func testReleaseConfigurationAlwaysOptimizesRegardlessOfOptimizationLevel() throws {
        // Given: settings that pass the historical default, optimizationLevel: .none, which
        // used to leak into the Release configuration and ship an unoptimized "Release" build.
        let singlePlatformSettings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2),
            optimizationLevel: .none
        )
        let multiPlatformSettings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2),
            optimizationLevel: .none
        )

        // When: Generating XcodeGen YAML specs
        let singlePlatformYAML = try XcodeGenProjectSpec.generateYAML(settings: singlePlatformSettings)
        let multiPlatformYAML = try XcodeGenProjectSpec.generateYAML(settings: multiPlatformSettings)

        // Then: every wholemodule (Release) block must compile at -O, never -Onone, no matter
        // how many targets the multi-platform template generates.
        let pattern = try NSRegularExpression(
            pattern: "SWIFT_COMPILATION_MODE: wholemodule\\s*\\n\\s*SWIFT_OPTIMIZATION_LEVEL: (\\S+)"
        )
        for yamlContent in [singlePlatformYAML, multiPlatformYAML] {
            let matches = pattern.matches(
                in: yamlContent, range: NSRange(yamlContent.startIndex..., in: yamlContent)
            )
            XCTAssertFalse(matches.isEmpty, "Expected at least one Release (wholemodule) block")
            for match in matches {
                let range = try XCTUnwrap(Range(match.range(at: 1), in: yamlContent))
                XCTAssertEqual(yamlContent[range], "-O",
                               "Release must build at -O even when optimizationLevel: .none was passed")
            }
        }
    }

    func testMultiPlatformTemplateDoesNotIncludeStandardSinglePlatformFiles() {
        // Given: Multi-platform build settings
        let settings = BuildSettings(
            projectName: "MyGame",
            bundleIdentifier: "com.test.game",
            outputPath: tempDirectory,
            target: .multi(macOS: .v14, iOS: .v17, visionOS: .v2)
        )

        // When: Getting template files
        let templateFiles = BuildTemplates.getTemplateFiles(for: settings.target)

        // Then: Should NOT include single-platform file paths
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/AppDelegate.swift"],
                     "Should not have single-platform AppDelegate path")
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/GameViewController.swift"],
                     "Should not have single-platform GameViewController path")
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/Info.plist"],
                     "Should not have single-platform Info.plist path")
        XCTAssertNil(templateFiles["Sources/{{PROJECT_NAME}}/Base.lproj/Main.storyboard"],
                     "Should not have single-platform storyboard path")

        // Should have README (common to all)
        XCTAssertNotNil(templateFiles["README.md"],
                        "Should include README.md")
    }

    func testSinglePlatformTemplatesDoNotIncludeMultiPlatformStructure() {
        // Given: Single platform targets
        let macOSSettings = BuildSettings(
            projectName: "MacGame",
            bundleIdentifier: "com.test.mac",
            outputPath: tempDirectory,
            target: .macOS(deployment: .v14)
        )

        let iOSSettings = BuildSettings(
            projectName: "iOSGame",
            bundleIdentifier: "com.test.ios",
            outputPath: tempDirectory,
            target: .iOS(deployment: .v17)
        )

        let visionSettings = BuildSettings(
            projectName: "VisionGame",
            bundleIdentifier: "com.test.vision",
            outputPath: tempDirectory,
            target: .visionOS(deployment: .v2)
        )

        // When: Getting template files for each
        let macOSTemplates = BuildTemplates.getTemplateFiles(for: macOSSettings.target)
        let iOSTemplates = BuildTemplates.getTemplateFiles(for: iOSSettings.target)
        let visionTemplates = BuildTemplates.getTemplateFiles(for: visionSettings.target)

        // Then: None should have platform-specific folder structure
        for templates in [macOSTemplates, iOSTemplates, visionTemplates] {
            XCTAssertNil(templates["{{PROJECT_NAME}} macOS/AppDelegate.swift"],
                         "Single-platform should not have multi-platform folder structure")
            XCTAssertNil(templates["{{PROJECT_NAME}} iOS/AppDelegate.swift"],
                         "Single-platform should not have multi-platform folder structure")
            XCTAssertNil(templates["{{PROJECT_NAME}} visionOS/{{PROJECT_NAME}}App.swift"],
                         "Single-platform should not have multi-platform folder structure")
        }
    }

    // MARK: - Project Layout Conversion

    func testConvertingToRootLevelGameDataSinglePlatform() throws {
        let projectName = "MyGame"
        let settings = BuildSettings(
            projectName: projectName, bundleIdentifier: "com.test.game", outputPath: tempDirectory,
            target: .macOS(deployment: .v15)
        )
        let currentYAML = try XcodeGenProjectSpec.generateYAML(settings: settings)
        // What the pre-root-level generator produced: GameData nested under
        // Sources/<Project>/, with the plain "Sources" entry excluding it.
        let legacyYAML = currentYAML.replacingOccurrences(
            of: "      - path: Sources\n      - path: GameData\n        type: folder\n        buildPhase: resources",
            with: "      - path: Sources\n        excludes:\n          - \"\(projectName)/GameData\"\n      - path: Sources/\(projectName)/GameData\n        type: folder\n        buildPhase: resources"
        )
        XCTAssertNotEqual(legacyYAML, currentYAML, "the legacy fixture should actually differ from current output")

        let converted = XcodeGenProjectSpec.convertingToRootLevelGameData(inYAML: legacyYAML, projectName: projectName)
        XCTAssertEqual(converted, currentYAML, "converting the legacy spec should match what a fresh project gets today")
    }

    func testConvertingToRootLevelGameDataMultiPlatform() throws {
        let projectName = "MyMultiGame"
        let settings = BuildSettings(
            projectName: projectName, bundleIdentifier: "com.test.game", outputPath: tempDirectory,
            target: .multi(macOS: .v15, iOS: .v17, visionOS: .v2)
        )
        let currentYAML = try XcodeGenProjectSpec.generateYAML(settings: settings)

        let legacyYAML = currentYAML.replacingOccurrences(
            of: "- path: GameData\n        type: folder\n        buildPhase: resources",
            with: "- path: Sources/\(projectName)/GameData\n        type: folder\n        buildPhase: resources"
        )
        XCTAssertNotEqual(legacyYAML, currentYAML, "the legacy fixture should actually differ from current output")

        let converted = XcodeGenProjectSpec.convertingToRootLevelGameData(inYAML: legacyYAML, projectName: projectName)
        XCTAssertEqual(converted, currentYAML, "converting the legacy spec should match what a fresh project gets today")
    }

    func testConvertingToRootLevelGameDataIsANoOpWhenAlreadyConverted() throws {
        let settings = BuildSettings(
            projectName: "MyGame", bundleIdentifier: "com.test.game", outputPath: tempDirectory,
            target: .macOS(deployment: .v15)
        )
        let yaml = try XcodeGenProjectSpec.generateYAML(settings: settings)
        XCTAssertEqual(XcodeGenProjectSpec.convertingToRootLevelGameData(inYAML: yaml, projectName: "MyGame"), yaml)
    }

    /// Builds a legacy-layout project on disk: GameData nested under
    /// Sources/<Project>/GameData with one scene file in it, and a legacy-shaped
    /// project.yml (reconstructed the same way the YAML-only tests above do).
    private func makeLegacyProject(named projectName: String) throws -> URL {
        let projectDir = tempDirectory.appendingPathComponent(projectName)
        let gameDataDir = projectDir.appendingPathComponent("Sources").appendingPathComponent(projectName).appendingPathComponent("GameData")
        let scenesDir = gameDataDir.appendingPathComponent("Scenes")
        try FileManager.default.createDirectory(at: scenesDir, withIntermediateDirectories: true)
        try Data("fake scene".utf8).write(to: scenesDir.appendingPathComponent("Test.untoldscene"))

        let settings = BuildSettings(
            projectName: projectName, bundleIdentifier: "com.test.game", outputPath: tempDirectory,
            target: .macOS(deployment: .v15)
        )
        let currentYAML = try XcodeGenProjectSpec.generateYAML(settings: settings)
        let legacyYAML = currentYAML.replacingOccurrences(
            of: "      - path: Sources\n      - path: GameData\n        type: folder\n        buildPhase: resources",
            with: "      - path: Sources\n        excludes:\n          - \"\(projectName)/GameData\"\n      - path: Sources/\(projectName)/GameData\n        type: folder\n        buildPhase: resources"
        )
        try legacyYAML.write(to: projectDir.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)

        return projectDir
    }

    func testConvertProjectLayoutMovesGameDataAndCreatesResourcesAndDocs() throws {
        let projectDir = try makeLegacyProject(named: "LegacyGame")

        let result = try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "LegacyGame")

        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: projectDir.appendingPathComponent("Sources/LegacyGame/GameData").path),
                       "the legacy GameData location should no longer exist")
        let rootGameData = projectDir.appendingPathComponent("GameData")
        XCTAssertTrue(fm.fileExists(atPath: rootGameData.appendingPathComponent("Scenes/Test.untoldscene").path),
                      "the moved GameData should keep its contents")
        XCTAssertTrue(fm.fileExists(atPath: projectDir.appendingPathComponent("Resources").path))
        XCTAssertTrue(fm.fileExists(atPath: projectDir.appendingPathComponent("Docs").path))
        XCTAssertTrue(fm.fileExists(atPath: projectDir.appendingPathComponent(".gitignore").path))
        XCTAssertEqual(result.projectRoot, projectDir)
        XCTAssertFalse(result.log.isEmpty)
    }

    func testConvertProjectLayoutRewritesProjectYML() throws {
        let projectDir = try makeLegacyProject(named: "LegacyGame2")

        try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "LegacyGame2")

        let rewritten = try String(contentsOf: projectDir.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(rewritten.contains("- path: GameData"))
        XCTAssertFalse(rewritten.contains("Sources/LegacyGame2/GameData"))
    }

    func testConvertProjectLayoutThrowsWhenAlreadyOnRootLevelLayout() throws {
        let projectDir = tempDirectory.appendingPathComponent("AlreadyConverted")
        try FileManager.default.createDirectory(at: projectDir.appendingPathComponent("GameData"), withIntermediateDirectories: true)

        XCTAssertThrowsError(try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "AlreadyConverted")) { error in
            guard case let BuildError.invalidProjectStructure(message) = error else {
                return XCTFail("expected invalidProjectStructure, got \(error)")
            }
            XCTAssertTrue(message.contains("already"))
        }
    }

    func testConvertProjectLayoutThrowsWhenLegacyGameDataIsMissing() throws {
        let projectDir = tempDirectory.appendingPathComponent("NoGameDataYet")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        XCTAssertThrowsError(try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "NoGameDataYet")) { error in
            guard case BuildError.invalidProjectStructure = error else {
                return XCTFail("expected invalidProjectStructure, got \(error)")
            }
        }
    }

    func testConvertProjectLayoutThrowsWhenProjectDoesNotExist() throws {
        let projectDir = tempDirectory.appendingPathComponent("NeverCreated")

        XCTAssertThrowsError(try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "NeverCreated")) { error in
            guard case BuildError.projectNotFound = error else {
                return XCTFail("expected projectNotFound, got \(error)")
            }
        }
    }

    func testConvertProjectLayoutVerifiesPackSourceAssetStillResolves() throws {
        let projectDir = try makeLegacyProject(named: "LegacyGameWithPack")
        let modelDir = projectDir
            .appendingPathComponent("Sources").appendingPathComponent("LegacyGameWithPack")
            .appendingPathComponent("GameData").appendingPathComponent("Models").appendingPathComponent("Tower")
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        // Today's convention: the source sits beside the pack, referenced as a bare filename.
        try Data("fake blend".utf8).write(to: modelDir.appendingPathComponent("Tower.blend"))
        let packJSON = """
        {"formatVersion": 1, "sourceAsset": "Tower.blend", "models": [
          {"displayName": "Tower", "path": "Tower.untold", "transform": [[1,0,0,0],[0,1,0,0],[0,0,1,0],[0,0,0,1]]}
        ]}
        """
        try Data(packJSON.utf8).write(to: modelDir.appendingPathComponent("Tower.untoldpack"))

        let result = try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "LegacyGameWithPack")

        // The pack and its source moved together with the rest of GameData, so
        // sourceAsset -- relative to the pack's own folder -- still resolves with no
        // rewrite needed.
        let movedPack = projectDir
            .appendingPathComponent("GameData").appendingPathComponent("Models").appendingPathComponent("Tower")
            .appendingPathComponent("Tower.untoldpack")
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedPack.path))
        XCTAssertTrue(result.log.contains { $0.contains("1 pack manifest(s) checked") })
    }

    func testConvertProjectLayoutWarnsInsteadOfClaimingSuccessOnAHandEditedProjectYML() throws {
        let projectDir = try makeLegacyProject(named: "LegacyGameHandEdited")

        // A project.yml that still points at the legacy GameData path, but not in the exact
        // shape the generator produces (e.g. single quotes instead of double) -- the textual
        // rewrite won't recognize this, and should say so rather than reporting the project
        // as already on the root-level layout.
        let projectYMLPath = projectDir.appendingPathComponent("project.yml")
        let handEditedYAML = """
        name: LegacyGameHandEdited
        targets:
          LegacyGameHandEdited:
            sources:
              - path: 'Sources/LegacyGameHandEdited/GameData'
                type: folder
        """
        try handEditedYAML.write(to: projectYMLPath, atomically: true, encoding: .utf8)

        let result = try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "LegacyGameHandEdited")

        XCTAssertFalse(result.log.contains { $0.contains("already matched the root-level layout") },
                       "should not claim success when project.yml still references the legacy path")
        XCTAssertTrue(result.log.contains { $0.contains("hand-edited project.yml?") },
                      "should warn that project.yml needs manual attention")
    }

    func testConvertProjectLayoutRollsBackGameDataMoveOnFailure() throws {
        let projectDir = try makeLegacyProject(named: "LegacyGameRollback")

        // Make project.yml immutable so the rewrite step fails after GameData has already
        // been moved to the root. Without a rollback, this would leave the project
        // half-converted: GameData at the root, but project.yml still pointing at the legacy
        // Sources/<Project>/GameData path.
        let projectYMLPath = projectDir.appendingPathComponent("project.yml")
        #if canImport(Darwin)
            chflags(projectYMLPath.path, UInt32(UF_IMMUTABLE))
            defer { chflags(projectYMLPath.path, 0) }
        #endif

        XCTAssertThrowsError(try buildSystem.convertProjectLayout(projectRoot: projectDir, projectName: "LegacyGameRollback"))

        let fm = FileManager.default
        XCTAssertTrue(
            fm.fileExists(atPath: projectDir.appendingPathComponent("Sources/LegacyGameRollback/GameData/Scenes/Test.untoldscene").path),
            "GameData should move back to the legacy location after the failure"
        )
        XCTAssertFalse(
            fm.fileExists(atPath: projectDir.appendingPathComponent("GameData").path),
            "GameData should not be left at the root-level location after a rolled-back conversion"
        )
    }
}
