// Copies the text of whatever you drag over. macOS reads it on this Mac; no picture is kept.
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

@MainActor
enum Grab {
    private static var isBusy = false

    /// You asked for it, so it also shows over a full-screen video.
    private static func say(_ symbol: String, _ text: String, _ color: Color) { Live.shared.tell(.init(symbol: symbol, text: text, color: color), true, false, nil) }

    static func start() {
        guard !isBusy else { return }
        guard CGPreflightScreenCaptureAccess() else {
            // macOS asks once. After that, only its settings help.
            if !CGRequestScreenCaptureAccess() {
                say("text.viewfinder", "Allow Screen Recording first", .orange)
                if UserDefaults.standard.bool(forKey: "askedForScreen"),
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
                UserDefaults.standard.set(true, forKey: "askedForScreen")
            }
            return
        }
        isBusy = true
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-x", "-o", file.path]        // the crosshair everyone knows
        process.terminationHandler = { _ in
            let picture = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
            try? FileManager.default.removeItem(at: file)
            let text = picture.flatMap(read)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    isBusy = false
                    guard picture != nil else { return }         // esc
                    guard let text, !text.isEmpty else { return say("text.viewfinder", "No text found there", .orange) }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    let line = text.replacingOccurrences(of: "\n", with: " ")
                    say("doc.on.clipboard.fill", "Copied: \(line.prefix(40))\(line.count > 40 ? "…" : "")", .green)
                }
            }
        }
        do { try process.run() } catch {
            isBusy = false
            try? FileManager.default.removeItem(at: file)
        }
    }

    nonisolated static func read(_ picture: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: picture).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: Shortcut

    private static var key: EventHotKeyRef?, handler: EventHandlerRef?

    /// Control-Option-T from any app. This needs no permission.
    static func setShortcut(_ on: Bool) {
        if on, key == nil {
            if handler == nil {
                var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
                InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                    DispatchQueue.main.async { MainActor.assumeIsolated { Grab.start() } }
                    return noErr
                }, 1, &kind, nil, &handler)
            }
            RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x41524348, id: 1), GetApplicationEventTarget(), 0, &key)
        } else if !on, let old = key {
            UnregisterEventHotKey(old)
            key = nil
        }
    }
}
