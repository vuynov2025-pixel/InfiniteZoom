import SwiftUI
import UIKit

struct ZoomView: View {
    @State private var state = CameraState()
    @State private var transitions = 0
    @State private var pinchBase: (zoom: CGFloat, pan: CGSize)?
    @State private var lastMagnification: CGFloat = 1
    @State private var lastDrag: CGSize = .zero

    @State private var collapsing = false
    @State private var snapshot: UIImage?
    @State private var speckShown = false
    @State private var collapseProgress: CGFloat = 0

    @State private var hintVisible = false
    @State private var labelVisible = false
    @AppStorage("infinitezoom.hintShown") private var hintStored = false

    private let maxZoom: CGFloat = 90

    private var cyclesCompleted: Int { transitions / 2 }
    private var limitReached: Bool { cyclesCompleted >= Gallery.cyclesLimit }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Color.black.ignoresSafeArea()

                Canvas { context, canvasSize in
                    FrameRenderer.draw(&context, size: canvasSize, level: state.level, zoom: state.zoom, pan: state.pan)
                }
                .ignoresSafeArea()

                if let snapshot {
                    Image(uiImage: snapshot)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(collapseScale(size: size), anchor: .center)
                        .position(x: collapseX(size: size), y: collapseY(size: size))
                        .opacity(speckShown ? 1 : 0)
                        .allowsHitTesting(false)
                }

                if hintVisible {
                    Text("Приблизь палец")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(.black.opacity(0.5), in: Capsule())
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }

