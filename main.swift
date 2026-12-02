// wallmon
// Renders system info (hostname, IPs, CPU / memory / disk usage) into a PNG
// and sets it as the desktop wallpaper. Meant to be run periodically
// from a LaunchAgent so a remote-desktop session shows, at a glance,
// which machine you are on and how it is doing.
//
// Config: ~/.config/wallmon/config  (Ghostty-style "key = value" lines)
//   background         hex color, e.g. #1F3A5F
//   foreground         hex color
//   accent             hex color (bars / highlights)
//   label              big title text (default: ComputerName)
//   show-tailscale-ip  true / false
//   show-lan-ip        true / false
// Unknown keys are ignored; missing file or keys fall back to defaults.

import Foundation
import AppKit

// MARK: - Config

struct Config {
    var background: NSColor = NSColor(srgbRed: 0x1F / 255.0, green: 0x3A / 255.0, blue: 0x5F / 255.0, alpha: 1)
    var foreground: NSColor = .white
    var accent: NSColor = NSColor(srgbRed: 0x4C / 255.0, green: 0xC2 / 255.0, blue: 0xFF / 255.0, alpha: 1)
    var label: String? = nil
    var showTailscaleIP = true
    var showLANIP = true
}

func parseHexColor(_ s: String) -> NSColor? {
    var hex = s.trimmingCharacters(in: .whitespaces)
    if hex.hasPrefix("#") { hex.removeFirst() }
    guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }), let v = UInt32(hex, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255.0,
                   green: CGFloat((v >> 8) & 0xFF) / 255.0,
                   blue: CGFloat(v & 0xFF) / 255.0,
                   alpha: 1)
}

// Only "true" / "false" are accepted; anything else keeps the default
// instead of silently flipping the setting off.
func parseBool(_ s: String) -> Bool? {
    switch s.lowercased() {
    case "true": return true
    case "false": return false
    default: return nil
    }
}

func loadConfig() -> Config {
    var cfg = Config()
    let path = NSHomeDirectory() + "/.config/wallmon/config"
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return cfg }
    for raw in text.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        guard let eq = line.firstIndex(of: "=") else { continue }
        let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
        let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        switch key {
        case "background": if let c = parseHexColor(value) { cfg.background = c }
        case "foreground": if let c = parseHexColor(value) { cfg.foreground = c }
        case "accent": if let c = parseHexColor(value) { cfg.accent = c }
        case "label":
            var v = value
            if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") {
                v = String(v.dropFirst().dropLast())
            }
            cfg.label = v.isEmpty ? nil : v
        case "show-tailscale-ip": if let b = parseBool(value) { cfg.showTailscaleIP = b }
        case "show-lan-ip": if let b = parseBool(value) { cfg.showLANIP = b }
        default: break // unknown keys ignored
        }
    }
    return cfg
}

// MARK: - Shell helpers

func runCommand(_ path: String, _ args: [String], timeout: TimeInterval = 5) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice // an unread stderr pipe can deadlock the child
    do { try p.run() } catch { return (-1, "") }
    // Read stdout on a background thread so a full pipe can't deadlock us.
    var data = Data()
    let sema = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        data = pipe.fileHandleForReading.readDataToEndOfFile()
        sema.signal()
    }
    let deadline = Date().addingTimeInterval(timeout)
    while p.isRunning && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
    }
    if p.isRunning {
        p.terminate()
        _ = sema.wait(timeout: .now() + 2)
        return (-2, "") // timed out: report failure instead of hanging forever
    }
    _ = sema.wait(timeout: .now() + 2)
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

func findExecutable(_ candidates: [String]) -> String? {
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
}

