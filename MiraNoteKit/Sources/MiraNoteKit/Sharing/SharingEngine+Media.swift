import Foundation

/// Files come down lazily (design.md 5.1): snapshots for the cards first,
/// a page's files when it is opened, the rest only on Wi-Fi. URLs come
/// from `assets/urls` and last an hour, so they are asked for just before
/// use and never kept.
extension SharingEngine {
    /// Asset ids per `assets/urls` call, at most.
    static let urlBatch = 100

    /// Every page's snapshot this phone does not have yet.
    public func downloadSnapshots() async {
        for collection in library.collections {
            await download(collection.pages.compactMap(\.snapshotFileName), in: collection.id)
        }
    }

    /// Every page's files, on an unmetered network only.
    public func downloadRest() async {
        guard unmetered() else { return }
        for collection in library.collections {
            await download(collection.pages.flatMap(\.doc.fileNames), in: collection.id)
        }
    }

    /// A page opened in the reader: its version is seen, and its files
    /// come down now on any network.
    public func open(_ pageID: UUID, in collectionID: UUID) async {
        guard let page = library.collection(collectionID)?.pages.first(where: { $0.id == pageID }) else { return }
        if page.lastSeenVersion < page.version {
            updatePage(pageID, in: collectionID) { $0.lastSeenVersion = $0.version }
        }
        await download(Self.files(page), in: collectionID)
    }

    /// Fetches the named files (`<asset_id>.<ext>`) that are not in
    /// `Shared/media` yet. One that fails waits for the next pull or open.
    func download(_ fileNames: [String], in collectionID: UUID) async {
        guard accountID() != nil else { return }
        var wanted: [UUID: String] = [:]
        for name in Set(fileNames) where !store.hasMedia(name) && !downloading.contains(name) {
            guard let id = UUID(uuidString: String(name.prefix(36))) else { continue }
            wanted[id] = name
        }
        let started = generation
        let ids = wanted.keys.sorted { $0.uuidString < $1.uuidString }
        for start in stride(from: 0, to: ids.count, by: Self.urlBatch) {
            let batch = Array(ids[start..<min(start + Self.urlBatch, ids.count)])
            let names = batch.compactMap { wanted[$0] }
            downloading.formUnion(names)
            defer { downloading.subtract(names) }
            let urls: AssetURLs
            do {
                urls = try await api.assetURLs(batch, in: collectionID)
            } catch {
                if generation == started, case .refused(403, .notMember, _) = SharingError(error) {
                    drop(collectionID, why: .removed)
                }
                return
            }
            for id in batch {
                guard let url = urls.urls[id], let name = wanted[id],
                      let data = try? await api.download(url) else { continue }
                // Wiped or dropped meanwhile: the file is not wanted.
                guard generation == started, library.collection(collectionID) != nil else { return }
                try? store.saveMedia(data, fileName: name)
            }
        }
    }
}
