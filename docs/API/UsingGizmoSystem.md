# Using the Gizmo System

The gizmo system gives any app built on UntoldEngine the same translate/rotate/scale manipulator the Untold Editor uses to let a user drag, turn, or resize a selected entity in the 3D viewport. The engine owns gizmo geometry, hit-testing math, drag-to-transform math, *and* rendering — the gizmo draws through its own dedicated render pass (it's intentionally excluded from the normal model/shadow passes so it's never occluded by scene geometry). Your app just needs to opt into that pass once at startup, and turn its platform's input events (mouse, touch, spatial pinch) into world-space rays to feed the gizmo.

## Basic Setup

**Opt into gizmo rendering once, right after creating your renderer** (same timing as any other render extension):

```swift
guard let renderer = UntoldRenderer.create() else { /* ... */ }
registerGizmoRenderExtension()
```

Without this call the gizmo's logic/picking/drag all work, but nothing will ever be visible on screen — this registers the `.gizmo` pipeline and adds its render pass to the graph. It's a no-op draw whenever no gizmo is active, so it's safe to register unconditionally at startup even if the app doesn't always use gizmos.

Then, to show a gizmo: pick the entity to manipulate, set it as `activeEntity`, and create the gizmo:

```swift
activeEntity = selectedEntityId
createGizmo(mode: .translate)
```

