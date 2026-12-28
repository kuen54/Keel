import AppKit
import SwiftUI

extension NSColor {
    static let agyBrand = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x4F / 255.0, green: 0x7C / 255.0, blue: 0xFF / 255.0, alpha: 1.0)
            : NSColor(srgbRed: 0x26 / 255.0, green: 0x48 / 255.0, blue: 0xFF / 255.0, alpha: 1.0)
    }
    static let agyStatusWaiting = NSColor(srgbRed: 0.961, green: 0.651, blue: 0.137, alpha: 1.0)
}

extension Color {
    static let agyBrand = Color(nsColor: .agyBrand)
    static let agyStatusWaiting = Color(rgb: 0xF5A623)

    init(rgb: UInt32, alpha: Double = 1.0) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

enum StrataPattern: Equatable {
    case solid, dense, diagonalHatch, stipple, horizontalHatch, outline, muted
}

enum BoreholeLithology: Int, Equatable, Hashable, CaseIterable {
    // Antigravity native classes (preserved)
    case carbon, argon, neon, hydrogen, claude, flash, other
    // Codex GPT external buckets (distinct architectural/mineral lithologies)
    case gptAstra, gptSol, gptTerra, gptLuna, gptCodex
    // Claude external buckets (distinct masonry/bedding lithologies)
    case claudeFable, claudeOpus, claudeSonnet, claudeHaiku
    // External fallback
    case externalOther
}

struct PilaSurfaceTokens: Equatable {
    let isDark, isNotch, isIncreasedContrast: Bool
    let canvas, paperWarm, paperCool: Color
    let ink, inkQuiet, inkSolid, inkMuted, inkFaint, inkWhisper: Color
    let hairline, halftoneDense, halftoneSparse, pathWhite, hoverWash: Color
    let orbBlue, orbIndigo, orbMint, orbCoral, orbRose: Color

    static let paper = Self(isDark: false, isNotch: false)
    static let matte = Self(isDark: true, isNotch: false)
    static let notch = Self(isDark: true, isNotch: true)

    init(isDark: Bool, isNotch: Bool, isIncreasedContrast: Bool = false) {
        let dark = isDark || isNotch
        self.isDark = dark
        self.isNotch = isNotch
        self.isIncreasedContrast = isIncreasedContrast

        // G8 columns are light, dark and (where different) notch.
        func color(_ light: UInt32, _ matte: UInt32, _ notch: UInt32? = nil) -> Color {
            Color(rgb: isNotch ? notch ?? matte : dark ? matte : light)
        }
        canvas = color(0xFDFDFD, 0x090A0C, 0x000000)
        paperWarm = color(0xEEECE8, 0x1A1917, 0x161514)
        paperCool = color(0xE9ECEF, 0x17191D, 0x131518)
        pathWhite = color(0xFFFFFF, 0xE9ECF2)
        orbCoral = color(0xFB8574, 0xFF8373)
        orbRose = color(0xFA8198, 0xFF6E88)
        orbBlue = color(0x719EF6, 0x6FA3FF)
        orbIndigo = color(0x8689EB, 0x8C8FF7)
        orbMint = color(0x5BD0B5, 0x4EDBB9)

        if isIncreasedContrast {
            ink = color(0x2A2928, 0xF4F2EE)
            inkQuiet = color(0x4A4845, 0xC2C0BB)
            inkSolid = color(0x3E3D3B, 0xE6E4DF)
            inkMuted = color(0x63615D, 0xA6A49F)
            inkFaint = color(0x7E7C78, 0x7A7873)
            inkWhisper = color(0xAFADA8, 0x4E4C47, 0x4A4843)
            hairline = color(0xB5B3AE, 0x4A4843, 0x45433F)
            halftoneDense = color(0x7E848A, 0x8A919C)
            halftoneSparse = color(0xAAB0B6, 0x474D58, 0x434954)
            hoverWash = ink.opacity(dark ? 0.09 : 0.07)
        } else {
            ink = color(0x3E3D3B, 0xE6E4DF)
            inkQuiet = color(0x6A6864, 0x9A9893)
            inkSolid = color(0x52504C, 0xC9C7C2)
            inkMuted = color(0x8A8884, 0x75736E, 0x8A8884)
            inkFaint = color(0xAEACA8, 0x57554F, 0x55534E)
            inkWhisper = color(0xCFCCC9, 0x36352F, 0x2E2D2A)
            hairline = color(0xDAD8D4, 0x2C2B28, 0x262523)
            halftoneDense = color(0x9EA4A8, 0x6D7480)
            halftoneSparse = color(0xC9CED4, 0x353A44, 0x2C3039)
            hoverWash = ink.opacity(dark ? 0.06 : 0.04)
        }
    }
}

// pila-v36-legacy — transitional aliases for views awaiting migration.
extension PilaSurfaceTokens {
    var cardWarm: Color { paperWarm }
    var cardCool: Color { paperCool }
    var cardElevated: Color { Color(rgb: isDark ? 0x363941 : 0xF6F5F2) }
    var inkPrimary: Color { ink }
    var inkSecondary: Color { inkSolid }
    var readableMetaInk: Color { inkQuiet }
    var decorativeInk: Color { inkMuted }
    var hairlineWarm: Color { hairline }
    var hairlineCool: Color { hairline }
    var perforationWarm: Color { inkWhisper }
    var perforationCool: Color { inkWhisper }
    var pathStroke: Color { pathWhite }
    var barcodeFill: Color { inkSolid }
    var glowBlue: Color { orbBlue }
    var glowIndigo: Color { orbIndigo }
    var glowMint: Color { orbMint }
    var glowCoral: Color { orbCoral }
    var glowRose: Color { orbRose }
    var signalTextBlue: Color { Color(rgb: isDark ? 0x8AB4FF : 0x1E54C8) }
    var signalTextMint: Color { Color(rgb: isDark ? 0x5FE3C1 : 0x0F6F58) }
    var signalTextAmber: Color { Color(rgb: isDark ? 0xFFB85C : 0x9A4D00) }
    var signalTextRed: Color { Color(rgb: isDark ? 0xFF8A9D : 0xB5233E) }
    var errorPillBg: Color { Color(rgb: 0xC22D48) }
    var errorPillFg: Color { Color(rgb: 0xFFFFFF) }
    var waitingPillBg: Color { Color(rgb: 0xF5A623) }
    var waitingPillFg: Color { Color(rgb: 0x181715) }
    var donePillBg: Color { Color(rgb: 0x28B894) }
    var donePillFg: Color { Color(rgb: 0x141517) }

