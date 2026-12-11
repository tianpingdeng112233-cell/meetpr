import SwiftUI

#if os(iOS)
  import SafariServices

  private struct WebPage: Identifiable {
    let url: URL
    var id: URL { url }
  }

  private struct WebBrowser: UIViewControllerRepresentable {
    let page: WebPage

    func makeUIViewController(context: Context) -> SFSafariViewController {
      SFSafariViewController(url: page.url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
  }

  private struct InAppWebLinks: ViewModifier {
    @State private var page: WebPage?

    func body(content: Content) -> some View {
      content.environment(
        \.openURL,
        OpenURLAction { url in
          guard url.scheme == "https" else { return .systemAction }
          page = WebPage(url: url)
          return .handled
        }
      )
      .sheet(item: $page) { WebBrowser(page: $0).ignoresSafeArea() }
    }
  }
#endif

extension View {
  @ViewBuilder public func inAppWebLinks() -> some View {
    #if os(iOS)
      modifier(InAppWebLinks())
    #else
      self
    #endif
  }
}
