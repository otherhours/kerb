import Darwin
import Foundation

/// Reads and writes macOS's native Spotlight screenshot flag (`kMDItemIsScreenCapture`)
/// directly via extended attributes so checking thousands of files in `~/Downloads` stays fast
/// and avoids Spotlight IPC overhead.
public enum ScreenshotMetadata {
    public static let extendedAttributeName = "com.apple.metadata:kMDItemIsScreenCapture"

    public static func isScreenCapture(url: URL) -> Bool {
        let path = url.path
        let size = getxattr(path, extendedAttributeName, nil, 0, 0, 0)
        guard size > 0, size <= 4096 else { return false }

        var buffer = [UInt8](repeating: 0, count: size)
        let bytesRead = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return getxattr(path, extendedAttributeName, base, rawBuffer.count, 0, 0)
        }
        guard bytesRead == size else { return false }

        return parsePlistBoolean(Data(buffer))
    }

    public static func parsePlistBoolean(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
            return false
        }
        // Only accept true plist booleans (avoid treating integer 1 as true via NSNumber bridging).
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return false
        }
        return number.boolValue
    }

    public static func setScreenCapture(_ flag: Bool, on url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: flag, format: .binary, options: 0)
        let result = data.withUnsafeBytes { rawBuffer -> Int32 in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return setxattr(url.path, extendedAttributeName, base, rawBuffer.count, 0, 0)
        }
        guard result == 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "Failed to write screenshot metadata on \(url.lastPathComponent)"]
            )
        }
    }
}
