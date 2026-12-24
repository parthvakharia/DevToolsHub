import DevTools
import Observation
import SwiftUI

@MainActor
@Observable
final class JWTModel {
    enum Mode: String, CaseIterable { case decode = "Decode", create = "Create" }
    enum SignatureResult { case valid, invalid, problem(String) }

    var mode = Mode.decode

    // Decode
    var token = "" { didSet { if token != oldValue { decode() } } }
    var verifyKey = JWTKey() { didSet { if verifyKey != oldValue { verify() } } }
    private(set) var decoded: JWT?
    private(set) var decodeError: String?
    private(set) var signature: SignatureResult?

    // Create
    var payload: String { didSet { if payload != oldValue { sign() } } }
    var algorithm = JWTAlgorithm.HS256 { didSet { if algorithm != oldValue { sign() } } }
    var keyID = "" { didSet { if keyID != oldValue { sign() } } }
    var signingKey = JWTKey() { didSet { if signingKey != oldValue { sign() } } }
    private(set) var signed = ""
    private(set) var signError: String?

    init() {
        let now = Int(Date().timeIntervalSince1970)
        payload = """
        {
          "sub": "1234567890",
          "name": "Test User",
          "iat": \(now),
          "exp": \(now + 3600)
        }
        """
    }

    private func decode() {
        decoded = nil
        decodeError = nil
        if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do { decoded = try JWT(token) }
            catch { decodeError = error.localizedDescription }
        }
        verify()
    }

    private func verify() {
        signature = nil
        guard let decoded else { return }
        // Wait for a key, unless the token has a problem no key can solve.
        guard !verifyKey.text.isEmpty || decoded.algorithm == nil else { return }
        do { signature = try decoded.verify(key: verifyKey) ? .valid : .invalid }
        catch { signature = .problem(error.localizedDescription) }
    }

    private func sign() {
        signed = ""
        signError = nil
        guard !signingKey.text.isEmpty else { return }
        do { signed = try JWT.sign(payload: payload, algorithm: algorithm, key: signingKey, keyID: keyID) }
        catch { signError = error.localizedDescription }
    }
}

struct JWTView: View {
    @Bindable var model: JWTModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Mode", selection: $model.mode) {
                ForEach(JWTModel.Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            switch model.mode {
            case .decode: decode
            case .create: create
            }
        }
        .padding()
        .navigationTitle("JWT")
    }

    @ViewBuilder private var decode: some View {
        Pane("Token") {
            CodeEditor("Token", text: $model.token).frame(minHeight: 60, maxHeight: 110)
        } actions: {
            PasteButton { model.token = $0 }
        }
        if let message = model.decodeError { ErrorLabel(message) }
        if let jwt = model.decoded {
            TimelineView(.periodic(from: .now, by: 1)) { JWTDates(jwt: jwt, now: $0.date) }
        }
        HStack(spacing: 12) {
            Pane("Header") {
                CodeEditor("Header", output: model.decoded?.header ?? "")
            } actions: {
                CopyButton(text: model.decoded?.header ?? "")
            }
            Pane("Payload") {
                CodeEditor("Payload", output: model.decoded?.payload ?? "")
            } actions: {
                CopyButton(text: model.decoded?.payload ?? "")
            }
        }
        KeyPane(
            title: "Check signature", key: $model.verifyKey,
            usesSecret: model.decoded?.algorithm?.usesSharedSecret ?? true)
        switch model.signature {
        case .valid:
            Label("The signature is valid for this key.", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case .invalid:
            Label("The signature doesn’t match this key.", systemImage: "xmark.seal.fill").foregroundStyle(.red)
        case .problem(let message): ErrorLabel(message)
        case nil:
            Text("Enter a secret or public key to check who signed this token. Decoding alone doesn’t prove it’s genuine.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var create: some View {
        HStack(spacing: 16) {
            Picker("Algorithm", selection: $model.algorithm) {
                ForEach(JWTAlgorithm.allCases, id: \.self) { Text($0.rawValue) }
            }
            .fixedSize()
            TextField("Key ID (optional)", text: $model.keyID).frame(maxWidth: 220)
        }
        Pane("Payload") { CodeEditor("Payload", text: $model.payload) }
        KeyPane(
            title: model.algorithm.usesSharedSecret ? "Secret" : "Private key",
            key: $model.signingKey, usesSecret: model.algorithm.usesSharedSecret)
        if let message = model.signError { ErrorLabel(message) }
        Pane("Signed token") {
            SecretText(label: "Signed token", text: model.signed).frame(minHeight: 60, maxHeight: 110)
        } actions: {
            CopyButton(text: model.signed, isSecret: true)
        }
    }
}

private struct JWTDates: View {
    let jwt: JWT
    let now: Date

    var body: some View {
        HStack(spacing: 16) {
            switch jwt.timeStatus(at: now) {
            case .expired: Label("Expired", systemImage: "clock.badge.xmark").foregroundStyle(.red)
            case .notYetValid: Label("Not valid yet", systemImage: "clock").foregroundStyle(.orange)
            case .active: Label("Not expired", systemImage: "clock.badge.checkmark").foregroundStyle(.green)
            case .noExpiry: Label("Never expires", systemImage: "infinity").foregroundStyle(.secondary)
            }
            date("Expires", jwt.expires)
            date("Starts", jwt.notBefore)
            date("Issued", jwt.issued)
            Spacer()
            Text(jwt.algorithmName).foregroundStyle(.secondary)
        }
        .font(.callout)
        .lineLimit(1)
    }

    @ViewBuilder private func date(_ title: String, _ value: Date?) -> some View {
        if let value {
            Text("\(title) \(value.formatted(date: .abbreviated, time: .shortened))")
                .help(value.formatted(.iso8601))
        }
    }
}

/// Keys are kept in memory only and are gone when the app quits.
private struct KeyPane: View {
    let title: String
    @Binding var key: JWTKey
    let usesSecret: Bool

    var body: some View {
        Pane(title) {
            CodeEditor(title, text: $key.text).frame(minHeight: 44, maxHeight: usesSecret ? 44 : 110)
        } actions: {
            if usesSecret {
                Toggle("Secret is Base64", isOn: $key.secretIsBase64)
            } else {
                Text("PEM format").foregroundStyle(.secondary)
            }
        }
    }
}
