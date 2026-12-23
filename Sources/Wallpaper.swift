import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Background picture handling. Pictures are converted to JPEG (max 3840 px) in Application Support/wallpaper.
enum Wallpaper {
    static var pictureFile: URL { Paths.wallpaperDir.appendingPathComponent("picture.jpg") }

    static func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Converts any picture macOS can read (HEIC, PNG, JPEG, dynamic wallpapers...) to a JPEG.
    static func convert(_ src: URL, to dst: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(src as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return false }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3840,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(source, index, opts as CFDictionary) else { return false }
        let tmp = dst.appendingPathExtension("tmp")
        guard let out = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, img, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { try? FileManager.default.removeItem(at: tmp); return false }
        try? FileManager.default.removeItem(at: dst)
        do { try FileManager.default.moveItem(at: tmp, to: dst) } catch { return false }
        return true
    }

    static func importPicture(_ src: URL) -> Bool { convert(src, to: pictureFile) }

    /// Result of looking at the desktop picture of a screen.
    enum DesktopResult { case ok(URL), unavailable(String) }

    /// Converts the screen's desktop picture (only when it changed). Aerial and video wallpapers have no still picture.
    static func desktop(for screen: NSScreen) -> DesktopResult {
        guard let src = NSWorkspace.shared.desktopImageURL(for: screen) else {
            return .unavailable("macOS didn't say which desktop picture is in use.")
        }
        var isDir: ObjCBool = false
        let ext = src.pathExtension.lowercased()
        if !FileManager.default.fileExists(atPath: src.path, isDirectory: &isDir) || isDir.boolValue || ext == "madesktop" || ext == "mov" {
            return .unavailable("Your desktop wallpaper is a moving (aerial) or dynamic one without a still picture.")
        }
        let id = displayID(screen)
        let dst = Paths.wallpaperDir.appendingPathComponent("desktop-\(id).jpg")
        let stampFile = Paths.wallpaperDir.appendingPathComponent("desktop-\(id).source")
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: src.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let stamp = "\(src.path)|\(mtime)"
        if FileManager.default.fileExists(atPath: dst.path), (try? String(contentsOf: stampFile, encoding: .utf8)) == stamp {
            return .ok(dst)
        }
        guard convert(src, to: dst) else {
            return .unavailable("Couldn't read the desktop picture \(src.lastPathComponent).")
        }
        try? stamp.write(to: stampFile, atomically: true, encoding: .utf8)
        wlog("desktop picture for display \(id): \(src.lastPathComponent)")
        return .ok(dst)
    }

    /// Path for the page (relative to wall://app/), with a version so a change is picked up. nil = plain background.
    static func pagePath(for screen: NSScreen, settings s: AppSettings) -> String? {
        let file: URL
        switch s.background {
        case .none: return nil
        case .picture:
            guard FileManager.default.fileExists(atPath: pictureFile.path) else { return nil }
            file = pictureFile
        case .desktop:
            guard case .ok(let u) = desktop(for: screen) else { return nil }
            file = u
        }
        let v = Int(((try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        return "wallpaper/\(file.lastPathComponent)?v=\(v)"
    }

    /// One-line status for Settings.
    static func status(_ s: AppSettings, screen: NSScreen?) -> String {
        switch s.background {
        case .none: return "Plain dark background."
        case .picture:
            return FileManager.default.fileExists(atPath: pictureFile.path)
                ? "Using \(s.pictureName.isEmpty ? "your picture" : s.pictureName)." : "No picture chosen yet."
        case .desktop:
            guard let screen else { return "" }
            switch desktop(for: screen) {
            case .ok: return "Matches the desktop picture on \(screen.localizedName). Changes are picked up automatically."
            case .unavailable(let why): return why + " Showing a plain background; choose a picture instead if you like."
            }
        }
    }
}
