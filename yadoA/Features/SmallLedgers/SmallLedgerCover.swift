import SwiftUI

/// 手绘的小本子：一本账的封面，书名写在贴着的书签条上。日常是墨色封面，其余是纸色，「新建」是一圈虚线。
struct SmallLedgerCover: View {
    /// 封面的样子。
    enum Kind: Equatable {
        /// 日常：墨色封面。
        case daily

        /// 一本小账本：纸色封面。
        case ledger

        /// 「新建」：虚线框里一个加号，不写名字。
        case blank
    }

    /// 封面大小；翻开的那一层里用默认的，画在别处时可以小一点。
    static let defaultSize = CGSize(width: 92, height: 120)

    /// 写在封面上的名字。
    let name: String

    /// 封面的样子。
    var kind: Kind = .ledger

    /// 笔迹种子，同一本每次画出来一样。
    var seed: UInt64

    /// 是不是翻开的那本：底下露出一截红书签。
    var isOpen = false

    /// 封面大小。
    var size = SmallLedgerCover.defaultSize

    var body: some View {
        ZStack {
            switch kind {
            case .blank:
                HandDrawnBox(cornerRadius: 9, seed: seed)
                    .stroke(
                        Color.primary.opacity(0.45),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [5, 5])
                    )
                Image(systemName: "plus")
                    .font(.title3)
                    .foregroundStyle(Color.primary)
            case .daily, .ledger:
                ribbon
                HandDrawnBox(cornerRadius: 9, seed: seed)
                    .fill(kind == .daily ? Color.accentColor : Color(.paperBackground))
                HandDrawnBox(cornerRadius: 9, seed: seed)
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                // 书脊
                HandDrawnRule(seed: seed &+ 1, axis: .vertical)
                    .stroke(coverInk.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, size.width * 0.12)
                    .padding(.vertical, 2)
                label
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    /// 写在封面上的线条颜色：墨色封面上用反色。
    private var coverInk: Color { kind == .daily ? Color(.onAccent) : .primary }

    /// 从书页里垂下来的红书签。
    private var ribbon: some View {
        SmallLedgerRibbon()
            .fill(Color(.ledgerRed))
            .frame(width: 9, height: 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, size.width * 0.2)
            .offset(y: 11)
            .opacity(isOpen ? 1 : 0)
    }

    /// 贴在封面上的书签条：中文竖着写，别的文字横着写。
    private var label: some View {
        Group {
            if Self.isVertical(name) {
                VStack(spacing: 0) {
                    ForEach(Array(Self.verticalCharacters(of: name).enumerated()), id: \.offset) { _, character in
                        Text(verbatim: character)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            } else {
                Text(verbatim: name)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 5)
                    .frame(width: size.width * 0.66)
            }
        }
        // 封面是一张画，字号跟着封面大小走，不跟系统字号
        .font(.system(size: fontSize, weight: .semibold, design: .serif))
        .foregroundStyle(Color.primary)
        .frame(minWidth: size.width * 0.27, minHeight: size.height * 0.3)
        .background(
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(.paperBackground))
                .strokeBorder(Color.primary.opacity(0.55), lineWidth: 1)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, size.height * 0.15)
        .padding(.leading, size.width * 0.1)
    }

    /// 名字越长字越小，封面放得下。
    private var fontSize: CGFloat {
        let count = name.count
        guard Self.isVertical(name) else { return size.width * (count <= 8 ? 0.14 : 0.11) }
        return size.width * (count <= 4 ? 0.165 : 0.13)
    }

    /// 封面上最多竖着写几个字，再长的末尾用省略号。
    private static let maxVerticalCount = 6

    /// 是不是竖着写：全是中日韩文字时才竖排，混着字母数字的横着写。
    static func isVertical(_ name: String) -> Bool {
        name.unicodeScalars.allSatisfy { (0x2E80...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) }
    }

    /// 竖排时一格一个的字。
    static func verticalCharacters(of name: String) -> [String] {
        guard name.count > maxVerticalCount else { return name.map(String.init) }
        return name.prefix(maxVerticalCount - 1).map(String.init) + ["⋮"]
    }
}

/// 书签的形状：下端剪出一个尖角。
struct SmallLedgerRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.width * 0.5))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
