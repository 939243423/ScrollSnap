import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Clean, intuitive sheet for reordering or deleting original screenshot slices
public struct SliceManagerSheet: View {
    @Binding public var session: StitchSession
    @Environment(\.dismiss) private var dismiss
    
    @State private var itemPendingDeletionIndex: Int? = nil
    @State private var isShowingDeleteAlert: Bool = false
    @State private var isRecomputing: Bool = false
    
    public init(session: Binding<StitchSession>) {
        self._session = session
    }
    
    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(AppL10n.t("可调整截图前后顺序或删除多选的重复截图，调整后系统将自动重新对齐接缝。", "Reorder or remove screenshots below. Seams will automatically re-align."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                }
                
                Section(AppL10n.t("截图列表 (共 \(session.slices.count) 张)", "Screenshots (\(session.slices.count))")) {
                    ForEach(Array(session.slices.enumerated()), id: \.element.id) { index, slice in
                        HStack(spacing: 12) {
                            // Thumbnail Preview
                            sliceThumbnail(for: slice)
                                .frame(width: 52, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                                )
                            
                            // Slice Metadata
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(AppL10n.t("第 \(index + 1) 张", "#\(index + 1)"))
                                        .font(.system(size: 14, weight: .bold))
                                    
                                    if index == 0 {
                                        Text(AppL10n.t("顶部首图", "Top"))
                                            .font(.system(size: 10, weight: .semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
                                    } else if index == session.slices.count - 1 {
                                        Text(AppL10n.t("底部尾图", "Bottom"))
                                            .font(.system(size: 10, weight: .semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.secondary.opacity(0.12), in: Capsule())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                
                                Text("\(Int(slice.originalWidth)) × \(Int(slice.originalHeight)) px")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                
                                if index > 0 {
                                    HStack(spacing: 4) {
                                        Text(AppL10n.t("重合 \(Int(slice.effectiveOverlap)) 像素", "Overlap \(Int(slice.effectiveOverlap)) px"))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(slice.confidence < 0.4 ? Color.orange : Color.secondary)
                                        
                                        if slice.confidence < 0.4 {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(Color.orange)
                                        }
                                    }
                                }
                            }
                            
                            Spacer()
                            
                            // Reorder and Delete Controls
                            HStack(spacing: 6) {
                                Button {
                                    moveSliceUp(from: index)
                                } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 12, weight: .bold))
                                        .frame(width: 32, height: 32)
                                        .background(Color.primary.opacity(0.06), in: Circle())
                                }
                                .disabled(index == 0)
                                .buttonStyle(.plain)
                                .accessibilityLabel(AppL10n.t("上移", "Move Up"))
                                
                                Button {
                                    moveSliceDown(from: index)
                                } label: {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 12, weight: .bold))
                                        .frame(width: 32, height: 32)
                                        .background(Color.primary.opacity(0.06), in: Circle())
                                }
                                .disabled(index == session.slices.count - 1)
                                .buttonStyle(.plain)
                                .accessibilityLabel(AppL10n.t("下移", "Move Down"))
                                
                                Button(role: .destructive) {
                                    itemPendingDeletionIndex = index
                                    isShowingDeleteAlert = true
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(session.slices.count > 2 ? Color.red : Color.secondary.opacity(0.4))
                                        .frame(width: 32, height: 32)
                                        .background(session.slices.count > 2 ? Color.red.opacity(0.1) : Color.primary.opacity(0.04), in: Circle())
                                }
                                .disabled(session.slices.count <= 2)
                                .buttonStyle(.plain)
                                .accessibilityLabel(AppL10n.t("删除", "Delete"))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .disabled(isRecomputing)
            .overlay {
                if isRecomputing {
                    ProgressView()
                        .padding(14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .navigationTitle(AppL10n.t("原截图管理", "Manage Slices"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppL10n.t("完成", "Done")) {
                        dismiss()
                    }
                    .font(.body.weight(.bold))
                }
            }
            .alert(AppL10n.t("确认删除此截图？", "Remove Screenshot?"), isPresented: $isShowingDeleteAlert) {
                Button(AppL10n.t("删除", "Remove"), role: .destructive) {
                    if let idx = itemPendingDeletionIndex {
                        deleteSlice(at: idx)
                    }
                    itemPendingDeletionIndex = nil
                }
                Button(AppL10n.t("取消", "Cancel"), role: .cancel) {
                    itemPendingDeletionIndex = nil
                }
            } message: {
                Text(AppL10n.t("删除后将使用剩余的 \(session.slices.count - 1) 张截图重新自动对齐长图。", "Remaining \(session.slices.count - 1) screenshots will be re-aligned automatically."))
            }
        }
    }
    
    // MARK: - Actions
    
    private func moveSliceUp(from index: Int) {
        guard index > 0, !isRecomputing else { return }
        var updated = session
        updated.slices.swapAt(index, index - 1)
        recomputeUpdatedSession(updated)
        HapticFeedbackManager.shared.triggerSelection()
    }
    
    private func moveSliceDown(from index: Int) {
        guard index < session.slices.count - 1, !isRecomputing else { return }
        var updated = session
        updated.slices.swapAt(index, index + 1)
        recomputeUpdatedSession(updated)
        HapticFeedbackManager.shared.triggerSelection()
    }
    
    private func deleteSlice(at index: Int) {
        guard session.slices.count > 2, index < session.slices.count, !isRecomputing else { return }
        var updated = session
        updated.slices.remove(at: index)
        recomputeUpdatedSession(updated)
        HapticFeedbackManager.shared.triggerSnap()
    }
    
    private func recomputeUpdatedSession(_ updatedSession: StitchSession) {
        var working = updatedSession
        isRecomputing = true
        Task.detached(priority: .userInitiated) {
            StitchEngine.normalizeEndCapsAfterOrderChange(in: &working)
            StitchEngine.recomputeSlices(in: &working)
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.25)) {
                    self.session = working
                }
                self.isRecomputing = false
            }
        }
    }
    
    // MARK: - Thumbnail Builder
    
    @ViewBuilder
    private func sliceThumbnail(for slice: StitchItem) -> some View {
        if let thumb = SliceImageCache.shared.thumbnail(for: slice.relativeFilePath, maxPixelSize: 180) {
            Image(uiImage: thumb)
                .resizable()
                .scaledToFill()
        } else {
            Rectangle()
                .fill(Color.secondary.opacity(0.15))
                .overlay(
                    Image(systemName: "photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                )
        }
    }
}
