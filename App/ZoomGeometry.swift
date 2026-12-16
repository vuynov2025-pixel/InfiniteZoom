import SwiftUI
import UIKit

enum HotspotShape {
    case thumbprint
    case lens
}

struct PhotoSpec {
    let asset: String
    let hotspot: CGRect
    let shape: HotspotShape

    var pixel: CGSize {
        if let image = UIImage(named: asset) {
            return image.size
        }
        return CGSize(width: 960, height: 1280)
    }

    var hotspotPx: CGRect {
        let size = pixel
        return CGRect(
            x: hotspot.minX * size.width,
            y: hotspot.minY * size.height,
            width: hotspot.width * size.width,
            height: hotspot.height * size.height
        )
    }
}

enum Gallery {
    /// Фото B — улыбка и поднятый большой палец.
    static let photoB = PhotoSpec(
        asset: "photo_b",
        hotspot: CGRect(x: 0.465, y: 0.585, width: 0.095, height: 0.115),
        shape: .thumbprint
    )

    /// Фото A — суровый взгляд, очки, карта на фоне.
    static let photoA = PhotoSpec(
        asset: "photo_a",
        hotspot: CGRect(x: 0.51, y: 0.36, width: 0.17, height: 0.105),
        shape: .lens
    )

    static func spec(level: Int) -> PhotoSpec {
        level % 2 == 0 ? photoB : photoA
    }

    /// Нормализованная точка на куртке фото B, куда сворачивается кадр.
    static let jacketPoint = CGPoint(x: 0.30, y: 0.60)
    static let cyclesLimit = 5
    static let maxDepth = 4
}

struct CameraState: Equatable {
    var level: Int = 0
    var zoom: CGFloat = 1
    var pan: CGSize = .zero
}

enum ZoomMath {
    static func coverScale(_ pixel: CGSize, _ size: CGSize) -> CGFloat {
        max(size.width / pixel.width, size.height / pixel.height)
    }

    static func coverOrigin(_ pixel: CGSize, _ size: CGSize) -> CGPoint {
        let scale = coverScale(pixel, size)
        return CGPoint(
            x: (size.width - pixel.width * scale) / 2,
            y: (size.height - pixel.height * scale) / 2
        )
    }

    /// Хотспот в координатах экрана (pt).
    static func hotspotScreenRect(spec: PhotoSpec, size: CGSize, zoom: CGFloat, pan: CGSize) -> CGRect {
        let scale = coverScale(spec.pixel, size) * zoom
        let cover = coverOrigin(spec.pixel, size)
        let origin = CGPoint(x: cover.x + pan.width, y: cover.y + pan.height)
        let hotspot = spec.hotspotPx
        return CGRect(
            x: hotspot.minX * scale + origin.x,
            y: hotspot.minY * scale + origin.y,
            width: hotspot.width * scale,
            height: hotspot.height * scale
        )
    }

    /// Зум, при котором хотспот полностью закрывает экран.
    static func coverZoom(level: Int, size: CGSize) -> CGFloat {
        let spec = Gallery.spec(level: level)
        let base = coverScale(spec.pixel, size)
        let hotspot = spec.hotspotPx
        let needed = max(size.width / hotspot.width, size.height / hotspot.height)
        return needed / base
    }

    /// Плавное раскрытие вложенного фото: 0 при zoom = 1, 1 перед переходом.
    static func revealProgress(zoom: CGFloat, level: Int, size: CGSize) -> CGFloat {
        let zCover = max(Double(coverZoom(level: level, size: size)), 1.0001)
        let z = max(Double(zoom), 1.0)
        let denom = Foundation.log(zCover)
        guard denom > 0.0001 else { return zoom >= 1 ? 1 : 0 }
        let t = Foundation.log(z) / denom
        let lower = 0.16
        let upper = 0.86
        let p = min(max((t - lower) / (upper - lower), 0), 1)
        return CGFloat(p * p * (3 - 2 * p))
    }

    /// Не даём фото «уехать» — оно всегда закрывает весь экран.
    static func clampPan(_ pan: CGSize, spec: PhotoSpec, size: CGSize, zoom: CGFloat) -> CGSize {
        let scale = coverScale(spec.pixel, size) * max(zoom, 1)
        let cover = coverOrigin(spec.pixel, size)
        let lowX = size.width - spec.pixel.width * scale - cover.x
        let highX = -cover.x
        let lowY = size.height - spec.pixel.height * scale - cover.y
        let highY = -cover.y
        return CGSize(
            width: min(max(pan.width, lowX), highX),
            height: min(max(pan.height, lowY), highY)
        )
    }
}

enum ZoomLogic {
    /// Переход вперёд: продолжаем ровно тот кадр, который был нарисован внутри хотспота.
    static func forward(_ state: CameraState, size: CGSize) -> CameraState? {
        let cur = Gallery.spec(level: state.level)
        let next = Gallery.spec(level: state.level + 1)
        let scale = ZoomMath.coverScale(cur.pixel, size) * state.zoom
        let cover = ZoomMath.coverOrigin(cur.pixel, size)
        let origin = CGPoint(x: cover.x + state.pan.width, y: cover.y + state.pan.height)
        let hotspot = cur.hotspotPx
        let fit = max(hotspot.width / next.pixel.width, hotspot.height / next.pixel.height)
        let drawSize = CGSize(width: next.pixel.width * fit, height: next.pixel.height * fit)
        let drawOrigin = CGPoint(x: hotspot.midX - drawSize.width / 2, y: hotspot.midY - drawSize.height / 2)

        let nextScale = fit * scale
        let nextOrigin = CGPoint(x: drawOrigin.x * scale + origin.x, y: drawOrigin.y * scale + origin.y)
        let nextBase = ZoomMath.coverScale(next.pixel, size)
        let nextCover = ZoomMath.coverOrigin(next.pixel, size)
        let zoom = max(nextScale / nextBase, 1)
        var pan = CGSize(width: nextOrigin.x - nextCover.x, height: nextOrigin.y - nextCover.y)
        pan = ZoomMath.clampPan(pan, spec: next, size: size, zoom: zoom)
        return CameraState(level: state.level + 1, zoom: zoom, pan: pan)
    }

