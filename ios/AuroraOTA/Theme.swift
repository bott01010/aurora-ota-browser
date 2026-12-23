import SwiftUI

// MARK: - 配色（与桌面版 Aurora OTA 浏览器一致的蓝紫渐变语言）

enum AuroraTheme {
    static let blue = Color(red: 0.0, green: 0.478, blue: 1.0)
    static let blueDeep = Color(red: 0.0, green: 0.4, blue: 0.84)
    static let green = Color(red: 0.18, green: 0.72, blue: 0.36)
    static let ink = Color(red: 0.114, green: 0.114, blue: 0.122)
    static let ink2 = Color(red: 0.373, green: 0.345, blue: 0.459)
    static let ink3 = Color(red: 0.541, green: 0.514, blue: 0.612)
    static let cardShadow = Color(red: 0.28, green: 0.18, blue: 0.45).opacity(0.10)

    static let wallpaper = LinearGradient(
        stops: [
            .init(color: Color(red: 0.984, green: 0.878, blue: 0.918), location: 0.0),
            .init(color: Color(red: 0.925, green: 0.878, blue: 1.0), location: 0.45),
            .init(color: Color(red: 0.831, green: 0.902, blue: 1.0), location: 1.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let primaryGradient = LinearGradient(
        colors: [Color(red: 0.1, green: 0.56, blue: 1.0), Color(red: 0.0, green: 0.44, blue: 0.89)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - 玻璃卡片

struct GlassCardModifier: ViewModifier {
    var radius: CGFloat = 20
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.62), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Color.white.opacity(0.78), lineWidth: 0.8)
            )
            .shadow(color: AuroraTheme.cardShadow, radius: 16, x: 0, y: 8)
    }
}

extension View {
    func glassCard(radius: CGFloat = 20, padding: CGFloat = 16) -> some View {
        modifier(GlassCardModifier(radius: radius, padding: padding))
    }
}

/// 带标题、内容和 10pt 间距的玻璃容器
struct GlassBox<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    init(padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .glassCard(radius: 18, padding: padding)
    }
}

// MARK: - 按钮

struct PillButton: View {
    let title: String
    var systemImage: String? = nil
    var prominent: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(prominent ? .white : AuroraTheme.ink)
            .frame(maxWidth: prominent ? .infinity : nil)
            .padding(.horizontal, 16)
            .frame(height: 42)
            .background(
                prominent
                    ? AnyShapeStyle(AuroraTheme.primaryGradient)
                    : AnyShapeStyle(Color.white.opacity(0.9)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(prominent ? Color.clear : Color.black.opacity(0.08), lineWidth: 0.8)
            )
            .shadow(
                color: prominent ? AuroraTheme.blue.opacity(0.3) : Color.black.opacity(0.05),
                radius: prominent ? 10 : 2,
                x: 0,
                y: prominent ? 5 : 1
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 小标签

struct Chip: View {
    let text: String
    var tint: Color = AuroraTheme.green

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(tint)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.13), in: Capsule())
    }
}

// MARK: - 日志框

struct LogBox: View {
    let lines: [String]
    var height: CGFloat = 168

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text("日志会显示在这里")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color(white: 0.48))
                    }
                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(color(for: line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("log-bottom")
                }
                .padding(10)
            }
            .frame(height: height)
            .background(Color(red: 0.11, green: 0.11, blue: 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onChange(of: lines.count) { _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("log-bottom", anchor: .bottom)
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.contains("失败") || line.contains("错误") || line.contains("无效") || line.contains("未") || line.contains("停止") {
            return Color(red: 1.0, green: 0.48, blue: 0.45)
        }
        if line.contains("成功") || line.contains("完成") || line.contains("已连接") || line.contains("就绪") {
            return Color(red: 0.3, green: 0.88, blue: 0.42)
        }
        if line.contains("开始") || line.contains("正在") || line.contains("升级") || line.contains("检测") {
            return Color(red: 0.44, green: 0.83, blue: 1.0)
        }
        return Color(white: 0.84)
    }
}
