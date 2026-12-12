import SwiftUI
import UIKit

/// A country's flag, round (Szukaj's "Kraj", Mateusz 2026-12-12: "na liście
/// podpowiedzi ikonka flagi kraju"; variant A of `szukaj-kraj/flagi.png`).
/// The flags are the server's countries' (`library/countries.py`), drawn
/// into the assets by `ios/scripts/make-flags.py`; a land with no flag of
/// its own today (Persia, Tibet) has a globe.
struct CountryFlag: View {
    /// The country's term ("country:it") or key ("it").
    let key: String
    var side: CGFloat = 18

    var body: some View {
        Group {
            if let image = Self.image(key) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Image(systemName: "globe.europe.africa")
                    .resizable()
                    .scaledToFit()
                    .padding(side * 0.12)
                    .foregroundStyle(Theme.ink)
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    static let prefix = "country:"

    static func image(_ key: String) -> UIImage? {
        let country = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
        return UIImage(named: "flag-" + country)
    }
}