func logError(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

// MARK: - System info

struct SysInfo {
    var name: String = "Mac"
    var tailscaleIP: String? = nil
    var lanIP: String? = nil
    var cpuPercent: Double? = nil // nil = measurement failed (shown as "-", not recorded)
    var memPercent: Double? = nil
    var diskPercent: Double = 0
    var diskFreeGB: Double = 0
    var load: [Double] = [0, 0, 0]
}

func gatherInfo(cfg: Config) -> SysInfo {
    var info = SysInfo()

    let sc = runCommand("/usr/sbin/scutil", ["--get", "ComputerName"]).output
        .trimmingCharacters(in: .whitespacesAndNewlines)
    info.name = sc.isEmpty ? (Host.current().localizedName ?? "Mac") : sc

    if cfg.showTailscaleIP,
       let ts = findExecutable(["/run/current-system/sw/bin/tailscale",
                                "/usr/local/bin/tailscale",
                                "/opt/homebrew/bin/tailscale",
                                "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]) {
        let r = runCommand(ts, ["ip", "-4"])
        if r.status == 0, let first = r.output.components(separatedBy: .newlines).first {
            let ip = first.trimmingCharacters(in: .whitespaces)
            let octets = ip.split(separator: ".")
            if octets.count == 4, octets.allSatisfy({ UInt8($0) != nil }) {
                info.tailscaleIP = ip
            }
        }
    }
    if cfg.showLANIP {
        let out = runCommand("/usr/sbin/ipconfig", ["getifaddr", "en0"]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { info.lanIP = out }
    }

    // CPU: use the second sample of top (first is a since-boot average)
    let topOut = runCommand("/usr/bin/top", ["-l", "2", "-n", "0", "-s", "1"]).output
    let cpuLines = topOut.components(separatedBy: .newlines).filter { $0.contains("CPU usage") }
    if let last = cpuLines.last,
       let re = try? NSRegularExpression(pattern: "([0-9.]+)%\\s*idle"),
       let m = re.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)),
       let r = Range(m.range(at: 1), in: last),
       let idle = Double(last[r]) {
        info.cpuPercent = max(0, min(100, 100 - idle))
    }

    // Memory: vm_stat used pages (active + wired + compressor) vs hw.memsize
    let vmOut = runCommand("/usr/bin/vm_stat", []).output
    var pageSize = 16384.0
    var pages: [String: Double] = [:]
    for line in vmOut.components(separatedBy: .newlines) {
        if line.contains("page size of"),
           let re = try? NSRegularExpression(pattern: "page size of ([0-9]+)"),
           let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let r = Range(m.range(at: 1), in: line),
           let v = Double(line[r]) {
            pageSize = v
        }
        let parts = line.components(separatedBy: ":")
        if parts.count == 2 {
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let val = parts[1].trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ".", with: "")
            if let v = Double(val) { pages[key] = v }
        }
    }
    let memTotal = Double(runCommand("/usr/sbin/sysctl", ["-n", "hw.memsize"]).output
        .trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    let usedPages = (pages["Pages active"] ?? 0)
        + (pages["Pages wired down"] ?? 0)
        + (pages["Pages occupied by compressor"] ?? 0)
    if memTotal > 0 {
        info.memPercent = max(0, min(100, usedPages * pageSize / memTotal * 100))
    }

    // Disk: root filesystem
    if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
       let total = attrs[.systemSize] as? NSNumber,
       let free = attrs[.systemFreeSize] as? NSNumber,
       total.doubleValue > 0 {
        info.diskPercent = (total.doubleValue - free.doubleValue) / total.doubleValue * 100
        info.diskFreeGB = free.doubleValue / 1_000_000_000
    }

    // Load average
    var loads = [Double](repeating: 0, count: 3)
    if getloadavg(&loads, 3) == 3 { info.load = loads }

    return info
}

// MARK: - History (persisted across runs for the sparkline charts)

let historyPath = NSHomeDirectory() + "/Library/Caches/wallmon/history.json"
let maxSamples = 60 // 60 samples x 10 s interval = the last 10 minutes

func loadHistory() -> (cpu: [Double], mem: [Double]) {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: historyPath)),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]],
          let cpu = obj["cpu"], let mem = obj["mem"] else {
        return ([], []) // missing or corrupt: start fresh
    }
    return (Array(cpu.suffix(maxSamples)), Array(mem.suffix(maxSamples)))
}

