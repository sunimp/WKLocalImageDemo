//
//  DemoRootView.swift
//  LocalImageBridgeKit
//
//  Created by Sun on 2026/12/2.
//

import SwiftUI
import WKLocalAssetKit

/// Demo 根视图：明确区分上半区「Native · SwiftUI 本地资源库」与下半区「WKWebView · React H5 容器」。
public struct DemoRootView: View {
    @State private var viewModel = LocalImageWebViewModel()

    public init() {}

    public var body: some View {
        VStack(spacing: 10) {
            nativeAssetSection
            webViewContainerSection
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .task {
            await viewModel.startServices()
            await viewModel.observeForegroundRecovery()
        }
    }

    // MARK: - 上半区：Native SwiftUI 本地素材库

    private var nativeAssetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Native · SwiftUI 本地图片", systemImage: "iphone")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue, in: Capsule())

                Spacer()

                Button {
                    viewModel.createDynamicSandboxImage()
                } label: {
                    Label("写入沙盒 PNG", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            // 来源筛选
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    scopeFilterChip(title: "全部", scope: nil)
                    scopeFilterChip(title: "Bundle", scope: .bundle)
                    scopeFilterChip(title: "Documents", scope: .sandboxDocuments)
                    scopeFilterChip(title: "Caches", scope: .sandboxCaches)
                }
            }

            // 原生渲染的横向缩略图条（点选后推送给下方 WKWebView H5 去 fetch）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.filteredImages, id: \.id) { item in
                        nativeThumbnailCard(item)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.blue.opacity(0.35), lineWidth: 1.5)
        )
    }

    private func scopeFilterChip(title: String, scope: ImageSourceScope?) -> some View {
        let isSelected = viewModel.selectedScopeFilter == scope
        return Button {
            viewModel.selectedScopeFilter = scope
        } label: {
            Text(title)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    isSelected ? Color.blue : Color(uiColor: .tertiarySystemFill),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? .white : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func nativeThumbnailCard(_ item: LocalImageItem) -> some View {
        let isSelected = viewModel.selectedImage?.id == item.id
        return Button {
            viewModel.selectImage(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    if let uiImage = viewModel.loadNativeThumbnail(for: item) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 100, height: 54)
                            .clipped()
                    } else {
                        Color(uiColor: .tertiarySystemFill)
                            .frame(width: 100, height: 54)
                    }

                    Text(shortScopeLabel(item.scope))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(scopeColor(item.scope), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))

                Text(item.fileName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(width: 100, alignment: .leading)
            }
            .padding(4)
            .background(
                isSelected ? Color.blue.opacity(0.14) : Color(uiColor: .tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 下半区：WKWebView · React H5 独立容器（带浏览器地址栏与紫色边界框）

    private var webViewContainerSection: some View {
        VStack(spacing: 0) {
            // WKWebView 浏览器顶栏：一眼区分这里面跑的是 React H5
            HStack(spacing: 8) {
                Label("WKWebView · H5", systemImage: "globe")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.indigo, in: Capsule())

                Text(viewModel.webOriginURL?.absoluteString ?? "启动中...")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6))

                Button {
                    viewModel.reloadWebView()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.indigo)
                }
                .accessibilityLabel("刷新 WKWebView")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.indigo.opacity(0.08))
            .overlay(alignment: .bottom) {
                Divider()
            }

            if let url = viewModel.webOriginURL,
               let schemeHandler = viewModel.schemeHandler,
               let jsBridgeHandler = viewModel.jsBridgeHandler {
                LocalImageWebView(
                    url: url,
                    schemeName: viewModel.schemeName,
                    schemeHandler: schemeHandler,
                    jsBridgeHandler: jsBridgeHandler,
                    runtimeConfig: viewModel.buildRuntimeConfig(),
                    selectedImage: viewModel.selectedImage,
                    reloadToken: viewModel.reloadToken
                )
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(viewModel.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.indigo.opacity(0.6), lineWidth: 2)
        )
    }

    private func shortScopeLabel(_ scope: ImageSourceScope) -> String {
        switch scope {
        case .bundle: "Bundle"
        case .sandboxDocuments: "Docs"
        case .sandboxCaches: "Cache"
        }
    }

    private func scopeColor(_ scope: ImageSourceScope) -> Color {
        switch scope {
        case .bundle: .blue.opacity(0.88)
        case .sandboxDocuments: .green.opacity(0.88)
        case .sandboxCaches: .orange.opacity(0.9)
        }
    }
}
