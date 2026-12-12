//
//  HitlBannerView.swift
//  dino
//
//  Created by tarun on 15/10/26.
//

import SwiftUI

/// Elegant in-browser Human-in-the-Loop notification banner.
/// Alerts the user when Cloudflare Turnstile, reCAPTCHA, or 2FA is present,
/// and automatically monitors the DOM to resume tasks the moment the challenge clears.
struct HitlBannerView: View {
    @ObservedObject var tab: Tab
    @State private var isChecking: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Security Check Required")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink)

                    if let type = tab.hitlChallengeType {
                        Text("• \(type)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }

                Text("Complete the check directly in the page. Dino will automatically resume.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }

            Spacer()

            HStack(spacing: 8) {
                Button(action: {
                    Task {
                        isChecking = true
                        let status = await tab.checkHitlStatus()
                        if status.resolved {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                                tab.isHitlActive = false
                                tab.hitlChallengeType = nil
                            }
                        }
                        isChecking = false
                    }
                }) {
                    HStack(spacing: 4) {
                        if isChecking {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text("Check & Resume")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.orange.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button(action: {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        tab.isHitlActive = false
                        tab.hitlChallengeType = nil
                    }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 22)
                        .background(Theme.hover, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss Banner")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            ZenVisualEffectView(material: .hudWindow, blendingMode: .withinWindow)
                .overlay(Theme.chromeFill)
        }
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(Color.orange.opacity(0.3)),
            alignment: .bottom
        )
        .task(id: tab.isHitlActive) {
            while !Task.isCancelled && tab.isHitlActive {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, tab.isHitlActive, !isChecking else { continue }
                isChecking = true
                let status = await tab.checkHitlStatus()
                if status.resolved {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        tab.isHitlActive = false
                        tab.hitlChallengeType = nil
                    }
                }
                isChecking = false
            }
        }
    }
}

