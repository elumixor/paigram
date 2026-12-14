import SwiftUI

/// The Approvals screen: a header (back to Pai, the title, how many wait), then a card per run step waiting on his
/// passkey, soonest to lapse first. Empty, it says nothing waits; before the first list, three placeholder cards; with
/// the box out of reach, the cached list under a banner with Retry.
@available(iOS 16.0, *)
struct PaiApprovalsView: View {
    @ObservedObject var model: PaiApprovalsModel
    let back: () -> Void
    let review: (String) -> Void

    @State private var flashed: String?
    @State private var zoomed: PaiApproval?

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .overlay { if let zoomed { viewer(zoomed) } }
        .task { await model.start() }
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            VStack(spacing: 1) {
                Text("Approvals").font(.headline)
                if let items = model.items, !items.isEmpty {
                    Text(model.waitingCount > 0 ? "\(model.waitingCount) waiting" : "none waiting")
                        .font(.caption).foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            HStack {
                Button(action: back) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold))
                        Text("Pai").font(.body)
                    }
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PaiPressStyle())
                .accessibilityLabel("Back to Pai")
                Spacer()
            }
            .padding(.leading, 8)
        }
        .frame(height: 50)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let items = model.items {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let since = model.offlineSince { offlineBanner(since) }
                        if items.isEmpty {
                            empty
                        }
                        ForEach(items) { item in
                            PaiApprovalCard(item: item, model: model, flashed: flashed == item.hash, review: review) { zoomed = item }
                                .id(item.hash)
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { scroll(proxy) }
                .onChange(of: model.focus) { _ in scroll(proxy) }
                .onChange(of: items.map(\.hash)) { _ in scroll(proxy) }
            }
        } else {
            ScrollView {
                VStack(spacing: 10) { ForEach(0..<3) { PaiApprovalSkeleton(tall: $0 == 0) } }
                    .padding(12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
            }
            .disabled(true)
        }
    }

    /// Scrolls to and flashes the card a link or the watch named, once it is in the list.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let focus = model.focus, model.items?.contains(where: { $0.hash == focus }) == true else { return }
        model.focus = nil
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(focus, anchor: .center) }
        flashed = focus
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            withAnimation(.easeOut(duration: 0.4)) { if flashed == focus { flashed = nil } }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(.green)
                .frame(width: 64, height: 64).background(Color.green.opacity(0.14), in: Circle())
                .padding(.bottom, 6)
            Text("Nothing waits on you").font(.title3.weight(.semibold))
            Text("Cards that need your passkey show up here: browser steps, root scripts and payments.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32).padding(.top, 120)
    }

    private func offlineBanner(_ since: Date) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(.red).font(.subheadline)
            VStack(alignment: .leading, spacing: 2) {
                Text("The box is out of reach").font(.footnote.weight(.semibold)).foregroundStyle(.red)
                Text("Showing the list from \(since.formatted(date: .omitted, time: .shortened)). Approve needs the box.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Retry") { model.reload() }.font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.red.opacity(0.5), lineWidth: 0.5))
    }

    // MARK: Screenshot

    private func viewer(_ item: PaiApproval) -> some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text(item.run.goal).font(.subheadline).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 12)
                    Button("Done") { zoomed = nil }.font(.body.weight(.semibold)).foregroundStyle(Color(red: 0.39, green: 0.82, blue: 1))
                }
                .padding(.horizontal, 16).frame(height: 44)
                Spacer(minLength: 0)
                if let image = item.step.image { PaiApprovalShot(path: image).padding(12) }
                Spacer(minLength: 0)
            }
        }
        .transition(.opacity)
        .onTapGesture { zoomed = nil }
    }
}

// MARK: Card

