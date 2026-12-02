//
//  GizmoRenderPassTests.swift
//  UntoldEngineTests
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Covers Renderer/GizmoRenderPass.swift: pipeline registration and the render
// extension's bookkeeping. This is the piece that can silently "succeed" with
// no crash and no visible gizmo if the pipeline never actually comes up (e.g. a
// missing shader library, or a host that forgets to call
// `registerGizmoRenderExtension()`), so these tests check the registration
// outcome directly rather than relying on a GPU image diff.

@testable import UntoldEngine
import XCTest

@MainActor
final class GizmoRenderPassTests: XCTestCase {
    private var originalDevice: MTLDevice?
    private var originalLibrary: MTLLibrary?
    private var originalColorPixelFormat: MTLPixelFormat?
    private var originalDepthPixelFormat: MTLPixelFormat?

    override func setUp() {
        super.setUp()
        resetEngineTestState()

        originalDevice = renderInfo.device
        originalLibrary = renderInfo.library
        originalColorPixelFormat = renderInfo.colorPixelFormat
        originalDepthPixelFormat = renderInfo.depthPixelFormat

        guard let device = MTLCreateSystemDefaultDevice() else {
            XCTFail("Metal device is not available.")
            return
        }

        renderInfo.device = device
        renderInfo.colorPixelFormat = .rgba16Float
        renderInfo.depthPixelFormat = .depth32Float

        // The gizmo pipeline's shaders ("vertexGizmoShader"/"fragmentGizmoShader")
        // live in the engine's bundled metallib (resolved via
        // RenderShaderLibraryReference.engine -> renderInfo.library), the same
        // path `UntoldRenderer.create()` uses in a real app. Load it the same way
        // here so pipeline creation has a real chance to succeed in a headless
        // test, rather than mocking it away.
        do {
            renderInfo.library = try device.makeLibraryFromBundle()
        } catch {
            XCTFail("Failed to load the engine metallib: \(error)")
        }
    }

    override func tearDown() {
        renderInfo.device = originalDevice
        renderInfo.library = originalLibrary
        renderInfo.colorPixelFormat = originalColorPixelFormat
        renderInfo.depthPixelFormat = originalDepthPixelFormat
        RenderExtensionRegistry.shared.removeAll()
        // Scoped to the synthetic owner used by
        // test_registerGizmoPipeline_createsAWorkingGizmoPipeline below so that
        // test's unscoped-vs-owned pipeline bookkeeping never leaks into another
        // test that registers `.gizmo` through `GizmoRenderExtension` (owned by
        // "untold.gizmo") — PipelineManager treats those as two different owners.
        PipelineManager.shared.removePipelines(ownerID: directPipelineRegistrationOwnerID)
        super.tearDown()
    }

    private let directPipelineRegistrationOwnerID = "test.gizmo.directRegistration"

    func test_GizmoRenderExtension_hasStableId() {
        XCTAssertEqual(GizmoRenderExtension.shared.id, "untold.gizmo")
    }

    /// The single most valuable test here: proves the `.gizmo` pipeline actually
    /// comes up successfully given the same renderInfo state a real app has by the
    /// time it registers render extensions. A regression here (e.g. a shader
    /// rename, a vertex-descriptor mismatch) would otherwise silently leave
    /// `renderPipelinesByType[.gizmo]` either missing or `.success == false`, and
    /// nothing would crash — the gizmo would just never draw.
    func test_registerGizmoPipeline_createsAWorkingGizmoPipeline() {
        // Scoped under a synthetic owner id (rather than calling
        // `registerGizmoPipeline` completely unscoped) so the pipeline this test
        // creates can be cleanly removed in tearDown and never conflicts with
        // `GizmoRenderExtension`'s own, separately-owned registration in another test.
        PipelineManager.shared.registerPipelines(ownerID: directPipelineRegistrationOwnerID) { registry in
            registerGizmoPipeline(registry)
        }

        let pipeline = PipelineManager.shared.renderPipelinesByType[.gizmo]
        XCTAssertNotNil(pipeline, "Expected a .gizmo pipeline to be registered")
        XCTAssertEqual(pipeline?.success, true, "Expected the .gizmo pipeline to report success")
        XCTAssertNotNil(pipeline?.pipelineState)
    }

    func test_registerGizmoRenderExtension_returnsRegistered() {
        XCTAssertEqual(registerGizmoRenderExtension(), .registered)

        // Re-registering the same shared instance is the hot-swap path (same id),
        // which RenderExtensionRegistry treats as a `.replaced`-style re-registration
        // rather than a conflict, so calling this more than once across the test
        // suite (or across app restarts) is safe.
        XCTAssertEqual(registerGizmoRenderExtension(), .registered)

        let pipeline = PipelineManager.shared.renderPipelinesByType[.gizmo]
        XCTAssertEqual(pipeline?.success, true)

        RenderExtensionRegistry.shared.unregister(id: GizmoRenderExtension.shared.id)
    }

    /// `GizmoRenderExtension.buildGraph` must register its "untold.gizmo" pass
    /// exactly once per call. `RenderGraphBuilder` flags a second `addPass` call
    /// for the same id, issued while the same extension id is the current
    /// registrant, as a conflict — so a clean (empty) conflict/error report after
    /// one `buildGraph` call proves it isn't double-adding the pass. This checks
    /// the bookkeeping only; it does not execute any GPU draw calls.
    func test_GizmoRenderExtension_buildGraph_addsAPassOnlyOnce() {
        var builder = RenderGraphBuilder()
        let context = RenderGraphBuildContext(
            viewport: SIMD2<Int>(640, 480),
            immersionStyle: .none,
            currentEye: 0
        )

        builder.beginExtensionRegistration(id: GizmoRenderExtension.shared.id)
        GizmoRenderExtension.shared.buildGraph(&builder, context: context)
        let report = builder.endExtensionRegistration()

        XCTAssertTrue(report.conflicts.isEmpty, "buildGraph should not register a conflicting/duplicate pass")
        XCTAssertTrue(report.validationErrors.isEmpty)
    }
}
