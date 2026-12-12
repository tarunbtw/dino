//
//  Door.swift
//  dino
//
//  HeroUI-aligned compact icon button (28x28) for sidebar controls.
//

import SwiftUI

struct Door: View {
    let icon: String
    var on: Bool = false
    var help: String = ""
    let action: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(on ? Theme.ink : (isHovering ? Theme.ink : Theme.muted))
                .frame(width: 26, height: 26)
                .background(
                    shape.fill(on ? Theme.chromeActive : (isHovering ? Theme.chromeHover : Color.clear))
                )
                .contentShape(shape)
        }
        .buttonStyle(ZenPressableButtonStyle())
        .onHover { isHovering = $0 }
        .animation(Theme.Motion.hover, value: isHovering)
        .help(help)
    }
}
