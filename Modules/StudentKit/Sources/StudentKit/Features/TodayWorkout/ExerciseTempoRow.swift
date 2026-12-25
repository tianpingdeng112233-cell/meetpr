import DesignSystem
import SwiftUI

struct ExerciseTempoRow: View {
  let tempo: TempoPresentation
  let highlighted: Bool
  @ScaledMetric(relativeTo: .footnote) private var lineHeight = MeetPRSpacing.point22
  @ScaledMetric(relativeTo: .footnote) private var clauseSpacing = MeetPRSpacing.space1

  // A single phase can exceed the available width at large type sizes.
  // Only the rendered copy gets a word joiner. VoiceOver reads the server text.
  private func keepingSecondsTogether(_ text: String) -> String {
    var result = ""
    for character in text {
      if character == "秒", result.last?.isNumber == true { result.append("\u{2060}") }
      result.append(character)
    }
    return result
  }

  var body: some View {
    HStack(alignment: .top, spacing: MeetPRSpacing.point7) {
      Text(verbatim: keepingSecondsTogether(tempo.badge))
        .font(
          tempo.multiple
            ? .MeetPR.mono(size: MeetPRFontMetrics.size13, weight: .semibold)
            : .MeetPR.body(size: MeetPRFontMetrics.size13, weight: .semibold)
        )
        .foregroundStyle(highlighted ? Color.MeetPR.textPrimary : Color.MeetPR.textSecondary)
        .padding(.horizontal, MeetPRSpacing.space2)
        .frame(minHeight: lineHeight)
        .background(Color.MeetPR.tempoBase, in: .capsule)
        .layoutPriority(1)
      if let detail = tempo.detail {
        let clauses = tempo.clauses
        ViewThatFits(in: .horizontal) {
          Text(verbatim: detail).fixedSize()
            .frame(minHeight: lineHeight)
          TempoClauseLayout {
            ForEach(clauses.indices, id: \.self) { index in
              Text(verbatim: keepingSecondsTogether(clauses[index].text))
                .frame(minHeight: lineHeight)
                .layoutValue(
                  key: ClauseGap.self, value: clauses[index].spaceBefore ? clauseSpacing : 0)
            }
          }
        }
        .font(
          .MeetPR.body(size: MeetPRFontMetrics.size13, weight: highlighted ? .medium : .regular)
        )
        .foregroundStyle(highlighted ? Color.MeetPR.textPrimary : Color.MeetPR.textMuted)
      }
    }
    .lineLimit(nil)
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(tempo.spoken)
  }
}

private struct ClauseGap: LayoutValueKey {
  static let defaultValue: CGFloat = 0
}

/// Wrap whole clauses after commas. Only a clause wider than the column wraps internally.
private struct TempoClauseLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(width: proposal.width ?? .infinity, subviews: subviews)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    _ = arrange(width: bounds.width, subviews: subviews, origin: bounds.origin)
  }

  private func arrange(width: CGFloat, subviews: Subviews, origin: CGPoint? = nil) -> CGSize {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    var used: CGFloat = 0
    for clause in subviews {
      let ideal = clause.sizeThatFits(.unspecified)
      let proposal = ProposedViewSize(width: min(width, ideal.width), height: nil)
      let size = clause.sizeThatFits(proposal)
      let gap = clause[ClauseGap.self]
      if x > 0, x + gap + size.width > width {
        y += height
        height = 0
        x = 0
      } else if x > 0 {
        x += gap
      }
      if let origin {
        clause.place(
          at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading, proposal: proposal)
      }
      height = max(height, size.height)
      x += size.width
      used = max(used, x)
    }
    return CGSize(width: used, height: y + height)
  }
}
