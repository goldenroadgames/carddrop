import SwiftUI
import Combine
import ImageIO
import Photos
import MessageUI

// Opens when a Sent card is tapped — a summary/hub for that card instead of
// dropping straight back into the Create flow's Send step: preview, who it
// was sent to and how, replies/reactions, and the follow-up actions (send
// again to someone new, copy the design into a fresh draft, or just close).
struct SentCardDetailSheet: View {
    let snapshot: PostcardDraftSnapshot
    let onCopyAndEdit: (PostcardDraft) -> Void
    // Closes the sheet, then My Cards shows its own "Delete Card?" alert.
    let onDelete: () -> Void

    @EnvironmentObject private var draftManager: DraftManager
    @Environment(\.dismiss) private var dismiss

    @State private var frontImage: UIImage? = nil
    @State private var back6x9Image: UIImage? = nil
    @State private var face: CardFace = .front
    @State private var scaleX: CGFloat = 1.0
    @State private var showFullScreen = false
    @State private var showWebCard = false
    @State private var showSendAgainChoice = false
    // This card's web page: the sender's own on/off switch (cards.web_page_enabled)
    // and when its link expires (cards.expires_at), both read with the history.
    @State private var webPageEnabled = true
    @State private var linkExpiresAt: Date? = nil
    @State private var showReviveConfirm = false
    @State private var isReviving = false
    @State private var reviveFailed = false
    @State private var webPageErrorShown = false
    // Send Again with a chosen method, run from this sheet so closing it (done or
    // cancelled) lands back here.
    private struct QuickSend: Identifiable {
        let id = UUID()
        let draft: PostcardDraft
        let method: SendAgainMethod
    }
    @State private var quickSend: QuickSend? = nil

    // Front -> 6x9 back -> loop, cycling forward on every tap. Only the 6x9
    // back is shown here (not the 4x6) — this sheet is meant to show off the
    // card, not compare postcard sizes.
    private enum CardFace: Int, CaseIterable {
        case front, back6x9
    }

    @State private var recipients: [CardRecipientRecord] = []
    @State private var reactions: [CardReaction] = []
    @State private var replies: [CardReply] = []
    @State private var isLoading = true
    // The allow-replies and share-on-the-web values arrive ahead of the history,
    // so those two rows can show (dimmed until then) with the image and buttons.
    @State private var controlsReady = false
    // The server's copy expired and was removed (cards.purged_at); the card
    // can still be sent again from this device.
    @State private var expiredOnServer = false

    // This card's own "Allow replies" switch (cards.replies_enabled). The
    // profile switch overrides it; see CardReplyService.profileRepliesEnabled.
    @State private var cardRepliesEnabled = true
    @State private var openedAt: Date? = nil
    // Width of the card area (screen width less its side margins until measured).
    @State private var previewWidth: CGFloat = UIScreen.main.bounds.width
    @State private var showRepliesOffChoice = false
    @State private var replyToDelete: CardReply? = nil
    @State private var repliesErrorShown = false

