import AuthenticationServices
import MemoKit
import SwiftUI

/// The first screen, until somebody is signed in.
struct LoginScreen: View {
    private nonisolated static let splitWidth = 768.0
    private static let features = ["featureFolder", "featureOffline", "featureDevice", "featureTrash"]

    @State private var pending: LoginProvider?
    @State private var error: String?
    @State private var isSplit = false
    @Environment(AppModel.self) private var model
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            if !Platform.isPhone { PageBar(words.brand) }
            ThinScroll {
                let layout = isSplit ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    account.frame(maxWidth: .infinity, maxHeight: isSplit ? .infinity : nil, alignment: .top)
                    if isSplit { Hairline(isVertical: true) }
                    featureList.frame(maxWidth: isSplit ? 320 : .infinity, maxHeight: isSplit ? .infinity : nil, alignment: .top)
                }
            }
        }
        .background { Rectangle().fill(.card).ignoresSafeArea() }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.splitWidth } action: { isSplit = $0 }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 0) {
            if Platform.isPhone { Text(verbatim: words.brand).font(.memo(34, .semibold)).foregroundStyle(.ink).padding(.horizontal, Hand.side).padding(.top, 72) } else {
                SectionBar(words("app.login.account"), eyebrow: "AUTH")
            }
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: words("loginTitle")).text(.xl, .semibold, lineHeight: 28).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: words("loginDescription")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).frame(maxWidth: 448, alignment: .leading)
                }
                if let error { alert(words("app.login.failed"), error) }
                if Platform.isPhone { VStack(spacing: 12) { buttons }.environment(\.isSheetFooter, true).padding(.top, 8) } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { buttons }
                        VStack(spacing: 8) { buttons }
                    }
                }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 24)
        }
    }

    private func alert(_ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(.triangleAlert, size: 16)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).text(.xs, .medium)
                Text(verbatim: description).text(.xs, lineHeight: 18)
            }
        }
        .foregroundStyle(.destructive)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 448, alignment: .leading)
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.destructive.faded(0.35)) }
    }

    private var buttons: some View {
        ForEach(LoginProvider.allCases, id: \.self) { provider in
            Button { signIn(provider) } label: {
                HStack(spacing: 8) {
                    if pending == provider { Spinner() } else { Image(provider.rawValue).renderingMode(.template).resizable().frame(width: 14, height: 14) }
                    Text(verbatim: words("app.login.\(provider.rawValue)"))
                }
            }
            .buttonStyle(BoxButtonStyle(look: .strong, size: .lg))
            .disabled(pending != nil && pending != provider)
            .allowsHitTesting(pending == nil)
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isSplit { Hairline() }
            SectionBar(words("features"))
            ForEach(Self.features, id: \.self) { feature in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: words("\(feature)Title")).text(.xs, .medium).foregroundStyle(.ink)
                    Text(verbatim: words("\(feature)Description")).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk)
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                Hairline()
            }
        }
    }

    /// The browser of the system signs in, and gives a code to the app that only this attempt can use.
    private func signIn(_ provider: LoginProvider) {
        (pending, error) = (provider, nil)
        Task {
            defer { pending = nil }
            do {
                let attempt = SignIn()
                let answer = try await browser.authenticate(using: attempt.address(provider), callback: .customScheme(MemoRoute.scheme), additionalHeaderFields: [:])
                guard let code = SignIn.code(in: answer) else { return error = words("app.login.tryAgainLater") }
                try await attempt.finish(code: code, at: model.hub)
                await model.checkAccount()
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            } catch {
                self.error = (error as? HubError)?.isNetwork == true ? words("app.login.networkFailed") : words("app.login.tryAgainLater")
            }
        }
    }
}
