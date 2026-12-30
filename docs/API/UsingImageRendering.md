# Using Image Rendering in Untold Engine

A 2D image/sprite is rendered from a baked `.utex` texture, drawn as an `EntityID`-keyed `Image` component. Unlike text, this is **screen-space only in v1**: every image entity is a fixed-size quad pinned to the viewport (a HUD element), composited on top of the fully rendered frame — after post-processing (bloom, TAA, tonemap, AA), so a sprite's colors and edges are never touched by those effects.

v1 scope: a single-texture tinted quad. Not supported yet: world-space/3D-placed images, sprite-sheet/atlas batching (the `uvRect` field exists on the component for a future feature, but no baking/packing tooling ships yet), or animated sprites.

---

## Baking a Sprite

Image rendering needs a baked `.utex` texture before any entity can display it. `untoldengine create`/`update` scaffold a dedicated `GameData/Images/` folder for 2D UI sprites, separate from `Textures/` (which holds 3D material textures). Bake one with the `untoldengine` CLI, the same tool used for any other texture:

```bash
untoldengine texbake --input Images/button.png --output Images --slot base_color
```

`--output` is a destination directory, not a file path — this writes `Images/button.utex`, with the filename derived from `--input`. `--slot base_color` selects the ASTC 4×4 sRGB + straight-alpha encoding (the engine's default color-texture slot); omitting `--slot` auto-detects it from the filename. Like other engine assets, baked images resolve from `GameData/` (or any `assetBasePath`-relative location) by filename, without an extension.

Sprite sources are assumed to use **straight (non-premultiplied) alpha** — a premultiplied source will render with darkened edges.

---

## Creating an Image Entity

```swift
let button = createEntity()
setEntityImage(entityId: button, imageAsset: "button", size: simd_float2(128, 48))
```

`setEntityImage` attaches the `Image` component, resolves `imageAsset` the same way other assets resolve (an explicit extension, or the engine's standard search paths), and loads the texture via a process-wide cache — multiple entities sharing an image only pay the texture upload once.

```swift
public func setEntityImage(
    entityId: EntityID,
    imageAsset: String,
    withExtension: String? = nil,
    size: simd_float2 = .init(64, 64),
    tint: simd_float4 = .init(1, 1, 1, 1),
    interactive: Bool = false
)
```

`size` is the quad's pixel width/height. `tint` is a straight-alpha RGBA multiplier applied on top of the sampled texture — use it to recolor a white/grayscale sprite, fade an image, or flash it on interaction.

### Updating and Reading

```swift
updateImageTint(entityId: button, tint: simd_float4(1, 0, 0, 1))
updateImageSize(entityId: button, size: simd_float2(140, 52))

let currentTint = getImageTint(entityId: button)
let currentSize = getImageSize(entityId: button)
```

Each update function is a no-op (with a logged error) if the entity has no `Image` component.

---

## Screen-Space Placement

Every image entity is anchored to a fixed point on screen, the same convention as text's screen-space mode:

```swift
setImageScreenAnchor(entityId: button, anchor: .bottomRight, offset: simd_float2(-20, -20))
```

```swift
public func setImageScreenAnchor(
    entityId: EntityID, anchor: TextScreenAnchor = .topLeft, offset: simd_float2 = .zero
)
```

This anchors the quad's top-left corner at a pixel offset (top-left origin, y-down — the same convention as the engine's `viewPort`) from one of nine standard viewport anchor points (`.topLeft`, `.topCenter`, `.topRight`, `.centerLeft`, `.center`, `.centerRight`, `.bottomLeft`, `.bottomCenter`, `.bottomRight`). Anchoring keeps placement resolution/aspect-independent: an image anchored `.bottomRight` with offset `(-20, -20)` stays 20px from that corner on any screen size.

There's no world-space placement mode for images in v1 — if you need a 3D-placed decal or billboard, this isn't it yet.

### XR Note

Screen-space images are **not supported under XR stereo rendering** — there is no single "screen" a pixel position can mean something on once rendering splits per eye. Image entities are silently skipped while stereo rendering is active.

---

## Hit-Testing

Images don't intercept clicks/taps by default — pass `interactive: true` (or call `setImageInteractive`) to opt an image into being a hit-test target:

```swift
setEntityImage(entityId: button, imageAsset: "button", size: simd_float2(128, 48), interactive: true)
// or, after the fact:
setImageInteractive(entityId: button, true)
```

`hitTestImage(at:)` returns the first interactive image entity whose rect contains a point, or `nil`:

```swift
public func hitTestImage(at point: simd_float2) -> ImageHit?
```

Like the rest of the input system, this is a plain function you poll each frame — there's no callback/delegate. Combine it with your own press-edge tracking the same way 3D picking already works in this engine:

```swift
var wasLeftMousePressed = false

func handleInput() {
    let input = InputSystem.shared
    if input.keyState.leftMousePressed, !wasLeftMousePressed {
        let point = simd_float2(input.mouseX, renderInfo.viewPort.y - input.mouseY)
        if let hit = hitTestImage(at: point) {
            // hit.entityId was clicked
        }
    }
    wasLeftMousePressed = input.keyState.leftMousePressed
}
```

`point` must be in the same top-left-origin, y-down pixel space as `renderInfo.viewPort` and the image rects themselves:
- **macOS**: `InputSystem.shared.mouseX/mouseY` is AppKit's bottom-left-origin, y-up — flip the y axis as shown above.
- **iOS**: `getIOSTouchState().tapX/tapY` is already top-left-origin, y-down — pass it through unchanged.

**No z-order in v1.** Images have no paint-order/z-index concept, so if more than one interactive image's rect contains the point, which one `hitTestImage` returns is unspecified. In practice this only matters for overlapping interactive elements — keep those non-overlapping, or treat it as a future enhancement (same spirit as the deferred sprite-sheet/atlas feature above).

---

## Cleanup

`destroyEntity` tears an image entity down like any other entity — the texture reference is released, no extra cleanup call needed.
