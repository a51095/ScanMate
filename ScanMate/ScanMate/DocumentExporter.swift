import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import PDFKit
import UIKit
import Vision

enum DocumentExporter {
    static func makePDF(document: ScannedDocument, imageURLs: [URL]) throws -> URL {
        let pdf = PDFDocument()
        for (index, url) in imageURLs.enumerated() {
            guard let image = UIImage(contentsOfFile: url.path),
                  let page = PDFPage(image: image) else {
                throw ExportError.unreadableImage
            }
            pdf.insert(page, at: index)
        }
        guard let data = pdf.dataRepresentation() else {
            throw ExportError.creationFailed
        }
        let destination = exportURL(for: document, fileExtension: "pdf")
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        return destination
    }

    static func makeWordCompatibleRTF(document: ScannedDocument, imageURLs: [URL]) throws -> URL {
        var content = "{\\rtf1\\ansi\\deff0\\uc1{\\fonttbl{\\f0\\fswiss Arial;}}\\f0\\fs24 "
        content += escapeRTF(document.title) + "\\par\\par "
        let date = DateFormatter.localizedString(from: document.createdAt, dateStyle: .medium, timeStyle: .short)
        content += escapeRTF("扫描时间：\(date)") + "\\par\\par "

        for (index, url) in imageURLs.enumerated() {
            guard let image = UIImage(contentsOfFile: url.path),
                  let jpeg = image.jpegData(compressionQuality: 0.82) else {
                throw ExportError.unreadableImage
            }

            content += escapeRTF("扫描图像") + "\\par "
            content += rtfImage(jpeg, width: image.size.width, height: image.size.height)
            content += "\\par\\par "

            let recognizedText = try recognizeText(in: image)
            content += escapeRTF("识别文字（可编辑）") + "\\par "
            content += recognizedText.isEmpty ? "（未识别到文字）" : escapeRTF(recognizedText)
            content += index == imageURLs.count - 1 ? "\\par\\par " : "\\par\\par\\page "
        }
        content += "}"

        guard let data = content.data(using: .ascii) else {
            throw ExportError.creationFailed
        }
        let destination = exportURL(for: document, fileExtension: "rtf")
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        return destination
    }

    static func recognizeText(in image: UIImage) throws -> String {
        guard let cgImage = image.cgImage else { throw ExportError.creationFailed }
        let recognitionImage = prepareForRecognition(cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.customWords = [
            "中华人民共和国居民身份证",
            "不动产权证书",
            "中华人民共和国机动车驾驶证",
            "中华人民共和国机动车行驶证",
            "往来港澳通行证",
            "社会保障卡"
        ]
        request.minimumTextHeight = 0.004
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: recognitionImage).perform([request])

        return (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private static func prepareForRecognition(_ image: CGImage) -> CGImage {
        let input = CIImage(cgImage: image)
        let controls = CIFilter.colorControls()
        controls.inputImage = input
        controls.saturation = 0
        controls.contrast = 1.15
        controls.brightness = 0.01

        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = controls.outputImage
        sharpen.radius = 1.1
        sharpen.intensity = 0.35
        guard let output = sharpen.outputImage,
              let enhanced = CIContext().createCGImage(output, from: output.extent) else {
            return image
        }
        return enhanced
    }

    private static func rtfImage(_ data: Data, width: CGFloat, height: CGFloat) -> String {
        let maxWidth: CGFloat = 430
        let scale = min(maxWidth / max(width, 1), 1)
        let widthPoints = Int(width * scale * 15)
        let heightPoints = Int(height * scale * 15)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return "{\\pict\\jpegblip\\picw\(Int(width))\\pich\(Int(height))\\picwgoal\(widthPoints)\\pichgoal\(heightPoints)\n\(hex)}"
    }

    private static func escapeRTF(_ text: String) -> String {
        text.utf16.map { value -> String in
            switch value {
            case 0x5C: return "\\\\"
            case 0x7B: return "\\{"
            case 0x7D: return "\\}"
            case 0x0A: return "\\line "
            case 0x20...0x7E: return String(UnicodeScalar(value)!)
            default:
                let signedValue = value > 0x7FFF ? Int(value) - 0x10000 : Int(value)
                return "\\u\(signedValue)?"
            }
        }.joined()
    }

    private static func exportURL(for document: ScannedDocument, fileExtension: String) -> URL {
        let safeTitle = document.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let fileName = "\(safeTitle)-\(document.id.uuidString.prefix(8)).\(fileExtension)"
        return LocalDocumentPaths.directoryURL.appendingPathComponent(fileName)
    }

    private enum ExportError: LocalizedError {
        case unreadableImage
        case creationFailed

        var errorDescription: String? {
            switch self {
            case .unreadableImage:
                return "无法读取扫描图片，请重新扫描后再试。"
            case .creationFailed:
                return "文件生成失败，请重试。"
            }
        }
    }
}