func saveHistory(cpu: [Double], mem: [Double]) {
    let obj: [String: [Double]] = [
        "cpu": Array(cpu.suffix(maxSamples)),
        "mem": Array(mem.suffix(maxSamples))
    ]
    if let data = try? JSONSerialization.data(withJSONObject: obj) {
        try? data.write(to: URL(fileURLWithPath: historyPath), options: .atomic)
    }
}

// MARK: - Rendering

func makeFont(_ size: CGFloat, bold: Bool) -> NSFont {
    if bold {
        return NSFont(name: "Helvetica-Bold", size: size) ?? NSFont.boldSystemFont(ofSize: size)
    }
    return NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
}

func drawText(_ s: String, x: CGFloat, topY: CGFloat, width: CGFloat,
              f: NSFont, color: NSColor, canvasH: CGFloat,
              align: NSTextAlignment = .left) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    para.lineBreakMode = .byTruncatingTail
    let astr = NSAttributedString(string: s, attributes: [
        .font: f, .foregroundColor: color, .paragraphStyle: para
    ])
    let h = astr.size().height + 4
    // Context origin is bottom-left: convert "distance from top" to a rect.
    astr.draw(in: NSRect(x: x, y: canvasH - topY - h, width: width, height: h))
}

func textHeight(_ s: String, f: NSFont) -> CGFloat {
    return NSAttributedString(string: s, attributes: [.font: f]).size().height
}

