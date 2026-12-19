import SwiftUI

/// Keep the title centered independently of the trailing controls, as in Telegram's chat header.
@available(iOS 16.0, *)
struct PaiConversationHeader<Title: View, Actions: View>: View {
    let back: () -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let actions: Actions

    var body: some View {
        ZStack {
            HStack {
                Button(action: back) {
                    Image(systemName: "chevron.backward").font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44).paiGlass(in: Circle())
                }
                .buttonStyle(PaiPressStyle())
                .accessibilityLabel("Back")
                Spacer()
                actions
            }
            title.padding(.horizontal, 12).frame(height: 44).paiGlass(in: Capsule())
                .padding(.horizontal, 56)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
