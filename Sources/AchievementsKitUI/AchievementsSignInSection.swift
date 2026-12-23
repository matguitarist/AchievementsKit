@_exported import AchievementsKit
import SwiftUI

/// Settings: sign in to RetroAchievements once. Put it in a `Form`. `footer` says where the app uses the
/// account; `showsHardcore` only for apps whose games RetroAchievements approved for hardcore.
public struct AchievementsSignInSection<Footer: View>: View {
    @Environment(\.locale) private var locale
    @Bindable private var store: AchievementsAccountStore
    private let showsHardcore: Bool
    private let footer: Footer
    @State private var username = ""
    @State private var password = ""
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case username, password
    }

    public init(store: AchievementsAccountStore, showsHardcore: Bool = false, @ViewBuilder footer: () -> Footer) {
        self.store = store
        self.showsHardcore = showsHardcore
        self.footer = footer()
    }

    public var body: some View {
        Section {
            if let account = store.account {
                LabeledContent {
                    HStack {
                        Text(account.username)
                        Button {
                            store.signOut()
                        } label: {
                            Text("Sign Out", bundle: .module)
                        }
                    }
                } label: {
                    Text("Signed in as", bundle: .module)
                }
                if showsHardcore {
                    Toggle(isOn: $store.hardcore) {
                        Text("Hardcore mode", bundle: .module)
                        Text("No save states, rewind, cheats or slow motion, for full points and the leaderboards.", bundle: .module)
                    }
                }
            } else {
                TextField(text: $username) {
                    Text("User Name", bundle: .module)
                }
                .textContentType(.username)
                .focused($focusedField, equals: .username)
                .onSubmit {
                    if password.isEmpty {
                        focusedField = .password
                    } else {
                        signIn()
                    }
                }
                .onChange(of: username) { store.clearError() }

                SecureField(text: $password) {
                    Text("Password", bundle: .module)
                }
                .textContentType(.password)
                .focused($focusedField, equals: .password)
                .onSubmit(signIn)
                .onChange(of: password) { store.clearError() }

                HStack {
                    if let error = store.error {
                        Text(error.message(locale: locale)).foregroundStyle(.orange).font(.callout)
                    }
                    Spacer()
                    Link(destination: URL(string: "https://retroachievements.org/createaccount.php")!) {
                        Text("Create an Account", bundle: .module)
                    }
                    if store.isSigningIn {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(action: signIn) {
                            Text("Sign In", bundle: .module)
                        }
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
            if store.account != nil { password = "" }
        }
    }

    /// The error in the person's language; the site's own words when it gave a reason. Same as `error.message`.
    public static func message(for error: AchievementsError) -> String { error.message }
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
