import DesignSystem
import SwiftUI

struct SelfGlossary: View {
  private let counts = [4, 6, 7]
  var body: some View {
    VStack(spacing: 0) {
      SelfPageHeader(title: selfText("profile.terms"))
      ScrollView {
        VStack(spacing: 20) {
          ForEach(counts.indices, id: \.self) { section in
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Text(selfText("terms.\(section).title")).font(.subheadline)
                  .foregroundStyle(Color.MeetPR.textSecondary).layoutPriority(1)
                Rectangle().fill(Color.MeetPR.borderDefault).frame(height: 1)
              }
              VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<counts[section], id: \.self) { item in
                  if item > 0 { Divider() }
                  SelfTerm(section: section, item: item)
                }
              }.padding(.horizontal, 16).selfPanel()
            }
          }
        }.padding(.horizontal, 18).padding(.bottom, 16)
      }
    }.foregroundStyle(Color.MeetPR.textPrimary)
      .background(Color.MeetPR.bgBase.ignoresSafeArea())
  }
}

struct SelfTerm: View {
  let section: Int
  let item: Int
  var body: some View {
    let key = "terms.\(section).\(item)."
    VStack(alignment: .leading, spacing: 5) {
      Text(selfText(key + "name")).font(.headline)
      if section == 0 {
        Text(selfText(key + "full")).font(.footnote).foregroundStyle(Color.MeetPR.goldText)
      }
      Text(selfText(key + "text")).font(.MeetPR.body(size: 15.5)).lineSpacing(4)
      if section != 2 || (1...3).contains(item) {
        Text(selfText(key + "example")).font(.subheadline)
          .foregroundStyle(Color.MeetPR.textSecondary).lineSpacing(4)
      }
    }.padding(.vertical, 14).fixedSize(horizontal: false, vertical: true)
  }
}
