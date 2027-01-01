//
//  InputSystem+Mouse.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#if os(macOS)
    import AppKit
#endif

public extension InputSystem {
    #if !os(macOS)
        func registerMouseEvents() {}
        func unregisterMouseEvents() {}
    #else
        func registerMouseEvents() {
            registerMouseFocusLossObservers()

            // Left mouse button
            NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                self?.handleLeftMouseDown(event)
                return event
            }

            NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
                self?.handleLeftMouseUp(event)
                return event
            }

            NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
                self?.handleMouseDragged(event)
                return event
            }

            // Right mouse button
            NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
                self?.handleRightMouseDown(event)
                return event
            }

            NSEvent.addLocalMonitorForEvents(matching: .rightMouseUp) { [weak self] event in
                self?.handleRightMouseUp(event)
                return event
            }

            NSEvent.addLocalMonitorForEvents(matching: .rightMouseDragged) { [weak self] event in
                self?.handleMouseDragged(event)
                return event
            }

            // Middle mouse button (optional)
            NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
                self?.handleMiddleMouseDown(event)
                return event
            }

            NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] event in
                self?.handleMiddleMouseUp(event)
                return event
            }

            // Mouse movement
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                self?.handleMouseMoved(event)
                return event
            }

            // Scroll wheel
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handleScrollWheel(event)
                return event
            }
        }

        /// A right/left/middle-drag's `mouseUp` is delivered through this app's local
        /// `NSEvent` monitors only while this app is active/key -- if focus is stolen
        /// mid-drag (Mission Control, Spotlight, a system dialog, ...), that `mouseUp`
        /// never reaches `handleRightMouseUp`/etc., and the pressed bool it would have
        /// cleared stays stuck `true` forever (see GH #1447). `handleMouseMoved` doesn't
        /// gate on button state, so any later mouse movement then reads as a drag with no
        /// button actually held, down to whatever app-side code (e.g. a camera-drag
        /// controller) is watching `keyState`. Mirrors the existing
        /// `NSWindow.didResignKeyNotification` handling in `registerTextInputFocusObservers`
        /// (`InputSystem+Keyboard.swift`), which resets `isTextInputFocused` the same way.
        private func registerMouseFocusLossObservers() {
            guard mouseFocusObserverTokens.isEmpty else { return }

            let resignActive = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.resetMouseButtonState()
            }

            let resignKey = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.resetMouseButtonState()
            }

            mouseFocusObserverTokens.append(resignActive)
            mouseFocusObserverTokens.append(resignKey)
        }

        private func resetMouseButtonState() {
            keyState.leftMousePressed = false
            keyState.rightMousePressed = false
            keyState.middleMousePressed = false
            mouseActive = false
            mouseDeltaX = 0
            mouseDeltaY = 0
        }

        // MARK: - Mouse Button Handlers

        /// `NSEvent.locationInWindow` is in window points; `renderInfo.viewPort` (and every
        /// screen-space rect built from it, e.g. image hit-testing) is in the drawable's
        /// physical backing pixels. On any Retina/HiDPI display those differ by the window's
        /// backing scale factor -- without this, mouseX/mouseY silently read roughly half the
        /// magnitude screen-space code expects, so a hit-test against anything not pinned at
        /// the exact top-left corner would always miss. `NSWindow.backingScaleFactor` is
        /// `@MainActor`-isolated in the SDK; `MainActor.assumeIsolated` is sound here because
        /// this handler is always invoked on the main thread by AppKit's local event monitor.
        /// `event.window` is read first and passed into the isolated closure as a plain local
        /// -- capturing `event` itself there trips the compiler's region-isolation "sending"
        /// check (the caller still uses `event` afterward, e.g. `return event`), even though
        /// nothing here is actually concurrent.
        private func backingScale(for event: NSEvent) -> Float {
            let window = event.window
            return MainActor.assumeIsolated {
                Float(window?.backingScaleFactor ?? 1.0)
            }
        }

        private func handleLeftMouseDown(_ event: NSEvent) {
            keyState.leftMousePressed = true
            mouseActive = true

            let location = event.locationInWindow
            let scale = backingScale(for: event)
            lastMouseX = Float(location.x) * scale
            lastMouseY = Float(location.y) * scale
            mouseX = lastMouseX
            mouseY = lastMouseY
        }

        private func handleLeftMouseUp(_: NSEvent) {
            keyState.leftMousePressed = false
            mouseActive = false
            mouseDeltaX = 0
            mouseDeltaY = 0
        }

        private func handleRightMouseDown(_ event: NSEvent) {
            keyState.rightMousePressed = true
            mouseActive = true

            let location = event.locationInWindow
            let scale = backingScale(for: event)
            lastMouseX = Float(location.x) * scale
            lastMouseY = Float(location.y) * scale
            mouseX = lastMouseX
            mouseY = lastMouseY
        }

        private func handleRightMouseUp(_: NSEvent) {
            keyState.rightMousePressed = false
            mouseActive = false
            mouseDeltaX = 0
            mouseDeltaY = 0
        }

        private func handleMiddleMouseDown(_ event: NSEvent) {
            if event.buttonNumber == 2 { // Middle button
                keyState.middleMousePressed = true
            }
        }

        private func handleMiddleMouseUp(_ event: NSEvent) {
            if event.buttonNumber == 2 { // Middle button
                keyState.middleMousePressed = false
            }
        }

        // MARK: - Mouse Movement Handlers

        private func handleMouseMoved(_ event: NSEvent) {
            let location = event.locationInWindow
            let scale = backingScale(for: event)
            lastMouseX = mouseX
            lastMouseY = mouseY
            mouseX = Float(location.x) * scale
            mouseY = Float(location.y) * scale

            mouseDeltaX = mouseX - lastMouseX
            mouseDeltaY = mouseY - lastMouseY
        }

        private func handleMouseDragged(_ event: NSEvent) {
            let location = event.locationInWindow
            let scale = backingScale(for: event)
            lastMouseX = mouseX
            lastMouseY = mouseY
            mouseX = Float(location.x) * scale
            mouseY = Float(location.y) * scale

            // event.deltaX/Y gives device-independent per-event movement, avoiding
            // the large position jumps that trackpad fast-swipes produce; scaled to match
            // the same backing-pixel space as mouseX/mouseY above.
            mouseDeltaX = Float(event.deltaX) * scale
            mouseDeltaY = Float(event.deltaY) * scale
        }

        private func handleScrollWheel(_ event: NSEvent) {
            // Scale trackpad (hasPreciseScrollingDeltas) to mouse-wheel magnitude so
            // a two-finger drag orbits at a comparable speed to right-click drag.
            let scale: Float = event.hasPreciseScrollingDeltas ? 0.2 : 1.0
            scrollDelta.x = Float(event.scrollingDeltaX) * scale
            scrollDelta.y = Float(event.scrollingDeltaY) * scale
        }
    #endif
}