`GizmoMode` is `.translate`, `.rotate`, or `.scale`. Call `createGizmo(mode:)` again with a different mode to switch tools, or `removeGizmo()` to tear the current one down (e.g. when the selection is cleared, or when gameplay resumes and the gizmo shouldn't be visible anymore — see "Gizmos and play/edit mode" below).

The gizmo's on-screen size is kept constant automatically (the render pass itself calls `updateGizmoScreenSpaceScale` every frame) — you don't need to call it yourself.

## Troubleshooting: gizmo not visible

`registerGizmoRenderExtension()` can fail (shader/pipeline issues, a conflicting
pipeline owner, etc.) without crashing anything — the gizmo's logic/picking/drag
still work, it just never draws. Walk this path if a gizmo you expect to see isn't
showing up:

- **Check the registration's return value — don't ignore it.**
  ```swift
  if registerGizmoRenderExtension() != .registered {
      Logger.log(message: "⚠️ Failed to register the gizmo render extension — the transform gizmo will not be visible")
  }
  ```
- **Confirm it's actually called on every platform target your app ships.** A
  single shared setup path that only runs on one platform (e.g. macOS but not
  iOS/visionOS) is an easy miss — verify the call site is reached on each target,
  not just the one you tested on.
- **If registration succeeds but the gizmo still never shows, confirm
  `createGizmo(mode:)` is actually being reached.** Setting `activeEntity` alone
  draws nothing — a selection flow gated behind a UI "tool mode" can set
  `activeEntity` while the current tool/mode never calls `createGizmo`. Trace the
  call path from your selection code to the actual `createGizmo` call.

## Picking a gizmo handle

Gizmo handles are tagged with `GizmoComponent`, and the engine's picking system already knows how to raycast against only them. Use `ScenePickOptions(gizmoOnly: true)` (or `isGizmoActive: true` on your normal pick call, which automatically prefers gizmo handles over scene entities unless the user is holding Shift):

```swift
if let hit = pickEntity(rayOrigin: rayOrigin, rayDirection: rayDirection,
                        options: ScenePickOptions(gizmoOnly: true)) {
    // see processGizmoAction below — it records this hit for you
}
```

Check whether a hit entity is actually a gizmo handle (as opposed to a scene entity) with `hitGizmoToolAxis(entityId:)`:

```swift
if hitGizmoToolAxis(entityId: hit.entityId) {
    // let the drag handlers below take over instead of re-selecting
}
```

Call `processGizmoAction(entityId:)` with the hit handle before starting a drag. It does two things: records `activeHitGizmoEntity` (which `beginGizmoDrag` reads to know which handle is being dragged — skipping this call means `beginGizmoDrag` silently fails), and writes the `gizmoHoverMode`/`gizmoHoverAxis` globals, which your own UI can read to drive hover/active highlighting:

```swift
processGizmoAction(entityId: hit.entityId)
let highlightedAxis = gizmoHoverAxis // .x, .y, .z, or .none
```

## Dragging

Feed rays into the drag lifecycle from your platform input code — mouse-down/drag/up, touch-begin/move/end, or a spatial-pinch sequence, whatever your app uses. `beginGizmoDrag` only works after `processGizmoAction(entityId:)` has been called with the hit handle (see "Picking a gizmo handle" above) — it drags whatever handle `processGizmoAction` most recently recorded:

```swift
// On drag start, after processGizmoAction(entityId: hit.entityId):
beginGizmoDrag(ray: GizmoDragRay(origin: rayOrigin, direction: rayDirection))

// On every drag-move event:
queueGizmoDragUpdate(ray: GizmoDragRay(origin: rayOrigin, direction: rayDirection))
// then, once per frame (e.g. from your onUpdate callback):
applyPendingGizmoDragUpdate()

// On drag end:
endGizmoDrag()
```

`queueGizmoDragUpdate`/`applyPendingGizmoDragUpdate` exist so a high-frequency input callback (mouse move, touch move) doesn't have to directly mutate transforms off the simulation's update cadence — queue the latest ray, and let the engine apply it once per frame.

This same ray-based lifecycle drives `.rotate` too: each ray is intersected with the rotation ring's plane, and the angle swept since `beginGizmoDrag` turns the entity about that handle's axis. You don't need a different calling convention for rotate handles — the same `beginGizmoDrag`/`queueGizmoDragUpdate`/`applyPendingGizmoDragUpdate`/`endGizmoDrag` sequence works for translate, rotate, and scale alike.

If more than one entity is selected, populate `gizmoTargets` with all of them before calling `beginGizmoDrag`; the gizmo then moves/rotates/scales every target together, anchored at their combined bounds. With a single selection, just set `activeEntity` as shown above.

**Call `applyPendingGizmoDragUpdate()` from your input-polling callback, not your gameplay-update callback.** If your app has a `setupCallbacks(gameUpdate:handleInput:)`-style split (as the demos do), be aware that the engine only invokes `gameUpdate` while `gameMode == true` — it is skipped entirely while paused/editing. `handleInput`, by contrast, runs every frame regardless of `gameMode`. Since a gizmo is typically only active while `gameMode == false` (see below), putting `applyPendingGizmoDragUpdate()` inside `gameUpdate` means it silently never runs during a drag. Call it from `handleInput` (or wherever your per-frame polling happens unconditionally) instead.

## Optional: snapping

By default the gizmo never snaps. To offer grid/angle snapping, conform to `GizmoSnapProvider` and assign it:

```swift
struct MySnapProvider: GizmoSnapProvider {
    func snapStep(for mode: TransformManipulationMode) -> Float? {
        switch mode {
        case .translate: return 0.25   // snap to quarter-unit grid
        case .rotate: return 15.0      // snap to 15-degree steps
        default: return nil           // no snapping for scale/lightRotate
        }
    }
}

gizmoSnapProvider = MySnapProvider()
```

Returning `nil` (or leaving `gizmoSnapProvider` unset) means no snapping for that mode.

## Optional: local vs. world axes

By default the gizmo's handles are aligned to the world's axes. To let the user toggle to the entity's own local axes:

```swift
gizmoTransformSpace = .local  // or .world
```

## Optional: redirecting a drag away from the entity's transform

Most apps just want the gizmo to move/rotate/scale the target entity's transform, which is the default behavior. If your app has entities whose "position" is really some other property — a spline control point, a light's target, anything exposed through your own component system — you can redirect translate drags to that property instead by conforming to `GizmoHandleOverrideProvider`:

```swift
struct MyHandleOverride: GizmoHandleOverrideProvider {
    func activeOverrideWorldPosition() -> simd_float3? {
        // Return the current world position of whatever you want the gizmo
        // to represent, or nil to fall back to the plain transform-drag path.
        myControlPoint?.worldPosition
    }

    @discardableResult
    func moveOverride(toWorld position: simd_float3) -> Bool {
        guard let point = myControlPoint else { return false }
        point.worldPosition = position
        return true
    }
}

gizmoHandleOverrideProvider = MyHandleOverride()
```

Leave this unset for ordinary entity dragging.

## Gizmos and play/edit mode

The gizmo render pass draws whenever a gizmo is active (`gizmoActive`/`parentEntityIdGizmo != .invalid`), regardless of whatever play/pause state your app's gameplay logic is in — the engine has no opinion on that distinction. If your app has a play-mode/edit-mode split (as the Untold Editor does) and a gizmo was left active when play mode starts, it will keep rendering and keep responding to drags during gameplay unless you explicitly tear it down.

Call `removeGizmo()` and reset `activeEntity = .invalid` at the moment gameplay resumes, so the gizmo disappears cleanly instead of lingering over a running scene:

```swift
if enteringPlayMode {
    removeGizmo()
    activeEntity = .invalid
}
```

## What you don't need to build

- Gizmo rendering: once you call `registerGizmoRenderExtension()` at startup, handles (built from `BasicPrimitives` meshes) draw automatically through their own dedicated pass whenever a gizmo is active, and the pass clears itself cleanly to avoid a stale "ghost" gizmo when none is active. They're excluded from the normal model/shadow passes, static batching, and bounds computation (via `GizmoComponent`/`GizmoHandleComponent`/`GizmoHitProxyComponent`/`GizmoCenterComponent`) so they're never occluded by or confused with scene geometry.
- Picking a gizmo handle apart from the rest of the scene: `ScenePickOptions(gizmoOnly:)` already filters for you on both the CPU and GPU picking backends.
- Cleanup: destroying the gizmo's parent entity (or calling `removeGizmo()`) tears down all its handles through the normal `destroyEntity`/`ComponentRegistry` cleanup path — no manual bookkeeping required.
