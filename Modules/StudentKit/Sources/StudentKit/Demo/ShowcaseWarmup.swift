import CoreModels
import Foundation

extension StudentDemoSeed {
  public static func showcaseWarmup(for family: LiftFamily?, doneAt: Date? = nil)
    -> PreTrainingWarmup?
  {
    let specific: [PreTrainingWarmup.Section]
    switch family {
    case .bench: specific = benchWarmup
    case .squat: specific = squatWarmup
    default: return nil
    }
    let general = PreTrainingWarmup.Section(
      "呼吸与腹内压",
      exercises: [
        .init("90/90 呼吸", volume: "5 次呼吸"),
        .init("死虫", volume: "每侧 4–6 次", note: "呼气时肋骨下沉，腰腹收紧"),
        .init("鸟狗", volume: "每侧 4–6 次"),
      ])
    return PreTrainingWarmup(sections: [general] + specific, doneAt: doneAt)
  }

  private static let benchWarmup: [PreTrainingWarmup.Section] = [
    .init(
      "灵活度",
      exercises: [
        .init("泡沫轴胸椎伸展", volume: "2 组 × 10"), .init("猫式伸展", volume: "2 组 × 10"),
        .init("弓箭步拉伸髂腰肌", volume: "2 组 × 10"),
      ]),
    .init(
      "激活",
      exercises: [
        .init("宽距高位下拉", volume: "2 组 × 10"), .init("弹力带绕肩", volume: "2 组 × 10"),
        .init("弹力带肩外旋", volume: "2 组 × 10"), .init("招财猫", volume: "2 组 × 10"),
        .init("弹力带推胸", volume: "2 组 × 10", note: "胸前、背后各一轮"),
      ]),
    .init(
      "起桥",
      exercises: [
        .init("眼镜蛇式", volume: "2 组 × 30 秒"), .init("桥式", volume: "2 组 × 30 秒"),
      ]),
  ]

  private static let squatWarmup: [PreTrainingWarmup.Section] = [
    .init(
      "灵活度",
      exercises: [
        .init("泡沫轴放松", volume: "简单松解", note: "竖脊肌、单侧臀、股二头、阔筋膜张肌"),
        .init("最伟大拉伸", volume: "2 组 × 10"), .init("猫式伸展", volume: "2 组 × 10"),
        .init("靠墙拉伸胸肌", volume: "1 组 × 10"), .init("90/90 髋切换", volume: "2 组 × 10"),
        .init("哑铃压脚踝", volume: "1 组 × 8"), .init("大猩猩蹲", volume: "1 组 × 12"),
      ]),
    .init(
      "激活",
      exercises: [
        .init("弹力带绕肩", volume: "2 组 × 10"), .init("宽距高位下拉", volume: "2 组 × 10"),
        .init("死虫", volume: "2 组 × 15"), .init("鸟狗", volume: "2 组 × 15"),
        .init("弹力带螃蟹步", volume: "2 组 × 12"), .init("单腿臀桥", volume: "2 组 × 12"),
        .init("保加利亚分腿蹲", volume: "2 组 × 8", note: "慢速"),
        .init("哥本哈根侧平板支撑", volume: "2 组 × 10 秒"),
      ]),
    .init(
      "杠上",
      exercises: [
        .init("髋部飞机", volume: "1 组 × 10"), .init("早安式", volume: "1 组 × 10", note: "空杆"),
      ]),
  ]
}
