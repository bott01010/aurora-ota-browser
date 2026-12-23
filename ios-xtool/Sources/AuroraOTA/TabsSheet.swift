import SwiftUI

struct TabsSheet: View {
    @EnvironmentObject private var browser: BrowserController
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraTheme.wallpaper.ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(browser.tabs) { tab in
                            TabCard(
                                tab: tab,
                                selected: tab.id == browser.selectedID,
                                select: {
                                    browser.selectTab(tab.id)
                                    dismiss()
                                },
                                close: {
                                    browser.closeTab(tab)
                                }
                            )
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("标签页（\(browser.tabs.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        browser.newTab(select: true, startPage: true)
                        dismiss()
                    } label: {
                        Label("新建标签页", systemImage: "plus")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct TabCard: View {
    @ObservedObject var tab: BrowserTab
    let selected: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: tab.isStartPage ? "house.fill" : "globe")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AuroraTheme.blue)
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(AuroraTheme.ink2)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭标签页")
            }
            Text(tab.title.isEmpty ? "新标签页" : tab.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AuroraTheme.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text(tab.isStartPage ? "起始页" : (URL(string: tab.urlString)?.host ?? tab.urlString))
                .font(.system(size: 11))
                .foregroundColor(AuroraTheme.ink3)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(
            Color.white.opacity(selected ? 0.96 : 0.66),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(selected ? AuroraTheme.blue : Color.white.opacity(0.8), lineWidth: selected ? 1.8 : 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            select()
        }
    }
}
