@_exported import CoreGraphics
@_exported import CoreText
@_exported import Foundation

#if canImport(UIKit) && !os(watchOS)
    @_exported import UIKit

    public typealias PlatformView = UIView
    public typealias PlatformBezierPath = UIBezierPath
    public typealias PlatformColor = UIColor
    public typealias PlatformFont = UIFont
    public typealias PlatformApplication = UIApplication

    let defaultSelectionTint = UIColor.systemBlue.withAlphaComponent(0.1)
    let defaultLinkHighlightFallbackColor = UIColor.systemBlue
    let defaultSelectionHandleTint = UIColor.systemBlue
#elseif canImport(AppKit)
    @_exported import AppKit

    public typealias PlatformView = NSView
    public typealias PlatformBezierPath = NSBezierPath
    public typealias PlatformColor = NSColor
    public typealias PlatformFont = NSFont
    public typealias PlatformApplication = NSApplication

    let defaultSelectionTint = NSColor.linkColor.withAlphaComponent(0.1)
    let defaultLinkHighlightFallbackColor = NSColor.systemBlue

    extension NSColor {
        static var label: NSColor {
            .labelColor
        }
    }
#endif
