// Запись и комментарий используют одинаковые правила выбора и отправки файлов.
import SwiftUI

struct WallPostEditor: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var text = ""
    @State private var place = ""
    @State private var openPhotos: Bool
    @State private var attachments = WallDraft()
    @State private var posting = false
    @State private var uploadStatus: String?
    @State private var publishError: String?
    @State private var includePlace: Bool
    @State private var point: PostLocation?
    @State private var mapOpen = false
    let onPublished: () -> Void

    init(pickPhoto: Bool = false, includePlace: Bool = false, onPublished: @escaping () -> Void) {
        _includePlace = State(initialValue: includePlace)
        _openPhotos = State(initialValue: pickPhoto)
        self.onPublished = onPublished
    }

    private var message: String {
        let location = place.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard includePlace else { return message }
        if let point {
            // Wall.post требует текст или вложение даже при наличии lat/long.
            // Серверы с проверкой if ($lat && $long) теряют точки на осях.
            if point.latitude == 0 || point.longitude == 0 {
                return [message, location, point.mapURL?.absoluteString ?? point.coordinates]
                    .filter { !$0.isEmpty }.joined(separator: "\n")
            }
            return message.isEmpty && attachments.items.isEmpty ? "📍 " + (location.isEmpty ? point.coordinates : location) : message
        }
        guard !location.isEmpty else { return message }
        return [message, "📍 " + location].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private var busy: Bool { posting || uploadStatus != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            Text("Новая запись").font(.headline)
            #endif
            if showErrors, let publishError {
                Label(publishError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).textSelection(.enabled).lineLimit(5)
            }
            if includePlace {
                TextField("Название места", text: $place).textFieldStyle(.roundedBorder)
                HStack {
                    Button { mapOpen = true } label: {
                        Label(point?.coordinates ?? "Выбрать точку на карте", systemImage: "mappin.and.ellipse")
                    }
                    Spacer()
                    Button { point = nil; place = ""; includePlace = false } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.accessibilityLabel("Убрать место")
                }
            }
            TextEditor(text: $text)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
                .frame(minHeight: 90)
            AttachmentTray(draft: $attachments).disabled(busy)
            HStack {
                AttachmentPickerButton(draft: $attachments).disabled(busy)
                if !includePlace {
                    Button { includePlace = true; mapOpen = true } label: {
                        Label("Место", systemImage: "mappin")
                    }.disabled(busy)
                }
                Spacer()
                Text("\(attachments.items.count)/\(WallDraft.limit)").font(.caption).foregroundStyle(.secondary)
            }
            if let uploadStatus {
                HStack { ProgressView(); Text(uploadStatus).font(.caption) }
            }
            #if os(macOS)
            Divider()
            HStack {
                Spacer()
                cancel.keyboardShortcut(.cancelAction)
                publish.keyboardShortcut(.defaultAction)
            }
            #endif
        }
        .padding()
        .disabled(posting)
        .interactiveDismissDisabled(busy)
        #if os(iOS)
        .navigationTitle("Новая запись")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { cancel }
            ToolbarItem(placement: .confirmationAction) { publish }
        }
        #endif
        .sheet(isPresented: $mapOpen) { LocationPicker(initial: point) { point = $0 } }
        .importPhotos(isPresented: $openPhotos, limit: attachments.remaining) { urls in
            Task { await addProfilePhotos(urls) }
        }
    }

    private var cancel: some View {
        Button("Отмена") { dismiss() }.disabled(busy)
    }

    private var publish: some View {
        Button(posting ? "Отправка…" : "Опубликовать") { Task { await post() } }
            .disabled(busy || attachments.fields(text: message) == nil)
    }

    // Быстрый переход «Фото» из профиля открывает редактор без повторного выбора источника.
    private func addProfilePhotos(_ urls: [URL]) async {
        guard !busy else { return }
        publishError = nil
        defer { uploadStatus = nil }
        let uploader = MediaUpload(client: session.client, userID: session.currentUser?.id)
        do {
            for (index, url) in urls.enumerated() {
                uploadStatus = "Загрузка \(index + 1) из \(urls.count)…"
                let item = try await uploader.upload(url, as: .photo)
                attachments.add(item)
            }
        } catch { publishError = OpenVKError.describe(error) }
    }

    private func post() async {
        guard !busy, var form = attachments.fields(text: message) else { return }
        posting = true
        publishError = nil
        defer { posting = false }
        do {
            if let userId = session.currentUser?.id { form["owner_id"] = String(userId) }
            if let point, includePlace { form.merge(point.fields(title: place)) { _, new in new } }
            let result: OpenVKResponse<OVKFlexibleResult> = try await session.client.postMethod("Wall.post", form: form)
            guard result.response?.success == true else { throw OpenVKError.invalidResponse }
            onPublished()
            dismiss()
        } catch { publishError = OpenVKError.describe(error) }
    }
}
