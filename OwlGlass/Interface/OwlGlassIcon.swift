// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

private typealias Paint = GraphicsContext.Shading
private typealias Point = CGPoint

private func color(_ n: Int, _ a: Double = 1) -> Color {
    Color(
        .sRGB, red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255,
        blue: Double(n & 255) / 255, opacity: a)
}

private func p(_ x: CGFloat, _ y: CGFloat) -> Point { Point(x: x, y: y) }

private func grad(_ colors: [Color], _ from: Point = p(128, 0), _ to: Point = p(128, 256)) -> Paint {
    .linearGradient(Gradient(colors: colors), startPoint: from, endPoint: to)
}

private func glow(_ c: Color, _ center: Point, _ radius: CGFloat) -> Paint {
    .radialGradient(Gradient(colors: [c, c.opacity(0)]), center: center, startRadius: 0, endRadius: radius)
}

private func solid(_ n: Int, _ a: Double = 1) -> Paint { .color(color(n, a)) }

private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ r: CGFloat = 0) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: r, style: .continuous)
}

private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}

private func shape(_ x: CGFloat, _ y: CGFloat, _ body: (inout Path) -> Void) -> Path {
    var path = Path()
    path.move(to: p(x, y))
    body(&path)
    path.closeSubpath()
    return path
}

extension Path {
    fileprivate mutating func l(_ x: CGFloat, _ y: CGFloat) { addLine(to: p(x, y)) }
    fileprivate mutating func q(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        addQuadCurve(to: p(x2, y2), control: p(x, y))
    }
    fileprivate mutating func c(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x3: CGFloat, _ y3: CGFloat)
    {
        addCurve(to: p(x3, y3), control1: p(x, y), control2: p(x2, y2))
    }
}