                if labelVisible {
                    VStack {
                        Spacer()
                        Text("Дальше не приближай")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.42), in: Capsule())
                            .padding(.bottom, 30)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.004)
                    .onChanged { value in handleMagnify(value, size: size) }
                    .onEnded { _ in pinchBase = nil }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in handleDrag(value, size: size) }
                    .onEnded { _ in lastDrag = .zero }
            )
            .onAppear { startHintIfNeeded() }
            .animation(.easeInOut(duration: 0.35), value: labelVisible)
            .animation(.easeInOut(duration: 0.4), value: hintVisible)
        }
        .background(Color.black)
        .persistentSystemOverlays(.hidden)
    }

    // MARK: - Gestures

    private func handleMagnify(_ value: MagnifyGesture.Value, size: CGSize) {
        guard !collapsing, size.width > 0 else { return }
        if pinchBase == nil {
            pinchBase = (state.zoom, state.pan)
            lastMagnification = 1
        }
        guard let base = pinchBase else { return }
        lastMagnification = value.magnification
        let anchor = CGPoint(x: value.startAnchor.x * size.width, y: value.startAnchor.y * size.height)
        let target = base.zoom * value.magnification

        if target < 1 - 0.0005 {
            if state.level > 0 {
                applyZoom(to: 1, anchor: anchor, startZoom: base.zoom, startPan: base.pan, size: size, allowTransitions: false)
                goBack(size: size)
                pinchBase = (state.zoom / max(lastMagnification, 0.0001), state.pan)
                return
            }
            applyZoom(to: 1, anchor: anchor, startZoom: base.zoom, startPan: base.pan, size: size, allowTransitions: true)
            return
        }

        applyZoom(to: min(target, maxZoom), anchor: anchor, startZoom: base.zoom, startPan: base.pan, size: size, allowTransitions: true)
    }

    private func applyZoom(to target: CGFloat, anchor: CGPoint, startZoom: CGFloat, startPan: CGSize, size: CGSize, allowTransitions: Bool) {
        let spec = Gallery.spec(level: state.level)
        let cover = ZoomMath.coverOrigin(spec.pixel, size)
        let zoom = min(max(target, 1), maxZoom)
        let k = zoom / max(startZoom, 0.0001)
        let originX = anchor.x + (cover.x + startPan.width - anchor.x) * k
        let originY = anchor.y + (cover.y + startPan.height - anchor.y) * k
        var pan = CGSize(width: originX - cover.x, height: originY - cover.y)
        pan = ZoomMath.clampPan(pan, spec: spec, size: size, zoom: zoom)
        state.zoom = zoom
        state.pan = pan
        if allowTransitions { checkForward(size: size) }
    }

    private func handleDrag(_ value: DragGesture.Value, size: CGSize) {
        guard !collapsing else { return }
        let dx = value.translation.width - lastDrag.width
        let dy = value.translation.height - lastDrag.height
        lastDrag = value.translation
        let spec = Gallery.spec(level: state.level)
        var pan = CGSize(width: state.pan.width + dx, height: state.pan.height + dy)
        pan = ZoomMath.clampPan(pan, spec: spec, size: size, zoom: state.zoom)
        state.pan = pan
    }

    // MARK: - Transitions

    private func checkForward(size: CGSize) {
        guard !collapsing, ZoomLogic.hotspotCoversViewport(state, size: size) else { return }

        if state.level % 2 == 0 && limitReached {
            collapse(size: size)
            return
        }

        guard let next = ZoomLogic.forward(state, size: size) else { return }
        state = next
        transitions += 1
        if let base = pinchBase {
            pinchBase = (state.zoom / max(lastMagnification, 0.0001), state.pan)
            _ = base
        }
        if limitReached && state.level % 2 == 0 {
            labelVisible = true
        }
    }

    private func goBack(size: CGSize) {
        guard let prev = ZoomLogic.back(state, size: size) else { return }
        state = prev
        transitions = max(transitions - 1, 0)
        if transitions < Gallery.cyclesLimit * 2 {
            labelVisible = false
        }
    }

    // MARK: - Collapse

    @MainActor
    private func collapse(size: CGSize) {
        guard !collapsing else { return }
        snapshot = snapshotFrame(size: size)
        collapsing = true
        labelVisible = false
        pinchBase = nil
        state = CameraState()
        transitions = 0
        collapseProgress = 0
        speckShown = true
        withAnimation(.easeIn(duration: 0.75)) {
            collapseProgress = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75 + 1.3) {
            withAnimation(.easeOut(duration: 0.35)) {
                speckShown = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
                snapshot = nil
                collapseProgress = 0
                collapsing = false
                transitions = 0
            }
        }
    }

    @MainActor
    private func snapshotFrame(size: CGSize) -> UIImage? {
        let current = state
        let content = Canvas { context, canvasSize in
            FrameRenderer.draw(&context, size: canvasSize, level: current.level, zoom: current.zoom, pan: current.pan)
        }
        .frame(width: size.width, height: size.height)
        .background(Color.black)

        let renderer = ImageRenderer(content: content)
        renderer.scale = UIScreen.main.scale
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private func collapseScale(size: CGSize) -> CGFloat {
        let finalScale = max(16 / max(size.width, 1), 0.001)
        return 1 - (1 - finalScale) * collapseProgress
    }

    private func collapsePoint(size: CGSize) -> CGPoint {
        let spec = Gallery.photoB
        let base = ZoomMath.coverScale(spec.pixel, size)
        let cover = ZoomMath.coverOrigin(spec.pixel, size)
        return CGPoint(
            x: cover.x + Gallery.jacketPoint.x * spec.pixel.width * base,
            y: cover.y + Gallery.jacketPoint.y * spec.pixel.height * base
        )
    }

    private func collapseX(size: CGSize) -> CGFloat {
        let point = collapsePoint(size: size)
        return size.width / 2 + (point.x - size.width / 2) * collapseProgress
    }

    private func collapseY(size: CGSize) -> CGFloat {
        let point = collapsePoint(size: size)
        return size.height / 2 + (point.y - size.height / 2) * collapseProgress
    }

    // MARK: - Hint

    private func startHintIfNeeded() {
        guard !hintStored else { return }
        hintStored = true
        hintVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            withAnimation(.easeOut(duration: 0.6)) {
                hintVisible = false
            }
        }
    }
}
