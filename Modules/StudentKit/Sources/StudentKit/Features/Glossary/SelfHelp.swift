import DesignSystem
import SwiftUI

enum SelfHelp: String, CaseIterable, Sendable {
  case rpe, volume, e1rm
  case record = "pr"

  var content: EffortExplainerContent {
    if self == .rpe { return EffortExplainer.content(for: .rpe) }
    let prefix = "help." + rawValue + "."
    let rows: [EffortExplainerContent.Row]
    if self == .e1rm {
      rows = [(1, 100), (3, 108), (5, 116), (8, 127)].map { reps, weight in
        .init(
          value: selfText("trend.repsN", ["n": String(reps)]),
          description: selfText(prefix + "row", ["w": String(weight)]))
      }
    } else {
      let labels = self == .record ? ["before", "now", "new"] : ["one", "four"]
      rows = labels.map {
        .init(value: selfText(prefix + $0), description: selfText(prefix + $0 + "V"))
      }
    }
    let title = selfText(prefix + "title")
    return EffortExplainerContent(
      title: title, subtitle: selfText(prefix + "sub"),
      rows: rows, example: nil, closing: selfText(prefix + "foot"), helpLabel: title)
  }
}

struct SelfHelpButton: View {
  let topic: SelfHelp
  @State private var presented = false
  var body: some View {
    Button {
      presented = true
    } label: {
      Image(systemName: "questionmark.circle").resizable().scaledToFit()
        .frame(width: 25, height: 25).foregroundStyle(Color.MeetPR.textMuted)
        .frame(width: 44, height: 44).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityLabel(topic.content.helpLabel)
      .selfPage(presented: $presented) {
        SelfHelpSheet(topic: topic).presentationBackground(.clear)
      }
  }
}

struct SelfHelpSheet: View {
  let topic: SelfHelp
  @State private var all = false
  var body: some View {
    EffortExplainerCard(
      kind: .rpe, customContent: topic == .rpe ? nil : topic.content,
      footer: selfText("help.allTerms"), open: { all = true }
    )
    .selfPage(presented: $all) { SelfGlossary() }
  }
}
