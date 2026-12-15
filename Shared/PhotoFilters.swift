// Локальная обработка на iOS и macOS. До подтверждения сервер не получает фото.
import SwiftUI
import CoreImage
import ImageIO

enum PhotoStyle: String, CaseIterable, Identifiable {
    case original = "Оригинал"
    case chrome = "Хром"
    case fade = "Дымка"
    case instant = "Ретро"
    case process = "Кино"
    case noir = "Нуар"
    case mono = "Моно"
    case sepia = "Сепия"

    var id: String { rawValue }
    var filter: String? {
        switch self {
        case .original: return nil
        case .chrome: return "CIPhotoEffectChrome"
        case .fade: return "CIPhotoEffectFade"
        case .instant: return "CIPhotoEffectInstant"
        case .process: return "CIPhotoEffectProcess"
        case .noir: return "CIPhotoEffectNoir"
        case .mono: return "CIPhotoEffectMono"
        case .sepia: return "CISepiaTone"
        }
    }
}

struct PhotoEdit: Hashable {
    let source: URL
    var style: PhotoStyle = .original
    var strength: Double = 1
    var changed: Bool { style != .original && strength > 0 }
}

struct PhotoBatch: Identifiable {
    let id = UUID()
    let urls: [URL]
}

enum PhotoRenderError: LocalizedError {
    case unreadable, processing
    var errorDescription: String? {
        switch self {
        case .unreadable: return "Не удалось открыть фотографию."
        case .processing: return "Не удалось применить фильтр. Выберите другой или вернитесь к оригиналу."
        }
    }
}

/// Декодируем только нужный размер, учитывая поворот EXIF. Один контекст и
/// последовательный экспорт ограничивают расход памяти при выборе серии.
actor PhotoRenderer {
    static let shared = PhotoRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastSource: URL?
    private var lastPreview: CGImage?

    private func decode(_ url: URL, maxPixel: Int) throws -> CGImage {
        if maxPixel == 1280, lastSource == url, let lastPreview { return lastPreview }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw PhotoRenderError.unreadable }
        if maxPixel == 1280 {
            lastSource = url
            lastPreview = image
        }
        return image
    }

    private func filtered(_ edit: PhotoEdit, original: CGImage) throws -> CIImage {
        let input = CIImage(cgImage: original)
        guard edit.changed, let name = edit.style.filter else { return input }
        guard let filter = CIFilter(name: name) else { throw PhotoRenderError.processing }
        filter.setValue(input, forKey: kCIInputImageKey)
        if edit.style == .sepia { filter.setValue(1, forKey: kCIInputIntensityKey) }
        guard let result = filter.outputImage else { throw PhotoRenderError.processing }
        if edit.strength >= 1 { return result.cropped(to: input.extent) }
        return input.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: result, kCIInputTimeKey: edit.strength
        ]).cropped(to: input.extent)
    }

    func preview(_ edit: PhotoEdit, maxPixel: Int = 1280) throws -> CGImage {
        try Task.checkCancellation()
        let original = try decode(edit.source, maxPixel: maxPixel)
        guard edit.changed else { return original }
        let image = try filtered(edit, original: original)
        guard let output = context.createCGImage(image, from: image.extent) else {
            throw PhotoRenderError.processing
        }
        return output
    }

    func export(_ edit: PhotoEdit, directory: URL) throws -> URL {
        try Task.checkCancellation()
        // В режиме «Оригинал» не перекодируем и не перезаписываем файл.
        guard edit.changed else { return edit.source }
        let original = try decode(edit.source, maxPixel: 4096)
        let image = try filtered(edit, original: original)
        let background = CIImage(color: .white).cropped(to: image.extent)
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        try context.writeJPEGRepresentation(of: image.composited(over: background), to: target, colorSpace: space)
        return target
    }
}