    private var mailCanSend: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        MFMailComposeViewController.canSendMail()
        #endif
    }

    // "Send Again" opens the REAL saved card (same cardID) at the Send step. No
    // clone: a clone would get a fresh cardID with no baked {cardID}_front.jpg on
    // disk, so the preview/upload would fall back to the raw unstyled photo
    // instead of the actual styled card that was sent.
    private func sendAgain(_ method: SendAgainMethod) {
        showSendAgainChoice = false
        let (draft, _) = draftManager.load(snapshot)
        quickSend = QuickSend(draft: draft, method: method)
    }

    // Custom dialog (not a system confirmationDialog, whose text can't be sized),
    // same look as the other message dialogs.
    @ViewBuilder private var sendAgainDialog: some View {
        if showSendAgainChoice {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 12) {
                    Text("Send this card again")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.center)
                    sendAgainOption("Mail Real Postcard") { sendAgain(.mail) }
                    // Same rule as the Send step: Email only when Mail can send (or in the Simulator).
                    if mailCanSend { sendAgainOption("Email") { sendAgain(.email) } }
                    sendAgainOption("Text Message") { sendAgain(.text) }
                    sendAgainOption("Cancel", primary: false) { showSendAgainChoice = false }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 48)
            }
            .transition(.opacity)
        }
    }

    // Blue pill with white text (the main-action look); Cancel passes primary: false for the grey pill.
    private func sendAgainOption(_ title: String, primary: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(primary ? .white : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(primary ? Color.brandBlue : Color(.secondarySystemBackground))
                .cornerRadius(999)
        }
        .buttonStyle(.plain)
    }

    private var webCardURL: URL? {
        snapshot.cardID.flatMap { URL(string: "https://carddropapp.com/card/\($0.uuidString)?mode=app") }
    }

    private var hasWhiteBorder: Bool { snapshot.borderStyle == PostcardBorder.whiteBorder.rawValue }

    private var aspectRatio: CGFloat { snapshot.orientationIsLandscape ? 3.0 / 2.0 : 2.0 / 3.0 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                previewSection
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                ScrollView {
                    VStack(spacing: 0) {
                        repliesSection
                        sendHistorySection
                            .padding(.top, 24)
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Sent Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                toolbarPillItem("Close", placement: .cancellationAction, style: .bare) { dismiss() }
                deleteToolbarItem
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionBar
            }
        }
        .fullScreenCover(isPresented: $showFullScreen) {
            CardFullScreenViewer(
                faces: [
                    CardViewerFace(image: frontImage?.trimmedToCardCut, label: nil),
                    CardViewerFace(image: back6x9Image, label: nil)
                ],
                startIndex: face.rawValue
            )
        }
        .sheet(isPresented: $showWebCard) {
            if let url = webCardURL {
                SafariView(url: url).ignoresSafeArea()
            }
        }
        .overlay { sendAgainDialog }
        .animation(.easeInOut(duration: 0.2), value: showSendAgainChoice)
        .overlay { reviveDialog }
        .animation(.easeInOut(duration: 0.2), value: showReviveConfirm)
        .appDialog("Turn off replies for this card?", isPresented: $showRepliesOffChoice,
                   message: "Replies and reactions on this card stop. Hidden ones come back if you turn replies on again; deleted ones are gone for good.",
                   actions: [
                    AppDialogAction("Hide existing replies") { setCardReplies(false, deleteExisting: false) },
                    AppDialogAction("Delete existing replies") { setCardReplies(false, deleteExisting: true) },
                    AppDialogAction("Cancel", .secondary)
                   ])
        .appDialog("Delete this reply?", isPresented: Binding(
            get: { replyToDelete != nil },
            set: { _ in }   // actions below clear replyToDelete themselves (Delete reads it first)
        ), message: "The reply is removed for good.", actions: [
            AppDialogAction("Delete") {
                if let reply = replyToDelete { deleteReply(reply) }
                replyToDelete = nil
            },
            AppDialogAction("Cancel", .secondary) { replyToDelete = nil }
        ])
        .appDialog("Couldn't update replies", isPresented: $repliesErrorShown,
                   message: "Check your connection and try again.",
                   dismissOnBackdrop: true, actions: [AppDialogAction("OK")])
        .appDialog("Couldn't update the web page", isPresented: $webPageErrorShown,
                   message: "Check your connection and try again.",
                   dismissOnBackdrop: true, actions: [AppDialogAction("OK")])
        .task { await loadDetails() }
    }

    private func loadDetails() async {
        frontImage   = snapshot.cardID.flatMap { draftManager.loadFront(for: $0) }
        back6x9Image = snapshot.cardID.flatMap { draftManager.loadBack6x9(for: $0) }
        guard let cardID = snapshot.cardID else { isLoading = false; return }
        async let history   = (try? CardRecipientService.fetchHistory(for: cardID)) ?? []
        async let reacts    = (try? CardReplyService.fetchReactions(for: cardID)) ?? []
        async let allReplies = (try? CardReplyService.fetchReplies(for: cardID)) ?? []
        async let cardFlag  = CardReplyService.cardRepliesEnabled(for: cardID)
        async let expired   = CardRecipientService.isExpiredOnServer(cardID)
        async let opened    = CardReplyService.fetchFirstOpened(for: cardID)
        async let webState  = CardWebPageService.fetchState(for: cardID)
        // Stage 1: the two checkbox values, so those rows come alive first.
        cardRepliesEnabled = await cardFlag
        let web = await webState
        webPageEnabled = web.enabled
        linkExpiresAt  = web.expiresAt
        controlsReady  = true
        // Stage 2: history, replies, reactions, opened date.
        recipients = await history
        reactions  = await reacts
        replies    = await allReplies
        expiredOnServer = await expired
        openedAt = await opened
        isLoading  = false
    }

    // MARK: - Preview

    private var currentFaceImage: UIImage? {
        switch face {
        case .front:   return frontImage?.trimmedToCardCut
        case .back6x9: return back6x9Image
        }
    }

    // Front matches the card's own orientation; the back is always
    // landscape (6x9's 9:6 trim).
    private var currentFaceAspectRatio: CGFloat {
        face == .front ? aspectRatio : 3.0 / 2.0
    }

    // The card's long side is previewScale of the sheet width, for both
    // orientations: a landscape face spans that width (3:2), and a portrait
    // front is as tall as that width (its long side), so the card is the same
    // physical size either way. A portrait card's area is a square so flipping
    // between its portrait front and landscape back doesn't move what is below.
    // Smaller = more room for the replies and send history below.
    private let previewScale: CGFloat = 0.7
    private var previewAreaRatio: CGFloat { snapshot.orientationIsLandscape ? 3.0 / 2.0 : 1.0 }

    private var previewSection: some View {
        VStack(spacing: 6) {
            // Height comes from the measured width, not from the space the stack
            // offers: the stack shares its height with the scroll view below and
            // would otherwise cap the card at about half of it.
            Color.clear
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { previewWidth = $0 }
                .frame(height: previewWidth * previewScale / previewAreaRatio)
                .overlay {
                    Group {
                        if let img = currentFaceImage {
                            Image(uiImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                // Share button in the corner of the FRONT only. It shares
                                // the front picture. Inset further on "Classic" cards so it
                                // clears the white border baked into the image.
                                .overlay(alignment: .bottomTrailing) {
                                    if face == .front {
                                        Button(action: sharePicture) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.system(size: 14, weight: .medium))
                                                .foregroundColor(.white)
                                                .frame(width: 32, height: 32)
                                                .background(Color.brandBlue)
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Share cardfront")
                                        .padding(.trailing, hasWhiteBorder ? 31 : 12)
                                        .padding(.bottom, hasWhiteBorder ? 27 : 12)
                                    }
                                }
                                // Expand button, lower left, on both faces (only the front has the white border).
                                .overlay(alignment: .bottomLeading) {
                                    let inset = face == .front && hasWhiteBorder
                                    CardExpandButton { showFullScreen = true }
                                        .padding(.leading, inset ? 31 : 12)
                                        .padding(.bottom, inset ? 27 : 12)
                                }
                        } else {
                            Rectangle()
                                .fill(Color(.secondarySystemBackground))
                                .aspectRatio(currentFaceAspectRatio, contentMode: .fit)
                                .overlay(ProgressView())
                        }
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 5)
                    .scaleEffect(x: scaleX, y: 1)
                    .onTapGesture { flip() }
                    .padding(.horizontal, previewWidth * (1 - previewScale) / 2)
                }

            VStack(spacing: 6) {
                Text("Tap to flip")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(.gray)

                if let openedAt {
                    Text("Opened \(openedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.gray)
                }

                // Reactions on the left, the two switches stacked on the right.
                HStack(alignment: .top, spacing: 12) {
                    if !reactions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Reactions")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.brandBlue)

                            Text(reactions.map(\.emoji).joined())
                                .font(.system(size: 15, weight: .regular))
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        allowRepliesControl
                        shareOnWebControl
                    }
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Allow replies

    // The per-card switch. Meaningless while replies are off in the profile
    // (that overrides every card), so a note replaces it then.
    @ViewBuilder
    private var allowRepliesControl: some View {
        if snapshot.cardID != nil {
            if CardReplyService.profileRepliesEnabled {
                Button(action: toggleCardReplies) {
                    HStack(spacing: 8) {
                        Image(systemName: cardRepliesEnabled ? "checkmark.square" : "square")
                            .font(.system(size: 20))
                        Text("Allow replies")
                            .font(.system(size: 15, weight: .regular))
                    }
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .disabled(!controlsReady)
                .opacity(controlsReady ? 1 : 0.4)
            } else {
                // Wraps in the narrow right-hand column.
                Text("Replies are turned off in your Profile.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 170, alignment: .leading)
            }
        }
    }

    // MARK: - Share on the web

    // Same look as "Allow replies". Off = the card's web page shows "The sender has
    // chosen not to share this card on the web" (and the QR on a mailed postcard
    // leads there). Turning it off never changes when the link expires.
    @ViewBuilder
    private var shareOnWebControl: some View {
        if snapshot.cardID != nil {
            Button(action: { setWebPage(!webPageEnabled) }) {
                HStack(spacing: 8) {
                    Image(systemName: webPageEnabled ? "checkmark.square" : "square")
                        .font(.system(size: 20))
                    Text("Share on the web")
                        .font(.system(size: 15, weight: .regular))
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .disabled(!controlsReady)
            .opacity(controlsReady ? 1 : 0.4)
        }
    }

    // Top-right of the nav bar, opposite Close. Closes this sheet, then My Cards
    // asks "Delete Card?". Plain item with the glass bubble hidden (same as
    // toolbarPillItem, which only takes text).
    private var deleteButton: some View {
        Button(action: { dismiss(); onDelete() }) {
            Image(systemName: "trash")
                .font(.system(size: 20))
                .foregroundColor(.brandBlue)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete card")
    }

    @ToolbarContentBuilder
    private var deleteToolbarItem: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .confirmationAction) { deleteButton }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .confirmationAction) { deleteButton }
        }
    }

    private func setWebPage(_ enabled: Bool) {
        guard let cardID = snapshot.cardID else { return }
        Task {
            let ok = await CardWebPageService.setEnabled(enabled, cardID: cardID)
            if ok { webPageEnabled = enabled } else { webPageErrorShown = true }
        }
    }

    // View Digital Postcard: an expired link asks first (reviving shows the card to
    // anyone with the link again); otherwise it just opens.
    private func viewDigitalPostcard() {
        if let expires = linkExpiresAt, expires < Date() {
            reviveFailed = false
            showReviveConfirm = true
        } else {
            showWebCard = true
        }
    }

    private func reviveAndView() {
        guard let cardID = snapshot.cardID, !isReviving else { return }
        isReviving = true
        reviveFailed = false
        Task {
            let ok = await CardWebPageService.reviveLink(cardID: cardID)
            if ok {
                linkExpiresAt = await CardWebPageService.fetchState(for: cardID).expiresAt
                showReviveConfirm = false
                showWebCard = true
            } else {
                reviveFailed = true
            }
            isReviving = false
        }
    }

    // Custom dialog, same look as the Send Again one.
    @ViewBuilder private var reviveDialog: some View {
        if showReviveConfirm {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 12) {
                    Text("Web Page Expired")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.center)
                    Text("This card's web page has expired. Make it live again?")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.center)
                    Button(action: reviveAndView) {
                        Group {
                            if isReviving {
                                ProgressView().tint(.white)
                            } else {
                                Text("OK").font(.system(size: 17, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.brandBlue)
                        .foregroundColor(.white)
                        .cornerRadius(999)
                    }
                    .buttonStyle(.plain)
                    .disabled(isReviving)
                    .padding(.top, 4)
                    sendAgainOption("Cancel", primary: false) { showReviveConfirm = false }
                        .disabled(isReviving)
                    if reviveFailed {
                        Text("Couldn't make it live. Check your connection and try again.")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 48)
            }
            .transition(.opacity)
        }
    }

    private func toggleCardReplies() {
        if cardRepliesEnabled {
            // Nothing received yet: nothing to hide or delete, just turn off.
            if replies.isEmpty && reactions.isEmpty {
                setCardReplies(false, deleteExisting: false)
            } else {
                showRepliesOffChoice = true
            }
        } else {
            setCardReplies(true, deleteExisting: false)
        }
    }

    private func setCardReplies(_ enabled: Bool, deleteExisting: Bool) {
        guard let cardID = snapshot.cardID else { return }
        Task {
            let ok = await CardReplyService.setRepliesEnabled(enabled, cardID: cardID, deleteExisting: deleteExisting)
            guard ok else { repliesErrorShown = true; return }
            cardRepliesEnabled = enabled
            if enabled {
                // Hidden replies and reactions reappear.
                async let reacts     = (try? CardReplyService.fetchReactions(for: cardID)) ?? []
                async let allReplies = (try? CardReplyService.fetchReplies(for: cardID)) ?? []
                reactions = await reacts
                replies   = await allReplies
            } else {
                reactions = []
                replies   = []
            }
        }
    }

    private func deleteReply(_ reply: CardReply) {
        Task {
            if await CardReplyService.deleteReply(id: reply.id) {
                replies.removeAll { $0.id == reply.id }
            } else {
                repliesErrorShown = true
            }
        }
    }

    private func flip() {
        withAnimation(.easeIn(duration: 0.18)) { scaleX = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            let allFaces = CardFace.allCases
            let nextIndex = (allFaces.firstIndex(of: face)! + 1) % allFaces.count
            face = allFaces[nextIndex]
            withAnimation(.easeOut(duration: 0.18)) { scaleX = 1 }
        }
    }

    // MARK: - Send history

    private var sendHistorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Send History")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.brandBlue)
                .padding(.horizontal, 16)

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
            } else if expiredOnServer {
                Text("Expired and removed from CardDrop's server. You can still send it again.")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
            } else if recipients.isEmpty {
                Text("No send record found for this card.")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recipients.enumerated()), id: \.element.id) { index, record in
                        if index > 0 { Divider().padding(.leading, 46) }
                        HStack(spacing: 10) {
                            Image(systemName: record.modeIcon)
                                .font(.system(size: 17, weight: .regular))
                                .foregroundColor(.brandBlue)
                                .frame(width: 15)
                            let date = record.created_at.formatted(.dateTime.month(.abbreviated).day().year())
                            // Digital sends don't record recipients, so only mailed rows show a name.
                            Text(record.send_method == "postcard" ? "\(record.modeLabel) · \(record.displayName) · \(date)" : "\(record.modeLabel) · \(date)")
                                .font(.system(size: 15, weight: .regular))
                                .foregroundColor(.black)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(16)
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Replies

    private var repliesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Replies")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.brandBlue)
                .padding(.horizontal, 16)

            if isLoading {
                EmptyView()
            } else if replies.isEmpty && reactions.isEmpty {
                Text(!cardRepliesEnabled || !CardReplyService.profileRepliesEnabled
                     ? "Replies are turned off."
                     : "No replies yet.")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
            } else if !replies.isEmpty {
                VStack(spacing: 0) {
                    ForEach(replies) { reply in
                        ReplyRow(
                            reply: reply,
                            onDelete: { replyToDelete = reply }
                        )
                            .padding(.vertical, 4)
                            .padding(.horizontal, 16)
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .cornerRadius(16)
                .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(spacing: 8) {
            Button(action: { showSendAgainChoice = true }) {
                Label("Send Again", systemImage: "paperplane.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.brandBlue)
                    .foregroundColor(.white)
                    .cornerRadius(999)
            }

            Button(action: {
                let (draft, _) = draftManager.load(snapshot)
                dismiss()
                onCopyAndEdit(draft)
            }) {
                Label("Copy & Edit", systemImage: "pencil")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(999)
            }

            // The page the recipient sees. mode=app tells the server this is the
            // sender looking: not counted as an open, doesn't extend the link.
            // Always shown with the other two so nothing jumps while history loads;
            // dimmed and off only while the sender has the web page turned off.
            // An expired link asks to be made live again first (viewDigitalPostcard).
            if webCardURL != nil {
                Button(action: viewDigitalPostcard) {
                    Label("View Digital Postcard", systemImage: "globe")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(999)
                }
                .disabled(!webPageEnabled)
                .opacity(webPageEnabled ? 1 : 0.4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(uiColor: .systemBackground))
        // Closing it (finished or cancelled) lands back here; reload so a new send shows.
        .fullScreenCover(item: $quickSend, onDismiss: { Task { await loadDetails() } }) { q in
            CreateFlowView(resuming: q.draft, step: 4, draftID: snapshot.id,
                           originalStatus: .sent, autoStart: q.method)
                .environmentObject(draftManager)
                // Transparent, so the sent card screen stays visible behind the send sheets (no white/grey screen).
                .presentationBackground(.clear)
        }
    }

    // Shares the front only (the back holds the sender's private message). The
    // on-disk front is a 300-DPI print render, so downscale it to a digital size
    // (1200px long edge, same as the email thumbnail path) and share a real,
    // named JPEG file. Presented from UIKit: a SwiftUI .sheet around
    // UIActivityViewController came up blank.
    private func sharePicture() {
        guard let front = frontImage else { return }
        CardImageSharing.share(front, snapshot: snapshot, draftManager: draftManager)
    }
}

// One reply = its text (with the date).
private struct ReplyRow: View {
    let reply: CardReply
    let onDelete: () -> Void

    private var dateLabel: String {
        guard let date = reply.sent_at else { return "" }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    // Non-breaking spaces inside the date so it wraps as one unbreakable
    // unit (e.g. "Sep 8, 2026") when appended to the end of reply text,
    // rather than splitting mid-date across lines.
    private var nonBreakingDateLabel: String {
        dateLabel.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
            Group {
                if let text = reply.reply_text, !text.isEmpty {
                    if !dateLabel.isEmpty {
                        Text(text).font(.system(size: 15, weight: .regular))
                        + Text("  ").font(.system(size: 13, weight: .regular))
                        + Text(nonBreakingDateLabel).font(.system(size: 13, weight: .regular)).foregroundColor(.gray)
                    } else {
                        Text(text)
                            .font(.system(size: 15, weight: .regular))
                    }
                } else if !dateLabel.isEmpty {
                    Text(dateLabel)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.gray)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete reply")
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


// MARK: - Sharing a card's front as a picture
//
// Shared by the Sent Card sheet and the Drafts gallery. Shares the front only
// (the back holds the sender's private message). The on-disk front is a
// print-size render, so it is downscaled to a digital size (1200px long edge,
// same as the email thumbnail path) and shared as a real, named JPEG file with
// the CardDrop wordmark drawn on it. Presented from UIKit: a SwiftUI .sheet
// around UIActivityViewController came up blank.
enum CardImageSharing {
    /// Normal share of the front (watermarked only if shareWatermark is on). In a DEBUG build it first asks: the normal
    /// app share, or the four full print-scale mailing files (4x6 and 6x9, front and
    /// back), rebuilt from the saved card the same way mailing builds them. No watermark.
    static func share(_ front: UIImage, snapshot: PostcardDraftSnapshot, draftManager: DraftManager) {
        #if DEBUG
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        let text = snapshot.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        let letters = text.filter { $0.isLetter }.count
        // The app's standard dialog look (see CLAUDE.md), hosted over the current screen.
        final class Holder { weak var vc: UIViewController? }
        let holder = Holder()
        func close(then action: (() -> Void)? = nil) {
            holder.vc?.dismiss(animated: true) { action?() }
        }
        let host = UIHostingController(rootView: DebugShareDialog(
            message: "Message: \(words) words, \(letters) letters",
            onPrint: { close { shareDebugPrintSet(snapshot: snapshot, draftManager: draftManager) } },
            onApp: { close { share(front) } },
            onCancel: { close() }
        ))
        host.view.backgroundColor = .clear
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        holder.vc = host
        top?.present(host, animated: true)
        #else
        share(front)
        #endif
    }

    #if DEBUG
    /// JPEG (quality 0.95) carrying a dots-per-inch tag. Debug exports only: the files
    /// mailed to Lob are written elsewhere and are not changed.
    private static func jpegData(_ image: UIImage, dpi: Int) -> Data? {
        guard let cg = image.cgImage else { return image.jpegData(compressionQuality: 0.95) }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyJFIFDictionary: [
                kCGImagePropertyJFIFXDensity: dpi,
                kCGImagePropertyJFIFYDensity: dpi,
                kCGImagePropertyJFIFDensityUnit: 1,   // dots per inch
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFXResolution: dpi,
                kCGImagePropertyTIFFYResolution: dpi,
                kCGImagePropertyTIFFResolutionUnit: 2,   // inches
            ],
        ]
        CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// US Letter PDF with every image at its true physical size (72 pt per inch), so a
    /// printer set to 100% reproduces the print sizes: page 1 (portrait) has the two 4x6
    /// images (6.25 x 4.25 in with bleed), pages 2 and 3 (landscape) have the 6x9 front
    /// and back (9.25 x 6.25 in with bleed), one per page.
    private static func actualSizePDF(_ images: [String: UIImage], name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let label: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray]
        func place(_ key: String, title: String, in rect: CGRect) {
            title.draw(at: CGPoint(x: rect.minX, y: rect.minY - 13), withAttributes: label)
            images[key]?.draw(in: rect)
        }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        do {
            try renderer.writePDF(to: url) { ctx in
                if images["4x6-front"] != nil || images["4x6-back"] != nil {
                    ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 612, height: 792), pageInfo: [:])
                    let w: CGFloat = 6.25 * 72, h: CGFloat = 4.25 * 72
                    let x = (612 - w) / 2
                    place("4x6-front", title: "4x6 front - 6.25 x 4.25 in with bleed (print at 100%)", in: CGRect(x: x, y: 60, width: w, height: h))
                    place("4x6-back", title: "4x6 back - 6.25 x 4.25 in with bleed (print at 100%)", in: CGRect(x: x, y: 60 + h + 30, width: w, height: h))
                }
                for (side, title) in [("front", "6x9 front"), ("back", "6x9 back")] where images["6x9-\(side)"] != nil {
                    ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 792, height: 612), pageInfo: [:])
                    let w: CGFloat = 9.25 * 72, h: CGFloat = 6.25 * 72
                    place("6x9-\(side)", title: "\(title) - 9.25 x 6.25 in with bleed (print at 100%)", in: CGRect(x: (792 - w) / 2, y: (612 - h) / 2, width: w, height: h))
                }
            }
            return url
        } catch {
            return nil
        }
    }

    private static func shareDebugPrintSet(snapshot: PostcardDraftSnapshot, draftManager: DraftManager) {
        Task { @MainActor in
            let (draft, _) = draftManager.load(snapshot)
            guard let base = draft.image else { return }
            let filtered = draft.filter.apply(to: base)
            var urls: [URL] = []
            var images: [String: UIImage] = [:]
            for (label, size) in [("4x6", CardRenderer.LOBPostcardSize.fourBySix), ("6x9", .sixByNine)] {
                guard let export = CardRenderer.renderLOBTestExport(draft: draft, filteredImage: filtered, size: size) else { continue }
                for (side, image) in [("front", export.front), ("back", export.back)] {
                    images["\(label)-\(side)"] = image
                    // Fronts are 300 dpi; backs are drawn at 450 dpi. The tag lets Preview and
                    // other apps print the picture at its true size.
                    guard let data = jpegData(image, dpi: side == "front" ? 300 : 450) else { continue }
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("CardDrop-\(snapshot.id.uuidString.prefix(8))-\(label)-\(side).jpg")
                    if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
                }
            }
            guard !urls.isEmpty else { return }
            if let pdf = actualSizePDF(images, name: "CardDrop-\(snapshot.id.uuidString.prefix(8))-print-actual-size.pdf") {
                urls.insert(pdf, at: 0)
            }
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            var top = scene?.keyWindow?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            top?.present(UIActivityViewController(activityItems: urls, applicationActivities: nil), animated: true)
        }
    }
    #endif

    static func share(_ front: UIImage) {
        // No watermark on shared pictures (switched off 24Nov26): the shared picture is the card front
        // alone. All the watermark styles are kept below (badge, postcard, sticker, ghost) and come
        // back by setting shareWatermark to true.
        let shared = downscaledForSharing(front)
        guard let data = (shareWatermark ? watermarked(shared) : shared).jpegData(compressionQuality: 0.85) else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "ddMMMyy"
        // A unique name every time: with a date-only name, every card shared the same
        // day used the same path, and Messages and others kept sending the first
        // picture. Earlier share files are removed first.
        let tmp = FileManager.default.temporaryDirectory
        if let old = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
            for file in old where file.lastPathComponent.hasPrefix("CardDrop-front-") {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let url = tmp.appendingPathComponent("CardDrop-front-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).jpg")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(UIActivityViewController(activityItems: [url], applicationActivities: nil), animated: true)
    }

    // Draws the CardDrop wordmark in brand blue near the bottom-left corner of the
    // photo, with no background, as if it had just "dropped" into place: three
    // fainter copies are stacked above it, overlapping, the highest the faintest,
    // and the bottom ("landed") copy is fully opaque and drawn last so it stays
    // crisp. One more faint copy sits just below it, like a bounce off the floor. The margin from the left and bottom edges is the width of the
    // "Classic" white border (5% of the long side since 24Nov26; it was 4.17%)
    // plus padding, so the mark clears that border whether or not the card has
    // one. Only the shared copy is marked; the stored card stays unmarked. The web
    // card page (drawWatermark in CardView.tsx) uses the same proportions.
    // Switch for the ghost-drop effect (three faint copies above and one bounce copy
    // below). OFF = the plain wordmark with its white outline. All the ghost numbers
    // below are kept so it can be turned back on; see carddrop/ghost-wordmark.md. The
    // web card page has the matching switch USE_GHOST_DROP in CardView.tsx.
    // Master switch: does the shared picture get a watermark at all? Was OFF; turned back ON 24Nov26 with the ghost/bounce version (useGhostDrop).
    private static let shareWatermark = true
    private static let useGhostDrop = true
    // Look of the plain (non-ghost) watermark: .postcard = the wordmark on a small white
    // 3:2 postcard with a postmark; .sticker = the wordmark on a white sticker-shaped
    // backing (WordmarkSticker). Web page: WATERMARK_STYLE in CardView.tsx.
    // .badge = just the blue wordmark on a small translucent white rectangle fitted to it (the
    // simple version, chosen 24Nov26); .postcard = the same on a 3:2 postcard with a postmark;
    // .sticker = on a sticker-shaped backing.
    private enum WatermarkStyle { case badge, postcard, sticker }
    private static let watermarkStyle: WatermarkStyle = .badge
    // Size of the badge style relative to the other styles (0.625 = 0.5 x 1.25; set 24Nov26).
    private static let badgeScale: CGFloat = 0.625
    // Thickness of the badge's white halo as a multiple of the caption halo (1 = the same as the
    // captions' halo; the unit scales with the font size).
    private static let badgeHaloScale: CGFloat = 1.0
    // How opaque the white postcard is (1 = solid white, lower lets the photo show through).
    // The wordmark and postmark stay solid. Web page: POSTCARD_OPACITY in CardView.tsx.
    private static let postcardOpacity: CGFloat = 0.85
    // Height of the postcard as a fraction of the picture's long side (0.10 = 120 px on the
    // 1200 px share picture); the width follows from the 3:2 shape. Everything inside scales with
    // it. Set 24Nov26 (180 px / 0.15 was tried and was too big; before that it was a scale of
    // 0.5635, about 97 px tall). Web page: POSTCARD_HEIGHT_FRACTION in CardView.tsx.
    private static let postcardHeightFraction: CGFloat = 0.10
    // Distance of the postcard's left and bottom edges from the picture's edges (it sits in the bottom
    // left corner, the spot least likely to cover the subject; an automatic corner choice was tried and
    // dropped as too complicated, 24Nov26), as a fraction of the long side. On a picture
    // with a white "Classic" border (5% = 60 px wide since 24Nov26) it is 10 px inside that border (70 px);
    // on a borderless picture it is 30 px in. Web page: POSTCARD_EDGE_MARGIN_* in CardView.tsx.
    private static let postcardEdgeMarginBorderless: CGFloat = 0.025   // 30 px on the 1200 px share picture
    private static let postcardEdgeMarginClassic: CGFloat = 0.05 + 10.0 / 1200   // 70 px on the 1200 px share picture

    /// True when the picture has the white "Classic" border baked in: samples points along all four
    /// edges, in the middle of where the border would be, and checks they are almost all white.
    private static func hasWhiteBorder(_ image: UIImage) -> Bool {
        let longSide = max(image.size.width, image.size.height)
        guard longSide > 0 else { return false }
        let scale = 200 / longSide
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = small.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return false }
        let w = cg.width, h = cg.height
        let bytesPerPixel = cg.bitsPerPixel / 8
        guard bytesPerPixel >= 3, w > 40, h > 40 else { return false }
        let inset = max(2, Int((CGFloat(max(w, h)) * 0.02).rounded()))
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let o = y * cg.bytesPerRow + x * bytesPerPixel
            return bytes[o] >= 245 && bytes[o + 1] >= 245 && bytes[o + 2] >= 245
        }
        var white = 0, total = 0
        for x in stride(from: inset * 2, to: w - inset * 2, by: 4) {
            for y in [inset, h - 1 - inset] { total += 1; if isWhite(x, y) { white += 1 } }
        }
        for y in stride(from: inset * 2, to: h - inset * 2, by: 4) {
            for x in [inset, w - 1 - inset] { total += 1; if isWhite(x, y) { white += 1 } }
        }
        return total > 0 && Double(white) / Double(total) >= 0.9
    }
    private static let ghostOpacities: [CGFloat] = [0.45, 0.62]  // highest ghost first (faintest 0.28 removed 29Nov26)
    private static let ghostStep: CGFloat = 0.32  // gap between copies, as a fraction of the font size
    // One faint copy just BELOW the landed one, as if it had bounced up off a floor.
    private static let bounceOffset: CGFloat = 0.18  // below the landed copy, as a fraction of the font size
    private static let bounceOpacity: CGFloat = 0.36
    // White halo around the letters: one solid white shape that traces the outside of the
    // letters (the letter paths filled and stroked white with round corners), with the blue
    // letters on top. Thickness = how far it extends past the letters, as a fraction of the
    // font size.
    private static let haloThickness: CGFloat = 0.05

    private static func watermarked(_ image: UIImage) -> UIImage {
        let pixel = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let long = max(pixel.width, pixel.height)
        // The postcard style is sized by the card's HEIGHT (postcardHeightFraction of the long
        // side); its width follows from the 3:2 shape and the wordmark. The font size is worked
        // out from that. The other styles use a fixed font size.
        let isPostcard = !useGhostDrop && watermarkStyle == .postcard
        let fontSize: CGFloat
        if isPostcard {
            let reference = UIFont(name: "Inter-ExtraBold", size: 1000) ?? UIFont.boldSystemFont(ofSize: 1000)
            let referenceWord = NSAttributedString(string: "Card", attributes: [.font: reference]).size().width
                + NSAttributedString(string: "Drop", attributes: [.font: reference]).size().width
            // Card height in font sizes: (word width + gap past the "p" + side padding) / 1.5
            let cardHeightInFontSizes = (referenceWord / 1000 + 0.15 + 2 * 0.20) / 1.5
            fontSize = long * postcardHeightFraction / cardHeightInFontSizes
        } else {
            fontSize = long * 0.04125 * (!useGhostDrop && watermarkStyle == .badge ? badgeScale : 1)
        }
        let classicBorder = hasWhiteBorder(image)   // read before anything is drawn on the picture
        let font = UIFont(name: "Inter-ExtraBold", size: fontSize) ?? UIFont.boldSystemFont(ofSize: fontSize)
        let blue = UIColor(red: 0, green: 122 / 255, blue: 1, alpha: 1)
        let dropOffset = fontSize * 0.25
        let step = fontSize * ghostStep
        // 30 px in on a borderless picture; 96 px (8% of the long side) when there is a white Classic
        // border (5%, 60 px wide on the 1200 px picture), which leaves about 36 px clear of the border.
        let margin = long * (classicBorder ? 0.08 : 0.025)
        let x = margin
        // The bottom of the "p" in "Drop" sits on the bottom margin line.
        let glyphDescent = abs(font.descender) * 0.85
        let landedBaseline = pixel.height - margin - glyphDescent - dropOffset
        let cardWidth = NSAttributedString(string: "Card", attributes: [.font: font]).size().width

        // The letter outlines of one word as a path in the picture's top-down coordinates.
        // `origin` is the left end of the word's baseline.
        func wordPath(_ text: String, origin: CGPoint) -> CGPath {
            let path = CGMutablePath()
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                for i in 0..<count {
                    guard let glyphPath = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
                    // Font paths are bottom-up: flip, then move to the baseline.
                    let t = CGAffineTransform(translationX: origin.x + positions[i].x, y: origin.y).scaledBy(x: 1, y: -1)
                    path.addPath(glyphPath, transform: t)
                }
            }
            return path
        }

        func drawCopy(_ cg: CGContext, baseline: CGFloat, alpha: CGFloat) {
            let letters = CGMutablePath()
            letters.addPath(wordPath("Card", origin: CGPoint(x: x, y: baseline)))
            letters.addPath(wordPath("Drop", origin: CGPoint(x: x + cardWidth, y: baseline + dropOffset)))
            // Drawn as one layer so a copy's opacity applies to the whole shape (white
            // halo shape + blue letters) and nothing inside it builds up.
            cg.saveGState()
            cg.setAlpha(alpha)
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            // White halo that TRACES the letters: the outside edge, and the inside edge of the little
            // holes in a, d, o, p (it does not fill them): the letter outlines stroked white with round
            // corners, half of the stroke showing outside the letters, then the blue letters on top.
            // (Before 24Nov26 each outline was also filled, which made the holes solid white; see
            // ghost-wordmark.md.)
            cg.addPath(letters)
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(fontSize * haloThickness * 2)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            cg.strokePath()
            // The blue letters on top.
            cg.addPath(letters)
            cg.setFillColor(blue.cgColor)
            cg.fillPath()
            cg.endTransparencyLayer()
            cg.restoreGState()
        }

        // Badge style: the blue wordmark with a white halo (no background rectangle since 24Nov26), half size, in the bottom
        // left corner (inside the white border on Classic cards). The background rectangle was removed;
        // postcardOpacity now only applies to the postcard style.
        func drawBadge(_ cg: CGContext) {
            let edge = long * (classicBorder ? postcardEdgeMarginClassic : postcardEdgeMarginBorderless)
            // The bottom of the "p" in "Drop" (about 0.47 below the Card baseline) sits on the edge margin.
            let baseX = edge
            let baseY = pixel.height - edge - fontSize * 0.47
            let letters = CGMutablePath()
            letters.addPath(wordPath("Card", origin: CGPoint(x: baseX, y: baseY)))
            letters.addPath(wordPath("Drop", origin: CGPoint(x: baseX + cardWidth, y: baseY + dropOffset)))
            // White halo, made the same way as the caption halos in the app (ArcTextView.swift,
            // haloRingOffsets): copies of the text in white at a ring of small offsets (16 on the
            // outer ring for the thickness, 8 on an inner ring to fill the counters), then the blue
            // letters on top. The offset unit is fontSize / 22 times the caption halo thickness,
            // times badgeHaloScale.
            let unit = fontSize / 22 * TextOverlay.haloThickness * badgeHaloScale
            cg.setFillColor(UIColor.white.cgColor)
            for offset in haloRingOffsets {
                cg.saveGState()
                cg.translateBy(x: offset.0 * unit, y: offset.1 * unit)
                cg.addPath(letters)
                cg.fillPath()
                cg.restoreGState()
            }
            cg.addPath(letters)
            cg.setFillColor(blue.cgColor)
            cg.fillPath()
        }

        // Postcard style: a small white 3:2 card holding the blue wordmark, with a thin black
        // postmark (double ring, date, wavy cancel lines) above the wordmark, right-aligned.
        // Sizes are in multiples of the font size. The card's left edge and bottom sit on the
        // same margin as the other styles.
        func drawPostcard(_ cg: CGContext) {
            let dropWidth = NSAttributedString(string: "Drop", attributes: [.font: font]).size().width
            let wordRight = cardWidth + dropWidth
            let radius = fontSize * 0.72                       // postmark outer ring
            let padX = fontSize * 0.20
            let groupW = wordRight + fontSize * 0.15           // postmark's right edge sits just past the "p"
            let cardW = groupW + 2 * padX
            let cardH = cardW / 1.5
            let groupTop = -(fontSize * 0.80 + 2 * radius)     // relative to the "Card" baseline
            let groupBottom = fontSize * 0.71
            let groupH = groupBottom - groupTop
            let edge = long * (classicBorder ? postcardEdgeMarginClassic : postcardEdgeMarginBorderless)
            let card = CGRect(x: edge, y: pixel.height - edge - cardH, width: cardW, height: cardH)   // bottom left
            let baseX = card.minX + padX
            let baseY = card.minY + (cardH - groupH) / 2 - groupTop

            cg.addPath(CGPath(roundedRect: card, cornerWidth: fontSize * 0.1, cornerHeight: fontSize * 0.1, transform: nil))
            cg.setFillColor(UIColor.white.withAlphaComponent(postcardOpacity).cgColor)
            cg.fillPath()

            let letters = CGMutablePath()
            letters.addPath(wordPath("Card", origin: CGPoint(x: baseX, y: baseY)))
            letters.addPath(wordPath("Drop", origin: CGPoint(x: baseX + cardWidth, y: baseY + dropOffset)))
            cg.addPath(letters)
            cg.setFillColor(blue.cgColor)
            cg.fillPath()

            // Postmark
            let ink = UIColor.black.withAlphaComponent(0.72)
            let c = CGPoint(x: baseX + groupW - radius, y: baseY - fontSize * 0.80 - radius)
            cg.setStrokeColor(ink.cgColor)
            cg.setLineWidth(fontSize * 0.035)
            cg.strokeEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            let inner = radius * 0.84
            cg.setLineWidth(fontSize * 0.02)
            cg.strokeEllipse(in: CGRect(x: c.x - inner, y: c.y - inner, width: 2 * inner, height: 2 * inner))
            let dateFormatter = DateFormatter()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.dateFormat = "MMM d"
            let yearFormatter = DateFormatter()
            yearFormatter.locale = Locale(identifier: "en_US_POSIX")
            yearFormatter.dateFormat = "yyyy"
            let now = Date()
            let small = UIFont.boldSystemFont(ofSize: fontSize * 0.19)
            let inkAttributes: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: ink]
            for (i, text) in ["CARDDROP", dateFormatter.string(from: now).uppercased(), yearFormatter.string(from: now)].enumerated() {
                let attributed = NSAttributedString(string: text, attributes: inkAttributes)
                let baseline = c.y - fontSize * 0.14 + CGFloat(i) * fontSize * 0.27
                attributed.draw(at: CGPoint(x: c.x - attributed.size().width / 2, y: baseline - small.ascender))
            }
            // Wavy cancel lines running left from the ring
            cg.setLineWidth(fontSize * 0.03)
            cg.setLineCap(.round)
            let waveLength = fontSize * 2.0
            for k in 0..<4 {
                let y0 = c.y - fontSize * 0.39 + CGFloat(k) * fontSize * 0.26
                let xEnd = c.x - radius - fontSize * 0.04
                let xStart = xEnd - waveLength
                let wave = CGMutablePath()
                wave.move(to: CGPoint(x: xStart, y: y0))
                var wx = xStart
                while wx < xEnd {
                    wx += 2
                    wave.addLine(to: CGPoint(x: wx, y: y0 + sin((wx - xStart) / (fontSize * 0.2) * .pi) * fontSize * 0.06))
                }
                cg.addPath(wave)
                cg.strokePath()
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: pixel, format: format).image { rendererContext in
            let cg = rendererContext.cgContext
            image.draw(in: CGRect(origin: .zero, size: pixel))
            // Highest (faintest) ghost first, so each lower copy sits in front of the one above.
            if useGhostDrop {
                // Ghost-drop version (kept, switched off): faint copies above and below,
                // each with the per-letter white halo from drawCopy.
                for (k, alpha) in ghostOpacities.enumerated() {
                    drawCopy(cg, baseline: landedBaseline - CGFloat(ghostOpacities.count - k) * step, alpha: alpha)
                }
                drawCopy(cg, baseline: landedBaseline + fontSize * bounceOffset, alpha: bounceOpacity)
                drawCopy(cg, baseline: landedBaseline, alpha: 1)
            } else if watermarkStyle == .badge {
                drawBadge(cg)
            } else if watermarkStyle == .postcard {
                drawPostcard(cg)
            } else {
                // Plain wordmark: one white sticker-shaped backing (WordmarkSticker, made
                // offline by tools/wordmark_sticker) behind the blue letters.
                cg.addPath(WordmarkSticker.path(fontSize: fontSize, origin: CGPoint(x: x, y: landedBaseline)))
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillPath()
                let letters = CGMutablePath()
                letters.addPath(wordPath("Card", origin: CGPoint(x: x, y: landedBaseline)))
                letters.addPath(wordPath("Drop", origin: CGPoint(x: x + cardWidth, y: landedBaseline + dropOffset)))
                cg.addPath(letters)
                cg.setFillColor(blue.cgColor)
                cg.fillPath()
            }
        }
    }

    private static func downscaledForSharing(_ image: UIImage, maxDimension: CGFloat = 1200) -> UIImage {
        let long = max(image.size.width, image.size.height)
        guard long > maxDimension else { return image }
        let scale = maxDimension / long
        let newSize = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

#if DEBUG
// Debug-only share chooser in the app's standard dialog style (backdrop, material card,
// 15/13/15 pt fonts). Tapping outside the card cancels.
private struct DebugShareDialog: View {
    let message: String
    let onPrint: () -> Void
    let onApp: () -> Void
    let onCancel: () -> Void

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.brandBlue)
                .foregroundColor(.white)
                .cornerRadius(999)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture(perform: onCancel)
            VStack(spacing: 12) {
                Text("Share (debug)")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.center)
                pill("Print files (4x6 + 6x9)", action: onPrint).padding(.top, 4)
                pill("App share (front)", action: onApp)
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 48)
        }
    }
}
#endif
