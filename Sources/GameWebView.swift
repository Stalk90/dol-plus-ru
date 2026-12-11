import SwiftUI
import WebKit
import UniformTypeIdentifiers

final class WebViewStore: ObservableObject {
    let webView: WKWebView

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptEnabled = true

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.minimumZoomScale = 1.0
        webView.scrollView.maximumZoomScale = 1.0
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        webView.pageZoom = 1.0
        webView.allowsBackForwardNavigationGestures = false
    }
}

struct GameWebView: UIViewRepresentable {
    let webView: WKWebView
    let url: URL
    let zoom: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(zoom: zoom)
    }

    func makeUIView(context: Context) -> WKWebView {
        webView.navigationDelegate = context.coordinator
        context.coordinator.applyZoom(to: webView)
        if webView.url == nil {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.zoom = zoom
        context.coordinator.applyZoom(to: uiView)
    }

    private var scaledZoom: Double {
        // 100% in the menu matches the old 60% rendering.
        zoom * 0.6
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var zoom: Double

        init(zoom: Double) {
            self.zoom = zoom
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyZoom(to: webView)
        }

        func applyZoom(to webView: WKWebView) {
            let scale = CGFloat(zoom * 0.6)
            webView.pageZoom = 1.0
            webView.scrollView.minimumZoomScale = scale
            webView.scrollView.maximumZoomScale = scale
            webView.scrollView.bouncesZoom = false
            webView.scrollView.zoomScale = scale
            webView.scrollView.setZoomScale(scale, animated: false)

            for delay in [0.2, 0.6, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView] in
                    guard let webView else { return }
                    webView.scrollView.minimumZoomScale = scale
                    webView.scrollView.maximumZoomScale = scale
                    webView.scrollView.zoomScale = scale
                }
            }
        }
    }
}

struct GameScreen: View {
    let version: GameVersion

    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = WebViewStore()
    @State private var showingImporter = false
    @State private var alertText = ""
    @State private var showingAlert = false
    @AppStorage("gameZoomV2") private var gameZoom: Double = 1.0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GameWebView(webView: store.webView, url: version.url, zoom: gameZoom)
                .ignoresSafeArea()

            Menu {
                Button {
                    quickSave()
                } label: {
                    Label("Быстрое сохранение", systemImage: "square.and.arrow.down")
                }

                Button {
                    quickLoad()
                } label: {
                    Label("Быстрая загрузка", systemImage: "square.and.arrow.up")
                }

                Divider()

                Button {
                    exportSave()
                } label: {
                    Label("Экспорт в файл…", systemImage: "doc.badge.plus")
                }

                Button {
                    showingImporter = true
                } label: {
                    Label("Импорт из файла…", systemImage: "doc.badge.arrow.up")
                }

                Menu("Масштаб") {
                    Button("80%") { gameZoom = 0.8 }
                    Button("90%") { gameZoom = 0.9 }
                    Button("100%") { gameZoom = 1.0 }
                }

                Divider()

                Button(role: .destructive) {
                    dismiss()
                } label: {
                    Label("Закрыть игру", systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(.top, 8)
            .padding(.trailing, 12)
        }
        .background(Color.black)
        .statusBarHidden(true)
        .sheet(isPresented: $showingImporter) {
            DocumentPicker { url in
                importSave(from: url)
            }
        }
        .alert("DoL+ RU", isPresented: $showingAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertText)
        }
    }

    private var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private var quickSaveURL: URL {
        documents.appendingPathComponent("QuickSave.save")
    }

    private func quickSave() {
        store.webView.evaluateJavaScript("Save.serialize()") { result, error in
            DispatchQueue.main.async {
                guard error == nil, let text = result as? String, !text.isEmpty else {
                    show("Не удалось получить сохранение. Проверь, что игра загрузилась.")
                    return
                }
                do {
                    try text.write(to: quickSaveURL, atomically: true, encoding: .utf8)
                    show("Быстрое сохранение записано.")
                } catch {
                    show("Ошибка записи: \(error.localizedDescription)")
                }
            }
        }
    }

    private func quickLoad() {
        guard let text = try? String(contentsOf: quickSaveURL, encoding: .utf8) else {
            show("Быстрое сохранение не найдено.")
            return
        }
        importSave(text: text)
    }

    private func exportSave() {
        store.webView.evaluateJavaScript("Save.serialize()") { result, error in
            guard error == nil, let text = result as? String, !text.isEmpty else {
                DispatchQueue.main.async {
                    show("Не удалось получить сохранение.")
                }
                return
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HH-mm"
            let name = "DoLPlus-\(formatter.string(from: Date())).save"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                DispatchQueue.main.async {
                    share(url)
                }
            } catch {
                DispatchQueue.main.async {
                    show("Ошибка экспорта: \(error.localizedDescription)")
                }
            }
        }
    }

    private func importSave(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
        }

        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            show("Не удалось прочитать файл сохранения.")
            return
        }
        importSave(text: text)
    }

    private func importSave(text: String) {
        guard let data = try? JSONEncoder().encode(text),
              let quoted = String(data: data, encoding: .utf8) else {
            show("Ошибка подготовки сохранения.")
            return
        }

        let js = """
        (function () {
            const text = \(quoted);
            const file = new File([text], "import.save", { type: "text/plain" });
            if (window.DoLSave && DoLSave.import) {
                DoLSave.import([file]);
            } else if (window.DeserializeGame) {
                DeserializeGame(text);
            }
        })();
        """

        store.webView.evaluateJavaScript(js) { _, error in
            DispatchQueue.main.async {
                if let error {
                    show("Ошибка импорта: \(error.localizedDescription)")
                }
            }
        }
    }

    private func share(_ url: URL) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }

        var controller = root
        while let presented = controller.presentedViewController {
            controller = presented
        }

        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(
                x: controller.view.bounds.midX,
                y: controller.view.bounds.midY,
                width: 0,
                height: 0
            )
        }
        controller.present(activity, animated: true)
    }

    private func show(_ text: String) {
        alertText = text
        showingAlert = true
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.data, .text, .json, .item],
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
