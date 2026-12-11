import Foundation
import Combine
import Supabase

/// Session-level cache for the "Get Inspired" gallery — avoids hitting
/// Supabase every time the sheet is opened. The list is fetched at app launch
/// and whenever the app comes to the foreground after `cacheTTL` (6 hours), and
/// on pull-to-refresh; otherwise the cached list is reused. The list itself is
/// in-memory only (resets on relaunch); the images are cached on disk. A failed
/// refresh (offline) keeps the list already on screen.
@MainActor
final class InspireGalleryStore: ObservableObject {
    static let shared = InspireGalleryStore()
    private init() {
        // Show the last saved first page right away (no spinner after a relaunch); the
        // refetch below then adds new cards and drops removed ones. lastFetchedAt stays nil,
        // so the saved list never counts as fresh.
        if let data = try? Data(contentsOf: Self.listFile),
           let saved = try? JSONDecoder().decode([InspireCard].self, from: data) {
            cards = saved
        }
    }

    /// The first page of the list, saved in Caches (iOS may clear it, which only means one
    /// spinner on the next launch).
    private static let listFile: URL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("InspireGalleryList.json")

    private func saveList() {
        guard let data = try? JSONEncoder().encode(Array(cards.prefix(pageSize))) else { return }
        try? data.write(to: Self.listFile, options: .atomic)
    }

    @Published private(set) var cards: [InspireCard] = []
    @Published private(set) var isLoadingInitial = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasMorePages = true

    private var currentPage = 0
    private var lastFetchedAt: Date?
    private let pageSize = 20
    private let cacheTTL: TimeInterval = 6 * 60 * 60

    private var isCacheFresh: Bool {
        guard let lastFetchedAt else { return false }
        return Date().timeIntervalSince(lastFetchedAt) < cacheTTL
    }

    /// Called when the gallery opens. Reuses the cache instantly if it's
    /// still fresh; otherwise refetches from page 1 and replaces it.
    func loadInitial(forceRefresh: Bool = false) async {
        if !forceRefresh, isCacheFresh, !cards.isEmpty { return }
        // A launch fetch and the gallery opening can overlap; one is enough.
        if isLoadingInitial { return }

        isLoadingInitial = true
        defer { isLoadingInitial = false }

        // nil = the request failed (offline etc.): keep the list we have and
        // don't mark it fresh, so the next trigger tries again.
        guard let firstPage = await fetchPage(0) else { return }
        currentPage = 0
        hasMorePages = firstPage.count == pageSize
        cards = firstPage
        lastFetchedAt = Date()
        saveList()
        syncImageCache(firstPage: firstPage)
    }

    /// Keeps the on-disk image cache in step with the table: deletes files for
    /// cards no longer listed and downloads any missing grid thumbnails. Runs
    /// in the background whenever the list is refetched from the server.
    private func syncImageCache(firstPage: [InspireCard]) {
        Task.detached(priority: .utility) {
            struct IDRow: Decodable { let card_id: UUID }
            guard let rows: [IDRow] = try? await supabase
                .from("marketing_cards")
                .select("card_id")
                .eq("in_inspire", value: true)
                .range(from: 0, to: 4999)
                .execute()
                .value else { return }
            let ids = rows.map(\.card_id)
            await InspireImageCache.shared.prune(keeping: Set(ids))
            // Newest 20 first: their thumbnails, then their finished postcard and
            // original photo (so opening one is instant), then every other card's
            // thumbnail. Beyond the first 20, postcards load when opened.
            await InspireImageCache.shared.prefetchThumbnails(ids: firstPage.map(\.card_id))
            await InspireImageCache.shared.prefetchDeckImages(cards: firstPage)
            await InspireImageCache.shared.prefetchThumbnails(ids: ids)
        }
    }

    /// Standard infinite-scroll trigger — call from the last few grid items'
    /// `.task`/`.onAppear`.
    func loadMoreIfNeeded(currentItem: InspireCard) async {
        guard hasMorePages, !isLoadingMore else { return }
        guard let index = cards.firstIndex(where: { $0.id == currentItem.id }),
              index >= cards.count - 4 else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        currentPage += 1
        guard let nextPage = await fetchPage(currentPage) else {
            currentPage -= 1   // request failed: try this page again next time
            return
        }
        cards.append(contentsOf: nextPage)
        hasMorePages = nextPage.count == pageSize
    }

    /// nil when the request itself fails (as opposed to an empty page).
    private func fetchPage(_ page: Int) async -> [InspireCard]? {
        let from = page * pageSize
        let to = from + pageSize - 1

        return (try? await supabase
            .from("marketing_cards")
            .select("card_id, is_portrait, design_features, added_to_marketing_at")
            .eq("in_inspire", value: true)
            .order("inspire_sort_order", ascending: true, nullsFirst: true)
            .order("added_to_marketing_at", ascending: false)
            .range(from: from, to: to)
            .execute()
            .value)
    }
}
