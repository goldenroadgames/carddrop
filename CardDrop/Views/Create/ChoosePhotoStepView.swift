import SwiftUI
import Combine
import UniformTypeIdentifiers

// The print-quality thresholds live in PostcardDraft (isImageLowResolutionForPrint),
// shared with the warning shown again when the user taps Mail Real Postcard.

private extension View {
    // .shadow()'s blur always scales with radius — there's no hard-edge
    // option there. For a crisp outline instead, stack radius-0 shadows
    // offset in rings of 8 directions: dense near the letters fills the
    // counters of open letters (e, o, p, s...) solid black; the outer
    // ring sets the halo's thickness.
    func blackHalo() -> some View {
        self
            .foregroundColor(Color(red: 1.0, green: 0.886, blue: 0.118))
            // The 12 radius-0 shadows below made the black outline. Switched off
            // now that the label sits on a black pill; kept in case that changes.
            // .shadow(color: .black, radius: 0, x: 0.35, y: 0.35)
            // .shadow(color: .black, radius: 0, x: -0.35, y: 0.35)
            // .shadow(color: .black, radius: 0, x: 0.35, y: -0.35)
            // .shadow(color: .black, radius: 0, x: -0.35, y: -0.35)
            // .shadow(color: .black, radius: 0, x: 0.85, y: 0)
            // .shadow(color: .black, radius: 0, x: -0.85, y: 0)
            // .shadow(color: .black, radius: 0, x: 0, y: 0.85)
            // .shadow(color: .black, radius: 0, x: 0, y: -0.85)
            // .shadow(color: .black, radius: 0, x: 0.6, y: 0.6)
            // .shadow(color: .black, radius: 0, x: -0.6, y: 0.6)
            // .shadow(color: .black, radius: 0, x: 0.6, y: -0.6)
            // .shadow(color: .black, radius: 0, x: -0.6, y: -0.6)
    }
}

// MARK: - Step 0: Choose Photo
//
// Split back out from Style It (which had absorbed this, orientation/border,
// and From/To into one merged step). Top to bottom: From/To fields, then the
// "safe zone" (pinch/drag hint, photo canvas, "Choose a Different Photo"
// link) sized by its own GeometryReader, then the Landscape/Portrait and
// Borderless/Classic toggles below that, then "Next: Style It" pinned at the
// bottom as usual. Orientation/Border toggles here never need to rebaseline
// any text overlay (unlike the equivalent toggles used to when they lived in
// Style It) because no text overlay can exist yet this early in the flow.
struct ChoosePhotoStepView: View {
    @ObservedObject var draft: PostcardDraft
    var onNext: () -> Void

    @State private var showGetInspired = false
    @State private var isPickerPresented = false
    @State private var isCameraPresented = false
    @State private var isFileImporterPresented = false
    @State private var isModerating = false
    @State private var pendingLowResImage: UIImage? = nil
    @State private var showLowResAlert = false
    @State private var flaggedCategories: [String] = []
    @State private var flaggedWarning: String? = nil
    @State private var showModerationAlert = false
    @State private var showUnavailableAlert = false
    @State private var cachedFilteredImage: UIImage? = nil
    @State private var filterThumbnails: [PostcardFilter: UIImage] = [:]
    @State private var filterThumbnailsSourceImage: UIImage? = nil

    private let filmstripHeight: CGFloat = 92

    @State private var nicknameSyncTask: Task<Void, Never>?
    @State private var showToContactPicker = false
    @State private var contactPickedNickname: String?

    // Live pinch-to-zoom / drag-to-reposition deltas, applied on top of the
    // raw photo (draft.image) before committing into draft.imageScale/
    // imageOffset and re-baking draft.composedImage on gesture end.
    @GestureState private var gestureScale: CGFloat = 1.0
    @GestureState private var gestureDrag: CGSize = .zero

    private var hasStarted: Bool { draft.image != nil }

    private var usedContactPickerForTo: Bool {
        contactPickedNickname != nil && contactPickedNickname == draft.recipientNickname
    }

