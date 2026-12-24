import SwiftUI
import WebKit

struct DASHExperiment: View {
    var smokeTest = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if Bundle.main.url(forResource: "DASHExperiment", withExtension: "html") != nil {
                    Text("Tap Start DASH test and listen for spoken digits. Then tap Test seek.")
                    DASHExperimentPlayer(smokeTest: smokeTest)
                        .frame(height: 440)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    ContentUnavailableView(
                        "Sample unavailable",
                        systemImage: "film",
                        description: Text("Use the DASH prerelease IPA, which includes the test media."))
                }
            }.padding()
        }
        .navigationTitle("DASH playback test")
    }
}

private struct DASHExperimentPlayer: UIViewRepresentable {
    let smokeTest: Bool

    func makeCoordinator() -> Coordinator { Coordinator(smokeTest: smokeTest) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "dashExperiment")
        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        guard let source = Bundle.main.url(forResource: "DASHExperiment", withExtension: "html"),
            var html = try? String(contentsOf: source, encoding: .utf8)
        else { return view }
        if smokeTest {
            html = html.replacingOccurrences(of: "\"autoplay\":false", with: "\"autoplay\":true")
        }
        view.loadHTMLString(html, baseURL: URL(string: "https://dash-test.homeplay.invalid/"))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "dashExperiment")
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler {
        let smokeTest: Bool

        init(smokeTest: Bool) { self.smokeTest = smokeTest }

        func userContentController(
            _ controller: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            #if targetEnvironment(simulator)
                guard smokeTest, message.frameInfo.isMainFrame,
                    let values = message.body as? [String: String],
                    let state = values["state"], ["passed", "error", "unsupported"].contains(state)
                else { return }
                let result = URL.documentsDirectory.appendingPathComponent("dash-smoke-result.txt")
                try? state.write(to: result, atomically: true, encoding: .utf8)
            #endif
        }
    }
}
