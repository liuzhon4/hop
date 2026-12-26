import CoreGraphics
import Foundation

public enum FloatingLayout {
    public static let verticalGap: CGFloat = 8
    public static let horizontalMargin: CGFloat = 8
    public static let defaultSize = CGSize(width: 392, height: 104)

    public static func multiSize(targetCount: Int, maxVisibleRows: Int = 5) -> CGSize {
        guard targetCount > 1 else { return defaultSize }
        let rows = min(targetCount, max(1, maxVisibleRows))
        let listHeight = 8 + CGFloat(rows) * 40 + CGFloat(max(0, rows - 1)) * 2
        let height = 14 + 32 + 10 + listHeight + 12 + 10 + 28 + 12
        return CGSize(width: defaultSize.width, height: height)
    }

    public static func appKitFrame(forTopLeft rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    public static func topLeftFrame(forAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        appKitFrame(forTopLeft: rect, primaryHeight: primaryHeight)
    }

    public static func place(
        panelTopLeftFrame: CGRect,
        floatingSize: CGSize = defaultSize,
        primaryHeight: CGFloat,
        screenFrames: [CGRect],
        visibleFrames: [CGRect]
    ) -> CGRect {
        let visibleTopLeft = visibleFrames.map { topLeftFrame(forAppKit: $0, primaryHeight: primaryHeight) }
        let panelCenter = CGPoint(x: panelTopLeftFrame.midX, y: panelTopLeftFrame.midY)
        let visible: CGRect
        if let containing = visibleTopLeft.first(where: { $0.contains(panelCenter) }) {
            visible = containing
        } else if let intersecting = visibleTopLeft.max(by: { intersectionArea(panelTopLeftFrame, $0) < intersectionArea(panelTopLeftFrame, $1) }) {
            visible = intersecting
        } else {
            visible = CGRect(x: 0, y: 0, width: panelTopLeftFrame.maxX, height: primaryHeight)
        }

        let clampedX = min(
            max(panelTopLeftFrame.midX - floatingSize.width / 2, visible.minX + horizontalMargin),
            max(visible.minX + horizontalMargin, visible.maxX - floatingSize.width - horizontalMargin)
        )
        let belowY = panelTopLeftFrame.maxY + verticalGap
        let aboveY = panelTopLeftFrame.minY - verticalGap - floatingSize.height
        let y: CGFloat
        if belowY + floatingSize.height <= visible.maxY - horizontalMargin {
            y = belowY
        } else if aboveY >= visible.minY + horizontalMargin {
            y = aboveY
        } else {
            let maxY = max(visible.minY + horizontalMargin, visible.maxY - floatingSize.height - horizontalMargin)
            y = min(max(belowY, visible.minY + horizontalMargin), maxY)
        }
        let topLeft = CGRect(x: clampedX, y: y, width: floatingSize.width, height: floatingSize.height)
        return appKitFrame(forTopLeft: topLeft, primaryHeight: primaryHeight)
    }

    private static func intersectionArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        if intersection.isNull || intersection.isEmpty { return 0 }
        return intersection.width * intersection.height
    }
}
