import SwiftUI
import UIKit
import Photos

struct DocumentDetailView: View {
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    let document: ScannedDocument

    @State private var isExporting = false
    @State private var shareURL: URL?
    @State private var errorMessage: String?
    @State private var titleDraft: String
    @State private var isRenaming = false
    @State private var isConfirmingDelete = false
    @State private var recognizedPageTexts: [String]?
    @State private var recognitionError: String?
    @State private var isScannerPresented = false
    @State private var previewPage: PagePreview?

    init(document: ScannedDocument, initialRecognizedPageTexts: [String]? = nil) {
        self.document = document
        _titleDraft = State(initialValue: document.title)
        _recognizedPageTexts = State(initialValue: initialRecognizedPageTexts)
    }

    private var currentDocument: ScannedDocument {
        store.documents.first(where: { $0.id == document.id }) ?? document
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(currentDocument.title)
                        .font(.system(size: 27, weight: .bold, design: .serif))
                    Text(currentDocument.createdAt.formatted(date: .long, time: .shortened))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                recognitionSection

                exportActions
            }
            .padding(20)
        }
        .background(Color(red: 0.96, green: 0.96, blue: 0.93))
        .navigationTitle("扫描详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: currentDocument.id) {
            if recognizedPageTexts == nil {
                await recognizePages()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("重命名", systemImage: "pencil") { isRenaming = true }
                    Button("删除档案", systemImage: "trash", role: .destructive) {
                        isConfirmingDelete = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isRenaming) {
            renameSheet
                .presentationDetents([.medium])
        }
        .sheet(item: shareItem) { file in
            ShareSheet(fileURL: file.url)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isScannerPresented) {
            DocumentScannerView(
                isPresented: $isScannerPresented,
                onScan: { scan in
                    do {
                        _ = try store.appendPage(scan.image, to: currentDocument)
                        let updatedTexts = (recognizedPageTexts ?? []) + [scan.recognizedText]
                        recognizedPageTexts = updatedTexts
                        updateAutomaticCategory(using: updatedTexts)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                },
                onError: { message in
                    errorMessage = message
                }
            )
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $previewPage) { page in
            PagePreviewView(page: page)
        }
        .alert("无法完成操作", isPresented: errorAlert) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog("删除这份档案？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: deleteDocument)
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后，这份档案及其扫描图片会从本机移除。")
        }
        .overlay {
            if isExporting {
                ProgressView("正在生成文件…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var shareItem: Binding<ShareableURL?> {
        Binding(
            get: { shareURL.map(ShareableURL.init(url:)) },
            set: { shareURL = $0?.url }
        )
    }

    private var errorAlert: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    @ViewBuilder
    private var recognitionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("文字识别")
                .font(.system(size: 18, weight: .bold, design: .serif))

            if let recognizedPageTexts {
                ForEach(recognizedPageTexts.indices, id: \.self) { index in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            SelectableOCRText(
                                text: recognizedPageTexts[index].isEmpty ? "暂未识别到文字" : recognizedPageTexts[index],
                                isPlaceholder: recognizedPageTexts[index].isEmpty
                            )
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if let image = pageImage(at: index) {
                            Button {
                                previewPage = PagePreview(image: image)
                            } label: {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 68, height: 92)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .background(.black.opacity(0.55), in: Circle())
                                            .padding(4)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("查看扫描图片")
                        }
                    }
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                }
                Text("长按文字并拖动选区，可复制所选文字。识别结果仅供参考，请核对原图。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if let recognitionError {
                Label("无法识别文字：\(recognitionError)", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 9) {
                    ProgressView()
                    Text("正在识别文字…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private func pageImage(at index: Int) -> UIImage? {
        guard currentDocument.pageFiles.indices.contains(index) else { return nil }
        let fileName = currentDocument.pageFiles[index]
        return UIImage(contentsOfFile: store.imageURL(for: fileName).path)
    }

    private var exportActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("导出与分享")
                .font(.system(size: 18, weight: .bold, design: .serif))
            Button {
                isScannerPresented = true
            } label: {
                Label("继续扫描", systemImage: "plus.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryActionStyle())
            .disabled(isExporting)

            Button {
                export(asWord: false)
            } label: {
                Label("导出 PDF", systemImage: "doc.richtext")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryActionStyle())
            .disabled(isExporting)

            Button {
                export(asWord: true)
            } label: {
                Label("导出 Word 兼容文件", systemImage: "doc.text")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryActionStyle())
            .disabled(isExporting)

            Text("文件为 RTF 格式，可用 Microsoft Word 打开，包含扫描图片和可编辑的识别文字。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var renameSheet: some View {
        NavigationStack {
            Form {
                TextField("文件名称", text: $titleDraft)
                    .textInputAutocapitalization(.never)
            }
            .navigationTitle("重命名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { isRenaming = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: renameDocument)
                        .disabled(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func export(asWord: Bool) {
        isExporting = true
        let record = currentDocument
        let urls = currentDocument.pageFiles.map { store.imageURL(for: $0) }

        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    if asWord {
                        return try DocumentExporter.makeWordCompatibleRTF(document: record, imageURLs: urls)
                    }
                    return try DocumentExporter.makePDF(document: record, imageURLs: urls)
                }.value
                shareURL = url
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }

    private func recognizePages() async {
        recognitionError = nil
        let urls = currentDocument.pageFiles.map { store.imageURL(for: $0) }
        do {
            let texts = try await Task.detached(priority: .userInitiated) {
                try urls.map { url in
                    guard let image = UIImage(contentsOfFile: url.path) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return try DocumentExporter.recognizeText(in: image)
                }
            }.value
            recognizedPageTexts = texts
            updateAutomaticCategory(using: texts)
        } catch {
            recognitionError = error.localizedDescription
        }
    }

    private func updateAutomaticCategory(using texts: [String]) {
        guard currentDocument.title == "其他证件扫描" else { return }
        let category = DocumentScanProcessor.category(for: texts.joined(separator: "\n"))
        guard category != "其他证件" else { return }

        do {
            let updatedTitle = "\(category)扫描"
            try store.rename(currentDocument, to: updatedTitle)
            titleDraft = updatedTitle
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renameDocument() {
        do {
            try store.rename(currentDocument, to: titleDraft)
            isRenaming = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteDocument() {
        do {
            try store.delete(currentDocument)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ShareableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct SelectableOCRText: UIViewRepresentable {
    let text: String
    let isPlaceholder: Bool

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.font = .systemFont(ofSize: 14)
        textView.adjustsFontForContentSizeCategory = true
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.delegate = context.coordinator
        return textView
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        if textView.text != text {
            textView.text = text
        }
        textView.textColor = isPlaceholder ? .secondaryLabel : .label
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @available(iOS, introduced: 16.0, deprecated: 26.0)
        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            menu(for: [range], in: textView, suggestedActions: suggestedActions)
        }

        @available(iOS 26.0, *)
        func textView(
            _ textView: UITextView,
            editMenuForTextInRanges ranges: [NSValue],
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            menu(
                for: ranges.map(\.rangeValue),
                in: textView,
                suggestedActions: suggestedActions
            )
        }

        private func menu(
            for ranges: [NSRange],
            in textView: UITextView,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu {
            let text = textView.text as NSString
            let validRanges = ranges.filter {
                $0.location >= 0 && NSMaxRange($0) <= text.length && $0.length > 0
            }
            let copy = UIAction(
                title: "复制",
                image: UIImage(systemName: "doc.on.doc"),
                attributes: validRanges.isEmpty ? .disabled : []
            ) { _ in
                UIPasteboard.general.string = validRanges
                    .map { text.substring(with: $0) }
                    .joined()
            }
            let translate = translationAction(in: suggestedActions)
            return UIMenu(children: [copy] + (translate.map { [$0] } ?? []))
        }

        private func translationAction(in elements: [UIMenuElement]) -> UIAction? {
            for element in elements {
                if let action = element as? UIAction,
                   action.title == "翻译" || action.title.localizedCaseInsensitiveCompare("Translate") == .orderedSame {
                    return action
                }
                if let menu = element as? UIMenu,
                   let action = translationAction(in: menu.children) {
                    return action
                }
            }
            return nil
        }
    }
}

private struct PagePreview: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct PagePreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let page: PagePreview
    @State private var magnification: CGFloat = 1
    @State private var isSaving = false
    @State private var saveMessage: String?
    @State private var saveToastID: UUID?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: page.image)
                .resizable()
                .scaledToFit()
                .scaleEffect(magnification)
                .gesture(
                    MagnificationGesture()
                        .onChanged { magnification = min(max($0, 1), 5) }
                        .onEnded { magnification = min(max($0, 1), 5) }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        magnification = magnification > 1 ? 1 : 2
                    }
                }

            VStack {
                HStack {
                    Button {
                        Task { await saveImage() }
                    } label: {
                        Label(isSaving ? "正在保存…" : "保存图片", systemImage: "square.and.arrow.down")
                    }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
                    .disabled(isSaving)
                    Spacer()
                    Button("完成", systemImage: "xmark") {
                        dismiss()
                    }
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityLabel("关闭大图")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                Spacer()
            }
        }
        .statusBarHidden()
        .overlay(alignment: .bottom) {
            if saveToastID != nil {
                Label("已保存到相册", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color(white: 0.18), in: Capsule())
                    .padding(.bottom, 32)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: saveToastID) { _, id in
            guard let id else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard saveToastID == id else { return }
                saveToastID = nil
            }
        }
        .onDisappear {
            saveToastID = nil
        }
        .alert("无法保存图片", isPresented: Binding(
            get: { saveMessage != nil },
            set: { if !$0 { saveMessage = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(saveMessage ?? "")
        }
    }

    @MainActor
    private func saveImage() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            saveMessage = "未获得相册保存权限，请在“设置”中允许“文件扫描”添加照片后重试。"
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: page.image)
            }
            saveToastID = UUID()
        } catch {
            saveMessage = "保存到相册失败：\(error.localizedDescription)"
        }
    }
}

private struct PrimaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(15)
            .background(Color(red: 0.13, green: 0.35, blue: 0.31).opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct SecondaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(red: 0.13, green: 0.35, blue: 0.31))
            .padding(15)
            .background(.white.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 15))
    }
}
