import Foundation
import CoreServices

/// Tells us when something changes directly inside one of the watched folders – no matter which program did it.
/// Uses the change log macOS keeps anyway (FSEvents). It goes by path, so it keeps working when a folder is
/// replaced by a new one with the same name, and it also reports files that are still growing (downloads).
final class FolderWatcher {
    private let onChange: (Set<String>) -> Void
    private var stream: FSEventStreamRef?
    private var watched: Set<String> = []
    private let queue = DispatchQueue(label: "MFExplorer.FolderWatcher", qos: .utility)

    /// `onChange` is called on the main thread with the paths (as given to `watch`) that changed.
    init(onChange: @escaping (Set<String>) -> Void) { self.onChange = onChange }

    deinit { stop() }

    private final class Context {
        weak var watcher: FolderWatcher?
        /// Real path (symlinks resolved, as macOS reports it) → paths given by the caller.
        let folders: [String: Set<String>]
        init(watcher: FolderWatcher, folders: [String: Set<String>]) { self.watcher = watcher; self.folders = folders }

        func handle(paths: [String], flags: UnsafePointer<FSEventStreamEventFlags>) {
            var changed = Set<String>()
            for (index, raw) in paths.enumerated() {
                let path = FolderWatcher.normalized(raw)
                if let match = folders[path] { changed.formUnion(match) }
                // Too many changes at once: macOS only says "somewhere below here".
                if flags[index] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    let prefix = path == "/" ? "/" : path + "/"
                    for (folder, given) in folders where folder.hasPrefix(prefix) { changed.formUnion(given) }
                }
            }
            guard !changed.isEmpty else { return }
            DispatchQueue.main.async { [weak watcher] in
                guard let watcher else { return }
                let current = changed.intersection(watcher.watched)
                if !current.isEmpty { watcher.onChange(current) }
            }
        }
    }

    /// Replaces the list of watched folders.
    func watch(_ urls: [URL]) {
        let paths = Set(urls.filter(\.isFileURL).map(\.path))
        guard paths != watched else { return }
        stop()
        watched = paths
        guard !paths.isEmpty else { return }

        var folders: [String: Set<String>] = [:]
        for path in paths { folders[Self.realPath(path), default: []].insert(path) }
        var info = FSEventStreamContext()
        info.info = Unmanaged.passRetained(Context(watcher: self, folders: folders)).toOpaque()
        info.release = { pointer in
            if let pointer { Unmanaged<Context>.fromOpaque(pointer).release() }
        }
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, flags, _ in
            guard let info, let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] else { return }
            Unmanaged<Context>.fromOpaque(info).takeUnretainedValue().handle(paths: paths, flags: flags)
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot
        // At most one message every 0.5 s, the first one right away.
        guard let new = FSEventStreamCreate(nil, callback, &info, Array(folders.keys) as CFArray,
                                            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, UInt32(flags)) else { return }
        FSEventStreamSetDispatchQueue(new, queue)
        FSEventStreamStart(new)
        stream = new
    }

    func stop() {
        watched = []
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return normalized(path) }
        defer { free(resolved) }
        return normalized(String(cString: resolved))
    }

    private static func normalized(_ path: String) -> String {
        var path = path
        let data = "/System/Volumes/Data"
        if path.hasPrefix(data + "/") { path = String(path.dropFirst(data.count)) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