    var body: some View {
        VStack(spacing: 0) {
            if draft.image == nil {
                takePhotoSection
            }

            if draft.image != nil {
                fromToRow
                Divider()
            }

            GeometryReader { geo in
                let frameSize = postcardFrameSize(availableSize: geo.size)
                let imgSize   = imageAreaSize(in: frameSize)

                Group {
                    if draft.image == nil {
                        emptyPhotoState
                    } else {
                        safeZoneContent(frameSize: frameSize, imgSize: imgSize)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            if draft.image != nil {
                Divider()

                // Filters — first control below the safe zone, above the
                // Landscape/Portrait toggle.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(PostcardFilter.pickerCases, id: \.self) { filter in
                            ZStack {
                                Color.clear.frame(width: 64, height: 64)
                                if let thumb = filterThumbnails[filter] {
                                    FilterThumbnailView(
                                        thumbnail: thumb,
                                        filter: filter,
                                        isSelected: draft.filter == filter
                                    ) {
                                        draft.filter = filter
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .padding(.top, 4)
                .frame(height: filmstripHeight)
                .background(Color(.systemBackground))

                Divider()

                VStack(spacing: 4) {
                    SlidingTogglePill(
                        options: [(PostcardOrientation.landscape, "Landscape"), (.portrait, "Portrait")],
                        selection: draft.orientation,
                        weight: .semibold
                    ) { option in
                        draft.orientation = option
                        draft.imageScale = 1.0
                        draft.imageOffset = .zero
                        rerenderComposedImage()
                    }

                    SlidingTogglePill(
                        options: [(PostcardBorder.fullBleed, "Borderless"), (.whiteBorder, "Classic")],
                        selection: draft.border,
                        weight: .semibold
                    ) { option in
                        draft.border = option
                        rerenderComposedImage()
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if draft.image != nil {
                VStack(spacing: 0) {
                    Divider()
                    Button(action: onNext) {
                        Text("Next: Style It")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(hasStarted ? Color.brandBlue : Color.gray)
                            .foregroundColor(.white)
                            .cornerRadius(999)
                    }
                    .disabled(!hasStarted)
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .background(Color(uiColor: .systemBackground))
            }
        }
        .onAppear {
            // DraftManager.load(_:) restores imageScale/imageOffset from the
            // saved snapshot but always reconstructs composedImage as nil
            // (it isn't persisted to disk) — re-bake immediately so a
            // reopened draft's crop matches its saved position right away.
            rerenderComposedImage()
            updateCachedFilteredImage()
            updateFilterThumbnailsIfNeeded()
            // Auto-open the library picker the first time this step is
            // reached with no photo yet — safe to do now (unlike before
            // takePhotoSection existed) because the picker sheet stops at
            // .fraction(0.78), leaving "Take a Photo"/"Import a
            // File"/"Choose Photo" above it visible and tappable if the
            // user dismisses without picking.
            if draft.image == nil {
                isPickerPresented = true
            }
        }
        .task {
            if draft.senderNickname.isEmpty, let saved = await UserService.fetchSenderNickname(), !saved.isEmpty {
                draft.senderNickname = saved
            }
        }
        .onChange(of: draft.filter) { _, _ in updateCachedFilteredImage() }
        .onReceive(draft.$composedImage) { _ in updateFilterThumbnailsIfNeeded() }
        .onReceive(draft.$image) { newImage in
            // @Published's publisher fires from willSet — draft.image itself
            // hasn't been updated to the new value yet at this point, so use
            // the value the publisher actually delivers instead of
            // re-reading (stale) draft.image. This was the reason filter
            // thumbnails didn't appear until leaving and re-entering this
            // step after first choosing a photo: this call used to read
            // draft.image directly, which was still nil at that moment.
            updateFilterThumbnailsIfNeeded(newImage)
            updateCachedFilteredImage(newImage)
        }
        .sheet(isPresented: $isPickerPresented) {
            PhotoLibraryPickerView(
                onPick: { image in
                    isPickerPresented = false
                    handlePicked(image: image)
                },
                onCancel: { isPickerPresented = false }
            )
            .presentationDetents([.fraction(0.78)])
            .presentationBackgroundInteraction(.enabled)
            .ignoresSafeArea()
        }
        .sheetOrFullScreenOnPad(isPresented: $showGetInspired) {
            InspireGalleryView()
                .presentationBackground(Color(.systemBackground))
        }
        .overlay {
            // Custom dialog (app dialog standard in CLAUDE.md). A choice, so
            // the backdrop does not dismiss it.
            if showLowResAlert {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Text("Photo May Print Blurry")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.center)
                        Text("This photo is lower resolution than recommended for a postcard and may not print as sharply as you'd like.")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.center)
                        Button {
                            if let picked = pendingLowResImage { applyInitialOrientation(for: picked) }
                            draft.image = pendingLowResImage
                            pendingLowResImage = nil
                            showLowResAlert = false
                        } label: {
                            Text("Use Anyway")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.brandBlue)
                                .foregroundColor(.white)
                                .cornerRadius(999)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        Button {
                            pendingLowResImage = nil
                            showLowResAlert = false
                            isPickerPresented = true
                        } label: {
                            Text("Choose Different Photo")
                                .font(.system(size: 17, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color(.secondarySystemBackground))
                                .foregroundColor(.primary)
                                .cornerRadius(999)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 48)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showLowResAlert)
        .appDialog(
            "Photo Not Allowed",
            isPresented: $showModerationAlert,
            message: "That photo may contain \(ModerationService.joinedCategories(flaggedCategories)). Please choose a different one." + (flaggedWarning.map { "\n\n" + $0 } ?? ""),
            actions: [AppDialogAction("Choose a Different Photo") { isPickerPresented = true }]
        )
        .appDialog(
            "Can't Check Photo",
            isPresented: $showUnavailableAlert,
            message: "We can't check your photo right now. Please try again in a moment.",
            dismissOnBackdrop: true,
            actions: [AppDialogAction("OK")]
        )
    }

    // Shared entry point for a picked image, whichever source it came from
    // (library or camera) — runs moderation + low-res checks, same as
    // before this became a two-source flow.
    private func handlePicked(image: UIImage) {
        Task {
            isModerating = true
            let result = await ModerationService.check(image: image)
            isModerating = false

            switch result {
            case .flagged(let categories, let warning, _):
                flaggedCategories = categories
                flaggedWarning = warning
                showModerationAlert = true
                return
            case .unavailable:
                showUnavailableAlert = true
                return
            case .clean:
                break
            }

            if PostcardDraft.isImageLowResolutionForPrint(image) {
                pendingLowResImage = image
                showLowResAlert = true
                return
            }

            applyInitialOrientation(for: image)
            draft.image = image
            draft.imageScale = 1.0
            draft.imageOffset = .zero
        }
    }

    // Only for the FIRST photo of a new postcard (no image yet): a taller-
    // than-wide photo starts the card in Portrait, anything else keeps the
    // Landscape default. Replacing the photo later leaves the orientation
    // as the user set it. UIImage.size already accounts for the photo's
    // rotation, so a portrait phone photo reads as taller than wide.
    private func applyInitialOrientation(for image: UIImage) {
        guard draft.image == nil else { return }
        draft.orientation = image.size.height > image.size.width ? .portrait : .landscape
    }

    // Pinch/drag hint, the photo canvas itself, and "Choose a Different
    // Photo" — the part of the screen that flexes with available height.
    @ViewBuilder
    private func safeZoneContent(frameSize: CGSize, imgSize: CGSize) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            // Pinch hint stays anchored directly above the canvas and
            // "Choose a Different Photo" directly below it (each keeping its
            // own existing padding) — this whole group is what gets
            // vertically centered in the safe zone via the two Spacers
            // around it, rather than the group sitting top-anchored with
            // leftover space only pushed to the bottom.
            VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Pinch to zoom · Drag to reposition")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.brandBlue)
                Button {
                    print("🔵 Undo tapped — before: scale=\(draft.imageScale) offset=\(draft.imageOffset)")
                    draft.imageScale = 1.0
                    draft.imageOffset = .zero
                    rerenderComposedImage()
                    print("🔵 Undo tapped — after: scale=\(draft.imageScale) offset=\(draft.imageOffset)")
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .foregroundColor(.brandBlue)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)

            // Canvas — photo positioning only, no text/QR/Greetings/Burst
            // overlays here (none can exist yet this early in the flow).
            ZStack {
                (draft.border == .whiteBorder || draft.border == .decorative) ? Color.white : Color.black

                ZStack {
                    Color.white
                        .frame(width: imgSize.width, height: imgSize.height)

                    if let img = cachedFilteredImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: imgSize.width, height: imgSize.height)
                            .scaleEffect(draft.imageScale * gestureScale)
                            .offset(
                                // draft.imageOffset is stored NORMALIZED
                                // (fraction of canvas width/height) — see
                                // PostcardDraft.rendered(at:)'s comment — so
                                // it must be scaled back up by this canvas's
                                // own current imgSize to get raw points for
                                // display here. gestureDrag (the live,
                                // uncommitted delta) is already in this
                                // canvas's raw points, added as-is.
                                x: draft.imageOffset.width * imgSize.width + gestureDrag.width,
                                y: draft.imageOffset.height * imgSize.height + gestureDrag.height
                            )
                            .clipped()
                            // The photo never needs to handle touches itself
                            // (the dedicated Color.clear layer below does
                            // all gesture recognition) — but `.scaleEffect`
                            // is a geometry effect, so SwiftUI's hit-testing
                            // still follows the SCALED bounds, not the
                            // clipped visual ones. Without this, a zoomed-in
                            // photo's tappable region can extend past its
                            // clip into whatever's above the canvas (e.g.
                            // the Undo button), intercepting taps there
                            // depending on exactly how it's scaled/panned.
                            .allowsHitTesting(false)
                    }

                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: imgSize.width, height: imgSize.height)
                        // `.simultaneousGesture` rather than `.gesture` — a
                        // pure pinch (MagnificationGesture) with no panning
                        // component, attached via `.gesture`, can leave the
                        // multi-touch session in a state where the very next
                        // single tap ANYWHERE (even the unrelated Undo
                        // button above) gets swallowed, since `.gesture`
                        // claims exclusive priority over gesture resolution.
                        // `.simultaneousGesture` doesn't claim that
                        // exclusivity, letting the Undo button's own tap
                        // recognize normally right after a pinch-only zoom.
                        .simultaneousGesture(
                            SimultaneousGesture(
                                MagnificationGesture()
                                    .updating($gestureScale) { value, state, _ in state = value }
                                    .onEnded { value in
                                        // No lower clamp at 1.0 — zooming out
                                        // smaller than "fill" is allowed; the
                                        // resulting gap around the photo is
                                        // handled by a solid backdrop fill,
                                        // both in this live preview (the
                                        // Color.white behind it) and in the
                                        // real print bake (PostcardDraft.
                                        // rendered(at:)). Only floors at a
                                        // small positive value so the photo
                                        // can never invert/collapse to zero.
                                        draft.imageScale = max(0.1, draft.imageScale * value)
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
                                        rerenderComposedImage()
                                    }
                            )
                        )
                }
                .frame(width: imgSize.width, height: imgSize.height)
                .clipped()
            }
            .frame(width: frameSize.width, height: frameSize.height)
            .compositingGroup()
            .shadow(radius: 4)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)

            Button("Choose a Different Photo") {
                isPickerPresented = true
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.top, 6)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 10)
    }

    // From/To nickname entry — half-width side by side (label above field).
    private var fromToRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 6) {
                    Text("To")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandBlue)
                    Button {
                        showToContactPicker = true
                    } label: {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .foregroundColor(.accentColor)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    TextField("e.g. Grandma & Grandpa", text: $draft.recipientNickname)
                        .textFieldStyle(.roundedBorder)
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 6) {
                    Text("From")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.brandBlue)
                    TextField("e.g. Pookie", text: $draft.senderNickname)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: draft.senderNickname) { _, newValue in
                            nicknameSyncTask?.cancel()
                            nicknameSyncTask = Task {
                                try? await Task.sleep(nanoseconds: 800_000_000)
                                guard !Task.isCancelled else { return }
                                await UserService.updateSenderNickname(newValue)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
            }

            if usedContactPickerForTo {
                Text("Edit to use a different nickname, sunshine")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.brandBlue)
                    .padding(.leading, 8)
            }
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .sheet(isPresented: $showToContactPicker) {
            ContactNamePickerView { info in
                if !info.nickname.isEmpty { draft.recipientNickname = info.nickname }
                contactPickedNickname = draft.recipientNickname
                draft.recipientFirstName = info.firstName
                draft.recipientLastName  = info.lastName
                // Mailing is US-only: a non-US contact address isn't carried over
                // (the name still works for a digital card).
                draft.recipientStreet    = info.isUSAddress ? info.street : ""
                draft.recipientCity      = info.isUSAddress ? info.city : ""
                draft.recipientState     = info.isUSAddress ? info.state : ""
                draft.recipientZip       = info.isUSAddress ? info.zip : ""
                draft.recipientCountry   = info.isUSAddress ? info.country : ""
                draft.recipientEmail     = info.email
                draft.recipientPhone     = info.phone
            }
        }
    }

    // Pinned above the rest of the VStack, only while no photo is chosen —
    // collapses to zero height (same gating as every other section here)
    // once draft.image is set. The library picker below it is a custom
    // PHPicker wrapper presented at .fraction(0.78) specifically so it
    // never covers this section — see PhotoLibraryPickerView.swift.
    @ViewBuilder
    private var takePhotoSection: some View {
        VStack(spacing: 8) {
            Button {
                // Single press regardless of the library sheet's state: if
                // it's open, close it first (they're not meant to stack),
                // then open the camera either way.
                isPickerPresented = false
                isCameraPresented = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "camera.fill")
                    Text("Take a Picture")
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding()
                .background(isModerating ? Color.gray : Color.brandBlue)
                .foregroundColor(.white)
                .cornerRadius(999)
            }
            // Simulator has no camera — UIImagePickerController silently
            // fails to present rather than erroring, so guard it here
            // instead.
            .disabled(isModerating || !CameraCaptureView.isAvailable)

            Button {
                isPickerPresented = false
                isFileImporterPresented = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                    Text("Import a File")
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding()
                .background(isModerating ? Color.gray : Color.brandBlue)
                .foregroundColor(.white)
                .cornerRadius(999)
            }
            .disabled(isModerating)

            Button {
                isPickerPresented = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                    Text("Choose Photo")
                }
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding()
                .background(isModerating ? Color.gray : Color.brandBlue)
                .foregroundColor(.white)
                .cornerRadius(999)
            }
            .disabled(isModerating)
            .opacity(isPickerPresented ? 0 : 1)
        }
        .padding(.horizontal)
        .padding(.top, 41)
        // Sits in the existing 41pt top padding above — an overlay, so it
        // can't push Take a Photo/Import a File/Choose Photo down at all.
        // Sole entry point for the "Get Inspired" gallery — deliberately
        // here rather than on the Postcards tab (felt jammed there,
        // competing with Sent/Drafts) since "stuck for ideas before
        // picking a photo" is exactly when inspiration is most useful.
        // Gold rather than red/blue — distinct from the blue action pills
        // below without being alarming, and already part of the app's
        // palette (see GreetingsOverlay's greetingsGold).
        .overlay(alignment: .top) {
            Button {
                // Mirrors the Take a Picture/Import a File buttons above:
                // the library picker auto-opens on this step's first
                // appearance, so without closing it first, this sheet
                // can't present on top of the one already up.
                isPickerPresented = false
                showGetInspired = true
            } label: {
                // Black text on a gold pill hugging the icon and the words; the
                // whole pill is centered on the viewport.
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.black)
                    Text("Get Inspired")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.black)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color(red: 1.0, green: 0.886, blue: 0.118)))
            }
            .buttonStyle(.plain)
            .offset(y: -10)
        }
        .fullScreenCover(isPresented: $isCameraPresented) {
            CameraCaptureView(
                onCapture: { image in
                    isCameraPresented = false
                    handlePicked(image: image)
                },
                onCancel: { isCameraPresented = false }
            )
            .ignoresSafeArea()
        }
        // Files app / iCloud Drive / any cloud provider with a Files
        // document-provider extension (Google Drive, Dropbox, OneDrive) —
        // NOT Google Photos itself, which has no such provider.
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return }
            handlePicked(image: image)
        }
    }

    @ViewBuilder
    private var emptyPhotoState: some View {
        VStack(spacing: 16) {
            Spacer()
            if isModerating {
                ProgressView("Checking photo…")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 60))
                    .foregroundColor(.secondary)
                Text("Choose a photo for your card")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
    }

    // Bakes composedImage at the CANONICAL print resolution (2700x1800 /
    // 1800x2700), never at this step's own small live-viewport size — see
    // [[feedback_editor_print_sync_bitmap]].
    private func rerenderComposedImage() {
        guard draft.image != nil else { return }
        let referenceSize: CGSize = draft.orientation == .landscape
            ? CGSize(width: CardRenderer.frontLongSideBleed, height: CardRenderer.frontShortSideBleed)
            : CGSize(width: CardRenderer.frontShortSideBleed, height: CardRenderer.frontLongSideBleed)
        draft.renderComposedImage(frameSize: imageAreaSize(in: referenceSize))
    }

    private func updateCachedFilteredImage(_ overrideImage: UIImage? = nil) {
        guard let base = overrideImage ?? draft.image else { return }
        cachedFilteredImage = draft.filter.apply(to: base)
    }

    private func updateFilterThumbnailsIfNeeded(_ overrideImage: UIImage? = nil) {
        guard let base = draft.composedImage ?? overrideImage ?? draft.image else { return }
        guard base !== filterThumbnailsSourceImage else { return }
        filterThumbnailsSourceImage = base
        let thumbSize: CGFloat = 64
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> [PostcardFilter: UIImage] in
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: thumbSize, height: thumbSize))
                let small = renderer.image { _ in
                    let side = min(base.size.width, base.size.height)
                    let cropRect = CGRect(
                        x: (base.size.width  - side) / 2,
                        y: (base.size.height - side) / 2,
                        width: side, height: side
                    )
                    let scale = thumbSize / side
                    let drawRect = CGRect(
                        x: -cropRect.minX * scale,
                        y: -cropRect.minY * scale,
                        width: base.size.width * scale,
                        height: base.size.height * scale
                    )
                    base.draw(in: drawRect)
                }
                var thumbs: [PostcardFilter: UIImage] = [:]
                for filter in PostcardFilter.pickerCases {
                    thumbs[filter] = filter.apply(to: small)
                }
                return thumbs
            }.value
            guard base === filterThumbnailsSourceImage else { return }
            filterThumbnails = result
        }
    }

    private func postcardFrameSize(availableSize: CGSize) -> CGSize {
        guard availableSize.width > 0, availableSize.height > 0 else { return .zero }
        let maxWidth  = availableSize.width - 32
        // Unlike Style It's frame math, this GeometryReader only needs to
        // reserve space for ITS OWN internal chrome now — the pinch/drag
        // hint row (~32pt incl. top padding), this canvas's own top padding
        // (10pt), and the "Choose a Different Photo" link below (~32pt incl.
        // padding) — From/To and the toggles are separate VStack siblings
        // outside this GeometryReader, sized automatically. Itemized: hint
        // row ~28pt, canvas top padding 10pt, "Choose a Different Photo"
        // ~30pt, outer bottom padding 10pt = ~78pt; 90 gives that a small
        // cushion without starving the canvas the way the old 120 guess did.
        let maxHeight = availableSize.height - 90
        let ratio = draft.orientation.aspectRatio
        if ratio >= 1 {
            let w = min(maxWidth, maxHeight * ratio)
            return CGSize(width: w, height: w / ratio)
        } else {
            // Unlike Style It's much larger GeometryReader (where portrait
            // got a deliberate 1/3 height boost since maxWidth/ratio was
            // comfortably under maxHeight there), this safe zone is a small,
            // tightly-reserved area — boosting past maxHeight here overflows
            // the canvas past its own bounds (GeometryReader doesn't clip
            // children) and into the "Choose a Different Photo" link below.
            // Stay height-bound at maxHeight, same margin landscape gets.
            let h = min(maxHeight, maxWidth / ratio)
            return CGSize(width: h * ratio, height: h)
        }
    }

    private func imageAreaSize(in frameSize: CGSize) -> CGSize {
        draft.imageAreaSize(in: frameSize)
    }
}

