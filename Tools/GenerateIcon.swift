// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

// Run from the repository root with the command in README.md.
import SwiftUI

@main @MainActor
struct GenerateIcon {
    static func main() throws {
        let directory = URL(filePath: "OwlGlass/Assets.xcassets/AppIcon.appiconset", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var images: [[String: String]] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = CGFloat(points)
                let file = "OwlGlass-\(points)@\(scale)x.png"
                let renderer = ImageRenderer(
                    content: OwlGlassIcon(size: side * 0.8125).frame(width: side, height: side))
                renderer.scale = CGFloat(scale)
                guard let image = renderer.cgImage,
                    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: directory.appending(path: file), options: .atomic)
                images.append(["size": "\(points)x\(points)", "scale": "\(scale)x", "idiom": "mac", "filename": file])
            }
        }
        let contents: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
        try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appending(path: "Contents.json"))
    }
}
