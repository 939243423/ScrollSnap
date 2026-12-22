import SwiftUI
import Photos
#if canImport(UIKit)
import UIKit
#endif

public enum EditorToolMode: String, CaseIterable, Identifiable {
    case seamTuner = "调接缝"
    case privacyBrush = "打码"
    case annotation = "标注"
    case socialSlicer = "切图"
    
    public var id: String { rawValue }
    public var displayTitle: String {
        switch self {
        case .seamTuner: return AppL10n.t("调接缝", "Seams")
        case .privacyBrush: return AppL10n.t("打码", "Redact")
        case .annotation: return AppL10n.t("标注", "Markup")
        case .socialSlicer: return AppL10n.t("切图", "Slice")
        }
    }
    public var iconName: String {
        switch self {
        case .seamTuner: return "arrow.up.and.down"
        case .privacyBrush: return "eye.slash"
        case .annotation: return "pencil.tip"
        case .socialSlicer: return "square.grid.3x3"
        }
    }
}

public struct StitchEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var quotaManager = QuotaManager.shared
    @StateObject private var storeKit = StoreKitManager.shared
    @StateObject private var privacySanitizer = PrivacySanitizer.shared
    @StateObject private var textExtractor = TextExtractor.shared
    
    @State var session: StitchSession
    @State private var activeToolMode: EditorToolMode? = nil
    
    // Seam Fine-tuning State
    @State private var selectedSliceIndex: Int = 1
    @State private var seamDragStartOffset: CGFloat = 0.0
    @State private var isGhostingAlignmentEnabled: Bool = false
    @State private var isShowingSliceManagerSheet: Bool = false
    @State private var showAutoSuccessToast: Bool = true
    
    // Privacy Redaction & Brush State
    @State private var brushStrokes: [RedactionStroke] = []
    @State private var redactionShapeMode: RedactionShapeMode = .brush
    @State private var redactionStyleChoice: RedactionStyleChoice = .mosaic
    @State private var brushStrokeWidth: CGFloat = 28.0
    @State private var currentBrushStroke: RedactionStroke? = nil
    
    // Annotation Suite State
    @State private var canvasInteractionMode: CanvasInteractionMode = .draw
    @State private var annotations: [AnnotationItem] = []
    @State private var activeAnnotationKind: AnnotationKind = .highlighter
    @State private var activeAnnotationColor: AnnotationColor = .crimsonRed
    @State private var annotationLineWidth: CGFloat = 4.0
    @State private var nextStepBadgeNumber: Int = 1
    @State private var currentDrawingItem: AnnotationItem?
    @State private var selectedAnnotationId: UUID? = nil
    @State private var selectedBrushStrokeId: UUID? = nil
    @State private var textInputPrompt: String = ""
    @State private var isShowingTextAlert: Bool = false
    @State private var pendingTextLocation: CGPoint = .zero
    @State private var isShowingClearAnnotationsAlert: Bool = false
    
    // Background Tool Action HUD State (OCR / Auto-Redaction / Seam Recomputation)
    @State private var isProcessingToolAction: Bool = false
    @State private var processingToolMessage: String = AppL10n.t("正在处理...", "Processing...")
    
    // Canvas & Comparison State
    @StateObject private var scrollController = CanvasScrollController()
    @State private var canvasZoomScale: CGFloat = 1.0
    @State private var isShowingComparisonSheet: Bool = false
    @State private var comparisonBeforeImage: UIImage?
    @State private var comparisonAfterImage: UIImage?
    
    // Social Slicer State
    @State private var selectedSlicePreset: ImageSlicer.SlicePreset = .nine
    @State private var generatedSlices: [UIImage] = []
    @State private var isSlicing: Bool = false
    @State private var isShowingSlicesSavedAlert: Bool = false
    
    // OCR Text Extraction State
    @State private var isShowingTextExtractorSheet: Bool = false
    @State private var extractedFullText: String = ""
    
    // Export State
    @State private var selectedExportFormat: ExportFormat = .jpeg
    @State private var isShowingExportSheet: Bool = false
    @State private var exportedFileURL: URL?
    @State private var isExporting: Bool = false
    @State private var isShowingPaywall: Bool = false
    @State private var isCopiedToClipboardToast: Bool = false
    @State private var toastMessage: String = AppL10n.t("长图已复制到剪贴板", "Copied to clipboard")
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var isDismissedConfidenceWarning: Bool = false
    @State private var cachedLayouts: [SliceCanvasLayout] = []
    @State private var hasUnexportedModifications: Bool = false
    @State private var isShowingDiscardConfirm: Bool = false
    
    private var hasLowConfidenceSeams: Bool {
        session.slices.dropFirst().contains { $0.confidence < 0.40 }
    }
    
    public init(session: StitchSession) {
        self._session = State(initialValue: session)
    }
    
    public var body: some View {
        NavigationStack {
            applyPresentationModifiers(to: editorMainContent)
        }
    }
    
    private var editorMainContent: some View {
        ZStack(alignment: .bottom) {
            // Main Interactive Canvas
            canvasScrollView
            
            // Low Confidence Seam Warning Hint or Auto-Stitch Success Hint
            seamStatusBannerOverlay
            
            // Floating Quick Scrubber (Docked on Right Edge, only for long multi-screen stitches)
            quickScrubberOverlay
            
            // Floating Zoom Reset Pill (shown when zoomed in)
            zoomResetPillOverlay
            
            // Bottom Liquid Glass Floating Modular Control Bar
            bottomLiquidControlBar
            
            // Copied to Clipboard Notification Toast
            if isCopiedToClipboardToast {
                clipboardToastView
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(session.slices.count > 1 ? AppL10n.t("长截图", "Stitch") : AppL10n.t("编辑", "Edit"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollSnapLoadingHUD(isPresented: isProcessingToolAction, message: processingToolMessage)
        .toolbar {
            editorToolbarContent
        }
        .background {
            Button("") {
                handleUndoAction()
            }
            .keyboardShortcut("z", modifiers: .command)
            .opacity(0)
        }
        .onAppear {
            updateCachedLayouts()
        }
        .onChange(of: session.slices) { _, _ in
            updateCachedLayouts()
            hasUnexportedModifications = true
        }
        .onChange(of: annotations) { _, _ in
            hasUnexportedModifications = true
        }
        .onChange(of: brushStrokes) { _, _ in
            hasUnexportedModifications = true
        }
        .onDisappear {
            if let url = exportedFileURL {
                try? FileManager.default.removeItem(at: url)
                exportedFileURL = nil
            }
            AppCacheManager.shared.cleanupSession(sessionId: session.id)
            #if canImport(UIKit)
            SliceImageCache.shared.removeAll()
            #endif
        }
    }
    
    @ToolbarContentBuilder
    private var editorToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(AppL10n.t("取消", "Cancel")) {
                if hasUnexportedModifications {
                    isShowingDiscardConfirm = true
                } else {
                    dismiss()
                }
            }
            .font(.body)
            .keyboardShortcut(.escape, modifiers: [])
        }
        
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                saveDirectlyToAlbum()
            } label: {
                HStack(spacing: 4) {
                    if isExporting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .bold))
                    }
                    Text(AppL10n.t("保存", "Save"))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.accentColor)
            .controlSize(.small)
            .keyboardShortcut("s", modifiers: .command)
            .accessibilityLabel(AppL10n.t("保存长截图到相册", "Save to Photos"))
            .disabled(isExporting)
        }
        
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section(AppL10n.t("常用操作", "Actions")) {
                    Button {
                        copyDirectlyToClipboard()
                    } label: {
                        Label(AppL10n.t("复制长截图", "Copy Image"), systemImage: "doc.on.doc")
                    }
                    Button {
                        copyDirectlyToClipboard(isWeChatSharing: true)
                    } label: {
                        Label(AppL10n.t("复制长图发微信", "Copy for Messaging"), systemImage: "paperplane")
                    }
                    Button {
                        prepareAndOpenComparisonSheet()
                    } label: {
                        Label(AppL10n.t("对比原图", "Before & After"), systemImage: "rectangle.split.2x1")
                    }
                }
                if !session.sourceAssetIdentifiers.isEmpty {
                    Section(AppL10n.t("清理", "Cleanup")) {
                        Button {
                            saveDirectlyToAlbum(deleteOriginals: true)
                        } label: {
                            Label(AppL10n.t("存长图并删除原截图", "Save & Delete Originals"), systemImage: "trash.slash")
                        }
                    }
                }
                Section(AppL10n.t("更多导出格式", "Export Format")) {
                    ForEach(ExportFormat.allCases) { format in
                        let requiresPro = (format != .jpeg) && !storeKit.currentTier.allowsPDFAndLosslessExport
                        Button {
                            if requiresPro {
                                isShowingPaywall = true
                            } else {
                                selectedExportFormat = format
                                handleExportRequest()
                            }
                        } label: {
                            Label(
                                requiresPro ? AppL10n.t("\(format.displayTitle) (会员)", "\(format.displayTitle) (Pro)") : format.displayTitle,
                                systemImage: format == .pdf ? "doc.richtext" : "photo"
                            )
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(AppL10n.t("更多操作与导出格式", "More Options"))
        }
    }
    
    @ViewBuilder
    private func applyPresentationModifiers<Content: View>(to content: Content) -> some View {
        let sliceCount = generatedSlices.count
        let savedMessage = AppL10n.t("已将长图拆解为 \(sliceCount) 张切片，可前往微信或小红书发布。", "Saved \(sliceCount) grid tiles to Photos, ready to post.")
        content
            .confirmationDialog(AppL10n.t("当前有未保存的编辑", "Discard Unsaved Edits?"), isPresented: $isShowingDiscardConfirm, titleVisibility: .visible) {
                Button(AppL10n.t("放弃并退出", "Discard Changes"), role: .destructive) {
                    dismiss()
                }
                Button(AppL10n.t("继续编辑", "Keep Editing"), role: .cancel) {}
            } message: {
                Text(AppL10n.t("退出后当前的打码、标注与接缝调整将不会保留。", "Your current redactions, markups, and seam adjustments will be lost."))
            }
            .sheet(isPresented: $isShowingComparisonSheet) {
                BeforeAfterComparisonView(
                    beforeImage: comparisonBeforeImage,
                    afterImage: comparisonAfterImage,
                    session: session
                )
            }
            .sheet(isPresented: $isShowingExportSheet, onDismiss: {
                if let url = exportedFileURL {
                    try? FileManager.default.removeItem(at: url)
                    exportedFileURL = nil
                }
            }) {
                if let url = exportedFileURL {
                    ShareSheetView(activityItems: [url])
                }
            }
            .sheet(isPresented: $isShowingPaywall) {
                ProSubscriptionView()
            }
            .sheet(isPresented: $isShowingTextExtractorSheet) {
                TextExtractorSheet(text: extractedFullText)
            }
            .sheet(isPresented: $isShowingSliceManagerSheet) {
                SliceManagerSheet(session: $session)
            }
            .alert(AppL10n.t("添加文字说明", "Add Text Note"), isPresented: $isShowingTextAlert) {
                TextField(AppL10n.t("输入批注文字", "Enter text..."), text: $textInputPrompt)
                Button(AppL10n.t("确定", "Add")) {
                    addTextAnnotation()
                }
                Button(AppL10n.t("取消", "Cancel"), role: .cancel) {}
            }
            .alert(AppL10n.t("已保存到相册", "Saved to Photos"), isPresented: $isShowingSlicesSavedAlert) {
                Button(AppL10n.t("好", "OK"), role: .cancel) {}
            } message: {
                Text(savedMessage)
            }
    }
    
    // MARK: - Floating Overlays
    
    @ViewBuilder
    private var seamStatusBannerOverlay: some View {
        if hasLowConfidenceSeams && !isDismissedConfidenceWarning && activeToolMode == nil {
            VStack {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.orange)
                    Text(AppL10n.t("部分接缝重合度较低，可点击「调接缝」微调", "Some seams need a quick check—tap Seams to adjust"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button(AppL10n.t("调接缝", "Seams")) {
                        if let lowIdx = session.slices.dropFirst().firstIndex(where: { $0.confidence < 0.40 }) {
                            selectedSliceIndex = lowIdx
                        }
                        activeToolMode = .seamTuner
                        isDismissedConfidenceWarning = true
                        HapticFeedbackManager.shared.triggerSelection()
                        if selectedSliceIndex > 0 && selectedSliceIndex < verticalLayouts.count {
                            let seamY = verticalLayouts[selectedSliceIndex].canvasY
                            scrollController.scrollTo(pointY: seamY, animated: true)
                        }
                    }
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                    
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            isDismissedConfidenceWarning = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        } else if !hasLowConfidenceSeams && showAutoSuccessToast && activeToolMode == nil && session.slices.count > 1 {
            let seamCount = session.slices.count - 1
            let alignedText = AppL10n.t("已对齐 \(seamCount) 处接缝", "Aligned \(seamCount) seams")
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.green)
                    Text(alignedText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button(AppL10n.t("调接缝", "Seams")) {
                        activeToolMode = .seamTuner
                        showAutoSuccessToast = false
                        HapticFeedbackManager.shared.triggerSelection()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .foregroundStyle(.primary)
                    
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            showAutoSuccessToast = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 94)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                withAnimation(.easeOut(duration: 0.3)) {
                    showAutoSuccessToast = false
                }
            }
        }
    }
    
    @ViewBuilder
    private var quickScrubberOverlay: some View {
        if session.presetMode != .horizontalCompare && session.totalEstimatedHeight > 3200 {
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    CanvasMinimapView(controller: scrollController)
                        .padding(.trailing, 2)
                }
                Spacer()
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .allowsHitTesting(activeToolMode != .annotation && activeToolMode != .privacyBrush || canvasInteractionMode == .browse)
        }
    }
    
    @ViewBuilder
    private var zoomResetPillOverlay: some View {
        if canvasZoomScale > 1.1 {
            VStack {
                HStack {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            canvasZoomScale = 1.0
                        }
                        HapticFeedbackManager.shared.triggerSelection()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 10, weight: .bold))
                            Text(AppL10n.t("恢复原比例", "Reset Zoom"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.primary)
                        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 16)
                    .padding(.top, 8)
                    Spacer()
                }
                Spacer()
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
    
    // MARK: - Canvas View
    
    private var canvasScrollView: some View {
        GeometryReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(spacing: 0) {
                    annotatedCanvasStack
                }
                .padding(.top, 24)
                .padding(.bottom, activeToolMode == nil ? 120 : 275)
                .padding(.horizontal, 16)
                .frame(minWidth: proxy.size.width)
                #if canImport(UIKit)
                .background(
                    ScrollViewAccessor { scrollView in
                        scrollController.attach(to: scrollView)
                    }
                )
                #endif
            }
            .scrollIndicators(.hidden)
        }
    }
    
    private func updateCachedLayouts() {
        let displayWidth: CGFloat = (session.slices.first?.originalWidth ?? 393) / 3.0
        cachedLayouts = TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: displayWidth)
    }
    
    private var verticalLayouts: [SliceCanvasLayout] {
        if cachedLayouts.isEmpty && !session.slices.isEmpty {
            let displayWidth: CGFloat = (session.slices.first?.originalWidth ?? 393) / 3.0
            return TiledImageRenderer.computeVerticalLayout(session: session, canvasWidth: displayWidth)
        }
        return cachedLayouts
    }
    
    private var annotatedCanvasStack: some View {
        let isHorizontal = (session.presetMode == .horizontalCompare)
        let layouts = verticalLayouts
        let displayWidth: CGFloat = (session.slices.first?.originalWidth ?? 393) / 3.0
        let totalDisplayWidth: CGFloat = isHorizontal ? (session.totalEstimatedWidth / 3.0) : displayWidth
        let verticalDisplayHeight = layouts.reduce(CGFloat(0)) { $0 + $1.canvasHeight }
        let targetDisplayHeight: CGFloat = isHorizontal ? 360.0 : max(1.0, verticalDisplayHeight > 0 ? verticalDisplayHeight : (session.totalEstimatedHeight / 3.0))
        
        return ZStack(alignment: .topLeading) {
            if isHorizontal {
                // Horizontal Compare: Side by Side
                HStack(spacing: 3) {
                    ForEach(Array(session.slices.enumerated()), id: \.element.id) { index, slice in
                        renderHorizontalSliceView(index: index, slice: slice, targetHeight: targetDisplayHeight)
                    }
                }
            } else {
                // Underneath: Raw Stitched Slices placed at mathematically exact seam positions
                ForEach(Array(session.slices.enumerated()), id: \.element.id) { index, slice in
                    if index < layouts.count {
                        let layout = layouts[index]
                        renderSliceView(index: index, slice: slice, layout: layout, displayWidth: displayWidth)
                            .offset(y: layout.canvasY)
                    }
                }
            }
            
            // Ghosting Double-Exposure Alignment Overlay when active
            if activeToolMode == .seamTuner && isGhostingAlignmentEnabled && selectedSliceIndex > 0 && selectedSliceIndex < session.slices.count {
                renderGhostingAlignmentOverlay(displayWidth: displayWidth, layouts: layouts)
            }
            
            // Visible Seam Guidelines Layer in Seam Tuner Mode (Unclipped)
            if activeToolMode == .seamTuner && !isHorizontal {
                ForEach(1..<session.slices.count, id: \.self) { seamIndex in
                    if seamIndex < layouts.count {
                        renderSeamGuideline(
                            seamIndex: seamIndex,
                            seamY: layouts[seamIndex].canvasY,
                            displayWidth: displayWidth
                        )
                    }
                }
            }
            
            // Middle: Rendered Annotations
            ForEach(annotations) { item in
                renderAnnotationOverlay(item: item, canvasWidth: totalDisplayWidth, canvasHeight: targetDisplayHeight)
                    .overlay {
                        if selectedAnnotationId == item.id {
                            selectionOverlay(for: item, canvasWidth: totalDisplayWidth, canvasHeight: targetDisplayHeight)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if canvasInteractionMode == .browse {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                                selectedBrushStrokeId = nil
                                if selectedAnnotationId == item.id {
                                    selectedAnnotationId = nil
                                } else {
                                    selectedAnnotationId = item.id
                                }
                            }
                            HapticFeedbackManager.shared.triggerSelection()
                        }
                    }
            }
            
            // Rendered Privacy Frost & Mosaic Strokes (tappable in Select mode to delete individually)
            ForEach(brushStrokes) { stroke in
                renderBrushStroke(stroke: stroke)
                    .overlay {
                        if selectedBrushStrokeId == stroke.id {
                            brushSelectionOverlay(for: stroke)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if canvasInteractionMode == .browse {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                                selectedAnnotationId = nil
                                if selectedBrushStrokeId == stroke.id {
                                    selectedBrushStrokeId = nil
                                } else {
                                    selectedBrushStrokeId = stroke.id
                                }
                            }
                            HapticFeedbackManager.shared.triggerSelection()
                        }
                    }
            }
            
            // Current In-progress Drawing Shape
            if let drawing = currentDrawingItem {
                renderAnnotationOverlay(item: drawing, canvasWidth: totalDisplayWidth, canvasHeight: targetDisplayHeight)
            }
            
            // Current In-progress Brush Stroke
            if let brush = currentBrushStroke {
                renderBrushStroke(stroke: brush)
            }
            
            // Top: Interaction Layer for Gesture Input (only active in Draw mode)
            if (activeToolMode == .annotation || activeToolMode == .privacyBrush) && canvasInteractionMode == .draw {
                Color.white.opacity(0.001)
                    .frame(width: totalDisplayWidth, height: targetDisplayHeight)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if activeToolMode == .annotation {
                                    handleAnnotationDragChanged(value: value, canvasSize: CGSize(width: totalDisplayWidth, height: targetDisplayHeight))
                                } else if activeToolMode == .privacyBrush {
                                    handlePrivacyDragChanged(value: value, canvasSize: CGSize(width: totalDisplayWidth, height: targetDisplayHeight))
                                }
                            }
                            .onEnded { value in
                                if activeToolMode == .annotation {
                                    handleAnnotationDragEnded(value: value, canvasSize: CGSize(width: totalDisplayWidth, height: targetDisplayHeight))
                                } else if activeToolMode == .privacyBrush {
                                    handlePrivacyDragEnded(value: value, canvasSize: CGSize(width: totalDisplayWidth, height: targetDisplayHeight))
                                }
                            }
                    )
            }
        }
        .frame(width: totalDisplayWidth, height: targetDisplayHeight, alignment: .topLeading)
        .scaleEffect(canvasZoomScale, anchor: .top)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: canvasZoomScale)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
        .onTapGesture(count: 2) {
            if activeToolMode == nil || canvasInteractionMode == .browse {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    canvasZoomScale = (canvasZoomScale > 1.2) ? 1.0 : 2.0
                }
                HapticFeedbackManager.shared.triggerSelection()
            }
        }
    }
    
    private func renderHorizontalSliceView(index: Int, slice: StitchItem, targetHeight: CGFloat) -> some View {
        let scaledWidth = (slice.originalWidth / max(1, slice.originalHeight)) * targetHeight
        return Group {
            if let image = SliceImageCache.shared.image(for: slice.relativeFilePath) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: scaledWidth, height: targetHeight)
                    .clipped()
            } else {
                Color.gray.opacity(0.2)
                    .frame(width: scaledWidth, height: targetHeight)
            }
        }
    }
    
    private func renderSliceView(index: Int, slice: StitchItem, layout: SliceCanvasLayout, displayWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            if let image = SliceImageCache.shared.image(for: slice.relativeFilePath) {
                let displayOriginalHeight = slice.originalHeight * layout.scale
                let displaySourceY = layout.sourceYStart * layout.scale
                let displayVisibleHeight = layout.canvasHeight
                
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: displayWidth, height: displayOriginalHeight)
                        .offset(y: -displaySourceY)
                        .frame(width: displayWidth, height: displayVisibleHeight, alignment: .top)
                        .clipped()
                    
                    // Fixed top-crop guide indicator when tuning
                    if activeToolMode == .seamTuner && slice.topCropInset > 0 {
                        Path { p in
                            p.move(to: CGPoint(x: 0, y: 0))
                            p.addLine(to: CGPoint(x: displayWidth, y: 0))
                        }
                        .stroke(Color.orange.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if activeToolMode == .seamTuner && index > 0 {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.65)) {
                            selectedSliceIndex = index
                            seamDragStartOffset = session.slices[index].manualOffsetAdjustment
                        }
                        HapticFeedbackManager.shared.triggerSelection()
                    }
                }
            }
        }
    }
    
    // MARK: - Seam Guideline Overlay (Unclipped Canvas Layer)
    
    @ViewBuilder
    private func renderSeamGuideline(seamIndex: Int, seamY: CGFloat, displayWidth: CGFloat) -> some View {
        let isSelected = (selectedSliceIndex == seamIndex)
        let slice = session.slices[seamIndex]
        
        ZStack(alignment: .center) {
            // Full width seam guide line
            Rectangle()
                .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
                .frame(width: displayWidth, height: isSelected ? 2.5 : 1.0)
                .shadow(color: isSelected ? Color.accentColor.opacity(0.4) : Color.clear, radius: 4)
            
            // Centered floating tag pill
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 10, weight: .bold))
                Text(AppL10n.t("第 \(seamIndex) 处接缝", "Seam \(seamIndex)"))
                    .font(.caption2.bold())
                if abs(slice.manualOffsetAdjustment) > 0.5 {
                    Text("\(slice.manualOffsetAdjustment > 0 ? "+" : "")\(Int(slice.manualOffsetAdjustment))px")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.9))
                }
                if slice.confidence < 0.4 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.orange)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? Color.accentColor : Color(white: 0.22))
            .foregroundStyle(.white)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(0.22), radius: 4, y: 2)
            .scaleEffect(isSelected ? 1.05 : 0.95)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selectedSliceIndex)
            
            // Generous 44pt touch hit target across full width for intuitive direct dragging
            Color.white.opacity(0.001)
                .frame(width: displayWidth, height: 44)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { gesture in
                            if selectedSliceIndex != seamIndex {
                                selectedSliceIndex = seamIndex
                                seamDragStartOffset = session.slices[seamIndex].manualOffsetAdjustment
                            }
                            // Natural drag: dragging UP pulls lower image UP (increases overlap)
                            // dragging DOWN pulls lower image DOWN (decreases overlap)
                            let displayScale = (seamIndex < verticalLayouts.count)
                                ? verticalLayouts[seamIndex].scale
                                : (displayWidth / max(1.0, slice.originalWidth))
                            let newOffset = seamDragStartOffset - (gesture.translation.height / max(0.1, displayScale))
                            let range = currentSliceSeamRange
                            if abs(newOffset) < 3.5 {
                                if session.slices[seamIndex].manualOffsetAdjustment != 0 {
                                    HapticFeedbackManager.shared.triggerDialDetent()
                                }
                                session.slices[seamIndex].manualOffsetAdjustment = 0
                            } else {
                                session.slices[seamIndex].manualOffsetAdjustment = max(range.lowerBound, min(range.upperBound, newOffset))
                            }
                        }
                        .onEnded { _ in
                            seamDragStartOffset = session.slices[seamIndex].manualOffsetAdjustment
                            HapticFeedbackManager.shared.triggerSnap()
                        }
                )
                .onTapGesture {
                    selectedSliceIndex = seamIndex
                    seamDragStartOffset = session.slices[seamIndex].manualOffsetAdjustment
                    HapticFeedbackManager.shared.triggerSelection()
                }
        }
        .frame(width: displayWidth, height: 44)
        .offset(y: seamY - 22)
    }
    
    // MARK: - Ghosting Double-Exposure Alignment Overlay
    
    @ViewBuilder
    private func renderGhostingAlignmentOverlay(displayWidth: CGFloat, layouts: [SliceCanvasLayout]) -> some View {
        let safeIndex = selectedSliceIndex
        if safeIndex > 0 && safeIndex < session.slices.count && safeIndex < layouts.count {
            let topIndex = safeIndex - 1
            let topSlice = session.slices[topIndex]
            let bottomSlice = session.slices[safeIndex]
            let layout = layouts[safeIndex]
            let seamY = layout.canvasY
            
            let boxHeight: CGFloat = 160.0
            let boxTop = seamY - boxHeight / 2.0
            
            if let topImg = SliceImageCache.shared.image(for: topSlice.relativeFilePath),
               let botImg = SliceImageCache.shared.image(for: bottomSlice.relativeFilePath) {
                
                let topOriginalH = topSlice.originalHeight * layout.scale
                let topSourceY = layouts[topIndex].sourceYStart * layout.scale
                let botOriginalH = bottomSlice.originalHeight * layout.scale
                let botSourceY = layout.sourceYStart * layout.scale
                
                ZStack(alignment: .topLeading) {
                    // Translucent backing card
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(uiColor: .systemBackground).opacity(0.88))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.accentColor.opacity(0.5), lineWidth: 1.5)
                        )
                    
                    // Upper slice ghost (55% opacity)
                    Image(uiImage: topImg)
                        .resizable()
                        .scaledToFit()
                        .frame(width: displayWidth, height: topOriginalH)
                        .offset(y: -(layouts[topIndex].canvasHeight - boxHeight / 2.0 + topSourceY))
                        .opacity(0.55)
                        .clipped()
                    
                    // Lower slice ghost (55% opacity)
                    Image(uiImage: botImg)
                        .resizable()
                        .scaledToFit()
                        .frame(width: displayWidth, height: botOriginalH)
                        .offset(y: -(botSourceY - boxHeight / 2.0))
                        .opacity(0.55)
                        .clipped()
                    
                    // Center Seam Alignment Line
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .offset(y: boxHeight / 2.0 - 1)
                    
                    // Guidance Pill
                    HStack(spacing: 4) {
                        Image(systemName: "square.2.layers.3d.fill")
                            .font(.system(size: 9))
                        Text(AppL10n.t("重影对齐：微调至文字重合无重影", "Ghost View: Align until text is sharp"))
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.2), radius: 3, y: 1)
                    .offset(x: (displayWidth - 170) / 2.0, y: 8)
                }
                .frame(width: displayWidth, height: boxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .offset(y: boxTop)
                .shadow(color: Color.black.opacity(0.2), radius: 10, y: 4)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
    }
    
    // MARK: - Annotation Drawing
    
    @ViewBuilder
    private func renderAnnotationOverlay(item: AnnotationItem, canvasWidth: CGFloat, canvasHeight: CGFloat) -> some View {
        let start = CGPoint(x: item.startPoint.x * canvasWidth, y: item.startPoint.y * canvasHeight)
        let end = CGPoint(x: item.endPoint.x * canvasWidth, y: item.endPoint.y * canvasHeight)
        let color = item.color.swiftUIColor
        
        switch item.kind {
        case .rectangle:
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: max(4, abs(end.x - start.x)),
                height: max(4, abs(end.y - start.y))
            )
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(color, lineWidth: item.lineWidth)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            
        case .arrow:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = hypot(end.x - start.x, end.y - start.y)
            let headLength: CGFloat = min(22.0, max(12.0, item.lineWidth * 3.8))
            let headAngle: CGFloat = .pi / 6.0
            let p1 = CGPoint(
                x: end.x - headLength * cos(angle - headAngle),
                y: end.y - headLength * sin(angle - headAngle)
            )
            let p2 = CGPoint(
                x: end.x - headLength * cos(angle + headAngle),
                y: end.y - headLength * sin(angle + headAngle)
            )
            
            ZStack {
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
                .stroke(color, style: StrokeStyle(lineWidth: item.lineWidth, lineCap: .round, lineJoin: .round))
                
                if length > 6 {
                    Path { path in
                        path.move(to: end)
                        path.addLine(to: p1)
                        path.addLine(to: p2)
                        path.closeSubpath()
                    }
                    .fill(color)
                }
            }
            
        case .stepBadge:
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 26, height: 26)
                Text("\(item.stepNumber)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .position(start)
            
        case .highlighter:
            Path { path in
                if let first = item.freehandPoints.first {
                    path.move(to: CGPoint(x: first.x * canvasWidth, y: first.y * canvasHeight))
                    for pt in item.freehandPoints.dropFirst() {
                        path.addLine(to: CGPoint(x: pt.x * canvasWidth, y: pt.y * canvasHeight))
                    }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: item.lineWidth, lineCap: .round, lineJoin: .round))
            
        case .textNote:
            if !item.textContent.isEmpty {
                Text(item.textContent)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.82))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .position(start)
            }
            
        case .mosaic:
            let rect = CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: max(4, abs(end.x - start.x)),
                height: max(4, abs(end.y - start.y))
            )
            ZStack {
                switch item.redactionStyle {
                case .pixelatedMosaic:
                    Canvas { context, size in
                        let tileSize: CGFloat = 8.0
                        let cols = Int(ceil(size.width / tileSize))
                        let rows = Int(ceil(size.height / tileSize))
                        for r in 0..<rows {
                            for c in 0..<cols {
                                let tileRect = CGRect(x: CGFloat(c) * tileSize, y: CGFloat(r) * tileSize, width: tileSize, height: tileSize)
                                let isEven = (r + c) % 2 == 0
                                let gray = isEven ? 0.44 : 0.60
                                context.fill(Path(tileRect), with: .color(Color(white: gray).opacity(0.95)))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
                    )
                case .frostedBlur:
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(Color.white.opacity(0.55))
                        .blur(radius: 1)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(Color.white.opacity(0.4), lineWidth: 0.5)
                        )
                case .blackout:
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(white: 0.08))
                }
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
        }
    }
    
    private func computeBoundingRect(for item: AnnotationItem, canvasWidth: CGFloat, canvasHeight: CGFloat) -> CGRect {
        let start = CGPoint(x: item.startPoint.x * canvasWidth, y: item.startPoint.y * canvasHeight)
        let end = CGPoint(x: item.endPoint.x * canvasWidth, y: item.endPoint.y * canvasHeight)
        
        switch item.kind {
        case .rectangle, .mosaic:
            return CGRect(
                x: min(start.x, end.x),
                y: min(start.y, end.y),
                width: max(8, abs(end.x - start.x)),
                height: max(8, abs(end.y - start.y))
            )
        case .arrow:
            return CGRect(
                x: min(start.x, end.x) - 4,
                y: min(start.y, end.y) - 4,
                width: max(16, abs(end.x - start.x)) + 8,
                height: max(16, abs(end.y - start.y)) + 8
            )
        case .stepBadge:
            return CGRect(x: start.x - 14, y: start.y - 14, width: 28, height: 28)
        case .textNote:
            return CGRect(x: start.x - 30, y: start.y - 14, width: 60, height: 28)
        case .highlighter:
            let xs = item.freehandPoints.map { $0.x * canvasWidth }
            let ys = item.freehandPoints.map { $0.y * canvasHeight }
            let minX = xs.min() ?? start.x
            let maxX = xs.max() ?? end.x
            let minY = ys.min() ?? start.y
            let maxY = ys.max() ?? end.y
            return CGRect(x: minX - 4, y: minY - 4, width: max(8, maxX - minX + 8), height: max(8, maxY - minY + 8))
        }
    }
    
    @ViewBuilder
    private func selectionOverlay(for item: AnnotationItem, canvasWidth: CGFloat, canvasHeight: CGFloat) -> some View {
        let rect = computeBoundingRect(for: item, canvasWidth: canvasWidth, canvasHeight: canvasHeight)
        
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                .frame(width: rect.width + 6, height: rect.height + 6)
                .position(x: rect.midX, y: rect.midY)
            
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                    annotations.removeAll { $0.id == item.id }
                    selectedAnnotationId = nil
                }
                HapticFeedbackManager.shared.triggerSelection()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white, Color.red)
                    .background(Circle().fill(Color.white).padding(2))
                    .shadow(color: .black.opacity(0.25), radius: 3)
            }
            .buttonStyle(.plain)
            .position(x: rect.maxX + 4, y: rect.minY - 4)
        }
    }
    
    private func computeBrushBoundingRect(for stroke: RedactionStroke) -> CGRect {
        guard !stroke.points.isEmpty else { return CGRect(x: 0, y: 0, width: 24, height: 24) }
        let xs = stroke.points.map(\.x)
        let ys = stroke.points.map(\.y)
        let pad = stroke.lineWidth * 0.5
        let minX = (xs.min() ?? 0) - pad
        let maxX = (xs.max() ?? 0) + pad
        let minY = (ys.min() ?? 0) - pad
        let maxY = (ys.max() ?? 0) + pad
        return CGRect(x: minX, y: minY, width: max(20, maxX - minX), height: max(20, maxY - minY))
    }
    
    @ViewBuilder
    private func brushSelectionOverlay(for stroke: RedactionStroke) -> some View {
        let rect = computeBrushBoundingRect(for: stroke)
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                .frame(width: rect.width + 6, height: rect.height + 6)
                .position(x: rect.midX, y: rect.midY)
            
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                    brushStrokes.removeAll { $0.id == stroke.id }
                    selectedBrushStrokeId = nil
                }
                HapticFeedbackManager.shared.triggerSelection()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white, Color.red)
                    .background(Circle().fill(Color.white).padding(2))
                    .shadow(color: .black.opacity(0.25), radius: 3)
            }
            .buttonStyle(.plain)
            .position(x: rect.maxX + 4, y: rect.minY - 4)
        }
    }
    
    private func handleAnnotationDragChanged(value: DragGesture.Value, canvasSize: CGSize) {
        let normStart = CGPoint(x: value.startLocation.x / canvasSize.width, y: value.startLocation.y / canvasSize.height)
        let normCurrent = CGPoint(x: value.location.x / canvasSize.width, y: value.location.y / canvasSize.height)
        
        switch activeAnnotationKind {
        case .rectangle, .arrow:
            currentDrawingItem = AnnotationItem(
                kind: activeAnnotationKind,
                color: activeAnnotationColor,
                lineWidth: annotationLineWidth,
                startPoint: normStart,
                endPoint: normCurrent
            )
        case .highlighter:
            if currentDrawingItem == nil {
                currentDrawingItem = AnnotationItem(
                    kind: .highlighter,
                    color: activeAnnotationColor,
                    lineWidth: annotationLineWidth,
                    freehandPoints: [normStart]
                )
            } else {
                currentDrawingItem?.freehandPoints.append(normCurrent)
            }
        case .stepBadge, .textNote, .mosaic:
            break
        }
    }
    
    private func handleAnnotationDragEnded(value: DragGesture.Value, canvasSize: CGSize) {
        let normLocation = CGPoint(x: value.location.x / canvasSize.width, y: value.location.y / canvasSize.height)
        
        if activeAnnotationKind == .stepBadge {
            let badge = AnnotationItem(
                kind: .stepBadge,
                color: activeAnnotationColor,
                startPoint: normLocation,
                stepNumber: nextStepBadgeNumber
            )
            annotations.append(badge)
            nextStepBadgeNumber += 1
            HapticFeedbackManager.shared.triggerSnap()
            return
        }
        
        if activeAnnotationKind == .textNote {
            pendingTextLocation = normLocation
            textInputPrompt = ""
            isShowingTextAlert = true
            return
        }
        
        if let drawing = currentDrawingItem {
            annotations.append(drawing)
            currentDrawingItem = nil
            HapticFeedbackManager.shared.triggerSnap()
        }
    }
    
    private func addTextAnnotation() {
        guard !textInputPrompt.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let textItem = AnnotationItem(
            kind: .textNote,
            color: activeAnnotationColor,
            startPoint: pendingTextLocation,
            textContent: textInputPrompt
        )
        annotations.append(textItem)
        HapticFeedbackManager.shared.triggerSnap()
    }
    
    private func handlePrivacyDragChanged(value: DragGesture.Value, canvasSize: CGSize) {
        if redactionShapeMode == .brush {
            let loc = value.location
            if currentBrushStroke == nil {
                currentBrushStroke = RedactionStroke(
                    points: [loc],
                    brushType: redactionStyleChoice.brushType,
                    lineWidth: brushStrokeWidth,
                    referenceCanvasSize: canvasSize
                )
            } else {
                currentBrushStroke?.points.append(loc)
            }
            HapticFeedbackManager.shared.triggerDialDetent()
        } else {
            let normStart = CGPoint(x: value.startLocation.x / canvasSize.width, y: value.startLocation.y / canvasSize.height)
            let normCurrent = CGPoint(x: value.location.x / canvasSize.width, y: value.location.y / canvasSize.height)
            currentDrawingItem = AnnotationItem(
                kind: .mosaic,
                color: .midnightBlack,
                lineWidth: 2.0,
                startPoint: normStart,
                endPoint: normCurrent,
                isBlackout: (redactionStyleChoice == .blackout),
                redactionStyle: redactionStyleChoice.regionStyle
            )
        }
    }
    
    private func handlePrivacyDragEnded(value: DragGesture.Value, canvasSize: CGSize) {
        if redactionShapeMode == .brush {
            if let stroke = currentBrushStroke {
                brushStrokes.append(stroke)
                currentBrushStroke = nil
                HapticFeedbackManager.shared.triggerSnap()
            }
        } else {
            if let drawing = currentDrawingItem {
                annotations.append(drawing)
                currentDrawingItem = nil
                HapticFeedbackManager.shared.triggerSnap()
            }
        }
    }
    
    @ViewBuilder
    private func renderBrushStroke(stroke: RedactionStroke) -> some View {
        let path = Path { p in
            guard let first = stroke.points.first else { return }
            p.move(to: first)
            for pt in stroke.points.dropFirst() {
                p.addLine(to: pt)
            }
        }
        
        switch stroke.brushType {
        case .frostedGlass:
            path.stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round))
                .blur(radius: 4)
        case .pixelateMosaic:
            ZStack {
                path.stroke(Color(white: 0.72), style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .square, lineJoin: .round))
                path.stroke(Color(white: 0.45), style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .square, lineJoin: .round, dash: [stroke.lineWidth * 0.6, stroke.lineWidth * 0.6]))
            }
        case .confidentialInk:
            path.stroke(Color(white: 0.1), style: StrokeStyle(lineWidth: stroke.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
    
    // MARK: - Dynamic Seam Range
    
    private var currentSliceSeamRange: ClosedRange<CGFloat> {
        guard selectedSliceIndex > 0 && selectedSliceIndex < session.slices.count else {
            return -600...1200
        }
        let slice = session.slices[selectedSliceIndex]
        let baseOverlap = slice.calculatedOverlapWithPrevious
        let h = slice.originalHeight
        let minAdj = -max(baseOverlap + 120.0, 600.0)
        let maxAdj = max(800.0, h * 0.85 - baseOverlap)
        return minAdj...maxAdj
    }
    
    // MARK: - Liquid Glass Bottom Control Bar
    
    private var bottomLiquidControlBar: some View {
        VStack(spacing: 8) {
            // Secondary expanded tool options panel (only shown if a tool is active)
            if let mode = activeToolMode {
                switch mode {
                case .seamTuner:
                    let safeIndex = max(1, min(selectedSliceIndex, max(1, session.slices.count - 1)))
                    TactileSeamDialView(
                        offset: Binding<CGFloat>(
                            get: {
                                guard safeIndex > 0 && safeIndex < session.slices.count else { return 0 }
                                return session.slices[safeIndex].manualOffsetAdjustment
                            },
                            set: { newOffset in
                                guard safeIndex > 0 && safeIndex < session.slices.count else { return }
                                session.slices[safeIndex].manualOffsetAdjustment = newOffset
                            }
                        ),
                        topCrop: Binding<CGFloat>(
                            get: {
                                guard safeIndex > 0 && safeIndex < session.slices.count else { return 0 }
                                return session.slices[safeIndex].topCropInset
                            },
                            set: { newTop in
                                guard safeIndex > 0 && safeIndex < session.slices.count else { return }
                                let delta = newTop - session.slices[safeIndex].topCropInset
                                session.slices[safeIndex].topCropInset = newTop
                                if session.slices[safeIndex].calculatedOverlapWithPrevious > 0 {
                                    session.slices[safeIndex].manualOffsetAdjustment -= delta
                                }
                            }
                        ),
                        bottomCrop: Binding<CGFloat>(
                            get: {
                                let prevIdx = max(0, safeIndex - 1)
                                guard prevIdx < session.slices.count else { return 0 }
                                return session.slices[prevIdx].bottomCropInset
                            },
                            set: { newBottom in
                                let prevIdx = max(0, safeIndex - 1)
                                guard prevIdx < session.slices.count else { return }
                                let delta = newBottom - session.slices[prevIdx].bottomCropInset
                                session.slices[prevIdx].bottomCropInset = newBottom
                                if safeIndex > 0 && safeIndex < session.slices.count && session.slices[safeIndex].calculatedOverlapWithPrevious > 0 {
                                    session.slices[safeIndex].manualOffsetAdjustment -= delta
                                }
                            }
                        ),
                        isGhostingEnabled: $isGhostingAlignmentEnabled,
                        optimalOffset: 0.0,
                        range: currentSliceSeamRange,
                        sliceIndex: safeIndex,
                        totalSlices: session.slices.count,
                        seamConfidence: (safeIndex < session.slices.count) ? session.slices[safeIndex].confidence : 1.0,
                        allConfidences: session.slices.dropFirst().map { $0.confidence },
                        presetMode: session.presetMode,
                        onSelectSlice: { idx in
                            selectedSliceIndex = idx
                            if idx > 0 && idx < verticalLayouts.count {
                                let seamY = verticalLayouts[idx].canvasY
                                scrollController.scrollTo(pointY: seamY, animated: true)
                            }
                        },
                        onChangePresetMode: { newMode in
                            changePresetMode(newMode)
                        },
                        onSnapToOptimal: {
                            if safeIndex > 0 && safeIndex < session.slices.count {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                    session.slices[safeIndex].manualOffsetAdjustment = 0
                                }
                            }
                        },
                        onScrubbingChanged: nil,
                        onReDetectSeam: {
                            guard safeIndex > 0 && safeIndex < session.slices.count else { return }
                            let prev = session.slices[safeIndex - 1]
                            var cur = session.slices[safeIndex]
                            let scenario = session.presetMode.correspondingScenario
                            self.processingToolMessage = AppL10n.t("正在重新对齐接缝...", "Re-aligning seam...")
                            self.isProcessingToolAction = true
                            Task.detached(priority: .userInitiated) {
                                StitchEngine.recalculateSingleSeam(
                                    topSliceItem: prev,
                                    bottomSliceItem: &cur,
                                    scenario: scenario
                                )
                                await MainActor.run {
                                    if safeIndex < self.session.slices.count {
                                        withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) {
                                            self.session.slices[safeIndex] = cur
                                        }
                                    }
                                    self.isProcessingToolAction = false
                                }
                            }
                        },
                        onDirectAppend: {
                            guard safeIndex > 0 && safeIndex < session.slices.count else { return }
                            var cur = session.slices[safeIndex]
                            StitchEngine.directAppendSeam(bottomSliceItem: &cur)
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) {
                                session.slices[safeIndex] = cur
                            }
                        },
                        onManageSlices: {
                            isShowingSliceManagerSheet = true
                        },
                        onApplyCropToAll: { top, bottom in
                            var updated = session
                            for i in 0..<updated.slices.count {
                                if i > 0 {
                                    updated.slices[i].topCropInset = top
                                }
                                if i < updated.slices.count - 1 {
                                    updated.slices[i].bottomCropInset = bottom
                                }
                            }
                            self.processingToolMessage = AppL10n.t("正在重新对齐接缝...", "Re-aligning seams...")
                            self.isProcessingToolAction = true
                            Task.detached(priority: .userInitiated) {
                                StitchEngine.recomputeSlices(in: &updated)
                                await MainActor.run {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        self.session = updated
                                    }
                                    self.isProcessingToolAction = false
                                }
                            }
                        }
                    )
                case .privacyBrush:
                    LiquidBrushRedactionView(
                        shapeMode: $redactionShapeMode,
                        styleChoice: $redactionStyleChoice,
                        brushWidth: $brushStrokeWidth,
                        interactionMode: $canvasInteractionMode,
                        strokes: $brushStrokes,
                        annotations: $annotations,
                        onAutoSanitize: {
                            runVisionAutoSanitization()
                        },
                        isSanitizing: privacySanitizer.isDetecting
                    )
                case .annotation:
                    annotationToolsPanel
                case .socialSlicer:
                    socialSlicerPanel
                }
            }
            
            // Primary 4-Tab Liquid Glass Bar
            let visibleModes = EditorToolMode.allCases.filter { $0 != .seamTuner || session.slices.count > 1 }
            HStack(spacing: 8) {
                ForEach(visibleModes) { mode in
                    Button {
                        HapticFeedbackManager.shared.triggerSelection()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                            if activeToolMode == mode {
                                activeToolMode = nil
                                selectedAnnotationId = nil
                                selectedBrushStrokeId = nil
                            } else {
                                activeToolMode = mode
                                canvasInteractionMode = .draw
                                selectedAnnotationId = nil
                                selectedBrushStrokeId = nil
                                if mode == .seamTuner {
                                    let safeIdx = max(1, min(selectedSliceIndex, max(1, session.slices.count - 1)))
                                    if safeIdx < verticalLayouts.count {
                                        let seamY = verticalLayouts[safeIdx].canvasY
                                        scrollController.scrollTo(pointY: seamY, animated: true)
                                    }
                                }
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.iconName)
                                .font(.system(size: 16, weight: activeToolMode == mode ? .bold : .medium))
                            Text(mode.displayTitle)
                                .font(.system(size: 11, weight: activeToolMode == mode ? .bold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(activeToolMode == mode ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            activeToolMode == mode
                            ? Color.accentColor.opacity(0.12)
                            : Color.clear
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(ScrollSnapButtonStyle.bouncy)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .liquidGlassCard(cornerRadius: 24, strokeOpacity: 0.32)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
    
    // Sub-panel: Annotation Tools (Clean & Focused on Markup)
    private var annotationToolsPanel: some View {
        VStack(spacing: 10) {
            // Row 1: Mode Switcher (Draw vs Browse) & Smart Actions
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Button {
                        canvasInteractionMode = .draw
                        HapticFeedbackManager.shared.triggerSelection()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "pencil.tip.crop.circle")
                            Text(AppL10n.t("绘制", "Draw"))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.system(size: 11, weight: canvasInteractionMode == .draw ? .bold : .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(canvasInteractionMode == .draw ? Color.accentColor : Color.clear)
                        .foregroundStyle(canvasInteractionMode == .draw ? Color.white : Color.secondary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    
                    Button {
                        canvasInteractionMode = .browse
                        HapticFeedbackManager.shared.triggerSelection()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "hand.draw")
                            Text(AppL10n.t("选择", "Select"))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.system(size: 11, weight: canvasInteractionMode == .browse ? .bold : .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(canvasInteractionMode == .browse ? Color.accentColor : Color.clear)
                        .foregroundStyle(canvasInteractionMode == .browse ? Color.white : Color.secondary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                
                Spacer(minLength: 4)
                
                // OCR Text Extraction
                Button {
                    runFullTextOCR()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.text.viewfinder")
                        Text(AppL10n.t("提取文字", "Extract Text"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.14))
                    .foregroundStyle(Color.accentColor)
                    .clipShape(Capsule())
                }
                
                // Undo
                Button {
                    handleAnnotationUndo()
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(nonMosaicAnnotationsCount == 0 ? Color.secondary.opacity(0.3) : Color.primary)
                }
                .disabled(nonMosaicAnnotationsCount == 0)
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
                
                // Clear all annotations
                Button {
                    isShowingClearAnnotationsAlert = true
                } label: {
                    Image(systemName: "trash.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(nonMosaicAnnotationsCount == 0 ? Color.secondary.opacity(0.3) : Color.red.opacity(0.85))
                }
                .disabled(nonMosaicAnnotationsCount == 0)
                .buttonStyle(ScrollSnapButtonStyle.bouncy)
                .alert(AppL10n.t("清除所有标注？", "Clear All Markup?"), isPresented: $isShowingClearAnnotationsAlert) {
                    Button(AppL10n.t("清除", "Clear"), role: .destructive) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            annotations.removeAll { $0.kind != .mosaic }
                            selectedAnnotationId = nil
                            nextStepBadgeNumber = 1
                        }
                        HapticFeedbackManager.shared.triggerWarning()
                    }
                    Button(AppL10n.t("取消", "Cancel"), role: .cancel) {}
                } message: {
                    Text(AppL10n.t("此操作将移除当前长图中的所有方框、箭头、文字与画笔标注。", "This removes all shapes, arrows, text notes, and brush strokes."))
                }
            }
            .padding(.horizontal, 4)
            
            Divider().opacity(0.3)
            
            // Row 2: 5 Tools (Brush/Highlighter, Rectangle, Arrow, Text, Step Badge)
            HStack(spacing: 5) {
                annotationToolButton(kind: .highlighter, title: AppL10n.t("画笔", "Pen"), icon: "pencil.tip")
                annotationToolButton(kind: .rectangle, title: AppL10n.t("方框", "Box"), icon: "rectangle")
                annotationToolButton(kind: .arrow, title: AppL10n.t("箭头", "Arrow"), icon: "arrow.up.right")
                annotationToolButton(kind: .textNote, title: AppL10n.t("文字", "Text"), icon: "textformat")
                annotationToolButton(kind: .stepBadge, title: AppL10n.t("序号", "Step"), icon: "1.circle.fill")
            }
            .padding(.horizontal, 4)
            
            Divider().opacity(0.3)
            
            // Row 3: Stroke Width & Color Selector
            HStack(spacing: 6) {
                Text(AppL10n.t("粗细", "Size"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                
                HStack(spacing: 3) {
                    ForEach([(2.0, AppL10n.t("细", "S")), (4.0, AppL10n.t("中", "M")), (7.0, AppL10n.t("粗", "L"))], id: \.0) { width, title in
                        Button {
                            annotationLineWidth = width
                            HapticFeedbackManager.shared.triggerSelection()
                        } label: {
                            Text(title)
                                .font(.system(size: 11, weight: annotationLineWidth == width ? .bold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3.5)
                                .background(annotationLineWidth == width ? Color.primary.opacity(0.15) : Color.clear)
                                .foregroundStyle(annotationLineWidth == width ? Color.accentColor : Color.secondary)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                
                Spacer(minLength: 4)
                
                HStack(spacing: 5) {
                    ForEach([AnnotationColor.crimsonRed, .electricOrange, .neonYellow, .mintGreen, .deepIndigo, .midnightBlack, .pureWhite], id: \.self) { color in
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(0.2), lineWidth: color == .pureWhite ? 1 : 0)
                            )
                            .overlay(
                                Circle()
                                    .stroke(Color.accentColor, lineWidth: activeAnnotationColor == color ? 2.5 : 0)
                                    .scaleEffect(1.3)
                            )
                            .onTapGesture {
                                activeAnnotationColor = color
                                HapticFeedbackManager.shared.triggerSelection()
                            }
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 18)
    }
    
    private var nonMosaicAnnotationsCount: Int {
        annotations.filter { $0.kind != .mosaic }.count
    }
    
    private func handleAnnotationUndo() {
        if let lastIdx = annotations.lastIndex(where: { $0.kind != .mosaic }) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                _ = annotations.remove(at: lastIdx)
                selectedAnnotationId = nil
            }
            HapticFeedbackManager.shared.triggerSelection()
        }
    }
    
    private func annotationToolButton(kind: AnnotationKind, title: String, icon: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                activeAnnotationKind = kind
                canvasInteractionMode = .draw
            }
            HapticFeedbackManager.shared.triggerSelection()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: activeAnnotationKind == kind ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(activeAnnotationKind == kind ? Color.accentColor : Color.primary.opacity(0.08))
            .foregroundStyle(activeAnnotationKind == kind ? Color.white : Color.primary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
    
    // Sub-panel: Social Slicer (Interactive 3x3 Stage)
    private var socialSlicerPanel: some View {
        VStack(spacing: 8) {
            if !generatedSlices.isEmpty {
                SocialGridStageView(
                    slices: generatedSlices,
                    onSaveToAlbum: {
                        saveGeneratedSlicesToAlbum()
                    },
                    onReset: {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.75)) {
                            generatedSlices.removeAll()
                        }
                    },
                    isSaving: isSlicing
                )
            } else {
                HStack(spacing: 12) {
                    ForEach(ImageSlicer.SlicePreset.allCases) { preset in
                        Button {
                            selectedSlicePreset = preset
                            HapticFeedbackManager.shared.triggerSelection()
                        } label: {
                            Text(preset.title)
                                .font(.system(size: 11, weight: selectedSlicePreset == preset ? .bold : .regular))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selectedSlicePreset == preset ? Color.accentColor : Color.secondary.opacity(0.15))
                                .foregroundStyle(selectedSlicePreset == preset ? Color.white : Color.primary)
                                .clipShape(Capsule())
                        }
                    }
                }
                
                Button {
                    triggerSlicePreview()
                } label: {
                    HStack(spacing: 6) {
                        if isSlicing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "square.grid.3x3.fill")
                        }
                        Text(AppL10n.t("切为 \(selectedSlicePreset.rawValue) 张图", "Split into \(selectedSlicePreset.rawValue) Tiles"))
                            .font(.caption.bold())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.accentColor)
                    .clipShape(Capsule())
                }
                .disabled(isSlicing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .liquidGlassCard(cornerRadius: 20)
    }
    
    // Toast View
    private var clipboardToastView: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(toastMessage)
                .font(.footnote.bold())
            
            #if canImport(UIKit)
            if toastMessage.contains("微信"), let wechatURL = URL(string: "weixin://"), UIApplication.shared.canOpenURL(wechatURL) {
                Button {
                    UIApplication.shared.open(wechatURL)
                } label: {
                    HStack(spacing: 3) {
                        Text(AppL10n.t("打开微信", "Open WeChat"))
                        Image(systemName: "arrow.up.right")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.green.opacity(0.18))
                    .foregroundStyle(Color.green)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlassPill()
        .transition(.move(edge: .bottom).combined(with: .scale(scale: 0.9)).combined(with: .opacity))
        .padding(.bottom, 120)
    }
    
    // MARK: - Action Handlers
    
    private func changePresetMode(_ newMode: StitchPresetMode) {
        guard session.presetMode != newMode else { return }
        session.presetMode = newMode
        
        switch newMode {
        case .movieSubtitles:
            for i in 0..<session.slices.count {
                if i == 0 {
                    session.slices[i].topCropInset = 0
                    session.slices[i].bottomCropInset = 0
                    session.slices[i].calculatedOverlapWithPrevious = 0
                } else {
                    session.slices[i].topCropInset = session.slices[i].originalHeight * 0.82
                    session.slices[i].bottomCropInset = 0
                    session.slices[i].calculatedOverlapWithPrevious = 0
                    session.slices[i].manualOffsetAdjustment = 0
                }
            }
        case .webArticle:
            for i in 0..<session.slices.count {
                let h = session.slices[i].originalHeight
                let topInset = min(h * 0.10, 240.0)
                let botInset = min(h * 0.07, 160.0)
                session.slices[i].topCropInset = (i > 0) ? topInset : 0
                session.slices[i].bottomCropInset = (i < session.slices.count - 1) ? botInset : 0
            }
        case .continuousFeed, .horizontalCompare:
            for i in 0..<session.slices.count {
                session.slices[i].topCropInset = 0
                session.slices[i].bottomCropInset = 0
            }
        case .chatRecord:
            for i in 0..<session.slices.count {
                let h = session.slices[i].originalHeight
                let topInset = min(h * 0.115, 294.0)
                let botInset = min(h * 0.105, 270.0)
                session.slices[i].topCropInset = (i > 0) ? topInset : 0
                session.slices[i].bottomCropInset = (i < session.slices.count - 1) ? botInset : 0
            }
        case .smartAuto:
            break
        }
        if newMode != .movieSubtitles && newMode != .horizontalCompare && session.slices.count > 1 {
            var updated = session
            self.processingToolMessage = AppL10n.t("正在切换模式并对齐...", "Switching mode...")
            self.isProcessingToolAction = true
            Task.detached(priority: .userInitiated) {
                if newMode == .smartAuto {
                    StitchEngine.reapplySmartAuto(in: &updated)
                } else {
                    StitchEngine.recomputeSlices(in: &updated)
                }
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        self.session = updated
                    }
                    self.isProcessingToolAction = false
                }
            }
        }
        HapticFeedbackManager.shared.triggerSnap()
    }
    
    private func adjustSliceOverlap(sliceIndex: Int, delta: CGFloat) {
        guard sliceIndex > 0 && sliceIndex < session.slices.count else { return }
        session.slices[sliceIndex].manualOverlapAdjustment += delta
        
        // Tactile Magnetic Haptics on 44pt / 88pt sweet spot
        let newOverlap = session.slices[sliceIndex].effectiveOverlap
        if abs(newOverlap - 44) < 2 || abs(newOverlap - 88) < 2 {
            HapticFeedbackManager.shared.triggerSnap()
        } else {
            HapticFeedbackManager.shared.triggerSelection()
        }
    }
    
    // Split Curtain Comparison Preparation
    private func prepareAndOpenComparisonSheet() {
        HapticFeedbackManager.shared.triggerSelection()
        let sessionSnapshot = session
        let annotationsSnapshot = annotations
        let brushSnapshot = brushStrokes
        Task.detached(priority: .userInitiated) {
            let tempAfter = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            try? TiledImageRenderer.renderStitchedImageToFile(
                session: sessionSnapshot,
                annotations: annotationsSnapshot,
                brushStrokes: brushSnapshot,
                outputURL: tempAfter,
                format: .jpeg,
                quality: 0.90
            )
            let afterImg = UIImage(contentsOfFile: tempAfter.path)
            try? FileManager.default.removeItem(at: tempAfter)
            
            // Generate real un-cropped stacked "Before" image to visually demonstrate duplicate nav bar removal
            var beforeImg: UIImage?
            #if canImport(UIKit)
            let canvasWidth = sessionSnapshot.slices.first?.originalWidth ?? 393
            var rawTotalHeight: CGFloat = 0
            for slice in sessionSnapshot.slices {
                rawTotalHeight += slice.originalHeight
            }
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1.0 // Prevent 3x Retina multiplier explosion
            format.opaque = true
            let previewWidth = min(canvasWidth, 750.0)
            let widthScale = previewWidth / max(1.0, canvasWidth)
            let rawMaxHeight = min(rawTotalHeight * widthScale, 8192.0)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: previewWidth, height: rawMaxHeight), format: format)
            let rawStackedData = renderer.jpegData(withCompressionQuality: 0.82) { _ in
                var yOffset: CGFloat = 0
                for slice in sessionSnapshot.slices {
                    guard let fileURL = SharedStore.shared.resolveFileURL(relativePath: slice.relativeFilePath),
                          let img = UIImage(contentsOfFile: fileURL.path) else { continue }
                    let scaledH = slice.originalHeight * widthScale
                    img.draw(in: CGRect(x: 0, y: yOffset, width: previewWidth, height: scaledH))
                    yOffset += scaledH
                    if yOffset >= rawMaxHeight { break }
                }
            }
            beforeImg = UIImage(data: rawStackedData)
            #endif
            
            await MainActor.run {
                self.comparisonBeforeImage = beforeImg
                self.comparisonAfterImage = afterImg
                self.isShowingComparisonSheet = true
            }
        }
    }
    
    // AI Vision Auto Sanitization
    private func runVisionAutoSanitization() {
        guard !isProcessingToolAction else { return }
        processingToolMessage = AppL10n.t("正在识别敏感信息...", "Detecting sensitive info...")
        isProcessingToolAction = true
        let sessionSnapshot = session
        Task.detached(priority: .userInitiated) {
            let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: tempOutput) }
            try? TiledImageRenderer.renderStitchedImageToFile(
                session: sessionSnapshot,
                outputURL: tempOutput,
                format: .jpeg
            )
            
            let image = UIImage(contentsOfFile: tempOutput.path)
            let autoMosaics = image != nil ? await PrivacySanitizer.shared.detectSensitiveRegions(in: image!) : []
            await MainActor.run {
                self.isProcessingToolAction = false
                if image == nil || autoMosaics.isEmpty {
                    self.toastMessage = AppL10n.t("未检测到头像或号码等信息", "No avatars or phone numbers detected")
                } else {
                    self.annotations.append(contentsOf: autoMosaics)
                    self.toastMessage = AppL10n.t("已遮挡 \(autoMosaics.count) 处敏感信息", "Redacted \(autoMosaics.count) sensitive regions")
                }
                HapticFeedbackManager.shared.triggerSnap()
                showToast()
            }
        }
    }
    
    // Full-Text OCR Extraction
    private func runFullTextOCR() {
        guard !isProcessingToolAction else { return }
        processingToolMessage = AppL10n.t("正在提取长图文字...", "Extracting text...")
        isProcessingToolAction = true
        let sessionSnapshot = session
        Task.detached(priority: .userInitiated) {
            let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: tempOutput) }
            try? TiledImageRenderer.renderStitchedImageToFile(
                session: sessionSnapshot,
                outputURL: tempOutput,
                format: .jpeg
            )
            
            if let image = UIImage(contentsOfFile: tempOutput.path) {
                let result = await TextExtractor.shared.extractFullText(from: image)
                await MainActor.run {
                    self.isProcessingToolAction = false
                    self.extractedFullText = result.plainText
                    UIPasteboard.general.string = result.plainText
                    self.isShowingTextExtractorSheet = true
                    HapticFeedbackManager.shared.triggerSnap()
                }
            } else {
                await MainActor.run {
                    self.isProcessingToolAction = false
                }
            }
        }
    }
    
    private func triggerSlicePreview() {
        guard !session.slices.isEmpty else { return }
        isSlicing = true
        let sessionSnapshot = session
        let annotationsSnapshot = annotations
        let brushSnapshot = brushStrokes
        let isPro = storeKit.isProUser
        let sliceCount = selectedSlicePreset.rawValue
        
        Task.detached(priority: .userInitiated) {
            let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: tempOutput) }
            let shouldWatermark = await MainActor.run {
                ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
            }
            try? TiledImageRenderer.renderStitchedImageToFile(
                session: sessionSnapshot,
                annotations: annotationsSnapshot,
                brushStrokes: brushSnapshot,
                outputURL: tempOutput,
                format: .jpeg,
                isWatermarkAppended: shouldWatermark
            )
            
            if let image = UIImage(contentsOfFile: tempOutput.path) {
                let slices = ImageSlicer.shared.sliceImage(image: image, count: sliceCount)
                await MainActor.run {
                    self.generatedSlices = slices
                    self.isSlicing = false
                    HapticFeedbackManager.shared.triggerSnap()
                }
            } else {
                await MainActor.run { self.isSlicing = false }
            }
        }
    }
    
    private func saveGeneratedSlicesToAlbum() {
        guard !generatedSlices.isEmpty else { return }
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        isSlicing = true
        Task {
            do {
                try await ImageSlicer.shared.saveSlicesToAlbum(slices: generatedSlices)
                quotaManager.recordStitchUsage()
                await MainActor.run {
                    self.isSlicing = false
                    self.hasUnexportedModifications = false
                    self.isShowingSlicesSavedAlert = true
                    HapticFeedbackManager.shared.triggerSnap()
                    SoundEffectManager.shared.playShutter()
                    StoreReviewManager.shared.recordSuccessfulExport()
                }
            } catch {
                await MainActor.run {
                    self.isSlicing = false
                    self.toastMessage = AppL10n.t("保存失败，请检查相册权限或存储空间", "Save failed. Check Photos access and storage.")
                    showToast()
                }
            }
        }
    }
    
    private func copyDirectlyToClipboard(isWeChatSharing: Bool = false) {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        isExporting = true
        let sessionSnapshot = session
        let annotationsSnapshot = annotations
        let brushSnapshot = brushStrokes
        let isPro = storeKit.isProUser
        
        Task.detached(priority: .userInitiated) {
            let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
            defer { try? FileManager.default.removeItem(at: tempOutput) }
            do {
                let shouldWatermark = await MainActor.run {
                    ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
                }
                try TiledImageRenderer.renderStitchedImageToFile(
                    session: sessionSnapshot,
                    annotations: annotationsSnapshot,
                    brushStrokes: brushSnapshot,
                    outputURL: tempOutput,
                    format: .jpeg,
                    isWatermarkAppended: shouldWatermark
                )
                
                if let image = UIImage(contentsOfFile: tempOutput.path) {
                    await MainActor.run {
                        UIPasteboard.general.image = image
                        self.quotaManager.recordStitchUsage()
                        self.isExporting = false
                        self.hasUnexportedModifications = false
                        HapticFeedbackManager.shared.triggerSnap()
                        SoundEffectManager.shared.playMagneticSnap()
                        StoreReviewManager.shared.recordSuccessfulExport()
                        self.toastMessage = isWeChatSharing
                            ? AppL10n.t("长截图已复制，去微信长按粘贴即可发送", "Copied! Paste directly in your chat.")
                            : AppL10n.t("已复制长截图到剪贴板，可直接粘贴", "Copied to clipboard")
                        showToast()
                    }
                } else {
                    await MainActor.run {
                        self.isExporting = false
                        self.toastMessage = AppL10n.t("长截图生成失败，请重试", "Export failed. Please try again.")
                        showToast()
                    }
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.toastMessage = AppL10n.t("长截图生成失败，请重试", "Export failed. Please try again.")
                    showToast()
                }
            }
        }
    }
    
    private func handleUndoAction() {
        if activeToolMode == .privacyBrush {
            if redactionShapeMode == .brush && !brushStrokes.isEmpty {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                    _ = brushStrokes.removeLast()
                }
                HapticFeedbackManager.shared.triggerSelection()
            } else if let lastMosaicIdx = annotations.lastIndex(where: { $0.kind == .mosaic }) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                    _ = annotations.remove(at: lastMosaicIdx)
                    selectedAnnotationId = nil
                }
                HapticFeedbackManager.shared.triggerSelection()
            } else if !brushStrokes.isEmpty {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                    _ = brushStrokes.removeLast()
                }
                HapticFeedbackManager.shared.triggerSelection()
            }
        } else if let lastIdx = annotations.lastIndex(where: { $0.kind != .mosaic }) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                _ = annotations.remove(at: lastIdx)
                selectedAnnotationId = nil
            }
            HapticFeedbackManager.shared.triggerSelection()
        } else if !annotations.isEmpty {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                _ = annotations.removeLast()
                selectedAnnotationId = nil
            }
            HapticFeedbackManager.shared.triggerSelection()
        } else if !brushStrokes.isEmpty {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                _ = brushStrokes.removeLast()
            }
            HapticFeedbackManager.shared.triggerSelection()
        }
    }
    
    private func showToast() {
        toastDismissTask?.cancel()
        withAnimation {
            isCopiedToClipboardToast = true
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation {
                    isCopiedToClipboardToast = false
                }
            }
        }
    }
    
    private func saveDirectlyToAlbum(deleteOriginals: Bool = false) {
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        isExporting = true
        let tempOutput = FileManager.default.temporaryDirectory.appendingPathComponent("ScrollSnap_\(Int(Date().timeIntervalSince1970)).jpg")
        let sessionSnapshot = session
        let annotationsSnapshot = annotations
        let brushSnapshot = brushStrokes
        let isPro = storeKit.isProUser
        
        Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: tempOutput) }
            do {
                let shouldWatermark = await MainActor.run {
                    ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
                }
                try TiledImageRenderer.renderStitchedImageToFile(
                    session: sessionSnapshot,
                    annotations: annotationsSnapshot,
                    brushStrokes: brushSnapshot,
                    outputURL: tempOutput,
                    format: .jpeg,
                    quality: 0.95,
                    isWatermarkAppended: shouldWatermark
                )
                
                #if canImport(UIKit)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: tempOutput)
                }
                
                // Save copy to AppGroup completed_stitches directory so recent history is updated
                if let jpegData = try? Data(contentsOf: tempOutput) {
                    SharedStore.shared.saveCompletedStitch(data: jpegData)
                }
                
                // If requested to delete original source assets
                if deleteOriginals && !sessionSnapshot.sourceAssetIdentifiers.isEmpty {
                    let assets = PHAsset.fetchAssets(withLocalIdentifiers: sessionSnapshot.sourceAssetIdentifiers, options: nil)
                    var toDelete: [PHAsset] = []
                    assets.enumerateObjects { asset, _, _ in
                        toDelete.append(asset)
                    }
                    if !toDelete.isEmpty {
                        try? await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.deleteAssets(toDelete as NSArray)
                        }
                    }
                }
                #endif
                
                await MainActor.run {
                    self.quotaManager.recordStitchUsage()
                    self.isExporting = false
                    self.hasUnexportedModifications = false
                    HapticFeedbackManager.shared.triggerSnap()
                    SoundEffectManager.shared.playShutter()
                    StoreReviewManager.shared.recordSuccessfulExport()
                    self.toastMessage = deleteOriginals
                        ? AppL10n.t("已保存长图，并已删除 \(sessionSnapshot.sourceAssetIdentifiers.count) 张原截图", "Saved and deleted \(sessionSnapshot.sourceAssetIdentifiers.count) originals")
                        : AppL10n.t("已保存长图至相册", "Saved to Photos")
                    showToast()
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.toastMessage = AppL10n.t("保存失败，请检查相册权限或存储空间", "Save failed. Check Photos access and storage.")
                    showToast()
                }
            }
        }
    }
    
    private func handleExportRequest() {
        if selectedExportFormat != .jpeg && !storeKit.currentTier.allowsPDFAndLosslessExport {
            isShowingPaywall = true
            return
        }
        guard quotaManager.canStitch() else {
            isShowingPaywall = true
            return
        }
        
        isExporting = true
        let exportFormat = selectedExportFormat
        let ext = exportFormat.fileExtension
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("ScrollSnap_\(Int(Date().timeIntervalSince1970)).\(ext)")
        let sessionSnapshot = session
        let annotationsSnapshot = annotations
        let brushSnapshot = brushStrokes
        let isPro = storeKit.isProUser
        
        Task.detached(priority: .userInitiated) {
            do {
                let shouldWatermark = await MainActor.run {
                    ExportWatermarkManager.shared.shouldAppendWatermark(isProUser: isPro)
                } && exportFormat != .pdf
                try TiledImageRenderer.renderStitchedImageToFile(
                    session: sessionSnapshot,
                    annotations: annotationsSnapshot,
                    brushStrokes: brushSnapshot,
                    outputURL: outputURL,
                    format: exportFormat,
                    isWatermarkAppended: shouldWatermark
                )
                
                #if canImport(UIKit)
                if exportFormat != .pdf, let data = try? Data(contentsOf: outputURL) {
                    SharedStore.shared.saveCompletedStitch(data: data)
                }
                #endif
                
                await MainActor.run {
                    self.quotaManager.recordStitchUsage()
                    self.exportedFileURL = outputURL
                    self.isExporting = false
                    self.hasUnexportedModifications = false
                    self.isShowingExportSheet = true
                    HapticFeedbackManager.shared.triggerSnap()
                    SoundEffectManager.shared.playShutter()
                    StoreReviewManager.shared.recordSuccessfulExport()
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.toastMessage = AppL10n.t("保存失败，请检查相册权限或存储空间", "Save failed. Check Photos access and storage.")
                    showToast()
                }
            }
        }
    }
}

