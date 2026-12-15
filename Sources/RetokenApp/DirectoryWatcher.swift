import CoreServices
import Foundation

/// Lightweight macOS `FSEvents` directory watcher with trailing debounce.
/// Monitors local AI session directories so new turns sync within ~1.5s without aggressive polling.
@MainActor
final class DirectoryWatcher {
    private final class StreamBox: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.toki.fsevents", qos: .utility)
        let debounceSeconds: TimeInterval
        let onChange: @Sendable () -> Void
        private var stream: FSEventStreamRef?
        private var pendingWorkItem: DispatchWorkItem?
        private var isStopped = false

        init(debounceSeconds: TimeInterval, onChange: @escaping @Sendable () -> Void) {
            self.debounceSeconds = debounceSeconds
            self.onChange = onChange
        }

        func attachAndStart(_ stream: FSEventStreamRef) -> Bool {
            FSEventStreamSetDispatchQueue(stream, queue)
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                return false
            }
            queue.sync {
                self.stream = stream
                self.isStopped = false
            }
            return true
        }

        func scheduleDebouncedCallback() {
            // Always invoked on `queue` by FSEvents.
            guard !isStopped else { return }
            pendingWorkItem?.cancel()
            let callback = onChange
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isStopped else { return }
                callback()
            }
            pendingWorkItem = item
            queue.asyncAfter(deadline: .now() + debounceSeconds, execute: item)
        }

        func stop() {
            // Serialize teardown onto `queue` so no in-flight FSEvents callback can touch freed state.
            queue.async {
                guard !self.isStopped else { return }
                self.isStopped = true
                self.pendingWorkItem?.cancel()
                self.pendingWorkItem = nil
                if let stream = self.stream {
                    self.stream = nil
                    FSEventStreamStop(stream)
                    FSEventStreamInvalidate(stream)
                    FSEventStreamRelease(stream)
                }
            }
        }
    }

    private var activeBox: StreamBox?
    private var watchedPaths: [String] = []

    func updateWatchedDirectories(
        _ rawPaths: [String],
        debounceSeconds: TimeInterval = 1.5,
        onChange: @escaping @MainActor () -> Void
    ) {
        let fm = FileManager.default
        let normalized = Array(Set(rawPaths.compactMap { raw -> String? in
            let expanded = (raw as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else { return nil }
            return expanded
        })).sorted()

        guard normalized != watchedPaths else { return }
        stop()
        guard !normalized.isEmpty else { return }

        let box = StreamBox(debounceSeconds: debounceSeconds) {
            Task { @MainActor in
                onChange()
            }
        }

        let retainedInfo = Unmanaged.passRetained(box).toOpaque()
        var context = FSEventStreamContext(
            version: 0,
            info: retainedInfo,
            retain: nil,
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<StreamBox>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let info = clientCallBackInfo else { return }
            let box = Unmanaged<StreamBox>.fromOpaque(info).takeUnretainedValue()
            box.scheduleDebouncedCallback()
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        if let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            normalized as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.8,
            flags
        ) {
            if box.attachAndStart(stream) {
                activeBox = box
                watchedPaths = normalized
            }
        } else {
            Unmanaged<StreamBox>.fromOpaque(retainedInfo).release()
        }
    }

    func stop() {
        activeBox?.stop()
        activeBox = nil
        watchedPaths = []
    }

    deinit {
        activeBox?.stop()
    }
}
