// CPU, temperature and memory readings.
import AppKit
import IOKit

@MainActor
final class SystemStats: ObservableObject {
    static let shared = SystemStats()

    @Published private(set) var cpu = 0.0            // 0 to 1, all cores together
    @Published private(set) var user = 0.0
    @Published private(set) var system = 0.0
    @Published private(set) var cores: [Double] = []
    @Published private(set) var memory = MemoryStatus()
    @Published private(set) var temperature: Double?
    @Published private(set) var fan: Int?
    private(set) var history = [Double](repeating: 0, count: 10)
    private var lastTotal: [Double] = []
    private var lastCores: [[Double]] = []
    private lazy var sensors = Sensors()
    private(set) lazy var hasSensor = sensors?.temperature() != nil

    static let totalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    /// The sensors and separate cores are read only when something shows them.
    func read(details: Bool) {
        memory = MemoryStatus.read()
        readTotal()
        if details {
            readCores()
            temperature = sensors?.temperature()
            fan = sensors?.fan()
        }
    }

    var load: Double {
        var values = [0.0]
        return getloadavg(&values, 1) == 1 ? values[0] : 0
    }

    private func readTotal() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = info.cpu_ticks                    // user, system, idle, nice
        let now = [Double(ticks.0) + Double(ticks.3), Double(ticks.1), Double(ticks.2)]
        if let part = Self.shares(now, since: lastTotal) {
            user = part[0]
            system = part[1]
            cpu = part[0] + part[1]
            history = Array(history.dropFirst()) + [cpu]
        }
        lastTotal = now
    }

    private func readCores() {
        var number: natural_t = 0
        var data: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &number, &data, &size) == KERN_SUCCESS,
              let data else { return }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: data)),
                          vm_size_t(Int(size) * MemoryLayout<integer_t>.size))
        }
        let now = (0..<Int(number)).map { core -> [Double] in
            let tick = { Double(UInt32(bitPattern: data[core * 4 + $0])) }
            return [tick(0) + tick(3), tick(1), tick(2)]
        }
        if lastCores.count == now.count {
            cores = zip(now, lastCores).map { now, before in
                Self.shares(now, since: before).map { $0[0] + $0[1] } ?? 0
            }
        } else {
            cores = [Double](repeating: cpu, count: now.count)
        }
        lastCores = now
    }

    private static func shares(_ now: [Double], since before: [Double]) -> [Double]? {
        guard before.count == now.count else { return nil }
        let spent = zip(now, before).map { max(0, $0 - $1) }
        let total = spent.reduce(0, +)
        return total > 0 ? spent.map { $0 / total } : nil
    }
}

/// Reads Apple's own sensor chip (the SMC). Used on Intel Macs, and only ever read.
private final class Sensors {
    private var connection: io_connect_t = 0
    private var temperatureKey: String?

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        // Which one exists depends on the Mac: near the chip, on it, or its hottest core.
        temperatureKey = ["TC0P", "TC0D", "TC0E", "TC0F", "TCXC", "TC0C"].first {
            (value($0) ?? 0) > 10 && (value($0) ?? 0) < 120
        }
    }

    func temperature() -> Double? { temperatureKey.flatMap(value) }
    func fan() -> Int? { value("F0Ac").map { Int($0) } }

    /// The driver takes and returns an 80-byte record: key at 0, size at 28, type at 32,
    /// command at 42, and the reading at 48.
    private func call(_ key: String, _ command: UInt8, size: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80), output = input
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        withUnsafeBytes(of: code) { input.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: size) { input.replaceSubrange(28..<32, with: $0) }
        input[42] = command
        var length = 80
        guard IOConnectCallStructMethod(connection, 2, input, 80, &output, &length) == KERN_SUCCESS,
              output[40] == 0 else { return nil }
        return output
    }

    private func value(_ key: String) -> Double? {
        guard let info = call(key, 9) else { return nil }
        let size = info[28..<32].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let type = String(decoding: info[32..<36].reversed(), as: UTF8.self)
        guard let raw = call(key, 5, size: size) else { return nil }
        let bytes = Array(raw[48..<52])
        switch type {
        case "sp78": return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        case "fpe2": return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "flt ": return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        default: return nil
        }
    }
}

// MARK: - Text

/// Readings always take the same room, so nothing beside them moves when a value changes.
extension SystemStats {
    enum Shows: String, CaseIterable, Identifiable {
        case everything = "all", both, cpu, memory, heat
        var id: String { rawValue }
        var name: String {
            switch self {
            case .everything: return "CPU + memory + temperature"
            case .both: return "CPU + memory"
            case .cpu: return "CPU"
            case .memory: return "Memory"
            case .heat: return "Temperature"
            }
        }
        var shortName: String { self == .everything ? "All three" : name }
        var hasHeat: Bool { self == .everything || self == .heat }
        /// Leaves out the temperature on a Mac whose sensor can't be read.
        @MainActor static var offered: [Shows] { allCases.filter { SystemStats.shared.hasSensor || !$0.hasHeat } }
    }