private struct PerchPainter {
    let g: GraphicsContext
    func fill(_ shape: Path, _ paint: Paint, cut: Bool = false) {
        g.fill(shape, with: paint, style: FillStyle(eoFill: cut))
    }
    func edge(_ shape: Path, _ paint: Paint, _ width: CGFloat) {
        g.stroke(shape, with: paint, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
    func inside(_ shape: Path, _ draw: (Self) -> Void) {
        var c = g
        c.clip(to: shape)
        draw(Self(g: c))
    }
    func cast(_ shape: Path, _ tint: Color, blur: CGFloat, y: CGFloat, x: CGFloat = 0) {
        var c = g
        c.addFilter(.shadow(color: tint, radius: blur, x: x, y: y, options: .shadowOnly))
        c.fill(shape, with: .color(.black))
    }
    func inset(_ path: Path, _ tint: Color, blur: CGFloat, y: CGFloat) {
        var c = g
        c.clip(to: path)
        c.addFilter(.shadow(color: tint, radius: blur, y: y, options: .shadowOnly))
        var outline = box(-128, -128, 512, 512)
        outline.addPath(path)
        c.fill(outline, with: .color(.black), style: FillStyle(eoFill: true))
    }
    func scaled(_ factor: CGFloat, _ x: CGFloat = 0, _ y: CGFloat = 0) -> Self {
        var c = g
        c.translateBy(x: 128 + x, y: 128 + y)
        c.scaleBy(x: factor, y: factor)
        c.translateBy(x: -128, y: -128)
        return Self(g: c)
    }
    func tile(circular: Bool, small: Bool) {
        let path = circular ? circle(128, 128, 128) : box(0, 0, 256, 256, 57.5)
        inside(path) { a in
            a.fill(path, grad([.white, color(0xF5F7FC), color(0xD6E0F1)]))
            a.fill(path, glow(.white, p(28, 220), 153))
            a.scaled(circular ? 0.96 : 1, 0, -1.5).glassPerch(small: small)
            if !small {
                a.inset(path, color(0x496AA3, 0.20), blur: 4, y: -2)
                a.inset(path, .white.opacity(0.25), blur: 2.4, y: 2.6)
            }
            a.edge(
                path,
                grad(
                    [
                        .white.opacity(0.74), .white.opacity(0.16), .white.opacity(0.06),
                        .white.opacity(0.22),
                    ], p(96, 0), p(148, 256)), small ? 6 : 3.2)
            a.edge(path, solid(0x000B18, 0.21), small ? 2 : 1.05)
        }
    }
}

extension PerchPainter {
    private var bird: Path {
        shape(62, 45) { a in
            a.q(61, 38, 67, 41)
            a.q(87, 48, 108, 61)
            a.q(132, 54, 151, 60)
            a.q(166, 49, 183, 42)
            a.q(190, 39, 189, 46)
            a.q(188, 63, 183, 79)
            a.q(194, 93, 191, 116)
            a.l(191, 142)
            a.c(191, 180, 167, 196, 129, 196)
            a.l(103, 196)
            a.c(68, 196, 52, 174, 60, 143)
            a.q(66, 118, 69, 87)
            a.q(63, 68, 62, 45)
        }
    }

    private var wing: Path {
        shape(44, 186) { a in
            a.c(63, 166, 43, 117, 96, 98)
            a.q(141, 120, 119, 164)
            a.c(105, 193, 68, 191, 46, 191)
            a.q(40, 191, 44, 186)
        }
    }

    private var bill: Path {
        shape(165, 119) { a in
            a.q(193, 93, 208, 122)
            a.q(210, 127, 205, 126)
            a.q(185, 124, 165, 139)
        }
    }

    private var face: Path {
        shape(104, 111) { a in
            a.c(104, 87, 123, 71, 146, 71)
            a.c(169, 71, 184, 90, 184, 111)
            a.q(184, 130, 165, 141)
            a.q(143, 154, 136, 188)
            a.q(104, 167, 104, 111)
        }
    }

    var perchTemplate: Path {
        var path = shape(48, 17) { a in
            a.q(46, 8, 55, 12)
            a.l(103, 37)
            a.q(131, 29, 152, 36)
            a.l(196, 11)
            a.q(204, 7, 203, 17)
            a.l(196, 57)
            a.q(208, 79, 207, 96)
            a.q(224, 102, 230, 121)
            a.q(231, 126, 226, 125)
            a.l(206, 123)
            a.c(206, 170, 180, 194, 131, 194)
            a.l(30, 194)
            a.q(20, 194, 26, 185)
            a.c(51, 151, 50, 94, 56, 71)
        }
        path.addPath(circle(150, 94, 41))
        path.addPath(circle(157, 94, 19))
        path.addPath(box(24, 215, 205, 27, 13.5))
        return path
    }
}

extension PerchPainter {
    func glassPerch(small: Bool) {
        // Skip the bevels and cast shadows on compact surfaces, where they obscure the silhouette.
        let cyan = [color(0x35DEFF), color(0x07BFF5), color(0x049AED)]
        let cobalt = [color(0x178AFF), color(0x056FFF), color(0x002EC9)]
        let violet = [color(0xC393FF), color(0xA368FF), color(0x6829E8)]

        let track = box(41, 204, 174, 16, 8)

        func rim(_ shape: Path, _ tone: Int, _ start: Point, _ end: Point, width: CGFloat = 2.8) {
            if small { return }
            inset(shape, color(tone, 0.42), blur: 4.5, y: -2.6)
            inset(shape, .white.opacity(0.39), blur: 3.3, y: 2)
            inside(shape) { a in
                a.fill(shape, glow(.white.opacity(0.33), start, 56))
                a.edge(
                    shape,
                    grad(
                        [
                            .white.opacity(0.94), .white.opacity(0.46),
                            .white.opacity(0.08), .white.opacity(0.67),
                        ], start, end), width)
                a.edge(shape, solid(tone, 0.37), width * 0.35)
            }
        }
        if !small {
            cast(bird, color(0x103CB5, 0.23), blur: 7.5, y: 7)
            cast(bird, color(0x1B40B5, 0.20), blur: 2, y: 2)
        }
        let start = p(58, 50)
        let end = p(124, 196)
        fill(bird, grad(cyan, start, end))
        let layer = shape(62, 202) { a in
            a.c(102, 110, 94, 99, 191, 34)
            a.l(216, 218)
            a.l(55, 217)
        }
        inside(bird) { a in
            a.fill(layer, grad(violet, p(154, 43), p(191, 191)))
            a.fill(layer, glow(color(0x3730EF, 0.66), p(95, 177), 99))
            if !small { a.edge(layer, solid(0xFFFFFF, 0.35), 1.2) }
        }
        rim(bird, 0x243CC1, start, end)

        if !small { cast(bill, color(0x132A95, 0.34), blur: 2.4, y: 3) }
        fill(bill, grad(cobalt, p(179, 111), p(187, 130)))
        rim(bill, 0x013AAE, p(175, 106), p(190, 131), width: 1.55)
        if !small { cast(face, color(0x0724A4, 0.32), blur: 3.8, y: 3) }
        fill(face, grad([.white, color(0xF5FAFF, 0.99), color(0xB3E3FF, 0.93)], p(146, 91), p(126, 185)))
        rim(face, 0x6FABFA, p(116, 75), p(137, 187), width: 2.5)

        let iris = circle(150, 108, 26)
        fill(iris, grad([color(0x0182FF), color(0x00C2FF), color(0x057AEB)], p(140, 82), p(158, 135)))
        fill(iris, glow(color(0x38EDFF, 0.85), p(133, 118), 41))
        if !small { inset(iris, color(0x0038B9, 0.36), blur: 2.2, y: 1.7) }
        let pupil = circle(154, 107, small ? 19 : 17.5)
        fill(pupil, grad([color(0x233E80), color(0x0F234F), color(0x081630)], p(147, 89), p(153, 125)))
        fill(circle(149, 100, small ? 5 : 4), solid(0xFFFFFF, 0.98))

        if !small {
            cast(wing, color(0x0421A7, 0.29), blur: 6.5, y: 5, x: 2)
            cast(wing, color(0x0032B9, 0.19), blur: 2.5, y: 2, x: 1)
        }
        fill(wing, grad(cobalt.map { $0.opacity(small ? 0.96 : 0.83) }, p(67, 110), p(112, 191)))
        fill(wing, glow(color(0x66F0FF, 0.38), p(68, 125), 66))
        fill(wing, glow(color(0x775AFF, 0.43), p(127, 153), 68))
        rim(wing, 0x0038B9, p(70, 103), p(95, 191))
        if small { edge(wing, solid(0xFFFFFF, 0.4), 2.6) }
        if !small {
            cast(track, color(0x011750, 0.30), blur: 4, y: 4)
            cast(track, color(0x021D50, 0.25), blur: 1.1, y: 1)
        }
        fill(track, grad([color(0x596F99), color(0x112450), color(0x101D3A)], p(128, 204), p(128, 220)))
        if !small {
            inset(track, .white.opacity(0.4), blur: 0.9, y: 1.3)
            edge(track, solid(0x0B2557, 0.4), 0.8)
        }
    }
}

/// Shared artwork for the app icon generator, launcher and menu bar.
struct OwlGlassIcon: View {
    enum Use { case application, launcher, status }

    let size: CGFloat
    var use: Use = .application

    var body: some View {
        Canvas { context, extent in
            context.scaleBy(x: extent.width / 256, y: extent.height / 256)
            let a = PerchPainter(g: context)
            if use == .status {
                a.fill(a.perchTemplate, .color(.black), cut: true)
            } else {
                a.tile(circular: use == .launcher, small: size < 60)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(use == .status ? 0 : 0.14), radius: size * 0.015, y: size * 0.012)
        .shadow(color: color(0x020F28, use == .status ? 0 : 0.19), radius: size * 0.034, y: size * 0.04)
    }
}
