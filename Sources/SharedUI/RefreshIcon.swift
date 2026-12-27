import SwiftUI

/// Small to look at, large to hit: the touch area is 44 points wide.
struct RefreshIcon: View {
    var body: some View {
        Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
            .frame(width: 44, height: 44, alignment: .topTrailing).contentShape(Rectangle())
    }
}
