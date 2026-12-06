import ChatUI
import CoreModels
import DesignSystem
import SwiftUI

struct ExampleBadge: View {
  var body: some View {
    Text(StudentStrings.localized(.shellExample)).font(.caption.bold())
      .padding(.horizontal, MeetPRSpacing.space2).padding(.vertical, MeetPRSpacing.space1)
      .overlay { Capsule().stroke(Color.MeetPR.borderDefault) }
  }
}

struct UnboundTabPreview: View {
  let tab: StudentTab
  let invitation: StudentBindingInvitation
  @State private var plan = StudentDemoSeed.previewPlan()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
        if tab == .coach {
          StudentCoachHeader(coachName: StudentStrings.localized(.shellDemoCoach), isExample: true)
          UnboundCoachTimeline(week: plan.weekIndex).opacity(0.5)
        } else if let day = plan.days.first(where: {
          PlanCalendarDayIdentity.matches(
            planDate: $0.date, selectedDate: .now, selectedCalendar: .current)
        })
          ?? StudentPlanSequence(days: plan.days).cursorDay
        {
          HStack {
            Text("W\(day.weekNumber)").font(.largeTitle.bold())
            ExampleBadge()
          }
          if let week = TrainingSequenceLayout.page(days: plan.days, selectedDayID: day.id)
            .visibleWeek
          {
            TrainingWeekCalendarRow(
              cells: week.calendarCells, today: .now, onSelect: { _ in }, onSwipe: { _ in }
            )
            .environment(\.planHandoffPreview, true)
            .opacity(0.5)
          }
          Text(
            StudentStrings.replacing(
              .allDaySummary,
              values: [
                StudentFormatting.dayMonth(day.date, timeZone: PlanCalendarDayIdentity.utcTimeZone),
                String(day.exercises.count),
              ])
          )
          .font(.headline).opacity(0.5)
          let workout = TodayWorkoutPresentation(
            day: day, drafts: TodayWorkoutViewModel.makeDrafts(for: day, existingLogs: []),
            references: [:], started: false)
          ForEach(workout.exercises) { exercise in
            TodayWorkoutActionSummaryRowContent(
              exercise: exercise, expanded: .constant(false), isExample: true
            )
            .opacity(0.5)
          }
        }
      }
      .allowsHitTesting(false)
      .padding(MeetPRSpacing.pageHorizontal)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .safeAreaInset(edge: .bottom) {
      BindingInvitationCard(
        invitation: invitation, prompt: tab == .coach ? .shellCoachInvite : .shellTrainingInvite)
    }
    .foregroundStyle(Color.MeetPR.textPrimary)
    .background(Color.MeetPR.bgBase)
  }
}

private struct UnboundCoachTimeline: View {
  let week: Int
  private let chat = ChatDemoSeed.student()
  @State private var feedback = StudentDemoSeed.makeFeedback()

  var body: some View {
    Text(StudentStrings.replacing(.coachPlanNotice, values: [String(week)]))
      .font(.caption).frame(maxWidth: .infinity)
    if let conversation = chat.conversations.first {
      ForEach(chat.messagesByConversationID[conversation.id] ?? []) { message in
        StudentChatMessageRow(
          message: message, isCurrentUser: message.senderID == ChatDemoSeed.studentUserID,
          deliveryStatus: nil)
      }
    }
    ForEach(feedback.prefix(2)) { item in
      VStack(alignment: .leading, spacing: MeetPRSpacing.space3) {
        FeedbackChatSummary(feedback: item)
        if item.video != nil {
          Image(systemName: "play.fill")
            .frame(maxWidth: .infinity, minHeight: MeetPRSpacing.point64)
            .background(Color.MeetPR.surfaceRaised)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(MeetPRSpacing.space3)
      .background(Color.MeetPR.surfaceCard, in: .rect(cornerRadius: MeetPRRadius.card))
    }
  }
}
