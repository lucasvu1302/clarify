import ClarifyDomain
import CoreGraphics
import Foundation

/// The bubbles Storage Map packs for a folder's children, moved unchanged from the screen so that tests can pin them.
/// Their sizes follow the bytes, and their places come from a generator seeded by the folder's path and the scan, so a
/// folder keeps its layout within one scan.
enum StorageMapBubbleLayout {
    struct PackedBubbleItem: Identifiable {
        let id: UUID
        let node: StorageMapNode
        let center: CGPoint
        let radius: CGFloat
    }

    struct SeededBubbleRNG {
        private var state: UInt64

        init(path: String, scanSeed: UInt64) {
            var hash: UInt64 = 14695981039346656037
            for byte in path.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            self.state = hash ^ scanSeed ^ 0x9E3779B97F4A7C15
            if self.state == 0 { self.state = 0xCAFEBABE12345678 }
        }

        mutating func nextUnit() -> CGFloat {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return CGFloat(z & 0xFFFFFF) / CGFloat(0x1000000)
        }
    }

    static func layout(
        for current: StorageMapNode,
        nodes: [StorageMapNode],
        in canvasSize: CGSize,
        scanSeed: UInt64
    ) -> [PackedBubbleItem] {
        guard !nodes.isEmpty, canvasSize.width > 100, canvasSize.height > 100 else { return [] }

        var rng = SeededBubbleRNG(path: current.url.path, scanSeed: scanSeed)
        let maxBytes = Double(max(nodes.map(\.sizeBytes).max() ?? 1, 1))

        // 1. Compute proportional radii from actual byte sizes
        let minR: CGFloat = 28.0
        let maxR: CGFloat = 140.0
        var radii: [CGFloat] = nodes.map { node in
            if node.isSmallerCluster { return 29.0 }
            let ratio = min(max(Double(max(node.sizeBytes, 1)) / maxBytes, 0.0), 1.0)
            let curve = CGFloat(pow(ratio, 0.27))
            return minR + (maxR - minR) * curve
        }

        // Normalize total circle area so folders with multiple large subfolders (e.g. 4.6 GB + 4.3 GB + 1.5 GB) fit harmoniously
        let totalCircleArea = radii.reduce(CGFloat(0)) { $0 + (.pi * $1 * $1) }
        let targetMaxArea = canvasSize.width * canvasSize.height * 0.36
        if totalCircleArea > targetMaxArea && totalCircleArea > 0 {
            let areaFactor = sqrt(targetMaxArea / totalCircleArea)
            radii = radii.map { max(26.0, $0 * areaFactor) }
        }

        // 2. Organic Tangent Circle Packing around (0, 0)
        let gap: CGFloat = 13.0
        var centers: [CGPoint] = []
        centers.reserveCapacity(nodes.count)

        // First (largest) circle at origin
        centers.append(.zero)

        if nodes.count >= 2 {
            // Second circle placed at a seeded random angle around the first circle
            let angle1 = rng.nextUnit() * (.pi * 2.0)
            let dist1 = radii[0] + radii[1] + gap
            centers.append(CGPoint(x: cos(angle1) * dist1, y: sin(angle1) * dist1))
        }

        if nodes.count >= 3 {
            for k in 2..<nodes.count {
                let rk = radii[k]
                var candidates: [CGPoint] = []

                // A. Exact tangent intersections to every pair (i, j) of already-placed circles
                for i in 0..<k {
                    for j in (i + 1)..<k {
                        let ci = centers[i]
                        let cj = centers[j]
                        let ri = radii[i] + rk + gap
                        let rj = radii[j] + rk + gap
                        let dx = cj.x - ci.x
                        let dy = cj.y - ci.y
                        let d = hypot(dx, dy)
                        if d > 0.001 && d <= (ri + rj) && d >= abs(ri - rj) {
                            let a = (ri * ri - rj * rj + d * d) / (2.0 * d)
                            let hSq = max(0.0, ri * ri - a * a)
                            let h = sqrt(hSq)
                            let mx = ci.x + a * (dx / d)
                            let my = ci.y + a * (dy / d)
                            let rx = -dy * (h / d)
                            let ry = dx * (h / d)
                            candidates.append(CGPoint(x: mx + rx, y: my + ry))
                            candidates.append(CGPoint(x: mx - rx, y: my - ry))
                        }
                    }
                }

                // B. Seeded angular candidates around each placed circle i
                let baseAngleOffset = rng.nextUnit() * (.pi * 2.0)
                for i in 0..<k {
                    let ci = centers[i]
                    let dist = radii[i] + rk + gap
                    for step in 0..<16 {
                        let theta = baseAngleOffset + CGFloat(step) * (.pi * 2.0 / 16.0)
                        candidates.append(CGPoint(x: ci.x + cos(theta) * dist, y: ci.y + sin(theta) * dist))
                    }
                }

                // Filter out any candidate that overlaps an already-placed circle
                let validCandidates = candidates.filter { pt in
                    for m in 0..<k {
                        let minDist = radii[m] + rk + gap - 1.0
                        if hypot(pt.x - centers[m].x, pt.y - centers[m].y) < minDist {
                            return false
                        }
                    }
                    return true
                }

                // Pick candidate that stays compact around the cluster centroid with a seeded angular preference
                let prefAngle = rng.nextUnit() * (.pi * 2.0)
                let prefDir = CGPoint(x: cos(prefAngle), y: sin(prefAngle))
                let centroid: CGPoint = {
                    var sx: CGFloat = 0
                    var sy: CGFloat = 0
                    for c in centers { sx += c.x; sy += c.y }
                    return CGPoint(x: sx / CGFloat(centers.count), y: sy / CGFloat(centers.count))
                }()

                if let best = validCandidates.min(by: { a, b in
                    let dax = a.x - centroid.x
                    let day = (a.y - centroid.y) * 1.24  // slight horizontal oval preference for 738x545 canvas
                    let distA = hypot(dax, day) - (dax * prefDir.x + day * prefDir.y) * 0.22

                    let dbx = b.x - centroid.x
                    let dby = (b.y - centroid.y) * 1.24
                    let distB = hypot(dbx, dby) - (dbx * prefDir.x + dby * prefDir.y) * 0.22
                    return distA < distB
                }) {
                    centers.append(best)
                } else {
                    // Fallback spiral placement
                    let fallbackAngle = prefAngle
                    let fallbackDist = (radii[0] + rk + gap) * 1.6
                    centers.append(CGPoint(x: cos(fallbackAngle) * fallbackDist, y: sin(fallbackAngle) * fallbackDist))
                }
            }
        }

        // 3. Bounding-box center & uniform fit inside canvasSize
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for i in 0..<nodes.count {
            let c = centers[i]
            let r = radii[i]
            minX = min(minX, c.x - r)
            maxX = max(maxX, c.x + r)
            minY = min(minY, c.y - r)
            maxY = max(maxY, c.y + r)
        }

        let bboxW = max(maxX - minX, 1.0)
        let bboxH = max(maxY - minY, 1.0)
        let availW = max(canvasSize.width - 44.0, 100.0)
        let availH = max(canvasSize.height - 32.0, 100.0)
        let fitScale = min(availW / bboxW, availH / bboxH, 1.08)

        let bboxMidX = (minX + maxX) * 0.5
        let bboxMidY = (minY + maxY) * 0.5
        let canvasMidX = canvasSize.width * 0.5
        let canvasMidY = canvasSize.height * 0.5

        var result: [PackedBubbleItem] = []
        result.reserveCapacity(nodes.count)
        for i in 0..<nodes.count {
            let finalCenter = CGPoint(
                x: canvasMidX + (centers[i].x - bboxMidX) * fitScale,
                y: canvasMidY + (centers[i].y - bboxMidY) * fitScale
            )
            result.append(
                PackedBubbleItem(
                    id: nodes[i].id,
                    node: nodes[i],
                    center: finalCenter,
                    radius: radii[i] * fitScale
                )
            )
        }
        return result
    }
}
