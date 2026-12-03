import Foundation

/// An opaque sRGB color given as `#RRGGBB` in the config file.
public struct RGBColor: Equatable, Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `#RRGGBB` or `RRGGBB` (surrounding spaces allowed). Anything else is rejected.
    public init?(hex s: String) {
        var hex = s.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }), let v = UInt32(hex, radix: 16) else { return nil }
        self.init(red: UInt8((v >> 16) & 0xFF), green: UInt8((v >> 8) & 0xFF), blue: UInt8(v & 0xFF))
    }

    /// Lowercase `rrggbb` without the leading `#`.
    public var hexString: String {
        String(format: "%02x%02x%02x", red, green, blue)
    }

    public var redComponent: Double { Double(red) / 255 }
    public var greenComponent: Double { Double(green) / 255 }
    public var blueComponent: Double { Double(blue) / 255 }
}

/// The screen corner the dashboard panel is anchored to.
public enum PanelPosition: String, Equatable, Sendable {
    case topLeft = "top-left", topRight = "top-right"
    case bottomLeft = "bottom-left", bottomRight = "bottom-right"
}

/// User settings read from `~/.config/wallmon/config` (Ghostty-style `key = value` lines).
public struct Config: Equatable, Sendable {
    public static let defaultInterval = 2
    public static let intervalRange = 1...60

    public var background = RGBColor(red: 0x1F, green: 0x3A, blue: 0x5F)
    public var foreground = RGBColor(red: 0xFF, green: 0xFF, blue: 0xFF)
    public var accent = RGBColor(red: 0x4C, green: 0xC2, blue: 0xFF)
    /// Title text; `nil` means the computer name.
    public var label: String? = nil
    public var showTailscaleIP = true
    public var showLANIP = true
    /// Sampling interval in seconds.
    public var interval = Config.defaultInterval
    /// Screen corner the dashboard panel sits in.
    public var position: PanelPosition = .bottomLeft

    public init() {}

    public static var defaultPath: String {
        NSHomeDirectory() + "/.config/wallmon/config"
    }

    /// Reads the config file, falling back to defaults when it is missing or unreadable.
    public static func load(path: String = Config.defaultPath) -> Config {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return Config() }
        return parse(text)
    }

    /// Parses config text leniently: unknown keys are ignored and invalid values keep the default.
    public static func parse(_ text: String) -> Config {
        var cfg = Config()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "background": if let c = RGBColor(hex: value) { cfg.background = c }
            case "foreground": if let c = RGBColor(hex: value) { cfg.foreground = c }
            case "accent": if let c = RGBColor(hex: value) { cfg.accent = c }
            case "label":
                var v = value
                if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") {
                    v = String(v.dropFirst().dropLast())
                }
                cfg.label = v.isEmpty ? nil : v
            case "show-tailscale-ip": if let b = parseBool(value) { cfg.showTailscaleIP = b }
            case "show-lan-ip": if let b = parseBool(value) { cfg.showLANIP = b }
            case "interval":
                if let n = Int(value), intervalRange.contains(n) { cfg.interval = n }
            case "position": if let p = PanelPosition(rawValue: value) { cfg.position = p }
            default: break // unknown keys ignored
            }
        }
        return cfg
    }

    // Only "true" / "false" are accepted; anything else keeps the default
    // instead of silently flipping the setting off.
    static func parseBool(_ s: String) -> Bool? {
        switch s.lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }
}
