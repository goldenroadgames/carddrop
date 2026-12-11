import SwiftUI
import Combine
import UIKit
import CoreImage.CIFilterBuiltins

// MARK: - Step View

// Publishes the canvas's current imgSize up to the top-level body, which
// needs it in the .safeAreaInset closure (outside the GeometryReader that
// computes it) to seed a newly-added text overlay's default width.
private struct ImgSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

// Heights measured for the floating panel and for the bottom inset, so the photo
// can shrink to clear a floating panel (see `panelReserve`).
private struct FloatingPanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
private struct BottomInsetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// Returns the first SF Symbol name that exists on the running iOS version
// (UIImage(systemName:) is nil for unknown names); falls back to the last.
private func firstAvailableSymbol(_ names: String...) -> String {
    names.first { UIImage(systemName: $0) != nil } ?? names.last!
}

// The "Save" pill, exactly as the Greetings edit panel has always drawn it
// (apply it to a plain Button): shared so all the edit panels and quick sheets
// use literally the same code and can't drift apart.
extension View {
    func savePill() -> some View {
        self
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.accentColor)
            .foregroundColor(.white)
            .cornerRadius(999)
    }
}

// A canned font/background color pair for the Caption add sheet. Only the
// black-font presets get a (black) border; the rest start with none (the user
// can still turn one on, or set it to Match, in the full panel).
private struct CaptionColorPreset: Identifiable {
    let id: Int
    let font: Color
    let background: Color
    let border: Bool
    var borderUsesFontColor: Bool = false

    // First is the default.
    static let all: [CaptionColorPreset] = [
        CaptionColorPreset(id: 0, font: .black,         background: .white,          border: true),
        CaptionColorPreset(id: 1, font: .black,         background: .standardYellow, border: true),
        CaptionColorPreset(id: 4, font: .white,         background: .black,          border: false),
        CaptionColorPreset(id: 5, font: .white,         background: .greetingsRed,   border: false),
        CaptionColorPreset(id: 6, font: .white,         background: .brandBlue,      border: false),
    ]
}

extension CaptionColorPreset {
    // The preset whose font + background match this caption's colors, or nil if
    // they were customized (in the full panel). Compared as RGBA with a small
    // tolerance since SwiftUI Color's == isn't reliable across color spaces.
    static func matching(font: Color, background: Color) -> CaptionColorPreset? {
        func rgba(_ c: Color) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a]
        }
        func same(_ x: Color, _ y: Color) -> Bool {
            zip(rgba(x), rgba(y)).allSatisfy { abs($0 - $1) < 0.01 }
        }
        return all.first { same($0.font, font) && same($0.background, background) }
    }
}

struct TextOverlayStepView: View {
    @ObservedObject var draft: PostcardDraft
    var onNext: () -> Void
    // Back to the Photo step (no picker opened) — the "Alter Photo" link.
    var onAlterPhoto: () -> Void = {}
    // Jump to another step (used when a flagged field lives on a later step).
    var onGoToStep: (Int) -> Void = { _ in }
    // The flow's top-right Close uses this to save/close an open object editor.
    @ObservedObject var editorHook = EditorCloseHook()

    @EnvironmentObject private var appSettings: AppSettings

    @State private var selectedIndex: Int? = nil
    @State private var selectedQRIndex: Int? = nil
    @State private var selectedBurstIndex: Int? = nil
    @State private var selectedGreetingsIndex: Int? = nil
    // True while a caption or the Greetings badge is being dragged: shows the safe-zone guide line.
    @State private var objectMoving = false
    // Emoji wand (panel open, live stroke, selection).
    @StateObject private var wand = EmojiWandState()
    // Renders the photo with whatever filter was already chosen back on
    // Choose Photo — this step doesn't offer a filter picker of its own.
    @State private var cachedFilteredImage: UIImage? = nil
    @State private var lastImgSize: CGSize = .zero
    @State private var keyboardHeight: CGFloat = 0
    @State private var floatingPanelHeight: CGFloat = 0
    @State private var bottomInsetHeight: CGFloat = 0
    @State private var isGeneratingSubjectCutout = false
    // Content-safety check on the captions and greetings banner when Next is
    // tapped (the same check runs again on Write Card and at send time).
    @State private var isModerating = false
    @State private var showQRTextAlert = false
    @State private var flaggedCategories: [String] = []
    @State private var flaggedWarning: String? = nil
    @State private var flaggedFields: [FlaggedField] = []
    @State private var showFlaggedAlert = false
    @State private var showUnavailableAlert = false
    // Live-preview state for the Greetings quick-add sheet: a real badge is put
    // on the card when the sheet opens and edited as the user types. If the
    // sheet closes without Save, it's removed and the photo/cutout put back.
    @State private var greetingsStartedCutout = false
    // The caption the Caption button just put on the card: its text box gets
    // keyboard focus when the full panel opens.
    @State private var newCaptionID: UUID?

    // How much of the card area a floating panel covers beyond the bottom
    // inset (which already reserves its own height): the card shrinks by this.
    private var panelReserve: CGFloat {
        guard isCoveringControlsOpen, !wand.isActive, keyboardHeight == 0 else { return 0 }
        return max(0, floatingPanelHeight - bottomInsetHeight)
    }

    private var isEditing: Bool {
        selectedIndex != nil || selectedQRIndex != nil || selectedBurstIndex != nil || selectedGreetingsIndex != nil
    }

    // Live pinch-to-zoom / drag-to-reposition deltas, applied on top of the
    // raw photo (draft.image) before committing into draft.imageScale/
    // imageOffset and re-baking draft.composedImage on gesture end.
    @GestureState private var gestureScale: CGFloat = 1.0
    @GestureState private var gestureDrag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            // A floating edit panel (caption, Greetings, QR...) lies over the
            // bottom of the card, so while one is open and the keyboard is
            // closed the card shrinks to sit fully above it (see
            // `panelReserve`) — otherwise a portrait card's lower part is
            // hidden and nothing can be positioned there. With the keyboard
            // up, the panel rises over the card as before.
            let frameSize = postcardFrameSize(
                availableSize: CGSize(width: geo.size.width, height: max(0, geo.size.height - panelReserve)))
            let imgSize   = imageAreaSize(in: frameSize)

