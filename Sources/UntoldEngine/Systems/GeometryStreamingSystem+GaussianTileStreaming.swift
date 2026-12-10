//
//  GeometryStreamingSystem+GaussianTileStreaming.swift
//  UntoldEngine
//
//  Load/unload for a tile whose own geometry is a Gaussian splat (`TileComponent.assetKind ==
//  .gaussianSplat`), not a mesh — a separate, deliberately much smaller sibling of
//  `loadTile()`/`GeometryStreamingSystem+TileStreaming.swift`'s mesh path (issue #1450). A
//  Gaussian tile is a single-resolution `.untoldgs` (no OCC sub-mesh streaming, no per-tile
//  LOD/HLOD, no static batching — Gaussian entities don't participate in those mesh-specific
//  mechanisms); its own per-chunk coarse-level/budget system already gives it graceful internal
//  degradation, so this stays close to the plain async-load/apply shape
//  `GeometryStreamingSystem+GaussianStreaming.swift` already uses for tile-attached splat props,
//  adapted to `TileComponent`'s fields instead of `StreamingComponent`'s.
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

extension GeometryStreamingSystem {
    /// The Gaussian-splat counterpart of `loadTile(entityId:)`'s mesh path — same reservation/
    /// state-machine/zombie-guard/retry shape, `setEntityGaussianAsync` instead of
    /// `setEntityMeshAsync`, and none of the OCC/static-batch/LOD-fallback bookkeeping that only
    /// applies to mesh tiles.
    func loadGaussianTile(entityId: EntityID) {
        guard let tileComp = scene.get(component: TileComponent.self, for: entityId),
              tileComp.state == .unloaded
        else { return }
        guard reserveActiveTileLoad(entityId: entityId, fileSizeBytes: tileComp.fileSizeBytes) else { return }

        tileComp.state = .parsing
        tileComp.parseStartTime = CFAbsoluteTimeGetCurrent()
        markLoadingTileEntity(entityId)

        let tileURL = tileComp.tileURL
        let tileId = tileComp.tileId

        Logger.log(
            message: "[TileStreaming] Dispatching Gaussian tile load for '\(tileId)'",
            category: LogCategory.tileStreaming.rawValue
        )

        // Same reasoning as the mesh path: a dedicated child entity so unloadTile's descendant
        // collection always finds the splat's GPU resources to destroy, regardless of whether
        // this tile stub is ever reused for anything else.
        var splatEntityId: EntityID = .invalid
        withWorldMutationGate {
            let id = createEntity()
            setParent(childId: id, parentId: entityId)
            splatEntityId = id
        }
        let capturedSplatEntityId = splatEntityId
        withStateLock { meshEntityToTileEntity[capturedSplatEntityId] = entityId }
        tileComp.meshEntityId = capturedSplatEntityId

        let filename = tileURL.deletingPathExtension().path
        let ext = tileURL.pathExtension

        let task = Task { [weak self] in
            guard let self else { return }
            let asyncLoadStart = CFAbsoluteTimeGetCurrent()
            let success = await performGaussianAsyncLoad(entityId: capturedSplatEntityId, filename: filename, withExtension: ext)
            let asyncLoadMs = (CFAbsoluteTimeGetCurrent() - asyncLoadStart) * 1000.0

            var applyMs: Double = 0
            withWorldMutationGate {
                let applyStart = CFAbsoluteTimeGetCurrent()
                self.completeGaussianTileLoad(entityId: entityId, splatEntityId: capturedSplatEntityId, tileId: tileId, success: success)
                applyMs = (CFAbsoluteTimeGetCurrent() - applyStart) * 1000.0
            }
            recordLoadCompletion(success: success, asyncLoadMs: asyncLoadMs, applyMs: applyMs, wasLODReload: false)
        }

        withWorldMutationGate {
            scene.get(component: TileComponent.self, for: entityId)?.loadTask = task
        }
    }

    /// Applies a completed Gaussian tile load's result. Must be called from within
    /// `withWorldMutationGate`. Mirrors the zombie-state guard in the mesh path's completion
    /// closure (`unloadTile` may have run while the load Task was in flight).
    private func completeGaussianTileLoad(entityId: EntityID, splatEntityId: EntityID, tileId: String, success: Bool) {
        defer { releaseActiveTileLoad(entityId: entityId) }

        guard let tc = scene.get(component: TileComponent.self, for: entityId) else {
            if scene.exists(splatEntityId) {
                destroyEntity(entityId: splatEntityId)
                finalizePendingDestroys()
            }
            withStateLock { _ = meshEntityToTileEntity.removeValue(forKey: splatEntityId) }
            return
        }

        guard tc.state == .parsing else {
            // Cancelled mid-flight (unloadTile ran): discard the result, clean up the child
            // entity, leave the tile unloaded.
            if scene.exists(splatEntityId) {
                destroyEntity(entityId: splatEntityId)
                finalizePendingDestroys()
            }
            withStateLock { _ = meshEntityToTileEntity.removeValue(forKey: splatEntityId) }
            tc.state = .unloaded
            tc.parseStartTime = 0
            tc.meshEntityId = .invalid
            unmarkLoadingTileEntity(entityId)
            unmarkLoadedTileEntity(entityId)
            Logger.log(
                message: "[TileStreaming] Gaussian tile '\(tileId)' cancelled load cleaned up.",
                category: LogCategory.tileStreaming.rawValue
            )
            return
        }

        unmarkLoadingTileEntity(entityId)
        tc.loadTask = nil
        tc.parseStartTime = 0
        tc.meshEntityId = .invalid

        if success {
            tc.failureCount = 0
            tc.state = .parsed
            tc.parsedResidentSince = CFAbsoluteTimeGetCurrent()
            markLoadedTileEntity(entityId)
            Logger.log(message: "[TileStreaming] Gaussian tile '\(tileId)' parsed.", category: LogCategory.tileStreaming.rawValue)
        } else {
            if scene.exists(splatEntityId) {
                destroyEntity(entityId: splatEntityId)
                finalizePendingDestroys()
            }
            withStateLock { _ = meshEntityToTileEntity.removeValue(forKey: splatEntityId) }
            tc.failureCount += 1
            tc.lastFailureTime = CFAbsoluteTimeGetCurrent()
            tc.state = .failed
            handleError(.tileStreamingParseFailed, "attempt \(tc.failureCount), retry in \(String(format: "%.0f", tc.retryDelaySeconds))s", tileId)
        }
    }
}