    private var indigoRGB: UInt32 { isDark ? 0x8A8EF5 : 0x4549A3 }
    private var cobaltRGB: UInt32 { isDark ? 0x5E92FF : 0x285CE4 }
    private var fogRGB: UInt32 { isDark ? 0x2B303A : 0xD5D9DF }
    private var glowRGB: UInt32 { isDark ? 0xFF8373 : 0xFB8476 }
    private var sparseRGB: UInt32 { isDark ? 0x2B303A : 0xCFD4DA }
    private var denseRGB: UInt32 { isDark ? 0x687080 : 0x9DA4AE }

    var ceramicIndigo: Color { Color(rgb: indigoRGB) }
    var ceramicCobalt: Color { Color(rgb: cobaltRGB) }
    var ringTrackFog: Color { Color(rgb: fogRGB) }
    var ringBandTrack: Color { Color(rgb: isDark ? 0x323844 : 0xC7CBD1) }
    var opticalCoral: Color { Color(rgb: isDark ? 0xFF7D6E : 0xEB6B5C) }
    var opticalCoralGlow: Color { Color(rgb: glowRGB) }
    var opticalMint: Color { Color(rgb: isDark ? 0x4EDBB9 : 0x3EC8A8) }
    var opticalMintSpill: Color { glowMint }
    var mintPaperTapeBg: Color { Color(rgb: isDark ? 0x162622 : 0xE5F4EF) }
    var mintPaperTapeInk: Color { Color(rgb: isDark ? 0x5FE3C1 : 0x187A62) }

    var apertureChannelFill: Color { Color(rgb: isNotch ? 0x090A0D : isDark ? 0x0F1115 : 0xFDFDFD) }
    var apertureChannelBorder: Color { isDark ? .white.opacity(0.14) : inkPrimary.opacity(0.13) }
    var aperturePeak: Color { isDark ? opticalCoral : Color(rgb: 0xD45547) }
    var apertureShutterNormal: Color { Color(rgb: isDark ? 0x8E939D : 0x6A6C70) }
    var apertureAxisLine: Color { Color(rgb: isDark ? 0x333740 : 0xD4D3CE) }
    var apertureMeanDash: Color { Color(rgb: isDark ? 0x636874 : 0xA5A5A3) }
    var apertureBracketCobalt: Color { Color(rgb: isDark ? 0x6FA3FF : 0x285CE4) }
    var apertureFocusBlade: Color { Color(rgb: isDark ? 0x699BFF : 0x4D7FE8) }
    var dotScaleActive: Color { Color(rgb: isDark ? 0xD4D7DD : 0x3A3B3E) }
    var dotScaleEmpty: Color { Color(rgb: isDark ? 0x3C414C : 0xAEB3BA) }

    var mistGraySparse: Color { Color(rgb: sparseRGB) }
    var mistGrayDense: Color { Color(rgb: denseRGB) }
    var waitChipBg: Color { Color(rgb: isDark ? 0x32181B : 0xFDECE9) }
    var waitChipBorder: Color { Color(rgb: isDark ? 0x7A353D : 0xEFBAB4) }
    var waitChipFg: Color { signalTextRed }
    var branchRail: Color { Color(rgb: isDark ? 0x4A4E58 : 0xB9B8B4) }

