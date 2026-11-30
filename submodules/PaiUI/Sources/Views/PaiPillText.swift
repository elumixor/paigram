import SwiftUI

/// Inline text with every record it names (`PaiPill.matches`: suite links and URNs) drawn as a pill, as the web's pill
/// does: the record's mark, its title as a link on a tinted wash, its meta and its status (a Keep page's) in the
/// status's colour. The rest is markdown through the system parser.
@available(iOS 16.0, *)
enum PaiPillText {
    private static let markSize: CGFloat = 15
    /// A thin space either side of the title inside its wash.
    private static let pad = "\u{2009}"

    static func inline(_ text: String) -> Text {
        let ns = text as NSString
        var result = Text("")
        var cursor = 0
        for match in PaiPill.matches(text: text) where match.range.location >= cursor {
            guard let (look, faded) = PaiPill.display(match) else { continue }
            if match.range.location > cursor {
                result = result + Text(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)).paiLinked)
            }
            result = result + pill(look, faded: faded)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result = result + Text(ns.substring(from: cursor).paiLinked)
        }
        return result
    }

    private static func pill(_ look: PaiPill.Look, faded: Bool) -> Text {
        var title = AttributedString(pad + look.title + pad)
        title.backgroundColor = Color.accentColor.opacity(faded ? 0.06 : 0.13)
        title.font = .body.weight(.medium)
        if let href = look.href, let url = URL(string: href) { title.link = url }
        if look.done { title.strikethroughStyle = .single }
        var pill = Text(title)
        if let mark = PaiPill.markImage(look, size: markSize, textColor: .secondaryLabel) {
            pill = Text(Image(uiImage: mark)).baselineOffset(-2) + Text(pad) + pill
        }
        if let meta = look.meta?.paiNonEmpty {
            pill = pill + Text(" · \(meta)").font(.subheadline).foregroundColor(.secondary)
        }
        if let status = look.status {
            pill = pill + Text(" ● \(status.name)").font(.subheadline.weight(.semibold)).foregroundColor(Color(status.ink))
        }
        return pill
    }
}
