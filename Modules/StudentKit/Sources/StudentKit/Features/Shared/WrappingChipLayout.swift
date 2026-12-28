import SwiftUI

struct WrappingChipLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(proposal.width ?? 320, subviews, origin: nil)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
    cache: inout ()
  ) {
    _ = arrange(bounds.width, subviews, origin: bounds.origin)
  }

  private func arrange(_ width: CGFloat, _ views: Subviews, origin: CGPoint?) -> CGSize {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    for view in views {
      let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
      if x > 0 && x + size.width > width {
        y += height + 8
        height = 0
        x = 0
      }
      if let origin {
        view.place(at: CGPoint(x: x + origin.x, y: y + origin.y), proposal: ProposedViewSize(size))
      }
      x += size.width + 8
      height = max(height, size.height)
    }
    return CGSize(width: width, height: y + height)
  }
}