/// One approval: the run's goal (its kind, where, how long ago, its state, whose it is), the change's question (a tap
/// opens the whole change), its lines, the page's screenshot, then Deny, I did it myself and Approve while it waits, or
/// Try again once it lapsed.
@available(iOS 16.0, *)
struct PaiApprovalCard: View {
    let item: PaiApproval
    @ObservedObject var model: PaiApprovalsModel
    let flashed: Bool
    let review: (String) -> Void
    let zoom: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            card(now: context.date)
        }
    }

    private var outcome: PaiApprovalsModel.Outcome? { model.outcomes[item.id] }
    private var busy: PaiApprovalsModel.Action? { model.busy[item.id] }

    private func left(_ now: Date) -> Double {
        (item.change.expires ?? 0) / 1000 - now.timeIntervalSince1970
    }

    private func card(now: Date) -> some View {
        let open = outcome == nil && item.step.state == .needsYou && item.change.isPending && left(now) > 0
        return VStack(alignment: .leading, spacing: 0) {
            head(open: open, now: now)
            Divider().padding(.vertical, 10)
            Button { review(item.hash) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(item.change.question(headline: item.step.title)).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows everything the passkey signs")
            if !item.step.detail.isEmpty { lines }
            if let image = item.step.image {
                Button(action: zoom) {
                    PaiApprovalShot(path: image)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(.separator), lineWidth: 0.5))
                        .overlay(alignment: .topLeading) {
                            Text(image.hasSuffix("-after.png") || item.retry != nil ? "After" : "Before")
                                .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                                .padding(6)
                        }
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .accessibilityLabel("Screenshot of the page, tap to enlarge")
            }
            foot(open: open, now: now)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(open ? Color.paiWaiting.opacity(0.55) : Color(.separator).opacity(0.5), lineWidth: open ? 1 : 0.5))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.accentColor.opacity(flashed ? 0.6 : 0), lineWidth: 3))
        .opacity(outcome == nil ? 1 : 0.85)
    }

    // MARK: Head

    private func head(open: Bool, now: Date) -> some View {
        let tone = self.tone(open: open)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(tone)
                .frame(width: 28, height: 28).background(tone.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(item.run.goal).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(meta(now: now)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(stateText(open: open)).font(.caption.weight(.medium)).foregroundStyle(tone)
            }
            Spacer(minLength: 4)
            AgentFace(who: .of(item.run.owner), size: 22)
        }
    }

    private var symbol: String {
        switch item.kind {
        case .payment: return "creditcard"
        case .browser: return "globe"
        case .root: return "terminal"
        case .datovka: return "tray.and.arrow.up"
        case .change: return PaiRun.symbol(item.run.icon) ?? "person.badge.key"
        }
    }

    private var kindLabel: String {
        switch item.kind {
        case .payment: return "Payment"
        case .browser: return "Browser step"
        case .root: return "Root script"
        case .datovka: return "Data box"
        case .change: return "Change"
        }
    }

    private func meta(now: Date) -> String {
        let ago = max(0, now.timeIntervalSince1970 - item.createdAt / 1000)
        let when = ago < 60 ? "just now" : ago < 3600 ? "\(Int(ago / 60)) min ago" : "\(Int(ago / 3600)) h ago"
        return [kindLabel, item.run.subtitle?.paiNonEmpty, when].compactMap { $0 }.joined(separator: " · ")
    }

    private func tone(open: Bool) -> Color {
        switch outcome {
        case .approved?, .myself?: return .green
        case .denied?: return .secondary
        case nil: return open ? .paiWaiting : item.retry != nil ? .red : .secondary
        }
    }

    private func stateText(open: Bool) -> String {
        switch outcome {
        case .approved?: return "Approved · running"
        case .myself?: return "Done by you"
        case .denied?: return "Denied"
        case nil:
            if busy == .press, item.retry != nil { return "Trying again…" }
            if open { return "Waiting for you" }
            return item.retry != nil ? "Not done" : "Expired"
        }
    }

    // MARK: Lines

    private var lines: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(item.step.detail.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(item.kind == .root ? .system(size: 11.5, design: .monospaced) : .caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 6)
    }

    // MARK: Foot

    @ViewBuilder private func foot(open: Bool, now: Date) -> some View {
        switch outcome {
        case .approved?, .myself?:
            Label(outcome == .myself ? "Marked done by you. \(owner) goes on." : "Approved with your passkey. \(owner) goes on.", systemImage: "checkmark")
                .font(.footnote).foregroundStyle(.green).padding(.top, 8)
        case .denied?:
            Label("Denied. \(owner) was told no.", systemImage: "xmark").font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
        case nil:
            if open {
                Text("Waiting for you · \(PaiRunClock.left(item.change.expires ?? 0, now: now)) left")
                    .font(.caption).monospacedDigit().foregroundStyle(Color.paiWaiting).padding(.top, 6)
                error
                HStack(spacing: 8) {
                    pill("Deny", tint: .red, spinning: busy == .deny) { model.deny(item) }
                    if let myself = item.doneMyself {
                        pill(myself.label.paiNonEmpty ?? "I did it myself", icon: "hand.raised", tint: .primary, spinning: busy == .press) { model.press(item, myself) }
                    }
                    pill("Approve", icon: "key.fill", tint: .white, fill: .accentColor, spinning: busy == .approve) { model.approve(item) }
                }
                .padding(.top, 10)
                .disabled(busy != nil)
                Label(item.needsPhone ? "Needs this iPhone’s passkey. The Watch hands it here." : "Your Watch can approve this one too",
                      systemImage: item.needsPhone ? "iphone" : "applewatch")
                    .font(.caption2).foregroundStyle(.secondary).padding(.top, 8)
            } else if let retry = item.retry {
                Text("It lapsed before anyone approved it. Try again asks anew.").font(.caption).foregroundStyle(.red).padding(.top, 6)
                error
                pill(retry.label.paiNonEmpty ?? "Try again", icon: "arrow.clockwise", tint: .white, fill: .accentColor, spinning: busy == .press) { model.press(item, retry) }
                    .padding(.top, 10)
                    .disabled(busy != nil)
            } else {
                Text("Expired. \(owner) will ask again if it still needs it.").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            }
        }
    }

    private var owner: String { PaiChat.agent(item.run.owner)?.name ?? item.run.owner.capitalized }

    @ViewBuilder private var error: some View {
        if let error = model.errors[item.id] {
            Text(error).font(.caption).foregroundStyle(.red).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pill(_ title: String, icon: String? = nil, tint: Color, fill: Color = Color(.tertiarySystemFill), spinning: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if spinning {
                    ProgressView().controlSize(.mini).tint(tint)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                }
                Text(title).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint == .primary ? Color.primary : tint)
            .padding(.horizontal, 12).frame(height: 30)
            .background(fill, in: Capsule())
        }
        .buttonStyle(PaiPressStyle())
    }
}