    var risoCacheRead: Color { Color(rgb: isDark ? 0x4EDBB9 : 0x168068) }
    var risoInput: Color { Color(rgb: isDark ? 0x699BFF : 0x285CE4) }
    var risoOutput: Color { Color(rgb: isDark ? 0x969AF8 : 0x4549A3) }
    var risoCacheWrite: Color { Color(rgb: isDark ? 0xFF7B98 : 0xD64A6C) }
    var risoCliffNotch: Color { isDark ? opticalCoral : Color(rgb: 0xC4372E) }
    var timeNightIndigo: Color { ceramicIndigo }
    var timeDayCobalt: Color { ceramicCobalt }
    // Positive days must stay legible on both the cool card and the inspection wash.
    var yearActiveInk: Color { Color(rgb: isDark ? 0x9196A0 : 0x7D8187) }
    var yearMonthHighlight: Color { Color(rgb: isDark ? 0x212630 : 0xDFE5EC) }

    static func mixRGB(_ a: UInt32, _ b: UInt32, t: Double) -> Color {
        let amount = min(1, max(0, t))
        func channel(_ shift: Int) -> Double {
            let start = Double((a >> shift) & 255)
            let end = Double((b >> shift) & 255)
            return (start * (1 - amount) + end * amount) / 255
        }
        return Color(.sRGB, red: channel(16), green: channel(8), blue: channel(0))
    }

    func ceramicInk(mix: Double) -> Color {
        Self.mixRGB(indigoRGB, cobaltRGB, t: mix)
    }

    func ceramicInk(index: Int, endIndex: Int) -> Color {
        ceramicInk(mix: PilaDotRingDialLayout.ceramicMixFactor(index: index, endIndex: endIndex))
    }

    func urgentNeighborInk(filled: Bool) -> Color {
        Self.mixRGB(filled ? cobaltRGB : fogRGB, glowRGB, t: filled ? 0.36 : 0.48)
    }

    func mistGray(density: Double) -> Color {
        Self.mixRGB(sparseRGB, denseRGB, t: density)
    }

    func timeHourInk(hour: Int) -> Color {
        let h = Double(min(23, max(0, hour)))
        return ceramicInk(mix: (1 - cos(h * .pi / 12)) / 2)
    }
}

enum AlertPillKind: Equatable, Hashable { case error, waiting, done }

struct AlertPillStyle: Equatable {
    let bg: Color
    let fg: Color
}

/// Swiss Precision Telemetry palette supporting 7 studio presets across Light, Dark, and Notch modes.
struct AGYTheme: Equatable {
    static let bucketStyleRevision: Int = 4

    struct CacheKey: Hashable {
        let preset: TelemetryThemePreset
        let visualMode: TelemetryVisualMode
        let isDark: Bool
        let isNotch: Bool
        let isIncreasedContrast: Bool
        let singleSourcePrimary: ExternalModelBucket?
    }

    private typealias Palette = (
        c: UInt32, s: UInt32, r: (UInt32, Double), l: (UInt32, Double), ls: (UInt32, Double),
        rt: (UInt32, Double), i1: UInt32, i2: UInt32, i3: UInt32, a1: UInt32, a2: UInt32, ib: UInt32, ii: UInt32
    )

    static let panelWidth: CGFloat = 420
    static let controlRadius: CGFloat = 1.5

    let preset: TelemetryThemePreset
    let isDark: Bool
    let isNotch: Bool
    let isIncreasedContrast: Bool
    private var singleSourcePrimary: ExternalModelBucket? = nil

    let visualMode: TelemetryVisualMode
    let presentation: EffectiveVisualPresentation
    let pila: PilaSurfaceTokens

    // Rendering identity intentionally excludes the saved preference during palette lock.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.cacheKey == rhs.cacheKey }

    var cacheKey: CacheKey {
        CacheKey(preset: preset, visualMode: visualMode, isDark: isDark, isNotch: isNotch,
                 isIncreasedContrast: isIncreasedContrast, singleSourcePrimary: singleSourcePrimary)
    }

    /// Scope the entire chart tree (including cached artwork and hover layers)
    /// to the selected filter. A one-source row in ALL must keep its normal ink.
    func forUsageFilter(_ filter: UsageSourceFilter, hasFable: Bool) -> Self {
        forActiveSources(filter.agentSource.map { [$0] } ?? [], hasFable: hasFable)
    }