    static func hotspotCoversViewport(_ state: CameraState, size: CGSize) -> Bool {
        let spec = Gallery.spec(level: state.level)
        let rect = ZoomMath.hotspotScreenRect(spec: spec, size: size, zoom: state.zoom, pan: state.pan)
        let eps: CGFloat = 0.5
        return rect.minX <= eps && rect.minY <= eps
            && rect.maxX >= size.width - eps && rect.maxY >= size.height - eps
    }

    /// Переход назад: картинка снова забирается внутрь хотспота предыдущего кадра.
    static func back(_ state: CameraState, size: CGSize) -> CameraState? {
        guard state.level > 0 else { return nil }
        let cur = Gallery.spec(level: state.level)
        let prev = Gallery.spec(level: state.level - 1)
        let curScale = ZoomMath.coverScale(cur.pixel, size) * 1.0
        let curCover = ZoomMath.coverOrigin(cur.pixel, size)
        let curOrigin = CGPoint(x: curCover.x + state.pan.width, y: curCover.y + state.pan.height)

        let hotspot = prev.hotspotPx
        let fit = max(hotspot.width / cur.pixel.width, hotspot.height / cur.pixel.height)
        let drawSize = CGSize(width: cur.pixel.width * fit, height: cur.pixel.height * fit)
        let drawOrigin = CGPoint(x: hotspot.midX - drawSize.width / 2, y: hotspot.midY - drawSize.height / 2)

        let prevScale = curScale / fit
        let prevBase = ZoomMath.coverScale(prev.pixel, size)
        let zoom = prevScale / prevBase
        let prevCover = ZoomMath.coverOrigin(prev.pixel, size)
        let prevOrigin = CGPoint(x: curOrigin.x - drawOrigin.x * prevScale, y: curOrigin.y - drawOrigin.y * prevScale)
        var pan = CGSize(width: prevOrigin.x - prevCover.x, height: prevOrigin.y - prevCover.y)
        pan = ZoomMath.clampPan(pan, spec: prev, size: size, zoom: zoom)
        return CameraState(level: state.level - 1, zoom: zoom, pan: pan)
    }
}

enum FrameRenderer {
    static func draw(_ context: inout GraphicsContext, size: CGSize, level: Int, zoom: CGFloat, pan: CGSize) {
        let spec = Gallery.spec(level: level)
        let scale = ZoomMath.coverScale(spec.pixel, size) * zoom
        let cover = ZoomMath.coverOrigin(spec.pixel, size)
        let origin = CGPoint(x: cover.x + pan.width, y: cover.y + pan.height)
        context.drawLayer { layer in
            layer.translateBy(x: origin.x, y: origin.y)
            layer.scaleBy(x: scale, y: scale)
            drawContent(&layer, level: level, localZoom: zoom, screenScale: scale, screenSize: size, depth: 0)
        }
    }

    /// Рисует фото уровня и рекурсивно вложенные в его хотспоты фотографии.
    /// Координаты внутри слоя — пиксели фото текущего уровня.
    static func drawContent(_ ctx: inout GraphicsContext, level: Int, localZoom: CGFloat, screenScale: CGFloat, screenSize: CGSize, depth: Int) {
        let spec = Gallery.spec(level: level)
        ctx.draw(Image(spec.asset), in: CGRect(origin: .zero, size: spec.pixel))
        guard depth < Gallery.maxDepth else { return }

        let reveal = ZoomMath.revealProgress(zoom: localZoom, level: level, size: screenSize)
        guard reveal > 0.004 else { return }

        let next = Gallery.spec(level: level + 1)
        let hotspot = spec.hotspotPx
        let fit = max(hotspot.width / next.pixel.width, hotspot.height / next.pixel.height)
        let drawSize = CGSize(width: next.pixel.width * fit, height: next.pixel.height * fit)
        let drawOrigin = CGPoint(x: hotspot.midX - drawSize.width / 2, y: hotspot.midY - drawSize.height / 2)

        let nextScale = fit * screenScale
        let nextZoom = nextScale / ZoomMath.coverScale(next.pixel, screenSize)

        let grow = 0.55 + 0.45 * reveal
        let mask = CGRect(
            x: hotspot.midX - hotspot.width * grow / 2,
            y: hotspot.midY - hotspot.height * grow / 2,
            width: hotspot.width * grow,
            height: hotspot.height * grow
        )

        let path: Path
        switch spec.shape {
        case .thumbprint:
            path = Path(ellipseIn: mask)
        case .lens:
            path = Path(roundedRect: mask, cornerRadius: min(mask.width, mask.height) * 0.44)
        }

        ctx.drawLayer { layer in
            layer.clip(to: path)
            layer.opacity = Double(reveal)
            layer.drawLayer { inner in
                inner.translateBy(x: drawOrigin.x, y: drawOrigin.y)
                inner.scaleBy(x: fit, y: fit)
                drawContent(&inner, level: level + 1, localZoom: nextZoom, screenScale: nextScale, screenSize: screenSize, depth: depth + 1)
            }
        }
    }
}
