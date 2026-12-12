//
//  MiniPlayer.swift
//  dino
//
//  Zen-style compact media peek card above the sidebar footer.
//

import SwiftUI

struct MiniPlayer: View {
    @ObservedObject var store: BrowserStore

    var body: some View {
        if let tab = store.miniPlayerTab {
            MiniPlayerCard(tab: tab) {
                store.selectTab(id: tab.id)
            }
            .id(tab.id)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .move(edge: .bottom)),
                removal: .opacity
            ))
        }
    }
}

private struct MiniPlayerCard: View {
    @ObservedObject var tab: Tab
    let onSelectTab: () -> Void

    @State private var isHovering = false
    @State private var isHoveringPlay = false
    @State private var isHoveringMute = false

    private var site: String {
        let host = tab.url?.host ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private var displayTitle: String {
        let raw = tab.title
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - YouTube", " — YouTube", " - Spotify", " | Spotify", " - SoundCloud", " - Twitch"] {
            if cleaned.hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count))
                break
            }
        }
        return cleaned.isEmpty ? site : cleaned
    }

    private var isActivelyPlaying: Bool {
        tab.isPlayingAudio && !tab.isAudioPausedByPlayer
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        VStack(spacing: 0) {
            HStack(spacing: 9) {
                // Favicon / audio emblem
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.accent.opacity(isActivelyPlaying ? 0.16 : 0.10))
                        .frame(width: 28, height: 28)

                    if let fav = tab.favicon {
                        Image(nsImage: fav)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 16, height: 16)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Image(systemName: isActivelyPlaying ? "waveform" : "music.note")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(displayTitle)
                        .font(Theme.font(size: 12, weight: .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(isActivelyPlaying ? Theme.accent : Theme.faint)
                            .frame(width: 5, height: 5)
                        Text(tab.isAudioMuted ? "\(site) · Muted" : site)
                            .font(Theme.font(size: 10.5))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isHovering {
                    Button(action: { tab.toggleMute() }) {
                        Image(systemName: tab.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tab.isAudioMuted ? Theme.accent : (isHoveringMute ? Theme.ink : Theme.muted))
                            .frame(width: 24, height: 24)
                            .background(
                                Circle().fill(isHoveringMute ? Theme.chromeHover : Color.clear)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .onHover { isHoveringMute = $0 }
                    .help(tab.isAudioMuted ? "Unmute Tab" : "Mute Tab")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                Button(action: { tab.toggleMediaPlayback() }) {
                    Image(systemName: isActivelyPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHoveringPlay ? Theme.accent : Theme.ink)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(isHoveringPlay ? Theme.accent.opacity(0.16) : Theme.chromeHover.opacity(0.65))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(ZenPressableButtonStyle())
                .onHover { isHoveringPlay = $0 }
                .help(isActivelyPlaying ? "Pause Media" : "Play Media")
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)

            // Subtle ambient equalizer / progress accent line on hover or playback
            if isActivelyPlaying || isHovering {
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.accent.opacity(isActivelyPlaying ? 0.72 : 0.35))
                        .frame(width: isActivelyPlaying ? geo.size.width * 0.62 : geo.size.width * 0.25, height: 2)
                        .padding(.horizontal, 10)
                }
                .frame(height: 3)
                .padding(.bottom, 3)
                .transition(.opacity)
            }
        }
        .background(
            shape.fill(isHovering ? Theme.chromeHover : Theme.chromeFill)
        )
        .overlay(
            shape.strokeBorder(isHovering ? Theme.borderHover : Theme.border, lineWidth: 1)
        )
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) {
                isHovering = hovering
            }
        }
        .onTapGesture {
            onSelectTab()
        }
    }
}