    func forActiveSources(_ activeSources: Set<AgentSource>, hasFable: Bool) -> Self {
        var copy = self
        switch activeSources.count == 1 ? activeSources.first : nil {
        case nil, .antigravity: copy.singleSourcePrimary = nil
        case .codex: copy.singleSourcePrimary = .gptAstra
        case .claudeCode: copy.singleSourcePrimary = hasFable ? .claudeFable : .claudeOpus
        }
        return copy
    }

    let canvas, surface, surfaceRaised: Color
    let hairline, hairlineStrong, reticle: Color
    let inkPrimary, inkSecondary, inkMuted: Color
    let accent, accentSoft, accentSecondary, accentTertiary, accentQuaternary: Color
    let isMultiColorSpectrum: Bool
    let invertedBg, invertedInk, signalAmber, signalRed, signalGreen: Color

    private static func palette(for preset: TelemetryThemePreset, dark: Bool) -> Palette {
        switch (preset, dark) {
        case (.monolith, false):
            return (0xF3F2EE, 0xEDECE7, (0xFBFAF7, 1), (0x000000, 0.105), (0x000000, 0.24),
                    (0x000000, 0.36), 0x131519, 0x575C68, 0x8B8F99, 0x2446FF, 0x4B5E88, 0x131519, 0xF3F2EE)
        case (.monolith, true):
            return (0x060709, 0x0B0D11, (0xFFFFFF, 0.065), (0xFFFFFF, 0.11), (0xFFFFFF, 0.24),
                    (0xFFFFFF, 0.38), 0xEFF1F6, 0x8C94A6, 0x565E6F, 0x5381FF, 0x8AA4D6, 0xEFF1F6, 0x060709)
        case (.google, false):
            return (0xF8F9FA, 0xF1F3F4, (0xFFFFFF, 1), (0x202124, 0.11), (0x202124, 0.24),
                    (0xEA4335, 0.42), 0x202124, 0x5F6368, 0x80868B, 0x1A73E8, 0xEA4335, 0x202124, 0xF8F9FA)
        case (.google, true):
            return (0x111318, 0x181B22, (0x4285F4, 0.105), (0xE8EAED, 0.12), (0xE8EAED, 0.26),
                    (0xFBBC04, 0.52), 0xE8EAED, 0x9AA0A6, 0x5F6368, 0x4285F4, 0xEA4335, 0x4285F4, 0xFFFFFF)
        case (.blueprint, false):
            return (0xE6ECF7, 0xDCE4F4, (0xF3F6FD, 1), (0x131B54, 0.14), (0x131B54, 0.30),
                    (0xD9480F, 0.48), 0x131B54, 0x3B4785, 0x6E7AB2, 0x1D3CF2, 0xD9480F, 0x131B54, 0xF3F6FD)
        case (.blueprint, true):
            return (0x141952, 0x1B2164, (0x7A9BFF, 0.11), (0x7A9BFF, 0.20), (0x7A9BFF, 0.38),
                    (0xFF6B35, 0.55), 0xF1F0E6, 0xA8B5E8, 0x7280BE, 0x7A9BFF, 0xFF6B35, 0xF1F0E6, 0x141952)
        case (.risograph, false):
            return (0xFAF4EC, 0xF2E9DD, (0xFFFBF5, 1), (0x1B1426, 0.13), (0x1B1426, 0.28),
                    (0x1E4BFF, 0.45), 0x1B1426, 0x534668, 0x8A7C9E, 0xDC1C6E, 0x1E4BFF, 0x1B1426, 0xFAF4EC)
        case (.risograph, true):
            return (0x0E0A18, 0x161026, (0xFF338B, 0.10), (0xFAF0F6, 0.14), (0x4D8BFF, 0.34),
                    (0x4D8BFF, 0.55), 0xFAF0F6, 0xB89DB5, 0x78617B, 0xFF338B, 0x4D8BFF, 0xFF338B, 0x0E0A18)
        case (.amber, false):
            return (0xF5F0E6, 0xECE5D8, (0xFCF9F2, 1), (0x1B1611, 0.13), (0x1B1611, 0.28),
                    (0x0E767A, 0.46), 0x1B1611, 0x605346, 0x928476, 0xC85010, 0x0E767A, 0x1B1611, 0xF5F0E6)
        case (.amber, true):
            return (0x0C0A08, 0x15120E, (0xF5A623, 0.10), (0xF5ECDC, 0.13), (0xF5A623, 0.32),
                    (0x2DD4BF, 0.52), 0xF5ECDC, 0xB39C7E, 0x725F48, 0xF5A623, 0x2DD4BF, 0xF5A623, 0x0C0A08)
        case (.racing, false):
            return (0xECF2ED, 0xE1EAE3, (0xF6FAF7, 1), (0x0D241B, 0.13), (0x0D241B, 0.28),
                    (0xB37400, 0.48), 0x0D241B, 0x325747, 0x608474, 0x0C734B, 0xB37400, 0x0D241B, 0xECF2ED)
        case (.racing, true):
            return (0x081711, 0x0E241B, (0x2DD488, 0.095), (0xECF5EE, 0.14), (0xF2B740, 0.34),
                    (0xF2B740, 0.54), 0xECF5EE, 0x8BB39C, 0x4F7560, 0x2DD488, 0xF2B740, 0xF2B740, 0x081711)
        case (.volt, false):
            return (0xF2F4F8, 0xE7EAF2, (0xFAFBFD, 1), (0x13161F, 0.12), (0x13161F, 0.28),
                    (0x6D28D9, 0.46), 0x13161F, 0x474D61, 0x7B8196, 0x3F6E00, 0x6D28D9, 0x13161F, 0xF2F4F8)
        case (.volt, true):
            return (0x08060F, 0x110D1E, (0xB36BFF, 0.11), (0xF3F6EA, 0.13), (0xB36BFF, 0.34),
                    (0xB36BFF, 0.55), 0xF3F6EA, 0xA39EB8, 0x66607B, 0xC8FF00, 0xB36BFF, 0xC8FF00, 0x08060F)
        }
    }

