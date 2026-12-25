import SwiftUI

/// The skeleton every first-time step shares: the title and its line, what the step asks,
/// and the step's buttons pinned at the bottom, in reach of a thumb and above the keyboard.
/// The flow's own bar (back and progress) sits over it (`OnboardingProgressBar`).
struct OnboardingStepLayout<Content: View, Footer: View>: View {
    private let title: String
    private let message: String
    private let content: Content
    private let footer: Footer

    init(_ title: String, message: String, @ViewBuilder content: () -> Content,
         @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.message = message
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        OnboardingScrollingLayout {
            OnboardingHeading(title: title, message: message)
            content
        } footer: {
            footer
        }
    }
}

/// The frame under `OnboardingStepLayout`: what a screen shows, scrolling, and its buttons
/// pinned at the bottom. For the screens that put something over their heading, such as
/// the email forms' switch between Create Account and Sign In (`AuthView`).
struct OnboardingScrollingLayout<Content: View, Footer: View>: View {
    private let content: Content
    /// Nil for a screen whose buttons scroll with what they are about.
    private let footer: Footer?

    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.l) {
                content
            }
            .padding(.horizontal, DSSpacing.l)
            .padding(.top, DSSpacing.m)
            .padding(.bottom, DSSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let footer {
                VStack(spacing: DSSpacing.xs) {
                    footer
                }
                .padding(.horizontal, DSSpacing.l)
                .padding(.top, DSSpacing.xs)
                .padding(.bottom, DSSpacing.s)
                .background(DSColor.background)
            }
        }
        .background(DSColor.background.ignoresSafeArea())
    }
}

extension OnboardingScrollingLayout where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.content = content()
        self.footer = nil
    }
}

/// A step's title and the line under it.
struct OnboardingHeading: View {
    let title: String
    /// Nil when the screen says its one line further down, next to what it is about.
    let message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Text(title)
                .dsText(.largeTitle)
                .foregroundStyle(DSColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .dsText(.body)
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The bar over the guided sign-up: Back where going back is allowed, and a segment per
/// step, filled up to the current one. The empty circle on the right keeps the segments
/// centred.
struct OnboardingProgressBar: View {
    let count: Int
    let current: Int
    /// nil hides Back (and keeps its place).
    let onBack: (() -> Void)?

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            DSIconButton(systemName: "chevron.left", label: String(localized: "Back")) { onBack?() }
                .opacity(onBack == nil ? 0 : 1)
                .disabled(onBack == nil)
                .accessibilityHidden(onBack == nil)
            HStack(spacing: DSSpacing.xxs) {
                ForEach(0..<count, id: \.self) { step in
                    Capsule()
                        .fill(step <= current ? DSColor.textPrimary : DSColor.surfaceRaised)
                        .frame(height: DSSpacing.xxs)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(current + 1) of \(count)")
            Color.clear
                .frame(width: DSSize.iconButton, height: DSSize.iconButton)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, DSSpacing.m)
        .padding(.vertical, DSSpacing.xs)
    }
}

extension View {
    /// A field of a first-time step: a line on a surface, as tall as a button.
    func onboardingField(invalid: Bool = false) -> some View {
        dsText(.headline, weight: .regular)
            .foregroundStyle(DSColor.textPrimary)
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
            .frame(maxWidth: .infinity, minHeight: DSSize.button, alignment: .leading)
            .background(DSColor.surface, in: RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous))
            .overlay {
                if invalid {
                    RoundedRectangle(cornerRadius: DSRadius.control, style: .continuous)
                        .strokeBorder(DSColor.danger, lineWidth: DSSize.hairline)
                }
            }
    }

    /// An email address field: its keyboard, no capitals and no autocorrect.
    func emailEntry() -> some View {
        textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

/// A step's main button. The caller disables it; `isLoading` puts a spinner before the
/// title while what the tap started is under way.
struct OnboardingPrimaryButton: View {
    private let title: String
    private let isLoading: Bool
    private let action: () -> Void

    init(_ title: String, isLoading: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            LoadingTitle(title: title, isLoading: isLoading, spinner: DSColor.onPrimary)
        }
        .buttonStyle(.dsPrimary)
    }
}

/// The quiet way out under a step's buttons ("Not now", "Skip for now"): text only, but
/// touchable across the full width and 44 pt tall.
struct OnboardingTextButton: View {
    private let title: String
    private let isLoading: Bool
    private let action: () -> Void

    /// `isLoading` puts a spinner before the title while what the tap started is under way.
    init(_ title: String, isLoading: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            LoadingTitle(title: title, isLoading: isLoading, spinner: DSColor.textSecondary)
                .dsText(.body, weight: .medium)
                .foregroundStyle(DSColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: DSSize.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPlainButtonStyle())
    }
}

/// A button's title, with a spinner before it while `isLoading`.
private struct LoadingTitle: View {
    let title: String
    let isLoading: Bool
    let spinner: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            if isLoading {
                ProgressView()
                    .tint(spinner)
            }
            Text(title)
        }
        .animation(reduceMotion ? DSMotion.fade : DSMotion.snap, value: isLoading)
    }
}

/// A line under a field that is not an error: a hint, or what just happened.
struct OnboardingFieldNote: View {
    private let text: String
    private let color: Color

    init(_ text: String, color: Color = DSColor.textSecondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .dsText(.footnote)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A line under a field: why it is not accepted yet, in red.
struct OnboardingFieldError: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle.fill")
            .dsText(.footnote)
            .foregroundStyle(DSColor.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}
