import Foundation

enum NotchHeader: Int {
    case playback, hud, battery, expanded

    static func resolve(expanded: Bool, systemHUD: Bool, inlineHUD: Bool, battery: Bool) -> Self {
        if expanded { return .expanded }
        if systemHUD { return inlineHUD ? .hud : .playback }
        return battery ? .battery : .playback
    }
}

enum NotchPlayback {
    case empty, face, fuel, focus, music, lyrics, inlineMusic

    static func resolve(hidden: Bool, focus: Bool, media: Bool, lyrics: Bool, inlineMusic: Bool,
                        rocket: Bool, face: Bool) -> Self {
        if hidden { return .empty }
        if focus { return .focus }
        if media {
            if lyrics { return .lyrics }
            return inlineMusic ? .inlineMusic : .music
        }
        if rocket { return .fuel }
        return face ? .face : .empty
    }

    static let inlineTitleWidth: CGFloat = 380
    static let musicSpacing: CGFloat = 8

    func width(notch: CGFloat, gap: CGFloat, side: CGFloat, lyricsSlot: CGFloat) -> CGFloat {
        switch self {
        case .empty: return max(0, notch - 20)
        case .face: return max(0, notch - 20) + side + 30 + 16
        case .inlineMusic: return Self.inlineTitleWidth + 2 * (side + Self.musicSpacing)
        case .lyrics: return gap + 2 * max(side, lyricsSlot)
        case .music, .focus, .fuel: return gap + 2 * side
        }
    }
}
