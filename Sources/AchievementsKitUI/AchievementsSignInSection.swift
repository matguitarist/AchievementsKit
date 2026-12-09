@_exported import AchievementsKit
import SwiftUI

/// Settings: sign in to RetroAchievements once. Put it in a `Form`. `footer` says where the app uses the
/// account; `showsHardcore` only for apps whose games RetroAchievements approved for hardcore.
public struct AchievementsSignInSection<Footer: View>: View {
    @Bindable private var store: AchievementsAccountStore
    private let showsHardcore: Bool
    private let footer: Footer
    @State private var username = ""
    @State private var password = ""

    public init(store: AchievementsAccountStore, showsHardcore: Bool = false, @ViewBuilder footer: () -> Footer) {
        self.store = store
        self.showsHardcore = showsHardcore
        self.footer = footer()
    }

    public var body: some View {
        Section {
            if let user = store.username {
                LabeledContent(String(localized: "Signed in as", bundle: .module)) {
                    HStack {
                        Text(user)
                        Button(String(localized: "Sign Out", bundle: .module)) { store.signOut() }
                    }
                }
                if showsHardcore {
                    Toggle(isOn: $store.hardcore) {
                        Text("Hardcore mode", bundle: .module)
                        Text("No save states, rewind, cheats or slow motion, for full points and the leaderboards.", bundle: .module)
                    }
                }
            } else {
                TextField(String(localized: "User Name", bundle: .module), text: $username)
                    .textContentType(.username)
                SecureField(String(localized: "Password", bundle: .module), text: $password)
                    .textContentType(.password)
                    .onSubmit(signIn)
                HStack {
                    if let error = store.error {
                        Text(Self.message(for: error)).foregroundStyle(.orange).font(.callout)
                    }
                    Spacer()
                    Link(String(localized: "Create an Account", bundle: .module),
                         destination: URL(string: "https://retroachievements.org/createaccount.php")!)
                    if store.isSigningIn {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(String(localized: "Sign In", bundle: .module), action: signIn)
                            .disabled(trimmed.isEmpty || password.isEmpty)
                    }
                }
            }
        } header: {
            Text(verbatim: "RetroAchievements")
        } footer: {
            footer
        }
    }

    private var trimmed: String { username.trimmingCharacters(in: .whitespaces) }

    private func signIn() {
        guard !trimmed.isEmpty, !password.isEmpty else { return }
        Task {
            await store.signIn(username: trimmed, password: password)
            if store.username != nil { password = "" }
        }
    }

    /// The error in the person's language; the site's own words when it gave a reason.
    public static func message(for error: AchievementsError) -> String {
        switch error {
        case .rejected(let reason) where !reason.isEmpty: reason
        case .rejected: String(localized: "RetroAchievements didn't accept that sign-in.", bundle: .module)
        case .unreadable: String(localized: "RetroAchievements didn't answer as expected. Try again later.", bundle: .module)
        case .unknownGame: String(localized: "RetroAchievements doesn't know this game.", bundle: .module)
        case .network(status: nil): String(localized: "Can't reach RetroAchievements. Check your connection and try again.", bundle: .module)
        case .network: String(localized: "RetroAchievements isn't answering right now. Try again later.", bundle: .module)
        case .keychain: String(localized: "The sign-in couldn't be kept in the Keychain.", bundle: .module)
        }
    }
}

public extension AchievementsSignInSection where Footer == AchievementsPasswordNote {
    /// With the standard note on what happens to the password.
    init(store: AchievementsAccountStore, showsHardcore: Bool = false) {
        self.init(store: store, showsHardcore: showsHardcore) { AchievementsPasswordNote() }
    }
}

/// "Your password is only sent to retroachievements.org…", for a footer of an app's own.
public struct AchievementsPasswordNote: View {
    public init() {}
    public var body: some View {
        Text("Your password is only sent to retroachievements.org to sign in; the sign-in token it gives back is kept in the Keychain.", bundle: .module)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
