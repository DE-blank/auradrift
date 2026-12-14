import Foundation

/// sRGB-encoded color with components in `0...1`. Value type, headless-testable.
public struct RGBColor: Sendable, Equatable, Hashable, Codable {
    public let r: Float
    public let g: Float
    public let b: Float

    /// Clamps every component to `0...1`.
    public init(r: Float, g: Float, b: Float) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    public static let black = RGBColor(r: 0, g: 0, b: 0)
    public static let white = RGBColor(r: 1, g: 1, b: 1)

    /// Perceived brightness using Rec.709 luma coefficients — a perceptual
    /// approximation applied directly to the sRGB-encoded values.
    public var luma: Float {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// HSV representation (hue in `0...1`, alpha always `1`).
    public var hsva: HSVA {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let v = maxC
        let s = maxC > 0 ? delta / maxC : 0
        var h: Float = 0
        if delta > 0 {
            if maxC == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                h = (b - r) / delta + 2
            } else {
                h = (r - g) / delta + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        return HSVA(h: h, s: s, v: v, a: 1)
    }

    /// Builds a color from HSV(A); the hue wraps into `0...1`.
    public init(hsva: HSVA) {
        let hue = hsva.h - floor(hsva.h)
        let c = hsva.v * hsva.s
        let x = c * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
        let m = hsva.v - c
        let sector = hue * 6

        let rPrime: Float
        let gPrime: Float
        let bPrime: Float
        if sector < 1 {
            rPrime = c; gPrime = x; bPrime = 0
        } else if sector < 2 {
            rPrime = x; gPrime = c; bPrime = 0
        } else if sector < 3 {
            rPrime = 0; gPrime = c; bPrime = x
        } else if sector < 4 {
            rPrime = 0; gPrime = x; bPrime = c
        } else if sector < 5 {
            rPrime = x; gPrime = 0; bPrime = c
        } else {
            rPrime = c; gPrime = 0; bPrime = x
        }

        self.init(r: rPrime + m, g: gPrime + m, b: bPrime + m)
    }
}

/// HSV(A) color with components in `0...1`.
public struct HSVA: Sendable, Equatable {
    public let h: Float
    public let s: Float
    public let v: Float
    public let a: Float

    public init(h: Float, s: Float, v: Float, a: Float) {
        self.h = min(max(h, 0), 1)
        self.s = min(max(s, 0), 1)
        self.v = min(max(v, 0), 1)
        self.a = min(max(a, 0), 1)
    }
}
