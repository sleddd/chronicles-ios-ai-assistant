import SwiftUI
import CoreText

/// Makes the bundled fonts available to the whole app, on the iPad and the Mac alike: Work Sans
/// for headings and Open Sans for the text under them, as in Chronicles. Each is one variable
/// font file holding every weight.
enum FontRegistry {
    static func registerWorkSans() {
        for fileName in ["WorkSans", "OpenSans"] {
            guard let fontURL = Bundle.main.url(forResource: fileName, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
        }
    }
}
