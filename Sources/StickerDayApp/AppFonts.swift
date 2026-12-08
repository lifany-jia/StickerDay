import CoreText
import SwiftUI

#if os(iOS)
import UIKit
#endif

enum AppFonts {
    static let siyinSongName = "SiyinSong-Regular"
    static let cheeseFoamOolongSongName = "CheeseFoamOolongSongLite-Bold"

    static func registerCustomFonts() {
        registerFont(named: "SiyinSong-Regular", extension: "otf")
        registerFont(named: "CheeseFoamOolongSongLite-Bold", extension: "ttf")
        configureNavigationTitleFonts()
    }

    static func titleFont(size: CGFloat, relativeTo textStyle: Font.TextStyle = .title3) -> Font {
        .custom(cheeseFoamOolongSongName, size: size, relativeTo: textStyle)
    }

    private static func registerFont(named resourceName: String, extension fileExtension: String) {
        guard let fontURL = fontURL(named: resourceName, extension: fileExtension) else {
            return
        }

        CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
    }

    private static func fontURL(named resourceName: String, extension fileExtension: String) -> URL? {
        let bundles = Bundle.allBundles + Bundle.allFrameworks
        return bundles.lazy.compactMap { bundle in
            bundle.url(forResource: resourceName, withExtension: fileExtension)
        }.first
    }

    private static func configureNavigationTitleFonts() {
        #if os(iOS)
        guard let titleFont = UIFont(name: cheeseFoamOolongSongName, size: 18),
              let largeTitleFont = UIFont(name: cheeseFoamOolongSongName, size: 34) else {
            return
        }

        UINavigationBar.appearance().titleTextAttributes = [.font: titleFont]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: largeTitleFont]
        #endif
    }
}
