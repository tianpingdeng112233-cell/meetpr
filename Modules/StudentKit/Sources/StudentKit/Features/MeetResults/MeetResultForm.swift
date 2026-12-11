import CoreModels
import DesignSystem
import Networking
import SwiftUI

struct MeetResultForm: View {
  let store: MeetResultStore
  let target: MeetTarget?
  let detail: MeetResultDetail?
  let onSaved: (MeetResultDetail) -> Void
  @State private var draft: MeetResultDraft?
  @State private var loadFailed = false
  @State private var reload = 0

  var body: some View {
    Group {
      if let draft {
        MeetFormFields(initial: draft) { request in
          let result = try await store.save(request, id: detail?.summary.id)
          onSaved(result)
        }
      } else if loadFailed {
        VStack {
          Text(meetText(.loadError))
          Button(meetText(.retry)) { reload += 1 }
        }
      } else {
        ProgressView()
      }
    }
    .navigationTitle(meetText(detail == nil ? .entry : .edit))
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden(store.isSaving)
    #endif
    .task(id: reload) {
      loadFailed = false
      do {
        draft = MeetResultDraft(
          profileGender: try await store.gender(), target: target, detail: detail)
      } catch { loadFailed = !Task.isCancelled }
    }
  }
}

private struct MeetFormFields: View {
  @State private var draft: MeetResultDraft
  let save: (MeetResultRequest) async throws -> Void
  @State private var selected: AttemptSelection?
  @State private var saving = false
  @State private var error: MeetCopy?
  @FocusState private var typing: Bool

