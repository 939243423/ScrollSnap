import SwiftUI
import WebKit

public struct WebCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    public let onCaptured: (StitchSession) -> Void
    
    @State private var urlInputText: String = ""
    @State private var isLoading: Bool = false
    @State private var hasLoadedPage: Bool = false
    @State private var estimatedProgress: Double = 0.0
    @State private var canGoBack: Bool = false
    @State private var canGoForward: Bool = false
    @State private var pageTitle: String = AppL10n.t("网页长截图", "Web Capture")
    @State private var isCapturing: Bool = false
    @State private var captureStatusHint: String = ""
    @State private var recentURLs: [String] = UserDefaults.standard.stringArray(forKey: "ScrollSnap_RecentWebCaptureURLs") ?? []
    @FocusState private var isURLFieldFocused: Bool
    
    private let initialURL: URL?
    
    // Internal WebKit webView holder
    @State private var webView = WKWebView()
    
    public init(initialURL: URL? = nil, onCaptured: @escaping (StitchSession) -> Void) {
        self.initialURL = initialURL
        if let initial = initialURL {
            self._urlInputText = State(initialValue: initial.absoluteString)
        }
        self.onCaptured = onCaptured
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Top Clean Navigation Bar
                urlSearchBar
                
                // Animated Loading Progress Strip
                if isLoading && estimatedProgress < 1.0 {
                    GeometryReader { p in
                        Rectangle()
                            .fill(ScrollSnapTheme.Colors.primaryGradient)
                            .frame(width: p.size.width * CGFloat(estimatedProgress), height: 2.5)
                            .animation(.linear(duration: 0.2), value: estimatedProgress)
                    }
                    .frame(height: 2.5)
                } else {
                    Divider()
                }
                
                // Native WebKit Viewport (or clean start view until user opens/pastes a URL)
                ZStack(alignment: .bottom) {
                    if hasLoadedPage || isLoading {
                        NativeWebViewRepresentable(
                            webView: webView,
                            isLoading: $isLoading,
                            progress: $estimatedProgress,
                            canGoBack: $canGoBack,
                            canGoForward: $canGoForward,
                            pageTitle: $pageTitle
                        )
                    } else {
                        webCaptureStartPlaceholder
                    }
                    
                    // Floating Bottom Navigation & Capture Dock
                    bottomFloatingDock
                }
            }
            .navigationTitle(hasLoadedPage && !pageTitle.isEmpty ? pageTitle : AppL10n.t("网页长截图", "Web Capture"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(AppL10n.t("取消", "Cancel")) {
                        dismiss()
                    }
                    .font(.body)
                }
            }
            .onAppear {
                if let initial = initialURL {
                    loadURL(urlString: initial.absoluteString)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        isURLFieldFocused = true
                    }
                }
            }
        }
    }
    
    // MARK: - Search & URL Bar
    
    private var urlSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            
            TextField(AppL10n.t("输入或粘贴网页地址...", "Enter URL or search..."), text: $urlInputText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isURLFieldFocused)
                .font(.system(size: 15))
                .onSubmit {
                    loadURL(urlString: urlInputText)
                }
            
            if !urlInputText.isEmpty {
                Button {
                    urlInputText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            
            if isLoading {
                Button {
                    webView.stopLoading()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    loadURL(urlString: urlInputText)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }
    
    // MARK: - Bottom Floating Safari Dock
    
    private var bottomFloatingDock: some View {
        HStack(spacing: 20) {
            // Backward Button
            Button {
                webView.goBack()
                HapticFeedbackManager.shared.triggerSelection()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
            }
            .disabled(!canGoBack)
            
            // Forward Button
            Button {
                webView.goForward()
                HapticFeedbackManager.shared.triggerSelection()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
            }
            .disabled(!canGoForward)
            
            // Paste Clipboard Link
            Button {
                pasteFromClipboard()
            } label: {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 16, weight: .semibold))
            }
            
            Spacer()
            
            // Primary One-Click Full-Page Capture Capsule
            Button {
                captureFullPage()
            } label: {
                HStack(spacing: 6) {
                    if isCapturing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text(captureStatusHint.isEmpty ? AppL10n.t("渲染中...", "Rendering...") : captureStatusHint)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 14, weight: .bold))
                        Text(AppL10n.t("截取整页", "Capture Full Page"))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(ScrollSnapTheme.Colors.primaryGradient)
                .clipShape(Capsule())
                .shadow(color: ScrollSnapTheme.Colors.brandAccent.opacity(0.28), radius: 8, y: 3)
            }
            .disabled(isCapturing || isLoading || !hasLoadedPage)
            .opacity(hasLoadedPage ? 1.0 : 0.45)
            .buttonStyle(ScrollSnapButtonStyle.bouncy)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .liquidGlassPill()
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
    
    private var webCaptureStartPlaceholder: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "safari")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 28)
                    
                    Text(AppL10n.t("输入或粘贴网页链接", "Enter or Paste a Web Link"))
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                    
                    Text(AppL10n.t("打开文章、帖子或网页后，可一键生成整页长图", "Load any article or webpage, then capture the entire page cleanly"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                
                Button {
                    pasteFromClipboard()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                        Text(AppL10n.t("粘贴剪贴板链接并打开", "Paste Link & Open"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(Color.accentColor.opacity(0.12))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                
                if !recentURLs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(AppL10n.t("最近打开", "Recent"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(AppL10n.t("清空", "Clear")) {
                                recentURLs.removeAll()
                                UserDefaults.standard.removeObject(forKey: "ScrollSnap_RecentWebCaptureURLs")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        
                        ForEach(recentURLs, id: \.self) { urlStr in
                            Button {
                                loadURL(urlString: urlStr)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Text(urlStr)
                                        .font(.footnote)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 100)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
    
    // MARK: - Logic
    
    private func pasteFromClipboard() {
        #if canImport(UIKit)
        if let clip = UIPasteboard.general.string {
            let extracted = cleanExtractURL(from: clip)
            self.urlInputText = extracted
            loadURL(urlString: extracted)
            HapticFeedbackManager.shared.triggerSnap()
        }
        #endif
    }
    
    private func cleanExtractURL(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Find embedded http/https URL if user pasted mixed text
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
           let match = detector.firstMatch(in: trimmed, options: [], range: NSRange(location: 0, length: trimmed.utf16.count)),
           let range = Range(match.range, in: trimmed) {
            let found = String(trimmed[range])
            return sanitizeURLString(found)
        }
        
        return sanitizeURLString(trimmed)
    }
    
    private func sanitizeURLString(_ string: String) -> String {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if !trimmed.contains(".") && !trimmed.contains("://") {
            var searchComponents = URLComponents()
            searchComponents.scheme = "https"
            searchComponents.host = "www.bing.com"
            searchComponents.path = "/search"
            searchComponents.queryItems = [URLQueryItem(name: "q", value: trimmed)]
            return searchComponents.url?.absoluteString ?? "https://www.bing.com"
        }
        var formatted = trimmed
        if !formatted.hasPrefix("http://") && !formatted.hasPrefix("https://") {
            formatted = "https://" + formatted
        }
        guard var components = URLComponents(string: formatted) else {
            return formatted
        }
        
        // Strip common tracking queries for cleaner screenshots and privacy protection
        let trackingKeys: Set<String> = [
            "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
            "spm_id_from", "from_source", "from=singlemessage", "isappinstalled",
            "fbclid", "gclid", "share_token"
        ]
        
        if let queryItems = components.queryItems {
            let filtered = queryItems.filter { !trackingKeys.contains($0.name.lowercased()) }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }
        
        return components.url?.absoluteString ?? formatted
    }
    
    private func loadURL(urlString: String) {
        let sanitized = sanitizeURLString(urlString)
        guard !sanitized.isEmpty else { return }
        self.urlInputText = sanitized
        self.isURLFieldFocused = false
        if let url = URL(string: sanitized) {
            self.hasLoadedPage = true
            self.isLoading = true
            recordRecentURL(sanitized)
            webView.load(URLRequest(url: url))
        }
    }
    
    private func recordRecentURL(_ urlString: String) {
        var updated = recentURLs.filter { $0 != urlString }
        updated.insert(urlString, at: 0)
        if updated.count > 4 {
            updated = Array(updated.prefix(4))
        }
        recentURLs = updated
        UserDefaults.standard.set(updated, forKey: "ScrollSnap_RecentWebCaptureURLs")
    }
    
    private func captureFullPage() {
        guard !isCapturing else { return }
        isCapturing = true
        captureStatusHint = AppL10n.t("正在生成完整网页长截图...", "Capturing full webpage...")
        HapticFeedbackManager.shared.triggerSnap()
        
        // Wait for web fonts & layout ready before capturing to prevent blank elements
        let checkFontsScript = "document.fonts ? document.fonts.ready.then(() => true) : Promise.resolve(true)"
        webView.evaluateJavaScript(checkFontsScript) { _, _ in
            // 优先使用 iOS 原生 WebKit createPDF 生成全页长图（零黑屏、完整捕获视口外所有内容）
            let pdfConfiguration = WKPDFConfiguration()
            
            self.webView.createPDF(configuration: pdfConfiguration) { result in
                switch result {
                case .success(let pdfData):
                    Task.detached(priority: .userInitiated) {
                        if let renderedImage = Self.renderPDFDataToImage(pdfData),
                           let data = renderedImage.jpegData(compressionQuality: 0.92) {
                            await MainActor.run {
                                self.finishWebCapture(image: renderedImage, data: data)
                            }
                            return
                        }
                        await MainActor.run {
                            // 若 PDF 栅格化失败，走备用快照逻辑
                            self.fallbackSnapshotCapture()
                        }
                    }
                    
                case .failure:
                    self.fallbackSnapshotCapture()
                }
            }
        }
    }
    
    private func fallbackSnapshotCapture() {
        let fallbackConfig = WKSnapshotConfiguration()
        fallbackConfig.afterScreenUpdates = true
        self.webView.takeSnapshot(with: fallbackConfig) { fallbackImg, error in
            if let fallbackImg = fallbackImg, let fallbackData = fallbackImg.jpegData(compressionQuality: 0.92) {
                self.finishWebCapture(image: fallbackImg, data: fallbackData)
            } else {
                self.isCapturing = false
                self.captureStatusHint = AppL10n.t("截图失败，请刷新页面后重试", "Capture failed. Reload page and try again.")
                HapticFeedbackManager.shared.triggerWarning()
            }
        }
    }
    
    private nonisolated static func renderPDFDataToImage(_ data: Data) -> UIImage? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider) else {
            return nil
        }
        
        let pageCount = document.numberOfPages
        guard pageCount > 0, let firstPage = document.page(at: 1) else {
            return nil
        }
        
        let firstPageRect = firstPage.getBoxRect(.mediaBox)
        guard firstPageRect.width > 0, firstPageRect.height > 0 else { return nil }
        
        // 保证清晰度同时控制内存占用，最大宽度 1170（Retina 宽度）
        let targetWidth: CGFloat = min(max(firstPageRect.width * 2.0, 750), 1170)
        let scale = targetWidth / firstPageRect.width
        
        // 计算跨越所有 PDF 页面的完整高度，杜绝多页长文被截断
        var totalScaledHeight: CGFloat = 0
        var pageRects: [CGRect] = []
        pageRects.reserveCapacity(pageCount)
        
        for i in 1...pageCount {
            guard let page = document.page(at: i) else { continue }
            let box = page.getBoxRect(.mediaBox)
            pageRects.append(box)
            totalScaledHeight += box.height * scale
        }
        
        guard totalScaledHeight > 0 else { return nil }
        
        // 内存保护：限制最大高度上限为 20,480px
        let targetHeight = min(totalScaledHeight, 20480.0)
        let heightScale = (totalScaledHeight > 20480.0) ? (20480.0 / totalScaledHeight) : 1.0
        let effectiveScale = scale * heightScale
        let targetSize = CGSize(width: targetWidth, height: targetHeight)
        
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        
        return renderer.image { ctx in
            UIColor.white.set()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            
            var currentY: CGFloat = 0
            for i in 1...pageCount {
                guard let page = document.page(at: i) else { continue }
                let box = (i - 1 < pageRects.count) ? pageRects[i - 1] : page.getBoxRect(.mediaBox)
                let pageScaledH = box.height * effectiveScale
                
                ctx.cgContext.saveGState()
                ctx.cgContext.clip(to: CGRect(x: 0, y: currentY, width: targetWidth, height: pageScaledH))
                
                let tx = -box.origin.x * effectiveScale
                let ty = currentY + (box.origin.y + box.height) * effectiveScale
                ctx.cgContext.translateBy(x: tx, y: ty)
                ctx.cgContext.scaleBy(x: effectiveScale, y: -effectiveScale)
                ctx.cgContext.drawPDFPage(page)
                ctx.cgContext.restoreGState()
                
                currentY += pageScaledH
            }
        }
    }
    
    private func finishWebCapture(image: UIImage, data: Data) {
        let importId = UUID()
        let sessionId = UUID()
        defer { SharedStore.shared.cleanupImportDirectory(importId: importId) }
        
        if let tempPath = SharedStore.shared.writeImportSlice(data: data, index: 0, importId: importId) {
            let persistedPaths = SharedStore.shared.persistSessionSlices(fromRelativePaths: [tempPath], sessionId: sessionId)
            let finalPath = persistedPaths.first ?? tempPath
            let item = StitchItem(
                relativeFilePath: finalPath,
                originalWidth: image.size.width * image.scale,
                originalHeight: image.size.height * image.scale,
                calculatedOverlapWithPrevious: 0,
                manualOffsetAdjustment: 0,
                optimalSeamLineY: 0
            )
            
            let titleClean = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let session = StitchSession(
                id: sessionId,
                source: .webViewFullPage,
                presetMode: .webArticle,
                slices: [item],
                title: titleClean.isEmpty ? "\(AppL10n.t("网页长截图", "WebCapture"))_\(Int(Date().timeIntervalSince1970))" : titleClean
            )
            
            HapticFeedbackManager.shared.triggerSuccess()
            SoundEffectManager.shared.playShutter()
            
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                onCaptured(session)
            }
        }
        isCapturing = false
    }
}

// MARK: - Native WebKit UIViewRepresentable with KVO Binding

private struct NativeWebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView
    @Binding var isLoading: Bool
    @Binding var progress: Double
    @Binding var canGoBack: Bool
    @Binding var canGoForward: Bool
    @Binding var pageTitle: String
    
    func makeUIView(context: Context) -> WKWebView {
        webView.navigationDelegate = context.coordinator
        context.coordinator.setupObservers(for: webView)
        return webView
    }
    
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, WKNavigationDelegate {
        var parent: NativeWebViewRepresentable
        private var observations: [NSKeyValueObservation] = []
        
        init(_ parent: NativeWebViewRepresentable) {
            self.parent = parent
        }
        
        func setupObservers(for webView: WKWebView) {
            observations.append(
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.parent.progress = wv.estimatedProgress
                    }
                }
            )
            observations.append(
                webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.parent.canGoBack = wv.canGoBack
                    }
                }
            )
            observations.append(
                webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.parent.canGoForward = wv.canGoForward
                    }
                }
            )
            observations.append(
                webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        if let title = wv.title, !title.isEmpty {
                            self?.parent.pageTitle = title
                        }
                    }
                }
            )
        }
        
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
        }
        
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
        }
        
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }
        
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }
        
        deinit {
            observations.removeAll()
        }
    }
}
