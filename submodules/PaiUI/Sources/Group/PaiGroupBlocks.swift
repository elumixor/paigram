import SwiftUI

/// A message's visual blocks (charts, tables, timelines) as pictures the box drew (`PaiLogMessage.blockPictures`).
@available(iOS 16.0, *)
struct PaiGroupBlocks: View {
    let paths: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(paths, id: \.self) { path in
                PaiAuthedImage(path: path)
                    .frame(maxWidth: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}