  init(initial: MeetResultDraft, save: @escaping (MeetResultRequest) async throws -> Void) {
    _draft = State(initialValue: initial)
    self.save = save
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if draft.profileGender == nil {
          Picker(meetText(.gender), selection: $draft.chosenGender) {
            Text(meetText(.gender)).tag(Optional<MeetSex>.none)
            Text(meetText(.male)).tag(Optional(MeetSex.male))
            Text(meetText(.female)).tag(Optional(MeetSex.female))
          }.pickerStyle(.segmented)
        }
        MeetFormCard {
          LabeledContent(meetText(.name)) {
            TextField(meetText(.name), text: $draft.name).focused($typing)
              .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
          }
          Divider()
          DatePicker(
            meetText(.date), selection: $draft.date, in: ...Date(), displayedComponents: .date)
        }
        MeetFormOptions(
          title: meetText(.federation), values: MeetFederation.allCases.map(\.rawValue),
          selection: draft.federation.rawValue
        ) {
          if let federation = MeetFederation(rawValue: $0) { draft.federation = federation }
        }
        MeetFormOptions(
          title: meetText(.weightClass), values: draft.classes, selection: draft.weightClass
        ) {
          draft.weightClass = $0
        }
        MeetFormCard {
          MeetNumericField(
            title: meetText(.weighIn), prompt: "—", text: $draft.bodyweight, unit: "kg"
          )
          .focused($typing)
          Divider()
          HStack {
            Text(meetText(.equipment))
            Picker(meetText(.equipment), selection: $draft.equipment) {
              Text(meetText(.raw)).tag(MeetEquipment.raw)
              Text(meetText(.equipped)).tag(MeetEquipment.equipped)
            }.pickerStyle(.segmented)
          }
        }
        HStack {
          Text(meetText(.results)).bold()
          Picker(meetText(.results), selection: $draft.mode) {
            Text(meetText(.best)).tag(MeetEntryMode.best)
            Text(meetText(.attempts)).tag(MeetEntryMode.attempts)
          }.pickerStyle(.segmented)
        }
        if draft.mode == .best {
          MeetFormCard {
            ForEach(LiftFamily.allCases, id: \.self) { lift in
              HStack {
                MeetNumericField(
                  title: lift.studentDisplayName, prompt: "kg",
                  text: Binding(
                    get: { draft.bestWeights[lift] ?? "" }, set: { draft.bestWeights[lift] = $0 })
                )
                .focused($typing).disabled(draft.noResult.contains(lift))
                Button {
                  if draft.noResult.contains(lift) {
                    draft.noResult.remove(lift)
                  } else {
                    draft.noResult.insert(lift)
                  }
                } label: {
                  Label(
                    meetText(.noLift),
                    systemImage: draft.noResult.contains(lift) ? "checkmark.circle.fill" : "circle"
                  )
                  .font(.caption.bold())
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
                .accessibilityAddTraits(draft.noResult.contains(lift) ? .isSelected : [])
              }
            }
          }
        } else {
          MeetFormCard {
            Toggle(meetText(.recordLights), isOn: $draft.lightsRecorded).tint(Color.MeetPR.gold500)
            MeetAttemptsGrid(attempts: draft.attempts, lightsRecorded: draft.lightsRecorded) {
              typing = false
              selected = AttemptSelection(id: $0)
            }
          }
        }
        MeetFormCard {
          MeetNumericField(
            title: meetText(.place), prompt: meetText(.optional), text: $draft.place, integer: true
          )
          .focused($typing)
        }
      }
      .padding(.horizontal, 20).padding(.vertical, 8)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          Text(meetText(.total)).font(.subheadline)
          Text(draft.total?.formatted() ?? "—").font(.title.bold().monospacedDigit())
            .foregroundStyle(Color.MeetPR.goldText)
          Spacer()
          Text("GL " + (draft.points?.formatted(.number.precision(.fractionLength(2))) ?? "—"))
            .monospacedDigit()
        }
        if draft.showsSaveHint {
          Label(meetText(.hint), systemImage: "pencil").font(.caption).foregroundStyle(.secondary)
        }
        if let error { Text(meetText(error)).font(.caption.bold()).foregroundStyle(.red) }
        MeetAction(title: meetText(.save)) {
          guard !saving else { return }
          guard let request = draft.request else {
            error = .invalid
            return
          }
          saving = true
          typing = false
          error = nil
          Task {
            defer { saving = false }
            do { try await save(request) } catch APIError.httpStatus(422, _) {
              self.error = .invalid
            } catch { self.error = .saveError }
          }
        }
      }.padding().background(Color.MeetPR.surfaceCard)
    }
    .background(Color.MeetPR.bgBase)
    .disabled(saving)
    .interactiveDismissDisabled(saving)
    .onChange(of: draft.classes) { _, classes in
      if !classes.contains(draft.weightClass) { draft.weightClass = "" }
    }
    .sheet(item: $selected) { MeetAttemptPanel(draft: $draft, index: $0.id) }
  }
}

private struct AttemptSelection: Identifiable { let id: Int }

private struct MeetNumericField: View {
  let title: String
  let prompt: String
  @Binding var text: String
  var integer = false
  var unit: String?

  var body: some View {
    LabeledContent(title) {
      HStack(spacing: 5) {
        TextField(prompt, text: $text)
          #if os(iOS)
            .keyboardType(integer ? .numberPad : .decimalPad)
          #endif
          .multilineTextAlignment(.trailing).monospacedDigit().textFieldStyle(.roundedBorder)
        if let unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
      }
    }
  }
}

private struct MeetFormCard<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 12) { content }
      .padding(.horizontal, 16).padding(.vertical, 12)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: 18))
  }
}

private struct MeetFormOptions: View {
  let title: String
  let values: [String]
  let selection: String
  let choose: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.subheadline)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8)
      {
        ForEach(values, id: \.self) { value in
          Button {
            choose(value)
          } label: {
            Text(value).font(.subheadline.bold().monospacedDigit())
              .frame(maxWidth: .infinity, minHeight: 44)
              .foregroundStyle(value == selection ? Color.white : Color.MeetPR.textPrimary)
              .background(
                value == selection ? MeetStyle.ink : Color.MeetPR.surfaceCard,
                in: .rect(cornerRadius: 12)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.MeetPR.borderSubtle)
              }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(value == selection ? .isSelected : [])
        }
      }
    }
  }
}