    init(preset: TelemetryThemePreset = .monolith, visualMode: TelemetryVisualMode = .instrument,
         colorScheme: ColorScheme, isNotch: Bool = false, isIncreasedContrast: Bool? = nil) {
        let presentation = EffectiveVisualPresentation(visualMode: visualMode, persistedPreset: preset,
                                                       isDark: colorScheme == .dark, isNotch: isNotch)
        let dark = presentation.isDark
        self.presentation = presentation
        self.visualMode = visualMode
        self.preset = presentation.effectivePreset
        self.isDark = dark
        self.isNotch = isNotch
        let contrast = isIncreasedContrast ?? (visualMode == .pila && NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        self.isIncreasedContrast = contrast
        let pila = PilaSurfaceTokens(isDark: dark, isNotch: isNotch, isIncreasedContrast: contrast)
        self.pila = pila
        if visualMode == .pila {
            canvas = pila.canvas
            surface = pila.paperWarm
            surfaceRaised = pila.paperCool
            hairline = pila.hairline
            hairlineStrong = pila.inkFaint
            reticle = pila.inkWhisper
            inkPrimary = pila.ink
            inkSecondary = pila.inkQuiet
            inkMuted = pila.inkMuted
            accent = pila.ink
            accentSecondary = pila.inkQuiet
            accentSoft = pila.hoverWash
            isMultiColorSpectrum = false
            accentTertiary = pila.inkSolid
            accentQuaternary = pila.ink
            invertedBg = pila.ink
            invertedInk = pila.canvas
            signalRed = pila.ink
            signalAmber = pila.ink
            signalGreen = pila.ink
            return
        }
        let p = Self.palette(for: presentation.effectivePreset, dark: dark)
        self.canvas = isNotch ? .black : Color(rgb: p.c)
        self.surface = isNotch ? .black : Color(rgb: p.s)
        self.surfaceRaised = Color(rgb: p.r.0, alpha: p.r.1)
        self.hairline = Color(rgb: p.l.0, alpha: p.l.1)
        self.hairlineStrong = Color(rgb: p.ls.0, alpha: p.ls.1)
        self.reticle = Color(rgb: p.rt.0, alpha: p.rt.1)
        self.inkPrimary = Color(rgb: p.i1)
        self.inkSecondary = Color(rgb: p.i2)
        self.inkMuted = Color(rgb: p.i3)
        self.accent = Color(rgb: p.a1)
        self.accentSecondary = Color(rgb: p.a2)
        self.invertedBg = Color(rgb: p.ib)
        self.invertedInk = Color(rgb: p.ii)
        self.accentSoft = self.accent.opacity(dark ? 0.16 : 0.10)
        let google = (preset == .google)
        self.isMultiColorSpectrum = google
        self.accentTertiary = google ? Color(rgb: dark ? 0xFBBC04 : 0xEB9E00) : self.accentSecondary
        self.accentQuaternary = google ? Color(rgb: dark ? 0x34A853 : 0x188038) : self.accent
        // Dark Amber already uses the standard warning amber as its working ink.
        let warningAmber: UInt32 = preset == .amber ? 0xFFCE69 : 0xF5A623
        self.signalAmber = google ? self.accentTertiary : Color(rgb: dark ? warningAmber : 0xDA8505)
        self.signalRed = Color(rgb: google ? (dark ? 0xEA4335 : 0xD93025) : (dark ? 0xFF4D4F : 0xDE3739))
        self.signalGreen = google ? self.accentQuaternary : Color(rgb: dark ? 0x2FD47A : 0x16A357)
    }

    func alertPillStyle(for kind: AlertPillKind) -> AlertPillStyle {
        if visualMode == .pila {
            return AlertPillStyle(bg: pila.paperWarm, fg: pila.ink)
        }
        // Among the studio signals only Google's light red and green have higher contrast with white.
        switch kind {
        case .error: return AlertPillStyle(bg: signalRed, fg: isMultiColorSpectrum && !isDark ? .white : .black)
        case .waiting: return AlertPillStyle(bg: signalAmber, fg: .black)
        case .done: return AlertPillStyle(bg: signalGreen, fg: isMultiColorSpectrum && !isDark ? .white : .black)
        }
    }

    func tabAccent(index: Int) -> Color {
        guard isMultiColorSpectrum else { return accent }
        return [accent, accentSecondary, accentTertiary, accentQuaternary][((index % 4) + 4) % 4]
    }

    func elevationColor(normalized: Double) -> Color {
        guard isMultiColorSpectrum else { return normalized < 0.55 ? accentSecondary : accent }
        return normalized < 0.28 ? accentQuaternary : (normalized < 0.54 ? accentTertiary : (normalized < 0.78 ? accentSecondary : accent))
    }

    private var graphiteInk: Color { inkPrimary.opacity(isDark ? 0.74 : 0.68) }

    /// Split strip, source badges and primary model swatches share an ink.
    func sourceAccent(for source: AgentSource) -> Color {
        if singleSourcePrimary != nil { return accent }
        switch source {
        case .antigravity: return accent
        case .codex: return accentSecondary
        case .claudeCode: return isMultiColorSpectrum ? accentQuaternary : graphiteInk
        }
    }

    /// Google reserves red, yellow and green for replay status signals.
    func replayHarnessAccent(for source: AgentSource) -> Color {
        switch source {
        case .antigravity: return accent
        case .codex: return isMultiColorSpectrum ? Color(rgb: isDark ? 0x8AB4F8 : 0x174EA6) : accentSecondary
        case .claudeCode: return graphiteInk
        }
    }

    func tokenChannelColor(_ channel: TokenChannel) -> Color {
        guard isMultiColorSpectrum else { return accentSecondary }
        switch channel {
        case .cacheRead:  return accentQuaternary
        case .input:      return accentTertiary
        case .output:     return accentSecondary
        case .cacheWrite: return accent
        }
    }

    func modelColor(_ mc: ModelClass, focused: Bool = false, anyFocused: Bool = false) -> Color {
        if anyFocused { return focused ? accent : inkMuted.opacity(isDark ? 0.32 : 0.25) }
        switch (preset, mc) {
        case (_, .carbon):          return accent
        case (.monolith, .argon):   return inkPrimary.opacity(0.82)
        case (.monolith, .claude):  return inkPrimary.opacity(0.72)
        case (.monolith, .neon):    return inkPrimary.opacity(0.62)
        case (.monolith, .hydrogen):return inkPrimary.opacity(0.48)
        case (.monolith, .flash):   return inkPrimary.opacity(0.36)
        case (.monolith, .other):   return inkMuted.opacity(0.48)
        case (.google, .claude):    return accentSecondary
        case (.google, .neon):      return Color(rgb: isDark ? 0xFBBC04 : 0xF29900)
        case (.google, .argon):     return Color(rgb: isDark ? 0x34A853 : 0x188038)
        case (.google, .hydrogen):  return Color(rgb: isDark ? 0x8AB4F8 : 0x4285F4)
        case (.google, .flash):     return Color(rgb: isDark ? 0x81C995 : 0x34A853)
        case (.google, .other):     return inkMuted.opacity(0.68)
        case (_, .argon):           return accent.opacity(0.76)
        case (_, .neon):            return accent.opacity(0.56)
        case (_, .claude):          return accentSecondary
        case (_, .hydrogen):        return accentSecondary.opacity(0.78)
        case (_, .flash):           return accentSecondary.opacity(0.58)
        case (_, .other):           return inkMuted.opacity(0.55)
        }
    }

    func modelColor(_ id: String?, focused: Bool = false, anyFocused: Bool = false) -> Color {
        guard let raw = id, !raw.isEmpty else { return modelColor(.other, focused: focused, anyFocused: anyFocused) }
        return bucketColor(id: raw, sources: [], focused: focused, anyFocused: anyFocused)
    }

    func modelPattern(_ mc: ModelClass) -> StrataPattern {
        guard preset.usesMonochromeStrata else { return .solid }
        switch mc {
        case .carbon:   return .solid
        case .argon:    return .dense
        case .neon:     return .diagonalHatch
        case .hydrogen: return .stipple
        case .flash:    return .muted
        case .claude:   return .horizontalHatch
        case .other:    return .outline
        }
    }

    // MARK: - Bucket-Aware Multi-Harness Model Styling (Unified Across Classic & Instrument)

    private enum ResolvedBucket {
        case agy(ModelClass)
        case external(ExternalModelBucket)
    }

    private static func resolveBucket(id: String, sources: Set<AgentSource>) -> ResolvedBucket {
        let lower = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return .agy(.other) }
        if let ext = ExternalModelBucket(rawValue: lower) { return .external(ext) }
        if let mc = ModelClass(rawValue: lower) { return .agy(mc) }
        if lower.hasPrefix(ModelFocusTarget.aggregatedTailPrefix) { return .agy(.other) }
        if lower.contains("gpt") || lower.contains("codex") || lower.contains("astra")
            || lower.contains("-sol") || lower.hasSuffix("sol")
            || lower.contains("-terra") || lower.contains("-luna")
            || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") {
            return .external(ExternalModelBucket.classify(lower, source: .codex))
        }
        if lower.contains("fable") || sources == [.claudeCode] {
            return .external(ExternalModelBucket.classify(lower, source: .claudeCode))
        }
        if sources == [.codex] {
            return .external(ExternalModelBucket.classify(lower, source: .codex))
        }
        return .agy(ModelClass.classify(lower))
    }

