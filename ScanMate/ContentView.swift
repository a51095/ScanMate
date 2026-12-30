import SwiftUI
import AVFoundation
import ImageIO

private struct DocumentDestination: Hashable {
    let document: ScannedDocument
    let recognizedPageTexts: [String]?
}

struct ContentView: View {
    @EnvironmentObject private var store: DocumentStore
    @State private var isScannerPresented = false
    @State private var navigationPath: [DocumentDestination] = []
    @State private var pendingDocument: DocumentDestination?
    @State private var selectedFile: ShareableFile?
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack(path: $navigationPath) {
            List {
                header
                    .padding(.top, 16)
                    .documentListRow(horizontalPadding: 22)

                scanCard
                    .documentListRow(horizontalPadding: 22)

                if store.documents.isEmpty {
                    emptyState
                        .documentListRow(horizontalPadding: 22)
                } else {
                    documentListHeader
                        .documentListRow(horizontalPadding: 22)

                    ForEach(store.documents) { document in
                        NavigationLink(
                            value: DocumentDestination(document: document, recognizedPageTexts: nil)
                        ) {
                            DocumentRow(
                                document: document,
                                imageURL: store.imageURL(for: document.pageFiles.first ?? "")
                            )
                        }
                        .buttonStyle(.plain)
                        .documentListRow(horizontalPadding: 22)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteDocument(document)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                privacyNote
                    .documentListRow(horizontalPadding: 22)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.96, green: 0.96, blue: 0.93))
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: DocumentDestination.self) { destination in
                DocumentDetailView(
                    document: destination.document,
                    initialRecognizedPageTexts: destination.recognizedPageTexts
                )
            }
            .sheet(isPresented: $isScannerPresented, onDismiss: openScannedDocument) {
                DocumentScannerView(
                    isPresented: $isScannerPresented,
                    onScan: { scan in
                        do {
                            let document = try store.createDocument(
                                from: [scan.image],
                                title: "\(scan.category)扫描"
                            )
                            pendingDocument = DocumentDestination(
                                document: document,
                                recognizedPageTexts: [scan.recognizedText]
                            )
                        } catch {
                            alertMessage = error.localizedDescription
                        }
                    },
                    onError: { message in
                        alertMessage = message
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(item: $selectedFile) { file in
                ShareSheet(fileURL: file.url)
                    .presentationDetents([.medium, .large])
            }
            .alert("无法完成操作", isPresented: alertIsPresented) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(alertMessage ?? store.errorMessage ?? "")
            }
            .onChange(of: store.errorMessage) { _, message in
                if message != nil { alertMessage = message }
            }
            .task {
                await store.reclassifyUnknownDocuments()
            }
        }
    }

    private var alertIsPresented: Binding<Bool> {
        Binding(
            get: { alertMessage != nil || store.errorMessage != nil },
            set: { if !$0 { alertMessage = nil; store.errorMessage = nil } }
        )
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("纸上有序")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .tracking(2)
                        .foregroundStyle(Color(red: 0.38, green: 0.47, blue: 0.43))
                    Text("文件扫描")
                        .font(.system(size: 34, weight: .bold, design: .serif))
                        .foregroundStyle(Color(red: 0.10, green: 0.18, blue: 0.16))
                }
                Spacer()
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(Color(red: 0.15, green: 0.37, blue: 0.33))
                    .frame(width: 54, height: 54)
                    .background(.white, in: RoundedRectangle(cornerRadius: 18))
            }
            Text("拍摄文件后，自动校正页面、识别文字并保存")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .padding(.bottom, 2)
    }

    private var scanCard: some View {
        Button(action: startScanning) {
            HStack(spacing: 16) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 23, weight: .medium))
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.17), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 5) {
                    Text("开始扫描")
                        .font(.system(size: 18, weight: .semibold))
                    Text("自动校正页面 · 识别文字并归档")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(18)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.37, blue: 0.32), Color(red: 0.09, green: 0.26, blue: 0.24)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 22)
            )
        }
        .buttonStyle(.plain)
    }

    private var documentListHeader: some View {
        HStack {
            Text("我的档案")
                .font(.system(size: 20, weight: .bold, design: .serif))
            Spacer()
            Text("\(store.documents.count) 份")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.viewfinder")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Color(red: 0.48, green: 0.58, blue: 0.53))
                .frame(width: 76, height: 76)
                .background(.white, in: Circle())
            Text("还没有扫描文件")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
            Text("拍摄纸质文件，扫描件会保存在这里")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13, weight: .medium))
            Text("扫描与文字识别均在本机完成，不会自动上传。")
                .font(.system(size: 12))
        }
        .foregroundStyle(Color(red: 0.37, green: 0.46, blue: 0.42))
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func startScanning() {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else {
            alertMessage = "当前设备没有可用的后置摄像头。"
            return
        }
        isScannerPresented = true
    }

    private func openScannedDocument() {
        guard let destination = pendingDocument else { return }
        navigationPath.append(destination)
        pendingDocument = nil
    }

    private func deleteDocument(_ document: ScannedDocument) {
        do {
            try store.delete(document)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}

private extension View {
    func documentListRow(horizontalPadding: CGFloat) -> some View {
        listRowInsets(EdgeInsets(top: 7, leading: horizontalPadding, bottom: 7, trailing: horizontalPadding))
            .listRowSeparator(.hidden)
            .listRowBackground(Color(red: 0.96, green: 0.96, blue: 0.93))
    }
}

private struct DocumentRow: View {
    let document: ScannedDocument
    let imageURL: URL

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let image = DocumentThumbnailCache.image(for: imageURL) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .contentTransition(.identity)
                } else {
                    Image(systemName: "doc.text.image")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.gray.opacity(0.1))
                }
            }
            .frame(width: 54, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 6) {
                Text(document.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(document.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 17))
    }
}

private enum DocumentThumbnailCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    static func image(for url: URL) -> UIImage? {
        let key = url.path as NSString
        if let cachedImage = cache.object(forKey: key) {
            return cachedImage
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 240,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary
              ) else {
            return nil
        }
        let image = UIImage(cgImage: thumbnail)
        cache.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
        return image
    }
}

private struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}
