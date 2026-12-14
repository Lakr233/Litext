import Foundation

nonisolated struct CatalogLaunchOptions: Equatable, Sendable {
    enum StreamingEffect: String, CaseIterable, Sendable {
        case none, fade, fadeUp
    }

    var page: CatalogPageID?
    var isSlowMotion = false
    var streamingEffect: StreamingEffect?
    var isAutoScrolling = false

    static let slowMotionSpeed = 0.1
    static let current = CatalogLaunchOptions(arguments: ProcessInfo.processInfo.arguments)

    init(arguments: [String]) {
        var values: [String: String] = [:]
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            let next = arguments.index(after: index)
            guard argument.hasPrefix("-"), next < arguments.endIndex else {
                index = next
                continue
            }
            values[String(argument.dropFirst())] = arguments[next]
            index = arguments.index(after: next)
        }

        page = values["page"].flatMap(CatalogPageID.init(rawValue:))
            ?? values["demo"].flatMap(Self.page(forDemo:))
        isSlowMotion = values["slowMotion"].map(Self.isTrue) ?? false
        streamingEffect = values["effect"].flatMap(StreamingEffect.init(rawValue:))
        isAutoScrolling = values["autoScroll"].map(Self.isTrue) ?? false
    }

    static func page(forDemo name: String) -> CatalogPageID? {
        switch name {
        case "streaming": .streaming
        case "numeric": .numericTransition
        case "reuse": .cellReuse
        default: nil
        }
    }

    private static func isTrue(_ value: String) -> Bool {
        ["yes", "true", "1"].contains(value.lowercased())
    }
}