            Group {
            if draft.image == nil {
                emptyPhotoState
            } else {
                mainContent(isEditing: isEditing, frameSize: frameSize, imgSize: imgSize)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.clear.preference(key: ImgSizeKey.self, value: imgSize))
        }
        .onPreferenceChange(ImgSizeKey.self) { lastImgSize = $0 }
        // Everything below the header down to here is the step's safe
        // content area; the row below is reserved bottom chrome — nothing
        // above should ever render behind or scroll behind it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if draft.image != nil {
                VStack(spacing: 0) {
                    // Kept in the layout (never removed) even while editing —
                    // just hidden — so this inset's measured height, and
                    // therefore the GeometryReader's available size above,
                    // never changes. Previously this row was conditionally
                    // removed via `if !isEditing`, which shrank this inset
                    // and handed the canvas more height right as editing
                    // began, growing the card frame out from under any text
                    // overlay's normalized position/size (very visible in
                    // portrait, where height is usually the binding
                    // constraint) — then shrinking it back on Done.
                    if wand.isActive {
                        // The emoji wand panel takes the place of the button
                        // rows (the photo above shrinks to fit); "Next" below
                        // stays.
                        Divider()
                        EmojiWandPanel(draft: draft, wand: wand, onDone: { wand.finish() })
                    } else {
                        Divider()
                            .opacity(isCoveringControlsOpen ? 0 : 1)
                        addOverlayButtonsRow(imgSize: lastImgSize)
                            .opacity(isCoveringControlsOpen ? 0 : 1)
                            .allowsHitTesting(!isCoveringControlsOpen)
                    }
                    Button {
                        // QR text must be plain text (no links, phone numbers
                        // or email addresses) — see QRTextRules.
                        if draft.qrOverlays.contains(where: { QRTextRules.isNotPlainText($0.userInputText) }) {
                            showQRTextAlert = true
                            return
                        }
                        if draft.moderationState == .passed {
                            onNext()
                            return
                        }
                        Task {
                            isModerating = true
                            let result = await ModerationService.check(items: draft.userTypedTextItems)
                            isModerating = false
                            switch result {
                            case .clean:
                                draft.moderationState = .passed
                                onNext()
                            case .flagged(let categories, let warning, let fields):
                                flaggedCategories = categories
                                flaggedWarning = warning
                                flaggedFields = fields
                                showFlaggedAlert = true
                            case .unavailable:
                                showUnavailableAlert = true
                            }
                        }
                    } label: {
                        Group {
                            if isModerating {
                                ProgressView().tint(.white)
                            } else {
                                Text("Next: Write Card")
                                    .font(.system(size: 17, weight: .semibold))
                            }
                        }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.brandBlue)
                            .foregroundColor(.white)
                            .cornerRadius(999)
                    }
                    .disabled(isModerating)
                    .allowsHitTesting(!isCoveringControlsOpen)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .background(Color(uiColor: .systemBackground))
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: BottomInsetHeightKey.self, value: proxy.size.height)
                })
            }
        }
        // Floats on top of everything above, including the "Next" row in
        // the safeAreaInset — it's sized to its own content and starts low,
        // so it only covers as much of the canvas/"Next" row as it actually
        // needs to. "Next" is intentionally unreachable while this is up;
        // the user backs out via Done or the </> nav to get to it. Lifted
        // by `keyboardHeight` so it rises above the keyboard (covering more
        // of the preview underneath) instead of being covered by it.
        .overlay(alignment: .bottom) {
            // The Caption / Greetings quick panels are the same floating panel
            // as the full edit panels (identical material, corners, margins,
            // shadow), shown in the same spot.
            Group {
                if isEditing {
                    editPanelChrome { editPanel(imgSize: lastImgSize) }
                }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: FloatingPanelHeightKey.self, value: proxy.size.height)
            })
        }
        // Custom dialogs (moved here from the Next button: a dialog is an
        // overlay, so it must hang off a screen-sized view).
        .appDialog(
            "Content Not Allowed",
            isPresented: $showFlaggedAlert,
            message: ModerationService.alertMessage(
                categories: flaggedCategories, fields: flaggedFields, warning: flaggedWarning,
                fallback: "Your photo or text may contain \(ModerationService.joinedCategories(flaggedCategories)). Please review your photo, captions and greetings, then try again."),
            actions: [
                // OK sends the person to the lowest step holding a flagged field.
                AppDialogAction("OK") {
                    if let step = ModerationService.lowestStep(for: flaggedFields), step != 1 { onGoToStep(step) }
                }
            ]
        )
        .appDialog(
            "Plain Text Only",
            isPresented: $showQRTextAlert,
            message: QRTextRules.message,
            dismissOnBackdrop: true,
            actions: [AppDialogAction("OK")]
        )
        .appDialog(
            "Can't Check Content",
            isPresented: $showUnavailableAlert,
            message: "We can't check your content right now. Please try again in a moment.",
            dismissOnBackdrop: true,
            actions: [AppDialogAction("OK")]
        )
        // These two sit OUTSIDE the inset and overlay above, so their heights
        // (set inside those) reach them.
        .onPreferenceChange(FloatingPanelHeightKey.self) { floatingPanelHeight = $0 }
        .onPreferenceChange(BottomInsetHeightKey.self) { bottomInsetHeight = $0 }
        .onChange(of: isCoveringControlsOpen) { _, open in editorHook.isOpen = open }
        .onChange(of: editorHook.saveRequest) { _, _ in saveOpenEditor() }
        .onDisappear { editorHook.isOpen = false }
        .animation(.easeInOut(duration: 0.2), value: isEditing)
        .animation(.easeOut(duration: 0.25), value: keyboardHeight)
        .onAppear {
            updateCachedFilteredImage()
            // DraftManager.load(_:) restores imageScale/imageOffset from the
            // saved snapshot but always reconstructs composedImage as nil
            // (it isn't persisted to disk) — so on every reopen, without
            // this, composedImage stays nil until the user does a NEW
            // pinch/drag, and everything downstream (Preview, print) that
            // reads draft.composedImage falls back to the raw, unzoomed
            // draft.image in the meantime. Re-bake immediately from the
            // restored imageScale/imageOffset so a reopened draft's
            // Preview/print matches its Style It position right away, not
            // only after the user re-adjusts the photo.
            // Also re-clamps to the safe zone — covers drafts saved before
            // this constraint existed, or with a Greetings badge added/
            // repositioned since the photo was last adjusted.
            clampScaleToMosaicLimit(imgSize: lastImgSize)
            rerenderComposedImage()
        }
        .onChange(of: draft.filter) { _, _ in updateCachedFilteredImage() }
        // Leaving the step (e.g. Next while the emoji panel is open) closes the wand.
        .onDisappear { wand.finish() }
        .onReceive(draft.$image) { newImage in
            // @Published's publisher fires from willSet — draft.image itself
            // hasn't been updated to the new value yet at this point, so use
            // the value the publisher actually delivers instead of
            // re-reading (stale) draft.image.
            updateCachedFilteredImage(newImage)
        }
        // Without this, the keyboard opening (e.g. typing in the Caption
        // panel) shrinks the whole step's available height by the
        // keyboard's height, on top of the fixed 240pt reserve
        // `postcardFrameSize` already subtracts — easily driving maxHeight
        // to zero/negative and collapsing the canvas to nothing (matches
        // MessageStepView's own fix for the same failure mode — applied as
        // the LAST modifier so it covers the fully composed view, not just
        // the inner GeometryReader). The floating edit panel above still
        // needs to dodge the keyboard (it has the actual TextField), which
        // is why it separately tracks `keyboardHeight` instead of relying on
        // this modifier for that.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // One hide-keyboard button for every panel on this step (Caption and
        // Greetings, quick and full); panels stay open.
        .keyboardDismissButton()
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                keyboardHeight = frame.height
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
        }
    }

    private func editPanelChrome<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(.regularMaterial)
            .cornerRadius(12)
            .padding(.horizontal, 4)
            .padding(.bottom, 2 + keyboardHeight)
            .shadow(color: .black.opacity(0.25), radius: 8, x: 0, y: -3)
    }

    // True while anything is open over the bottom of the screen: the edit panel
    // (caption / Greetings / QR / burst) or one of the quick-add sheets.
    private var isCoveringControlsOpen: Bool {
        isEditing || wand.isActive
    }

    @ViewBuilder
    private func mainContent(isEditing: Bool, frameSize: CGSize, imgSize: CGSize) -> some View {
            // The card group below sits in the vertical center of this section
            // (a Spacer above and below it). While any control/dialog is open
            // the top Spacer is dropped, so the group moves to the TOP of the
            // section — out from under the panel/sheet/keyboard — and returns
            // to the center when it closes (the step's .animation modifiers
            // animate the move).
            VStack(spacing: 0) {
                if !isCoveringControlsOpen {
                    Spacer(minLength: 0)
                }

                // Pinch hint stays anchored directly above the canvas (with
                // its existing padding).
                VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text("Pinch to zoom · Drag to reposition")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandBlue)
                    Button {
                        draft.imageScale = 1.0
                        draft.imageOffset = .zero
                        rerenderComposedImage()
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .foregroundColor(.brandBlue)
                    }
                    .buttonStyle(.plain)
                }
                // Pulled up into the empty lower part of the navigation bar
                // (the inline title only fills its middle) to tighten the gap
                // under "Style It".
                .padding(.top, -15)

                // Canvas
                // Trim: 0.125" of bleed per side at the 4x6 size (the smaller card, so the cut
                // that removes the most), as a share of the full bleed canvas.
                let trimInset: CGFloat = PostcardDraft.styleItTrimInsetPx
                    * frameSize.width / (draft.orientation == .landscape ? CardRenderer.frontLongSideBleed : CardRenderer.frontShortSideBleed)
                ZStack {
                    (draft.border == .whiteBorder || draft.border == .decorative) ? Color.white : Color.black

                    ZStack {
                        // Mosaic: wherever the photo doesn't cover the canvas
                        // (panned off an edge, or shrunk below the canvas),
                        // mirrored copies of it fill the gap — each neighbor
                        // a reflection of the one next to it. Same tile
                        // positions as PostcardDraft.rendered(at:)'s baked
                        // output (shared PhotoMosaic.tiles).
                        if let img = cachedFilteredImage, let imageSize = draft.image?.size,
                           imageSize.width > 0, imageSize.height > 0, imgSize.width > 0, imgSize.height > 0 {
                            let fillScale = max(imgSize.width / imageSize.width, imgSize.height / imageSize.height)
                            let tileW = imageSize.width * fillScale * liveImageScale(imgSize: imgSize)
                            let tileH = imageSize.height * fillScale * liveImageScale(imgSize: imgSize)
                            let photoRect = CGRect(
                                x: (imgSize.width - tileW) / 2 + draft.imageOffset.width * imgSize.width + gestureDrag.width,
                                y: (imgSize.height - tileH) / 2 + draft.imageOffset.height * imgSize.height + gestureDrag.height,
                                width: tileW, height: tileH)
                            ZStack {
                                ForEach(PhotoMosaic.tiles(canvas: imgSize, drawRect: photoRect).filter { !$0.isOrigin }) { tile in
                                    Image(uiImage: img)
                                        .resizable()
                                        .frame(width: tile.rect.width, height: tile.rect.height)
                                        .scaleEffect(x: tile.flipX ? -1 : 1, y: tile.flipY ? -1 : 1)
                                        .position(x: tile.rect.midX, y: tile.rect.midY)
                                }
                            }
                            .frame(width: imgSize.width, height: imgSize.height)
                            .clipped()
                            .allowsHitTesting(false)
                        }

                        // Directly in front of the back photo layer — if a
                        // drag/zoom leaves part of imgSize uncovered, this
                        // fills that gap with the user's chosen solid color
                        // instead (default .transparent, leaving the back
                        // photo layer above visible as-is), matching
                        // PostcardDraft.rendered(at:)'s baked output exactly.
                        // Any translucent overlay drawn later (e.g. a
                        // Greetings badge) blends with whichever of these
                        // two is actually showing through.
                        draft.canvasBackgroundColor.color
                            .frame(width: imgSize.width, height: imgSize.height)
                            .allowsHitTesting(false)

                        if let img = cachedFilteredImage {
                            // Live pinch/drag preview — full absolute
                            // transform on the raw (filtered) photo, exactly
                            // as the old Choose Photo step did. Committed to
                            // draft.imageScale/imageOffset and re-baked into
                            // draft.composedImage on gesture end.
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: imgSize.width, height: imgSize.height)
                                .scaleEffect(liveImageScale(imgSize: imgSize))
                                .offset(
                                    // draft.imageOffset is stored NORMALIZED
                                    // (fraction of canvas width/height) — see
                                    // PostcardDraft.rendered(at:)'s comment —
                                    // so it must be scaled back up by this
                                    // canvas's own current imgSize to get raw
                                    // points for display here. gestureDrag
                                    // (the live, uncommitted delta) is already
                                    // in this canvas's raw points, added as-is.
                                    x: draft.imageOffset.width * imgSize.width + gestureDrag.width,
                                    y: draft.imageOffset.height * imgSize.height + gestureDrag.height
                                )
                                .clipped()
                                // The photo never needs to handle touches
                                // itself (the dedicated Color.clear layer
                                // below does all gesture recognition) — but
                                // `.scaleEffect` is a geometry effect, so
                                // SwiftUI's hit-testing still follows the
                                // SCALED bounds, not the clipped visual
                                // ones. Without this, a zoomed-in photo's
                                // tappable region can extend past its clip
                                // into whatever's above the canvas (e.g. the
                                // Undo button), intercepting taps there
                                // depending on exactly how it's scaled/panned.
                                .allowsHitTesting(false)
                        }

                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: imgSize.width, height: imgSize.height)
                            // `.simultaneousGesture` rather than `.gesture` —
                            // a pure pinch (MagnificationGesture) with no
                            // panning component, attached via `.gesture`, can
                            // leave the multi-touch session in a state where
                            // the very next single tap ANYWHERE (even the
                            // unrelated Undo button above) gets swallowed,
                            // since `.gesture` claims exclusive priority over
                            // gesture resolution. `.simultaneousGesture`
                            // doesn't claim that exclusivity.
                            .simultaneousGesture(
                                SimultaneousGesture(
                                    MagnificationGesture()
                                        .updating($gestureScale) { value, state, _ in state = value }
                                        .onEnded { value in
                                            // No fixed lower clamp at 1.0 —
                                            // zooming out smaller than "fill"
                                            // is allowed in general (the
                                            // back photo layer + backdrop
                                            // fill handle any resulting gap)
                                            // but clampPhotoToSafeZone below
                                            // still enforces the front layer
                                            // can't leave a gap anywhere
                                            // except behind the Greetings
                                            // banner (if present).
                                            draft.imageScale = max(mosaicMinScale(imgSize: imgSize), draft.imageScale * value)
                                            clampScaleToMosaicLimit(imgSize: imgSize)
                                            rerenderComposedImage()
                                        },
                                    DragGesture()
                                        .updating($gestureDrag) { value, state, _ in state = value.translation }
                                        .onEnded { value in
                                            // Normalize the raw-point drag delta by THIS canvas's
                                            // own current size before accumulating, so the stored
                                            // draft.imageOffset stays canvas-size-independent.
                                            draft.imageOffset.width += value.translation.width / imgSize.width
                                            draft.imageOffset.height += value.translation.height / imgSize.height
                                            clampScaleToMosaicLimit(imgSize: imgSize)
                                            rerenderComposedImage()
                                        }
                                ),
                                // While any style control is open (caption,
                                // Greetings, QR, emoji...) the photo's own pinch
                                // and drag are off, so only that control's
                                // objects can be edited.
                                including: isCoveringControlsOpen ? .none : .all
                            )
                            .simultaneousGesture(
                                TapGesture().onEnded {
                                    selectedIndex = nil; selectedQRIndex = nil; selectedBurstIndex = nil; selectedGreetingsIndex = nil
                                }
                            )
                            // Tapping an emoji group (panel closed) opens the
                            // wand with that group selected.
                            .simultaneousGesture(
                                SpatialTapGesture().onEnded { tap in
                                    guard !isCoveringControlsOpen,
                                          let group = draft.emojiGroups.reversed().first(where: { $0.hit(at: tap.location, canvas: imgSize) })
                                    else { return }
                                    wand.selectedID = group.id
                                    wand.isActive = true
                                }
                            )

                        // Z-order (bottom to top): Greetings, cutout, Emoji, Text,
                        // Burst (hidden feature), Invisible Ink.
                        ForEach(draft.greetingsOverlays) { overlay in
                            GreetingsCaptionItemView(
                                overlay: Binding(
                                    get: { draft.greetingsOverlays.first(where: { $0.id == overlay.id }) ?? overlay },
                                    set: { newVal in
                                        if let i = draft.greetingsOverlays.firstIndex(where: { $0.id == overlay.id }) {
                                            draft.greetingsOverlays[i] = newVal
                                        }
                                    }
                                ),
                                canvasSize: imgSize,
                                classicBorder: draft.border == .whiteBorder,
                                isSelected: selectedGreetingsIndex == draft.greetingsOverlays.firstIndex(where: { $0.id == overlay.id }),
                                onMovingChanged: { objectMoving = $0 },
                                onSelect: {
                                    // Tapping the badge opens its edit panel.
                                    selectedIndex = nil
                                    selectedQRIndex = nil
                                    selectedBurstIndex = nil
                                    selectedGreetingsIndex = draft.greetingsOverlays.firstIndex(where: { $0.id == overlay.id })
                                }
                            )
                        }

                        // "Put subject in front" layer — drawn directly
                        // above the Greetings banner, below Text/Burst/QR
                        // (see Z-order comment above). Uses the exact same
                        // scaleEffect/offset as the front photo layer above
                        // (lines ~269-305) so it tracks pan/zoom in lockstep
                        // with the photo it was cut from — it has no drag/
                        // resize/rotate gesture of its own; there's nothing
                        // to attach one to.
                        if let cutout = draft.subjectCutoutImage {
                            Image(uiImage: cutout)
                                .resizable()
                                .scaledToFill()
                                .frame(width: imgSize.width, height: imgSize.height)
                                .scaleEffect(liveImageScale(imgSize: imgSize))
                                .offset(
                                    x: draft.imageOffset.width * imgSize.width + gestureDrag.width,
                                    y: draft.imageOffset.height * imgSize.height + gestureDrag.height
                                )
                                .clipped()
                                .allowsHitTesting(false)
                        }

                        // Emoji sit below captions and Invisible Ink.
                        EmojiGroupsView(draft: draft, wand: wand, canvasSize: imgSize)

                        ForEach(draft.textOverlays) { overlay in
                            TextOverlayItemView(
                                overlay: Binding(
                                    get: { draft.textOverlays.first(where: { $0.id == overlay.id }) ?? overlay },
                                    set: { newVal in
                                        if let i = draft.textOverlays.firstIndex(where: { $0.id == overlay.id }) {
                                            draft.textOverlays[i] = newVal
                                        }
                                    }
                                ),
                                canvasSize: imgSize,
                                printCanvasSize: printCanvasSize,
                                classicBorder: draft.border == .whiteBorder,
                                controlsOpen: isCoveringControlsOpen,
                                onMovingChanged: { objectMoving = $0 },
                                onSelect: {
                                    // Tapping a caption opens its full edit panel.
                                    selectedQRIndex = nil
                                    selectedBurstIndex = nil
                                    selectedGreetingsIndex = nil
                                    selectedIndex = draft.textOverlays.firstIndex(where: { $0.id == overlay.id })
                                }
                            )
                        }

                        ForEach(draft.burstOverlays) { overlay in
                            BurstCaptionItemView(
                                overlay: Binding(
                                    get: { draft.burstOverlays.first(where: { $0.id == overlay.id }) ?? overlay },
                                    set: { newVal in
                                        if let i = draft.burstOverlays.firstIndex(where: { $0.id == overlay.id }) {
                                            draft.burstOverlays[i] = newVal
                                        }
                                    }
                                ),
                                canvasSize: imgSize,
                                isSelected: selectedBurstIndex == draft.burstOverlays.firstIndex(where: { $0.id == overlay.id }),
                                onSelect: {
                                    selectedBurstIndex = draft.burstOverlays.firstIndex(where: { $0.id == overlay.id })
                                    selectedIndex = nil
                                    selectedQRIndex = nil
                                    selectedGreetingsIndex = nil
                                }
                            )
                        }

                        // Safe-zone guide: shown only while something is being moved.
                        Rectangle()
                            .strokeBorder(Color.white.opacity(0.95), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .shadow(color: .black.opacity(0.6), radius: 0.8)
                            .padding(draft.border == .whiteBorder ? PostcardDraft.classicSafeZoneFraction * imgSize.width : (printCanvasSize.width > 0 ? 150 * imgSize.width / printCanvasSize.width : 0))   // Classic border: the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)
                            .frame(width: imgSize.width, height: imgSize.height)
                            .opacity(objectMoving ? 1 : 0)
                            .animation(.easeInOut(duration: 0.15), value: objectMoving)
                            .allowsHitTesting(false)

                        ForEach(draft.qrOverlays) { overlay in
                            QROverlayItemView(
                                overlay: Binding(
                                    get: { draft.qrOverlays.first(where: { $0.id == overlay.id }) ?? overlay },
                                    set: { newVal in
                                        if let i = draft.qrOverlays.firstIndex(where: { $0.id == overlay.id }) {
                                            draft.qrOverlays[i] = newVal
                                        }
                                    }
                                ),
                                canvasSize: imgSize,
                                printCanvasSize: printCanvasSize,
                                classicBorder: draft.border == .whiteBorder,
                                isSelected: selectedQRIndex == draft.qrOverlays.firstIndex(where: { $0.id == overlay.id }),
                                onSelect: {
                                    selectedQRIndex = draft.qrOverlays.firstIndex(where: { $0.id == overlay.id })
                                    selectedIndex = nil
                                    selectedBurstIndex = nil
                                    selectedGreetingsIndex = nil
                                }
                            )
                        }

                        // Takes every touch on the canvas while the wand is open.
                        if wand.isActive {
                            EmojiWandLayer(draft: draft, wand: wand, canvasSize: imgSize)
                        }
                    }
                    .frame(width: imgSize.width, height: imgSize.height)
                    .clipped()
                }
                .frame(width: frameSize.width, height: frameSize.height)
                // Only the part of the card that survives the cut is shown: the bleed strip is
                // clipped away (the content keeps its full-canvas coordinates, so nothing else moves).
                .frame(width: frameSize.width - 2 * trimInset, height: frameSize.height - 2 * trimInset)
                .clipped()
                .compositingGroup()
                .shadow(radius: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)

                if !isCoveringControlsOpen {
                    Button(action: onAlterPhoto) {
                        Text("Alter Photo")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.brandBlue)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
                }

                // Any leftover space above/below the canvas (e.g. a short
                // landscape card) is absorbed by these two Spacers rather
                // than pushing content around — the Add-buttons/Invisible-
                // Ink rows and "Next" button live in the .safeAreaInset
                // below, which reserves their real measured height itself
                // instead of guessing, so they can never be squeezed/
                // overlapped.
                Spacer(minLength: 0)
            }
    }

    // Add-buttons row + Invisible Ink row, shown below the canvas when
    // nothing is selected. Lives in the bottom .safeAreaInset (alongside
    // "Next") rather than in mainContent's VStack so its real height is
    // always fully reserved by SwiftUI — previously it sat inside the
    // flexible canvas area sized off a hand-tuned constant, which could
    // undershoot on some devices and let this row overlap "Next".
    @ViewBuilder
    private func addOverlayButtonsRow(imgSize: CGSize) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Button(action: {
                    // The caption goes on the card first, then the full panel
                    // edits it live (trash removes it).
                    let id = addTextOverlay(canvasWidth: imgSize.width, text: "", style: .none, colors: CaptionColorPreset.all[0])
                    newCaptionID = id
                    selectedQRIndex = nil
                    selectedBurstIndex = nil
                    selectedGreetingsIndex = nil
                    selectedIndex = draft.textOverlays.firstIndex(where: { $0.id == id })
                }) {
                    Label("Caption", systemImage: firstAvailableSymbol("text.bubble.badge.sparkles", "ellipsis.message"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundColor(.primary)
                        .themedSurface(appSettings.uiTheme, cornerRadius: 999)
                }
                Button(action: {
                    if draft.greetingsOverlays.isEmpty {
                        addDefaultGreetings(imgSize: imgSize)
                    } else {
                        // Only one badge per card — edit the existing one.
                        addGreetingsOverlay(imgSize: imgSize)
                    }
                }) {
                    Label("Greetings", systemImage: firstAvailableSymbol("rectangle.badge.sparkles", "text.rectangle"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundColor(.primary)
                        .themedSurface(appSettings.uiTheme, cornerRadius: 999)
                }
                // Burst feature hidden — code intact, re-enable by restoring this button
                // Button(action: { addBurstOverlay(canvasHeight: imgSize.height) }) {
                //     Label("Burst", systemImage: "star.circle")
                //         .frame(maxWidth: .infinity)
                //         .padding(.vertical, 10)
                //         .background(Color(.secondarySystemBackground))
                //         .foregroundColor(.primary)
                //         .cornerRadius(10)
                // }
            }
            HStack(spacing: 8) {
                Button(action: {
                    selectedIndex = nil
                    selectedQRIndex = nil
                    selectedBurstIndex = nil
                    selectedGreetingsIndex = nil
                    wand.selectedID = nil
                    wand.isActive = true
                }) {
                    Label("Emoji", systemImage: firstAvailableSymbol("face.smiling", "smiley"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundColor(.primary)
                        .themedSurface(appSettings.uiTheme, cornerRadius: 999)
                }
                Button(action: {
                    if draft.qrOverlays.isEmpty {
                        addQROverlay()
                    } else {
                        selectedQRIndex = 0
                        selectedIndex = nil
                        selectedBurstIndex = nil
                        selectedGreetingsIndex = nil
                    }
                }) {
                    Label("Invisible Ink", systemImage: "eye.slash")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundColor(.primary)
                        .themedSurface(appSettings.uiTheme, cornerRadius: 999)
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 6)
    }

    // Style It is never reached without a photo already chosen on Choose
    // Photo (step 0 gates "Next" on it) — this is just a defensive fallback,
    // not a reachable empty state.
    @ViewBuilder
    private var emptyPhotoState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 60))
                .foregroundColor(.secondary)
            Text("No photo yet")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
    }

    // Bakes composedImage at the CANONICAL print resolution (2700x1800 /
    // 1800x2700), never at this step's own small live-viewport size — see
    // [[feedback_editor_print_sync_bitmap]]. Re-deriving the crop at the
    // small on-screen size and then stretching that low-res bitmap up to
    // print size later is exactly the "same formula at two scales" trap:
    // it's mathematically equivalent in theory but leaves composedImage's
    // correctness dependent on the live viewport's current geometry, and
    // produces a blurry low-res bake regardless. Baking once at a fixed
    // canonical size means every consumer (Preview, print, thumbnails)
    // sees the exact same bytes.
    private func rerenderComposedImage() {
        guard draft.image != nil else { return }
        let referenceSize: CGSize = draft.orientation == .landscape
            ? CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
            : CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
        draft.renderComposedImage(frameSize: imageAreaSize(in: referenceSize))
        rerenderSubjectCutoutComposedImage()
    }

    // Keeps subjectCutoutComposedImage (used by the print bake / any preview
    // built from PostcardFrontCanvas) baked at the same size/transform as
    // composedImage itself, any time either could have changed.
    private func rerenderSubjectCutoutComposedImage() {
        guard draft.image != nil else { return }
        let referenceSize: CGSize = draft.orientation == .landscape
            ? CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
            : CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
        draft.renderSubjectCutoutComposedImage(frameSize: imageAreaSize(in: referenceSize))
    }

    // "Put subject in front" toggle: tap once to segment the photo's main
    // subject and insert it as a locked layer above the Greetings banner;
    // tap again to remove it. No undo stack — this IS the undo, per user
    // direction. Silent no-op on segmentation failure (no subject found,
    // Vision error) — leaves the card exactly as it was, no error shown.
    private func toggleSubjectCutout() {
        if draft.subjectCutoutImage != nil {
            draft.subjectCutoutImage = nil
            draft.subjectCutoutComposedImage = nil
            return
        }
        guard !isGeneratingSubjectCutout, let source = draft.image else { return }
        isGeneratingSubjectCutout = true
        let filter = draft.filter
        DispatchQueue.global(qos: .userInitiated).async {
            let rawCutout = SubjectCutoutService.generateCutout(from: source)
            let filteredCutout = rawCutout.map { filter.apply(to: $0) }
            DispatchQueue.main.async {
                isGeneratingSubjectCutout = false
                // No banner (e.g. the quick-add sheet was cancelled while this
                // was still running) → nothing for the cutout to sit above.
                guard let filteredCutout, !draft.greetingsOverlays.isEmpty else { return }
                draft.subjectCutoutImage = filteredCutout
                rerenderSubjectCutoutComposedImage()
            }
        }
    }

    // Photo mosaic: the photo can be panned and shrunk freely (mirrored copies
    // fill whatever it doesn't cover); the only limit is how small it can get
    // before more than PhotoMosaic.maxTiles tiles would show.
    private func mosaicMinScale(imgSize: CGSize) -> CGFloat {
        guard let imageSize = draft.image?.size else { return 1 }
        return PhotoMosaic.minImageScale(canvas: imgSize, imageSize: imageSize)
    }

    // Scale to draw with right now, including a pinch in progress, never below
    // the mosaic limit.
    private func liveImageScale(imgSize: CGSize) -> CGFloat {
        max(mosaicMinScale(imgSize: imgSize), draft.imageScale * gestureScale)
    }

    private func clampScaleToMosaicLimit(imgSize: CGSize) {
        // No canvas size measured yet (onAppear runs before the first layout, so lastImgSize is
        // still .zero): minImageScale would answer 1 and wipe out a saved, shrunk photo's scale.
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let minScale = mosaicMinScale(imgSize: imgSize)
        if draft.imageScale < minScale { draft.imageScale = minScale }
    }

    private func updateCachedFilteredImage(_ overrideImage: UIImage? = nil) {
        guard let base = overrideImage ?? draft.image else { return }
        cachedFilteredImage = draft.filter.apply(to: base)
    }

    @ViewBuilder
    private func editPanel(imgSize: CGSize) -> some View {
        if let idx = selectedIndex, draft.textOverlays.indices.contains(idx) {
            TextOverlayEditPanel(
                overlay: Binding(
                    get: { draft.textOverlays.indices.contains(idx) ? draft.textOverlays[idx] : TextOverlay() },
                    set: { if draft.textOverlays.indices.contains(idx) { draft.textOverlays[idx] = $0 } }
                ),
                canvasSize: imgSize,
                focusOnAppear: draft.textOverlays[idx].id == newCaptionID,
                onDelete: { draft.textOverlays.remove(at: idx); selectedIndex = nil; newCaptionID = nil },
                onDone: { selectedIndex = nil; newCaptionID = nil }
            )
        } else if let idx = selectedQRIndex, draft.qrOverlays.indices.contains(idx) {
            QROverlayEditPanel(
                overlay: Binding(
                    get: { draft.qrOverlays.indices.contains(idx) ? draft.qrOverlays[idx] : QROverlay() },
                    set: { if draft.qrOverlays.indices.contains(idx) { draft.qrOverlays[idx] = $0 } }
                ),
                canvasSize: imgSize,
                printCanvasSize: printCanvasSize,
                classicBorder: draft.border == .whiteBorder,
                onDelete: { draft.qrOverlays.remove(at: idx); selectedQRIndex = nil },
                onDone: { selectedQRIndex = nil }
            )
        } else if let idx = selectedBurstIndex, draft.burstOverlays.indices.contains(idx) {
            BurstCaptionEditPanel(
                overlay: Binding(
                    get: { draft.burstOverlays.indices.contains(idx) ? draft.burstOverlays[idx] : BurstCaptionOverlay() },
                    set: { if draft.burstOverlays.indices.contains(idx) { draft.burstOverlays[idx] = $0 } }
                ),
                onDelete: { draft.burstOverlays.remove(at: idx); selectedBurstIndex = nil },
                onDone: { selectedBurstIndex = nil }
            )
        } else if let idx = selectedGreetingsIndex, draft.greetingsOverlays.indices.contains(idx) {
            GreetingsCaptionEditPanel(
                overlay: Binding(
                    get: { draft.greetingsOverlays.indices.contains(idx) ? draft.greetingsOverlays[idx] : GreetingsOverlay() },
                    set: { if draft.greetingsOverlays.indices.contains(idx) { draft.greetingsOverlays[idx] = $0 } }
                ),
                classicBorder: draft.border == .whiteBorder,
                isLandscape: draft.orientation == .landscape,
                isSubjectCutoutActive: draft.subjectCutoutImage != nil,
                isGeneratingSubjectCutout: isGeneratingSubjectCutout,
                onToggleSubjectCutout: { toggleSubjectCutout() },
                onDelete: {
                    draft.greetingsOverlays.remove(at: idx)
                    selectedGreetingsIndex = nil
                    // Deleting a badge that was just added also takes back the
                    // subject cutout that adding it started.
                    if greetingsStartedCutout {
                        draft.subjectCutoutImage = nil
                        draft.subjectCutoutComposedImage = nil
                        greetingsStartedCutout = false
                        rerenderComposedImage()
                    }
                },
                onDone: { selectedGreetingsIndex = nil; greetingsStartedCutout = false }
            )
        }
    }

    // Caption Size is stored in points at a reference canvas width. That width used to be
    // the on-screen photo width, so the same Size drew ~2x larger on an iPhone than on an
    // iPad. It is now a fixed per-orientation constant (the iPad's widths, 29Nov26), so a
    // given Size is the same fraction of the card on every device. Captions saved earlier
    // keep the width they were saved with, so they look unchanged.
    static let captionReferenceWidthPortrait: CGFloat = 884
    static let captionReferenceWidthLandscape: CGFloat = 1000

    @discardableResult
    private func addTextOverlay(canvasWidth: CGFloat, text: String, style: TextBgStyle, colors: CaptionColorPreset) -> UUID {
        let width = draft.orientation == .landscape
            ? Self.captionReferenceWidthLandscape
            : Self.captionReferenceWidthPortrait
        var overlay = TextOverlay(at: CGPoint(x: 0.5, y: 0.2), canvasWidth: width)
        overlay.text = text
        overlay.bgStyle = style
        overlay.textColor = colors.font
        overlay.bgColor = colors.background
        overlay.borderEnabled = colors.border
        overlay.borderUsesFontColor = colors.borderUsesFontColor

        // Fit the width to the entered phrase; stays auto-fit (re-fitting as the
        // text is edited) until the user drags the Width slider. Blank text
        // keeps the default width until something is typed.
        overlay.widthAutoFit = true
        overlay.autoFitWidth()

        // Placed on the card without opening the full edit panel — tapping the
        // caption on the card does that.
        draft.textOverlays.append(overlay)
        return overlay.id
    }

    // Same as pressing Save in whichever object editor is open.
    private func saveOpenEditor() {
        if selectedIndex != nil { selectedIndex = nil; newCaptionID = nil }
        if selectedQRIndex != nil { selectedQRIndex = nil }
        if selectedBurstIndex != nil { selectedBurstIndex = nil }
        if selectedGreetingsIndex != nil { selectedGreetingsIndex = nil; greetingsStartedCutout = false }
        if wand.isActive { wand.finish() }
    }

    private func addBurstOverlay(canvasHeight: CGFloat) {
        draft.burstOverlays.append(BurstCaptionOverlay(canvasHeight: canvasHeight))
        selectedBurstIndex = draft.burstOverlays.count - 1
        selectedIndex = nil
        selectedQRIndex = nil
        selectedGreetingsIndex = nil
    }

    // Only one Greetings badge is allowed per card — if one already exists,
    // tapping the control edits it instead of creating a second.
    // Existing badge: just selects it (opens the full panel). (A card has at
    // most one badge; a NEW one is created by addDefaultGreetings.)
    private func addGreetingsOverlay(imgSize: CGSize) {
        if draft.greetingsOverlays.isEmpty {
            var overlay = GreetingsOverlay()
            overlay.word = draft.senderNickname
            draft.greetingsOverlays.append(overlay)
            // A new banner can shrink the safe zone under an
            // already-positioned photo — re-clamp immediately.
            clampScaleToMosaicLimit(imgSize: imgSize)
            rerenderComposedImage()
        }
        selectedGreetingsIndex = 0
        selectedIndex = nil
        selectedQRIndex = nil
        selectedBurstIndex = nil
    }

    // MARK: Greetings (live on the card; the full edit panel is the only UI)

    private static let greetingsDefaultIntro = "greetings from"
    private static let greetingsDefaultMarquee = "CardDrop"

    // Greetings tapped with no badge yet: put the DEFAULT badge on the card
    // right away (yellow script, halo on, Tilt, "greetings from" /
    // "CardDrop"), start "Put subject in front", and open the edit panel,
    // which edits that badge live.
    private func addDefaultGreetings(imgSize: CGSize) {
        var overlay = GreetingsOverlay()
        overlay.word = Self.greetingsDefaultMarquee
        overlay.scriptText = Self.greetingsDefaultIntro
        overlay.fixedPosition = .left
        overlay.scriptColorChoice = .yellow
        overlay.haloEnabled = true
        draft.greetingsOverlays.append(overlay)
        rerenderComposedImage()

        greetingsStartedCutout = false
        if draft.subjectCutoutImage == nil && draft.image != nil {
            greetingsStartedCutout = true
            toggleSubjectCutout()
        }
        selectedGreetingsIndex = 0
        selectedIndex = nil
        selectedQRIndex = nil
        selectedBurstIndex = nil
    }

    private func addQROverlay() {
        draft.qrOverlays.append(QROverlay())
        selectedQRIndex = draft.qrOverlays.count - 1
        selectedIndex = nil
        selectedBurstIndex = nil
        selectedGreetingsIndex = nil
    }

    // The editor's text bubbles lay themselves out at this same size (see
    // TextOverlayItemView) — the exact border-inset image area CardRenderer
    // will bake at, for the current orientation/border — so the CoreText
    // layout pass measuring/wrapping text is identical in the editor and in
    // the final print, guaranteeing the wrap point can never drift between
    // the two. Mirrors CardRenderer.renderAndSave's frontSize exactly.
    private var printCanvasSize: CGSize {
        let printFrameSize = draft.orientation == .landscape
            ? CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
            : CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
        return imageAreaSize(in: printFrameSize)
    }

    private func imageAreaSize(in frameSize: CGSize) -> CGSize {
        draft.imageAreaSize(in: frameSize)
    }

    private func postcardFrameSize(availableSize: CGSize) -> CGSize {
        guard availableSize.width > 0, availableSize.height > 0 else { return .zero }
        let maxWidth  = availableSize.width  - 32
        // Now that Choose Photo (orientation/border toggles, filters,
        // From/To) is its own earlier step, this GeometryReader only needs
        // to reserve space for its own remaining chrome: the "Pinch to
        // zoom" hint row and the canvas's own top padding — plus headroom
        // for the step header above this view (back/forward arrows, title,
        // Close), which isn't part of this GeometryReader's measured size
        // at all. 120 mirrors the reserve ChoosePhotoStepView uses for the
        // equivalent (now-shared) situation. Not sized differently whether
        // or not an editor is open: the edit panel is a floating overlay
        // (see `body`), not something this frame reserves space for, so the
        // canvas never resizes when editing starts/stops.
        let maxHeight = availableSize.height - 120
        let ratio = draft.orientation.aspectRatio
        if ratio >= 1 {
            let w = min(maxWidth, maxHeight * ratio)
            return CGSize(width: w, height: w / ratio)
        } else {
            // Portrait is height-bound here (maxWidth / ratio is comfortably
            // larger than maxHeight on typical phone screens), so unlike
            // landscape it never benefits from the width side of this
            // min() — it's stuck at the same maxHeight landscape uses even
            // though it doesn't share landscape's width constraint. Boost it
            // 1/3 for portrait specifically so it isn't left needlessly
            // smaller than it has room to be.
            // On a wide, tall screen (iPad) the width limit is far larger, so
            // the boost alone made the card taller than the space it has and
            // cut off its bottom; never exceed the available height less the
            // "Pinch to zoom" row.
            let portraitMaxHeight = min(maxHeight * 4.0 / 3.0, availableSize.height - 50)
            let h = min(portraitMaxHeight, maxWidth / ratio)
            return CGSize(width: h * ratio, height: h)
        }
    }
}

// MARK: - Individual Item View

struct TextOverlayItemView: View {
    @Binding var overlay: TextOverlay
    let canvasSize: CGSize
    // The border-inset print-resolution canvas size for the current
    // orientation/border (see TextOverlayStepView.printCanvasSize).
    let printCanvasSize: CGSize
    var classicBorder: Bool = false    // Classic border: safe zone is the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)
    // True while any editing UI (caption sheet/panel etc.) is open. When it
    // closes, a caption that was resized into the safe zone snaps back inside.
    var controlsOpen: Bool = false
    var onMovingChanged: (Bool) -> Void = { _ in }
    let onSelect: () -> Void

    @GestureState private var liveDragPosition: CGPoint? = nil

    // Lays the bubble out at the SAME absolute point size the print bake
    // will use (TextOverlayBubbleView), then scales the whole result back
    // down to fit the live editor canvas — this is what guarantees the two
    // can never wrap text differently (see TextOverlayBubbleView's doc
    // comment for why that matters).
    private var fontScale: CGFloat {
        overlay.canvasWidth > 0 ? printCanvasSize.width / overlay.canvasWidth : 1
    }
    private var displayScale: CGFloat {
        printCanvasSize.width > 0 ? canvasSize.width / printCanvasSize.width : 1
    }

    // The front print canvas is always baked at a fixed 300 DPI (see
    // CardRenderer.frontLongSideBleed / frontShortSideBleed), so 1/2" from the
    // bleed edge (1/4" inside the 1/4"-from-bleed safe zone) is a
    // constant number of print-canvas points regardless of orientation or
    // border style; converting through displayScale lands it in editor
    // points without needing to know the physical card size here.
    // Classic border: the border already clears the card edge, so the safe zone is 5% of the
    // photo (the area inside the border).
    private var safeInset: CGFloat {
        classicBorder ? PostcardDraft.classicSafeZoneFraction * canvasSize.width : (0.5 * 300) * displayScale
    }

    // The bubble's true footprint (box/speech/thought background + padding,
    // not just the text glyphs), at the same print-canvas scale
    // TextOverlayBubbleView itself lays out at (fontScale/boxWidth). This is
    // computed analytically — mirroring TextOverlayBubbleView's own padding
    // math exactly — rather than measured live via GeometryReader, because a
    // GeometryReader/PreferenceKey round-trip lags a render cycle behind the
    // drag and was leaving the clamp using a stale/zero size, letting the
    // visible box cross the boundary while only the text (near the center
    // point) stayed inside.
    private var containerSize: CGSize {
        let boxWidth = overlay.normalizedWidth * printCanvasSize.width
        // Arced caption: its bent footprint, not the straight text box.
        if let arcLayout = overlay.arcLayout(boxWidth: boxWidth, scale: fontScale,
                                             haloMargin: overlay.arcHaloMargin(scale: fontScale)) {
            return arcLayout.size
        }
        let scaledFontSize = min(overlay.fontSize, 120) * fontScale
        let uiFont = UIFont(name: overlay.resolvedFontName, size: scaledFontSize)
            ?? UIFont.systemFont(ofSize: scaledFontSize)

        let basePadH: CGFloat
        let basePadV: CGFloat
        switch overlay.bgStyle {
        case .thought:      basePadH = 2 * fontScale;  basePadV = 2 * fontScale
        case .box:          basePadH = 24 * fontScale; basePadV = 12 * fontScale
        case .speech:       basePadH = 15 * fontScale; basePadV = 12 * fontScale
        case .rectangle:    basePadH = 12 * fontScale; basePadV = 12 * fontScale
        case .none:         basePadH = 5 * fontScale + overlay.glyphOverhang(scale: fontScale); basePadV = 4 * fontScale + overlay.glyphOverhang(scale: fontScale) * 0.75
        }
        let cloudExtra: CGFloat = (overlay.bgStyle == .thought ? 2 : 0) * fontScale
        let tailHeight = overlay.tailReserve(boxWidth: boxWidth, scale: fontScale)

        let displayText = overlay.text.isEmpty ? " " : overlay.text
        let bounding = (displayText as NSString).boundingRect(
            with: CGSize(width: boxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: uiFont, .kern: overlay.effectiveSpacing * fontScale],
            context: nil
        )

        // Mirrors TextOverlayBubbleView's proportional oval/cloud padding.
        let extra = overlay.bubbleExtraPadding(boxWidth: boxWidth, scale: fontScale)
        // Container text is laid out by arcLayout (see TextOverlayBubbleView.containerText).
        let textHeight: CGFloat = overlay.arcLayout(boxWidth: boxWidth, scale: fontScale, haloMargin: 0, inContainer: true)
            .map { ceil($0.size.height) } ?? ceil(overlay.tightenedHeight(bounding.height, font: uiFont))
        return CGSize(
            width:  boxWidth + 2 * (basePadH + cloudExtra + extra.width),
            height: textHeight + 2 * (basePadV + cloudExtra + extra.height) + tailHeight
        )
    }

    // Half the width/height (on screen) of the VISIBLE shape once rotated, so a tilted caption
    // can reach the safe line as closely as an upright one. Uses the real outline, not the
    // upright box around the tilted box (whose empty corners stuck out past the letters):
    //  - no container: the letters' own area (no padding, no halo margin)
    //  - pill (.box): a stadium, a segment plus its round end caps
    //  - thought bubble: an ellipse
    //  - speech bubble: its traced outline (oval + tail), tilted
    //  - rectangle: the full box (its corners are real)
    private func rotatedHalfExtents() -> (CGFloat, CGFloat) {
        let rad = CGFloat(overlay.rotation) * .pi / 180
        let c = abs(cos(rad)), sn = abs(sin(rad))
        var w = containerSize.width, h = containerSize.height
        if overlay.bgStyle == .none {
            let boxWidth = overlay.normalizedWidth * printCanvasSize.width
            let margin = overlay.arcHaloMargin(scale: fontScale)
            if let arc = overlay.arcLayout(boxWidth: boxWidth, scale: fontScale, haloMargin: margin) {
                w = max(arc.size.width - 2 * margin, 0)
                h = max(arc.size.height - 2 * margin, 0)
            }
        }
        let halfW = w * displayScale / 2
        let halfH = h * displayScale / 2
        switch overlay.bgStyle {
        case .box:
            // Stadium: radius = the shorter half-side; the straight part runs along the longer axis.
            let r = min(halfW, halfH)
            if halfW >= halfH {
                let seg = halfW - r
                return (seg * c + r, seg * sn + r)
            } else {
                let seg = halfH - r
                return (seg * sn + r, seg * c + r)
            }
        case .thought:
            return (sqrt(halfW * halfW * c * c + halfH * halfH * sn * sn),
                    sqrt(halfW * halfW * sn * sn + halfH * halfH * c * c))
        case .speech:
            // The traced oval-plus-tail outline itself, tilted: its real extent, tail included
            // (the tail is on one side, so use the larger reach on each axis).
            let rect = CGRect(x: -halfW, y: -halfH, width: halfW * 2, height: halfH * 2)
            let outline = SpeechBubbleShape(tailPosition: overlay.tailHPosition, tailOnBottom: !overlay.tailFlippedV)
                .path(in: rect).cgPath
            var rot = CGAffineTransform(rotationAngle: rad)
            guard let tilted = outline.copy(using: &rot) else { return (halfW * c + halfH * sn, halfW * sn + halfH * c) }
            let b = tilted.boundingBoxOfPath
            return (max(abs(b.minX), abs(b.maxX)), max(abs(b.minY), abs(b.maxY)))
        default:
            return (halfW * c + halfH * sn, halfW * sn + halfH * c)
        }
    }

    // Hard-stops `proposed` (an absolute center point in canvasSize's
    // coordinate space) so the bubble's true, rotated edge never crosses the
    // 1/4" safe boundary. Called live on every drag frame, not just on
    // release, so the object physically can't be dragged past the line.
    private func clamped(_ proposed: CGPoint) -> CGPoint {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return proposed }

        // containerSize is at print-canvas scale (same space TextOverlayBubbleView
        // itself lays out at), so it must be scaled by displayScale here to
        // get the actual on-screen size.
        let (boundHalfW, boundHalfH) = rotatedHalfExtents()

        let minX = safeInset + boundHalfW
        let maxX = canvasSize.width - safeInset - boundHalfW
        let minY = safeInset + boundHalfH
        let maxY = canvasSize.height - safeInset - boundHalfH

        // If the bubble is too big to fit within the boundary on an axis,
        // just center it on that axis instead of leaving it stuck against
        // one side.
        return CGPoint(
            x: minX <= maxX ? max(minX, min(maxX, proposed.x)) : canvasSize.width / 2,
            y: minY <= maxY ? max(minY, min(maxY, proposed.y)) : canvasSize.height / 2
        )
    }

    var body: some View {
        let displayPosition = liveDragPosition ?? CGPoint(
            x: overlay.normalizedPosition.x * canvasSize.width,
            y: overlay.normalizedPosition.y * canvasSize.height
        )

        TextOverlayBubbleView(
            overlay: overlay,
            scale: fontScale,
            boxWidth: overlay.normalizedWidth * printCanvasSize.width
        )
        // The whole bubble area takes touches, even with a clear fill and no
        // text (otherwise a transparent empty bubble can't be grabbed again).
        .contentShape(Rectangle())
        .scaleEffect(displayScale)
        .rotationEffect(Angle(degrees: overlay.rotation))
        .position(x: displayPosition.x, y: displayPosition.y)
        .gesture(
            DragGesture()
                .updating($liveDragPosition) { value, state, _ in
                    let proposed = CGPoint(
                        x: overlay.normalizedPosition.x * canvasSize.width  + value.translation.width,
                        y: overlay.normalizedPosition.y * canvasSize.height + value.translation.height
                    )
                    state = clamped(proposed)
                }
                .onEnded { value in
                    guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                    let proposed = CGPoint(
                        x: overlay.normalizedPosition.x * canvasSize.width  + value.translation.width,
                        y: overlay.normalizedPosition.y * canvasSize.height + value.translation.height
                    )
                    let result = clamped(proposed)
                    overlay.normalizedPosition = CGPoint(
                        x: result.x / canvasSize.width,
                        y: result.y / canvasSize.height
                    )
                }
        )
        .onTapGesture { onSelect() }
        .onChange(of: liveDragPosition != nil) { _, moving in onMovingChanged(moving) }
        .onChange(of: controlsOpen) { wasOpen, isOpen in
            guard wasOpen, !isOpen, canvasSize.width > 0, canvasSize.height > 0 else { return }
            let current = CGPoint(x: overlay.normalizedPosition.x * canvasSize.width,
                                  y: overlay.normalizedPosition.y * canvasSize.height)
            let snapped = clamped(current)
            guard abs(snapped.x - current.x) > 0.5 || abs(snapped.y - current.y) > 0.5 else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                overlay.normalizedPosition = CGPoint(x: snapped.x / canvasSize.width,
                                                     y: snapped.y / canvasSize.height)
            }
        }
    }
}

