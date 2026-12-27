# Using the UntoldEngine CLI

The `untoldengine` CLI tool scaffolds ready-to-run Xcode projects with UntoldEngine pre-configured. Instead of setting up package dependencies and boilerplate by hand, you run one command and get a fully wired project for your target platform.

The install script (`scripts/install-untoldengine-create.sh`) builds the CLI from source and places it in `/usr/local/bin` so it is available globally in your shell.

---

## Requirements

- macOS 14.0 or later
- Xcode 15.0 or later
- Swift 6.0 or later

---

## Installation

Clone the repository and run the install script from the repo root:

```bash
git clone https://github.com/untoldengine/UntoldEngine.git
cd UntoldEngine
./scripts/install-untoldengine-create.sh
```

The script will:

1. Build `untoldengine` in release mode using Swift Package Manager.
2. Copy the binary to `/usr/local/bin` (prompts for admin privileges if needed).
3. Mark it executable.
4. Verify that the tool is reachable on your `PATH`.

If the final verification step warns that `untoldengine` is not found in `PATH`, add `/usr/local/bin` to your shell profile:

```bash
# Add to ~/.zshrc or ~/.bashrc
export PATH="/usr/local/bin:$PATH"
```

Then reload your shell:

```bash
source ~/.zshrc
```

---

## Creating a New Project

Run from the parent directory — the CLI creates the project folder for you:

```bash
cd ~/Downloads
untoldengine create MyGame
```

### Platform Options

| Flag | Target |
|---|---|
| `--platform macos` | macOS (default) |
| `--platform ios` | iOS |
| `--platform ios-ar` | iOS with ARKit |
| `--platform visionos` | visionOS / Apple Vision Pro |
| `--platform multi` | macOS + iOS + visionOS |

```bash
# macOS project (default)
untoldengine create MyGame --platform macos

# iOS project
untoldengine create MyGame --platform ios --bundle-id com.company.mygame

# iOS with ARKit
untoldengine create ARGame --platform ios-ar --bundle-id com.company.argame

# visionOS / Apple Vision Pro
untoldengine create VisionGame --platform visionos

# Multi-platform (macOS, iOS, visionOS) — Team ID required for signing
untoldengine create CrossGame --platform multi --team-id ABCD1234EF
```

### All Options

