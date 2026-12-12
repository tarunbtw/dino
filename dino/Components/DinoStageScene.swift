//
//  DinoStageScene.swift
//  dino
//
//  Calm Zen-aligned stage backdrop supporting custom static images, animated GIFs,
//  or atmospheric Space-tinted surface on blank tabs.
//

import SwiftUI
import AppKit

struct DinoStageScene: View {
    @ObservedObject private var settings = SettingsStore.shared
    var spaceColorHex: String = "#8AB4F8"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let spaceTint = Theme.spaceColor(spaceColorHex)
            ZStack {
                Theme.page

                // Subtle atmospheric wash harmonizing blank stage with Space accent
                RadialGradient(
                    colors: [
                        spaceTint.opacity(colorScheme == .dark ? 0.10 : 0.08),
                        Color.clear
                    ],
                    center: .top,
                    startRadius: 20,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.72
                )

                if let image = settings.cachedBackdropImage {
                    let imgSize = image.size.width > 0 && image.size.height > 0 ? image.size : proxy.size
                    BackdropImageView(image: image, animates: !reduceMotion)
                        .id(settings.customBackdropPath)
                        .aspectRatio(imgSize, contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()

                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.16), location: 0.0),
                            .init(color: Color.black.opacity(0.26), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Theme.page)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Native NSImageView wrapper enabling hardware-accelerated animated GIF and image playback.
struct BackdropImageView: NSViewRepresentable {
    let image: NSImage
    var animates: Bool = true

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = animates
        view.canDrawSubviewsIntoLayer = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = image
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        if nsView.image !== image {
            nsView.image = image
        }
        if nsView.animates != animates {
            nsView.animates = animates
        }
    }
}
