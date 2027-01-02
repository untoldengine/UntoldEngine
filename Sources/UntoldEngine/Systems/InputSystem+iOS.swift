//
//  InputSystem+iOS.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import simd
#if os(iOS)
    import UIKit
#endif

// MARK: - iOS Touch State

/// Dedicated state for iOS touch gestures. Populated only when running on iOS;
/// all fields stay at their default values on other platforms.
public struct IOSTouchState {
    // Continuous touch-down state — true for the entire duration a finger rests on the
    // screen (touch began...ended/cancelled), not a one-frame pulse like `tapped` and not
    // gated on movement like `isDragging`/the pan recognizer. This is iOS's equivalent of
    // macOS's `keyState.leftMousePressed` + `mouseX/mouseY`, and is what the single-pointer
    // `updateButtons()`/`updateJoystick()` convenience polls for press-and-hold feedback.
    // Mirrors only the "primary" touch (the one with the lowest token, i.e. the
    // longest-held finger) -- see `activeTouches` below for genuine multi-touch.
    public var isTouching = false
    public var touchX: Float = 0
    public var touchY: Float = 0

    /// Every currently active touch, keyed by a token stable for that touch's lifetime
    /// (began...ended/cancelled). Unlike isTouching/touchX/touchY above, this supports
    /// genuine simultaneous multi-touch -- e.g. holding a virtual joystick with one finger
    /// while tapping a button with another -- via updateButtonsMultiTouch()/
    /// updateJoystickMultiTouch() (see ButtonSystem.swift/JoystickSystem.swift). Deliberately
    /// *not* driven by a UIGestureRecognizer's `location(in:)`: once a recognizer tracks more
    /// than one touch, that API collapses to the centroid of all of them, which corrupts
    /// each individual finger's position. Populated instead from raw UITouch tracking (see
    /// MultiTouchObserver below).
    public var activeTouches: [Int: simd_float2] = [:]

    // Single-finger drag
    public var isDragging = false
    public var dragX: Float = 0
    public var dragY: Float = 0
    public var dragDeltaX: Float = 0
    public var dragDeltaY: Float = 0
    public var dragGestureState: PanGestureState?

    // Tap — brief pulse; auto-clears after ~0.1 s
    public var tapped = false
    public var tapX: Float = 0
    public var tapY: Float = 0

    // Double tap — brief pulse; auto-clears after ~0.1 s
    public var doubleTapped = false
    public var doubleTapX: Float = 0
    public var doubleTapY: Float = 0

    // Two-finger pan
    public var twoFingerPanning = false
    public var twoFingerDeltaX: Float = 0
    public var twoFingerDeltaY: Float = 0

    // Pinch — pinchScaleDelta is the change in scale per frame (positive = spreading)
    public var isPinching = false
    public var pinchScaleDelta: Float = 0

    public init() {}
}

// MARK: - InputSystem iOS Extension

#if os(iOS)
    /// `InputSystem` doesn't inherit `NSObject`, so it can't itself conform to
    /// `UIGestureRecognizerDelegate` (an `NSObjectProtocol`-based delegate) -- this small
    /// object exists purely to hold that conformance. Always allows simultaneous
    /// recognition, since the touch-down recognizer (and every gesture below) must run
    /// alongside whichever other gesture ends up recognized, e.g. `isTouching` needs to
    /// stay true through a drag, and tap/pinch/pan must not be blocked by it.
    final class TouchGestureDelegate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    /// A non-recognizing observer: it never leaves `.possible`, so it never competes with
    /// or blocks any other gesture recognizer on the view -- it exists purely to get
    /// `touchesBegan/Moved/Ended/Cancelled`'s raw, per-touch `UITouch` set, which
    /// `UIGestureRecognizer.location(in:)` doesn't give once more than one touch is active
    /// (see `IOSTouchState.activeTouches`'s doc comment for why that matters).
    final class MultiTouchObserver: UIGestureRecognizer {
        weak var inputSystem: InputSystem?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            inputSystem?.updateMultiTouchState(touches, isActive: true)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            inputSystem?.updateMultiTouchState(touches, isActive: true)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            inputSystem?.updateMultiTouchState(touches, isActive: false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            inputSystem?.updateMultiTouchState(touches, isActive: false)
        }
    }
