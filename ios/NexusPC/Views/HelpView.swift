import SwiftUI

/// More → Help & Support (docs/design/ios-strings-review.md, section 2): four articles, then Diagnostics.
/// "Contact Support" appears only with a real SUPPORT_URL, so there is no support row yet.
struct HelpView: View {
    let controller: PCController

    /// One article: a title key `help.<id>` and a body key `help.<id>.body`.
    struct Article: Identifiable, Sendable {
        let id: String
        let title: LocalizedStringResource
        let body: LocalizedStringResource
        let systemImage: String
    }

    static let articles: [Article] = [
        Article(id: "connect", title: "help.connect", body: "help.connect.body", systemImage: "qrcode.viewfinder"),
        Article(id: "permissions", title: "help.permissions", body: "help.permissions.body", systemImage: "checkmark.shield"),
        Article(id: "offline", title: "help.offline", body: "help.offline.body", systemImage: "wifi.exclamationmark"),
        Article(id: "pro", title: "help.pro", body: "help.pro.body", systemImage: "star"),
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: Theme.Space.m) {
                    ForEach(Self.articles) { article in
                        NavigationLink {
                            HelpArticleView(article: article)
                        } label: {
                            NavRow(title: article.title, systemImage: article.systemImage)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    NavigationLink {
                        DiagnosticsView(controller: controller)
                    } label: {
                        NavRow(title: "diag.title", systemImage: "stethoscope")
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("more.help"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A Help article: title and full text, Dynamic Type, never truncated.
struct HelpArticleView: View {
    let article: HelpView.Article

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                GlassCard {
                    Text(article.body)
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text(article.title))
        .navigationBarTitleDisplayMode(.inline)
    }
}
