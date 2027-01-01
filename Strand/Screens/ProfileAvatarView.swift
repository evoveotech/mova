import SwiftUI
import Foundation
import StrandDesign
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - ProfileAvatarView
//
// The one reusable avatar element: renders the user's chosen on-device photo (Circle-cropped)
// if set, else the existing `person.crop.circle` SF Symbol fallback. Takes a `size` so the
// compact Today header and the large Settings row reuse the same view. Pure presentation — it's
// handed the stored JPEG bytes (`ProfileStore.avatarImageData`); it never touches storage.
//
// LOCAL-ONLY: the photo lives in UserDefaults on this device and is never uploaded (MOVA is
// fully offline). This view just draws whatever bytes it's given.

struct ProfileAvatarView: View {
    /// The stored profile photo bytes, or nil to show the default icon.
    var imageData: Data?
    /// Diameter in points (header ≈ 25–26, Settings ≈ 64).
    var size: CGFloat
    /// Icon tint for the fallback symbol (defaults to the header's secondary text tone).
    var fallbackTint: Color = StrandPalette.textSecondary
    #if os(iOS)
    @AppStorage(NeoCharacter.storageKey) private var characterRaw = NeoCharacter.goose.rawValue
    #endif

    init(imageData: Data?, size: CGFloat, fallbackTint: Color = StrandPalette.textSecondary) {
        self.imageData = imageData
        self.size = size
        self.fallbackTint = fallbackTint
    }

    var body: some View {
        if let image = decodedImage {
            image
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
                // A faint hairline ring so the photo edge reads cleanly on any card/canvas.
                .overlay(Circle().strokeBorder(StrandPalette.hairline, lineWidth: 1))
        } else {
            #if os(iOS)
            if NeoDesign.enabled {
                // No photo: the wearer's own character, in place of the old ring logo.
                CharacterView(.resolve(characterRaw), mood: .steady, lively: false)
                    .scaleEffect(1.2)
                    .frame(width: size, height: size)
                    .background(StrandPalette.surfaceRaised)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            } else {
                // Fallback: the MOVA loop BrandMark (the green ring + white core) instead of a generic
                // person glyph — the default avatar is now on-brand. BrandMark is intrinsically square and
                // sized off a single edge length, so it fills the same `size` footprint a photo / the old
                // symbol did, keeping the header and Settings layouts unchanged.
                BrandMark(size: size)
                    .frame(width: size, height: size)
            }
            #else
            // Fallback: the MOVA loop BrandMark (the green ring + white core) instead of a generic
            // person glyph — the default avatar is now on-brand. BrandMark is intrinsically square and
            // sized off a single edge length, so it fills the same `size` footprint a photo / the old
            // symbol did, keeping the header and Settings layouts unchanged.
            BrandMark(size: size)
                .frame(width: size, height: size)
            #endif
        }
    }

    /// Decode the stored bytes through the platform bitmap type (`NSImage`/`UIImage`) into a
    /// SwiftUI `Image` via the shared `Image(platformImage:)` bridge. nil on no data / bad bytes.
    /// spec 036 FR-15: this ran a full JPEG decode on EVERY `body` evaluation (the avatar sits on
    /// the Today header, which re-renders at the live-HR cadence). The photo changes only when the
    /// user picks a new one, so decode once per distinct byte payload and memoize the result —
    /// a failed decode is memoized too, so bad bytes don't retry forever. One entry is enough:
    /// every avatar instance shows the SAME stored photo.
    private var decodedImage: Image? {
        guard let imageData else { return nil }
        if let cache = DecodeCache.current, cache.data == imageData { return cache.image }
        let image = PlatformImage(data: imageData).map { Image(platformImage: $0) }
        DecodeCache.current = (imageData, image)
        return image
    }

    /// Single-entry decode memo, keyed by exact bytes. `body` runs on the main thread, so no lock.
    private enum DecodeCache {
        static var current: (data: Data, image: Image?)? = nil
    }
}

// MARK: - Avatar downscaling
//
// Shrinks a picked photo to a small square JPEG before it's persisted, so the UserDefaults blob
// stays tiny (a full-res phone photo would be megabytes). Built on ImageIO/CoreGraphics, which are
// identical across macOS and iOS — no UIKit/AppKit divergence in the resize path.

enum AvatarImage {
    /// Downscale `data` so its longest side is at most `maxDimension` points and re-encode as JPEG.
    /// Returns nil if the bytes can't be decoded (caller may fall back to the raw bytes).
    /// - `maxDimension`: the cap on the longest edge (default 256 — plenty for a circle-cropped avatar).
    /// - `quality`: JPEG quality 0...1.
    static func downscaledJPEG(from data: Data, maxDimension: CGFloat = 256, quality: CGFloat = 0.8) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // honour EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension),
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let out = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

#if DEBUG
#Preview("ProfileAvatar") {
    VStack(spacing: 24) {
        // Fallback (no photo) at header + Settings sizes.
        HStack(spacing: 24) {
            ProfileAvatarView(imageData: nil, size: 26)
            ProfileAvatarView(imageData: nil, size: 64)
        }
        Text("No photo → person.crop.circle fallback")
            .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
    }
    .padding(40)
    .frame(width: 360, height: 240)
    .background(StrandPalette.surfaceBase)
    .preferredColorScheme(.dark)
}
#endif
