import Foundation
import simd

import ClipAnalysis

/// User-controlled color manipulation applied synchronously across the main ASCII
/// video, border bleed, and secondary ambient displays.
public struct ColorAdjustment: Sendable, Equatable, Codable {
    /// Hue rotation in degrees (`-180 ... 180`), `0` = original clip colors.
    public var hueShiftDegrees: Float
    /// Optional explicit override for the ambient/duotone base color. When `nil`,
    /// the clip's analyzed `baseColor` is used (rotated by `hueShiftDegrees`).
    public var customBaseColor: RGBColor?
    /// Optional explicit override for the ambient/duotone accent color. When `nil`,
    /// the clip's analyzed primary accent color is used (rotated by `hueShiftDegrees`).
    public var customAccentColor: RGBColor?

    public static let identity = ColorAdjustment()

    public init(
        hueShiftDegrees: Float = 0,
        customBaseColor: RGBColor? = nil,
        customAccentColor: RGBColor? = nil
    ) {
        self.hueShiftDegrees = min(max(hueShiftDegrees, -180), 180)
        self.customBaseColor = customBaseColor
        self.customAccentColor = customAccentColor
    }

    public var hueShiftRadians: Float {
        hueShiftDegrees * (.pi / 180.0)
    }

    public var isIdentity: Bool {
        abs(hueShiftDegrees) < 0.01 && customBaseColor == nil && customAccentColor == nil
    }

    /// Strength of luminance-preserving colorization (`0` = untouched, `0.68` = smart
    /// hue-shift tinting for desaturated/white areas, `0.90` = explicit custom palette duotone).
    public var colorizeStrength: Float {
        if customAccentColor != nil || customBaseColor != nil {
            return 0.90
        }
        if abs(hueShiftDegrees) >= 0.01 {
            return 0.68
        }
        return 0.0
    }

    /// Rodrigues rotation around the neutral `(1, 1, 1)` luminance axis, matching
    /// `rotateHue` in `ASCIIShader.metal` and `AmbientShader.metal`.
    public static func rotateHue(_ color: RGBColor, radians: Float) -> RGBColor {
        guard abs(radians) >= 0.0001 else { return color }
        let k = SIMD3<Float>(repeating: 0.57735027)
        let c = SIMD3<Float>(color.r, color.g, color.b)
        let cosA = cos(radians)
        let sinA = sin(radians)
        let rotated = c * cosA + simd_cross(k, c) * sinA + k * simd_dot(k, c) * (1.0 - cosA)
        return RGBColor(
            r: min(max(rotated.x, 0), 1),
            g: min(max(rotated.y, 0), 1),
            b: min(max(rotated.z, 0), 1)
        )
    }

    public func resolveBase(defaultColor: RGBColor) -> RGBColor {
        if let customBaseColor {
            return customBaseColor
        }
        return Self.rotateHue(defaultColor, radians: hueShiftRadians)
    }

    public func resolveAccent(defaultColor: RGBColor) -> RGBColor {
        if let customAccentColor {
            return customAccentColor
        }
        guard abs(hueShiftDegrees) >= 0.01 else {
            return defaultColor
        }
        let rotated = Self.rotateHue(defaultColor, radians: hueShiftRadians)
        let sat = Self.saturation(of: defaultColor)
        if sat >= 0.35 {
            return rotated
        }
        // When the source clip is mostly white/gray/monochrome, ensure the accent
        // carries the vivid target hue shown on the Hue Shift slider.
        let baseHue = Self.dominantHue(of: defaultColor)
        let targetHue = Self.wrapHue(baseHue + Double(hueShiftDegrees) / 360.0)
        let vivid = Self.rgb(fromHue: targetHue, saturation: 0.85, brightness: 0.95)
        let mixFactor = Float(max(0.0, min(1.0, (0.35 - sat) / 0.35)))
        return RGBColor(
            r: rotated.r + (vivid.r - rotated.r) * mixFactor,
            g: rotated.g + (vivid.g - rotated.g) * mixFactor,
            b: rotated.b + (vivid.b - rotated.b) * mixFactor
        )
    }

    public func resolveEdge(defaultColor: RGBColor) -> RGBColor {
        if let customAccentColor {
            return customAccentColor
        }
        return Self.rotateHue(defaultColor, radians: hueShiftRadians)
    }

    /// Returns the HSV saturation in `[0, 1]` for an `RGBColor`.
    public static func saturation(of color: RGBColor) -> Double {
        let maxV = Double(max(color.r, max(color.g, color.b)))
        let minV = Double(min(color.r, min(color.g, color.b)))
        guard maxV > 0.001 else { return 0 }
        return (maxV - minV) / maxV
    }

    /// Returns the HSV hue in `[0, 1]` for an `RGBColor`, falling back to `0.55`
    /// (cool cyan) when the color is nearly achromatic.
    public static func dominantHue(of color: RGBColor) -> Double {
        let r = Double(color.r)
        let g = Double(color.g)
        let b = Double(color.b)
        let maxV = max(r, max(g, b))
        let minV = min(r, min(g, b))
        let delta = maxV - minV
        guard maxV > 0.01, delta / maxV >= 0.08 else {
            return 0.55
        }
        var h: Double
        if maxV == r {
            h = (g - b) / delta + (g < b ? 6.0 : 0.0)
        } else if maxV == g {
            h = (b - r) / delta + 2.0
        } else {
            h = (r - g) / delta + 4.0
        }
        h /= 6.0
        return wrapHue(h)
    }

    public static func rgb(fromHue h: Double, saturation s: Double, brightness v: Double) -> RGBColor {
        let hue = wrapHue(h) * 6.0
        let i = Int(floor(hue)) % 6
        let f = hue - floor(hue)
        let p = v * (1.0 - s)
        let q = v * (1.0 - f * s)
        let t = v * (1.0 - (1.0 - f) * s)
        let (r, g, b): (Double, Double, Double)
        switch i {
        case 0: (r, g, b) = (v, t, p)
        case 1: (r, g, b) = (q, v, p)
        case 2: (r, g, b) = (p, v, t)
        case 3: (r, g, b) = (p, q, v)
        case 4: (r, g, b) = (t, p, v)
        default: (r, g, b) = (v, p, q)
        }
        return RGBColor(r: Float(r), g: Float(g), b: Float(b))
    }

    private static func wrapHue(_ h: Double) -> Double {
        let wrapped = h.truncatingRemainder(dividingBy: 1.0)
        return wrapped < 0 ? wrapped + 1.0 : wrapped
    }
}