// MARK: - Edit Panel

struct TextOverlayEditPanel: View {
    @Binding var overlay: TextOverlay
    let canvasSize: CGSize
    var focusOnAppear: Bool = false
    var onDelete: () -> Void
    var onDone: () -> Void

    @FocusState private var textFocused: Bool
    private let charLimit = 60   // was 40 until 24Nov26

    // Same bounds the old on-canvas resize handle enforced (min ~80pt wide,
    // max 92% of the canvas).
    private var widthRange: ClosedRange<Double> {
        // Uses the caption's own reference width (fixed per orientation for new captions),
        // not the on-screen width, so the narrowest container is the same fraction of the
        // card on an iPhone and an iPad.
        let ref = overlay.canvasWidth > 0 ? overlay.canvasWidth : canvasSize.width
        guard ref > 0 else { return 0.1...0.92 }
        let minFraction = min(0.92, Double(80 / ref))
        return minFraction...0.92
    }

    // The container style icons (None / bubbles / boxes), shared by both
    // layouts of the icons row.
    @ViewBuilder
    private var containerStyleButtons: some View {
        ForEach(TextBgStyle.displayOrder, id: \.self) { style in
            Button(action: { overlay.bgStyle = style }) {
                Image(systemName: style.systemImage)
                    .font(.system(size: 15))
                    .frame(width: 34, height: 30)
                    .background(overlay.bgStyle == style ? Color.accentColor : Color(.secondarySystemBackground))
                    .foregroundColor(overlay.bgStyle == style ? .white : .primary)
                    .cornerRadius(999)
            }
        }
    }