#if canImport(UIKit)
public struct ShareSheetView: UIViewControllerRepresentable {
    public let activityItems: [Any]
    
    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    
    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public struct TextExtractorSheet: View {
    public let text: String
    @Environment(\.dismiss) private var dismiss
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextEditor(text: .constant(text))
                    .font(.body)
                    .padding(8)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: ScrollSnapTheme.Radius.md, style: .continuous))
                
                Button {
                    UIPasteboard.general.string = text
                    HapticFeedbackManager.shared.triggerSnap()
                    dismiss()
                } label: {
                    Label(AppL10n.t("复制全部文字", "Copy All Text"), systemImage: "doc.on.doc.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ScrollSnapButtonStyle.heroPrimary(gradient: ScrollSnapTheme.Colors.primaryGradient))
            }
            .padding()
            .navigationTitle(AppL10n.t("识别文字", "Recognized Text"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppL10n.t("完成", "Done")) { dismiss() }
                }
            }
        }
    }
}

private struct ScrollViewAccessor: UIViewRepresentable {
    let onAttach: (UIScrollView) -> Void
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        DispatchQueue.main.async {
            if let scrollView = findParentScrollView(of: view) {
                onAttach(scrollView)
            }
        }
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            if let scrollView = findParentScrollView(of: uiView) {
                onAttach(scrollView)
            }
        }
    }
    
    private func findParentScrollView(of view: UIView) -> UIScrollView? {
        var current: UIView? = view
        while let parent = current?.superview {
            if let scroll = parent as? UIScrollView {
                return scroll
            }
            current = parent
        }
        return nil
    }
}
#endif
