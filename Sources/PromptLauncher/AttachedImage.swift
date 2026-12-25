import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A picture that goes along with a question, ready to be sent.
struct AttachedImage: Identifiable, Equatable {
    let id = UUID()
    let data: Data
    let mimeType: String
    let thumbnail: NSImage

    /// Enough for small print on a whole display; more only makes the request slower.
    static let maxPixels = 3072
    /// A PNG larger than this (a photo, not a window) is sent as a JPEG.
    private static let maxPNGSize = 3_000_000

    /// Nil when `source` is not a picture.
    init?(_ source: Data) {
        guard let imageSource = CGImageSourceCreateWithData(source as CFData, nil),
              let image = Self.scaled(imageSource, to: Self.maxPixels),
              let small = Self.scaled(imageSource, to: 320),
              let png = Self.encode(image, as: .png) else { return nil }
        if png.count > Self.maxPNGSize, let jpeg = Self.encode(image, as: .jpeg) {
            data = jpeg
            mimeType = "image/jpeg"
        } else {
            data = png
            mimeType = "image/png"
        }
        thumbnail = NSImage(cgImage: small, size: .zero)
    }

    static func == (a: AttachedImage, b: AttachedImage) -> Bool { a.id == b.id }

    /// The picture on the clipboard, unless there is text to paste as well.
    static func onPasteboard(_ pasteboard: NSPasteboard) -> AttachedImage? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL]
        if let file = files?.first { return (try? Data(contentsOf: file)).flatMap(AttachedImage.init) }
        guard pasteboard.string(forType: .string) == nil else { return nil }
        return (pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)).flatMap(AttachedImage.init)
    }

    private static func scaled(_ source: CGImageSource, to pixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
