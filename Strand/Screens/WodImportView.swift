#if os(iOS)
import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import WhoopStore
import StrandImport

// MARK: - WOD import (photo or text → structured WODs)
//
// The low-friction path for logging WODs. The athlete gets the workout as a PHOTO or a screenshot (the
// box's app, a whiteboard, a chat): they scan it with the camera, pick it from Photos or paste it, and NOOP
// reads it on the phone, free and offline: Vision's text recognizer (`WodPhotoOCR`) and the workout
// reader (`WodPhotoText`) turn it into the labelled text format, which lands in the box below. The same
// box takes pasted or typed text, and an external AI's reply to `WodTextImport.aiPrompt` ("Copy AI
// prompt") still works. The text is read as it is typed or pasted, so the preview and Save follow the box
// with no extra tap (an Analyze button under the box sat behind the keyboard, and Save stayed off until it
// was tapped). Parsing is the pure `WodTextImport` in WhoopStore; this screen is the photo buttons, the
// box, the preview and save.

struct WodImportView: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    /// Called after a successful save so the list can refresh.
    let onSaved: () -> Void

    @State private var text = ""
    @State private var parsed: [WodLogRow] = []
    @State private var didParse = false
    @State private var saving = false
    @State private var csvNote: String?
    /// Whether the preview came from a spreadsheet, which an empty paste box must not clear.
    @State private var fromCsv = false
    /// WODs already in the log, to spot rows imported before (same day + title).
    @State private var existing: [WodLogRow] = []
    /// Import rows that match a WOD already in the log anyway (off: they are skipped).
    @State private var importDuplicates = false
    @FocusState private var editorFocused: Bool
    /// Photos picked from the library, read as soon as they are chosen.
    @State private var photoItems: [PhotosPickerItem] = []
    /// True while the text of a photo is being read.
    @State private var readingPhoto = false
    @State private var photoNote: String?

    var body: some View {
        NavigationStack {
            Form {
                photoSection

                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 150)
                        .font(.callout)
                        .focused($editorFocused)
                } header: {
                    Text("Paste WOD text")
                } footer: {
                    Text("One block per WOD; separate several with a line of “---”. Labels like Name, Movements, RX and Result are understood in English and Italian.")
                }

                if !parsed.isEmpty {
                    Section("Preview") {
                        ForEach(parsed) { w in
                            WodPreviewRow(wod: w, skipped: !importDuplicates && duplicateIds.contains(w.id))
                        }
                    }
                    if !duplicateIds.isEmpty { duplicatesSection }
                    Section {
                        Button { saveAll() } label: {
                            Label(saveTitle, systemImage: "checkmark.circle.fill")
                                .font(.headline)
                        }
                        .disabled(saving || rowsToSave.isEmpty)
                    }
                } else if didParse && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        Text("Couldn't find a WOD in that text. Check the format, or tap “Copy AI prompt” and let an AI convert your photo.")
                            .foregroundStyle(.secondary).font(.subheadline)
                    }
                }

                Section {
                    Button { pasteFromClipboard() } label: {
                        Label("Paste from clipboard", systemImage: "doc.on.clipboard")
                    }
                    Button { copyAIPrompt() } label: {
                        Label("Copy AI prompt (for your photo)", systemImage: "sparkles")
                    }
                }

                Section {
                    Button { chooseCsvFile() } label: {
                        Label("Import from CSV file", systemImage: "tablecells")
                    }
                    Button { copyCsvTemplate() } label: {
                        Label("Copy CSV template", systemImage: "list.bullet.rectangle")
                    }
                } header: {
                    Text("Or import a spreadsheet")
                } footer: {
                    if let note = csvNote {
                        Text(note).foregroundStyle(.secondary)
                    } else {
                        Text("One row per movement; columns date, name, movement, reps, rx_kg, my_kg, result… Rows with the same date + name become one WOD.")
                    }
                }

            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Import WODs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save all") { saveAll() }
                        .disabled(rowsToSave.isEmpty || saving)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editorFocused = false }
                }
            }
            // Read the box shortly after typing pauses; a new keystroke cancels the pending read.
            .task { existing = await repo.allWods() }
            .task(id: text) {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                analyze()
            }
        }
    }

    // MARK: From a photo

    private var photoSection: some View {
        Section {
            if DocumentScanner.isSupported {
                Button { scanWithCamera() } label: {
                    Label("Scan with the camera", systemImage: "camera.viewfinder")
                }
                .disabled(readingPhoto)
            }
            PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                Label("Choose a photo or screenshot", systemImage: "photo.on.rectangle")
            }
            .disabled(readingPhoto)
            Button { pasteImage() } label: {
                Label("Paste a copied image", systemImage: "photo.on.rectangle.angled")
            }
            .disabled(readingPhoto)
            if readingPhoto {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading the photo…").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("From a photo")
        } footer: {
            if let note = photoNote {
                Text(note)
            } else {
                Text("NOOP reads the workout on your iPhone (nothing leaves it) and fills in movements, reps and loads below. Check them, fix what it misread, then save.")
            }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                var images: [Data] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) { images.append(data) }
                }
                photoItems = []
                await readPhotos(images)
            }
        }
    }

    private func scanWithCamera() {
        Task { @MainActor in
            let pages = await DocumentScanner.scan()
            await readPhotos(pages.compactMap { $0.jpegData(compressionQuality: 0.9) })
        }
    }

    private func pasteImage() {
        guard let image = UIPasteboard.general.image, let data = image.jpegData(compressionQuality: 0.9) else {
            photoNote = String(localized: "There is no image on the clipboard. Copy a screenshot or a photo first.")
            return
        }
        Task { @MainActor in await readPhotos([data]) }
    }

    /// Read the text of each picture, turn it into the import format and put it in the box (after what is
    /// already there). A picture with text but no recognisable workout still puts its text in the box, to be
    /// fixed by hand.
    @MainActor
    private func readPhotos(_ images: [Data]) async {
        guard !images.isEmpty else { return }
        readingPhoto = true
        photoNote = nil
        editorFocused = false
        let options = WodPhotoText.Options(
            femaleLoads: UserDefaults.standard.string(forKey: ProfileStore.sexKey) == "female",
            barePairsInPounds: Locale.current.measurementSystem == .us)
        var workouts: [String] = []
        var unread: [String] = []
        for data in images {
            guard let lines = try? await WodPhotoOCR.lines(inImageData: data), !lines.isEmpty else { continue }
            let labelled = WodPhotoText.labelled(from: lines, options: options)
            if labelled.isEmpty { unread.append(lines.joined(separator: "\n")) } else { workouts.append(labelled) }
        }
        readingPhoto = false
        let found = (workouts.isEmpty ? unread : workouts).joined(separator: "\n---\n")
        guard !found.isEmpty else {
            photoNote = String(localized: "No text found in that picture. Try a sharper photo, closer to the board.")
            return
        }
        let current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = current.isEmpty ? found : current + "\n---\n" + found
        analyze()
        if workouts.isEmpty {
            photoNote = String(localized: "No workout recognised: the text NOOP read is in the box below. Fix it or type the WOD.")
        }
    }

    private var saveTitle: String {
        rowsToSave.count == 1
            ? String(localized: "Save WOD")
            : String(localized: "Save \(rowsToSave.count) WODs")
    }

    // MARK: Rows already in the log

    private var duplicateIds: Set<String> {
        Set(WodImportMatch.split(imported: parsed, existing: existing).duplicates.map(\.id))
    }

    /// What Save writes: everything, or only the rows not already in the log.
    private var rowsToSave: [WodLogRow] {
        importDuplicates ? parsed : parsed.filter { !duplicateIds.contains($0.id) }
    }

    private var duplicatesNote: String {
        let n = duplicateIds.count
        if importDuplicates {
            return n == 1
                ? String(localized: "1 WOD is already in your log (same day and name). It will be added again.")
                : String(localized: "\(n) WODs are already in your log (same day and name). They will be added again.")
        }
        return n == 1
            ? String(localized: "1 WOD is already in your log (same day and name) and will be skipped.")
            : String(localized: "\(n) WODs are already in your log (same day and name) and will be skipped.")
    }

    private var duplicatesSection: some View {
        Section {
            Text(duplicatesNote).font(.subheadline).foregroundStyle(.secondary)
            Toggle("Import them anyway", isOn: $importDuplicates)
        }
    }

    private func analyze() {
        // An empty box leaves a spreadsheet import's preview alone.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if !fromCsv { parsed = [] }
            return
        }
        parsed = WodTextImport.parse(text)
        fromCsv = false
        didParse = true
    }

    private func pasteFromClipboard() {
        if let s = UIPasteboard.general.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = s
            editorFocused = false
            analyze()
        }
    }

    private func copyAIPrompt() {
        UIPasteboard.general.string = WodTextImport.aiPrompt
    }

    private func copyCsvTemplate() {
        UIPasteboard.general.string = WodCsvImport.template
        csvNote = String(localized: "Template copied — paste it into a spreadsheet.")
    }

    private func chooseCsvFile() {
        Task {
            guard let url = await DocumentPicker.importFile([.commaSeparatedText, .plainText]) else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                csvNote = String(localized: "Couldn't read that file.")
                return
            }
            let result = WodCsvImport.parse(data: data)
            guard !result.fileTooLarge else {
                csvNote = String(localized: "That file is too large.")
                return
            }
            parsed = result.wods
            fromCsv = true
            didParse = true
            if result.wods.isEmpty {
                csvNote = String(localized: "No WODs found — check the columns (date, name, movement…).")
            } else if result.skippedRows > 0 {
                csvNote = String(localized: "Imported \(result.importedWods) WODs · \(result.skippedRows) rows skipped.")
            } else {
                csvNote = String(localized: "Imported \(result.importedWods) WODs.")
            }
        }
    }

    private func saveAll() {
        guard !rowsToSave.isEmpty else { return }
        saving = true
        let all = parsed
        let anyway = importDuplicates
        Task {
            // Re-read the log so a WOD saved a moment ago still counts as already present.
            let current = await repo.allWods()
            let rows = anyway ? all : WodImportMatch.split(imported: all, existing: current).fresh
            for r in rows { await repo.saveWod(r) }
            await MainActor.run { onSaved(); dismiss() }
        }
    }
}

// MARK: - Preview row

private struct WodPreviewRow: View {
    let wod: WodLogRow
    /// True for a row already in the log that Save will leave out.
    var skipped = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(wod.title).font(.headline)
                if let rx = wod.rx { WodRxBadge(rx: rx) }
                Spacer()
                if let r = WodFormat.result(wod) {
                    Text(r).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(WodFormat.typeLine(wod))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(wod.movements.enumerated()), id: \.offset) { _, m in
                Text("• " + WodFormat.movement(m))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let notes = wod.notes, !notes.isEmpty {
                Text(notes)
                    .font(.caption).foregroundStyle(.tertiary)
                    .lineLimit(3)
            }
            if skipped {
                Text("Already in your log, skipped")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
        }
        .opacity(skipped ? 0.55 : 1)
        .padding(.vertical, 2)
    }
}

#endif
