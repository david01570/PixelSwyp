import Foundation
import UIKit

/// Stockage de l'image de fond personnalisée du clavier dans le conteneur App Group.
public enum BackgroundImageStore {
    private static let filename = "keyboard_bg.jpg"

    public static var fileURL: URL? {
        AppGroup.containerURL?.appendingPathComponent(filename)
    }

    public static func save(_ image: UIImage, compressionQuality: CGFloat = 0.78) -> Bool {
        guard let url = fileURL else { return false }
        // Limite raisonnable pour ne jamais alourdir la mémoire de l'extension clavier.
        let resized = resizeIfNeeded(image, maxDimension: 1200)
        guard let data = resized.jpegData(compressionQuality: compressionQuality) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public static func load() -> UIImage? {
        guard let url = fileURL, FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return UIImage(data: data)
    }

    public static func remove() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public static var exists: Bool {
        guard let url = fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let ratio = maxDimension / longest
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
