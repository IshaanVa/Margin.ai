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

    static func initial(_ size: CGSize, in area: CGRect) -> CGRect {
        let fitted = fit(CGRect(origin: .zero, size: size), in: area)
        return CGRect(x: (area.midX - fitted.width / 2).rounded(),
                      y: (area.midY - fitted.height / 2).rounded(),
                      width: fitted.width, height: fitted.height)
    }
}
