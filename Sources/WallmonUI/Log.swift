import os

/// Unified-logging channels; read with `log stream --predicate 'subsystem == "com.higarin.wallmon"'`.
public enum Log {
    public static let subsystem = "com.higarin.wallmon"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let window = Logger(subsystem: subsystem, category: "window")
    public static let render = Logger(subsystem: subsystem, category: "render")
    public static let config = Logger(subsystem: subsystem, category: "config")
}