func renderPNG(info: SysInfo, cfg: Config, screen: NSScreen,
               history: (cpu: [Double], mem: [Double])) -> Data? {
    let scale = screen.backingScaleFactor
    let pw = Int(screen.frame.width * scale)
    let ph = Int(screen.frame.height * scale)
    guard let rawRep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                        pixelsWide: pw, pixelsHigh: ph,
                                        bitsPerSample: 8, samplesPerPixel: 4,
                                        hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0),
          let rep = rawRep.retagging(with: .sRGB), // config colors are sRGB; tag the bitmap to match
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = screen.frame.size // draw in points, at native pixel density

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let W = screen.frame.width
    let H = screen.frame.height
    let u = min(W / 1728.0, H / 1117.0) // layout unit vs a 1728x1117 display; height cap keeps 16:9 / ultrawide from overflowing
    let margin = 90 * u

    // Background
    cfg.background.setFill()
    NSRect(x: 0, y: 0, width: W, height: H).fill()

    let title = cfg.label ?? info.name
    let titleFont = makeFont(120 * u, bold: true)
    var y = 64 * u
    drawText(title, x: margin, topY: y, width: W - 2 * margin,
             f: titleFont, color: cfg.foreground, canvasH: H)
    y += textHeight(title, f: titleFont) + 18 * u

    // Accent rule under the title
    cfg.accent.setFill()
    let rule = NSBezierPath(roundedRect: NSRect(x: margin, y: H - y - 6 * u, width: 220 * u, height: 6 * u),
                            xRadius: 3 * u, yRadius: 3 * u)
    rule.fill()
    y += 34 * u

    // IP lines
    let ipFont = makeFont(46 * u, bold: true)
    let ipColor = cfg.foreground.withAlphaComponent(0.92)
    if let ip = info.tailscaleIP {
        let line = "Tailscale   \(ip)"
        drawText(line, x: margin, topY: y, width: W - 2 * margin, f: ipFont, color: ipColor, canvasH: H)
        y += textHeight(line, f: ipFont) + 16 * u
    }
    if let ip = info.lanIP {
        let line = "LAN   \(ip)"
        drawText(line, x: margin, topY: y, width: W - 2 * margin, f: ipFont, color: ipColor, canvasH: H)
        y += textHeight(line, f: ipFont) + 16 * u
    }

    // Stat rows: label + percent, then a bar
    y += 56 * u
    let labelFont = makeFont(40 * u, bold: true)
    let pctFont = makeFont(52 * u, bold: true)
    let barW = min(780 * u, W - 2 * margin)
    let barH = 30 * u

    func statRow(_ label: String, _ pct: Double, _ extra: String) {
        let pctText = String(format: "%.0f%%", pct) + extra
        drawText(label, x: margin, topY: y, width: barW,
                 f: labelFont, color: cfg.foreground, canvasH: H)
        drawText(pctText, x: margin, topY: y - 6 * u, width: barW,
                 f: pctFont, color: cfg.foreground, canvasH: H, align: .right)
        let headerH = textHeight(pctText, f: pctFont)
        let barTop = y + headerH + 14 * u
        // track
        cfg.foreground.withAlphaComponent(0.20).setFill()
        NSBezierPath(roundedRect: NSRect(x: margin, y: H - barTop - barH, width: barW, height: barH),
                     xRadius: barH / 2, yRadius: barH / 2).fill()
        // fill
        let fillW = max(barH, barW * CGFloat(pct) / 100)
        cfg.accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: margin, y: H - barTop - barH, width: min(fillW, barW), height: barH),
                     xRadius: barH / 2, yRadius: barH / 2).fill()
        y = barTop + barH + 46 * u
    }

    // History chart row: filled line graph on a fixed 0-100% scale.
    // Samples are right-aligned in a maxSamples-wide window, so the newest
    // value is always at the right edge and the line grows in from the left.
    func chartRow(_ label: String, _ pct: Double?, _ series: [Double]) {
        let pctText = pct.map { String(format: "%.0f%%", $0) } ?? "-" 
        drawText(label, x: margin, topY: y, width: barW,
                 f: labelFont, color: cfg.foreground, canvasH: H)
        drawText(pctText, x: margin, topY: y - 6 * u, width: barW,
                 f: pctFont, color: cfg.foreground, canvasH: H, align: .right)
        let headerH = textHeight(pctText, f: pctFont)
        let chartTop = y + headerH + 14 * u
        let chartH = 74 * u
        let x0 = margin
        let yBot = H - chartTop - chartH
        let plotRect = NSRect(x: x0, y: yBot, width: barW, height: chartH)
        let plotPath = NSBezierPath(roundedRect: plotRect, xRadius: 10 * u, yRadius: 10 * u)
        // plot background
        cfg.foreground.withAlphaComponent(0.08).setFill()
        plotPath.fill()
        if !series.isEmpty {
            let n = series.count
            func pointX(_ i: Int) -> CGFloat {
                let slot = (maxSamples - n) + i
                return x0 + barW * CGFloat(slot) / CGFloat(maxSamples - 1)
            }
            func pointY(_ v: Double) -> CGFloat {
                return yBot + chartH * CGFloat(max(0, min(100, v))) / 100
            }
            NSGraphicsContext.saveGraphicsState()
            plotPath.addClip()
            // 50% gridline
            cfg.foreground.withAlphaComponent(0.18).setFill()
            NSRect(x: x0, y: yBot + chartH / 2, width: barW, height: 1).fill()
            // area fill under the line
            let fill = NSBezierPath()
            fill.move(to: NSPoint(x: pointX(0), y: yBot))
            for i in series.indices {
                fill.line(to: NSPoint(x: pointX(i), y: pointY(series[i])))
            }
            fill.line(to: NSPoint(x: pointX(n - 1), y: yBot))
            fill.close()
            cfg.accent.withAlphaComponent(0.25).setFill()
            fill.fill()
            // the line itself
            let line = NSBezierPath()
            line.move(to: NSPoint(x: pointX(0), y: pointY(series[0])))
            for i in series.indices.dropFirst() {
                line.line(to: NSPoint(x: pointX(i), y: pointY(series[i])))
            }
            line.lineWidth = 2.5 * u
            line.lineJoinStyle = .round
            line.lineCapStyle = .round
            cfg.accent.setStroke()
            line.stroke()
            // dot on the newest sample
            let r = 4.5 * u
            cfg.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: pointX(n - 1) - r, y: pointY(series[n - 1]) - r,
                                        width: 2 * r, height: 2 * r)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        y = chartTop + chartH + 46 * u
    }

    chartRow("CPU", info.cpuPercent, history.cpu)
    chartRow("MEMORY", info.memPercent, history.mem)
    statRow("DISK", info.diskPercent, String(format: "  ·  Free %.0f GB", info.diskFreeGB))

    // Load average
    let loadFont = makeFont(32 * u, bold: false)
    let loadText = String(format: "Load Average   %.2f   %.2f   %.2f",
                          info.load[0], info.load[1], info.load[2])
    drawText(loadText, x: margin, topY: y + 6 * u, width: W - 2 * margin,
             f: loadFont, color: cfg.foreground.withAlphaComponent(0.85), canvasH: H)

    // Timestamp, bottom-right (drawn from the bottom edge, so use a direct rect)
    let tsFont = makeFont(30 * u, bold: false)
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.dateFormat = "HH:mm:ss"
    let ts = "Last updated " + fmt.string(from: Date())
    let para = NSMutableParagraphStyle()
    para.alignment = .right
    let astr = NSAttributedString(string: ts, attributes: [
        .font: tsFont,
        .foregroundColor: cfg.foreground.withAlphaComponent(0.8),
        .paragraphStyle: para
    ])
    let th = astr.size().height + 4
    astr.draw(in: NSRect(x: 0, y: 46 * u, width: W - 60 * u, height: th))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

