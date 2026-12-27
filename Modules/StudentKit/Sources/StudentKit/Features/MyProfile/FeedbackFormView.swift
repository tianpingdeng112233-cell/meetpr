import ChatUI
import DesignSystem
import PhotosUI
import SwiftUI

struct FeedbackFormView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.submitStudentAppFeedback) private var send
  @State private var model = FeedbackViewModel()
  @State private var selection: [PhotosPickerItem] = []
  @State private var loadingImages = false
  @State private var imageFailed = false
  let onSent: () -> Void

  init(missingExercise: String? = nil, onSent: @escaping () -> Void) {
    self.onSent = onSent
    let draft = FeedbackViewModel()
    if let missingExercise, !missingExercise.isEmpty {
      draft.category = .catalog
      draft.message = selfText("feedback.missing", ["q": missingExercise])
    }
    _model = State(initialValue: draft)
  }

  var body: some View {
    @Bindable var model = model
    ProfilePage(title: ComplianceStrings.text("feedback")) {
      ProfileSettingsHeading(text: ComplianceStrings.text("type"))
      Picker(ComplianceStrings.text("type"), selection: $model.category) {
        ForEach(FeedbackCategory.allCases, id: \.self) { category in
          Text(
            category == .catalog
              ? selfText("feedback.catalog") : ComplianceStrings.text(category.rawValue)
          ).tag(category)
        }
      }.pickerStyle(.segmented)
      ProfileSettingsHeading(text: ComplianceStrings.text("description"))
      VStack(alignment: .trailing) {
        TextEditor(text: $model.message).frame(minHeight: 100)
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
      GoldCTA(
        submitting ? "" : title, sub: nil, icon: .none,
        isDisabled: !model.canSubmit || loadingImages, isLoading: submitting
      ) {
        Task {
          await model.submit(using: send)
          if model.state == .sent {
            dismiss()
            onSent()
          }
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
