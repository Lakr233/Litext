import Foundation

enum LocalizedText {
    static let copy = NSLocalizedString("Copy", bundle: .module, comment: "Copy menu item")
    static let selectAll = NSLocalizedString("Select All", bundle: .module, comment: "Select all menu item")
    static let share = NSLocalizedString("Share", bundle: .module, comment: "Share menu item")
    static let openLink = NSLocalizedString("Open Link", bundle: .module, comment: "Open link menu item")
    static let copyLink = NSLocalizedString("Copy Link", bundle: .module, comment: "Copy link menu item")
    static let lookUp = NSLocalizedString("Look Up “%@”", bundle: .module, comment: "Menu item that looks up the quoted selection in the dictionary")
    static let translate = NSLocalizedString("Translate “%@”", bundle: .module, comment: "Menu item that translates the quoted selection")
    static let shareEllipsis = NSLocalizedString("Share…", bundle: .module, comment: "Share submenu")
    static let speech = NSLocalizedString("Speech", bundle: .module, comment: "Speech submenu")
    static let startSpeaking = NSLocalizedString("Start Speaking", bundle: .module, comment: "Speech menu item")
    static let stopSpeaking = NSLocalizedString("Stop Speaking", bundle: .module, comment: "Speech menu item")
}