#endif

public extension InputSystem {
    #if !os(iOS)
        func registerTouchEvents(view _: Any) {}
        func unregisterTouchEvents() {}
    #else
        func registerTouchEvents(view: UIView) {
            iosTouchView = view
            let gestureDelegate = TouchGestureDelegate()
            iosGestureDelegate = gestureDelegate

            // Tracks every active touch independently by UITouch identity -- see
            // MultiTouchObserver's doc comment for why a plain UIGestureRecognizer
            // (centroid-merging once 2+ touches are active) can't do this.
            let multiTouch = MultiTouchObserver()
            multiTouch.inputSystem = self
            multiTouch.delegate = gestureDelegate
            view.addGestureRecognizer(multiTouch)
            iosMultiTouchObserver = multiTouch
            iosTouchGestureRecognizers.append(multiTouch)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePanGesture(_:)))
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 1
            pan.delegate = gestureDelegate
            view.addGestureRecognizer(pan)
            iosTouchGestureRecognizers.append(pan)

            let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
            twoFingerPan.minimumNumberOfTouches = 2
            twoFingerPan.maximumNumberOfTouches = 2
            twoFingerPan.delegate = gestureDelegate
            view.addGestureRecognizer(twoFingerPan)
            iosTouchGestureRecognizers.append(twoFingerPan)

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinchGesture(_:)))
            pinch.delegate = gestureDelegate
            view.addGestureRecognizer(pinch)
            iosTouchGestureRecognizers.append(pinch)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
            tap.delegate = gestureDelegate
            view.addGestureRecognizer(tap)
            iosTouchGestureRecognizers.append(tap)

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTapGesture(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = gestureDelegate
            view.addGestureRecognizer(doubleTap)
            iosTouchGestureRecognizers.append(doubleTap)

            // Single tap must wait for the double-tap recognizer to fail first
            tap.require(toFail: doubleTap)
        }

        func unregisterTouchEvents() {
            for recognizer in iosTouchGestureRecognizers {
                iosTouchView?.removeGestureRecognizer(recognizer)
            }
            iosTouchGestureRecognizers.removeAll()
            iosTouchView = nil
            iosGestureDelegate = nil
            iosMultiTouchObserver = nil
            iosTouchTokens.removeAll()
            iosNextTouchToken = 0
            iosTouchState = IOSTouchState()
        }

        // MARK: - Continuous multi-touch

        /// Called by `MultiTouchObserver` with the raw touches UIKit just reported. Each
        /// `UITouch` gets (or keeps) a stable integer token for its lifetime, and
        /// `IOSTouchState.activeTouches` is updated per-touch -- independent of however many
        /// other touches are simultaneously active, unlike a gesture recognizer's merged
        /// `location(in:)`.
        ///
        /// `touch.location(in:)` is in UIKit points; `renderInfo.viewPort` (set from
        /// `MTKView.drawableSize`) and everything screen-space hit-testing computes against
        /// (`resolvedScreenRect`) is in the drawable's physical backing pixels. On any Retina
        /// device (2x/3x `contentScaleFactor`) those differ, so this scales by it -- mirrors
        /// `InputSystem+Mouse.swift`'s `backingScale(for:)` for the same reason on macOS.
        func updateMultiTouchState(_ touches: Set<UITouch>, isActive: Bool) {
            guard let view = iosTouchView else { return }
            let scale = Float(view.contentScaleFactor)

            for touch in touches {
                let id = ObjectIdentifier(touch)
                if isActive {
                    let token = iosTouchTokens[id] ?? {
                        let newToken = iosNextTouchToken
                        iosNextTouchToken += 1
                        iosTouchTokens[id] = newToken
                        return newToken
                    }()
                    let location = touch.location(in: view)
                    iosTouchState.activeTouches[token] = simd_float2(Float(location.x) * scale, Float(location.y) * scale)
                } else if let token = iosTouchTokens.removeValue(forKey: id) {
                    iosTouchState.activeTouches.removeValue(forKey: token)
                }
            }

            // isTouching/touchX/touchY mirror the primary touch (lowest/oldest token) for
            // existing single-pointer call sites.
            if let primaryToken = iosTouchState.activeTouches.keys.min(),
               let primaryPoint = iosTouchState.activeTouches[primaryToken]
            {
                iosTouchState.isTouching = true
                iosTouchState.touchX = primaryPoint.x
                iosTouchState.touchY = primaryPoint.y
            } else {
                iosTouchState.isTouching = false
            }
        }

        // MARK: - Single-finger drag

        @objc private func handlePanGesture(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)

            switch gesture.state {
            case .began:
                iosTouchState.isDragging = true
                iosTouchState.dragGestureState = .began
                iosTouchState.dragX = Float(location.x)
                iosTouchState.dragY = Float(location.y)
                iosTouchState.dragDeltaX = 0
                iosTouchState.dragDeltaY = 0

            case .changed:
                let translation = gesture.translation(in: view)
                iosTouchState.dragGestureState = .changed
                iosTouchState.dragX = Float(location.x)
                iosTouchState.dragY = Float(location.y)
                iosTouchState.dragDeltaX = Float(translation.x)
                iosTouchState.dragDeltaY = Float(translation.y)
                gesture.setTranslation(.zero, in: view)

            case .ended, .cancelled:
                iosTouchState.isDragging = false
                iosTouchState.dragGestureState = .ended
                iosTouchState.dragDeltaX = 0
                iosTouchState.dragDeltaY = 0

            default:
                break
            }
        }

        // MARK: - Two-finger pan

        @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }

            switch gesture.state {
            case .began:
                iosTouchState.twoFingerPanning = true
                iosTouchState.twoFingerDeltaX = 0
                iosTouchState.twoFingerDeltaY = 0

            case .changed:
                let translation = gesture.translation(in: view)
                iosTouchState.twoFingerDeltaX = Float(translation.x)
                iosTouchState.twoFingerDeltaY = Float(translation.y)
                gesture.setTranslation(.zero, in: view)

            case .ended, .cancelled:
                iosTouchState.twoFingerPanning = false
                iosTouchState.twoFingerDeltaX = 0
                iosTouchState.twoFingerDeltaY = 0

            default:
                break
            }
        }

        // MARK: - Pinch

        @objc private func handlePinchGesture(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                iosTouchState.isPinching = true
                iosTouchState.pinchScaleDelta = 0
                previousScale = gesture.scale

            case .changed:
                let current = gesture.scale
                iosTouchState.pinchScaleDelta = Float(current - previousScale)
                previousScale = current

            case .ended, .cancelled:
                iosTouchState.isPinching = false
                iosTouchState.pinchScaleDelta = 0
                previousScale = 1.0

            default:
                break
            }
        }

        // MARK: - Tap

        @objc private func handleTapGesture(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            iosTouchState.tapX = Float(location.x)
            iosTouchState.tapY = Float(location.y)
            iosTouchState.tapped = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.iosTouchState.tapped = false
            }
        }

        // MARK: - Double tap

        @objc private func handleDoubleTapGesture(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let location = gesture.location(in: view)
            iosTouchState.doubleTapX = Float(location.x)
            iosTouchState.doubleTapY = Float(location.y)
            iosTouchState.doubleTapped = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.iosTouchState.doubleTapped = false
            }
        }
    #endif
}
