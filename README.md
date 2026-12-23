
<h1 align="center">
  <a href="https://github.com/untoldengine/UntoldEngine">
    <img src="docs/images/untoldengine-logo.png" alt="Untold Engine Logo" width="600">
  </a>
</h1>

<div align="center">
  <br />
  <a href="https://github.com/untoldengine/UntoldEngine/issues/new?assignees=&labels=bug&template=01_BUG_REPORT.md&title=bug%3A+">Report a Bug</a>
  ·
  <a href="https://github.com/untoldengine/UntoldEngine/issues/new?assignees=&labels=enhancement&template=02_FEATURE_REQUEST.md&title=feat%3A+">Request a Feature</a>
  ·
  <a href="https://github.com/untoldengine/UntoldEngine/issues/new?assignees=&labels=question&template=04_SUPPORT_QUESTION.md&title=support%3A+">Ask a Question</a>
  ·
  <a href="https://discord.gg/pSckCPFxj">Join Our Discord</a>
</div>

<div align="center">
<br />

![Build Status](https://github.com/untoldengine/UntoldEngine/actions/workflows/ci-build-test.yml/badge.svg?style=flat-square)
[![Project license](https://img.shields.io/github/license/untoldengine/UntoldEngine.svg?style=flat-square)](LICENSE)
[![Pull Requests welcome](https://img.shields.io/badge/PRs-welcome-ff69b4.svg?style=flat-square)](https://github.com/untoldengine/UntoldEngine/issues?q=is%3Aissue+is%3Aopen+label%3A%22help+wanted%22)
![Version](https://img.shields.io/github/v/release/untoldengine/UntoldEngine?style=flat-square&label=version)
![Commits](https://img.shields.io/github/commit-activity/t/untoldengine/UntoldEngine?style=flat-square&label=commits)
![Last Commit](https://img.shields.io/github/last-commit/untoldengine/UntoldEngine?style=flat-square&label=last+commit)

</div>

---

# Untold Engine

**Full control over rendering. Built for Apple platforms.**

Untold Engine is an **open-source Swift and Metal engine for macOS, iOS, and
Apple Vision Pro**. Build exactly the visuals and performance your app needs —
with direct access to shaders, the rendering pipeline, physics, and input.

Creator & Lead Developer:  
https://www.haroldserrano.com

[![State of the Engine 2026](docs/images/state-of-the-engine-2026-thumbnail.png)](https://youtu.be/AnN2NBRKl8E)

---

## Built For

Untold Engine is built for developers and teams who:

- Need **full control over Metal rendering, shaders, physics, and engine systems**
- Prefer a native **Swift + Metal** architecture on Apple platforms
- Are building **3D, XR, or spatial applications/games** with requirements beyond standard tools
- Need to handle **large scenes, streaming data, or custom asset pipelines**
- Want an open engine they can inspect, modify, extend, and embed

Untold Engine is well-suited for:

- **Custom rendering pipelines** — rendering extensions, and shader-level control
- **Interactive XR experiences on Vision Pro** — hand tracking, physics, and gameplay built on ARKit

The engine owns the rendering and XR foundation. Your app owns the vertical
workflow, product experience, and customer-specific behavior.

---

## Extend the Renderer

Untold Engine is designed to be extended. Add your own shaders, materials, and
render passes — or plug in entirely new rendering techniques — without forking
the engine.

- [Using Rendering Extensions](docs/API/UsingRenderingExtensions.md)
- [Rendering Extension Examples](Examples/RenderingExtensions/README.md)
- [Create a Rendering Extension Plugin](docs/Extensions/CreatingRenderingExtensionPlugin.md)
- [Rendering Extensions Architecture](docs/Architecture/RenderingExtensions.md)

---

# Watch It in Action — Apple Vision Pro Demos

### Custom Rendering

| Demo | Description |
| --- | --- |
| [CoolWater](https://github.com/untoldengine/UntoldArcade/tree/main/CoolWater) | Real-time animated water with reflection, refraction, and ripples |
| [CoolCloth](https://github.com/untoldengine/UntoldArcade/tree/main/CoolCloth) | GPU cloth simulation (XPBD) you can punch a ball through |
| [CoolSaber](https://github.com/untoldengine/UntoldArcade/tree/main/CoolSaber) | PSVR2-driven energy-blade duels, blades clashing over SharePlay[ |

### Large Scenes & Digital Twins

| Demo | Description |
| --- | --- |
| [City Streaming](https://untoldengine.github.io/UntoldEngine/LearningPaths/CityStreamingOnVisionPro/) | City-scale scene streamed in tile by tile with LOD/HLOD |
| [Archviz Viewer](https://github.com/untoldengine/UntoldArcade/tree/main/ArchvizViewer) | Blender-authored architectural scene walked through in mixed reality |
| [Bedroom Digital Twin](https://untoldengine.github.io/UntoldEngine/LearningPaths/BedroomDigitalTwin/) | Tap-to-inspect digital twin bedroom with live mock status data |

### Interactive XR

| Demo | Description |
| --- | --- |
| [CoolSaber](https://github.com/untoldengine/UntoldArcade/tree/main/CoolSaber) | PSVR2-driven energy-blade duels, blades clashing over SharePlay |
| [CoolWeb](https://github.com/untoldengine/UntoldArcade/tree/main/CoolWeb) | Web-shooter — gesture-triggered webs that stick to real room geometry |
| [CoolMirror](https://github.com/untoldengine/UntoldArcade/tree/main/CoolMirror) | Virtual mirror — a rigged character mimics your real-world motion via iPhone + headset tracking |
| [CoolBasket](https://github.com/untoldengine/UntoldArcade/tree/main/CoolBasket) | Mixed-reality basketball — first demo on the engine's pluggable physics backend seam |
| [CoolBowling](https://github.com/untoldengine/UntoldArcade/tree/main/CoolBowling) | Mixed-reality bowling with Jolt Physics rigid-body pins you knock down for real |
| [ImmersiveGol](https://github.com/untoldengine/UntoldArcade/tree/main/ImmersiveGol) | Mixed-reality penalty shootout — save shots from an animated kicker with your tracked hands |
| [CoolFutbol](https://github.com/untoldengine/UntoldArcade/tree/main/CoolFutbol) | Mixed-reality tabletop soccer controlled with a PSVR2 Sense controller |

Full source for the demos lives in the [UntoldArcade](https://github.com/untoldengine/UntoldArcade) repo.

---

# Current Features

- **Rendering Pipeline Control** — Metal renderer with PBR/IBL workflows, shader-level control, rendering extensions, and post-processing across standard and XR paths
- **Gaussian Splat Rendering** — Native Metal support for rendering and compositing 3D Gaussian content
- **Gaussian Splat Tile Streaming** — Tile-based streaming with distance-prioritized chunk budgeting for large Gaussian scenes
- **LOD and Streaming** — LOD support with geometry streaming, streaming regions, and memory budget management
- **Gizmo System** — Public translate/rotate/scale gizmo API for interactive entity manipulation
- **Static Batching and Culling** — Static batching, octree acceleration, and occlusion culling for large-scene performance
- **Async Content Loading** — Asynchronous loading pipeline for scenes and assets to improve responsiveness on large worlds
- **Apple Platform Coverage** — Unified Swift + Metal codebase for macOS, iOS, and visionOS
- **AR and XR Runtime Support** — Built-in AR workflows plus visionOS integration and spatial interaction support
- **Spatial Input Features** — XR spatial input helpers including anchored pinch drag, distance tracking, and two-hand rotation
- **Advanced Picking** — Scene, ground, and GPU ray picking with octree-backed intersection paths
- **ECS + Scene Graph Core** — Component-based architecture with hierarchical transforms and scene root transform controls
- **Gameplay Systems** — Physics, animation, camera waypoint, and input systems (keyboard, mouse, touch, and gamepad)
- **Scripting System (USC)** — Untold Script Core with multi-script support plus camera, math, and physics APIs (Experimental)
- **Tooling Integration** — Optional Untold Editor workflow and Swift Package Manager integration

---

## Requirements

- macOS 26 or newer
- Swift 6 / Xcode 26 or newer
- Apple Silicon Mac
- Supported platforms: macOS, iOS, and visionOS

---

## Getting Started

### For Game/App Developers

Build your own 3D, XR, or spatial app with Untold Engine as a dependency —
no need to clone the engine repository. Pick the path that fits how you like
to work:

- [Getting Started With the Editor](docs/Onboarding/GettingStartedWithEditor.md) —
  a tour of the Editor's panels, viewport navigation, and selection/gizmo
  controls, before creating a project.
- [Getting Started Making Games — Editor](docs/Onboarding/GettingStartedMakingGamesEditor.md) —
  download the Untold Editor, create a project, place a cube visually, then
  reference and move it in code. No command line required.
- [Getting Started Making Games — CLI](docs/Onboarding/GettingStartedMakingGamesCLI.md) —
  install the `untoldengine` CLI, scaffold a project from the terminal, add
  a cube via the Editor or straight in code, then reference and move it.

Both guides take you from nothing installed to a running app with a cube you
can move in code, and end with pointers to the full
[Building Your First Vision Pro Scene](docs/Onboarding/BuildingYourFirstVisionProScene.md) and the [Tutorials](https://untoldengine.github.io/UntoldEngine/Tutorials/).

### For Contributors

Fixing bugs, adding engine features, or working on the engine's own source?
Clone the engine repository itself.

> **Recommendation:** Use the latest stable release instead of the `develop`
> branch. The `develop` branch is the bleeding-edge version of Untold Engine and
> is updated frequently, so it may contain unstable changes or regressions.

```bash
git clone https://github.com/untoldengine/UntoldEngine.git
cd UntoldEngine
git checkout v0.28.0
swift run StarterDemo
```

Run the focused demos based on what you want to learn:

| Demo | Command | Start here when you want to learn |
| --- | --- | --- |
| Starter Demo | `swift run StarterDemo` | The minimal app structure: renderer setup, camera, light, input, and a simple scene. |
| Interaction / Gameplay Demo | `swift run InteractionGameplayDemo` | Gameplay-style movement, input handling, animation switching, physics pause/resume, and parented entities. |
| Lighting Demo | `swift run LightingDemo` | All four light types — directional, point, spot, and area — with live intensity and cone-angle controls. |
| Rendering Quality Demo | `swift run RenderingQualityDemo` | Post-processing controls such as color grading, SSAO, bloom, vignette, depth of field, anti-aliasing, and debug views. |
| Large Scene Streaming Demo | `swift run LargeSceneStreamingDemo` | Manifest-driven tiled scene streaming, LOD, batching, streaming stats, and large-world traversal. |
| Exporter Pipeline Demo | `swift run ExporterPipelineDemo` | Loading exported `.untold` assets, applying exported animation clips, and checking validation metadata. |
| Showcase Demo | `swift run ShowcaseDemo` | A broader engine showcase that combines many systems in one app. Use this after the focused demos. |

The demos live under `Sources/Demos`. They are runnable when working inside
the engine repository, but are not exposed as products to apps that add
Untold Engine as a package dependency.

#### Engineering Principles

**Reliability · Testing · Simplicity · Compatibility · Developer Experience · Performance**

These principles guide how we design, build, test, and maintain Untold Engine.
The engine is backed by **1,000+ tests** across rendering, animation,
streaming, and physics.

Read our [Engineering Principles](docs/Contributor/EngineeringPrinciples.md) for the standards that guide our development decisions.

---

# Engine API

- [Building Your First Vision Pro Scene](docs/Onboarding/BuildingYourFirstVisionProScene.md)
- [Create Project with CLI](docs/API/UsingUntoldEngineCLI.md)
- [Registration System](docs/API/UsingRegistrationSystem.md)
- [Transform System](docs/API/UsingTransformSystem.md)
- [Scenegraph](docs/API/UsingScenegraph.md)
- [Camera System](docs/API/UsingCameraSystem.md)
- [Input System](docs/API/UsingInputSystem.md)
- [Rendering System](docs/API/UsingRenderingSystem.md)
- [Materials](docs/API/UsingMaterials.md)
- [Lighting System](docs/API/UsingLightingSystem.md)
- [Animation System](docs/API/UsingAnimationSystem.md)
- [Physics System](docs/API/UsingPhysicsSystem.md)
- [Steering System](docs/API/UsingSteeringSystem.md)
- [Post FX](docs/API/UsingPostFX.md)
- [LOD System](docs/API/UsingLODSystem.md)
- [Static Batching System](docs/API/UsingStaticBatchingSystem.md)
- [LOD-Batching-Streaming](docs/API/UsingLOD-Batching-Streaming.md)
- [Geometry Streaming System](docs/API/UsingGeometryStreamingSystem.md)
- [Async Loading](docs/API/UsingAsyncLoading.md)
- [Spatial Input](docs/API/UsingSpatialInput.md)
- [XR Immersion Modes](docs/API/UsingXRImmersionMode.md)
- [The Vision Pro Rendering Profile, As Measured](docs/API/VisionProRenderingProfile.md)
- [Light Portals](docs/API/UsingLightPortals.md)
- [Rendering Extensions](docs/API/UsingRenderingExtensions.md)
- [Rendering Extension Examples](Examples/RenderingExtensions/README.md)
- [Create a Rendering Extension Plugin](docs/Extensions/CreatingRenderingExtensionPlugin.md)
- [Gaussian System](docs/API/UsingGaussianSystem.md)
- [Profiler](docs/API/UsingProfiler.md)
- [Spatial Debugger](docs/API/SpatialDebugger.md)
- [Asset Exporter](docs/API/UsingTheExporter.md)
- [Color Management](docs/API/UsingColorManagement.md)
- [Optimizations](docs/API/Optimizations.md)

---

# Engine Architecture

- [Rendering System](docs/Architecture/renderingSystem.md)
- [Rendering Extensions](docs/Architecture/RenderingExtensions.md)
- [XR Rendering System](docs/Architecture/xrRenderingSystem.md)
- [Out of Core](docs/Architecture/outOfCore.md)
- [Geometry Streaming System](docs/Architecture/geometryStreamingSystem.md)
- [Streaming Cache Lifecycle](docs/Architecture/streamingCacheLifecycle.md)
- [Texture Streaming System](docs/Architecture/textureStreamingSystem.md)
- [Progressive Asset Loader](docs/Architecture/progressiveAssetLoader.md)
- [Asset Remote Streaming](docs/Architecture/asset_remote_streaming.md)
- [Static Batching System](docs/Architecture/batchingSystem.md)
- [LOD System](docs/Architecture/lodSystem.md)

---

# Contributing

Contributions are welcome — whether that's fixing bugs, improving systems, writing documentation, or proposing ideas.

All contributions are expected to follow our [Engineering Principles](ENGINEERING_PRINCIPLES.md).

Before submitting a pull request, please review the [Contributing Guidelines](docs/Contributor/ContributionGuidelines.md).

All contributions are licensed under **MPL-2.0**.

## Roadmap

See open issues for planned features and known improvements.

- [Feature Requests](https://github.com/untoldengine/UntoldEngine/issues?q=label%3Aenhancement)
- [Bug Reports](https://github.com/untoldengine/UntoldEngine/issues?q=label%3Abug)

## Contributor License Agreement

By submitting a pull request you agree that your contributions may be distributed under the **Mozilla Public License 2.0**. See [CONTRIBUTOR_LICENSE_AGREEMENT.md](CONTRIBUTOR_LICENSE_AGREEMENT.md) for details.

---

# GitHub Sponsors

A huge thanks to the people helping shape the Untold Engine.

<p align="center">
  <a href="https://github.com/miolabs">
    <img src="docs/images/top_contributors/MioLogo.png" alt="MioLabs" width="120"/>
  </a>
</p>

---

# License

Untold Engine is licensed under the **Mozilla Public License 2.0 (MPL-2.0)**.

This allows developers to build commercial applications while ensuring improvements to the engine itself remain open.

| Use Case | Allowed | Obligation |
|----------|---------|-----------|
| Build commercial apps | Yes | App code can remain proprietary |
| Build games | Yes | Game code can remain proprietary |
| Use engine unmodified in a commercial product | Yes | No royalties |
| Modify engine files | Yes | Modified engine files remain MPL when distributed |
| Keep engine modifications private | Commercial license required | See [COMMERCIAL.md](COMMERCIAL.md) |
| Create plugins | Yes | Any license allowed |

Full license: https://www.mozilla.org/MPL/2.0/

---

# Custom Development, Commercial Use, and Support

Need a rendering capability that doesn't exist yet? Untold Engine is open
source under MPL-2.0 and can be used in commercial apps. For teams that need
more, paid options are available:

- **Custom rendering development** — new rendering features, custom pipelines,
  and performance work for your app, starting with a focused, paid proof of
  concept (typically 1–2 weeks).
- **Sponsored open-source features** — fund roadmap-aligned engine work that is
  released into the public MPL engine.
- **Commercial license** — keep private modifications to engine internals closed
  under commercial terms.
- **Priority support / retainers** — get focused help with engine integration,
  rendering issues, performance, and production use.

To discuss your project, contact
[Harold Serrano](https://www.untoldengine.com/consultation).
See [COMMERCIAL.md](COMMERCIAL.md) for commercial licensing details.

---

# Trademark

"Untold Engine" and the Untold Engine logo are trademarks of **Untold Engine Studios**. Forks may not use the name in a way that implies official endorsement. See [TRADEMARKS.md](TRADEMARKS.md).

---

# Community

- [Discord](https://discord.gg/pSckCPFxj) — chat with the community
- [GitHub Discussions](https://github.com/untoldengine/UntoldEngine/discussions) — ideas and questions
- [GitHub Issues](https://github.com/untoldengine/UntoldEngine/issues) — bugs and tasks

For help or questions, open a [GitHub Issue](https://github.com/untoldengine/UntoldEngine/issues).
