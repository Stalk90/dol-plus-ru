import SwiftUI
import WebKit
import UIKit
import UniformTypeIdentifiers

final class WebViewStore: ObservableObject {
    let webView: WKWebView
    weak var container: GameContainerView?

    /// 100% in the menu equals this scale (the old, proven 60% view).
    static let defaultZoom: CGFloat = 0.6
    static let minZoom: CGFloat = 0.3
    static let maxZoom: CGFloat = 1.0
    static let zoomKey = "gameZoomScale"

    static func clampZoom(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }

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

    var savedZoom: CGFloat {
        let value = UserDefaults.standard.double(forKey: Self.zoomKey)
        guard value >= Double(Self.minZoom), value <= Double(Self.maxZoom), value > 0 else {
            return Self.defaultZoom
        }
        return Self.clampZoom(CGFloat(value))
    }

    /// Applies the zoom and remembers it for the next launch.
    func applyZoom(_ raw: CGFloat) {
        let scale = Self.clampZoom(raw)
        UserDefaults.standard.set(Double(scale), forKey: Self.zoomKey)
        container?.setZoom(scale)
    }

    func applySavedZoom() {
        applyZoom(savedZoom)
    }

    func saveZoom(_ raw: CGFloat) {
        let scale = Self.clampZoom(raw)
        UserDefaults.standard.set(Double(scale), forKey: Self.zoomKey)
    }
}

/// Hosts the web view at a virtual size larger than the screen and scales it
/// back down. The page lays out at the larger size (like browser zoom), so the
/// content reflows to fill the width instead of leaving black bars.
final class GameContainerView: UIView {
    let webView: WKWebView
    var onZoomChanged: ((CGFloat) -> Void)?

    /// Fraction of the top safe area kept as a black frame above the page so
    /// text never runs under the Dynamic Island. 1.0 = full safe area (well
    /// below the island), 0 = no inset.
    static let topInsetFactor: CGFloat = 0.85

    private(set) var zoom: CGFloat = 1.0
    private var pinchStartZoom: CGFloat = 1.0

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        addSubview(webView)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func topInset(safeAreaTop: CGFloat, factor: CGFloat = topInsetFactor) -> CGFloat {
        max(0, safeAreaTop * min(max(factor, 0), 1))
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    func setZoom(_ value: CGFloat) {
        let clamped = WebViewStore.clampZoom(value)
        guard abs(clamped - zoom) > 0.0001 else { return }
        zoom = clamped
        setNeedsLayout()
        layoutIfNeeded()
    }

    static func layoutSize(for bounds: CGSize, zoom: CGFloat) -> CGSize {
        let scale = max(zoom, 0.0001)
        return CGSize(width: bounds.width / scale, height: bounds.height / scale)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let inset = Self.topInset(safeAreaTop: safeAreaInsets.top)
        let available = CGSize(width: bounds.width, height: max(bounds.height - inset, 1))
        let layoutSize = Self.layoutSize(for: available, zoom: zoom)
        webView.transform = .identity
        webView.layer.anchorPoint = CGPoint(x: 0, y: 0)
        webView.layer.position = CGPoint(x: 0, y: inset)
        webView.bounds = CGRect(origin: .zero, size: layoutSize)
        webView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartZoom = zoom
        case .changed:
            let proposed = min(
                max(pinchStartZoom * gesture.scale, WebViewStore.minZoom),
                WebViewStore.maxZoom
            )
            if abs(proposed - zoom) > 0.002 {
                zoom = proposed
                setNeedsLayout()
                layoutIfNeeded()
            }
        case .ended, .cancelled:
            onZoomChanged?(zoom)
        default:
            break
        }
    }
}

struct GameWebView: UIViewRepresentable {
    let store: WebViewStore
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeUIView(context: Context) -> GameContainerView {
        let container = GameContainerView(webView: store.webView)
        container.onZoomChanged = { [store] scale in
            store.saveZoom(scale)
        }
        store.container = container
        container.setZoom(store.savedZoom)

        store.webView.navigationDelegate = context.coordinator
        if store.webView.url == nil {
            store.webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return container
    }

    func updateUIView(_ uiView: GameContainerView, context: Context) {
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let store: WebViewStore

        init(store: WebViewStore) {
            self.store = store
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            store.container?.setNeedsLayout()
            store.container?.layoutIfNeeded()
        }
    }
}

struct GameScreen: View {
    let version: GameVersion
    @ObservedObject var installer: GameInstaller

    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = WebViewStore()
    @State private var showingImporter = false
    @State private var showingChangelog = false
    @State private var alertText = ""
    @State private var showingAlert = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GameWebView(store: store, url: version.url)
                .ignoresSafeArea()

            Menu {
                Button("Версия \(AppInfo.version)") { }
                    .disabled(true)

                if let tag = installer.installedVersion ?? installer.translation?.tag {
                    Button("Перевод \(GameUpdateLogic.displayVersion(for: tag))") { }
                        .disabled(true)
                }

                Button {
                    showingChangelog = true
                } label: {
                    Label("Что нового в переводе", systemImage: "sparkles")
                }

                Divider()

                Menu("Масштаб") {
                    Button("50%") { store.applyZoom(0.30) }
                    Button("60%") { store.applyZoom(0.36) }
                    Button("70%") { store.applyZoom(0.42) }
                    Button("80%") { store.applyZoom(0.48) }
                    Button("90%") { store.applyZoom(0.54) }
                    Button("100%") { store.applyZoom(0.60) }
                    Button("110%") { store.applyZoom(0.66) }
                    Divider()
                    Button("Сбросить (100%)") { store.applyZoom(WebViewStore.defaultZoom) }
                }

                Divider()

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

                Divider()

                Button {
                    Task { await installer.checkForUpdate(force: true) }
                } label: {
                    Label("Проверить обновление", systemImage: "cloud")
                }

                if installer.updateAvailable, let latest = installer.latestDisplayVersion {
                    Button {
                        dismiss()
                    } label: {
                        Label("Доступно обновление: \(latest)", systemImage: "arrow.down.circle")
                    }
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
        .sheet(isPresented: $showingChangelog) {
            ChangelogView(
                translation: installer.translation,
                installedTag: installer.installedVersion
            )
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
