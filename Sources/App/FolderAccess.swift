import AppKit

private let bookmarkKey = "authorizedFolderBookmarks"
private let readOnlyBookmark: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]

func forgetFolderAccess() {
    UserDefaults.standard.removeObject(forKey: bookmarkKey)
}

private var savedBookmarks: [Data] {
    UserDefaults.standard.array(forKey: bookmarkKey) as? [Data] ?? []
}

func hasSavedFolderAccess() -> Bool {
    // Showing Settings only needs to know if the user already made a choice.
    // Resolve the actual bookmark when opening a directory.
    !savedBookmarks.isEmpty
}

private func remember(_ bookmark: Data, replacing previous: Data? = nil) {
    var bookmarks = savedBookmarks
    if let previous, let index = bookmarks.firstIndex(of: previous) {
        bookmarks[index] = bookmark
    } else if !bookmarks.contains(bookmark) {
        bookmarks.append(bookmark)
    }
    UserDefaults.standard.set(bookmarks, forKey: bookmarkKey)
}

private enum FolderAccessError: LocalizedError {
    case notDirectory, outsideSelection

    var errorDescription: String? {
        switch self {
        case .notDirectory: return L10n.text("folder.notDirectory")
        case .outsideSelection: return L10n.text("folder.outsideSelection")
        }
    }
}

func authorizedDirectory(_ directory: URL, within root: URL) throws -> URL {
    guard directory.isFileURL, root.isFileURL else { throw FolderAccessError.notDirectory }
    let target = directory.resolvingSymlinksInPath()
    let parent = root.resolvingSymlinksInPath()
    guard try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
          try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
        throw FolderAccessError.notDirectory
    }
    var relationship = FileManager.URLRelationship.other
    try FileManager.default.getRelationship(&relationship, ofDirectoryAt: parent, toItemAt: target)
    guard relationship == .same || relationship == .contains else { throw FolderAccessError.outsideSelection }
    return relationship == .same ? root : target
}

private func showFolderError(_ message: String, _ detail: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = detail
    alert.addButton(withTitle: L10n.text("action.ok"))
    alert.runModal()
}

func authorizeFolderForReuse() -> URL? {
    guard let home = FolderRequest.userHome else { return nil }
    let panel = NSOpenPanel()
    panel.title = L10n.text("folder.authorize.title")
    panel.message = L10n.text("folder.authorize.message")
    panel.prompt = L10n.text("folder.authorize.confirm")
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = false
    panel.directoryURL = home

    while panel.runModal() == .OK, let folder = panel.url {
        defer { folder.stopAccessingSecurityScopedResource() }
        guard folder.standardizedFileURL.pathComponents.starts(with: home.standardizedFileURL.pathComponents) else {
            showFolderError(L10n.text("folder.permission.unavailable"), L10n.text("folder.authorize.insideHome"))
            continue
        }
        do {
            remember(try folder.bookmarkData(options: readOnlyBookmark))
            return folder
        } catch {
            showFolderError(L10n.text("folder.authorize.failed"), error.localizedDescription)
            return nil
        }
    }
    return nil
}

func openFolder(_ directory: URL, with application: MenuApplication, completion: @escaping () -> Void) {
    guard let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: application.bundleID) else {
        showFolderError(L10n.text("folder.appMissing", application.displayName), L10n.text("folder.appMissing.detail", L10n.brand))
        completion()
        return
    }

    func open(_ target: URL, holding root: URL) {
        let isTerminal = application.bundleID == TerminalFolderService.bundleID
        let configuration = NSWorkspace.OpenConfiguration()
        if isTerminal { configuration.promptsUserIfNeeded = false }
        NSWorkspace.shared.open([target], withApplicationAt: applicationURL, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                defer {
                    root.stopAccessingSecurityScopedResource()
                    completion()
                }
                guard let error = error as NSError? else { return }
                if isTerminal && TerminalFolderService.open(target) { return }
                var causes = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] ?? []
                if causes.isEmpty, let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                    causes.append(underlying)
                }
                let detail = ([error] + causes).map {
                    "\($0.localizedDescription) (\($0.domain) \($0.code))"
                }.joined(separator: "\n")
                showFolderError(L10n.text("folder.openFailed", application.displayName),
                                isTerminal ? L10n.text("folder.terminalFailed.detail", detail) : detail)
            }
        }
    }

    for bookmark in savedBookmarks {
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
              root.startAccessingSecurityScopedResource() else { continue }
        guard let target = try? authorizedDirectory(directory, within: root) else {
            root.stopAccessingSecurityScopedResource()
            continue
        }
        if stale, let refreshed = try? root.bookmarkData(options: readOnlyBookmark) {
            remember(refreshed, replacing: bookmark)
        }
        open(target, holding: root)
        return
    }

    let panel = NSOpenPanel()
    panel.title = L10n.text("folder.permission.title", application.displayName)
    panel.message = L10n.text("folder.permission.message", L10n.brand, directory.path)
    panel.prompt = L10n.text("folder.permission.confirm")
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = false
    panel.directoryURL = directory

    while panel.runModal() == .OK, let root = panel.url {
        // The open panel starts access to this URL on the app's behalf.
        let target: URL
        do {
            target = try authorizedDirectory(directory, within: root)
        } catch {
            root.stopAccessingSecurityScopedResource()
            showFolderError(L10n.text("folder.permission.unavailable"), error.localizedDescription)
            continue
        }
        do {
            remember(try root.bookmarkData(options: readOnlyBookmark))
        } catch {
            showFolderError(L10n.text("folder.permission.temporary"), L10n.text("folder.permission.notSaved", error.localizedDescription))
        }
        open(target, holding: root)
        return
    }
    completion()
}