| Option | Description | Default |
|---|---|---|
| `--platform` | Target platform | `macos` |
| `--bundle-id` | Bundle identifier | — |
| `--output` | Output directory | current directory |
| `--macos-version` | macOS deployment target (`13`, `14`, `15`) | `15` |
| `--ios-version` | iOS deployment target (`16`, `17`, `18`) | `17` |
| `--visionos-version` | visionOS deployment target (`1`, `2`, `26`) | `2` |
| `--team-id` | Apple Developer Team ID | — |
| `--optimization` | Optimization level (`none`, `speed`, `size`) | `none` |
| `--debug / --no-debug` | Include debug information | yes |
| `--with-skills` | Download and install the latest [Untold Engine Skills](https://github.com/untoldengine/UntoldEngineSkills) kit into the new project's `.claude/skills/` | off |

`untoldengine create` always scaffolds an empty `.claude/skills/` folder (so you can drop in Claude Code skills manually later per that kit's `INSTALL.md`); `--with-skills` does that install for you as part of project creation. Either way, `create` also asks interactively — "Do you want to install the Claude Skills to help working with the Untold Engine?" — unless `--with-skills` was already passed, in which case it installs without asking. A download failure (no network, GitHub rate limit) never fails project creation — it falls back to printing the manual install hint.

If you said no at creation time, or are retrofitting an older project, install the kit later with:

```bash
cd MyGame
untoldengine install claude-skills
```

---

## Updating an Existing Project

The `update` command refreshes only the `GameData` folder in an existing project, leaving your custom code untouched:

```bash
untoldengine update MyGame --asset-path ~/GameAssets

# Or point to an absolute project path
untoldengine update ~/Projects/MyGame --asset-path ~/GameAssets
```

---

## Converting an Existing Project

Projects created before `GameData` moved to the project root still have it nested under `Sources/<Project>/GameData`. `convert` moves it to the root, creates empty `Resources/` and `Docs/` folders there, writes a `.gitignore` if the project doesn't have one yet, and rewrites `project.yml` (regenerating the Xcode project):

```bash
untoldengine convert MyGame

# Or point to an absolute project path
untoldengine convert ~/Projects/MyGame
```

It refuses to run if the project is already on the root-level layout, or if `GameData` isn't where the legacy layout expects it. Safe to run more than once — the second run is a no-op error, not a silent overwrite.

---

## Bootstrapping Dependencies

Some optimizations (ASTC texture compression) rely on external tools and
Python packages. Install them once with:

```bash
untoldengine bootstrap
```

This downloads and verifies a pinned `astcenc` into `~/.untoldengine/tools`
and installs the `Pillow`/`lz4` Python packages, so `untoldengine export
--optimize` and `untoldengine texbake` find everything automatically. See
[Optimizations](Optimizations.md) for details.

---

## Exporting Assets

Run the exporter from the game project or any other directory. Input can be a
USD/USDZ asset, a `.blend` file, or a Gaussian `.ply`/`.spz` splat capture:

```bash
untoldengine export \
  --input /path/to/model.usdz \
  --output /path/to/model.untold \
  --convert-orientation \
  --optimize
```

`--optimize` compresses geometry and, if the asset has textures, bakes and
patches them to `.utex` — equivalent to running `--compress-geometry`
followed by `untoldengine texbake --dir` and `--patch-refs`. See
[Optimizations](Optimizations.md) for what each flag does.

Use `--blender /path/to/Blender` when Blender is not installed in its standard
macOS location and is not available on `PATH`.

### Multi-model `.blend` scenes → `.untoldpack`

If the source `.blend` scene contains more than one independent model (more
than one object with no parent among the exported objects), the exporter
writes a `<name>.untoldpack` manifest next to `--output` instead of a single
`.untold` file, plus one `.untold` per model under its own subfolder and one
`Textures/` folder the models share:

```bash
untoldengine export \
  --input warehouse.blend \
  --output warehouse.untold \
  --convert-orientation --optimize
# → warehouse.untoldpack, Shelf/Shelf.untold, Forklift/Forklift.untold, ..., Textures/
```

A model placed more than once (a shelf copied fifty times, a tree planted all
over a site) is written once: every placement in the manifest points at the
same `.untold`, with its own transform. Copies are found by content: the same
geometry, materials and hierarchy, wherever they stand and whatever their
names; meshes with no material all get the same default one, so their copies
count as well. Skinned models and models with morph targets are always written
on their own. Objects that share one mesh datablock in Blender (linked
duplicates) and have no modifiers are also split and extracted once, which is
most of the export time on scenes full of copies.

`--optimize` bakes the shared textures once for the whole pack. Load the result with
`setEntityMeshAsync(entityId:filename:)`, leaving `withExtension` out —
the engine probes for `.untoldpack` then `.untold` automatically, so the same
call works whether the scene exported as one file or a pack, placing each
pack model as a child entity. See [Using the Registration
System](UsingRegistrationSystem.md).

Re-exporting the same `--output` path after the scene's model count changes
(single ↔ multiple) automatically removes the previous run's now-stale
`.untold`/`.untoldpack` output, and any model subfolders a shrunk pack no
longer references, so a caller never picks up a leftover file from an older
export by accident.

**A pack carries no scene-level data.** Scene-authored lights, cameras, and
a `--color-grade-lut` are extracted from the `.blend` scene but have nowhere
to go in a `.untoldpack` — there's no scene-wide slot in the manifest, only
one self-contained `.untold` per model. The exporter prints a console note
when this happens (and the Blender add-on's status bar shows the same
warning). `loadSceneAuthored` (see [Using the Registration
System](UsingRegistrationSystem.md)) only ever resolves a single `.untold`
file, so it has nothing to do for a pack — recreate those lights/cameras by
hand in the scene you build from the pack's models, or keep the source
`.blend` to a single root model if you need them carried automatically.

The export also builds a LOD chain for every model of the pack that is detailed
enough to need one, so a large scene stays drawable from a distance without
hand-made LODs. See [LOD chains for packs](#lod-chains-for-packs); pass
`--no-lods` to leave them out.

### LOD chains for packs

`untoldengine bake-lods` writes simplified copies of a model next to it
(`<name>_LOD1.untold`, `<name>_LOD2.untold`, ...) and, for a pack, records them
in the manifest. The engine loads the levels with the pack and switches each
placement between them by its size on screen (see [Automatic LOD chains for
packs](UsingLODSystem.md#automatic-lod-chains-for-packs)).

`untoldengine export` runs this step for the packs it writes. Use the command
on its own for a pack cooked earlier, or to cook with other settings; it works
from the cooked files, so neither the source asset nor Blender is needed, and
running it again replaces the levels of the run before:

```bash
untoldengine bake-lods --input GameData/Models/site.untoldpack

# Four levels instead of three, and chains for smaller models too
untoldengine bake-lods --input site.untoldpack --ratios 0.5,0.25,0.1,0.02 --min-triangles 500

# The levels of one model, without a pack
untoldengine bake-lods --input Models/tree/tree.untold
```

| Flag | Description |
|---|---|
| `--input <path>` | The `.untoldpack` manifest, or one `.untold` model |
| `--ratios <list>` | Share of the triangles each level aims for, finest first (default `0.5,0.15,0.03`) |
| `--min-triangles <n>` | Models with fewer triangles get no chain (default `2000`) |
| `--pixels-per-triangle <n>` | Screen pixels a triangle of a level covers when the level takes over, on a viewport 1080 pixels high (default `4`); higher values switch to the simpler levels sooner |

A model placed many times is simplified once. A level the simplifier cannot
reduce by a worthwhile amount is left out, and skinned, morphing and
animation-only models keep their full meshes. Vegetation and similar models
made of thousands of small separate pieces are thinned evenly, with the
remaining pieces enlarged so that a canopy keeps its density. A vertex kept from
a groove or a crease that a level has simplified away takes the normal of the
faces around it, so that it does not shade a flat span dark. A part hidden a
short way behind another (a car's headliner under its roof, a door panel behind
its door) is sunk behind the surface in front of it by the level's allowance
before it is simplified, so that the two do not cross at the coarse levels and
the dark part does not show through; what is seen from outside is never moved,
and what is seen through glass stays where it is. The simplifier is
[meshoptimizer](https://github.com/zeux/meshoptimizer).

### Animation-only exports → `.untoldanim`

`--animation` exports clip data only (no mesh geometry) and requires a
`.untoldanim` `--output` path:

```bash
untoldengine export \
  --input running.usdz \
  --output running.untoldanim \
  --convert-orientation --animation
```

`.untoldanim` is a plain `.untold` container under the hood, named distinctly
so it's never mistaken for a mesh — `setEntityMeshAsync` rejects it; load it
with `setEntityAnimations(entityId:filename:name:)` instead, again leaving
`withExtension` out — it probes `.untoldanim` then `.untold`, covering assets
exported before `.untoldanim` existed.

### Gaussian splats → `.untoldgs`

Gaussian `.ply` or `.spz` inputs skip Blender entirely and export straight to
`.untoldgs`:

```bash
# Single tier
untoldengine export --input splats.ply --output splats.untoldgs
untoldengine export --input splats.spz --output splats.untoldgs

# Progressive LOD tiers (splats_lod0.untoldgs, splats_lod1.untoldgs, ...)
untoldengine export --input splats.ply --output splats.untoldgs --lod-levels 4
```

`.spz` support covers legacy gzip versions 2 and 3 only. Newer v4 files (the
NGSP/ZSTD container) are rejected with a clear error rather than a crash —
re-export from the source tool as v2/v3, or convert through `.ply` instead.

### Other export flags

| Flag | Description |
|---|---|
| `--mesh-name <name>` | Export only one mesh from a multi-mesh asset |
| `--file-type <tile\|lod\|hlod\|shared\|animation>` | Untold file type (default `tile`) |
| `--source-orientation <blender-native\|engine-oriented>` | Input orientation |
| `--compress-geometry` | LZ4-compress vertex/index chunks |
| `--assets-dir <path>` | Folder for the textures and per-model folders the result references (default: the `--output` folder) |
| `--include-hidden` | Also export objects hidden in the viewport or disabled in renders |
| `--no-material-bake` | Do not bake procedural materials into textures and values |
| `--material-bake-size <texels>` | Size of a baked material texture (default `1024`) |
| `--material-bake-tile <metres>` | Longest stretch of surface one repeat of a baked texture covers (default `2`) |
| `--no-lods` | Do not build the [LOD chains](#lod-chains-for-packs) of a pack's models |
| `--validate` | Write a companion validation JSON file |
| `--color-grade-lut <path>` | Stage an externally-authored `.cube` 3D LUT and apply it as a post-tonemap creative grade (no Blender render, no conversion) — see [Using Color Management](UsingColorManagement.md) |

Run `untoldengine export --help` for the full, current flag list.

---

### Gaussian splat captures

A Gaussian splat `.ply` or `.spz` exports directly to `.untoldgs` (see [Gaussian Splat
Format](../Architecture/untoldgsFormat.md)); `--lod-levels N` writes progressive tiers.
The `--splat-*` flags cook the capture on the way: register it onto its mesh twin, crop
away floaters and the captured floor, drop near-transparent splats, and choose the
spherical-harmonics degree and chunk size. They apply identically regardless of which
source format was used: a `.ply` is streamed through the cook in windows, a `.spz` is
decoded whole (its container is not streamable), and both feed the same cook and writer.

```bash
untoldengine export --input sofa.ply --output Gaussians/sofa.untoldgs \
  --splat-up-axis z --splat-scale 0.5 --splat-yaw-degrees 90 --splat-translate 0,0.4,0 \
  --splat-crop=-1,0,-1,1,1.2,1 --splat-crop-margin 0.05 --splat-sh-degree 2

untoldengine export --input sofa.spz --output Gaussians/sofa.untoldgs \
  --splat-up-axis z --splat-scale 0.5 --splat-sh-degree 2
```

`--splat-up-axis` names the capture's up axis (`y` is the engine convention and the default,
`z` for scanner and CAD exports, `-y` for the 3DGS training convention); the rotation to
Y-up is applied before scale, yaw and translation, and the whole transform is baked into
every splat and recorded in the file header.
`--splat-min-opacity` (default 0.005) drops near-transparent splats; `--splat-chunk-splats`
sets the chunk size (1024 for objects, 4096 with `--splat-environment` for rooms and
larger). Values that start with a minus sign must use the `--option=value` form. The
command prints how many splats were kept and pruned per reason.

The cook streams the `.ply` in bounded windows, parses and cooks them in parallel, and
writes every tier through a temporary file in the output directory that is renamed into
place when complete — a 10 M-splat degree-3 capture (2.4 GB) cooks in about two seconds
with a peak of about 1.4 GB of memory, where reading the file whole took 35 s and 10 GB. While
it runs the command reports progress on stderr — one line rewritten in place on a terminal
(`read      42 %  overall  15 %`, then `cook`, `chunk`, `coarsen`, `write`, with the tier for a
`--lod-levels` export), a line per phase when stderr is a file — and Ctrl-C cancels it between
windows or chunk batches: the temporary file and any tier already written are removed, so an
interrupted export never leaves a partial `.untoldgs` behind (the command exits with
"Gaussian splat cook cancelled; no file was written").

`--splat-coarse-levels auto|0|1|2` (default `auto`) bakes per-chunk coarse levels into the
file — one or two importance-sorted merged versions of every chunk (a merged splat per 8 and
per 64 fine splats at the default `--splat-coarse-ratio-log2 3,6`), which a runtime can draw in
place of a far or not-yet-loaded chunk. `auto` bakes the levels for tiers of at least 64 chunks
and nothing below (small assets bake byte-identically to a file without the section); `0` never,
`1` and `2` always. The ratios must increase strictly; asked for with `1` or `2` they must lie
within 1…log2 of `--splat-chunk-splats`, under `auto` the writer clamps them to the chunk size;
`4,7` halves the section's size. Two levels at the defaults add about
14 % to the records of a 1024-splat-chunk file. The command prints, per tier, `coarse levels: 2
(128 + 16 per 1024-chunk), 2,812,608 records, 45.0 MB` (or `none`). A runtime that predates the
section ignores it and draws the fine records.

`--splat-max-count N` keeps at most N splats, dropping the least important first (opacity
times the geometric mean of the scales). The runtime refuses to load an entity above its
per-platform cap — 20,000,000 splats on Apple Vision Pro, iPhone, iPad and Apple TV,
40,000,000 on the Mac (`GaussianRuntimeLimits`; a `.untoldgs` splat keeps 16 bytes plus its
harmonics resident) — so a large capture that has to load everywhere is cooked with
`--splat-max-count 20000000`; one that only has to run on a Mac can go up to the Mac figure.
A `.ply`, which keeps about 60 bytes per splat resident, is capped lower: 5,242,880 splats on
the mobile platforms, 16,777,216 on the Mac (`maxWholeBufferSplatsPerEntity`).
What the frame draws is bounded separately by the working-set budget
(`GaussianRuntimeLimits.workingSetSplats`), which fits the visible chunks by quota. Captures
beyond the cap belong to the streamed environment path (part 6 of the series).

### Tile-based splat streaming

A room-or-building-scale capture (a gallery, an apartment) runs badly as one
whole-entity `.untoldgs`: its LOD/overdraw-clamp machinery is built around "one
compact object, approached from outside," not "a space the camera stands
inside of" — and a monolithic file can't be partially evicted from memory
regardless of how much of it the camera can actually see. `--splat-tile-size`
splits the capture into a grid of small `.untoldgs` tiles instead, one file per
cubic cell, plus a `<name>_tiles.json` manifest `GeometryStreamingSystem` loads
and streams by camera proximity — the same Tier-1 tile-streaming architecture
used for large mesh scenes (see
[tilebasedstreaming.md](../Architecture/tilebasedstreaming.md)), applied to
Gaussian captures:

```bash
untoldengine export --input room.ply --output Gaussians/room.untoldgs \
  --splat-tile-size 5 --splat-up-axis=-y
```

This writes `room_tile_<x>_<y>_<z>.untoldgs` per non-empty cell and
`room_tiles.json` next to `--output`. Load the manifest at runtime with
[`loadTiledScene(url:completion:)`](UsingGaussianSystem.md#gaussian-splats-as-tiles-splat-only-tile-streaming).

| Flag | Description |
|---|---|
| `--splat-tile-size <metres>` | Cubic tile size, per side. Mutually exclusive with `--lod-levels > 1` — a tile is single-resolution in this release, no internal progressive tiers |
| `--splat-tile-margin <metres>` | Grows a splat's inclusion test by this much in every direction, so a splat near a tile boundary is written into both neighbouring tiles — avoids a seam/gap when one neighbour unloads. Default `0` hard-cuts at the grid plane |
| `--splat-tile-streaming-radius <metres>` | Distance at which a tile begins loading (default: 1.5× `--splat-tile-size`) |
| `--splat-tile-unload-radius <metres>` | Distance beyond which a tile is torn down (default: 2× `--splat-tile-size`) |

Pick a tile size relative to the capture's own scale, not a fixed constant: a
tile size close to or larger than the capture's full extent defeats the point
— almost every tile stays within streaming range of any camera position
inside it, so you pay per-tile dispatch/bookkeeping overhead without the
load/unload win tiling is meant to buy. Room-scale content (a single gallery)
wants a tile size well under the room's footprint; multi-room or outdoor
captures benefit the most, since most tiles then stay unloaded at any one
camera position.

Values that start with a minus sign still need the `--option=value` form here
too, e.g. `--splat-up-axis=-y`.

Each tile is cooked independently, at a much smaller splat count than the whole capture, so by
default every tile still gets per-chunk coarse levels baked regardless of its own chunk count —
`--splat-coarse-levels`'s default `auto` policy is normally gated on a 64-chunk-per-tier
threshold (see [Gaussian splat captures](#gaussian-splat-captures)), which a small tile can
easily fall under; tiling forces that same policy's levels on anyway so a small tile isn't left
with nothing to demote to by distance (issue #1453). Pass `--splat-coarse-levels 0` to disable
coarse levels for every tile outright if you don't want this.

#### Octree partitioning (adaptive tile size)

`--splat-tile-size` gives every tile the same fixed size regardless of local splat density — a
sparse corner of a capture and a dense one end up with wildly uneven tile splat counts (one tile
with hundreds of thousands of splats, neighbours with a handful). `--splat-tile-octree` replaces
the uniform grid with recursive top-down partitioning instead (issue #1455): a region subdivides
only while it holds more than `--splat-tile-octree-target-splats` splats, so tile size adapts to
local density — fewer, bigger tiles where the capture is sparse, more, smaller ones where it's
dense:

```bash
untoldengine export --input room.ply --output Gaussians/room.untoldgs \
  --splat-tile-octree --splat-up-axis=-y
```

Mutually exclusive with `--splat-tile-size` — pick one partitioning mode. Loading an
octree-partitioned manifest is identical to a uniform-grid one (same `loadTiledScene` call); the
only runtime difference is that an octree tile additionally carries a `quadtree_node_id`, which
lets `GeometryStreamingSystem`'s existing hierarchy-aware occlusion gate (already used for mesh
tile streaming) cheaply deprioritize a whole occluded subtree of tiles at once, something a
uniform-grid tile can't participate in.

| Flag | Description |
|---|---|
| `--splat-tile-octree` | Selects octree partitioning instead of a uniform grid |
| `--splat-tile-octree-target-splats <count>` | Stop subdividing a region once its splat count is at or under this (default: 50000) |
| `--splat-tile-octree-max-depth <depth>` | Hard depth cap regardless of splat count, to bound a degenerate near-coincident cluster of splats (default: 8) |

`--splat-tile-streaming-radius`/`--splat-tile-unload-radius` still apply as explicit overrides,
but their computed defaults scale with each leaf's own size rather than a single fixed tile size
— a large, sparse leaf starts streaming in from farther away than a small, dense one.
`--splat-tile-margin` has no octree equivalent in this release: octree leaves are always a hard
cut at their boundary, no splat duplication across neighbouring leaves.

### Linking a splat twin

`untoldengine gaussian-link` attaches a cooked `.untoldgs` to an entity of a `.untold`
asset after the export: it writes the asset's `gaussianAsset` record (chunk 25, flag
`meshTwin`) through `UntoldAssetPatcher`, copying every other chunk unchanged. The payload
path is stored relative to the directory of the file that is written (the input with
`--in-place`, the `--output` file otherwise), which is where the runtime resolves it, so
keep the payload inside or beside that file. The `.untoldgs` header fills the record's
single LOD level with the payload's splat count. See [Writing the
link](UsingGaussianSystem.md#a-splat-standing-in-for-a-mesh-shells-fades-and-scene-links) for the
patcher API.

```bash
untoldengine gaussian-link --untold Chair/chair.untold --entity 0 \
  --payload Chair/chair.untoldgs --swap-distance 8 --occluder-shrink 0.02 --in-place
untoldengine gaussian-link --untold Chair/chair.untold --entity 0 \
  --payload Chair/chair.untoldgs --align-translate 0,0.02,-0.1 \
  --align-yaw-degrees 90 --align-scale 1.02 --in-place
untoldengine gaussian-link --untold Chair/chair.untold --entity 0 \
  --payload Chair/chair.untoldgs --clear-alignment --in-place
untoldengine gaussian-link --untold Chair/chair.untold --entity 0 \
  --remove --output Chair/chair_plain.untold
untoldengine gaussian-link --untold Chair/chair.untold --list
```

`--entity` is the entity table's `entityId` (`--list` prints the ids that already carry a
link); a `meshTwin` link on an entity without a mesh — the root of a multi-node asset —
is written with a warning that names the mesh-bearing entities. Negative values are
accepted as they are (`--exposure-offset -0.5`, `--align-translate -1,0,0`).

The alignment options place the splat inside the entity without a re-cook (see [Aligning a
twin](UsingGaussianSystem.md#aligning-a-twin)): `--align-translate x,y,z` in metres,
`--align-yaw-degrees` about the entity's +Y axis, `--align-scale` uniform and greater than
zero. Each option left out keeps the value the entity's existing link stores (identity when
there is none and at least one is given); `--clear-alignment` drops the alignment; with no
alignment option at all the stored alignment is carried over unchanged — also when
`--payload` names a different capture than the link had, with a warning that names the old
payload: an alignment registers one capture to one mesh, so pass `--clear-alignment` or the
new capture's `--align-*` values then (the other tunables go back to their option defaults
on every re-link). `--list` prints it after the exposure (`align (x, y, z) m, yaw d°,
scale s`).

---

## Baking an ML Deformer Training Set

`untoldengine bake-mldeformer` plays animation clips (plus smooth random
augmentations) through the volumetric XPBD muscle simulation of a rigged
`.untold` asset and records pose features and the skin deltas the muscles
produce, every few frames, into a dataset you train a model on:

```bash
untoldengine bake-mldeformer --untold Models/hero/hero.untold \
  --clip Animations/hero_flex/hero_flex.untoldanim \
  --muscles hero.muscles.json --output bake/hero --passes 8
```

This writes `bake/hero.json`, `bake/hero.features.f32`, and
`bake/hero.deltas.f16`. Train the network with `scripts/train_mldeformer.py`,
which writes the `.untoldml` sidecar the runtime loads from next to the
asset — see [`muscleDeformation.md`](../Architecture/muscleDeformation.md).

| Flag | Description | Default |
|---|---|---|
| `--untold <path>` | The rigged `.untold` asset | — |
| `--clip <path>` | Animation clip (`.untoldanim`); repeatable | — |
| `--muscles <path>` | Muscle rig JSON (same format `untoldexplorer.py --muscles` consumes) | asset's muscle table |
| `--output <path>` | Output base path, without extension | — |
| `--passes <n>` | Augmentation passes per clip | `6` |
| `--every <n>` | Record a sample every N simulated frames | `4` |
| `--settle <n>` | Settle frames before the first sample of a play | `24` |
| `--max-angle-degrees <f>` | Largest augmentation rotation per joint | `25` |
| `--frame-rate <f>` | Simulation frame rate | `90` |
| `--seed <u64>` | Random seed | `1` |

If `--muscles` is omitted, the asset's own muscle table is used; the command
fails with a clear error if neither is present. At least one `--clip` is
required.

---

## Baking a Font

`untoldengine font-bake` rasterizes a font via CoreText into a single-channel
signed-distance-field glyph atlas, for the engine's text rendering (see
[Using Text Rendering](UsingTextRendering.md)):

```bash
untoldengine font-bake --font Fonts/Inter-Regular.ttf --output GameData/Fonts

# A different charset, name, and rasterization size
untoldengine font-bake --font /System/Library/Fonts/Helvetica.ttc \
  --output GameData/Fonts --name Helvetica --point-size 64 \
  --charset "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
```

This writes `<name>.utex` (the SDF atlas, with a full mip chain) and
`<name>.fontmetrics.json` (glyph metrics) into `--output`, using the font's
sanitized family name unless `--name` is given.

| Flag | Description | Default |
|---|---|---|
| `--font <path>` | A `.ttf`/`.otf`/`.ttc` font file | — |
| `--output <path>` | Directory to write `<name>.utex`/`<name>.fontmetrics.json` into | — |
| `--name <name>` | Base filename for the output pair | font's family name |
| `--point-size <f>` | Point size the font is rasterized at before computing the SDF | `48` |
| `--spread <f>` | Signed-distance spread, in output atlas pixels | `8` |
| `--supersample <n>` | Oversampling factor used while computing the distance field | `4` |
| `--cell-size <n>` | Square atlas cell edge in pixels | auto-sized to the largest glyph |
| `--charset <chars>` | Characters to bake, in the order they're written to the atlas | printable ASCII (`0x20`–`0x7E`) |

Like other cooked assets, the result resolves from `GameData/Fonts/` (or any
`assetBasePath`-relative location) by filename, without an extension.

---

## Partitioning Scenes into Streaming Tiles

For large outdoor scenes, `export-tiles` partitions a USD/USDZ/`.blend` scene into
per-tile `.untold` payloads plus a manifest, for use with the [geometry
streaming system](UsingGeometryStreamingSystem.md):

```bash
untoldengine export-tiles \
  --input scene.usdz \
  --output-dir tile_exports \
  --tile-size-x 25 --tile-size-z 25 \
  --optimize
```

`--optimize` compresses geometry and, if the export produced a shared
`Textures` directory, bakes those textures to `.utex` and patches every
tile's `.untold` references. Grid, quadtree, and KD-tree partitioning modes
are available (`--quadtree`, `--kdtree`); run `untoldengine export-tiles
--help` for the full flag list, including color management
(`--color-grade-lut` — only applied via an explicit `loadSceneAuthored(url:)`
call, see [Using the
Registration System](UsingRegistrationSystem.md#loading-scene-authored-data)),
tiering
(`--min-objects-per-tile-tier`,
`--untagged-semantic-tier`), LOD/HLOD (`--lod-level`, `--hlod-level`), and
sampling (`--sample`, `--sample-fraction`, `--perimeter`, `--perimeter-depth`)
options.

---

## Managing Asset Packs

```bash
# List available asset packs
untoldengine assets list

# Install a pack into the current project's GameData folder
untoldengine assets install starter

# Install into a specific GameData path, overwriting existing files
untoldengine assets install soccer --output ~/Projects/MyGame/GameData --force
```

`assets install` auto-detects the `GameData` folder from the current
directory, or use `--output` to point at it explicitly.

---

## Installing Claude Code Skills

```bash
# Run from the project root (the folder containing Package.swift)
cd MyGame
untoldengine install claude-skills

# Or target a different project directory
untoldengine install claude-skills --output ~/Projects/MyGame
```

Downloads the latest release of the [Untold Engine Skills](https://github.com/untoldengine/UntoldEngineSkills)
kit and installs it into the project: the kit's `skills/` folder is copied
into `.claude/skills/`, and `CLAUDE.untoldengine.md` is written as
`CLAUDE.md` if the project doesn't already have one — an existing
`CLAUDE.md` is never overwritten; merge the kit's content into it by hand
in that case (see the kit's own `INSTALL.md`). Restart Claude Code in the
project directory afterward to pick up the newly installed skills.

`untoldengine create` also offers to do this for you — see `--with-skills`
above.

---

## Untold Engine Studio (Visual Editor)

```bash
# Launch the editor, installing it first if missing
untoldengine studio

# Install the latest release explicitly
untoldengine studio install

# Install a specific version
untoldengine studio install --version 0.13.0

# Update an existing install to the latest release
untoldengine studio update
```

`studio install` downloads the editor from GitHub releases into
`/Applications` (or `~/Applications` if `/Applications` isn't writable).

---

## Packaging the Blender Add-on

```bash
untoldengine blender-addon
```

Run from the UntoldEngine repository root. This bundles the add-on source
with fresh vendored copies of the exporter scripts (`untoldexplorer.py`,
`texbake.py`, `tilestreamingpartition.py`) into
`scripts/untold-blender-addon/build/untold_exporter.zip`. This is an
engine-repo maintenance tool, not something a game project needs to run.

---

## Generated Project Structure

```
MyGame/
├── .gitignore
├── Package.swift
├── README.md
├── GameData/
│   ├── Scenes/
│   ├── Scripts/
│   ├── Models/
│   ├── StreamModels/
│   ├── Animations/
│   ├── Gaussians/
│   ├── Textures/
│   ├── Shaders/
│   ├── LUT/
│   └── Fonts/
├── Resources/
├── Docs/
└── Sources/
    └── MyGame/
        ├── AppDelegate.swift
        ├── GameScene.swift
        ├── GameViewController.swift
        ├── Base.lproj/
        │   └── Main.storyboard
        └── Info.plist
```

`GameData` is what the engine reads and is bundled into the shipped app. `Resources/` holds artist sources (`.blend`, `.usd`, reference images) and `Docs/` holds project documentation — neither is ever bundled.

The starter `GameScene.swift` shows how to load `.untold` runtime assets, use `setEntityStreamScene(...)` for streamed scenes, and enable static batching.

> **Note:** Runtime examples expect `.untold` assets. Convert USD/USDZ authoring files with the exporter before placing them in `GameData/Models/`.

---

## Engine Dependencies by Platform

The generated `Package.swift` pulls in only the engine modules needed for your platform:

| Platform | Engine modules |
|---|---|
| `macos` / `ios` | `UntoldEngine` |
| `ios-ar` | `UntoldEngineAR` |
| `visionos` | `UntoldEngineXR` + `UntoldEngineAR` |
| `multi` | `UntoldEngine` + `UntoldEngineXR` + `UntoldEngineAR` |

---

## Opening the Project

After `create` finishes, open the generated Xcode project:

```bash
open MyGame.xcodeproj
```

Select your scheme and press **Run**.
