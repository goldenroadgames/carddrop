import SwiftUI
import Combine

/// The "Get Inspired" gallery — a masonry grid of curated real CardDrop
/// postcards (`marketing_cards.in_inspire = true`), same layout technique as
/// the Sent/Drafts grids (`MasonryLayout` in MyCardsView.swift). Tapping a
/// tile opens `InspireSwipeDeckView`, a full-screen autoplaying reveal deck
/// starting at that card.
struct InspireGalleryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = InspireGalleryStore.shared
    @State private var startingIndex: GalleryStart?

    private struct GalleryStart: Identifiable {
        let id = UUID()
        let index: Int
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.cards.isEmpty && store.isLoadingInitial {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.cards.isEmpty {
                    ContentUnavailableView(
                        "Nothing Yet",
                        systemImage: "sparkles",
                        description: Text("Check back soon for real CardDrop postcards.")
                    )
                } else {
                    ScrollView {
                        MasonryLayout(columns: MasonryLayout.galleryColumns, columnSpacing: 12, lineSpacing: 12) {
                            ForEach(Array(store.cards.enumerated()), id: \.element.id) { index, card in
                                InspireCardTile(card: card)
                                    .onTapGesture { startingIndex = GalleryStart(index: index) }
                                    .task { await store.loadMoreIfNeeded(currentItem: card) }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 4)

                        if store.isLoadingMore {
                            ProgressView()
                                .padding(.vertical, 16)
                        }
                    }
                    .contentMargins(.bottom, 80, for: .scrollContent)
                    // Own task: SwiftUI cancels a refreshable body when the view updates mid-load,
                    // which would cancel the request and leave the old list showing.
                    .refreshable { await Task { await store.loadInitial(forceRefresh: true) }.value }
                }
            }
            .navigationTitle("Get Inspired")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .modifier(HideTopScrollEdgeEffect())
            .toolbar {
                toolbarPillItem("Close", placement: .cancellationAction, style: .bare) { dismiss() }
            }
        }
        .task { await store.loadInitial() }
        .fullScreenCover(item: $startingIndex) { start in
            InspireSwipeDeckView(startIndex: start.index, onClose: { dismiss() })
        }
    }
}

/// iOS 26 fades scrolling content under the nav bar; turn that off so the header is a plain solid strip.
private struct HideTopScrollEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// The saved Inspire front is the full bleed canvas (2775x1875 px, 1875x2775 portrait). These show
/// only the 4x6 cut, the same trim Style It shows (`PostcardDraft.styleItTrimInsetPx` off every side).
private enum InspireTrim {
    static func canvasPx(portrait: Bool) -> CGSize {
        portrait ? CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
                 : CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
    }
    /// Width / height of the trimmed card.
    static func aspect(portrait: Bool) -> CGFloat {
        let c = canvasPx(portrait: portrait), t = PostcardDraft.styleItTrimInsetPx
        return (c.width - 2 * t) / (c.height - 2 * t)
    }
}

/// Draws a full-bleed front scaled up so only the trimmed card fills the space it is given,
/// which should already have the trimmed aspect (see `InspireTrim.aspect`).
private struct TrimmedCardImage: View {
    let image: Image
    let portrait: Bool

    var body: some View {
        let c = InspireTrim.canvasPx(portrait: portrait), t = PostcardDraft.styleItTrimInsetPx
        GeometryReader { g in
            image
                .resizable()
                .frame(width: g.size.width * c.width / (c.width - 2 * t),
                       height: g.size.height * c.height / (c.height - 2 * t))
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .clipped()
    }
}

/// A grid tile showing the finished thumbnail — exact same
/// natural-aspect-ratio masonry technique as CardTileView (Sent/Drafts):
/// portrait and landscape cards mixed together, each sized by its own real
/// aspect ratio, no forced square, no per-tile jitter/offset.
private struct InspireCardTile: View {
    let card: InspireCard

    private var placeholderAspectRatio: CGFloat { InspireTrim.aspect(portrait: card.is_portrait) }

