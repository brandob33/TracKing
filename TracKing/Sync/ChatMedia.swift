import Foundation
import SwiftUI
import UIKit
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers
import FirebaseCore
import FirebaseStorage

/// Which plan features a team has. Photos and videos in chat will be a premium feature; until
/// subscriptions exist (and during the beta) every team has them. Check here, so turning the
/// gate on later is one change.
enum TeamFeatures {
    static var chatMedia: Bool { true }
}

/// A photo or video on a chat message. The file lives in Firebase Storage at `path`, under
/// `teams/{team}/chats/{chat}/{sender}/`; a video also has a still frame at `thumbPath`. In
/// demo mode, the paths are files on this phone instead.
struct ChatMedia: Hashable {
    enum Kind: String {
        case image, video
    }

    var kind: Kind
    var path: String
    var thumbPath: String?
    var width: Int
    var height: Int
    /// A video's length in seconds.
    var duration: Double?

    var aspectRatio: CGFloat {
        width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : 1
    }

    /// What a message with only this attachment says in previews and notifications.
    var summary: String { kind == .image ? "Photo" : "Video" }

    init(kind: Kind, path: String, thumbPath: String? = nil, width: Int, height: Int, duration: Double? = nil) {
        self.kind = kind
        self.path = path
        self.thumbPath = thumbPath
        self.width = width
        self.height = height
        self.duration = duration
    }

    init?(data: [String: Any]?) {
        guard let data, let kind = (data["kind"] as? String).flatMap(Kind.init), let path = data["path"] as? String else { return nil }
        self.kind = kind
        self.path = path
        thumbPath = data["thumbPath"] as? String
        width = data["width"] as? Int ?? 0
        height = data["height"] as? Int ?? 0
        duration = data["duration"] as? Double
    }

    var fields: [String: Any] {
        var fields: [String: Any] = ["kind": kind.rawValue, "path": path, "width": width, "height": height]
        if let thumbPath { fields["thumbPath"] = thumbPath }
        if let duration { fields["duration"] = duration }
        return fields
    }
}

/// A photo or video picked to send, already shrunk for chat.
struct ChatAttachment {
    enum Content {
        case image(Data)
        case video(URL, thumbnail: Data, duration: Double)
    }

    var content: Content
    var width: Int
    var height: Int

    /// Longest video that can be sent, in seconds.
    static let maxVideoSeconds: Double = 60
    /// Photos are resized so their longest side is at most this many pixels.
    private static let maxImageSide: CGFloat = 1600

    enum PrepareError: LocalizedError {
        case unreadable, tooLong

        var errorDescription: String? {
            switch self {
            case .unreadable: "Couldn't open that photo or video."
            case .tooLong: "Videos can be up to \(Int(ChatAttachment.maxVideoSeconds)) seconds. Trim it in Photos and try again."
            }
        }
    }

    /// A photo, resized and saved as JPEG.
    static func image(from data: Data) throws -> ChatAttachment {
        guard let image = UIImage(data: data) else { throw PrepareError.unreadable }
        let resized = resize(image, maxSide: maxImageSide)
        guard let jpeg = resized.jpegData(compressionQuality: 0.75) else { throw PrepareError.unreadable }
        return ChatAttachment(content: .image(jpeg), width: Int(resized.size.width * resized.scale), height: Int(resized.size.height * resized.scale))
    }

    /// A video, re-encoded to a phone-sized MP4, with a still frame for its bubble.
    static func video(from url: URL) async throws -> ChatAttachment {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration <= maxVideoSeconds + 0.5 else { throw PrepareError.tooLong }

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
            throw PrepareError.unreadable
        }
        let output = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        try await export.export(to: output, as: .mp4)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 800)
        let (frame, _) = try await generator.image(at: .zero)
        let thumbnail = UIImage(cgImage: frame)
        guard let thumbData = thumbnail.jpegData(compressionQuality: 0.7) else { throw PrepareError.unreadable }
        return ChatAttachment(
            content: .video(output, thumbnail: thumbData, duration: duration),
            width: frame.width,
            height: frame.height
        )
    }

    private static func resize(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// A video from the photo picker, copied somewhere the app can read it.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Uploads attachments and finds their download links.
@MainActor
enum ChatMediaStorage {
    /// Uploads an attachment for a message in this chat and describes it for the message.
    static func upload(_ attachment: ChatAttachment, teamID: String, chatID: String, uid: String) async throws -> ChatMedia {
        let folder = "teams/\(teamID)/chats/\(chatID)/\(uid)"
        let name = UUID().uuidString
        let storage = Storage.storage().reference()
        switch attachment.content {
        case .image(let data):
            let path = "\(folder)/\(name).jpg"
            _ = try await storage.child(path).putDataAsync(data, metadata: metadata("image/jpeg"))
            return ChatMedia(kind: .image, path: path, width: attachment.width, height: attachment.height)
        case .video(let url, let thumbnail, let duration):
            let path = "\(folder)/\(name).mp4"
            let thumbPath = "\(folder)/\(name)-thumb.jpg"
            _ = try await storage.child(thumbPath).putDataAsync(thumbnail, metadata: metadata("image/jpeg"))
            _ = try await storage.child(path).putFileAsync(from: url, metadata: metadata("video/mp4"))
            try? FileManager.default.removeItem(at: url)
            return ChatMedia(kind: .video, path: path, thumbPath: thumbPath, width: attachment.width, height: attachment.height, duration: duration)
        }
    }

    /// Demo mode keeps attachments on this phone instead.
    static func saveLocally(_ attachment: ChatAttachment) throws -> ChatMedia {
        let folder = FileManager.default.temporaryDirectory
        switch attachment.content {
        case .image(let data):
            let url = folder.appending(path: "\(UUID().uuidString).jpg")
            try data.write(to: url)
            return ChatMedia(kind: .image, path: url.absoluteString, width: attachment.width, height: attachment.height)
        case .video(let url, let thumbnail, let duration):
            let thumbURL = folder.appending(path: "\(UUID().uuidString).jpg")
            try thumbnail.write(to: thumbURL)
            return ChatMedia(kind: .video, path: url.absoluteString, thumbPath: thumbURL.absoluteString, width: attachment.width, height: attachment.height, duration: duration)
        }
    }

    private static var urls: [String: URL] = [:]

    /// The link to download a file, checked against the Storage rules once and then remembered.
    static func url(for path: String) async -> URL? {
        if path.hasPrefix("file:") { return URL(string: path) }
        if let cached = urls[path] { return cached }
        guard FirebaseApp.app() != nil, let url = try? await Storage.storage().reference(withPath: path).downloadURL() else { return nil }
        urls[path] = url
        return url
    }

    private static func metadata(_ contentType: String) -> StorageMetadata {
        let metadata = StorageMetadata()
        metadata.contentType = contentType
        return metadata
    }
}
