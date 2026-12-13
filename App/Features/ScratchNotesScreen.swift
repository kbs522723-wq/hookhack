import SwiftUI
import HookHackCore

struct ScratchNotesScreen: View {
    @Environment(AppModel.self) private var model
    var runID: String? = nil
    @State private var text = ""
    @State private var showResolved = false
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        StorePage(key: "scratch-notes", load: { try await $0.scratchNotes() }, isEmpty: { $0.isEmpty }) { notes in
            page(notes)
        } placeholder: {
            page([ScratchNote(id: "sample", text: "帰りに本を返す", createdAt: model.now)])
        } emptyView: { page([]) }
        .navigationTitle("脱線メモ").navigationBarTitleDisplayMode(.inline)
        .toolbar { SheetClose(id: "scratch.close") }
        .operationAlert($error)
    }

    private func page(_ notes: [ScratchNote]) -> some View {
        let resolved = notes.filter { $0.resolvedAt != nil }
        return PageColumn(scrollID: "scratch.scroll") {
            PaperCard {
                HookField(title: "あとで片づけること", text: $text, id: "scratch.text")
                    .disabled(adding)
                    .submitLabel(.done).onSubmit { add() }
                Button("追加") { add() }.buttonStyle(HookButton(primary: true))
                    .disabled(text.nonempty == nil || adding).accessibilityIdentifier("scratch.add")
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
        guard let entry = text.nonempty, !adding else { return }
        adding = true
        Task {
            defer { adding = false }
            do {
                let done = try await model.write("scratch.add") { db, date in
                    try await db.addScratchNote(entry, runID: runID, at: date)
                }
                if done { text = "" }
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
