import Foundation
import SwiftUI
import UIKit

@MainActor
final class ScriptStore: ObservableObject {
    @Published private(set) var scripts: [PrompterScript] = []
    @Published var activeScriptID: UUID?
    @Published var settings: PrompterSettings {
        didSet {
            saveSettings()
        }
    }

    private let settingsKey = "com.luminaprompter.settings.v1"
    private let activeScriptKey = "com.luminaprompter.activeScriptID.v1"

    private var scriptsFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("LuminaPrompter", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder.appendingPathComponent("scripts.json")
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(PrompterSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = PrompterSettings()
        }

        loadScripts()

        if let rawID = UserDefaults.standard.string(forKey: activeScriptKey),
           let savedID = UUID(uuidString: rawID),
           scripts.contains(where: { $0.id == savedID }) {
            self.activeScriptID = savedID
        } else {
            self.activeScriptID = scripts.first?.id
        }
    }

    var activeScript: PrompterScript? {
        if let activeScriptID,
           let match = scripts.first(where: { $0.id == activeScriptID }) {
            return match
        }
        return scripts.first
    }

    var sortedScripts: [PrompterScript] {
        scripts.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    func selectScript(_ script: PrompterScript) {
        activeScriptID = script.id
        UserDefaults.standard.set(script.id.uuidString, forKey: activeScriptKey)
    }

    @discardableResult
    func createScript(
        title: String = "未命名文稿",
        content: String = "",
        category: ScriptCategory = .shortVideo
    ) -> PrompterScript {
        let now = Date()
        let script = PrompterScript(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名文稿" : title,
            content: content,
            category: category,
            createdAt: now,
            updatedAt: now
        )
        scripts.insert(script, at: 0)
        selectScript(script)
        saveScripts()
        return script
    }

    func updateScript(_ script: PrompterScript) {
        guard let index = scripts.firstIndex(where: { $0.id == script.id }) else {
            scripts.insert(script, at: 0)
            selectScript(script)
            saveScripts()
            return
        }
        var updated = script
        updated.updatedAt = Date()
        scripts[index] = updated
        saveScripts()
    }

    func deleteScript(id: UUID) {
        scripts.removeAll { $0.id == id }
        if activeScriptID == id {
            activeScriptID = sortedScripts.first?.id
            if let nextID = activeScriptID {
                UserDefaults.standard.set(nextID.uuidString, forKey: activeScriptKey)
            } else {
                UserDefaults.standard.removeObject(forKey: activeScriptKey)
            }
        }
        saveScripts()
    }

    func togglePin(id: UUID) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[index].isPinned.toggle()
        scripts[index].updatedAt = Date()
        saveScripts()
    }

    @discardableResult
    func duplicateScript(_ script: PrompterScript) -> PrompterScript {
        let copy = PrompterScript(
            title: "\(script.title) 副本",
            content: script.content,
            category: script.category,
            isPinned: false,
            createdAt: Date(),
            updatedAt: Date()
        )
        scripts.insert(copy, at: 0)
        selectScript(copy)
        saveScripts()
        return copy
    }

    /// 从剪贴板一键导入文稿
    @discardableResult
    func importFromClipboard() -> PrompterScript? {
        guard let text = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }

        let firstLine = text
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "剪贴板导入"
        let cleanTitle = String(firstLine.prefix(22))
        return createScript(title: cleanTitle, content: text, category: .general)
    }

    /// 支持 UTF-8 / UTF-16 / GB18030 编码的 TXT & Markdown 文稿导入
    @discardableResult
    func importFromFileURL(_ url: URL) throws -> PrompterScript {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let data = try Data(contentsOf: url)
        let decodedText = Self.decodeTextData(data)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !decodedText.isEmpty else {
            throw NSError(
                domain: "LuminaPrompter.Import",
                code: 1001,
                userInfo: [NSLocalizedDescriptionKey: "文件内容为空或无法识别为文本。"]
            )
        }

        let rawTitle = url.deletingPathExtension().lastPathComponent
        let title = rawTitle.isEmpty ? "导入文稿" : rawTitle
        return createScript(title: title, content: decodedText, category: .general)
    }

    func resetSettings() {
        settings = PrompterSettings()
    }

    private func loadScripts() {
        if let data = try? Data(contentsOf: scriptsFileURL),
           let decoded = try? JSONDecoder().decode([PrompterScript].self, from: data),
           !decoded.isEmpty {
            self.scripts = decoded
        } else {
            self.scripts = PrompterScript.sampleScripts
            saveScripts()
        }
    }

    private func saveScripts() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(scripts)
            try data.write(to: scriptsFileURL, options: [.atomic])
        } catch {
            print("[ScriptStore] Failed to save scripts: \(error.localizedDescription)")
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private static func decodeTextData(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }
}
