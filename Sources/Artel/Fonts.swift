import AppKit
import ArtelCore
import CoreText
import Observation
import SwiftUI

@MainActor
@Observable
final class AppFonts {
    static let shared = AppFonts()
    var settings = FontSettings()

    init() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
            FontFamilies.prewarm()
        }
    }
}

extension FontChoice {
    func nsFont(monospaced: Bool, weight: NSFont.Weight = .regular) -> NSFont {
        let size = CGFloat(size)
        if let family, let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            guard weight != .regular else { return font }
            return NSFontManager.shared.convert(font, toHaveTrait: weight >= .semibold ? .boldFontMask : [])
        }
        return monospaced ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    func font(monospaced: Bool) -> Font {
        if let family { return .custom(family, fixedSize: CGFloat(size)) }
        return .system(size: CGFloat(size), design: monospaced ? .monospaced : .default)
    }
}

enum FontFamilies {
    private static let lock = NSLock()
    private static var cachedAll: [String]?
    private static var cachedMonospaced: [String]?
    private static var prewarming = false

    @MainActor static var all: [String] {
        if let cached = lock.withLock({ cachedAll }) { return cached }
        let families = loadAll()
        lock.withLock { cachedAll = families }
        return families
    }

    @MainActor static var monospaced: [String] {
        if let cached = lock.withLock({ cachedMonospaced }) { return cached }
        let families = loadMonospaced()
        lock.withLock { cachedMonospaced = families }
        return families
    }

    static func prewarm() {
        let shouldStart: Bool = lock.withLock {
            guard !prewarming, cachedMonospaced == nil || cachedAll == nil else { return false }
            prewarming = true
            return true
        }
        guard shouldStart else { return }
        DispatchQueue.global(qos: .utility).async {
            if lock.withLock({ cachedMonospaced == nil }) {
                let mono = loadMonospaced()
                lock.withLock { cachedMonospaced = mono }
            }
            if lock.withLock({ cachedAll == nil }) {
                let allFamilies = loadAll()
                lock.withLock { cachedAll = allFamilies }
            }
            lock.withLock { prewarming = false }
        }
    }

    private static func loadAll() -> [String] {
        ((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func loadMonospaced() -> [String] {
        let traits: [CFString: Any] = [kCTFontSymbolicTrait: CTFontSymbolicTraits.traitMonoSpace.rawValue]
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute: traits] as CFDictionary)
        let mandatory = Set([kCTFontTraitsAttribute as String]) as CFSet
        let matched = (CTFontDescriptorCreateMatchingFontDescriptors(descriptor, mandatory) as? [CTFontDescriptor]) ?? []
        var families = Set<String>()
        families.reserveCapacity(matched.count)
        for item in matched {
            if let family = CTFontDescriptorCopyAttribute(item, kCTFontFamilyNameAttribute) as? String,
               !family.hasPrefix(".") {
                families.insert(family)
            }
        }
        return families.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
