import AppKit
import CoreText
import SwiftUI

/// G2. The app uses ATSApplicationFontsPath. Only standalone renderers and tests
/// need to register the two variable fonts explicitly, in their own process.
enum PilaType: CaseIterable {
    case title, heroValue, value, quiet, label, emphasis, micro, kpiUnit

    private static let faces = ["Geist-Medium", "GeistMono-Regular", "GeistMono-Medium"]

    static var isGeistAvailable: Bool {
        faces.allSatisfy { NSFont(name: $0, size: 10)?.fontName == $0 }
    }

    @discardableResult
    static func register(fontsDirectory: String) -> Bool {
        register(fontsDirectory: URL(fileURLWithPath: fontsDirectory, isDirectory: true))
    }

    @discardableResult
    static func register(fontsDirectory: URL) -> Bool {
        for family in ["Geist", "GeistMono"] {
            let url = fontsDirectory.appendingPathComponent(family + "[wght].ttf")
            guard FileManager.default.isReadableFile(atPath: url.path) else { return false }
            // Re-registering the same file returns false. Verify the actual source
            // and PostScript names so an unrelated installed font cannot mask it.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            for face in faces where face.hasPrefix(family + "-") {
                guard let font = NSFont(name: face, size: 10), font.fontName == face,
                      let source = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                      source.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else { return false }
            }
        }
        return isGeistAvailable
    }

    static func assertFontsResolved() {
        #if DEBUG
        assert(isGeistAvailable, "Missing Geist or Geist Mono. Check Resources/Fonts and ATSApplicationFontsPath.")
        #endif
    }

    private var isDisplay: Bool { self == .title || self == .heroValue }
    var size: CGFloat { isDisplay ? 22 : self == .micro ? 9 : 10 }
    var lineHeight: CGFloat { isDisplay ? 24 : self == .micro ? 14 : 17 }
    var weight: NSFont.Weight {
        switch self {
        case .title, .heroValue, .emphasis, .kpiUnit: return .medium
        default: return .regular
        }
    }

    var tracking: CGFloat {
        switch self {
        case .title, .heroValue: return -0.025 * size
        case .label, .micro: return 0.06 * size
        default: return 0.02 * size
        }
    }

    func tracking(language: AppLanguage) -> CGFloat { language == .en ? tracking : 0 }

    var font: Font { font(language: .en) }
    var nsFont: NSFont { nsFont(language: .en) }
    var ctFont: CTFont { nsFont as CTFont }

    func font(language: AppLanguage) -> Font { Font(nsFont(language: language)) }

    func nsFont(language: AppLanguage, size override: CGFloat? = nil) -> NSFont {
        let pointSize = override ?? size
        let name = isDisplay ? "Geist-Medium" : weight == .medium ? "GeistMono-Medium" : "GeistMono-Regular"
        let base: NSFont
        if let face = NSFont(name: name, size: pointSize), face.fontName == name {
            base = face
        } else {
            Self.assertFontsResolved()
            // At 22pt the system display face is SF Pro Display.
            base = isDisplay ? .systemFont(ofSize: pointSize, weight: .medium)
                             : .monospacedSystemFont(ofSize: pointSize, weight: weight)
        }

        let fallback: String
        switch language {
        case .en, .zhHans: fallback = "PingFangSC-Regular"
        case .zhHant: fallback = "PingFangTC-Regular"
        case .ja: fallback = "HiraginoSans-W3"
        }
        let numbers: [NSFontDescriptor.FeatureKey: Any] = [
            .typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector,
        ]
        let descriptor = base.fontDescriptor.addingAttributes([
            .featureSettings: [numbers],
            .cascadeList: [NSFontDescriptor(name: fallback, size: pointSize)],
        ])
        return NSFont(descriptor: descriptor, size: pointSize) ?? base
    }

    private static let latin = try! NSRegularExpression(pattern: #"\p{Latin}+"#)
    private static let cjk = try! NSRegularExpression(
        pattern: #"[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\u3000-\u303F\uFF01-\uFF9F]+"#
    )

    static func uppercase(_ string: String, language: AppLanguage = .en) -> String {
        if string.utf8.allSatisfy({ $0 < 128 }) { return string.uppercased() }
        let locale = Locale(identifier: language.rawValue)
        let output = NSMutableString(string: string)
        let matches = latin.matches(in: string, range: NSRange(location: 0, length: output.length))
        for match in matches.reversed() {
            let word = output.substring(with: match.range)
            output.replaceCharacters(in: match.range, with: word.uppercased(with: locale))
        }
        return output as String
    }

    /// Keep the Latin and numeric runs tracked even in localized strings.
    static func cjkRanges(in string: String) -> [NSRange] {
        guard string.utf8.contains(where: { $0 >= 128 }) else { return [] }
        return cjk.matches(in: string, range: NSRange(string.startIndex..., in: string)).map(\.range)
    }

    func measuredWidth(_ string: String, language: AppLanguage) -> CGFloat {
        let run = NSMutableAttributedString(string: string, attributes: [
            .font: nsFont(language: language), .kern: tracking
        ])
        for range in Self.cjkRanges(in: string) { run.removeAttribute(.kern, range: range) }
        return ceil(run.size().width)
    }

    func text(_ string: String, language: AppLanguage = .en) -> Text {
        let string = self == .heroValue ? Self.uppercase(string, language: language) : string
        var result = AttributedString(string)
        result.font = font(language: language)
        result.tracking = tracking
        for range in Self.cjkRanges(in: string) {
            if let indices = Range(range, in: result) { result[indices].tracking = 0 }
        }
        return Text(result)
    }
}

/// A single stroke weight for navigation and link arrows in every locale.
struct PilaArrowGlyph: View {
    let arrow: String
    let size: CGFloat

    init(_ arrow: String, size: CGFloat = 10) {
        self.arrow = arrow
        self.size = size
    }

    private var rotation: Angle {
        switch arrow {
        case "←", "‹": return .degrees(180)
        case "↑": return .degrees(-90)
        case "↓": return .degrees(90)
        case "↗": return .degrees(-45)
        default: return .zero
        }
    }

    var body: some View {
        Path { path in
            let chevron = arrow == "‹" || arrow == "›"
            let tip = size * (chevron ? 0.64 : 0.90)
            if !chevron {
                path.move(to: CGPoint(x: size * 0.1, y: size / 2))
                path.addLine(to: CGPoint(x: tip, y: size / 2))
            }
            path.move(to: CGPoint(x: tip - size * 0.26, y: size * 0.24))
            path.addLine(to: CGPoint(x: tip, y: size / 2))
            path.addLine(to: CGPoint(x: tip - size * 0.26, y: size * 0.76))
        }
        .stroke(style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round, lineJoin: .round))
        .frame(width: size, height: size)
        .rotationEffect(rotation)
        .accessibilityHidden(true)
    }
}