    // Left / center / right icons for a containerless straight caption (drawn like the B and I
    // buttons). Self-explanatory, so no label. Shown on the container-icons row, at its right.
    @ViewBuilder
    private var alignButtons: some View {
        ForEach(CaptionAlignment.allCases, id: \.self) { choice in
            Button(action: { overlay.alignment = choice }) {
                Image(systemName: choice.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 30)
                    .background(overlay.alignment == choice ? Color.accentColor : Color(.secondarySystemBackground))
                    .foregroundColor(overlay.alignment == choice ? .white : .primary)
                    .cornerRadius(999)
            }
        }
    }

    // Small round button at the end of a slider that snaps it back (Rotate to level, Arc to flat).
    private func resetButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 28)
                .background(Color(.secondarySystemBackground))
                .foregroundColor(.primary)
                .cornerRadius(999)
        }
        .accessibilityLabel(label)
    }

    var body: some View {

        VStack(alignment: .leading, spacing: 10) {

            // Row 1: Full-width text box with char cap
            ZStack(alignment: .topLeading) {
                if overlay.text.isEmpty {
                    Text("Your text")
                        .foregroundColor(Color(.placeholderText))
                        .padding(.horizontal, 5)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $overlay.text)
                    .lineSpacing(-4)                        // tighter lines so three fit (a guess: negative spacing)
                    .frame(minHeight: 96, maxHeight: 96)    // three lines (hard line breaks are allowed)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.never)    // captions are typed as written, no automatic capitals
                    .focused($textFocused)
                    .onKeyPress(.tab) { .handled }
                    .onChange(of: overlay.text) { _, new in
                        if new.count > charLimit { overlay.text = String(new.prefix(charLimit)) }
                        if overlay.widthAutoFit { overlay.autoFitWidth() }
                        else if !overlay.widthSetByHand { overlay.widenToFit() }
                    }
            }
            .padding(4)
            .background(Color(.secondarySystemBackground))
            .cornerRadius(8)
            .overlay(alignment: .bottomTrailing) {
                Text("\(overlay.text.count)/\(charLimit)")
                    .font(.caption2)
                    .foregroundColor(overlay.text.count >= charLimit ? .red : .secondary)
                    .padding(4)
            }

            // Row 2: Font picker
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(TextOverlay.availableFonts, id: \.name) { f in
                        Button(action: { overlay.fontName = f.name }) {
                            Text(f.displayName)
                                .font(.custom(TextOverlay.resolvedFontName(base: f.name, bold: overlay.isBold, italic: overlay.isItalic), size: 13))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(overlay.fontName == f.name ? Color.accentColor : Color(.secondarySystemBackground))
                                .foregroundColor(overlay.fontName == f.name ? .white : .primary)
                                .cornerRadius(999)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }

            // Row 3: text color, Size slider, Bold, Italic
            HStack(spacing: 10) {
                SwatchColorPicker(selection: $overlay.textColor)
                Text("Size").font(.caption).foregroundColor(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(overlay.fontSize) },
                        set: { overlay.fontSize = CGFloat($0) }
                    ),
                    in: 32...120, step: 1
                )
                Button(action: { overlay.isBold.toggle() }) {
                    Text("B")
                        .font(.custom("Georgia-Bold", size: 16))
                        .frame(width: 34, height: 30)
                        .background(overlay.isBold ? Color.accentColor : Color(.secondarySystemBackground))
                        .foregroundColor(overlay.isBold ? .white : .primary)
                        .cornerRadius(999)
                }
                Button(action: { overlay.isItalic.toggle() }) {
                    Text("I")
                        .font(.custom("Georgia-Italic", size: 16))
                        .frame(width: 34, height: 30)
                        .background(overlay.isItalic ? Color.accentColor : Color(.secondarySystemBackground))
                        .foregroundColor(overlay.isItalic ? .white : .primary)
                        .cornerRadius(999)
                }
                if overlay.bgStyle == .none {
                    // Roundabout: black -> white -> off. The dot shows the halo
                    // color; grey with no dot is off.
                    Button(action: { overlay.cycleHalo() }) {
                        HStack(spacing: 5) {
                            Text("Halo")
                            if overlay.haloEnabled {
                                Circle()
                                    .fill(overlay.haloColor)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(Color.gray.opacity(0.7), lineWidth: 1))
                            }
                        }
                    }
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 16)
                        .frame(height: 30)
                        .background(overlay.haloEnabled ? Color.accentColor : Color(.secondarySystemBackground))
                        .foregroundColor(overlay.haloEnabled ? .white : .primary)
                        .cornerRadius(999)
                }
            }

            // Row: Border (with a container only). Halo (Float only) now sits
            // after Italic in the Size row; its color is automatic (see
            // TextOverlay.haloColor).
            if overlay.bgStyle != .none {
                HStack(spacing: 8) {
                    // Segmented control (same one as the Write step's phrase
                    // filter): Black / Off / Match (border matches the font
                    // color) — maps onto borderEnabled + borderUsesFontColor.
                    Text("Border").font(.caption).foregroundColor(.secondary)
                    CompactSegmentedControl(
                        options: ["Black", "Off", "Match"],
                        selection: Binding(
                            get: {
                                !overlay.borderEnabled ? "Off"
                                    : (overlay.borderUsesFontColor ? "Match" : "Black")
                            },
                            set: { choice in
                                switch choice {
                                case "Off":
                                    overlay.borderEnabled = false
                                case "Match":
                                    overlay.borderEnabled = true
                                    overlay.borderUsesFontColor = true
                                default:
                                    overlay.borderEnabled = true
                                    overlay.borderUsesFontColor = false
                                }
                            }
                        )
                    )
                }
            }

            // Row 4: BG controls, color, mirror. Float (no container): a plain
            // row — the icons plus the Rotate slider. With a container: one
            // scrollable strip (tail buttons make it too wide for a slider).
            if overlay.bgStyle == .none {
                // Containers left-justified; the align controls (straight captions only) at the right.
                HStack(spacing: 8) {
                    containerStyleButtons
                    Spacer(minLength: 8)
                    if overlay.arc == 0 { alignButtons }
                }
                .padding(.horizontal, 2)
            } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // Background color first, before the container icons.
                    SwatchColorPicker(selection: $overlay.bgColor)

                    containerStyleButtons

                    if overlay.bgStyle == .speech || overlay.bgStyle == .thought {
                        Divider().frame(height: 24)

                        // Left/right: speech only — thought bubbles have no
                        // left/right tail control, always dead center.
                        // Cycles left → right → left in an endless loop on
                        // each tap — never highlighted, since there's no
                        // single "active" state to indicate.
                        if overlay.bgStyle == .speech {
                            Button(action: { overlay.tailHPosition = overlay.tailHPosition.next }) {
                                Image(systemName: "arrow.left.and.right")
                                    .font(.system(size: 14))
                                    .frame(width: 34, height: 30)
                                    .background(Color(.secondarySystemBackground))
                                    .foregroundColor(.primary)
                                    .cornerRadius(999)
                            }
                        }

                        // Up/down: both styles — top vs bottom tail.
                        Button(action: { overlay.tailFlippedV.toggle() }) {
                            Image(systemName: "arrow.up.and.down")
                                .font(.system(size: 14))
                                .frame(width: 34, height: 30)
                                .background(Color(.secondarySystemBackground))
                                .foregroundColor(.primary)
                                .cornerRadius(999)
                        }
                    }

                    // Rectangle only: left / center / right justification.
                    if overlay.bgStyle == .rectangle {
                        Divider().frame(height: 24)
                        alignButtons
                    }

                    // (Background color now leads this strip, and the Border
                    // toggle lives on its own row above.)
                }
                .padding(.horizontal, 2)
            }
            }

            // Rows: Width | Rotate, then Save + trash | Arc. Each row is two equal halves, and the labels
            // start at the same left edge, so the Arc control sits under the Rotate control (each slider begins right after its own label, with no gap). Rotate
            // and Arc each end in a reset button (snaps back to level / flat). Captions with a
            // container have no Arc, so the right half of the last row is empty there.
            // (Replaces the old on-canvas resize/rotate drag handles.)
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text("Width").font(.caption).foregroundColor(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Slider(
                        value: Binding(
                            get: { Double(overlay.normalizedWidth) },
                            set: {
                                // Never wider than the longest line needs (snaps back).
                                var w = CGFloat($0)
                                if overlay.bgStyle == .none, let fit = overlay.fittedWidthFraction() { w = min(w, max(fit, CGFloat(widthRange.lowerBound))) }
                                overlay.normalizedWidth = w
                                overlay.widthAutoFit = false   // user chose a width — stop auto-fitting
                                overlay.widthSetByHand = true
                            }
                        ),
                        in: widthRange
                    )
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Text("Rotate").font(.caption).foregroundColor(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Slider(
                        value: Binding(
                            get: { overlay.rotation },
                            set: { overlay.rotation = $0 }
                        ),
                        in: -180...180
                    )
                    resetButton("Level") { overlay.rotation = 0 }
                }
                .frame(maxWidth: .infinity)
            }

            // Lines (left) and Spacing (right): every caption style.
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Text("Lines").font(.caption).foregroundColor(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Slider(
                        value: Binding(
                            get: { overlay.lineSpacing },
                            set: { overlay.lineSpacing = $0 }
                        ),
                        in: TextOverlay.lineSpacingRange
                    )
                    resetButton("Default line spacing") { overlay.lineSpacing = TextOverlay.defaultLineSpacing }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Text("Spacing").font(.caption).foregroundColor(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Slider(
                        value: Binding(
                            get: { overlay.spacing },
                            set: { overlay.spacing = $0 }
                        ),
                        in: 0...30
                    )
                    resetButton("Normal spacing") { overlay.spacing = 0 }
                }
                .frame(maxWidth: .infinity)
            }

            // Arc: containerless captions only.
            if overlay.bgStyle == .none {
                HStack(spacing: 14) {
                    HStack(spacing: 8) {
                        Text("Arc").font(.caption).foregroundColor(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Slider(
                            value: Binding(
                                get: { overlay.arc },
                                set: { overlay.arc = $0 }
                            ),
                            in: -100...100
                        )
                        resetButton("Flat") { overlay.arc = 0 }
                    }
                    .frame(maxWidth: .infinity)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }

            // Save and trash.
            HStack(spacing: 8) {
                Button("Save", action: onDone)
                    .savePill()

                Button(action: onDelete) {
                    Image(systemName: "trash").foregroundColor(.red)
                }
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
        .onAppear { if focusOnAppear { textFocused = true } }
        // Anything that changes the text's rendered width re-fits it, unless
        // the user has set the width by hand (widthAutoFit cleared).
        .onChange(of: overlay.fontName) { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
        .onChange(of: overlay.fontSize) { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
        .onChange(of: overlay.lineSpacing) { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
        .onChange(of: overlay.spacing)  { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
        .onChange(of: overlay.isBold)   { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
        .onChange(of: overlay.isItalic) { _, _ in if overlay.widthAutoFit { overlay.autoFitWidth() } else { overlay.widenToFit() } }
    }
}

// MARK: - QR Overlay Item View

struct QROverlayItemView: View {
    @Binding var overlay: QROverlay
    let canvasSize: CGSize
    let printCanvasSize: CGSize
    var classicBorder: Bool = false    // Classic border: corner inset is the shared safe-zone share of the photo (PostcardDraft.classicSafeZoneFraction)
    let isSelected: Bool
    let onSelect: () -> Void

    @GestureState private var dragOffset: CGSize = .zero
    @State private var qrImage: UIImage? = nil

    private var size: CGFloat {
        QROverlay.fixedNormalizedSize * min(canvasSize.width, canvasSize.height)
    }

    var body: some View {
        Group {
            if let img = qrImage {
                Image(uiImage: img)
                    .interpolation(.none)
                    .resizable()
            } else {
                Color.white.opacity(0.85)
                    .overlay(Image(systemName: "qrcode")
                        .font(.largeTitle)
                        .foregroundColor(.black.opacity(0.3)))
            }
        }
        .frame(width: size, height: size)
        .cornerRadius(4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 1.5)
                .padding(-2)
        )
        .position(
            x: overlay.normalizedPosition.x * canvasSize.width  + dragOffset.width,
            y: overlay.normalizedPosition.y * canvasSize.height + dragOffset.height
        )
        .gesture(
            DragGesture()
                .updating($dragOffset) { value, state, _ in state = value.translation }
                .onEnded { value in
                    guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                    let nx = overlay.normalizedPosition.x + value.translation.width  / canvasSize.width
                    let ny = overlay.normalizedPosition.y + value.translation.height / canvasSize.height
                    var updated = overlay
                    updated.normalizedPosition = CGPoint(x: max(0, min(1, nx)), y: max(0, min(1, ny)))
                    updated.snapToNearestCorner(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
                    overlay = updated
                }
        )
        .onTapGesture { onSelect() }
        .onChange(of: overlay.content) { _, _ in generateQR() }
        .onAppear {
            guard canvasSize.width > 0, canvasSize.height > 0 else { generateQR(); return }
            var updated = overlay
            updated.snapToNearestCorner(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
            overlay = updated
            generateQR()
        }
    }

    private func generateQR() {
        guard !overlay.content.isEmpty,
              let data = overlay.content.data(using: .utf8) else { qrImage = nil; return }
        Task.detached(priority: .utility) {
            let filter = CIFilter.qrCodeGenerator()
            filter.setValue(data, forKey: "inputMessage")
            filter.setValue("M",  forKey: "inputCorrectionLevel")
            guard let output = filter.outputImage else { return }
            let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
            let ctx = CIContext()
            guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return }
            let img = UIImage(cgImage: cg)
            await MainActor.run { qrImage = img }
        }
    }
}

// MARK: - QR Overlay Edit Panel

struct QROverlayEditPanel: View {
    @Binding var overlay: QROverlay
    let canvasSize: CGSize
    let printCanvasSize: CGSize
    var classicBorder: Bool = false
    var onDelete: () -> Void
    var onDone: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Done, Delete, corner-move buttons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("Save", action: onDone)
                        .savePill()

                    Button(action: onDelete) {
                        Image(systemName: "trash").foregroundColor(.red)
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())

                    Divider().frame(height: 24)

                    Text("Move").font(.caption).foregroundColor(.secondary)

                    Button(action: {
                        var updated = overlay
                        updated.flipHorizontal(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
                        overlay = updated
                    }) {
                        Image(systemName: "arrow.left.and.right")
                            .font(.system(size: 14))
                            .frame(width: 34, height: 30)
                            .background(Color(.secondarySystemBackground))
                            .foregroundColor(.primary)
                            .cornerRadius(999)
                    }

                    Button(action: {
                        var updated = overlay
                        updated.flipVertical(canvasSize: canvasSize, printCanvasSize: printCanvasSize, classicBorder: classicBorder)
                        overlay = updated
                    }) {
                        Image(systemName: "arrow.up.and.down")
                            .font(.system(size: 14))
                            .frame(width: 34, height: 30)
                            .background(Color(.secondarySystemBackground))
                            .foregroundColor(.primary)
                            .cornerRadius(999)
                    }
                }
                .padding(.horizontal, 2)
            }

            // Row 2: Text input
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        // Two rows high; long text wraps inside the box.
                        TextField("Secret message or URL…", text: $overlay.userInputText, axis: .vertical)
                            .lineLimit(2, reservesSpace: true)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .onChange(of: overlay.userInputText) { _, new in
                                // A secret message is a single line of text: Return just becomes a space.
                                if new.contains("\n") {
                                    overlay.userInputText = new.replacingOccurrences(of: "\n", with: " ")
                                    return
                                }
                                if new.count > 75 {
                                    overlay.userInputText = String(new.prefix(75))
                                }
                                overlay.content = new.isEmpty ? QROverlay.defaultContent : new
                            }
                        Text("\(overlay.userInputText.count)/75")
                            .font(.caption)
                            .foregroundColor(overlay.userInputText.count >= 75 ? .red : .secondary)
                            .monospacedDigit()
                    }
                    Text("Recipients scan with their iPhone camera to reveal the hidden message.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(.systemBackground))
        .onAppear { focused = true }
    }
}

#Preview {
    TextOverlayStepView(draft: PostcardDraft(), onNext: {})
}
