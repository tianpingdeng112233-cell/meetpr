import CoreModels
import DesignSystem
import SwiftUI

struct SelfTrendPage: View {
  let store: SelfTrainStore
  let kind: SelfTrendKind
  var focus: LiftFamily?
  @State private var lift: LiftFamily?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let data = SelfTrendData(ledger: store.ledger, kind: kind)
    NavigationStack {
      VStack(spacing: 0) {
        SelfPageHeader(
          title: kind == .record ? "PR" : "e1RM", help: kind == .record ? .record : .e1rm)
        ScrollView {
          VStack(spacing: 12) {
            let options: [LiftFamily?] = [nil, .squat, .bench, .deadlift]
            let columns = size.isAccessibilitySize ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: columns))
            {
              ForEach(options, id: \.self) { choice in
                Button {
                  lift = choice
                } label: {
                  Text(choice?.selfLabel ?? selfText("trend.total"))
                    .font(.MeetPR.body(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(
                      lift == choice ? Color.MeetPR.finishText : Color.MeetPR.textPrimary
                    )
                    .background(
                      lift == choice ? Color.MeetPR.selfAction : Color.MeetPR.surfaceCard,
                      in: .rect(cornerRadius: 12)
                    )
                    .overlay {
                      RoundedRectangle(cornerRadius: 12).stroke(
                        lift == choice ? Color.MeetPR.gold500 : Color.MeetPR.borderDefault)
                    }
                }.accessibilityAddTraits(lift == choice ? .isSelected : [])
              }
            }
            SelfTrendChart(data: data, plot: data.plot(lift), lift: $lift).id(lift)
            if kind == .record {
              SelfPRFields(store: store, data: data, initialFocus: focus)
              NavigationLink {
                E1RMConversionPage(unit: .kg)
              } label: {
                HStack {
                  Text(selfText("trend.convert")).bold()
                  Spacer()
                  Image(systemName: "chevron.right").font(.footnote)
                }.padding(.horizontal, 16).frame(minHeight: 56).selfPanel()
              }
            } else if let lift, let best = data.best[lift] {
              SelfBestSets(best: best, today: data.today)
            }
          }.padding(.horizontal, 18).padding(.bottom, 20)
        }.scrollDismissesKeyboard(.interactively)
      }.buttonStyle(.plain).foregroundStyle(Color.MeetPR.textPrimary)
        .background(Color.MeetPR.bgBase.ignoresSafeArea()).selfHideBar()
    }
  }
}

private struct SelfTrendChart: View {
  let data: SelfTrendData
  let plot: SelfPlot
  @Binding var lift: LiftFamily?
  @GestureState private var fraction: Double?
  var body: some View {
    let selected = fraction.flatMap(plot.nearest)
    let kind = data.kind
    let point = selected ?? plot.points.last
    VStack(spacing: 14) {
      VStack(spacing: 8) {
        if let point {
          if point.value > 0 {
            SelfKilograms(value: kind.number(point.value), size: 58)
          } else {
            Text("—").font(.MeetPR.mono(size: 58, weight: .bold))
          }
          if let first = plot.points.first, plot.points.lazy.filter({ !$0.projected }).count > 1 {
            let delta = point.value - first.value
            Text(
              selected != nil || point.value == 0
                ? SelfClock.label(point.day, today: data.today) : since(first, delta: delta)
            )
            .font(.subheadline.bold()).foregroundStyle(
              selected == nil && delta > 0 ? Color.MeetPR.success : Color.MeetPR.textSecondary)
            GeometryReader { proxy in
              SelfCurveView(plot: plot, selected: selected).contentShape(.rect)
                .simultaneousGesture(
                  DragGesture(minimumDistance: 0)
                    .updating($fraction) { value, state, _ in
                      if abs(value.translation.height) <= abs(value.translation.width) {
                        state = value.location.x / max(1, proxy.size.width)
                      }
                    })
            }.frame(height: 150).padding(.top, 16)
            SelfAxis(plot: plot)
          } else {
            SelfGhost(single: true).frame(height: 130).padding(.top, 16)
            Text(selfText(kind == .record ? "trend.prOne" : "trend.e1rmOne")).padding(.bottom, 18)
          }
        } else {
          SelfGhost().frame(height: 150).padding(.top, 18)
          Text(empty).padding(.bottom, 18)
        }
      }.font(.body.bold()).multilineTextAlignment(.center)
        .padding(.horizontal, 18).padding(.top, 18).frame(maxWidth: .infinity).selfPanel()
      if kind == .e1rm && lift == nil {
        VStack(spacing: 0) {
          ForEach(LiftFamily.allCases, id: \.self) { family in
            if family != .squat { Divider() }
            Button {
              lift = family
            } label: {
              SelfBreakdownRow(
                data: data, family: family, day: point?.day ?? data.today,
                first: plot.points.first?.day)
            }
          }
        }.padding(.horizontal, 16).padding(.vertical, 2).selfPanel()
      }
    }
  }

  private var empty: String {
    if let lift {
      return selfText(
        data.kind == .record ? "trend.prEmpty" : "trend.e1rmEmpty", ["lift": lift.selfLabel])
    }
    return selfText(data.kind == .record ? "trend.prTotalEmpty" : "trend.e1rmTotalEmpty")
  }

  private func since(_ point: SelfPoint, delta: Double) -> String {
    let change = (delta > 0 ? "+" : "") + data.kind.number(delta)
    return selfText(
      abs(delta) < 0.005 ? "trend.flat" : "trend.since",
      ["date": SelfClock.label(point.day, today: data.today), "d": change])
  }
}

private struct SelfBreakdownRow: View {
  let data: SelfTrendData
  let family: LiftFamily
  let day: String
  let first: String?
  var body: some View {
    let value = data.value(family, on: day)
    SelfFlexibleRow(spacing: 12) {
      Text(family.selfLabel).bold()
      Spacer(minLength: 0)
      if let value {
        if let first, let old = data.value(family, on: first), abs(value - old) >= 0.05 {
          Text((value > old ? "+" : "") + SelfTrendKind.e1rm.number(value - old))
            .font(.MeetPR.mono(size: 13.5, weight: .semibold))
            .foregroundStyle(value > old ? Color.MeetPR.success : Color.MeetPR.textSecondary)
        }
        Text(SelfTrendKind.e1rm.number(value)).font(.MeetPR.mono(size: 21, weight: .bold))
      } else {
        Text(selfText("trend.notYet")).font(.subheadline)
      }
      Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.MeetPR.textMuted)
    }.frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).contentShape(.rect)
  }
}

private struct SelfBestSets: View {
  let best: [Int: SelfPoint]
  let today: String
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(selfText("trend.best")).font(.footnote).foregroundStyle(Color.MeetPR.textSecondary)
      ForEach(best.keys.sorted(), id: \.self) { reps in
        if let point = best[reps] {
          SelfFlexibleRow(spacing: 18) {
            Text(selfText("trend.repsN", ["n": String(reps)])).font(.subheadline)
            Text(selfNumber(point.value) + " kg").font(.MeetPR.mono(size: 17, weight: .bold))
            Spacer(minLength: 0)
            Text(SelfClock.label(point.day, today: today)).font(.subheadline)
          }
        }
      }
    }.padding(18).selfPanel()
  }
}