// MARK: - Sliding Toggle  (2-option pill with an animated blue thumb that
// slides to the selected side — used for Orientation and Border, and (from
// MessageStepView) the cardback message font. Not .pickerStyle(.segmented):
// a native segmented control has its own fixed intrinsic height and won't
// stretch to fill a taller frame. Not private — reused across create-flow
// step files.
struct SlidingTogglePill<T: Hashable>: View {
    let options: [(value: T, label: String)]
    let selection: T
    var weight: Font.Weight = .regular
    let onSelect: (T) -> Void

    @EnvironmentObject private var appSettings: AppSettings

    var body: some View {
        let theme = appSettings.uiTheme
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                Text(option.label)
                    .font(.system(size: 17, weight: weight))
                    .foregroundColor(selection == option.value ? theme.textOnAccent : .primary)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 999)
                            .fill(theme.accentColor)
                            .opacity(selection == option.value ? 1 : 0)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard selection != option.value else { return }
                        withAnimation(.easeInOut(duration: 0.2)) { onSelect(option.value) }
                    }
            }
        }
        .padding(3)
        .themedSurface(theme, cornerRadius: 999)
    }
}

#Preview {
    ChoosePhotoStepView(draft: PostcardDraft(), onNext: {})
        .environmentObject(AppSettings())
}
