// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// AppKit panels use bottom-left coordinates. AX position/size are in global
/// points with the origin at the top left of the primary screen.
struct WindowArea: Equatable, Sendable {
    let displays: [Display]
    let bars: [CGRect]
    var preservesFullScreenFrames = false

    init(displays: [Display] = [], barFrames: [CGRect] = []) {
        self.displays = displays
        let primaryTop = displays.first?.primaryTop ?? 0
        bars = barFrames.map { $0.flipped(primaryTop: primaryTop) }
    }

    func fitAppKit(_ frame: CGRect) -> CGRect? {
        guard let top = displays.first?.primaryTop else { return nil }
        return fit(frame.flipped(primaryTop: top))?.flipped(primaryTop: top)
    }

    func overlapsBar(_ frame: CGRect) -> Bool {
        !frame.isEmpty && !frame.isInfinite && bars.contains { !$0.intersection(frame).isEmpty }
    }

    /// Keep X and width intact. Move a dragged window, but trim the bottom
    /// of an expanding window without disturbing its top edge.
    func fit(_ frame: CGRect, previous: CGRect? = nil) -> CGRect? {
        guard overlapsBar(frame),
            let id = Display.bestMatch(frame, in: displays),
            let owner = displays.first(where: { $0.id == id })
        else { return nil }
        // A player can cover the display before it reports AXFullScreen, or never report it.
        if preservesFullScreenFrames && frame.matches(owner.quartz) { return nil }

        let top = owner.primaryTop - owner.visible.maxY
        let bottom = owner.quartz.maxY
        guard top < bottom else { return nil }
        // Uneven adjacent displays can have a taskbar partway down a
        // spanning window. Select the free interval that contains most of it.
        var bands = [top..<bottom]
        for bar in bars where frame.minX < bar.maxX && frame.maxX > bar.minX {
            bands = bands.flatMap { band -> [Range<CGFloat>] in
                guard band.overlaps(bar.minY..<bar.maxY) else { return [band] }
                var free: [Range<CGFloat>] = []
                if bar.minY > band.lowerBound { free.append(band.lowerBound..<bar.minY) }
                if bar.maxY < band.upperBound { free.append(bar.maxY..<band.upperBound) }
                return free
            }
        }
        func overlap(_ band: Range<CGFloat>) -> CGFloat {
            min(band.upperBound, frame.maxY) - max(band.lowerBound, frame.minY)
        }
        guard let band = bands.max(by: { overlap($0) < overlap($1) }) else { return nil }
        var result = frame
        // A bottom-left resize also changes X. The unchanged top edge is
        // what distinguishes it from a move.
        let growing = previous.map { $0.minY == frame.minY && $0.height < frame.height } ?? false
        let keepTop = growing && band.contains(frame.minY) && band.upperBound - frame.minY >= 80
        let start = keepTop ? frame.minY : band.lowerBound
        result.size.height = min(frame.height, band.upperBound - start)
        result.origin.y = min(max(frame.minY, start), band.upperBound - result.height)
        return result
    }

    /// Recompute from the size the app actually accepted. A terminal may
    /// round to whole lines and a dialog may enforce a minimum height.
    func fallback(for actual: CGRect, after target: CGRect, positionLocked: Bool) -> CGRect? {
        guard let next = fit(actual) else { return nil }
        // A live drag can overwrite a successful move before AX reads it
        // back. Only shorten in place for a window with a locked position.
        if next != target || !positionLocked { return next }
        let height = target.maxY - actual.minY
        guard actual.origin != target.origin, height >= 80, height < actual.height else { return nil }
        var shorter = actual
        shorter.size.height = height
        return overlapsBar(shorter) ? nil : shorter
    }
}
