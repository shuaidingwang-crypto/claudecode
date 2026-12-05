import SwiftUI

extension Band {
    var color: Color {
        switch self {
        case .recover: return .red
        case .paceYourself: return .orange
        case .ready: return .green
        case .goForIt: return .blue
        }
    }
}
