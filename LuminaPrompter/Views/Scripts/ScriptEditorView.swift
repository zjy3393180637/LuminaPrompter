import SwiftUI
import UIKit

struct ScriptEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var scriptStore: ScriptStore

    let existingScript: PrompterScript?
    var onSaveAndAction: (_ script: PrompterScript, _ launchPrompter: Bool) -> Void

    @State private var title: String
    @State private var content: String
    @State private var category: ScriptCategory
    @State private var isPinned: Bool

    init(
        existingScript: PrompterScript?,
        onSaveAndAction: @escaping (_ script: PrompterScript, _ launchPrompter: Bool) -> Void
    ) {
        self.existingScript = existingScript
        self.onSaveAndAction = onSaveAndAction
        _title = State(initialValue: existingScript?.title ?? "")
        _content = State(initialValue: existingScript?.content ?? "")
        _category = State(initialValue: existingScript?.category ?? .shortVideo)
        _isPinned = State(initialValue: existingScript?.isPinned ?? false)
    }

    private var draftScript: PrompterScript {
        PrompterScript(
            id: existingScript?.id ?? UUID(),
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名文稿" : title,
            content: content,
            category: category,
            isPinned: isPinned,
            createdAt: existingScript?.createdAt ?? Date(),
            updatedAt: Date()
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    TextField("输入文稿标题（例如：iPhone 新品开箱口播）", text: $title)
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(uiColor: .secondarySystemBackground))
                        )

                    HStack(spacing: 10) {
                        Picker("分类", selection: $category) {
                            ForEach(ScriptCategory.allCases) { item in
                                Label(item.rawValue, systemImage: item.symbolName).tag(item)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color(uiColor: .secondarySystemBackground))
                        )

                        Spacer()

                        HStack(spacing: 8) {
                            Text("\(draftScript.characterCount) 字")
                            Text("·")
                            Text("预计 \(draftScript.formattedEstimatedDuration)")
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                                if content.isEmpty {
                                    content = pasted
                                } else {
                                    content += "\n\n" + pasted
                                }
                            }
                        } label: {
                            Label("粘贴文本", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)

                        Button {
                            formatForTeleprompter()
                        } label: {
                            Label("口播智能分段", systemImage: "text.alignleft")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        if !content.isEmpty {
                            Button(role: .destructive) {
                                content = ""
                            } label: {
                                Text("清空")
                                    .font(.caption.weight(.medium))
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)

                Divider()

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $content)
                        .font(.body)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .scrollContentBackground(.hidden)
                        .background(Color(uiColor: .systemBackground))

                    if content.isEmpty {
                        Text("在此输入或粘贴您的台词内容...\n\n建议按停顿节奏换行分段，提词滚动和语音跟随体验会更顺畅。")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

                Divider()

                HStack(spacing: 12) {
                    Button {
                        save(launchPrompter: false)
                    } label: {
                        Text("仅保存")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        save(launchPrompter: true)
                    } label: {
                        Label("保存并进入提词", systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemBackground))
            }
            .navigationTitle(existingScript == nil ? "新建文稿" : "编辑文稿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isPinned.toggle()
                    } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                    }
                }
            }
        }
    }

    private func save(launchPrompter: Bool) {
        var finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if finalTitle.isEmpty {
            let firstLine = content
                .components(separatedBy: .newlines)
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "未命名文稿"
            finalTitle = String(firstLine.prefix(20))
        }

        let script: PrompterScript
        if var existing = existingScript {
            existing.title = finalTitle
            existing.content = content
            existing.category = category
            existing.isPinned = isPinned
            scriptStore.updateScript(existing)
            script = existing
        } else {
            var created = scriptStore.createScript(title: finalTitle, content: content, category: category)
            if isPinned {
                created.isPinned = true
                scriptStore.updateScript(created)
            }
            script = created
        }

        onSaveAndAction(script, launchPrompter)
        dismiss()
    }

    /// 清理连续空行，并在中文句号/问号/叹号后自动换行以优化远距扫读节奏
    private func formatForTeleprompter() {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "。", with: "。\n\n")
            .replacingOccurrences(of: "！", with: "！\n\n")
            .replacingOccurrences(of: "？", with: "？\n\n")

        let lines = normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        content = lines.joined(separator: "\n\n")
    }
}
