import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct SavedScreenshot: Sendable, Equatable {
    public let url: URL
    public let fileName: String

    public init(url: URL) {
        self.url = url
        self.fileName = url.lastPathComponent
    }
}

public enum ImageSaveError: LocalizedError, Sendable {
    case directoryCreationFailed(String)
    case encodingFailed
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .directoryCreationFailed(let detail):
            return L10n.format(.errorSaveDirCreationFailed, detail)
        case .encodingFailed:
            return L10n.string(.errorImageEncodingFailed)
        case .writeFailed(let detail):
            return L10n.format(.errorImageWriteFailed, detail)
        }
    }
}

/// 异步截图落盘服务：脱离主线程编码（ImageIO 保留透明通道），自动建目录并处理同秒命名冲突。
public struct ImageFileSaver: Sendable {
    public init() {}

    public func save(
        image: CGImage,
        settings: AutoSaveSettings,
        date: Date = Date()
    ) async throws -> SavedScreenshot {
        let directoryURL = settings.resolvedDirectoryURL
        let format = settings.format
        let quality = settings.jpegQuality
        let prefix = settings.fileNamePrefix

        return try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            if !fm.fileExists(atPath: directoryURL.path) {
                do {
                    try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                } catch {
                    throw ImageSaveError.directoryCreationFailed(error.localizedDescription)
                }
            }

            let targetURL = Self.nextAvailableURL(
                in: directoryURL,
                prefix: prefix,
                format: format,
                date: date,
                fileManager: fm
            )

            let encoded = try Self.encode(image: image, format: format, jpegQuality: quality)
            do {
                try encoded.write(to: targetURL, options: .atomic)
            } catch {
                throw ImageSaveError.writeFailed(error.localizedDescription)
            }
            return SavedScreenshot(url: targetURL)
        }.value
    }

    public static func nextAvailableURL(
        in directory: URL,
        prefix: String,
        format: ImageExportFormat,
        date: Date,
        fileManager: FileManager = .default
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = formatter.string(from: date)
        let safePrefix = sanitizeFilePrefix(prefix)
        let ext = format.fileExtension

        let baseName = "\(safePrefix)_\(timestamp)"
        var candidate = directory.appendingPathComponent("\(baseName).\(ext)")
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName)_\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    private static func sanitizeFilePrefix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "Tei" : cleaned
    }

    private static func encode(
        image: CGImage,
        format: ImageExportFormat,
        jpegQuality: Double
    ) throws -> Data {
        let utType: UTType = (format == .jpeg) ? .jpeg : .png
        let buffer = NSMutableData()

        guard let destination = CGImageDestinationCreateWithData(
            buffer,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageSaveError.encodingFailed
        }

        var options: [CFString: Any] = [:]
        if format == .jpeg {
            options[kCGImageDestinationLossyCompressionQuality] = min(max(jpegQuality, 0.1), 1.0)
        }

        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageSaveError.encodingFailed
        }
        return buffer as Data
    }
}
