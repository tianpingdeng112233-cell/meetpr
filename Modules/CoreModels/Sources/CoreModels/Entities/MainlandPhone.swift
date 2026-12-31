import Foundation

public enum MainlandPhone {
  public static func valid(_ number: String) -> Bool {
    number.utf8.count == 11 && number.first == "1"
      && number.utf8.allSatisfy { (48...57).contains($0) }
  }

  public static func mask(_ value: String) -> String? {
    let number = value.hasPrefix("+86") ? String(value.dropFirst(3)) : value
    guard valid(number) else { return nil }
    return number.prefix(3) + "****" + number.suffix(4)
  }
}

extension User {
  public var studentDisplayName: String {
    let nickname = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let value = nickname.isEmpty ? phone : nickname
    return MainlandPhone.mask(value) ?? value
  }
}