    /// Color, pattern and lithology jointly identify a bucket within the preset.
    func bucketColor(
        id: String,
        sources: Set<AgentSource> = [],
        focused: Bool = false,
        anyFocused: Bool = false,
        singleSourceMode: Bool = false
    ) -> Color {
        if anyFocused && !focused { return inkMuted.opacity(isDark ? 0.32 : 0.25) }
        switch Self.resolveBucket(id: id, sources: sources) {
        case .agy(let mc):
            if anyFocused && focused {
                return isMultiColorSpectrum ? modelColor(mc) : accent
            }
            return modelColor(mc)
        case .external(let ext):
            let base = externalBucketColor(ext, sources: sources, singleSourceMode: singleSourceMode)
            if anyFocused && focused {
                return ext == .externalOther ? accent : base
            }
            return base
        }
    }

    /// Distinct hatch / stipple / outline pattern for every bucket, preserving Monolith's monochrome ink-and-texture language
    /// and giving external Codex/Claude buckets immediately recognizable non-solid textures across themes.
    func bucketPattern(id: String, sources: Set<AgentSource> = []) -> StrataPattern {
        switch Self.resolveBucket(id: id, sources: sources) {
        case .agy(let mc):
            return modelPattern(mc)
        case .external(let ext):
            switch ext {
            case .gptAstra:      return .diagonalHatch
            case .gptSol:        return .stipple
            case .gptTerra:      return preset.usesMonochromeStrata ? .horizontalHatch : .diagonalHatch
            case .gptLuna:       return .outline
            case .gptCodex:      return .dense
            case .claudeFable:   return preset.usesMonochromeStrata ? .stipple : .horizontalHatch
            case .claudeOpus:    return .horizontalHatch
            case .claudeSonnet:  return preset.usesMonochromeStrata ? .diagonalHatch : .stipple
            case .claudeHaiku:   return .muted
            case .externalOther: return .stipple
            }
        }
    }

