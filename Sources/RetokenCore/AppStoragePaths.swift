import Foundation

/// Canonical branding, bundle identity, and storage directory names for Toki,
/// including legacy Retoken names used for automatic one-time data migration.
public enum AppIdentity {
    public static let displayName = "Toki"
    public static let bundleIdentifier = "com.toki.app"
    public static let legacyBundleIdentifier = "com.retoken.app"
    public static let storageDirectoryName = "Toki"
    public static let legacyStorageDirectoryName = "Retoken"
    public static let userAgent = "Toki-macOS"
    public static let rpcClientName = "toki"
}

/// Centralized local Application Support & Caches directory resolution for Toki,
/// with safe, idempotent one-time migration from legacy `Retoken` directories.
public enum AppStoragePaths {
    public static func defaultApplicationSupportBase() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    public static func defaultCachesBase() -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    public static func appSupportDirectory(base: URL? = nil) -> URL {
        (base ?? defaultApplicationSupportBase())
            .appendingPathComponent(AppIdentity.storageDirectoryName, isDirectory: true)
    }

    public static func legacyAppSupportDirectory(base: URL? = nil) -> URL {
        (base ?? defaultApplicationSupportBase())
            .appendingPathComponent(AppIdentity.legacyStorageDirectoryName, isDirectory: true)
    }

    public static func cachesDirectory(base: URL? = nil) -> URL {
        (base ?? defaultCachesBase())
            .appendingPathComponent(AppIdentity.storageDirectoryName, isDirectory: true)
    }

    public static func legacyCachesDirectory(base: URL? = nil) -> URL {
        (base ?? defaultCachesBase())
            .appendingPathComponent(AppIdentity.legacyStorageDirectoryName, isDirectory: true)
    }

    /// Safely copies any missing files from legacy `Retoken/` directories into `Toki/`
    /// (preserving `0600` / `0700` / `0755` permissions and never deleting legacy files).
    /// Idempotent and fast when already migrated or when no legacy directory exists.
    @discardableResult
    public static func migrateLegacyDirectoriesIfNeeded(
        appSupportBase: URL? = nil,
        cachesBase: URL? = nil
    ) -> Int {
        var copiedCount = 0
        copiedCount += copyMissingItems(
            from: legacyAppSupportDirectory(base: appSupportBase),
            to: appSupportDirectory(base: appSupportBase)
        )
        copiedCount += copyMissingItems(
            from: legacyCachesDirectory(base: cachesBase),
            to: cachesDirectory(base: cachesBase)
        )
        return copiedCount
    }

    /// Copies missing files recursively from `sourceDir` into `destDir` without overwriting existing destination files.
    private static func copyMissingItems(from sourceDir: URL, to destDir: URL) -> Int {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceDir.path, isDirectory: &isDir), isDir.boolValue else {
            return 0
        }
        guard let children = try? fm.contentsOfDirectory(
            at: sourceDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ), !children.isEmpty else {
            return 0
        }

        if !fm.fileExists(atPath: destDir.path) {
            try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            if let srcPerms = (try? fm.attributesOfItem(atPath: sourceDir.path))?[.posixPermissions] {
                try? fm.setAttributes([.posixPermissions: srcPerms], ofItemAtPath: destDir.path)
            }
        }

        var copied = 0
        for child in children {
            let name = child.lastPathComponent
            // Skip obsolete legacy JSON index cache; Toki uses compact binary plist `session-index-v3.plist`.
            if name == "session-index-v2.json" { continue }
            let target = destDir.appendingPathComponent(name)
            var childIsDir: ObjCBool = false
            guard fm.fileExists(atPath: child.path, isDirectory: &childIsDir) else { continue }

            if childIsDir.boolValue {
                copied += copyMissingItems(from: child, to: target)
            } else if !fm.fileExists(atPath: target.path) {
                do {
                    try fm.copyItem(at: child, to: target)
                    if let perms = (try? fm.attributesOfItem(atPath: child.path))?[.posixPermissions] {
                        try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: target.path)
                    }
                    copied += 1
                } catch {
                    // Best-effort non-fatal migration
                }
            }
        }
        return copied
    }
}
