//
//  InstallCommand.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import ArgumentParser
import Foundation

struct InstallCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install optional add-ons into an Untold Engine project",
        subcommands: [ClaudeSkillsCommand.self]
    )

    // MARK: - Claude Skills

    struct ClaudeSkillsCommand: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "claude-skills",
            abstract: "Download and install the Untold Engine Skills kit (Claude Code skills) into this project",
            discussion: """
            Downloads the latest release of https://github.com/untoldengine/UntoldEngineSkills
            and installs it into the current project: the kit's skills/ folder is copied into
            .claude/skills/, and CLAUDE.untoldengine.md is written as CLAUDE.md if the project
            doesn't already have one (an existing CLAUDE.md is never overwritten -- merge the
            kit's content in by hand in that case, see the kit's own INSTALL.md).

            Run this from your project root (the folder containing Package.swift), or pass
            --output to target a different project directory.

            Examples:
              cd MyGame
              untoldengine install claude-skills

              untoldengine install claude-skills --output ~/Projects/MyGame
            """
        )

        @Option(name: .long, help: "Path to the project root (default: current directory)")
        var output: String?

        func run() async throws {
            let projectDir = output.map(resolvePath) ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

            printInfo("Installing Untold Engine Skills kit into: \(projectDir.path)")
            print("")

            let count = try await SkillsInstaller().install(into: projectDir)
            printSuccess("Installed \(count) Claude Code skill\(count == 1 ? "" : "s") into .claude/skills")
            printInfo("Restart Claude Code in this project directory to start using them.")
        }
    }
}
