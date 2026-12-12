//
//  Lights.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import AppKit
import SwiftUI

/// Window lights: macOS close, miniaturize, and zoom buttons placed directly in the sidebar's top row.
/// Matches Zen Browser's monochrome dot treatment at rest on macOS, smoothly revealing full color on hover.
struct WindowLights: NSViewRepresentable {
    static let origin = CGPoint(x: 11, y: 11)
    static let spacing: CGFloat = 23

    var monoAtRest: Bool = true
    var isWindowActive: Bool = true
    var isCompactWidth: Bool = false

    func makeNSView(context: Context) -> LightsView {
        let view = LightsView()
        view.monoAtRest = monoAtRest
        view.isWindowActive = isWindowActive
        view.isCompactWidth = isCompactWidth
        return view
    }

    func updateNSView(_ view: LightsView, context: Context) {
        let layoutChanged = view.isCompactWidth != isCompactWidth
        view.monoAtRest = monoAtRest
        view.isWindowActive = isWindowActive
        view.isCompactWidth = isCompactWidth
        if layoutChanged {
            view.layoutButtonPositions()
        }
        view.syncAppearance()
    }

    final class LightsView: NSView {
        private var buttons: [NSButton] = []
        private var monoDots: [NSView] = []
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        private var pointerInside = false
        var monoAtRest: Bool = true
        var isWindowActive: Bool = true
        var isCompactWidth: Bool = false

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            buttons.forEach { $0.removeFromSuperview() }
            buttons = []
            monoDots.forEach { $0.removeFromSuperview() }
            monoDots = []
            guard let window else { return }

            let kinds: [(NSWindow.ButtonType, Selector)] = [
                (.closeButton, #selector(NSWindow.performClose(_:))),
                (.miniaturizeButton, #selector(NSWindow.performMiniaturize(_:))),
                (.zoomButton, #selector(NSWindow.toggleFullScreen(_:))),
            ]
            for (_, (type, action)) in kinds.enumerated() {
                guard let button = NSWindow.standardWindowButton(type, for: window.styleMask) else { continue }
                button.target = window
                button.action = action

                let dotSize: CGFloat = 12
                let dot = NSView(frame: NSRect(x: 0, y: 0, width: dotSize, height: dotSize))
                dot.wantsLayer = true
                dot.layer?.cornerRadius = dotSize * 0.5
                addSubview(dot)
                monoDots.append(dot)

                addSubview(button)
                buttons.append(button)
            }

            layoutButtonPositions()
            syncAppearance(animated: false)

            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
                observers.append(NotificationCenter.default.addObserver(
                    forName: name, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.redrawButtons() }
                })
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: self
            ))
        }

        override func mouseEntered(with event: NSEvent) { pointerMoved(event) }
        override func mouseMoved(with event: NSEvent) { pointerMoved(event) }
        override func mouseExited(with event: NSEvent) { setPointerInside(false) }

        private func pointerMoved(_ event: NSEvent) {
            guard let first = buttons.first, let last = buttons.last else { return }
            setPointerInside(first.frame.union(last.frame).insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)))
        }

        private func setPointerInside(_ inside: Bool) {
            guard inside != pointerInside else { return }
            pointerInside = inside
            redrawButtons()
        }

        func layoutButtonPositions() {
            let originX: CGFloat = isCompactWidth ? 7 : WindowLights.origin.x
            let spacing: CGFloat = isCompactWidth ? 18 : WindowLights.spacing
            let dotSize: CGFloat = 12
            for (index, button) in buttons.enumerated() {
                let origin = NSPoint(x: originX + CGFloat(index) * spacing, y: WindowLights.origin.y)
                button.setFrameOrigin(origin)
                if index < monoDots.count {
                    monoDots[index].frame = NSRect(
                        x: origin.x + (button.frame.width - dotSize) * 0.5,
                        y: origin.y + (button.frame.height - dotSize) * 0.5,
                        width: dotSize,
                        height: dotSize
                    )
                }
            }
        }

        func syncAppearance(animated: Bool = false) {
            let showNative = pointerInside || !monoAtRest
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
            let dotAlpha: CGFloat = isWindowActive ? (isDark ? 0.16 : 0.14) : (isDark ? 0.08 : 0.07)
            let dotColor = (isDark ? NSColor.white : NSColor.black).withAlphaComponent(dotAlpha).cgColor

            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    for dot in monoDots {
                        dot.layer?.backgroundColor = dotColor
                        dot.animator().alphaValue = showNative ? 0 : 1
                    }
                    for button in buttons {
                        button.animator().alphaValue = showNative ? 1 : 0.001
                    }
                }
            } else {
                for dot in monoDots {
                    dot.layer?.backgroundColor = dotColor
                    dot.alphaValue = showNative ? 0 : 1
                }
                for button in buttons {
                    button.alphaValue = showNative ? 1 : 0.001
                }
            }
        }

        private func redrawButtons() {
            syncAppearance(animated: true)
            for button in buttons {
                if let cell = button.cell { button.updateCell(cell) }
                button.needsDisplay = true
            }
        }

        @objc func _mouseInGroup(_ button: NSButton) -> Bool { pointerInside }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}
