import BrickStoreKit
import SwiftUI

/// Pasting a BrickStock access token from BrickLink's access management page.
struct SignInView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var error: String?

    private var account: BrickLinkAccount { workspace.account }
    private var trimmed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isWellFormed: Bool { BrickLink.AccountClient.isWellFormed(accessToken: trimmed) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("BrickStock signs in to BrickLink with an access token. On BrickLink’s BrickStore Access page, choose Renew Token, then Copy to Clipboard, and paste it here.")
                    Link(destination: BrickLink.WebPage.accessManagement) {
                        Label("Open BrickStore Access on BrickLink", systemImage: "safari")
                    }
                }
                Section {
                    TextField("Access Token", text: $token, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(3 ... 6)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(signIn)
                    PasteButton(payloadType: String.self) { strings in
                        if let string = strings.first { token = string }
                    }
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(.red)
                    } else if !trimmed.isEmpty, !isWellFormed {
                        Text("An access token is 171 letters, digits, “-” and “_”.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Sign In to BrickLink")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if account.isSigningIn {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Sign In", action: signIn)
                            .disabled(!isWellFormed)
                    }
                }
            }
        }
        .frame(minWidth: 360, idealWidth: 460, minHeight: 320)
    }

    private func signIn() {
        guard isWellFormed, !account.isSigningIn else { return }
        Task {
            do {
                try await account.signIn(accessToken: trimmed)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The BrickLink account: sign-in state and Sign Out (the Mac's Settings window; a sheet elsewhere).
struct AccountSettingsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var isSigningIn = false
    @State private var confirmsSignOut = false
    @State private var error: String?

    private var account: BrickLinkAccount { workspace.account }

    var body: some View {
        Form {
            Section {
                if account.hasAccessToken {
                    LabeledContent("Status") {
                        if account.isDemo {
                            Label("Demo Account", systemImage: "person.crop.circle.badge.questionmark")
                        } else if account.isAuthenticated {
                            Label("Signed In", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if let error = account.authenticationError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        } else {
                            Text("Signed In")
                        }
                    }
                    if account.authenticationError != nil {
                        Button("Sign In Again…") { isSigningIn = true }
                    }
                    Button("Sign Out…", role: .destructive) { confirmsSignOut = true }
                } else {
                    Text("Sign in to work with your store inventory, orders, wanted lists and shopping carts.")
                        .foregroundStyle(.secondary)
                    Button("Sign In…") { isSigningIn = true }
                }
            } header: {
                Text("BrickLink")
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Account")
        .sheet(isPresented: $isSigningIn) { SignInView() }
        .confirmationDialog("Sign Out of BrickLink?", isPresented: $confirmsSignOut) {
            Button("Sign Out", role: .destructive) {
                Task {
                    do { try await workspace.signOut() } catch { self.error = error.localizedDescription }
                }
            }
        } message: {
            Text("Your downloaded store inventory, orders, wanted lists and carts are removed from this device, including changes you haven’t uploaded. Inventories saved to the library stay.")
        }
    }
}

/// Shown in place of BrickLink content while signed out.
struct SignInPrompt: View {
    let section: BrickLinkSection
    let window: WindowModel

    var body: some View {
        ContentUnavailableView {
            Label { Text(section.title) } icon: { Image(systemName: section.systemImage) }
        } description: {
            Text("Sign in to BrickLink to download your store inventory, orders, wanted lists and carts.")
        } actions: {
            Button("Sign In…") { window.isSigningIn = true }
                .buttonStyle(.borderedProminent)
        }
        .navigationTitle(Text(section.title))
    }
}
