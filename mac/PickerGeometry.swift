import Cocoa

enum PickerGeometry {
    static func fit(_ proposed: CGRect, in area: CGRect) -> CGRect {
        let size = WindowSize(width: Int(proposed.width.rounded()), height: Int(proposed.height.rounded()))
        let width = min(area.width, size.cgSize.width)
        let height = min(area.height, size.cgSize.height)
        let x = min(area.maxX - width, max(area.minX, proposed.minX)).rounded()
        let y = min(area.maxY - height, max(area.minY, proposed.minY)).rounded()
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

// A borderless WebView can receive the inner edge before AppKit starts a
// native live resize. Keep the opposite edge anchored, including at limits.
struct EdgeDrag {
    let start: CGPoint
    let frame: CGRect
    let left, right, bottom, top: Bool

    init?(_ point: CGPoint, frame: CGRect, picker: Bool) {
        let x = min(point.x - frame.minX, frame.maxX - point.x)
        let y = min(point.y - frame.minY, frame.maxY - point.y)
        if picker {
            guard min(x,y) <= 9 || max(x,y) <= 14 else { return nil }
        } else {
            guard point.x > frame.maxX - 17, point.y < frame.minY + 17 else { return nil }
        }
        start = point
        self.frame = frame
        left = point.x <= frame.minX + 17
        right = point.x >= frame.maxX - 17
        bottom = point.y <= frame.minY + 17
        top = point.y >= frame.maxY - 17
    }

    func target(_ point: CGPoint, minimum: CGSize, maximum: CGSize, area: CGRect?) -> CGRect {
        let dx = point.x - start.x, dy = point.y - start.y
        var result = frame
        if left || right {
            let room = area.map { left ? frame.maxX - $0.minX : $0.maxX - frame.minX } ?? maximum.width
            result.size.width = min(room, maximum.width, max(minimum.width, (frame.width + (left ? -dx : dx)).rounded()))
            if left { result.origin.x = frame.maxX - result.width }
        }
        if top || bottom {
            let room = area.map { bottom ? frame.maxY - $0.minY : $0.maxY - frame.minY } ?? maximum.height
            result.size.height = min(room, maximum.height, max(minimum.height, (frame.height + (bottom ? -dy : dy)).rounded()))
            if bottom { result.origin.y = frame.maxY - result.height }
        }
        return result
    }
}
