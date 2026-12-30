#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit
#if canImport(PersonalAgentMarkdown)
import PersonalAgentMarkdown
#endif

/// Native SwiftUI Markdown renderer harmonized for light chat bubbles.
struct MarkdownMessage: View, Equatable {
    let text: String
    var fillsWidth = true

    var body: some View {
        MarkdownBlocks(blocks: MarkdownDocument.parse(text), fillsWidth: fillsWidth)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                MarkdownDocument.allowedURL(url) ? .systemAction : .discarded
            })
    }
}

private struct MarkdownBlocks: View {
    let blocks: [MarkdownBlock]
    var fillsWidth = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { MarkdownBlockView(block: $0) }
        }
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    @ViewBuilder
    var body: some View {
        switch block.kind {
        case .heading(let level):
            Text(block.attributedText)
                .font(headingFont(level))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .code(let language):
            MarkdownCodeBlock(code: block.plainText, language: language)
        case .quote:
            MarkdownBlocks(blocks: block.children, fillsWidth: false)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.35)).frame(width: 2.5)
                }
        case .orderedList:
            MarkdownList(items: block.children, ordered: true)
        case .unorderedList:
            MarkdownList(items: block.children, ordered: false)
        case .table(let columns):
            MarkdownTable(rows: block.children, alignments: columns)
        case .rule:
            Divider().padding(.vertical, 2)
        case .paragraph, .item, .row, .cell:
            if block.children.isEmpty {
                Text(block.content)
                    .font(.body)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                MarkdownBlocks(blocks: block.children, fillsWidth: false)
            }
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.semibold)
        case 2: return .headline
        default: return .subheadline.weight(.semibold)
        }
    }
}

private struct MarkdownList: View {
    let items: [MarkdownBlock]
    let ordered: Bool
    @ScaledMetric(relativeTo: .body) private var markerWidth: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    marker(item)
                        .frame(minWidth: markerWidth, alignment: .leading)
                        .accessibilityHidden(true)
                    MarkdownBlocks(blocks: item.children, fillsWidth: false)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(itemLabel(item))
            }
        }
    }

    private func ordinal(_ item: MarkdownBlock) -> Int {
        if case .item(let value, _) = item.kind { return value }
        return 1
    }

    @ViewBuilder
    private func marker(_ item: MarkdownBlock) -> some View {
        HStack(spacing: 4) {
            if ordered {
                Text("\(ordinal(item)).").monospacedDigit()
            }
            if case .item(_, let checked?) = item.kind {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(checked ? AgentPalette.userBubble : Color.secondary)
            } else if !ordered {
                Text("·").fontWeight(.semibold)
            }
        }
        .font(.body)
    }

    private func itemLabel(_ item: MarkdownBlock) -> String {
        if case .item(_, let checked?) = item.kind { return checked ? "已完成项" : "待办项" }
        return ordered ? "第 \(ordinal(item)) 项" : "列表项"
    }
}

private struct MarkdownCodeBlock: View {
    let code: String
    let language: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.flatMap { $0.isEmpty ? nil : $0 } ?? "代码")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "代码已复制" : "复制代码")
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)

            Divider().opacity(0.6)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(AgentPalette.elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(nanoseconds: 1_500_000_000) }
            catch { return }
            copied = false
        }
    }
}

private struct MarkdownTable: View {
    let rows: [MarkdownBlock]
    let alignments: [MarkdownBlock.ColumnAlignment]
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 128

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows) { row in
                    GridRow(alignment: .top) {
                        ForEach(row.children) { cell in
                            Text(cell.attributedText)
                                .font(header(row) ? .subheadline.weight(.semibold) : .footnote)
                                .multilineTextAlignment(textAlignment(cell))
                                .frame(width: columnWidth, alignment: alignment(cell))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(10)
                                .accessibilityAddTraits(header(row) ? .isHeader : [])
                        }
                    }
                    .background(header(row) ? AgentPalette.elevatedSurface.opacity(0.75) : Color.clear)
                    .overlay(alignment: .bottom) { Divider().opacity(0.5) }
                }
            }
        }
        .background(AgentPalette.elevatedSurface.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("表格")
    }

    private func header(_ row: MarkdownBlock) -> Bool {
        if case .row(let value) = row.kind { return value }
        return false
    }

    private func column(_ cell: MarkdownBlock) -> MarkdownBlock.ColumnAlignment {
        if case .cell(let index) = cell.kind, alignments.indices.contains(index) { return alignments[index] }
        return .leading
    }

    private func alignment(_ cell: MarkdownBlock) -> Alignment {
        switch column(cell) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func textAlignment(_ cell: MarkdownBlock) -> TextAlignment {
        switch column(cell) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
#endif
