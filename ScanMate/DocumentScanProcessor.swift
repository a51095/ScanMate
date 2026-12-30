import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

struct ProcessedScan {
    let image: UIImage
    let recognizedText: String
    let category: String
}

enum DocumentScanProcessor {
    static func process(photoData: Data) throws -> ProcessedScan {
        guard let capturedImage = UIImage(data: photoData) else {
            throw ScanError.invalidImage
        }

        let uprightImage = UIGraphicsImageRenderer(size: capturedImage.size).image { _ in
            capturedImage.draw(in: CGRect(origin: .zero, size: capturedImage.size))
        }
        let calibratedImage = try rectifyDocument(in: uprightImage) ?? uprightImage
        let recognizedText = try DocumentExporter.recognizeText(in: calibratedImage)

        return ProcessedScan(
            image: calibratedImage,
            recognizedText: recognizedText,
            category: category(for: recognizedText)
        )
    }

    static func category(for text: String) -> String {
        let normalized = String(
            text.uppercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        )

        if containsAny(normalized, ["居民身份证", "公民身份号码", "中华人民共和国居民身份证"]) {
            return "身份证"
        }
        let propertyFields = [
            "权利人", "坐落", "用途", "面积", "使用期限",
            "共有情况", "不动产单元号", "权利其他状况"
        ]
        let propertyFieldCount = propertyFields.filter(normalized.contains).count
        if containsAny(normalized, ["不动产权证", "房屋所有权证", "房地产权证", "房屋产权证"]) ||
            (propertyFieldCount >= 3 && containsAny(normalized, ["不动产", "房屋", "权利人", "共有情况"])) {
            return "房产证"
        }
        if containsAny(normalized, ["机动车驾驶证", "驾驶证", "准驾车型", "驾驶人"]) {
            return "驾驶证"
        }
        if containsAny(normalized, ["机动车行驶证", "行驶证", "车辆识别代号", "发动机号码"]) {
            return "行驶证"
        }
        if containsAny(normalized, ["往来港澳通行证", "台湾居民来往大陆通行证", "大陆居民往来台湾通行证", "港澳居民来往内地通行证"]) ||
            (normalized.contains("通行证") && containsAny(normalized, ["港澳", "台湾", "大陆居民"])) {
            return "港澳台通行证"
        }
        if containsAny(normalized, ["中华人民共和国护照", "护照", "PASSPORT"]) {
            return "护照"
        }
        if containsAny(normalized, ["社会保障卡", "中华人民共和国社会保障卡", "社保卡"]) {
            return "社保卡"
        }
        if containsAny(normalized, ["公民身份号码", "身份号码"]) ||
            (containsAny(normalized, ["出生", "出生日期"]) &&
                containsAny(normalized, ["住址", "民族"]) &&
                containsAny(normalized, ["姓名", "性别"])) {
            return "身份证"
        }
        return "其他证件"
    }

    private static func rectifyDocument(in image: UIImage) throws -> UIImage? {
        guard let cgImage = image.cgImage else { throw ScanError.invalidImage }
        let handler = VNImageRequestHandler(cgImage: cgImage)
        let documentRequest = VNDetectDocumentSegmentationRequest()
        try handler.perform([documentRequest])

        var candidates = documentRequest.results ?? []
        if candidates.isEmpty {
            let rectangleRequest = VNDetectRectanglesRequest()
            rectangleRequest.maximumObservations = 20
            rectangleRequest.minimumConfidence = 0.35
            rectangleRequest.minimumSize = 0.08
            rectangleRequest.minimumAspectRatio = 0.08
            rectangleRequest.maximumAspectRatio = 1
            rectangleRequest.quadratureTolerance = 45
            try VNImageRequestHandler(cgImage: cgImage).perform([rectangleRequest])
            candidates = rectangleRequest.results ?? []
        }

        let validCandidates = candidates.filter { rectangle in
            let area = quadrilateralArea(rectangle)
            let boundsArea = Double(rectangle.boundingBox.width * rectangle.boundingBox.height)
            let rectangularity = boundsArea > 0 ? area / boundsArea : 0
            return area >= 0.06 && area < 0.94 && rectangularity >= 0.55
        }
        guard let rectangle = validCandidates.max(by: {
            quadrilateralArea($0) * Double($0.confidence) <
            quadrilateralArea($1) * Double($1.confidence)
        }) else {
            return nil
        }

        let extent = CIImage(cgImage: cgImage).extent
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage: cgImage)
        filter.topLeft = vector(for: rectangle.topLeft, extent: extent)
        filter.topRight = vector(for: rectangle.topRight, extent: extent)
        filter.bottomRight = vector(for: rectangle.bottomRight, extent: extent)
        filter.bottomLeft = vector(for: rectangle.bottomLeft, extent: extent)

        guard let output = filter.outputImage else { throw ScanError.calibrationFailed }
        let translated = output.transformed(
            by: CGAffineTransform(translationX: -output.extent.minX, y: -output.extent.minY)
        )
        guard let correctedImage = CIContext().createCGImage(translated, from: translated.extent) else {
            throw ScanError.calibrationFailed
        }
        return UIImage(cgImage: correctedImage)
    }

    private static func vector(for point: CGPoint, extent: CGRect) -> CGPoint {
        CGPoint(
            x: extent.minX + point.x * extent.width,
            y: extent.minY + point.y * extent.height
        )
    }

    private static func quadrilateralArea(_ rectangle: VNRectangleObservation) -> Double {
        let points = [rectangle.topLeft, rectangle.topRight, rectangle.bottomRight, rectangle.bottomLeft]
        let twiceArea = points.indices.reduce(0.0) { total, index in
            let current = points[index]
            let next = points[(index + 1) % points.count]
            return total + Double(current.x * next.y - next.x * current.y)
        }
        return abs(twiceArea) / 2
    }

    private static func containsAny(_ text: String, _ candidates: [String]) -> Bool {
        candidates.contains(where: text.contains)
    }

    private enum ScanError: LocalizedError {
        case invalidImage
        case calibrationFailed

        var errorDescription: String? {
            switch self {
            case .invalidImage:
                "无法读取相机照片，请重试。"
            case .calibrationFailed:
                "页面校正失败，请调整拍摄角度后重试。"
            }
        }
    }
}
