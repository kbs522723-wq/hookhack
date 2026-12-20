import SwiftUI
import HookHackCore

struct ScratchNotesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var runID: String? = nil
    var quickEntry: ScratchNote.CaptureTarget? = nil
    /// 儀式の画面の先に開いたとき。戻るボタンの代わりに、シートと同じ「閉じる」で儀式に戻す。
    var pushed = false
    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var showResolved = false
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        StorePage(key: "scratch-notes", load: { try await $0.scratchNotes() }, isEmpty: { $0.isEmpty }) { notes in
            page(notes)
        } placeholder: {
            page([ScratchNote(id: "sample", text: "帰りに本を返す", createdAt: model.now)], placeholder: true)
        } emptyView: { page([]) }
        .navigationTitle("脱線メモ").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "scratch.close") }
        .navigationBarBackButtonHidden(pushed)
        .operationAlert($error)
    }

    private var entry: String? { quickEntry != nil ? RitualRun.oneLine(text) : text.nonempty }

    private func page(_ notes: [ScratchNote], placeholder: Bool = false) -> some View {
        let resolved = notes.filter { $0.resolvedAt != nil }
        return PageColumn(scrollID: "scratch.scroll") {
            PaperCard {
                let field = HookField(title: "あとで片づけること", text: $text, id: "scratch.text")
                    .disabled(adding)
                    .submitLabel(.done).onSubmit { add() }
                // 骨格の下にも入力欄がある。中身が見えたときに本物の欄だけに焦点を置く。
                if quickEntry != nil && !placeholder && model.presented.contains("scratch-notes") {
                    field.focused($focused).onAppear { if !adding { focused = true } }
                } else {
                    field
                }
                Button("追加") { add() }.buttonStyle(HookButton(primary: true))
                    .disabled(entry == nil || adding).accessibilityIdentifier("scratch.add")
            }
            if notes.isEmpty {
                EmptyMessage(title: "メモはありません").accessibilityIdentifier("scratch.empty")
            }
            ForEach(notes.filter { $0.resolvedAt == nil }, id: \.id) { note in
                PaperCard {
                    Text(note.text).skeletonInk()
                    Button("片づけた") { resolve(note) }.buttonStyle(HookButton())
                        .accessibilityIdentifier("scratch.resolve.\(note.id)")
                }
            }
            if !resolved.isEmpty {
                PaperCard {
                    // 識別子は見出しに付ける。入れ物に付けると、中の行の識別子が上書きされる。
                    DisclosureGroup(isExpanded: $showResolved) {
                        ForEach(resolved, id: \.id) { note in
                            Label(note.text, systemImage: "checkmark").frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, Space.small).skeletonInk()
                                .accessibilityIdentifier("scratch.done.\(note.id)")
                        }
                    } label: {
                        Text("片づけたメモ（\(resolved.count)）")
                            .accessibilityIdentifier("scratch.resolved")
                    }
                    .frame(minHeight: Space.hit)
                }
            }
        }
    }

    private func add() {
        guard let entry, !adding else { return }
        adding = true
        Task {
            defer { adding = false }
            do {
                let done = try await model.write("scratch.add") { db, date in
                    if let quickEntry {
                        try await db.captureScratchNote(entry, target: quickEntry, at: date)
                    } else {
                        try await db.addScratchNote(entry, runID: runID, at: date)
                    }
                }
                guard done else { return }
                if quickEntry != nil { dismiss() } else { text = "" }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func resolve(_ note: ScratchNote) {
        Task {
            do {
                _ = try await model.write("scratch.resolve.\(note.id)") { db, date in
                    try await db.resolveScratchNote(id: note.id, at: date)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