    var body: some View {
        InspireCachedImage(card: card, kind: .thumb) { image, failed in
            if let image {
                Color.clear
                    .aspectRatio(placeholderAspectRatio, contentMode: .fit)
                    .overlay(TrimmedCardImage(image: Image(uiImage: image), portrait: card.is_portrait))
            } else {
                Rectangle()
                    .fill(Color(.secondarySystemBackground))
                    .aspectRatio(placeholderAspectRatio, contentMode: .fit)
                    .overlay(failed ? AnyView(EmptyView()) : AnyView(ProgressView()))
            }
        }
        .clipShape(Rectangle())
        .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Swipe deck

/// Full-screen autoplaying reveal deck, starting at `startIndex` into
/// `InspireGalleryStore.shared.cards`. Each card cycles raw → crossfade →
/// finished → advance on its own; swiping left/right jumps to the next/
/// previous card on demand (cancelling and restarting the cycle); press and
/// hold pauses wherever the current card's cycle is, release resumes it.
private struct InspireSwipeDeckView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = InspireGalleryStore.shared
    @State private var currentIndex: Int
    // A new card opens on its Original photo, holds briefly, then fades into
    // the finished postcard (presentCard). After that the user switches back
    // and forth with the toggle below the photo.
    @State private var showingAfter = false
    // True once the user taps the Before/After control (or the original) on this
    // card; the automatic fade into the postcard then stands down.
    @State private var userToggled = false
    // Starts paused — no autoplay. The user chooses manual (arrow)
    // navigation or taps resume to let it auto-advance through the
    // finished images on a timer (slideshow never auto-shows Before).
    @State private var isPaused = true
    // Bumped by the Before/After toggle to reset the current card's
    // auto-advance timer — see the combined task id below.
    @State private var replayCount = 0
    // The raw "before" photo's aspect ratio is unknown ahead of time (unlike
    // the finished front, always exactly 2:3 or 3:2) — loaded as a real
    // UIImage (not AsyncImage) so its true pixel size is available for the
    // fitted-size math below, needed to position the label right above it.
    @State private var rawUIImage: UIImage?
    @State private var beforeLabelHeight: CGFloat = 24
    @State private var wordmarkHeight: CGFloat = 30
    // Measured once the control pill lays out — used to position it
    // directly below the photo, mirroring how the label sits directly above it.
    @State private var controlsHeight: CGFloat = 60
    // Bumped by "Try Again" when the finished postcard fails to download.
    @State private var frontRetry = 0
    // Called (in addition to this view's own dismiss()) when Close is
    // tapped, so closing the deck also closes the grid behind it — the
    // user shouldn't land back on the grid after leaving the deck.
    let onClose: () -> Void

    // Matches SampleCardCarousel's transitionDuration — same soothing pace.
    private static let crossfadeDuration = 2.0
    private static let finishedHold: UInt64 = 4_000_000_000
    // A card opens on its original photo for this long, then fades into the postcard.
    private static let originalHold: UInt64 = 1_500_000_000
    // If the original hasn't loaded by then (or the card has none), go straight to the postcard.
    private static let originalLoadTimeout: UInt64 = 2_000_000_000

    init(startIndex: Int, onClose: @escaping () -> Void) {
        _currentIndex = State(initialValue: startIndex)
        self.onClose = onClose
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()

            if store.cards.indices.contains(currentIndex) {
                cardView(for: store.cards[currentIndex])
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    if value.translation.width < -60 {
                        advance(by: 1)
                    } else if value.translation.width > 60 {
                        advance(by: -1)
                    }
                }
        )
        .overlay(alignment: .topLeading) {
            // No NavigationStack/toolbar here (this is a plain
            // fullScreenCover), so this replicates ToolbarPillButton's
            // .bare style by hand — same look as the Close control on
            // SentCardDetailSheet and the Inspire gallery's own toolbar.
            Button(action: {
                dismiss()
                onClose()
            }) {
                Text("Close")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.brandBlue)
            }
            .padding()
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 32) {
                Button(action: { advance(by: -1) }) {
                    Image(systemName: "arrow.left")
                }
                Button(action: { isPaused.toggle() }) {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                }
                Button(action: { advance(by: 1) }) {
                    Image(systemName: "arrow.right")
                }
            }
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(Color.brandBlue)
            .clipShape(Capsule())
            .padding(.bottom, 32)
        }
        // A list refresh replaces the cards; stay on the same card (matched by id).
        .onChange(of: store.cards) { old, new in
            guard old.indices.contains(currentIndex) else { return }
            let id = old[currentIndex].id
            if let index = new.firstIndex(where: { $0.id == id }) {
                currentIndex = index
            } else if !new.isEmpty {
                currentIndex = min(currentIndex, new.count - 1)
            }
        }
        .task(id: "\(currentIndex)-\(replayCount)") { await runCycle() }
        .task(id: currentIndex) {
            if store.cards.indices.contains(currentIndex) {
                await store.loadMoreIfNeeded(currentItem: store.cards[currentIndex])
            }
        }
        .task(id: currentIndex) {
            if store.cards.indices.contains(currentIndex) {
                await presentCard(store.cards[currentIndex])
            }
        }
    }

    /// The photo's true fitted size within a `maxW`x`maxH` box, preserving
    /// its own aspect ratio (long side reaches the box edge) — computed
    /// analytically, not measured from a laid-out view (which would only
    /// ever report the box size, not the letterboxed content inside it).
    private func fittedSize(aspect: CGFloat, maxW: CGFloat, maxH: CGFloat) -> CGSize {
        guard maxW > 0, maxH > 0, aspect > 0 else { return .zero }
        let boxAspect = maxW / maxH
        if aspect > boxAspect {
            return CGSize(width: maxW, height: maxW / aspect)
        } else {
            return CGSize(width: maxH * aspect, height: maxH)
        }
    }

    /// A card opens on its original photo, holds, then fades into the finished
    /// postcard; after that the user switches with the control. A card with no
    /// original (or one that is too slow to load) goes straight to the postcard.
    private func presentCard(_ card: InspireCard) async {
        rawUIImage = nil
        showingAfter = false
        userToggled = false
        let raw = await loadOriginal(for: card)
        guard !Task.isCancelled else { return }
        guard let raw else {
            withAnimation(.easeInOut(duration: Self.crossfadeDuration)) { showingAfter = true }
            return
        }
        withAnimation(.easeInOut(duration: 0.25)) { rawUIImage = raw }
        try? await Task.sleep(nanoseconds: Self.originalHold)
        guard !Task.isCancelled, !userToggled else { return }
        withAnimation(.easeInOut(duration: Self.crossfadeDuration)) { showingAfter = true }
    }

    /// The original photo, or nil if the card has none or it takes too long.
    private func loadOriginal(for card: InspireCard) async -> UIImage? {
        await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { await InspireImageCache.shared.image(card.card_id, .before, from: card.beforeURL) }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.originalLoadTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func cardView(for card: InspireCard) -> some View {
        GeometryReader { geo in
            let maxW = geo.size.width - 32
            let maxH = geo.size.height * 0.6

            let rawAspect = rawUIImage.map { $0.size.width / $0.size.height } ?? 1
            let rawSize = fittedSize(aspect: rawAspect, maxW: maxW, maxH: maxH)

            let frontAspect: CGFloat = InspireTrim.aspect(portrait: card.is_portrait)
            let frontSize = fittedSize(aspect: frontAspect, maxW: maxW, maxH: maxH)

            let activeSize = showingAfter ? frontSize : rawSize
            // The slot above the picture holds "Original Photo" (original) or the CardDrop
            // wordmark (postcard). Always the taller of the two, so the card never shifts.
            let activeLabelHeight = max(beforeLabelHeight, wordmarkHeight)
            let centerX = geo.size.width / 2
            let centerY = geo.size.height / 2

            ZStack {
                // Photo — dead center of the full viewport, always.
                ZStack {
                    if let rawUIImage {
                        Image(uiImage: rawUIImage)
                            .resizable()
                            .frame(width: rawSize.width, height: rawSize.height)
                    }
                }
                .opacity(showingAfter ? 0 : 1)
                // Tapping whichever picture is showing switches to the other (same as
                // the control below). Swipes still change cards: they need 40 pt of
                // movement, a tap doesn't.
                .contentShape(Rectangle())
                .onTapGesture { if !showingAfter { toggleBeforeAfter() } }
                .allowsHitTesting(!showingAfter)
                .position(x: centerX, y: centerY)

                InspireCachedImage(card: card, kind: .front) { image, failed in
                    ZStack {
                        if let image {
                            TrimmedCardImage(image: Image(uiImage: image), portrait: card.is_portrait)
                        } else {
                            // Never an empty frame: show the grid thumbnail (already on the
                            // device) while the full postcard loads. An empty view here also
                            // gave the loader nothing to attach to, so it never started.
                            if let thumb = InspireImageCache.memoryImage(card.card_id, .thumb) {
                                TrimmedCardImage(image: Image(uiImage: thumb), portrait: card.is_portrait)
                            } else {
                                Color(.secondarySystemBackground)
                            }
                            if failed {
                                VStack(spacing: 8) {
                                    Text("Couldn't load")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundColor(.primary)
                                    Button(action: { frontRetry += 1 }) {
                                        Text("Try Again")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(.brandBlue)
                                    }
                                }
                                .padding(16)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                            } else {
                                ProgressView()
                            }
                        }
                    }
                    .frame(width: frontSize.width, height: frontSize.height)
                    // Drop shadow so a card with a white border stands out from the page.
                    .shadow(color: .black.opacity(0.5), radius: 12, x: 0, y: 6)
                }
                // A fresh view per card (and per retry), so one card's loaded picture
                // is never carried over to the next card.
                .id("\(card.card_id)-\(frontRetry)")
                .opacity(showingAfter ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture { if showingAfter { toggleBeforeAfter() } }
                .allowsHitTesting(showingAfter)
                .position(x: centerX, y: centerY)

                if !showingAfter && rawUIImage == nil {
                    ProgressView().position(x: centerX, y: centerY)
                }

                // Label — pinned directly above whichever photo is
                // currently showing, using ITS actual fitted height, so it
                // hugs the photo's real top edge regardless of orientation.
                ZStack(alignment: .bottom) {
                    // "Original Photo" is only shown in the Original state.
                    // Postcard state: the CardDrop wordmark in the same slot.
                    CardDropWordmark(size: 25, dropOffset: 6)   // 25% smaller than 33
                        .shadow(color: .black.opacity(0.18), radius: 4, x: 0, y: 2)
                        .background(
                            GeometryReader { g in
                                Color.clear.onAppear { wordmarkHeight = g.size.height }
                            }
                        )
                        .opacity(showingAfter ? 1 : 0)
                        .allowsHitTesting(false)

                    Text("Original Photo")
                        .font(.system(size: 16, weight: .semibold))   // same as the Tap controls
                        .foregroundColor(.brandBlue)
                        .opacity(showingAfter || rawUIImage == nil ? 0 : 1)
                        .background(
                            GeometryReader { g in
                                Color.clear.onAppear { beforeLabelHeight = g.size.height }
                            }
                        )
                }
                .position(x: centerX, y: centerY - activeSize.height / 2 - activeLabelHeight / 2 - 25)   // 25 pt gap above the image

                // Manual Before/After toggle — the ONLY way Before is ever
                // shown. Label reads as the action (what tapping switches
                // TO). Also resets the current card's auto-advance timer
                // (bumping replayCount restarts runCycle() fresh) so a
                // running slideshow doesn't advance mid-look.
                Button(action: toggleBeforeAfter) {
                    // Both labels stacked; they cross-fade faster than the pictures so the overlap is brief.
                    ZStack {
                        Text("Tap for Original").opacity(showingAfter ? 1 : 0)
                        Text("Tap for Postcard").opacity(showingAfter ? 0 : 1)
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.brandBlue)
                    .animation(.easeInOut(duration: 0.15), value: showingAfter)
                }
                .background(
                    GeometryReader { g in
                        Color.clear.onAppear { controlsHeight = g.size.height }
                    }
                )
                .position(x: centerX, y: centerY + activeSize.height / 2 + controlsHeight / 2 + 20)   // 8 pt lower than the original 12, clear of the card's shadow
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Waits out this card's dwell time (original hold + fade + postcard hold),
    /// then — only if playing — advances to the next card. Doesn't touch
    /// `showingAfter`; presentCard does that. Cancelled and restarted fresh
    /// (resetting the dwell timer) by the combined task id below, whenever the
    /// card changes OR the user toggles Before/After.
    private func runCycle() async {
        // On arrival: original hold + fade + postcard hold. After the user toggled,
        // just the postcard hold.
        let wait = userToggled ? Self.finishedHold
                               : Self.originalHold + UInt64(Self.crossfadeDuration * 1_000_000_000) + Self.finishedHold
        try? await Task.sleep(nanoseconds: wait)
        guard !Task.isCancelled else { return }

        while isPaused {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if Task.isCancelled { return }
        }
        advance(by: 1)
    }

    /// Shared by the Before/After toggle button and tapping the Original
    /// photo directly — same action either way.
    private func toggleBeforeAfter() {
        userToggled = true
        withAnimation(.easeInOut(duration: Self.crossfadeDuration)) { showingAfter.toggle() }
        replayCount += 1
    }

    /// Wraps around in both directions — reaching the end loops back to the
    /// first card, and going back past the first loops to the last. The new
    /// card always starts on its original photo, whatever the previous card
    /// was showing.
    private func advance(by delta: Int) {
        guard !store.cards.isEmpty else { return }
        // The new card opens on its original photo (presentCard loads it, holds,
        // then fades into the postcard), so reset to the original right away.
        rawUIImage = nil
        showingAfter = false
        currentIndex = (currentIndex + delta + store.cards.count) % store.cards.count
    }
}
