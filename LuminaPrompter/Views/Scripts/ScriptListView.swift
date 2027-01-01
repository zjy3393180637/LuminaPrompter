import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ScriptListView: View {
    @EnvironmentObject private var scriptStore: ScriptStore
    @EnvironmentObject private var pipEngine: PiPTeleprompterEngine

    var onLaunchPrompter: (_ startPiPImmediately: Bool) -> Void
    var onLaunchCamera: () -> Void

    @State private var searchText: String = ""
    @State private var selectedCategory: ScriptCategory? = nil
    @State private var editingScript: PrompterScript? = nil
    @State private var isShowingNewEditor: Bool = false
    @State private var isShowingFileImporter: Bool = false
    @State private var alertMessage: String? = nil

    private var filteredScripts: [PrompterScript] {
        scriptStore.sortedScripts.filter { script in
            let matchesCategory = (selectedCategory == nil || script.category == selectedCategory)
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return matchesCategory
            }
            return matchesCategory && (
                script.title.localizedCaseInsensitiveContains(trimmed)
                || script.content.localizedCaseInsensitiveContains(trimmed)
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    quickActionBanner
                    categoryFilterBar

                    if filteredScripts.isEmpty {
                        emptyStateView
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(filteredScripts) { script in
                                scriptCard(script)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("谨言提词器")
            .searchable(text: $searchText, prompt: "搜索标题或台词内容")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            isShowingNewEditor = true
                        } label: {
                            Label("新建空白文稿", systemImage: "square.and.pencil")
                        }

                        Button {
                            if let imported = scriptStore.importFromClipboard() {
                                editingScript = imported
                            } else {
                                alertMessage = "剪贴板为空，请先复制台词文本再试。"
                            }
                        } label: {
                            Label("从剪贴板一键导入", systemImage: "doc.on.clipboard")
                        }

                        Button {
                            isShowingFileImporter = true
                        } label: {
                            Label("导入 TXT / Markdown 文件", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
            }
            .sheet(isPresented: $isShowingNewEditor) {
                ScriptEditorView(existingScript: nil) { saved, launchNow in
                    scriptStore.selectScript(saved)
                    pipEngine.update(scriptText: saved.content, settings: scriptStore.settings, resetScroll: true)
                    if launchNow {
                        onLaunchPrompter(false)
                    }
                }
            }
            .sheet(item: $editingScript) { script in
                ScriptEditorView(existingScript: script) { saved, launchNow in
                    scriptStore.selectScript(saved)
                    pipEngine.update(scriptText: saved.content, settings: scriptStore.settings, resetScroll: true)
                    if launchNow {
                        onLaunchPrompter(false)
                    }
                }
            }
            .fileImporter(
                isPresented: $isShowingFileImporter,
                allowedContentTypes: [.plainText, .utf8PlainText, .text],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        do {
                            let imported = try scriptStore.importFromFileURL(first)
                            editingScript = imported
                        } catch {
                            alertMessage = "导入失败：\(error.localizedDescription)"
                        }
                    }
                case .failure(let error):
                    alertMessage = "无法打开文件：\(error.localizedDescription)"
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
    }

    // MARK: - Quick Banner

    private var quickActionBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: pipEngine.isPiPActive ? "pip.fill" : "pip.enter")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pipEngine.isPiPActive ? "画中画悬浮窗正在运行" : "系统级画中画悬浮提词")
                        .font(.headline)
                    Text(
                        pipEngine.isPiPActive
                        ? "可直接切到系统相机、抖音或剪映边看边拍"
                        : "支持悬浮在任意 App 之上，画中画内可暂停与回退"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    if let active = scriptStore.activeScript {
                        pipEngine.update(scriptText: active.content, settings: scriptStore.settings)
                    }
                    onLaunchPrompter(true)
                } label: {
                    Label(pipEngine.isPiPActive ? "查看控制台" : "一键开启画中画", systemImage: "pip.enter")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    isShowingNewEditor = true
                } label: {
                    Label("写新稿", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(pipEngine.isPiPActive ? 0.65 : 0.22), lineWidth: 1)
        )
    }

    // MARK: - Category Filter

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部 (\(scriptStore.scripts.count))", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(ScriptCategory.allCases) { category in
                    filterChip(title: category.rawValue, isSelected: selectedCategory == category) {
                        selectedCategory = (selectedCategory == category) ? nil : category
                    }
                }
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
                )
                .foregroundStyle(isSelected ? Color.black : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Script Card

    private func scriptCard(_ script: PrompterScript) -> some View {
        let isActive = scriptStore.activeScript?.id == script.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if script.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(script.title)
                            .font(.headline)
                            .lineLimit(1)
                    }

                    HStack(spacing: 10) {
                        Label(script.category.rawValue, systemImage: script.category.symbolName)
                        Text("·")
                        Text("\(script.characterCount) 字")
                        Text("·")
                        Text("约 \(script.formattedEstimatedDuration)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Menu {
                    Button {
                        editingScript = script
                    } label: {
                        Label("编辑文稿", systemImage: "pencil")
                    }

                    Button {
                        scriptStore.togglePin(id: script.id)
                    } label: {
                        Label(script.isPinned ? "取消置顶" : "置顶文稿", systemImage: script.isPinned ? "pin.slash" : "pin")
                    }

                    Button {
                        _ = scriptStore.duplicateScript(script)
                    } label: {
                        Label("复制副本", systemImage: "doc.on.doc")
                    }

                    ShareLink(item: script.content, subject: Text(script.title)) {
                        Label("导出 / 分享文本", systemImage: "square.and.arrow.up")
                    }

                    Divider()

                    Button(role: .destructive) {
                        scriptStore.deleteScript(id: script.id)
                    } label: {
                        Label("删除文稿", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
            }

            Text(script.previewSnippet)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 10) {
                Button {
                    selectAndPrepare(script)
                    onLaunchPrompter(false)
                } label: {
                    Label("提词", systemImage: "text.justify.left")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)

                Button {
                    selectAndPrepare(script)
                    onLaunchPrompter(true)
                } label: {
                    Label("悬浮画中画", systemImage: "pip.enter")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    selectAndPrepare(script)
                    onLaunchCamera()
                } label: {
                    Label("开拍", systemImage: "video.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isActive ? Color.accentColor.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            editingScript = script
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text("暂无匹配的提词文稿")
                .font(.headline)
            Text("点击右上角 + 号新建文稿，或从剪贴板与 TXT 文件快速导入。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("新建第一篇文稿") {
                isShowingNewEditor = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 48)
        .frame(maxWidth: .infinity)
    }

    private func selectAndPrepare(_ script: PrompterScript) {
        let switched = scriptStore.activeScript?.id != script.id
        scriptStore.selectScript(script)
        pipEngine.update(scriptText: script.content, settings: scriptStore.settings, resetScroll: switched)
    }
}