    static let font = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular)

    /// Fills up with spaces that are exactly as wide as a digit.
    static func pad(_ text: String, to length: Int) -> String {
        String(repeating: "\u{2007}", count: max(0, length - text.count)) + text
    }

    static func percent(_ value: Double) -> String { pad("\(Int((value * 100).rounded()))%", to: 4) }

    var cpuText: String { Self.percent(cpu) }
    var memoryText: String {
        usedText + (Prefs.shared.showSwap ? String(format: "+%.1f", memory.swapGB) : "") + " GB"
    }
    var usedText: String { Self.pad(String(format: "%.1f", memory.usedGB), to: Self.totalGB >= 10 ? 4 : 3) }
    var heatText: String? { temperature.map { Self.pad("\(Int($0.rounded()))°C", to: 5) } }

    /// What the system button says.
    var buttonText: String {
        switch Prefs.shared.systemShows {
        case .cpu: return cpuText
        case .memory: return memoryText
        case .heat: return heatText ?? cpuText
        case .both: return cpuText + "  " + memoryText
        case .everything: return [cpuText, memoryText, heatText].compactMap { $0 }.joined(separator: "  ")
        }
    }

    /// Room for the longest text the system button can show, with its icon.
    static var buttonWidth: CGFloat {
        let ram = (totalGB >= 10 ? "00.0" : "0.0") + (Prefs.shared.showSwap ? "+0.0" : "") + " GB"
        let longest: String
        switch Prefs.shared.systemShows {
        case .cpu: longest = "100%"
        case .memory: longest = ram
        case .heat: longest = "100°C"
        case .both: longest = "100%  " + ram
        case .everything: longest = "100%  " + ram + (shared.hasSensor ? "  100°C" : "")
        }
        return ((longest as NSString).size(withAttributes: [.font: font]).width + 48).rounded(.up)
    }

    /// Green, orange or red, by the worst of what is shown.
    var color: NSColor {
        let heat = Prefs.shared.systemShows.hasHeat ? temperature ?? 0 : 0
        return memory.pressure == 4 || cpu > 0.85 || heat > 95 ? .systemRed
            : memory.pressure == 2 || cpu > 0.6 || heat > 85 ? .systemOrange : .systemGreen
    }
}

// MARK: - Touch Bar views

/// One reading: a small caption above its value, with an optional bar chart.
@MainActor
final class StatTile: NSView {
    private let caption = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")

    init(_ name: String, width: CGFloat) {
        super.init(frame: .zero)
        caption.stringValue = name
        caption.font = .systemFont(ofSize: 8.5, weight: .semibold)
        caption.textColor = NSColor(white: 1, alpha: 0.55)
        value.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        value.textColor = .white
        for label in [caption, value] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8).isActive = true
        }
        wantsLayer = true
        layer?.cornerRadius = 6
        NSLayoutConstraint.activate([
            caption.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            value.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            widthAnchor.constraint(equalToConstant: width), heightAnchor.constraint(equalToConstant: 30),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ text: String, color: NSColor = .white) {
        if value.stringValue != text { value.stringValue = text }
        value.textColor = color
        layer?.backgroundColor = (Themes.shared.current.button ?? NSColor(white: 0.17, alpha: 1)).cgColor
        setAccessibilityLabel("\(caption.stringValue), \(text)")
    }
}

/// A bar per CPU core.
@MainActor
final class CoresView: NSView {
    private var bars: [CALayer] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        widthAnchor.constraint(equalToConstant: CGFloat(ProcessInfo.processInfo.processorCount) * 9 + 4).isActive = true
        setAccessibilityElement(true)
        setAccessibilityLabel("Load of each CPU core")
    }
    required init?(coder: NSCoder) { nil }

    func show(_ cores: [Double]) {
        while bars.count < cores.count {
            let bar = CALayer()
            bar.cornerRadius = 1.5
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.isReduced ? 0 : 0.5)
        for (index, load) in cores.enumerated() {
            bars[index].frame = CGRect(x: 2 + CGFloat(index) * 9, y: 2, width: 6, height: max(2, 26 * load))
            bars[index].backgroundColor = SystemPage.color(for: load).cgColor
        }
        CATransaction.commit()
    }
}

/// Everything about the CPU and memory in one row.
@MainActor
final class SystemPage: NSStackView {
    private let cpu = StatTile("CPU", width: 58), user = StatTile("USER", width: 52)
    private let system = StatTile("SYSTEM", width: 56), load = StatTile("LOAD", width: 52)
    private let heat = StatTile("CPU TEMP", width: 64), fan = StatTile("FAN", width: 82)
    private let used = StatTile("MEMORY", width: 104), swap = StatTile("SWAP", width: 68)
    private let pressure = StatTile("PRESSURE", width: 76)
    private let cores = CoresView()

    init() {
        super.init(frame: .zero)
        spacing = 6
        [cpu, cores, user, system, load, heat, fan, used, swap, pressure].forEach(addArrangedSubview)
        update()
    }
    required init?(coder: NSCoder) { nil }

    static func color(for load: Double) -> NSColor {
        load > 0.85 ? .systemRed : load > 0.6 ? .systemOrange : .systemGreen
    }

    func update() {
        let stats = SystemStats.shared
        let percent = { (value: Double) in "\(Int((value * 100).rounded()))%" }
        cpu.show(percent(stats.cpu), color: Self.color(for: stats.cpu))
        user.show(percent(stats.user))
        system.show(percent(stats.system))
        load.show(String(format: "%.2f", stats.load))
        heat.isHidden = stats.temperature == nil
        if let degrees = stats.temperature {
            heat.show("\(Int(degrees.rounded()))°C", color: degrees > 90 ? .systemRed : degrees > 75 ? .systemOrange : .white)
        }
        fan.isHidden = stats.fan == nil
        if let speed = stats.fan { fan.show("\(speed) rpm") }
        used.show(String(format: "%.1f / %.0f GB", stats.memory.usedGB, SystemStats.totalGB))
        swap.show(String(format: "%.1f GB", stats.memory.swapGB))
        pressure.show(stats.memory.pressure == 4 ? "Critical" : stats.memory.pressure == 2 ? "High" : "Normal",
                      color: stats.memory.color)
        cores.show(stats.cores)
    }
}
