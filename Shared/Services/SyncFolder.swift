import Foundation

// Each device replaces only its own file. The chosen folder and its bookmark stay local.
struct SyncFolder: Codable, Equatable {
    let name: String
    private let bookmark: Data

    init(selected url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        name = url.lastPathComponent
        bookmark = try url.bookmarkData(
            options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    struct Exchange {
        var workspace: Workspace
        var changed = false
        var wrote = false
        var waitingForDrive = false
        var refreshedFolder: SyncFolder?
    }

    @concurrent
    func exchange(_ local: Workspace) async throws -> Exchange {
        var stale = false
        let directory = try URL(
            resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        guard let writer = local.syncIndex?.writer else { throw CancellationError() }
        let own = directory.appending(path: "Longterm-\(writer.uuidString).json")
        let files = try coordinated(directory) { url in
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
        var result = Exchange(workspace: local)
        if stale || directory.lastPathComponent != name {
            result.refreshedFolder = try SyncFolder(selected: directory)
        }
        var snapshots: [SyncSnapshot] = []
        var previous: SyncSnapshot?
        for file in files where Self.isReplica(file) {
            try Task.checkCancellation()
            let info = try file.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isRegularFileKey, .ubiquitousItemDownloadingStatusKey,
                .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemIsUploadedKey,
                .ubiquitousItemUploadingErrorKey, .ubiquitousItemDownloadingErrorKey,
            ])
            guard info.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            if info.ubiquitousItemHasUnresolvedConflicts == true {
                throw AppError(localized("iCloud 中的同步文件存在冲突，请先在“文件”或访达中处理。"))
            }
            if let error = info.ubiquitousItemUploadingError ?? info.ubiquitousItemDownloadingError {
                throw error
            }
            if info.ubiquitousItemDownloadingStatus == .notDownloaded {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
                result.waitingForDrive = true
                return result
            }
            if info.ubiquitousItemIsUploaded == false { result.waitingForDrive = true }
            guard info.isRegularFile == true else { throw CocoaError(.fileReadCorruptFile) }
            let snapshot = try coordinated(file) { url in
                try JSONDecoder().decode(SyncSnapshot.self, from: Data(contentsOf: url))
            }
            snapshots.append(snapshot)
            if file.lastPathComponent == own.lastPathComponent { previous = snapshot }
        }
        result.changed = try result.workspace.merge(snapshots)
        guard let index = result.workspace.syncIndex else { throw CancellationError() }
        if let previous, previous.changes.count == index.revisions.count,
            previous.changes.allSatisfy({ index.revisions[$0.item.key] == $0.revision })
        {
            return result
        }

        let data = try JSONEncoder().encode(result.workspace.syncSnapshot())
        try Task.checkCancellation()
        try coordinated(own, write: true) { url in
            try data.write(to: url, options: .atomic)
        }
        result.wrote = true
        if FileManager.default.isUbiquitousItem(at: own) { result.waitingForDrive = true }
        return result
    }

    private static func isReplica(_ file: URL) -> Bool {
        let name = file.deletingPathExtension().lastPathComponent
        guard file.pathExtension == "json", name.hasPrefix("Longterm-") else { return false }
        return UUID(uuidString: String(name.dropFirst("Longterm-".count))) != nil
    }

    private func coordinated<T>(_ url: URL, write: Bool = false, _ body: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<T, Error>?
        if write {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { location in
                result = Result { try body(location) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { location in
                result = Result { try body(location) }
            }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
