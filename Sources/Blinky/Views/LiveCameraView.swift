import AVKit
import BlinkyCore
import SwiftUI

struct LiveCameraView: View {
    @ObservedObject var store: AppStore
    let camera: BlinkCamera
    @State private var player: AVPlayer?
    @State private var failureObservation: NSKeyValueObservation?
    @State private var isPointerOverVideo = false
    @FocusState private var isLiveControlFocused: Bool

    private var session: LiveSession? {
        store.liveCameraID == camera.id ? store.liveSession : nil
    }

    private var isConnecting: Bool {
        store.liveCameraID == camera.id && store.isStartingLive
    }

    private var canStopLive: Bool { session != nil || isConnecting }

    var body: some View {
        ZStack {
            if let player, session != nil {
                LivePlayerView(player: player) { isHovering in
                    if isPointerOverVideo != isHovering { isPointerOverVideo = isHovering }
                }
            } else {
                CameraImage(camera: camera, isDemo: store.isDemo, language: store.language)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(.black.opacity(0.03))
        .overlay {
            VStack(spacing: 12) {
                if isConnecting {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                        Text(store.text("Conectando con la cámara…"))
                            .font(.subheadline)
                    }
                }
                liveControl
            }
            .padding(isConnecting ? 16 : 0)
            .background {
                if isConnecting {
                    RoundedRectangle(cornerRadius: 16).fill(.regularMaterial)
                }
            }
        }
        .onChange(of: session?.sessionID) { _, _ in
            isPointerOverVideo = false
            updatePlayer()
        }
        .onAppear { updatePlayer() }
        .onDisappear {
            player?.pause()
            failureObservation = nil
            player = nil
            Task { await store.stopLive() }
        }
    }

    private var liveControl: some View {
        let isVisible = session == nil || isConnecting || isPointerOverVideo || isLiveControlFocused
        let title = store.text(canStopLive ? "Detener directo" : "Iniciar directo")
        let symbol = isConnecting ? "xmark" : (canStopLive ? "pause.fill" : "play.fill")

        return Button {
            Task {
                if canStopLive {
                    await store.stopLive()
                } else {
                    await store.startLive(camera)
                }
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.black.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18)))
                .opacity(isVisible ? 1 : 0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focused($isLiveControlFocused)
        .allowsHitTesting(isVisible)
        .disabled(store.isBusy && !canStopLive)
        .accessibilityLabel(title)
        .help(title)
    }

    private func updatePlayer() {
        player?.pause()
        failureObservation = nil
        guard let session, let url = session.playbackURL else { player = nil; return }
        let sessionID = session.sessionID
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 1
        failureObservation = item.observe(\.status, options: [.new]) { item, _ in
            if item.status == .failed {
                Task { @MainActor in await store.livePlaybackFailed(sessionID: sessionID) }
            }
        }
        player = AVPlayer(playerItem: item)
    }
}

// Use AppKit's player view directly because SwiftUI's VideoPlayer can abort when mounted on macOS.
private struct LivePlayerView: NSViewRepresentable {
    let player: AVPlayer
    let onHover: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onHover: onHover)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        view.allowsVideoFrameAnalysis = false
        view.addTrackingArea(context.coordinator.trackingArea)
        attachPlayer(to: view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        context.coordinator.onHover = onHover
        if view.player !== player { attachPlayer(to: view) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.removeTrackingArea(coordinator.trackingArea)
        view.player = nil
    }

    private func attachPlayer(to view: AVPlayerView) {
        view.player = player
        player.play()
    }

    final class Coordinator: NSResponder {
        var onHover: (Bool) -> Void
        lazy var trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )

        init(onHover: @escaping (Bool) -> Void) {
            self.onHover = onHover
            super.init()
        }

        required init?(coder: NSCoder) { nil }

        override func mouseEntered(with event: NSEvent) { onHover(true) }

        override func mouseMoved(with event: NSEvent) { onHover(true) }

        override func mouseExited(with event: NSEvent) { onHover(false) }
    }
}
