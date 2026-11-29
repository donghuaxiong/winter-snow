import AppKit

struct OrnamentSnowProfile: Equatable {
    let spacing: CGFloat
    let offsets: [CGFloat]
    let depthLimit: CGFloat

    func contactOffset(at x: CGFloat) -> CGFloat {
        let sample = min(CGFloat(offsets.count - 1), max(0, x / spacing))
        let left = Int(sample)
        let right = min(offsets.count - 1, left + 1)
        let fraction = sample - CGFloat(left)
        return offsets[left] + (offsets[right] - offsets[left]) * fraction
    }

    static func depth(_ depth: CGFloat, at x: CGFloat, on span: ClosedRange<CGFloat>) -> CGFloat {
        let margin = min(5, (span.upperBound - span.lowerBound) * 0.28)
        guard margin > 0 else { return 0 }
        let taper = min(1, max(0, min(x - span.lowerBound, span.upperBound - x) / margin))
        return depth * taper * taper * (3 - 2 * taper)
    }
}

enum OrnamentSnow {
    private final class Outline {
        let points: [CGPoint?]
        init(_ points: [CGPoint?]) { self.points = points }
    }

    private static let outlines: NSCache<NSString, Outline> = {
        let cache = NSCache<NSString, Outline>()
        cache.countLimit = 32
        return cache
    }()

    static func surface(for ornament: Ornament, in frame: CGRect, visibleOn region: CGRect,
                        coveredBy covers: [CGRect]) -> SnowSurface? {
        guard frame.width > 1, frame.height > 1, let outline = outline(for: ornament) else { return nil }
        let radians = ornament.rotation * .pi / 180
        let rotation = CGAffineTransform(translationX: frame.midX, y: frame.midY)
            .rotated(by: radians)
            .translatedBy(x: -frame.midX, y: -frame.midY)
        let length = frame.applying(rotation)
        let spacing: CGFloat = 1.5
        let count = Int(ceil(length.width / spacing)) + 1
        var contacts = Array<CGFloat?>(repeating: nil, count: count)
        let points = outline.points.map { point in
            point.map { p(frame.minX + frame.width * $0.x, frame.minY + frame.height * $0.y).applying(rotation) }
        }

        // Only upward-facing stretches shallow enough to carry loose powder collect it.
        for (left, right) in zip(points, points.dropFirst()) {
            guard let left, let right else { continue }
            let dx = right.x - left.x, dy = right.y - left.y
            guard dx > 0.05, abs(dy) < dx * 1.03 else { continue }
            let first = max(0, Int(ceil((left.x - length.minX) / spacing)))
            let last = min(count - 1, Int(floor((right.x - length.minX) / spacing)))
            guard first <= last else { continue }
            for index in first...last {
                let x = length.minX + CGFloat(index) * spacing
                let y = left.y + (x - left.x) * dy / dx
                contacts[index] = min(contacts[index] ?? y, y)
            }
        }

        var spans: [ClosedRange<CGFloat>] = []
        var start: Int?
        for index in 0...count {
            if index < count, contacts[index] != nil {
                if start == nil { start = index }
            } else if let first = start {
                let left = max(region.minX, length.minX + CGFloat(first) * spacing)
                let right = min(region.maxX, length.minX + CGFloat(index - 1) * spacing)
                if right - left >= 4 { spans.append(left...right) }
                start = nil
            }
        }
        let heights = contacts.compactMap { $0 }
        guard !spans.isEmpty, let top = heights.min(), let bottom = heights.max(),
              top <= region.maxY, bottom >= region.minY else { return nil }
        let depth = min(3.1, max(1.15, ornament.scale * 1.80))
        let rect = CGRect(x: length.minX, y: top, width: length.width, height: max(1, bottom - top))
        let profile = OrnamentSnowProfile(spacing: spacing, offsets: contacts.map { ($0 ?? top) - top }, depthLimit: depth)
        return SnowSurface(id: .decoration(ornament.id), rect: rect, visible: spans, floor: false,
                           occluders: covers.filter { $0.intersects(rect.insetBy(dx: 0, dy: -depth)) },
                           ornamentProfile: profile)
    }

    private static func outline(for ornament: Ornament) -> Outline? {
        let minimumSolidRun: CGFloat
        let scanLimit: CGFloat
        let key: NSString
        switch ornament.kind {
        case .snowman:
            let costume = ornament.costume
            key = "snowman-\(ornament.snowballs)-\(ornament.hat.rawValue)-\(costume.arms)-\(costume.face.rawValue)-\(costume.scarf.rawValue)" as NSString
            minimumSolidRun = 1.7
            scanLimit = ornament.snowballs == 2 ? 0.49 : 0.41
        case .gift:
            key = "gift"
            minimumSolidRun = 8
            scanLimit = 0.53
        case .lantern:
            key = "lantern"
            minimumSolidRun = 4
            scanLimit = 0.37
        case .calendar:
            key = "calendar"
            minimumSolidRun = 2.4
            scanLimit = 0.22
        case .tree, .lights, .wreath:
            return nil
        }
        if let cached = outlines.object(forKey: key) { return cached }
        let size = ornament.kind.size
        let width = Int(size.width * 2), height = Int(size.height * 2)
        var straight = ornament
        straight.rotation = 0
        let sprite = Ornament3D.image(for: straight, logicalSize: size)
            ?? WinterArtwork.bitmap(width: width, height: height) { ink in
                ink.ctx.scaleBy(x: 2, y: 2)
                DecorationArt.draw(straight, in: CGRect(origin: .zero, size: size), with: ink,
                                   time: 0, now: Date(timeIntervalSince1970: 0))
            }
        guard let sprite, let points = trace(sprite, width: width, height: height,
                                             run: Int(minimumSolidRun * 2), limit: Int(CGFloat(height) * scanLimit))
        else { return nil }
        let result = Outline(points)
        outlines.setObject(result, forKey: key)
        return result
    }

    private static func trace(_ sprite: CGImage, width: Int, height: Int, run: Int, limit: Int) -> [CGPoint?]? {
        let stride = width * 4
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                         | CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        bitmap.draw(sprite, in: CGRect(x: 0, y: 0, width: width, height: height))
        var edge = Array<Int?>(repeating: nil, count: width)
        // Fleeting alpha from a glow, shadow, or thin ribbon isn't a supporting surface.
        for x in 0..<width {
            var solid = 0
            for y in 0..<min(height, limit + run) {
                solid = bytes[y * stride + 4 * x + 3] >= 173 ? solid + 1 : 0
                if solid == run {
                    edge[x] = y + 1 - run
                    break
                }
            }
        }
        return Swift.stride(from: 0, to: width, by: 2).map { x -> CGPoint? in
            guard let value = edge[x] else { return nil }
            let neighbors = edge[max(0, x - 3)...min(width - 1, x + 3)].compactMap { $0 }
            let nearby = neighbors.filter { abs($0 - value) < 5 }
            let y = CGFloat(nearby.reduce(0, +)) / CGFloat(nearby.count)
            return p((CGFloat(x) + 0.5) / CGFloat(width), (y + 0.7) / CGFloat(height))
        }
    }
}
