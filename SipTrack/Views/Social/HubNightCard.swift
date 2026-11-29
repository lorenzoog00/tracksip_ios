import SwiftUI

/// The card at the top of the Social hub. With no night on: start one. With a night
/// on: the camera, a line on how the night is going (tap it for the night screen),
/// and + Drink. An incognito night says its photos stay on the phone.
struct HubNightCard: View {
    /// Called once this card's + Drink sheet has closed after adding a drink (straight
    /// away or with "Drink anyway"), with the night it went to. Drinks added anywhere
    /// else never call it.
    let onDrinkLogged: (DrinkType, NightEvent) -> Void
    /// Which night the open camera saves to. Held by the hub, so the photo invitation's
    /// "Take photo" opens this same camera.
    @Binding var cameraRequest: CameraRequest?
    /// True while one of this card's sheets or the camera is up, so the hub knows a
    /// pushed thread can't present over it directly.
    var onCoveredChange: (Bool) -> Void = { _ in }

    @EnvironmentObject var appState: AppState

    @State private var showCreateEvent = false
    /// The night the + Drink sheet adds to.
    @State private var drinkSheetEvent: NightEvent?
    /// The drink that sheet just added, handed on once the sheet has gone.
    @State private var loggedDrink: (drink: DrinkType, eventId: String)? = nil

    private static let radius: CGFloat = 16
    private static let cameraSize: CGFloat = 62

    private var isCovering: Bool {
        showCreateEvent || drinkSheetEvent != nil || cameraRequest != nil
    }

    var body: some View {
        let active = appState.activeEvent
        Group {
            if let event = active {
                live(event)
            } else {
                noNight
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(AppColors.surface, in: RoundedRectangle(cornerRadius: Self.radius))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius)
                .strokeBorder(AppColors.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.25), value: stateKey(active))
        .sheet(isPresented: $showCreateEvent) {
            CreateEventView(staysOnHub: true)
        }
        .sheet(item: $drinkSheetEvent, onDismiss: { handOnLoggedDrink() }) { event in
            HubDrinkSheet(event: event) { drink in
                loggedDrink = (drink: drink, eventId: event.id)
            }
        }
        .fullScreenCover(item: $cameraRequest) { request in
            NightCameraPicker { image in
                savePhoto(image, eventId: request.eventId)
            }
            .ignoresSafeArea()
        }
        .onChange(of: isCovering) { _, covering in onCoveredChange(covering) }
    }

    /// Runs once the + Drink sheet is fully closed, so whatever follows the drink (the
    /// photo invitation) never lands on a closing sheet. Skipped if the night has ended.
    private func handOnLoggedDrink() {
        guard let logged = loggedDrink else { return }
        loggedDrink = nil
        guard let night = appState.activeEvent, night.id == logged.eventId else { return }
        onDrinkLogged(logged.drink, night)
    }

    private func stateKey(_ event: NightEvent?) -> String {
        guard let event else { return "none" }
        return event.isIncognito ? "incognito-\(event.id)" : "live-\(event.id)"
    }

    // MARK: - No night

