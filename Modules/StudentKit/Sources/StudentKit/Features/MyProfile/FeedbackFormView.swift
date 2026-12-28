import ChatUI
import DesignSystem
import PhotosUI
import SwiftUI

struct FeedbackFormView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.submitStudentAppFeedback) private var send
  @State private var model: FeedbackViewModel
  @State private var selection: [PhotosPickerItem] = []
  @State private var loadingImages = false
  @State private var imageFailed = false
  let selfTrain: Bool
  let onSent: () -> Void

  init(
    selfTrain: Bool = false, missingExercise: String? = nil, prefill: String? = nil,
    onSent: @escaping () -> Void
  ) {
    self.selfTrain = selfTrain
    self.onSent = onSent
    let draft = FeedbackViewModel()
    if selfTrain { draft.category = nil }
    // Only the coached exercise picker prefills, so the topic is already known.
    if let prefill {
      draft.category = .catalog
      draft.message = prefill
    }
    if let missingExercise = missingExercise?.trimmingCharacters(in: .whitespacesAndNewlines),
      !missingExercise.isEmpty
    {
      draft.category = .catalog
      draft.message = selfText("feedback.missing", ["q": missingExercise])
    }
    _model = State(initialValue: draft)
  }

  var body: some View {
    @Bindable var model = model
    ProfilePage(title: ComplianceStrings.text("feedback")) {
      ProfileSettingsHeading(text: ComplianceStrings.text("type"))
      if selfTrain {
        SelfFeedbackCategories(category: $model.category)
      } else {
        Picker(ComplianceStrings.text("type"), selection: $model.category) {
          ForEach(FeedbackCategory.allCases, id: \.self) { category in
            Text(
              category == .catalog
                ? selfText("feedback.catalog") : ComplianceStrings.text(category.rawValue)
            ).tag(Optional(category))
          }
        }.pickerStyle(.segmented)
      }
      ProfileSettingsHeading(text: ComplianceStrings.text("description"))
      VStack(alignment: .trailing) {
        TextEditor(text: $model.message).frame(minHeight: selfTrain ? 124 : 100)
          .scrollContentBackground(.hidden)
          .accessibilityLabel(ComplianceStrings.text("description"))
          .overlay(alignment: .topLeading) {
            if model.message.isEmpty {
              Text(
                model.category == .catalog
                  ? selfText("feedback.catalogHint") : ComplianceStrings.text("placeholder")
              ).foregroundStyle(.secondary)
                .padding(6).allowsHitTesting(false).accessibilityHidden(true)
            }
          }
        Text("\(model.message.count) / 500").font(.caption).foregroundStyle(.secondary)
      }
      .padding().background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
      ProfileSettingsHeading(text: ComplianceStrings.text("screenshots"))
      HStack {
        ForEach(model.screenshots.indices, id: \.self) { index in
          #if os(iOS)
            if let image = UIImage(data: model.screenshots[index]) {
              Image(uiImage: image).resizable().scaledToFill()
                .frame(width: 64, height: 64).clipped()
                .overlay(alignment: .topTrailing) {
                  Button {
                    model.screenshots.remove(at: index)
                  } label: {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                      .foregroundStyle(.white, .black)
                  }.accessibilityLabel(ComplianceStrings.text("remove"))
                }
            }
          #endif
        }
        if model.screenshots.count < 3 {
          PhotosPicker(
            selection: $selection, maxSelectionCount: 3 - model.screenshots.count, matching: .images
          ) {
            Image(systemName: "plus").frame(width: 64, height: 64)
              .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
          }.accessibilityLabel(ComplianceStrings.text("screenshots"))
        }
      }
      .disabled(loadingImages)
      .onChange(of: selection) { _, items in
        guard !items.isEmpty else { return }
        loadingImages = true
        Task { await load(items) }
      }
      if model.state == .failed || imageFailed {
        Text(ComplianceStrings.text(imageFailed ? "imageFailed" : "failed")).foregroundStyle(
          Color.MeetPR.dangerMuted)
      }
    }
    .disabled(model.state == .submitting)
    .safeAreaInset(edge: .bottom) {
      let submitting = model.state == .submitting
      let title = ComplianceStrings.text("submit")
      let disabled = !model.canSubmit || loadingImages
      Group {
        if selfTrain {
          Button(action: submit) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 56)
              .opacity(submitting ? 0 : 1).selfAction()
          }.disabled(disabled).opacity(disabled && !submitting ? 0.45 : 1)
        } else {
          GoldCTA(
            submitting ? "" : title, sub: nil, icon: .none,
            isDisabled: disabled, isLoading: submitting
          ) { submit() }
        }
      }
      .overlay {
        if submitting {
          ProgressView().tint(Color.MeetPR.ctaText).accessibilityHidden(true)
        }
      }
      .accessibilityLabel(title)
      .padding(.horizontal)
    }
  }

  private func submit() {
    Task {
      await model.submit(using: send)
      if model.state == .sent {
        dismiss()
        onSent()
      }
    }
  }

  private func load(_ items: [PhotosPickerItem]) async {
    defer {
      selection = []
      loadingImages = false
    }
    imageFailed = false
    for item in items where model.screenshots.count < 3 {
      do {
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw CocoaError(.fileReadCorruptFile)
        }
        let jpeg = try await Self.compress(data)
        model.screenshots.append(jpeg)
      } catch { imageFailed = true }
    }
  }

  private nonisolated static func compress(_ data: Data) async throws -> Data {
    for quality in [0.8, 0.65, 0.5] {
      let jpeg = try ChatImageDownsampler(quality: quality).downsampleJPEG(data)
      if jpeg.count <= 2_000_000 { return jpeg }
    }
    throw CocoaError(.fileReadTooLarge)
  }
}
