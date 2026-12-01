import AVFoundation
import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI

// MARK: - First-Launch Intro Video & Full Disk Access Onboarding Flow

public struct OnboardingFlowView: View {
    @ObservedObject var coordinator: OnboardingCoordinator

    public init(coordinator: OnboardingCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            if coordinator.currentStep == .introVideo {
                IntroVideoPlayerView {
                    coordinator.advanceFromVideo()
                }
                .ignoresSafeArea()
                .onTapGesture {
                    coordinator.advanceFromVideo()
                }
                .transition(.opacity)
            } else {
                fullDiskAccessOnboardingScreen(
                    isGranted: coordinator.currentStep == .fullDiskAccessGranted
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fullDiskAccessOnboardingScreen(isGranted: Bool) -> some View {
        let accent = isGranted ? Palette.hex(0x22C78E) : Palette.hex(0x3898FF)
        let secondary = isGranted ? Palette.hex(0x0B7A58) : Palette.hex(0x0066CC)

        return ZStack {
            ZStack {
                Palette.hex(0x050E24)

                RadialGradient(
                    colors: [
                        Palette.hex(0x0D285E),
                        Palette.hex(0x08183A),
                        Palette.hex(0x050E24),
                    ],
                    center: UnitPoint(x: 0.28, y: 0.50),
                    startRadius: 20,
                    endRadius: 680
                )

                RadialGradient(
                    colors: [
                        accent.opacity(0.28),
                        Color.clear,
                    ],
                    center: .top,
                    startRadius: 10,
                    endRadius: 480
                )
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(nsImage: IconCatalog.appBrandImage(size: 48))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 22, height: 22)
                    HStack(spacing: 0) {
                        Text("Clar")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(.white)
                        Text("ify")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(Palette.hex(0x3898FF))
                    }
                }
                .padding(.top, 26)

                Spacer()

                HStack(alignment: .center, spacing: 56) {
                    VStack(spacing: 22) {
                        VStack(spacing: 12) {
                            fdaFeaturePill("Scan protected folders")
                                .offset(x: -36)

                            HStack(spacing: 14) {
                                fdaFeaturePill("Measure your Trash")
                                fdaFeaturePill("Compact Mail’s index")
                            }
                        }

                        ZStack {
                            Circle()
                                .strokeBorder(accent.opacity(0.22), lineWidth: 1.5)
                                .frame(width: 248, height: 248)

                            Circle()
                                .strokeBorder(
                                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 7])
                                )
                                .foregroundColor(Color.white.opacity(0.22))
                                .frame(width: 196, height: 196)

                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [accent.opacity(0.32), Color.clear],
                                        center: .center,
                                        startRadius: 8,
                                        endRadius: 110
                                    )
                                )
                                .frame(width: 220, height: 220)

                            IconTileBadge(
                                symbol: IconCatalog.onboardingFullDiskAccessSymbol(granted: isGranted),
                                primary: accent,
                                secondary: secondary,
                                size: 96
                            )
                            .shadow(color: accent.opacity(0.45), radius: 18, x: 0, y: 8)
                        }
                        .frame(width: 340, height: 280)
                        .id(isGranted)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    .frame(width: 420)

                    VStack(alignment: .leading, spacing: 16) {
                        Text(isGranted ? "Full Disk Access\nGranted!" : "Grant Full Disk Access")
                            .font(.system(size: 38, weight: .regular))
                            .foregroundColor(.white)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(
                            isGranted
                                ? "Clarify can now read the folders macOS protects,\nsuch as the Trash and Mail’s data."
                                : "Allow Clarify to read the folders macOS protects, such as\nthe Trash and Mail’s data, so its scans can find junk,\nduplicates and large files there."
                        )
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.76))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 430, alignment: .leading)
                }
                .padding(.bottom, 18)

                Spacer()

                HStack(spacing: 22) {
                    Spacer()

                    if isGranted {
                        Button {
                            coordinator.beginAfterGrantTapped()
                        } label: {
                            Text("Begin")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Palette.hex(0x0071E3))
                                )
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            coordinator.skipForNowTapped()
                        } label: {
                            Text("Skip for Now")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            coordinator.grantFullDiskAccessTapped()
                        } label: {
                            Text("Grant Full Disk Access")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .frame(height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Palette.hex(0x0071E3))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 34)
                .padding(.bottom, 26)
            }
        }
    }

    private func fdaFeaturePill(_ title: String) -> some View {
        Text(title.translated)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.18),
                                Palette.hex(0x0F2654).opacity(0.65),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.48),
                                Color.white.opacity(0.12),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.0
                    )
            )
    }
}

// MARK: - Full-Window Native AVPlayer Layer for IntroVideo.mp4

private struct IntroVideoPlayerView: NSViewRepresentable {
    let onFinished: () -> Void

    func makeNSView(context: Context) -> IntroVideoNSView {
        let view = IntroVideoNSView()
        view.onFinished = onFinished
        view.startPlayback()
        return view
    }

    func updateNSView(_ nsView: IntroVideoNSView, context: Context) {
        nsView.onFinished = onFinished
    }

    final class IntroVideoNSView: NSView {
        var onFinished: (() -> Void)?
        private var player: AVPlayer?
        private let playerLayer = AVPlayerLayer()
        private var endObserver: NSObjectProtocol?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor(srgbRed: 0.02, green: 0.05, blue: 0.14, alpha: 1.0).cgColor
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        func startPlayback() {
            guard let videoURL = AssetLoader.shared.introVideoURL else {
                DispatchQueue.main.async { [weak self] in
                    self?.onFinished?()
                }
                return
            }

            let item = AVPlayerItem(url: videoURL)
            let avPlayer = AVPlayer(playerItem: item)
            self.player = avPlayer
            self.playerLayer.player = avPlayer

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFinished?()
                }
            }

            avPlayer.play()
        }

        isolated deinit {
            if let endObserver {
                NotificationCenter.default.removeObserver(endObserver)
            }
            player?.pause()
        }
    }
}