    private var noNight: some View {
        VStack(spacing: 0) {
            Image(systemName: "camera.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary)
                .frame(width: Self.cameraSize, height: Self.cameraSize)
                .background(Circle().fill(Color.white.opacity(0.06)))
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("Start a night to post")
                    .font(.headline)
                    .foregroundStyle(AppColors.text)
                Text("Your photos go to friends while your night is on.")
                    .font(.footnote)
                    .foregroundStyle(AppColors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 12)
            .accessibilityElement(children: .combine)

            Button { showCreateEvent = true } label: {
                Text("Start night")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
                    .background(
                        LinearGradient(
                            colors: [AppColors.accentWarm, AppColors.accent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(HubCardPressStyle())
            .padding(.top, 16)
        }
    }

    // MARK: - Live night

    private func live(_ event: NightEvent) -> some View {
        VStack(spacing: 0) {
            Button { cameraRequest = CameraRequest(eventId: event.id) } label: {
                VStack(spacing: 10) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: Self.cameraSize, height: Self.cameraSize)
                        .background(AppColors.accent, in: Circle())
                    Text(event.isIncognito ? "Incognito · photos stay on your phone" : "Post a photo")
                        .font(.headline)
                        .foregroundStyle(AppColors.text)
                        .multilineTextAlignment(.center)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel(event.isIncognito ? "Take photo" : "Post a photo")
            .accessibilityHint(event.isIncognito ? "Incognito. Photos stay on your phone." : "")

            statusLine(event)
                .padding(.top, 6)

            Button { drinkSheetEvent = event } label: {
                Text("+ Drink")
                    .font(.headline)
                    .foregroundStyle(AppColors.accent)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .overlay {
                        Capsule().strokeBorder(AppColors.accent, lineWidth: 1.5)
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(HubCardPressStyle())
            .accessibilityLabel("Add a drink")
            .padding(.top, 8)
        }
    }

    /// "Beer · drink 3 · 0.045%" with the BAC in its stage colour, then the live dot
    /// and how long the night has run. Opens the night screen.
    private func statusLine(_ event: NightEvent) -> some View {
        let bac = currentBAC(event.id)
        let stamp = PhotoStamp.make(
            eventId: event.id,
            entries: appState.entries,
            drinkTypes: appState.allDrinkTypes,
            bac: bac,
            showBAC: true
        )
        let elapsed = appState.bacTick.timeIntervalSince(event.startTime)
        let stampLine = Text(Self.stampText(stamp, bac: bac))
            .font(.footnote)
            .monospacedDigit()
        let running = HStack(spacing: 5) {
            LiveDot()
            Text(FriendNightFormat.duration(elapsed))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(AppColors.success)
        }
        .fixedSize()

        return Button { appState.pendingEventRoute = .event(event.id) } label: {
            // One line when it fits, otherwise the time drops under the stamp.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    stampLine
                    running
                }
                VStack(spacing: 4) {
                    stampLine
                    running
                }
            }
            .multilineTextAlignment(.center)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(stamp.text), live for \(Self.spokenDuration(elapsed))")
        .accessibilityHint("Opens your night")
    }

    private func currentBAC(_ eventId: String) -> Double {
        _ = appState.bacTick
        return appState.currentBAC(for: eventId)
    }

    /// The stamp's text in the secondary colour, its BAC part in the stage colour.
    private static func stampText(_ stamp: PhotoStamp, bac: Double) -> AttributedString {
        let full = stamp.text
        let value = String(format: "%.3f%%", bac)
        guard stamp.bac != nil, full.hasSuffix(value) else {
            var plain = AttributedString(full)
            plain.foregroundColor = AppColors.textSecondary
            return plain
        }
        var result = AttributedString(String(full.dropLast(value.count)))
        result.foregroundColor = AppColors.textSecondary
        var bacPart = AttributedString(value)
        bacPart.foregroundColor = IntoxicationStage.stage(for: bac).color
        result += bacPart
        return result
    }

    /// "1 hour 20 minutes" for VoiceOver, which reads "1h 20m" letter by letter.
    private static func spokenDuration(_ interval: TimeInterval) -> String {
        let minutes = FriendNightFormat.wholeMinutes(interval)
        let h = minutes / 60
        let m = minutes % 60
        let mins = m == 1 ? "1 minute" : "\(m) minutes"
        guard h > 0 else { return mins }
        let hours = h == 1 ? "1 hour" : "\(h) hours"
        return "\(hours) \(mins)"
    }

    // MARK: - Camera

    /// Kept on the phone for now, like the night screen's camera.
    private func savePhoto(_ image: UIImage, eventId: String) {
        guard NightPhotoStore.save(image, eventId: eventId) != nil else { return }
        // An open night screen recounts its photos.
        appState.nightPhotoRevision += 1
        Haptics.shared.play(.success)
    }
}

/// A light press: dims and shrinks a touch, without the shrink under Reduce Motion.
/// Shared by the hub card and the photo invitation.
struct HubCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