    /// Distinct geological core lithology texture for Borehole strata so Codex GPT & Claude external models never collide
    /// with AGY Gemini Carbon/Argon/Neon/Hydrogen/Flash/Claude textures.
    func bucketLithology(id: String, sources: Set<AgentSource> = []) -> BoreholeLithology {
        switch Self.resolveBucket(id: id, sources: sources) {
        case .agy(let mc):
            switch mc {
            case .carbon:   return .carbon
            case .argon:    return .argon
            case .neon:     return .neon
            case .hydrogen: return .hydrogen
            case .claude:   return .claude
            case .flash:    return .flash
            case .other:    return .other
            }
        case .external(let ext):
            switch ext {
            case .gptAstra:      return .gptAstra
            case .gptSol:        return .gptSol
            case .gptTerra:      return .gptTerra
            case .gptLuna:       return .gptLuna
            case .gptCodex:      return .gptCodex
            case .claudeFable:   return .claudeFable
            case .claudeOpus:    return .claudeOpus
            case .claudeSonnet:  return .claudeSonnet
            case .claudeHaiku:   return .claudeHaiku
            case .externalOther: return .externalOther
            }
        }
    }

    /// Deterministic integer bitmask for source sets (used in Equatable / TelemetryArtKey cache keys).
    static func sourceMask(_ sources: Set<AgentSource>) -> Int {
        sources.reduce(0) { $0 | $1.maskBit }
    }

