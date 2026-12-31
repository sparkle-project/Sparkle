//
//  AppcastChanges.swift
//  generate_appcast
//
//  Created on 12/31/26.
//  Copyright © 2026 Sparkle Project. All rights reserved.
//

import Foundation

enum ChangedFileKind: String {
    case archive
    case delta
    case releaseNotes
    case mlDsaSignature
}

struct ChangedFile {
    let url: URL
    let kind: ChangedFileKind
    let version: String?
    let fromVersion: String?
    let destinationURL: URL?
}

final class AppcastChanges {
    private let lock = NSLock()

    private(set) var addedFiles: [ChangedFile] = []
    private(set) var updatedFiles: [ChangedFile] = []
    private(set) var removedFiles: [ChangedFile] = []

    var addedItems: [String] = []
    var updatedItems: [String] = []
    var removedItems: [String] = []
    var appcastChanged = false

    func recordAddedFile(_ file: ChangedFile) {
        lock.lock()
        addedFiles.append(file)
        lock.unlock()
    }

    func recordUpdatedFile(_ file: ChangedFile) {
        lock.lock()
        updatedFiles.append(file)
        lock.unlock()
    }

    func recordRemovedFile(_ file: ChangedFile) {
        lock.lock()
        // A file that was added and removed in the same run (e.g. a newly created delta that is ignored) did not exist before,
        // so it is no longer reported as added rather than being reported as removed
        if let addedIndex = addedFiles.firstIndex(where: { $0.url == file.url }) {
            addedFiles.remove(at: addedIndex)
        } else {
            removedFiles.append(file)
        }
        lock.unlock()
    }
}

func reportPath(_ url: URL, relativeTo directoryURL: URL) -> String {
    // Resolve symlinks in the parent directory only because resolvingSymlinksInPath() leaves the path untouched
    // if the file no longer exists, which is the case for removed and moved files
    let path = url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
    let directoryPath = directoryURL.resolvingSymlinksInPath().path
    let directoryPrefix = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
    // Report paths relative to the archives directory when possible, otherwise report absolute paths
    return path.hasPrefix(directoryPrefix) ? String(path.dropFirst(directoryPrefix.count)) : path
}

extension ChangedFile {
    func jsonObject(relativeTo directoryURL: URL) -> [String: Any] {
        var object: [String: Any] = [
            "path": reportPath(url, relativeTo: directoryURL),
            "kind": kind.rawValue,
        ]
        if let version {
            object["version"] = version
        }
        if let fromVersion {
            object["fromVersion"] = fromVersion
        }
        if let destinationURL {
            object["destination"] = reportPath(destinationURL, relativeTo: directoryURL)
        }
        return object
    }
}

extension AppcastChanges {
    func jsonObject(appcastURL: URL, relativeTo directoryURL: URL) -> [String: Any] {
        let filesObject = { (files: [ChangedFile]) in files.map { $0.jsonObject(relativeTo: directoryURL) } }
        return [
            "path": reportPath(appcastURL, relativeTo: directoryURL),
            "changed": appcastChanged,
            "items": [
                "added": addedItems,
                "updated": updatedItems,
                "removed": removedItems,
            ],
            "files": [
                "added": filesObject(addedFiles),
                "updated": filesObject(updatedFiles),
                "removed": filesObject(removedFiles),
            ],
        ]
    }
}
