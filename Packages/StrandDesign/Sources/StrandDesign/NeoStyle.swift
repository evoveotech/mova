import SwiftUI

// MARK: - MOVA screens: tokens
//
// The colours, type and shapes the character-led iPhone screens add on top of `StrandPalette`. Anything
// the palette already had (canvas, cards, text, Charge and Effort colours) is reused, not redefined.

public enum NeoStyle {
    // MARK: Scenes

    public struct Scene: Equatable, Sendable {
        public let sky: Color
        public let hill: Color
    }

    /// The little world a character stands in. The same in light and dark: it is a picture, not a surface.
    public static func scene(_ mood: CharacterMood) -> Scene {
        switch mood {
        case .ready:  return Scene(sky: Color(hex: "#9BCBF7"), hill: Color(hex: "#78B3EA"))
        case .steady: return Scene(sky: Color(hex: "#FFDB7D"), hill: Color(hex: "#F2C558"))
        case .low:    return Scene(sky: Color(hex: "#F8B896"), hill: Color(hex: "#EA9F78"))
        case .asleep: return Scene(sky: Color(hex: "#28315F"), hill: Color(hex: "#1E264D"))
        case .train:  return Scene(sky: Color(hex: "#F9B9C4"), hill: Color(hex: "#EE9DAD"))
        case .party:  return Scene(sky: Color(hex: "#CDBDF8"), hill: Color(hex: "#B5A1EE"))
        }
    }

    public static let sun = Color(hex: "#FFF6D6")
    public static let moon = Color(hex: "#FFF1C2")
    public static let star = Color(hex: "#AEB8EE")
    /// Text on a scene. Fixed, because scenes do not change with the theme.
    public static let onScene = Color(hex: "#16181D")
    public static let onSceneSoft = Color(hex: "#2A303A")
    public static let onNight = Color.white
    public static let onNightSoft = Color(hex: "#C9D0EE")
    /// Behind a character in the picker. Tinted, so the white ones show.
    public static let pickerTile = Color(light: "#DCE4F0", dark: "#3A4256")

    // MARK: Data

    public static let rest = Color(light: "#6A57D5", dark: "#9A8CF0")
    public static let stageAwake = Color(light: "#F0A04B", dark: "#F5B266")
    public static let stageREM = Color(light: "#4FA9E0", dark: "#6DBCEB")
    public static let stageLight = Color(light: "#8D84E0", dark: "#A59DF0")
    public static let stageDeep = Color(light: "#40358F", dark: "#7466D6")

    /// Charge on its three bands, from the palette's own recovery ramp.
    public static func charge(_ value: Double) -> Color {
        value < 34 ? StrandPalette.recovery030 : value < 67 ? StrandPalette.recovery055 : StrandPalette.chargeColor
    }

    // MARK: Type — all scale with the reader's text size
    //
    // The Apple Health/Fitness standard (spec 024): bold screen titles, semibold
    // card titles and labels, bold — never heavy — numerals, 17 pt body.

    public static let screenTitle = Font.system(.largeTitle, weight: .bold)
    public static let headline = Font.system(.title2, weight: .bold)
    public static let cardTitle = Font.system(.headline, weight: .semibold)
    public static let bigNumber = Font.system(.largeTitle, weight: .bold)
    public static let number = Font.system(.title2, weight: .bold)
    public static let rowNumber = Font.system(.headline, weight: .bold)
    public static let body = Font.system(.body)
    public static let bodyStrong = Font.system(.body, weight: .semibold)
    public static let button = Font.system(.body, weight: .semibold)
    public static let label = Font.system(.footnote, weight: .semibold)
    public static let note = Font.system(.caption)
    public static let noteStrong = Font.system(.caption, weight: .semibold)

    // MARK: Shape

    public static let heroRadius: CGFloat = 30
    public static let cardRadius: CGFloat = 24
    public static let tileRadius: CGFloat = 22
    public static let barHeight: CGFloat = 6
    public static let stageBarHeight: CGFloat = 10
    public static let minHitTarget: CGFloat = 44
}
