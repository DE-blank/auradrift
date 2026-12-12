import CoreGraphics
import CoreText
import Foundation
import Metal

/// Generates a single-channel `MTLTexture` atlas containing density glyphs and Sobel contour glyphs.
public final class GlyphAtlas {
    public static let densityCharacters: [Character] = Array(" .:-+*=%#@")
    public static let contourCharacters: [Character] = ["|", "_", "/", "\\"]
    public static let allCharacters: [Character] = densityCharacters + contourCharacters

    public static let cellWidth: Int = 32
    public static let cellHeight: Int = 64

    public let texture: MTLTexture
    public let glyphCount: Int
    public let densityCount: Int
    public let glyphAspect: Float

    public init(device: MTLDevice) throws {
        let glyphs = Self.allCharacters
        self.glyphCount = glyphs.count
        self.densityCount = Self.densityCharacters.count
        self.glyphAspect = Float(Self.cellWidth) / Float(Self.cellHeight)

        let atlasWidth = Self.cellWidth * glyphs.count
        let atlasHeight = Self.cellHeight
        var pixelBuffer = [UInt8](repeating: 0, count: atlasWidth * atlasHeight)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixelBuffer,
            width: atlasWidth,
            height: atlasHeight,
            bitsPerComponent: 8,
            bytesPerRow: atlasWidth,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw RendererError.glyphAtlasCreationFailed("Failed to allocate CGContext for glyph atlas")
        }

        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setFillColor(gray: 0.0, alpha: 1.0)
        context.fill(CGRect(x: 0, y: 0, width: atlasWidth, height: atlasHeight))

        let fontSize = CGFloat(Self.cellHeight) * 0.78
        let font = Self.makeMonospaceFont(size: fontSize)

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]

        context.setFillColor(gray: 1.0, alpha: 1.0)

        for (index, character) in glyphs.enumerated() {
            let string = String(character) as CFString
            let attrString = CFAttributedStringCreate(nil, string, attributes as CFDictionary)!
            let line = CTLineCreateWithAttributedString(attrString)
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

            let cellX = CGFloat(index * Self.cellWidth)
            let drawX = cellX + (CGFloat(Self.cellWidth) - bounds.width) * 0.5 - bounds.origin.x
            let drawY = (CGFloat(Self.cellHeight) - bounds.height) * 0.5 - bounds.origin.y

            context.textPosition = CGPoint(x: drawX, y: drawY)
            CTLineDraw(line, context)
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: atlasWidth,
            height: atlasHeight,
            mipmapped: true
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.glyphAtlasCreationFailed("Failed to allocate MTLTexture for glyph atlas")
        }

        texture.replace(
            region: MTLRegionMake2D(0, 0, atlasWidth, atlasHeight),
            mipmapLevel: 0,
            withBytes: pixelBuffer,
            bytesPerRow: atlasWidth
        )

        if let queue = device.makeCommandQueue(),
           let commandBuffer = queue.makeCommandBuffer(),
           let blitEncoder = commandBuffer.makeBlitCommandEncoder() {
            blitEncoder.generateMipmaps(for: texture)
            blitEncoder.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }

        self.texture = texture
    }

    private static func makeMonospaceFont(size: CGFloat) -> CTFont {
        let menlo = CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
        let name = CTFontCopyPostScriptName(menlo) as String
        if name.contains("Menlo") {
            return menlo
        }
        return CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil)
            ?? CTFontCreateWithName("Courier" as CFString, size, nil)
    }
}
