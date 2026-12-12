//
//  WindowDragArea.swift
//  dino
//
//  Created by tarun on 10/10/26.
//

import SwiftUI
import AppKit

/// An AppKit view that supports native window dragging and double-click to zoom.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

final class DragNSView: NSView {
    private static var sizedWindows: Set<ObjectIdentifier> = []

    override var mouseDownCanMoveWindow: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = window else { return }

        let key = ObjectIdentifier(window)
        if !Self.sizedWindows.contains(key) {
            Self.sizedWindows.insert(key)
            window.setContentSize(NSSize(width: 1180, height: 780))
            window.center()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window = window else { return }
        if (window.firstResponder as? NSTextView)?.isFieldEditor == true {
            window.makeFirstResponder(nil)
        }

        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize":
                window.performMiniaturize(nil)
            case "None":
                break
            default:
                window.performZoom(nil)
            }
        } else {
            window.performDrag(with: event)
        }
    }
}
