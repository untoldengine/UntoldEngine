# Using Text Rendering in Untold Engine

Text is rendered from a signed-distance-field (SDF) glyph atlas baked offline from a font, then drawn as an `EntityID`-keyed `Text` component — a text entity behaves like any other entity (transform, parenting, scene-graph placement) and can be placed as a 3D world-space label or a fixed-position screen-space HUD element.

v1 scope: static/dynamic Latin-text labels. Not supported yet: full internationalization/complex script shaping, rich-text markup, animated text effects, or multi-line wrapping.

---

## Baking a Font

Text rendering needs a baked SDF atlas before any entity can display it. Bake one with the `untoldengine` CLI:

```bash
untoldengine font-bake --font Fonts/Inter-Regular.ttf --output GameData/Fonts
```

This writes `<name>.utex` (the SDF atlas, a single-channel 16-bit texture) and `<name>.fontmetrics.json` (glyph metrics) into `--output`, using the font's sanitized family name unless `--name` is given. The default charset is printable ASCII (`0x20`–`0x7E`). Useful options:

```bash
untoldengine font-bake --font Fonts/Inter-Regular.ttf --output GameData/Fonts \
  --name Inter --point-size 64 --spread 8 --charset "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
```

| Option | Default | Meaning |
|---|---|---|
| `--point-size` | 48 | Point size the font is rasterized at before computing the SDF. Only affects glyph detail/precision, not runtime display size. |
| `--spread` | 8 | Signed-distance spread, in output atlas pixels. |
| `--supersample` | 4 | Oversampling factor used while computing the distance field. |
| `--cell-size` | auto | Square atlas cell edge in pixels; auto-sized to the largest glyph if omitted. |
| `--charset` | ASCII printable | Characters to bake, in the order they're written to the atlas. |

Like other engine assets, baked fonts resolve from `GameData/Fonts/` (or any `assetBasePath`-relative location) by filename, without an extension.

---

## Creating a Text Entity

```swift
let label = createEntity()
setEntityText(entityId: label, text: "Hello", fontAsset: "Inter")
translateTo(entityId: label, position: simd_float3(0, 1.5, 0))
```

`setEntityText` attaches the `Text` component, resolves `fontAsset` the same way other assets resolve (an explicit extension, or the engine's standard search paths), and loads the atlas + metrics via a process-wide cache — multiple entities sharing a font only pay the texture upload and JSON decode once.

```swift
public func setEntityText(
    entityId: EntityID,
    text: String,
    fontAsset: String,
    withExtension: String? = nil,
    color: simd_float4 = .init(1, 1, 1, 1),
    size: Float = 1.0
)
```

`size` is scaled relative to the font's baked `pointSize`: `scale = size / pointSize`. The default `size = 1.0` renders roughly one world-unit tall — a sane default for a 3D-placed label; raise it for a bigger label, or match it to `pointSize` for 1:1 "world unit per baked point."

### Updating and Reading

```swift
updateEntityText(entityId: label, text: "Updated")
updateTextColor(entityId: label, color: simd_float4(1, 0, 0, 1))
updateTextSize(entityId: label, size: 2.0)

let current = getEntityText(entityId: label)
```

Each update function is a no-op (with a logged error) if the entity has no `Text` component. Static labels are cheap: the per-glyph GPU buffer is only rebuilt when `text`/`color`/`size`/the font atlas actually change, not every frame.

---

## World-Space vs. Screen-Space Placement

By default a text entity billboards in **world space**: it faces the camera every frame, anchored at the entity's own world-space position (`translateTo`/`setParent` etc. all apply normally), with characters laid out left to right in that billboard plane.

Pin a label to a fixed point on screen instead — a HUD/UI element unaffected by camera movement — with:

```swift
setEntityTextScreenPosition(entityId: label, screenPoint: .topLeft, offset: simd_float2(40, 60))
```

This switches the entity's placement to **screen space** and positions the text at a pixel offset (top-left origin, y-down — the same convention as the engine's `viewPort`) from one of nine standard viewport reference points (`.topLeft`, `.topCenter`, `.topRight`, `.centerLeft`, `.center`, `.centerRight`, `.bottomLeft`, `.bottomCenter`, `.bottomRight`). Anchoring keeps placement resolution/aspect-independent: a label pinned to `.bottomRight` stays inset from that corner by the same proportion on any screen size, where a raw absolute pixel position would land in a very different relative spot on a phone vs. a Mac window. Screen-space text ignores the entity's world transform and needs no active camera at all.

```swift
public func setEntityTextScreenPosition(
    entityId: EntityID, screenPoint: ScreenPoint = .topLeft, offset: simd_float2 = .zero, localPoint: ScreenPoint = .center
)
```

### screenPoint and localPoint

`screenPoint` says where on the *viewport* the reference point is; `localPoint` says which point *of the label's own bounding box* (total advance width x font ascent+descent) lands on that reference point — the two are independent. (Other engines call this same two-part model "anchor + pivot" (Unity) or "anchor + alignment" (Unreal) — we use more literal names here since those terms also collide confusingly with Apple's own `CALayer.anchorPoint`, which actually means what this engine calls `localPoint`.) The default `localPoint: .center` matches Unity's `RectTransform` default pivot, so a label centers on its screen point unless you say otherwise.

Pairing a matching screenPoint+localPoint is the common case — it's what keeps a label flush against whichever point you pinned it to, instead of overflowing past the screen edge. `.center`/`.center` is the default, so it needs no explicit `localPoint`:

```swift
// Truly centered on screen -- localPoint defaults to .center, matching screenPoint.
setEntityTextScreenPosition(entityId: label, screenPoint: .center)

// Flush in the bottom-right corner, 20px inset -- stays fully on screen. localPoint must be
// overridden here since the default (.center) would still center the label on that point.
setEntityTextScreenPosition(entityId: label, screenPoint: .bottomRight, offset: simd_float2(-20, -20), localPoint: .bottomRight)
```

`localPoint` is **not** screen-space-only, unlike `screenPoint`/`offset` — it also applies to world-space billboarded text, shifting the billboard the same way relative to the entity's position. Set it independently with `setTextLocalPoint(entityId:_:)` / `getTextLocalPoint(entityId:)`, which world-space text needs since it never calls `setEntityTextScreenPosition`.

### XR Note

Screen-space placement is **not supported under XR stereo rendering** — there is no single "screen" a pixel position can mean something on once rendering splits per eye, and foveated rendering changes the effective viewport away from a single shared size. Screen-space text entities are silently skipped while stereo rendering is active; world-space text renders normally per eye, the same as any other billboarded overlay in the engine.

---

## Cleanup

`destroyEntity` tears a text entity down like any other entity — the atlas texture reference is released and the cached GPU instance buffer is freed, no extra cleanup call needed.
