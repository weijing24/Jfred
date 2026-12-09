import AppKit
import JfredCore
import UniformTypeIdentifiers

extension AppModel {
    func captureSelectedSnippetRichText() {
        guard let index = selectedSnippetIndex else {
            presentSettingsAlert(title: "No snippet selected", message: "Select a snippet before capturing rich text.")
            return
        }
        let board = NSPasteboard.general
        guard let rtf = board.data(forType: .rtf) else {
            presentSettingsAlert(title: "No rich text on the clipboard", message: "Copy rich text first, then capture it into the selected snippet.")
            return
        }
        let plain = board.string(forType: .string) ?? snippets[index].text
        snippets[index].rtf = rtf
        snippets[index].text = plain
    }

    func clearSelectedSnippetRichText() {
        guard let index = selectedSnippetIndex else { return }
        snippets[index].rtf = nil
    }

    func importAlfredSnippets() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsOtherFileTypes = true
        panel.message = "Choose an .alfredsnippets file."
        if let type = UTType(filenameExtension: "alfredsnippets") {
            panel.allowedContentTypes = [type, .zip]
        } else {
            panel.allowedContentTypes = [.zip]
        }
        presentSettingsPanel(panel) { [weak self] url in
            guard let self else { return }
            let collection = self.snippetCollectionFilter.isEmpty ? nil : self.snippetCollectionFilter
            do {
                let imported = try SnippetPackage.importArchive(at: url, collectionName: collection)
                guard !imported.isEmpty else {
                    self.presentSettingsAlert(title: "Snippet import failed", message: "The archive did not contain any snippets.")
                    return
                }
                self.snippets.append(contentsOf: imported)
                self.selectedSnippetID = imported.first?.id
            } catch let error as SnippetPackageError {
                self.presentSettingsAlert(title: "Snippet import failed", message: error.localizedDescription)
            } catch {
                self.presentSettingsAlert(title: "Snippet import failed", message: "The snippet archive could not be imported.")
            }
        }
    }

    func exportAlfredSnippets() {
        let filtered = snippetsForExport
        guard !filtered.isEmpty else {
            presentSettingsAlert(title: "Nothing to export", message: "Add a snippet before exporting.")
            return
        }
        let collection = snippetCollectionFilter.isEmpty ? "Snippets" : snippetCollectionFilter
        let panel = NSSavePanel()
        let base = collection.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = base + ".alfredsnippets"
        if let type = UTType(filenameExtension: "alfredsnippets") {
            panel.allowedContentTypes = [type]
        }
        presentSettingsPanel(panel) { [weak self] url in
            guard let self else { return }
            let destination = url.pathExtension.lowercased() == "alfredsnippets" ? url : url.appendingPathExtension("alfredsnippets")
            do {
                try SnippetPackage.exportArchive(snippets: filtered, collectionName: collection, to: destination)
            } catch let error as SnippetPackageError {
                self.presentSettingsAlert(title: "Snippet export failed", message: error.localizedDescription)
            } catch {
                self.presentSettingsAlert(title: "Snippet export failed", message: "The snippet archive could not be created.")
            }
        }
    }

    func presentSettingsAlert(title: String, message: String) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        if let window = preferencesWindow() {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private var selectedSnippetIndex: Int? {
        guard let id = selectedSnippetID else { return nil }
        return snippets.firstIndex { $0.id == id }
    }

    private var snippetsForExport: [Snippet] {
        if snippetCollectionFilter.isEmpty { return snippets }
        return snippets.filter { $0.collection == snippetCollectionFilter }
    }

    private func presentSettingsPanel(_ panel: NSSavePanel, onOK: @escaping (URL) -> Void) {
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            panel.level = .modalPanel
            let window = self?.preferencesWindow()
            window?.makeKeyAndOrderFront(nil)
            let handle: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                onOK(url)
            }
            if let window, window.isVisible {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }
    }
}