struct PhotoFilterEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var edits: [PhotoEdit]
    @State private var index = 0
    @State private var preview: CGImage?
    @State private var thumbnails: [PhotoStyle: CGImage] = [:]
    @State private var rendering = false
    @State private var progress: Int?
    @State private var error: String?
    let onDone: ([URL]) -> Void

    init(batch: PhotoBatch, onDone: @escaping ([URL]) -> Void) {
        _edits = State(initialValue: batch.urls.map { PhotoEdit(source: $0) })
        self.onDone = onDone
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                if edits.count > 1 {
                    Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 30, height: 36) }
                        .disabled(index == 0).accessibilityLabel("Предыдущее фото")
                    Text("\(index + 1) / \(edits.count)").monospacedDigit()
                    Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 30, height: 36) }
                        .disabled(index + 1 == edits.count).accessibilityLabel("Следующее фото")
                } else {
                    Text("Фильтры").font(.headline)
                }
                Spacer()
                Button("Готово") { Task { await finish() } }
                    .font(.headline)
                    .foregroundStyle(Color.green)
                    .disabled(preview == nil || rendering)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(height: 52)

            ZStack {
                Color.black
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                }
                if let progress {
                    ProgressView("Подготовка \(progress) из \(edits.count)…")
                        .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                } else if rendering && preview == nil { ProgressView() }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal)
            }
            if edits[index].style != .original {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3")
                    Slider(value: $edits[index].strength, in: 0...1)
                        .accessibilityLabel("Интенсивность фильтра")
                    Text("\(Int((edits[index].strength * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).frame(minWidth: 40)
                }
                .padding(.horizontal)
                .frame(height: 42)
            }
            strip
        }
        .background(Color(white: 0.075).ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .disabled(progress != nil)
        .interactiveDismissDisabled(progress != nil)
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 710, minHeight: 510, idealHeight: 700)
        #endif
        .task(id: edits[index]) { await updatePreview(edits[index]) }
        .task(id: edits[index].source) { await updateStrip(edits[index].source) }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(PhotoStyle.allCases) { style in
                    let selected = style == edits[index].style
                    Button {
                        edits[index].style = style
                        if edits[index].strength == 0 { edits[index].strength = 1 }
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                Color(white: 0.18)
                                if let thumb = thumbnails[style] {
                                    Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                                }
                            }
                            .frame(width: 70, height: 65).clipped()
                            .overlay(Rectangle().strokeBorder(selected ? Color.white : .clear, lineWidth: 2))
                            Text(style.rawValue).font(.caption).foregroundStyle(selected ? .white : .gray)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(12)
        }
    }

    private func move(_ step: Int) {
        guard edits.indices.contains(index + step) else { return }
        preview = nil
        thumbnails = [:]
        index += step
    }

    private func updatePreview(_ edit: PhotoEdit) async {
        rendering = true
        error = nil
        do {
            let result = try await PhotoRenderer.shared.preview(edit)
            guard !Task.isCancelled, edit == edits[index] else { return }
            preview = result
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            self.error = error.localizedDescription
        }
        rendering = false
    }

    private func updateStrip(_ source: URL) async {
        for style in PhotoStyle.allCases {
            let result = try? await PhotoRenderer.shared.preview(PhotoEdit(source: source, style: style), maxPixel: 148)
            guard !Task.isCancelled else { return }
            thumbnails[style] = result
        }
    }

    private func finish() async {
        guard progress == nil, !rendering else { return }
        let directory = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory
        var results: [URL] = []
        do {
            for (position, edit) in edits.enumerated() {
                progress = position + 1
                results.append(try await PhotoRenderer.shared.export(edit, directory: directory))
            }
            onDone(results)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            progress = nil
        }
    }
}

private struct PhotoImport: ViewModifier {
    @Binding var presented: Bool
    let limit: Int
    let onDone: ([URL]) -> Void
    @State private var picked: [URL] = []
    @State private var batch: PhotoBatch?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $presented, onDismiss: {
                // На iOS редактор показываем только после закрытия PHPicker.
                guard !picked.isEmpty else { return }
                batch = PhotoBatch(urls: picked)
                picked = []
            }) {
                MediaPicker(kind: .images, selectionLimit: max(limit, 1)) { urls in
                    picked = Array(urls.prefix(limit))
                } onCancel: {}
            }
            .sheet(item: $batch) { selection in
                PhotoFilterEditor(batch: selection, onDone: onDone)
            }
    }
}

extension View {
    func importPhotos(isPresented: Binding<Bool>, limit: Int, onDone: @escaping ([URL]) -> Void) -> some View {
        modifier(PhotoImport(presented: isPresented, limit: limit, onDone: onDone))
    }
}
