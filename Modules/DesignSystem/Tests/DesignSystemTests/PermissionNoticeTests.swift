import Testing

@testable import DesignSystem

@Test func permissionNoticesRespectSystemStateAndPriorUploadNotice() {
  #expect(PermissionNotice.record.decision(for: [.allowed, .undetermined]) == .sheet)
  #expect(PermissionNotice.record.decision(for: [.undetermined, .denied]) == .denied)
  #expect(PermissionNotice.record.decision(for: [.allowed, .allowed]) == .proceed)
  #expect(
    PermissionNotice.upload.decision(for: [.undetermined], uploadNoticeShown: true) == .proceed)
  #expect(
    PermissionNotice.reminder.decision(for: [.undetermined], uploadNoticeShown: true) == .sheet)
}
