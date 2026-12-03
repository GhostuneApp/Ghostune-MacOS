import AppKit
import UniformTypeIdentifiers

/// "Ghostune" in the Share menu (Safari, Notes…): finds the TikTok link and hands it to the app
/// through its URL scheme (ghostune://add?url=…). The app does the download.
final class ShareViewController: NSViewController {
    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        // The share service needs a view, even if it is gone in a blink.
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await handle() }
    }

    private func handle() async {
        guard let link = await extractLink(),
              var comps = URLComponents(string: "ghostune://add") else {
            let error = NSError(domain: "Ghostune", code: 1, userInfo: [NSLocalizedDescriptionKey: "Aucun lien TikTok trouvé."])
            extensionContext?.cancelRequest(withError: error)
            return
        }
        comps.queryItems = [URLQueryItem(name: "url", value: link)]
        if let url = comps.url { NSWorkspace.shared.open(url) }
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// First TikTok link found in the shared items (as a URL or inside shared text).
    private func extractLink() async -> String? {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        var texts: [String] = items.compactMap { $0.attributedContentText?.string }
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                texts.insert(url.absoluteString, at: 0)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                texts.append(text)
            }
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for text in texts {
            let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
            if let url = matches.compactMap(\.url).first(where: { $0.host()?.contains("tiktok.com") == true }) {
                return url.absoluteString
            }
        }
        return nil
    }
}