// MARK: - Wallpaper setting

func setWallpaper(path: String) -> Bool {
    let script = "tell application \"System Events\" to set picture of every desktop to POSIX file \"\(path)\""
    let r = runCommand("/usr/bin/osascript", ["-e", script])
    if r.status == 0 { return true }
    logError("osascript failed (status \(r.status)); falling back to NSWorkspace")
    let url = URL(fileURLWithPath: path)
    var ok = false
    for screen in NSScreen.screens {
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            ok = true
        } catch {
            logError("NSWorkspace setDesktopImageURL failed: \(error)")
        }
    }
    return ok
}

// MARK: - Main

_ = NSApplication.shared

let cfg = loadConfig()
let info = gatherInfo(cfg: cfg)

guard let screen = NSScreen.main ?? NSScreen.screens.first else {
    logError("no screen available")
    exit(1)
}

// Persist this run's sample for the history charts (last 60 = 10 minutes)
let cacheDir = NSHomeDirectory() + "/Library/Caches/wallmon"
try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
var hist = loadHistory()
if let cpu = info.cpuPercent, let mem = info.memPercent {
    hist.cpu.append(cpu)
    hist.mem.append(mem)
}
hist.cpu = Array(hist.cpu.suffix(maxSamples))
hist.mem = Array(hist.mem.suffix(maxSamples))
saveHistory(cpu: hist.cpu, mem: hist.mem)

guard let png = renderPNG(info: info, cfg: cfg, screen: screen, history: hist) else {
    logError("render failed")
    exit(1)
}

// A unique filename per run: macOS does not reload the desktop picture when
// it is re-set to the same path, so a fixed name would only visibly refresh
// when the name happened to change.
let fileName = "wallpaper-\(Int(Date().timeIntervalSince1970)).png"
let outPath = cacheDir + "/" + fileName
do {
    try png.write(to: URL(fileURLWithPath: outPath), options: .atomic)
} catch {
    logError("write failed: \(error)")
    exit(1)
}

let wallpaperOK = setWallpaper(path: outPath)
let cpuText = info.cpuPercent.map { "\(Int($0))%" } ?? "-"
let memText = info.memPercent.map { "\(Int($0))%" } ?? "-"
print("updated \(fileName): CPU \(cpuText) MEM \(memText) DISK \(Int(info.diskPercent))%")
if !wallpaperOK {
    logError("wallpaper could not be set by any method")
    exit(1)
}

// The new picture is in place (macOS keeps its own copy), so remove the
// previous runs' PNGs. On failure above we exit before this point, leaving
// the currently displayed file untouched.
if let entries = try? FileManager.default.contentsOfDirectory(atPath: cacheDir) {
    for entry in entries where entry.hasPrefix("wallpaper-") && entry.hasSuffix(".png") && entry != fileName {
        try? FileManager.default.removeItem(atPath: cacheDir + "/" + entry)
    }
}
