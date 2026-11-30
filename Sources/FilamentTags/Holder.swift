import Foundation
import AppKit

/// Prints a tag holder from a .3mf template the user supplies.
///
/// Bambu Studio's text tool bakes typed text into fixed geometry, so the label
/// can't be changed by editing the file. Instead we open a fresh copy of the
/// template in Bambu Studio and put the label on the clipboard; the user
/// double-clicks the placeholder text and pastes. The copy means their original
/// template is never overwritten.
enum Holder {
    enum HolderError: LocalizedError {
        case noTemplate, missingTemplate(String), copyFailed(String), openFailed
        var errorDescription: String? {
            switch self {
            case .noTemplate: return "No holder template is set. Choose a .3mf template in Settings."
            case .missingTemplate(let p): return "The template file wasn't found at \(p)."
            case .copyFailed(let m): return "Couldn't prepare the holder file: \(m)."
            case .openFailed: return "Couldn't open the file. Make sure Bambu Studio is installed."
            }
        }
    }

    static var outputDirectory: URL {
        Pm3.homeDirectory.appendingPathComponent("holders", isDirectory: true)
    }

    /// The label text copied to the clipboard, one value per line.
    static func label(for f: Filament) -> String {
        [f.typeLabel, f.colorLabel, f.uid].joined(separator: "\n")
    }

    /// Copies the template, opens it in Bambu Studio, and puts the label on the
    /// clipboard. Returns the opened file's URL.
    @discardableResult
    static func open(for f: Filament, templatePath: String) throws -> URL {
        guard !templatePath.isEmpty else { throw HolderError.noTemplate }
        let template = URL(fileURLWithPath: (templatePath as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: template.path) else {
            throw HolderError.missingTemplate(template.path)
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let safe = "\(f.typeLabel)-\(f.colorLabel)-\(f.uid)"
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: " ", with: "_")
        let dest = outputDirectory.appendingPathComponent("\(safe).3mf")
        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: template, to: dest)
        } catch {
            throw HolderError.copyFailed(error.localizedDescription)
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(label(for: f), forType: .string)

        if !openInBambuStudio(dest) {
            // Fall back to the default .3mf handler.
            if !NSWorkspace.shared.open(dest) { throw HolderError.openFailed }
        }
        return dest
    }

    /// Tries the common Bambu Studio bundle identifiers / names, newest API first.
    private static func openInBambuStudio(_ file: URL) -> Bool {
        let ws = NSWorkspace.shared
        let byId = ["com.bambulab.bambu-studio", "com.bambulab.BambuStudio"]
            .compactMap { ws.urlForApplication(withBundleIdentifier: $0) }
        let byName = ["Bambu Studio", "BambuStudio"]
            .map { URL(fileURLWithPath: "/Applications/\($0).app") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let app = (byId + byName).first else { return false }

        let cfg = NSWorkspace.OpenConfiguration()
        ws.open([file], withApplicationAt: app, configuration: cfg, completionHandler: nil)
        return true
    }
}
