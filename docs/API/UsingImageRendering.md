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

Every image entity is pinned to a fixed point on screen, the same convention as text's screen-space mode:

```swift
// localPoint defaults to .center, matching this screenPoint -- truly centered, no override needed.
setImageScreenPoint(entityId: button, screenPoint: .center)
```

```swift
public func setImageScreenPoint(
    entityId: EntityID, screenPoint: ScreenPoint = .topLeft, offset: simd_float2 = .zero, localPoint: ScreenPoint = .center
)
```

`screenPoint` is a reference point on the viewport (top-left origin, y-down — the same convention as the engine's `viewPort`), one of nine standard points (`.topLeft`, `.topCenter`, `.topRight`, `.centerLeft`, `.center`, `.centerRight`, `.bottomLeft`, `.bottomCenter`, `.bottomRight`). `localPoint` is which point *of the image's own rect* lands on that reference — independent of `screenPoint`, defaulting to `.center` (matching Unity's `RectTransform` default pivot; other engines call this pairing "anchor + pivot" or "anchor + alignment", but we use literal names since "anchor" collides confusingly with Apple's own `CALayer.anchorPoint`, which actually means `localPoint`). Pairing a matching screenPoint+localPoint is the common case: `.center`/`.center` (the default) truly centers the image; `.bottomRight`/`.bottomRight` (with an inset `offset`) keeps it flush in that corner instead of centering on that inset point. Change localPoint alone with `setImageLocalPoint(entityId:_:)` / `getImageLocalPoint(entityId:)`. `hitTestImage`/buttons automatically respect it, since they read the same resolved rect the render pass draws.

Anchoring keeps placement resolution/aspect-independent: an image pinned to `.bottomRight` with offset `(-20, -20)` and `localPoint: .bottomRight` stays 20px from that corner on any screen size — the `localPoint` override is necessary here since the default `.center` would otherwise center the image on that inset point instead.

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

Like the rest of the input system, this is a plain function you poll each frame — there's no callback/delegate. The no-argument form reads the current pointer position for you:

```swift
var wasLeftMousePressed = false

func handleInput() {
    let input = InputSystem.shared
    if input.keyState.leftMousePressed, !wasLeftMousePressed {
        if let hit = hitTestImage() {
            // hit.entityId was clicked
        }
    }
    wasLeftMousePressed = input.keyState.leftMousePressed
}
```

If you already have a point in some other space (e.g. testing, or a custom cursor), pass it explicitly with `hitTestImage(at:)` instead — but it must already be in the same top-left-origin, y-down pixel space as `renderInfo.viewPort` and the image rects themselves. `currentScreenPointerPosition()` is what the no-argument form calls internally, and handles this for you:
- **macOS**: `InputSystem.shared.mouseX/mouseY` is AppKit's bottom-left-origin, y-up — flipped.
- **iOS**: `getIOSTouchState().touchX/touchY` — the continuous touch-down position (see `docs/API/UsingInputSystem.md`'s iOS section), not the one-shot tap pulse — is already top-left-origin, y-down, and passed through unchanged.

**No z-order in v1.** Images have no paint-order/z-index concept, so if more than one interactive image's rect contains the point, which one `hitTestImage` returns is unspecified. In practice this only matters for overlapping interactive elements — keep those non-overlapping, or treat it as a future enhancement (same spirit as the deferred sprite-sheet/atlas feature above).

---

## Buttons

A button is an interactive image with per-state tint feedback. `setEntityButton` is a thin convenience over `setEntityImage(..., interactive: true)` plus a `Button` component holding the three tints:

```swift
let startButton = createEntity()
setEntityButton(
    entityId: startButton,
    imageAsset: "start_button",
    size: simd_float2(128, 48),
    normalTint: simd_float4(1, 1, 1, 1),
    hoverTint: simd_float4(0.9, 0.9, 0.9, 1),
    pressedTint: simd_float4(0.7, 0.7, 0.7, 1)
)
setImageScreenPoint(entityId: startButton, screenPoint: .center)
```

```swift
public func setEntityButton(
    entityId: EntityID,
    imageAsset: String,
    withExtension: String? = nil,
    size: simd_float2 = .init(128, 48),
    normalTint: simd_float4 = .init(1, 1, 1, 1),
    hoverTint: simd_float4 = .init(1, 1, 1, 1),
    pressedTint: simd_float4 = .init(1, 1, 1, 1)
)
```

All three tints default to opaque white (no visual change) — pass your own to get a hover/press highlight. Change them later with `updateButtonTints(entityId:normalTint:hoverTint:pressedTint:)`.

Poll `updateButtons()` once per frame — it updates every button's tint for you (hover/pressed/normal) and tells you which button is hovered and which was just clicked:

```swift
public func updateButtons() -> ButtonUpdateResult
// struct ButtonUpdateResult { let hoveredEntityId: EntityID?; let clickedEntityId: EntityID? }
```

```swift
func handleInput() {
    let result = updateButtons()

    if let clicked = result.clickedEntityId, clicked == startButton {
        // handle the click
    }
}
```

The zero-argument form reads both the pointer position and pressed state for you via `currentScreenPointerPosition()`/`isScreenPointerPressed()` (`docs/API/UsingInputSystem.md`) — the same call site works unchanged on macOS (mouse) and iOS (touch). If you need to pass a specific point/pressed state instead (testing, a custom cursor, driving it from something other than the screen pointer), use `updateButtons(at:isPressed:)`.

`updateButtons` reuses `hitTestImage` internally, so its "no z-order" limitation carries over to overlapping buttons too.

**Click fires on the press-down edge, not on release.** `clickedEntityId` is set the frame `isPressed` transitions from `false` to `true` while hovering a button — holding the button down doesn't re-fire it, and there's no "drag off before releasing cancels the click" tracking in v1.

**No hover on iOS.** `hoveredEntityId`/`hoverTint` are reachable on macOS, where the mouse can be over a button without a button being pressed. There's no touchscreen equivalent of "near but not touching" — on iOS a button only ever shows `normalTint` or `pressedTint`; design your button art accordingly if you're targeting both platforms.

**Multiple simultaneous touches.** `updateButtons()`/`updateButtons(at:isPressed:)` only ever look at one point — fine for macOS (one mouse), but on iOS a second finger tapping a different button while the first is held elsewhere (e.g. on a joystick, below) has nowhere to register. For that, poll `updateButtonsMultiTouch()` instead:

```swift
public func updateButtonsMultiTouch() -> [ButtonUpdateResult]
```

It reads every currently active pointer via `activeScreenPointers()` (`docs/API/UsingInputSystem.md`) and returns one result per pointer that's hovering/pressing a button — each button's tint is still resolved once per frame from all pointers together (pressed beats hovered beats normal), so one pointer's pass never stomps another's. On macOS this returns the same single-element-or-empty result as the single-pointer form; it only actually differs on iOS with 2+ fingers down.

```swift
func handleInput() {
    for result in updateButtonsMultiTouch() {
        if let clicked = result.clickedEntityId, clicked == startButton {
            // handle the click -- may fire once per simultaneously-tapped button per frame
        }
    }
}
```

**No auto-created label.** A button's caption, if any, is just a separate screen-space `Text` entity (see `docs/API/UsingTextRendering.md`) positioned with the same anchor/offset as the button:

```swift
let label = createEntity()
setEntityText(entityId: label, text: "Start", fontAsset: "Inter")
setEntityTextScreenPosition(entityId: label, screenPoint: .center)
```

---

## Virtual Joystick

A virtual joystick is a draggable "knob" image confined to a radius around a "base" image — mainly useful on iOS, where there's no keyboard for movement input, though nothing in its code is iOS-specific. `setEntityJoystick` creates both images for you: the entity you pass in becomes the interactive base, and a second entity (tracked internally) becomes the non-interactive knob.

```swift
let moveStick = createEntity()
setEntityJoystick(
    entityId: moveStick,
    baseImageAsset: "joystick_base",
    knobImageAsset: "joystick_knob",
    baseSize: simd_float2(120, 120),
    knobSize: simd_float2(56, 56),
    radius: 32,
    deadZone: 0.1
)
setImageScreenPoint(entityId: moveStick, screenPoint: .bottomLeft, offset: simd_float2(24, -24))
```

```swift
public func setEntityJoystick(
    entityId: EntityID,
    baseImageAsset: String,
    knobImageAsset: String,
    withExtension: String? = nil,
    baseSize: simd_float2 = .init(120, 120),
    knobSize: simd_float2 = .init(56, 56),
    radius: Float = 32,
    deadZone: Float = 0.1,
    normalTint: simd_float4 = .init(1, 1, 1, 1),
    activeTint: simd_float4 = .init(1, 1, 1, 1)
)
```

`radius` is the maximum distance, in pixels, the knob can be dragged from the base's center. `deadZone` is a fraction of `radius` (0...1) the knob must move past before the reported direction counts as non-zero, to absorb small/noisy touches near center. `normalTint`/`activeTint` are applied to the knob when idle/being dragged — the joystick's equivalent of a button's tints (no separate hover state here either, same reasoning as buttons on iOS). Only the base is a hit-test target; positioning it uses the same `setImageScreenPoint` anchor+offset API as any other image (typically anchored to a screen corner for a thumb-reachable HUD control).

Poll `updateJoystick()` once per frame — it drags/clamps/snaps-back the knob for you and reports the current direction:

```swift
public func updateJoystick() -> JoystickUpdateResult
// struct JoystickUpdateResult { let activeEntityId: EntityID?; let direction: simd_float2 }
```

```swift
func handleInput() {
    let result = updateJoystick()

    if result.activeEntityId == moveStick {
        var position = getPosition(entityId: player)
        position.x += result.direction.x * moveSpeed * deltaTime
        position.z += result.direction.y * moveSpeed * deltaTime
        translateTo(entityId: player, position: position)
    }
}
```

Like `updateButtons()`, the zero-argument form reads pointer position/pressed state from `currentScreenPointerPosition()`/`isScreenPointerPressed()` and works unchanged on macOS and iOS; use `updateJoystick(at:isPressed:)` to pass your own.

`direction` is scaled so its magnitude is `0...1` at `radius` — `(1, 0)` means "dragged fully right to the edge of the radius," not a unit vector to multiply by your own speed separately (it already is that). It's `.zero` whenever nothing is being dragged, or the drag hasn't cleared `deadZone` yet.

**Only one joystick can be dragged at a time** (one touch/cursor) *with this zero-argument/`at:isPressed:` form*. A drag is captured by whichever joystick's base rect contains the point on the press-down edge — even if you then drag the knob outside the base's rect, it stays captured by that joystick until you release. Every joystick not currently captured keeps snapping its knob back to center with `normalTint`, so releasing always resets visually regardless of which one (if any) was active.

**Multiple simultaneous touches.** On iOS, holding a movement joystick with one thumb while tapping a shoot/action button with another (or dragging two joysticks at once) needs `updateJoystickMultiTouch()` instead:

```swift
public func updateJoystickMultiTouch() -> [JoystickUpdateResult]
```

Same idea as `updateButtonsMultiTouch()`: polls `activeScreenPointers()` and returns one result per currently-dragged joystick. Each pointer can capture at most one joystick and each joystick can be captured by at most one pointer (first pointer to land on an uncaptured base's rect wins) — the same capture rule as the single-pointer form, generalized so it doesn't assume there's only one pointer to begin with. A pointer dragging a joystick doesn't block a different pointer from tapping a button (`updateButtonsMultiTouch()`) or another joystick in the same frame. On macOS this behaves the same as the single-pointer form.

```swift
func handleInput() {
    for result in updateJoystickMultiTouch() where result.activeEntityId == moveStick {
        var position = getPosition(entityId: player)
        position.x += result.direction.x * moveSpeed * deltaTime
        position.z += result.direction.y * moveSpeed * deltaTime
        translateTo(entityId: player, position: position)
    }
}
```

Change tints later with `updateJoystickTints(entityId:normalTint:activeTint:)`; get the internally created knob entity (e.g. to give it a custom label or additional visual effect) with `getJoystickKnobEntityId(entityId:)`.

---

## Cleanup

`destroyEntity` tears an image entity down like any other entity — the texture reference is released, no extra cleanup call needed.

For a joystick specifically, `destroyEntity(entityId:)` on the **base** entity also destroys its knob entity for you — there's no separate cleanup call to remember, even though the knob is a distinct `EntityID` under the hood.
