import Foundation
import Combine
import UIKit

struct ScannedDocument: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var title: String
    let createdAt: Date
    var pageFiles: [String]

    var pageCount: Int { pageFiles.count }
}

enum LocalDocumentPaths {
    static var directoryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScannedDocuments", isDirectory: true)
    }
}

@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var documents: [ScannedDocument] = []
    @Published var errorMessage: String?

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let indexURL: URL
    private var didReclassifyUnknownDocuments = false

    init() {
        directoryURL = LocalDocumentPaths.directoryURL
        indexURL = directoryURL.appendingPathComponent("index.json")
        load()
    }

    func imageURL(for fileName: String) -> URL {
        directoryURL.appendingPathComponent(fileName)
    }

    func reclassifyUnknownDocuments() async {
        guard !didReclassifyUnknownDocuments else { return }
        didReclassifyUnknownDocuments = true
        var failures: [String] = []

        for document in documents where document.title.contains("其他证件") {
            let imageURLs = document.pageFiles.map { imageURL(for: $0) }
            do {
                let recognizedTexts = try await Task.detached(priority: .utility) {
                    try imageURLs.map { url in
                        guard let image = UIImage(contentsOfFile: url.path) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        return try DocumentExporter.recognizeText(in: image)
                    }
                }.value
                let category = DocumentScanProcessor.category(for: recognizedTexts.joined(separator: "\n"))
                guard category != "其他证件" else { continue }
                try rename(document, to: "\(category)扫描")
            } catch {
                failures.append("\(document.title)：\(error.localizedDescription)")
            }
        }

        if !failures.isEmpty {
            errorMessage = "更新部分旧档案名称失败：\n" + failures.joined(separator: "\n")
        }
    }

    @discardableResult
    func createDocument(from images: [UIImage], title: String) throws -> ScannedDocument {
        guard !images.isEmpty else { throw StoreError.noPages }
        try prepareDirectory()

        let id = UUID()
        var savedFiles: [String] = []
        do {
            for (index, image) in images.enumerated() {
                guard let data = image.jpegData(compressionQuality: 0.97) else {
                    throw StoreError.imageEncodingFailed
                }
                let fileName = "\(id.uuidString)-\(index + 1).jpg"
                try data.write(to: imageURL(for: fileName), options: [.atomic, .completeFileProtection])
                savedFiles.append(fileName)
            }

            let document = ScannedDocument(
                id: id,
                title: title,
                createdAt: Date(),
                pageFiles: savedFiles
            )
            let updatedDocuments = [document] + documents
            try persist(updatedDocuments)
            documents = updatedDocuments
            return document
        } catch {
            for fileName in savedFiles {
                try? fileManager.removeItem(at: imageURL(for: fileName))
            }
            throw error
        }
    }

    @discardableResult
    func appendPage(_ image: UIImage, to document: ScannedDocument) throws -> ScannedDocument {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else {
            throw StoreError.documentNotFound
        }
        guard let data = image.jpegData(compressionQuality: 0.97) else {
            throw StoreError.imageEncodingFailed
        }
        try prepareDirectory()

        let fileName = "\(document.id.uuidString)-\(documents[index].pageCount + 1).jpg"
        let fileURL = imageURL(for: fileName)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])

        var updatedDocument = documents[index]
        updatedDocument.pageFiles.append(fileName)
        var updatedDocuments = documents
        updatedDocuments[index] = updatedDocument
        do {
            try persist(updatedDocuments)
            documents = updatedDocuments
            return updatedDocument
        } catch {
            try? fileManager.removeItem(at: fileURL)
            throw error
        }
    }

    func rename(_ document: ScannedDocument, to title: String) throws {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        var updatedDocuments = documents
        updatedDocuments[index].title = trimmedTitle
        try persist(updatedDocuments)
        documents = updatedDocuments
    }

    func delete(_ document: ScannedDocument) throws {
        let updatedDocuments = documents.filter { $0.id != document.id }
        try persist(updatedDocuments)
        documents = updatedDocuments
        for fileName in document.pageFiles {
            let url = imageURL(for: fileName)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
    }

    private func load() {
        do {
            guard fileManager.fileExists(atPath: indexURL.path) else { return }
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            documents = try decoder.decode([ScannedDocument].self, from: data)
        } catch {
            errorMessage = "无法读取本机档案：\(error.localizedDescription)"
        }
    }

    private func persist(_ documents: [ScannedDocument]) throws {
        try prepareDirectory()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(documents)
        try data.write(to: indexURL, options: [.atomic, .completeFileProtection])
    }

    private func prepareDirectory() throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directoryURL.path
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = directoryURL
        try directory.setResourceValues(values)
    }

    private enum StoreError: LocalizedError {
        case imageEncodingFailed
        case noPages
        case documentNotFound

        var errorDescription: String? {
            switch self {
            case .imageEncodingFailed:
                "保存扫描文件失败，请重新扫描。"
            case .noPages:
                "没有可保存的页面，请重新拍摄。"
            case .documentNotFound:
                "找不到这份档案，请返回列表后重试。"
            }
        }
    }
}
