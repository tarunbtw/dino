//
//  WelcomeView.swift
//  dino
//
//  Zen-styled calm two-column onboarding card with interactive appearance/layout presets and Arc import.
//

import SwiftUI
import AppKit

struct WelcomeView: View {
    @ObservedObject var settings: SettingsStore
    var store: BrowserStore? = nil
    var onComplete: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offersArc: Bool = false
    @State private var arcPlan: ArcImportPlan? = nil
    @State private var isImportingArc: Bool = false
    @State private var hasImportedArc: Bool = false

    @State private var showTitle: Bool = false
    @State private var showSubtitle: Bool = false
    @State private var showAction: Bool = false

    init(settings: SettingsStore, store: BrowserStore? = nil, onComplete: (() -> Void)? = nil) {
        self.settings = settings
        self.store = store
        self.onComplete = onComplete
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        GeometryReader { geo in
            ZStack {
                ZenVisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                    .ignoresSafeArea()

                Theme.frame
                    .opacity(0.62)
                    .ignoresSafeArea()

                RadialGradient(
                    colors: [Theme.accent.opacity(0.24), Theme.accent.opacity(0.05), .clear],
                    center: UnitPoint(x: 0.25, y: 0.25),
                    startRadius: 20,
                    endRadius: 560
                )
                .ignoresSafeArea()

                Image("FirstLightGrain")
                    .resizable(resizingMode: .tile)
                    .opacity(0.06)
                    .blendMode(.overlay)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()

                // Keep macOS window controls & drag strip usable during onboarding
                VStack {
                    HStack {
                        WindowLights(monoAtRest: settings.useMonoWindowControls, isWindowActive: true)
                            .frame(width: Theme.trafficLightsWidth, height: 34)
                            .padding(.top, 8)
                            .padding(.leading, 8)
                        WindowDragArea()
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                    }
                    Spacer()
                }
                .zIndex(10)

                // Responsive Zen two-column split card (fits cleanly inside 640x420+)
                HStack(spacing: 0) {
                // Left column: calm typography + CTA
                VStack(alignment: .leading, spacing: 20) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .shadow(color: Theme.shadowPeek.opacity(0.4), radius: 8, y: 4)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Calm workspace.\nBuilt for flow.")
                            .font(.system(size: 30, weight: .medium, design: .rounded))
                            .tracking(-0.6)
                            .foregroundStyle(Theme.ink)
                            .lineSpacing(2)
                            .opacity(showTitle ? 1 : 0)
                            .offset(y: showTitle ? 0 : 8)

                        Text("Spatial tabs, ambient glass, native extensions, and a calm surface tuned for both humans and AI agents.")
                            .font(Theme.font(size: 13.5))
                            .foregroundStyle(Theme.muted)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .opacity(showSubtitle ? 1 : 0)
                            .offset(y: showSubtitle ? 0 : 6)
                    }

                    Spacer(minLength: 12)

                    if offersArc, let plan = arcPlan {
                        HStack(spacing: 10) {
                            Image(systemName: hasImportedArc ? "checkmark.circle.fill" : "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(hasImportedArc ? .green : Theme.accent)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(hasImportedArc ? "Arc Workspaces Imported" : "Arc Data Found")
                                    .font(Theme.font(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                Text("\(plan.spaces.count) Spaces · \(plan.tabCount) tabs")
                                    .font(Theme.font(size: 11))
                                    .foregroundStyle(Theme.muted)
                            }

                            Spacer()

                            if !hasImportedArc {
                                Button(isImportingArc ? "Importing…" : "Import") {
                                    importArcSpaces()
                                }
                                .font(Theme.font(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Theme.accent, in: Capsule())
                                .buttonStyle(ZenPressableButtonStyle())
                                .disabled(isImportingArc)
                            }
                        }
                        .padding(11)
                        .background(Theme.chromeFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                        .opacity(showAction ? 1 : 0)
                    }

                    Button(action: finish) {
                        HStack(spacing: 8) {
                            Text("Start Browsing")
                                .font(Theme.font(size: 13.5, weight: .semibold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(Theme.accent, in: Capsule())
                        .shadow(color: Theme.accent.opacity(0.32), radius: 12, y: 4)
                    }
                    .buttonStyle(ZenPressableButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .opacity(showAction ? 1 : 0)
                    .offset(y: showAction ? 0 : 6)
                }
                .padding(32)
                .frame(width: 340, alignment: .leading)

                Rectangle()
                    .fill(Theme.border)
                    .frame(width: 1)

                // Right column: Interactive Zen Appearance & Layout configurator
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Look")
                            .font(Theme.font(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.muted)

                        HStack(spacing: 8) {
                            welcomeThemeChip(id: "dark", title: "Dark", frameHex: 0x171717, pageHex: 0x222222)
                            welcomeThemeChip(id: "light", title: "Light", frameHex: 0xECECED, pageHex: 0xFFFFFF)
                            welcomeThemeChip(id: "system", title: "System", frameHex: 0x171717, pageHex: 0xECECED)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Workspace Rail")
                            .font(Theme.font(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.muted)

                        HStack(spacing: 8) {
                            welcomeLayoutChip(mode: .expanded, title: "Expanded")
                            welcomeLayoutChip(mode: .collapsed, title: "Collapsed")
                            welcomeLayoutChip(mode: .compact, title: "Compact")
                        }
                    }

                    // Live miniature window preview
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(settings.theme == "light" ? Color(hex: 0xEAEAEB) : Color(hex: 0x151517))
                            .overlay(
                                LinearGradient(
                                    colors: [Theme.accent.opacity(0.24), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            )

                        HStack(spacing: 8) {
                            if settings.sidebarLayoutMode == .expanded {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.45)).frame(height: 16)
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.chromeHover).frame(height: 12)
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.chromeHover).frame(height: 12)
                                    Spacer()
                                }
                                .padding(8)
                                .frame(width: 78)
                            } else if settings.sidebarLayoutMode == .collapsed {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.accent.opacity(0.45)).frame(height: 14)
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.chromeHover).frame(height: 14)
                                    Spacer()
                                }
                                .padding(6)
                                .frame(width: 28)
                            }

                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(settings.theme == "light" ? Color.white : Color(hex: 0x1E1E20))
                                .overlay(
                                    VStack(spacing: 6) {
                                        Capsule().fill(Theme.accent.opacity(0.45)).frame(width: 64, height: 6)
                                        Capsule().fill(Theme.chromeHover).frame(width: 110, height: 6)
                                    }
                                )
                        }
                        .padding(10)
                    }
                    .frame(height: 148)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                    .animation(Theme.Motion.compactSpring, value: settings.sidebarLayoutModeRaw)
                    .animation(Theme.Motion.compactSpring, value: settings.theme)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Theme.page.opacity(0.45))
            }
            .frame(width: min(760, max(580, geo.size.width - 40)), height: min(460, max(350, geo.size.height - 64)))
            .background {
                CommandBarGlass(shape: shape, color: Theme.accent)
            }
            .clipShape(shape)
            .shadow(color: Theme.shadowPeek, radius: 32, y: 12)
            }
        }
        .onAppear {
            if reduceMotion {
                showTitle = true
                showSubtitle = true
                showAction = true
            } else {
                withAnimation(Theme.Motion.overlay) { showTitle = true }
                withAnimation(Theme.Motion.overlay.delay(0.1)) { showSubtitle = true }
                withAnimation(Theme.Motion.overlay.delay(0.18)) { showAction = true }
            }
            Task { await detectArc() }
        }
    }