    private func externalBucketColor(
        _ bucket: ExternalModelBucket, sources: Set<AgentSource>, singleSourceMode: Bool
    ) -> Color {
        if singleSourceMode || singleSourcePrimary != nil {
            switch bucket {
            case .gptAstra: return accent
            case .claudeFable: return singleSourcePrimary == .claudeOpus ? accentSecondary : accent
            case .claudeOpus: return singleSourcePrimary == .claudeOpus ? accent : accentSecondary
            case .gptSol: return accentSecondary
            case .gptTerra, .claudeSonnet: return isMultiColorSpectrum ? accentTertiary : accent.opacity(0.72)
            case .gptLuna, .claudeHaiku: return isMultiColorSpectrum ? accentQuaternary : accentSecondary.opacity(0.68)
            case .gptCodex: return inkPrimary.opacity(0.72)
            case .externalOther: return inkMuted
            }
        }

        switch bucket {
        case .gptAstra: return sourceAccent(for: .codex)
        case .gptSol: return isMultiColorSpectrum ? accentTertiary : accentSecondary.opacity(0.84)
        case .gptTerra: return accentSecondary.opacity(0.70)
        case .gptLuna: return isMultiColorSpectrum ? accentTertiary.opacity(0.72) : accentSecondary.opacity(0.56)
        case .gptCodex: return isMultiColorSpectrum ? modelColor(.hydrogen) : accentSecondary.opacity(0.44)
        case .claudeFable: return sourceAccent(for: .claudeCode)
        case .claudeOpus: return isMultiColorSpectrum ? accentQuaternary.opacity(0.76) : inkPrimary.opacity(isDark ? 0.56 : 0.52)
        case .claudeSonnet: return inkSecondary
        case .claudeHaiku: return inkSecondary.opacity(isDark ? 0.76 : 0.68)
        case .externalOther:
            if sources == [.codex] { return accentSecondary.opacity(0.50) }
            if sources == [.claudeCode] { return inkPrimary.opacity(0.46) }
            return inkMuted
        }
    }

    func heatmapColor(level: Int) -> Color {
        guard (1...4).contains(level) else { return hairline.opacity(isDark ? 0.90 : 0.85) }
        if visualMode == .pila {
            return [pila.halftoneSparse, pila.halftoneDense, pila.inkSolid, pila.ink][level - 1]
        }
        let ramp: [UInt32]
        switch (preset, isDark) {
        case (.monolith, false):  ramp = [0xD6E0FF, 0x94B0FF, 0x4775FF, 0x1A3DD1]
        case (.monolith, true):   ramp = [0x14244C, 0x24459E, 0x4075FA, 0x80ADFF]
        case (.google, false):    ramp = [0xCEEAD6, 0xFBBC04, 0xEA4335, 0x1A73E8]
        case (.google, true):     ramp = [0x1B4D2E, 0xB33226, 0x4285F4, 0xFBBC04]
        case (.blueprint, false): ramp = [0xF2C6B0, 0xE57A44, 0x5270FA, 0x162FD4]
        case (.blueprint, true):  ramp = [0x4D2214, 0xC94D20, 0x466AE6, 0x8CAAFF]
        case (.risograph, false): ramp = [0xC4D2FA, 0x5478FA, 0xE84D8E, 0xC4105D]
        case (.risograph, true):  ramp = [0x142652, 0x2E5BD6, 0xC9246E, 0xFF4797]
        case (.amber, false):     ramp = [0xB9DDD9, 0x3B9A9C, 0xDF7633, 0xB54308]
        case (.amber, true):      ramp = [0x0D3834, 0x1D8A7E, 0xC27A14, 0xFFB536]
        case (.racing, false):    ramp = [0xE6D3A3, 0xC99024, 0x2B9468, 0x085C3A]
        case (.racing, true):     ramp = [0x3D2E0E, 0xA87B1E, 0x1A945D, 0x38E094]
        case (.volt, false):      ramp = [0xD7C7FA, 0x8D5BF0, 0x649E12, 0x396300]
        case (.volt, true):       ramp = [0x2D174D, 0x7A3ED6, 0x84B800, 0xC8FF00]
        }
        return Color(rgb: ramp[level - 1])
    }
}

private struct AGYThemeKey: EnvironmentKey {
    static let defaultValue = AGYTheme(preset: .monolith, colorScheme: .light, isNotch: false)
}
private struct TelemetryStaticRenderKey: EnvironmentKey { static let defaultValue = false }
private struct TelemetryPanelVisibleKey: EnvironmentKey { static let defaultValue = true }

private struct TelemetryReduceMotionKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var telemetryReduceMotion: Bool { get { self[TelemetryReduceMotionKey.self] } set { self[TelemetryReduceMotionKey.self] = newValue } }
    var agyTheme: AGYTheme {
        get { self[AGYThemeKey.self] }
        set { self[AGYThemeKey.self] = newValue }
    }
    var telemetryStaticRender: Bool {
        get { self[TelemetryStaticRenderKey.self] }
        set { self[TelemetryStaticRenderKey.self] = newValue }
    }
    var telemetryPanelVisible: Bool {
        get { self[TelemetryPanelVisibleKey.self] }
        set { self[TelemetryPanelVisibleKey.self] = newValue }
    }
}