// MARK: Pieces

/// A step's screenshot: pai's copy with this phone's sign-in; a fixture's drawn page in the simulator.
@available(iOS 16.0, *)
struct PaiApprovalShot: View {
    let path: String

    var body: some View {
        if path.hasPrefix("fixture:") {
            PaiApprovalFixturePage(name: String(path.dropFirst("fixture:".count)))
        } else {
            PaiAuthedImage(path: path)
        }
    }
}

/// The page a fixture's step acts on, drawn as a small web page.
@available(iOS 16.0, *)
private struct PaiApprovalFixturePage: View {
    let name: String

    var body: some View {
        let stripe = name == "stripe"
        let red = stripe ? Color(red: 0.39, green: 0.36, blue: 1) : Color(red: 0.84, green: 0.05, blue: 0.18)
        VStack(alignment: .leading, spacing: 0) {
            Text(stripe ? "🔒 checkout.stripe.com/c/pay/cs_live_a1Qz…" : "🔒 accounts.hetzner.com/invoice/R0024189017/pay")
                .font(.system(size: 9)).foregroundStyle(Color(white: 0.35)).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.95))
            VStack(alignment: .leading, spacing: 4) {
                Text(stripe ? "Figma Professional" : "HETZNER").font(.system(size: 12, weight: .bold)).foregroundStyle(stripe ? .black : red)
                Text(stripe ? "Annual · 1 editor" : "Invoice R0024189017").font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                ForEach(stripe ? [("Subtotal", "$144.00"), ("Total due today", "$144.00")] : [("Cloud CX32 · Nov 2026", "€40.51"), ("VAT 19%", "€7.69"), ("Total", "€48.20")], id: \.0) { row in
                    HStack { Text(row.0); Spacer(); Text(row.1) }.font(.system(size: 10)).foregroundStyle(.black)
                    Divider()
                }
                Text(stripe ? "Subscribe" : "Pay now").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(red, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).padding(-3))
                    .padding(.top, 4)
            }
            .padding(12)
        }
        .background(Color.white)
    }
}

@available(iOS 16.0, *)
private struct PaiApprovalSkeleton: View {
    let tall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 6) { bar(0.7); bar(0.4) }
            }
            bar(0.9).padding(.top, 6)
            bar(0.6)
            if tall { RoundedRectangle(cornerRadius: 10).frame(height: 120) }
            HStack(spacing: 8) { Capsule().frame(width: 70, height: 30); Capsule().frame(width: 100, height: 30) }
        }
        .foregroundStyle(Color(.tertiarySystemFill))
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .redacted(reason: .placeholder)
        .accessibilityLabel("Loading")
    }

    private func bar(_ width: CGFloat) -> some View {
        GeometryReader { geo in Capsule().frame(width: geo.size.width * width, height: 11) }.frame(height: 11)
    }
}