    private func welcomeThemeChip(id: String, title: String, frameHex: UInt32, pageHex: UInt32) -> some View {
        let selected = settings.theme == id
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            settings.theme = id
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(
                        id == "system"
                        ? AnyShapeStyle(LinearGradient(colors: [Color(hex: frameHex), Color(hex: pageHex)], startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color(hex: pageHex))
                    )
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Theme.border, lineWidth: 1))
                Text(title)
                    .font(Theme.font(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Theme.ink : Theme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(shape.fill(selected ? Theme.accent.opacity(0.15) : Theme.chromeFill))
            .overlay(shape.strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .buttonStyle(ZenPressableButtonStyle())
    }

    private func welcomeLayoutChip(mode: SettingsStore.SidebarLayoutMode, title: String) -> some View {
        let selected = settings.sidebarLayoutMode == mode
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            settings.sidebarLayoutMode = mode
        } label: {
            Text(title)
                .font(Theme.font(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Theme.ink : Theme.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(shape.fill(selected ? Theme.accent.opacity(0.15) : Theme.chromeFill))
                .overlay(shape.strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .buttonStyle(ZenPressableButtonStyle())
    }

    private func detectArc() async {
        let stage = await ArcImportService.shared.readArc()
        if case .ready(let plan) = stage {
            self.arcPlan = plan
            self.offersArc = true
        }
    }

    private func importArcSpaces() {
        guard let plan = arcPlan, let store = store, !isImportingArc else { return }
        isImportingArc = true
        ArcImportService.shared.apply(plan: plan, into: store)
        hasImportedArc = true
        isImportingArc = false
    }

    private func finish() {
        withAnimation(Theme.Motion.overlay) {
            settings.hasCompletedOnboarding = true
            onComplete?()
        }
    }
}
