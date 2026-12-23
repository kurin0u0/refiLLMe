#if os(macOS)
import CoreServices
import Foundation

/// Reports which files below a folder have changed, a moment after they did.
/// Call `stop` before letting go of it.
final class FolderWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "refillme.folder-watch", qos: .utility)
    private let changed: @Sendable ([String]) -> Void
    private var stream: FSEventStreamRef?

    init(folder: String, delay: TimeInterval = 1, changed: @escaping @Sendable ([String]) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let watch = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            watch.changed(Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? [])
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
        stream = FSEventStreamCreate(
            nil, callback, &context, [folder] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), delay, FSEventStreamCreateFlags(flags)
        )
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    /// No more reports once this returns. Not to be called from a report.
    func stop() {
        queue.sync {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
}
#endif
