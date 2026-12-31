//
//  Created by Kornel on 23/12/2016.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

import Foundation

func makeError(code: SUError, _ description: String) -> NSError {
    return NSError(domain: SUSparkleErrorDomain, code: Int(OSStatus(code.rawValue)), userInfo: [
        NSLocalizedDescriptionKey: description,
        ])
}

typealias UpdateVersion = String
typealias FeedName = String

struct Appcast {
    let inferredAppName: String
    let versionsInFeed: [UpdateVersion]
    let ignoredVersionsToInsert: Set<UpdateVersion>
    let archives: [UpdateVersion: ArchiveItem]
    let deltaPathsUsed: Set<String>
    let deltaFromVersionsUsed: Set<UpdateVersion>
    let changes: AppcastChanges
}

func makeAppcasts(archivesSourceDir: URL, outputPathURL: URL?, cacheDirectory cacheDir: URL, keys: PrivateKeys, versions: Set<String>?, maxVersionsPerBranchInFeed: Int, newChannel: String?, newMinimumUpdateVersion: String?, majorVersion: String?, maximumDeltas: Int, deltaCompressionModeDescription: String, deltaCompressionLevel: UInt8, disableNestedCodeCheck: Bool, downloadURLPrefix: URL?, releaseNotesURLPrefix: URL?, inlineSignatures: Bool, verbose: Bool) throws -> [FeedName: Appcast] {
    let standardComparator = SUStandardVersionComparator()
    let descendingVersionComparator: (String, String) -> Bool = {
        return standardComparator.compareVersion($0, toVersion: $1) == .orderedDescending
    }
    
    let allUpdates = (try unarchiveUpdates(archivesSourceDir: archivesSourceDir, archivesDestDir: cacheDir, disableNestedCodeCheck: disableNestedCodeCheck, verbose: verbose))
        .sorted(by: { descendingVersionComparator($0.version, $1.version) })

    if allUpdates.count == 0 {
        throw makeError(code: .noUpdateError, "No usable archives found in \(archivesSourceDir.path)")
    }
    
    // Apply download and release notes prefixes
    for update in allUpdates {
        update.downloadUrlPrefix = downloadURLPrefix
        update.releaseNotesURLPrefix = releaseNotesURLPrefix
    }

    // Group updates by appcast feed
    var updatesByAppcast: [FeedName: [ArchiveItem]] = [:]
    for update in allUpdates {
        let appcastFile: String
        if let lastComponent = update.feedURL?.lastPathComponent, !lastComponent.isEmpty {
            appcastFile = lastComponent
        } else {
            appcastFile = "appcast.xml"
        }
        
        updatesByAppcast[appcastFile, default: []].append(update)
    }
    
    // If a (single) output filename was specified on the command-line, but more than one
    // appcast file was found in the archives, then it's an error.
    if let outputPathURL = outputPathURL, updatesByAppcast.count > 1 {
        throw makeError(code: .appcastError, "Cannot write to \(outputPathURL.path): multiple appcasts found")
    }
    
    let group = DispatchGroup()
    var updateArchivesToSign: [ArchiveItem] = []
    
    var appcastByFeed: [FeedName: Appcast] = [:]
    for (feed, updates) in updatesByAppcast {
        let changes = AppcastChanges()
        var archivesTable: [UpdateVersion: ArchiveItem] = [:]
        for update in updates {
            archivesTable[update.version] = update
        }
        
        let feedURL = outputPathURL ?? archivesSourceDir.appendingPathComponent(feed)
        
        // Find all the update versions & branches from our existing feed (if available)
        let feedUpdateBranches: [UpdateVersion: UpdateBranch]
        let feedSignatures: [UpdateVersion: FeedItemSignatures]
        if let reachable = try? feedURL.checkResourceIsReachable(), reachable {
            (feedUpdateBranches, feedSignatures) = try readAppcast(archives: archivesTable, appcastURL: feedURL)
        } else {
            feedUpdateBranches = [:]
            feedSignatures = [:]
        }
        
        // Find which versions are new and old but aren't in the feed and that we should ignore/skip
        var ignoredVersionsToInsert: Set<UpdateVersion> = Set()
        var ignoredOldVersions: Set<UpdateVersion> = Set()
        if let versions = versions {
            // Note for this path we may be adding old updates to ignoredVersionsToInsert too.
            // It is difficult to differentiate between old and potential new updates that aren't in the feed
            // As a consequence, some old updates may not be pruned with this option.
            for update in updates {
                if feedUpdateBranches[update.version] == nil && !versions.contains(update.version) {
                    ignoredVersionsToInsert.insert(update.version)
                }
            }
        } else {
            // If the user doesn't specify which versions to generate updates for,
            // then by default we ignore generating updates that are less than the latest update in the existing feed
            // The reason why we need to do this is because new branch-specific flags the user can specify like the channel
            // or the major version will be applied to new unknown updates. We can only absolutely be sure to apply this to
            // updates that are greater in version than the top of the current feed, or if the user uses --versions.
            for latestUpdateCandidate in updates {
                if feedUpdateBranches[latestUpdateCandidate.version] != nil {
                    // Found the latest update in the feed
                    let latestUpdateVersionInFeed = latestUpdateCandidate.version
                    
                    // Filter out any new potential updates that are less than our latest update in our existing feed
                    for update in updates {
                        if feedUpdateBranches[update.version] == nil && descendingVersionComparator(latestUpdateVersionInFeed, update.version) {
                            ignoredOldVersions.insert(update.version)
                        }
                    }
                    break
                }
            }
        }
        
        // Find new update versions and their branches
        var newUpdateBranches: [UpdateVersion: UpdateBranch] = [:]
        do {
            for update in updates {
                if !ignoredOldVersions.contains(update.version) && !ignoredVersionsToInsert.contains(update.version) && feedUpdateBranches[update.version] == nil {
                    newUpdateBranches[update.version] = UpdateBranch(minimumUpdateVersion: newMinimumUpdateVersion, minimumSystemVersion: update.minimumSystemVersion, maximumSystemVersion: nil, minimumAutoupdateVersion: majorVersion, hardwareRequirements: update.hardwareRequirements, channel: newChannel)
                }
            }
        }
        
        // Compute latest versions per distinct branch we need to keep
        // Also compute the batch of recent versions we should preserve/add in the feed
        let versionsPreservedInFeed: [UpdateVersion]
        var latestVersionPerBranch: Set<UpdateVersion> = []
        do {
            // Group update versions by branch
            var updatesGroupedByBranch: [UpdateBranch: [UpdateVersion]] = [:]

            for (version, branch) in feedUpdateBranches {
                updatesGroupedByBranch[branch, default: []].append(version)
            }
            for (version, branch) in newUpdateBranches {
                updatesGroupedByBranch[branch, default: []].append(version)
            }
            
            // Grab latest batch of versions per branch
            for (branch, versions) in updatesGroupedByBranch {
                updatesGroupedByBranch[branch] = Array(versions.sorted(by: descendingVersionComparator).prefix(maxVersionsPerBranchInFeed))
            }
            
            // Remove extraneous versions for branches that have converged,
            // as long as the user doesn't opt into keeping all versions in the feed
            if maxVersionsPerBranchInFeed < Int.max {
                for (branch, versions) in updatesGroupedByBranch {
                    guard branch.channel != nil else {
                        continue
                    }
                    
                    let defaultChannelBranch = UpdateBranch(minimumUpdateVersion: branch.minimumUpdateVersion, minimumSystemVersion: branch.minimumSystemVersion, maximumSystemVersion: branch.maximumSystemVersion, minimumAutoupdateVersion: branch.minimumAutoupdateVersion, hardwareRequirements: branch.hardwareRequirements, channel: nil)
                    
                    guard let defaultChannelVersions = updatesGroupedByBranch[defaultChannelBranch] else {
                        continue
                    }
                    
                    if descendingVersionComparator(defaultChannelVersions[0], versions[0]) {
                        updatesGroupedByBranch[branch] = [versions[0]]
                    }
                }
            }
            
            // Grab latest versions per branch
            var latestBatchOfVersionsPerBranch: Set<UpdateVersion> = []
            for (_, versions) in updatesGroupedByBranch {
                latestBatchOfVersionsPerBranch.formUnion(versions)
                latestVersionPerBranch.insert(versions[0])
            }
            
            versionsPreservedInFeed = Array(latestBatchOfVersionsPerBranch).sorted(by: descendingVersionComparator)
        }

        // Update signatures for the latest updates we keep in the feed
        for version in versionsPreservedInFeed {
            guard let update = archivesTable[version] else {
                continue
            }
            
            updateArchivesToSign.append(update)
            
            group.enter()
            DispatchQueue.global().async {
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
                if let privateDSAKey = keys.privateDSAKey {
                    do {
                        update.dsaSignature = try dsaSignature(path: update.archivePath, privateDSAKey: privateDSAKey)
                    } catch {
                        fputs("\(update) \(error)\n", stderr)
                    }
                } else if update.supportsDSA {
                    fputs("Note: did not sign with legacy DSA \(update.archivePath.path) because private DSA key file was not specified\n", stderr)
                }
#endif
                if update.publicEdKey != nil || update.publicMLDSAKey != nil {
                    if keys.privateEdKey != nil {
                        do {
                            // If a new update doesn't use EdDSA, an older one might for migration purposes
                            // So if we have access to EdDSA keys, use them just in case
                            let signatures = try updateSignatures(archivePath: update.archivePath, publicEdKey: update.publicEdKey ?? keys.publicEdKey, publicMLDSAKey: update.publicMLDSAKey, feedSignatures: feedSignatures[update.version]?.update, keys: keys, inlineSignatures: inlineSignatures)
                            update.edSignature = signatures.edSignature
                            update.mlDsaSignature = signatures.mlDsaSignature
                            update.sha512Digest = signatures.sha512Digest
                            
                            if signatures.edSignature == nil {
                                fputs("Warning: SUPublicEDKey in the app \(update.archivePath.path) does not match the EdDSA key used for signing. Run generate_keys and update Info.plist to match, or use --account if the app uses keys from another Keychain account.\n", stderr)
                            }
                            
                            if update.publicMLDSAKey != nil && signatures.mlDsaSignature == nil {
                                if keys.mlDsaKeyPair == nil {
                                    let errorDescription = "Could not sign \(update.archivePath.path) due to lack of private ML-DSA key"
                                    update.signingError = makeError(code: .insufficientSigningError, errorDescription)
                                    fputs("Error: \(errorDescription)\n", stderr)
                                } else {
                                    fputs("Warning: \(SUPublicMLDSAKeyKey) in the app \(update.archivePath.path) does not match the ML-DSA key used for signing. Run generate_keys and update Info.plist to match, or use --account if the app uses keys from another Keychain account.\n", stderr)
                                }
                            }
                        } catch {
                            update.signingError = error
                            fputs("\(update) \(error)\n", stderr)
                        }
                    } else {
                        let error = makeError(code: .insufficientSigningError, "Could not sign \(update.archivePath.path) due to lack of private signing keys")
                        
                        update.signingError = error
                        fputs("Error: could not sign \(update.archivePath.path) due to lack of private signing keys\n", stderr)
                    }
                }

                group.leave()
            }
        }
        
        // Generate delta updates from the latest updates we keep
        // Keep track of which delta archives we need referenced in the appcast still
        var deltaPathsUsed: Set<String> = []
        var deltaFromVersionsUsed: Set<UpdateVersion> = []
        for version in versionsPreservedInFeed {
            guard let latestItem = archivesTable[version] else {
                continue
            }
            
            // We only generate deltas for the latest version per branch,
            // but we still wanted to record the used delta updates for a batch of recent updates
            // This is to support rollback in case the top newly generated update isn't exactly what the user wants
            let generatingDeltas = latestVersionPerBranch.contains(version)
            let itemDeltasLock = NSLock()
            var numDeltas = 0
            let appBaseName = latestItem.appPath.deletingPathExtension().lastPathComponent
            for item in updates {
                if numDeltas >= maximumDeltas {
                    break
                }

                // No downgrades
                if .orderedAscending != standardComparator.compareVersion(item.version, toVersion: latestItem.version) {
                    continue
                }
                
                // Old version will not be able to verify the new version
                if !item.supportsDSA && item.publicEdKey == nil && item.publicMLDSAKey == nil {
                    continue
                }
                
                // No need to generate delta updates that don't match minimumUpdateVersion
                if let latestUpdateBranch = feedUpdateBranches[latestItem.version] ?? newUpdateBranches[latestItem.version],
                   let latestMinimumUpdateVersion = latestUpdateBranch.minimumUpdateVersion,
                   standardComparator.compareVersion(item.version, toVersion: latestMinimumUpdateVersion) == .orderedAscending {
                    continue
                }

                let deltaBaseName = appBaseName + latestItem.version + "-" + item.version
                let deltaPath = archivesSourceDir.appendingPathComponent(deltaBaseName).appendingPathExtension("delta")
                
                deltaPathsUsed.insert(deltaPath.path)
                deltaFromVersionsUsed.insert(item.version)
                
                numDeltas += 1
                
                let feedDeltaSignatures = feedSignatures[latestItem.version]?.deltas[item.version]
                
                if !generatingDeltas {
                    // We don't generate deltas for older updates, and we otherwise leave their existing entries in the feed as is.
                    // However, their ML-DSA signatures may need to be converted if the developer switched between using
                    // detached and inline signatures. Only do this for deltas that are still listed in the feed.
                    if let feedDeltaSignatures, let publicMLDSAKey = item.publicMLDSAKey, FileManager.default.fileExists(atPath: deltaPath.path) {
                        let olderDelta = DeltaUpdate(fromVersion: item.version, archivePath: deltaPath, sparkleExecutableFileSize: item.sparkleExecutableFileSize, sparkleLocales: item.sparkleLocales)
                        latestItem.olderDeltas.append(olderDelta)
                        
                        group.enter()
                        DispatchQueue.global().async {
                            do {
                                let signatures = try updateSignatures(archivePath: deltaPath, publicEdKey: nil, publicMLDSAKey: publicMLDSAKey, feedSignatures: feedDeltaSignatures, keys: keys, inlineSignatures: inlineSignatures)
                                olderDelta.mlDsaSignature = signatures.mlDsaSignature
                                olderDelta.sha512Digest = signatures.sha512Digest
                            } catch {
                                fputs("\(olderDelta.archivePath.lastPathComponent) \(error)\n", stderr)
                            }
                            group.leave()
                        }
                    }
                    continue
                }
                
                // Deltas are verified by the old app, so our signing keys need to match the public keys in the old app,
                // which may not be the case if keys have been rotated since then.
                // The old app needs a valid EdDSA (or legacy DSA) signature if it has an EdDSA (or DSA) public key, and also a valid ML-DSA signature if it has an ML-DSA public key.
                // If we can't provide these, there is no point in generating a new delta that the old app will reject.
                let requiresDSASignature = (item.publicEdKey != nil || item.supportsDSA)
                let canSignDelta: Bool
                do {
                    let edKeyMatches = (item.publicEdKey != nil && item.publicEdKey == keys.publicEdKey)
                    let canSignWithLegacyDSA = (item.supportsDSA && keys.privateDSAKey != nil)
                    let mlDsaKeyMatches = (item.publicMLDSAKey == nil || item.publicMLDSAKey == keys.mlDsaKeyPair?.publicKey)
                    canSignDelta = (!requiresDSASignature || edKeyMatches || canSignWithLegacyDSA) && mlDsaKeyMatches
                }

                var delta: DeltaUpdate
                let ignoreMarkerPath = cacheDir.appendingPathComponent(deltaPath.lastPathComponent).appendingPathExtension(".ignore")
                let fm = FileManager.default
                if fm.fileExists(atPath: ignoreMarkerPath.path) {
                    continue
                }
                if !fm.fileExists(atPath: deltaPath.path) {
                    guard canSignDelta else {
                        fputs("Skipping delta \(deltaPath.lastPathComponent) because the keys used for signing do not match the public keys in \(item.archivePath.lastPathComponent)\n", stderr)
                        continue
                    }
                    
                    // Test if old and new app have the same code signing signature. If not, omit a warning.
                    // This is a good time to do this check because our delta handling code sets a marker
                    // to avoid this path each time generate_appcast is called.
                    let oldAppCodeSigned = SUCodeSigningVerifier.bundle(atURLIsCodeSigned: item.appPath)
                    let newAppCodeSigned = SUCodeSigningVerifier.bundle(atURLIsCodeSigned: latestItem.appPath)
                    
                    if oldAppCodeSigned != newAppCodeSigned && !newAppCodeSigned {
                        fputs("Warning: New app is not code signed but older version (\(item)) is: \(latestItem)\n", stderr)
                    } else if oldAppCodeSigned && newAppCodeSigned {
                        do {
                            try SUCodeSigningVerifier.codeSignatureIsValid(atBundleURL: latestItem.appPath, andMatchesSignatureAtBundleURL: item.appPath)
                        } catch {
                            fputs("Warning: found mismatch code signing identity between \(item) and \(latestItem)\n", stderr)
                        }
                    }
                        
                    do {
                        // Decide the most appropriate delta version
                        let deltaVersion: SUBinaryDeltaMajorVersion
                        if let frameworkVersion = item.frameworkVersion {
                            switch standardComparator.compareVersion(frameworkVersion, toVersion: "2041") {
                            case .orderedSame:
                                fallthrough
                            case .orderedDescending:
                                deltaVersion = .version4
                            case .orderedAscending:
                                switch standardComparator.compareVersion(frameworkVersion, toVersion: "2010") {
                                case .orderedSame:
                                    fallthrough
                                case .orderedDescending:
                                    deltaVersion = .version3
                                case .orderedAscending:
                                    deltaVersion = .version2
                                }
                            }
                        } else {
                            deltaVersion = SUBinaryDeltaMajorVersionDefault
                            fputs("Warning: Sparkle.framework version for \(item.appPath.lastPathComponent) (\(item.shortVersion) (\(item.version))) was not found. Falling back to generating delta using default delta version..\n", stderr)
                        }
                        
                        let requestedDeltaCompressionMode = deltaCompressionModeFromDescription(deltaCompressionModeDescription, nil)
                        
                        // Version 2 formats only support bzip2, none, and default options
                        let deltaCompressionMode: SPUDeltaCompressionMode
                        if deltaVersion == .version2 {
                            switch requestedDeltaCompressionMode {
                            case .LZFSE:
                                fallthrough
                            case .LZ4:
                                fallthrough
                            case .LZMA:
                                fallthrough
                            case .ZLIB:
                                deltaCompressionMode = .bzip2
                                fputs("Warning: Delta compression mode '\(deltaCompressionModeDescription)' was requested but using default compression instead because version 2 delta file from version \(item.version) needs to be generated..\n", stderr)
                            case SPUDeltaCompressionModeDefault:
                                fallthrough
                            case .none:
                                fallthrough
                            case .bzip2:
                                deltaCompressionMode = requestedDeltaCompressionMode
                            @unknown default:
                                // This shouldn't happen
                                fputs("Warning: failed to parse delta compression mode \(deltaCompressionModeDescription). There is a logic bug in generate_appcast.\n", stderr)
                                deltaCompressionMode = SPUDeltaCompressionModeDefault
                            }
                        } else {
                            deltaCompressionMode = requestedDeltaCompressionMode
                        }
                        
                        delta = try DeltaUpdate.create(from: item, to: latestItem, deltaVersion: deltaVersion, deltaCompressionMode: deltaCompressionMode, deltaCompressionLevel: deltaCompressionLevel, archivePath: deltaPath)
                        changes.recordAddedFile(ChangedFile(url: deltaPath, kind: .delta, version: latestItem.version, fromVersion: item.version, destinationURL: nil))
                    } catch {
                        fputs("Could not create delta update \(deltaPath.path) \(error)\n", stderr)
                        continue
                    }
                } else {
                    delta = DeltaUpdate(fromVersion: item.version, archivePath: deltaPath, sparkleExecutableFileSize: item.sparkleExecutableFileSize, sparkleLocales: item.sparkleLocales)
                }

                // Require delta to be a bit smaller
                if delta.fileSize / 7 > latestItem.fileSize / 8 {
                    markDeltaAsIgnored(delta: delta, version: latestItem.version, markerPath: ignoreMarkerPath, changes: changes)
                    continue
                }
                
                itemDeltasLock.lock()
                latestItem.deltas.append(delta)
                itemDeltasLock.unlock()

                group.enter()
                DispatchQueue.global().async {
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
                    if item.supportsDSA, let privateDSAKey = keys.privateDSAKey {
                        do {
                            delta.dsaSignature = try dsaSignature(path: deltaPath, privateDSAKey: privateDSAKey)
                        } catch {
                            fputs("\(delta.archivePath.lastPathComponent) \(error)\n", stderr)
                        }
                    }
#endif
                    do {
                        let signatures = try updateSignatures(archivePath: deltaPath, publicEdKey: item.publicEdKey, publicMLDSAKey: item.publicMLDSAKey, feedSignatures: feedDeltaSignatures, keys: keys, inlineSignatures: inlineSignatures)
                        delta.edSignature = signatures.edSignature
                        delta.mlDsaSignature = signatures.mlDsaSignature
                        delta.sha512Digest = signatures.sha512Digest
                    } catch {
                        fputs("\(delta.archivePath.lastPathComponent) \(error)\n", stderr)
                    }
                    do {
                        var hasAnyDSASignature = (delta.edSignature != nil)
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
                        hasAnyDSASignature = hasAnyDSASignature || (delta.dsaSignature != nil)
#endif
                        let missingMLDSASignature = (item.publicMLDSAKey != nil && delta.mlDsaSignature == nil)
                        if (requiresDSASignature && !hasAnyDSASignature) || missingMLDSASignature {
                            // If our keys match the old app, signing failed unexpectedly, so don't try this delta again in later runs.
                            // Otherwise only leave the delta out of this run, because it may be signed later using the right keys.
                            if canSignDelta {
                                markDeltaAsIgnored(delta: delta, version: latestItem.version, markerPath: ignoreMarkerPath, changes: changes)
                                fputs("Delta \(delta.archivePath.path) ignored, because it could not be signed\n", stderr)
                            } else {
                                fputs("Skipping delta \(delta.archivePath.lastPathComponent) because the keys used for signing do not match the public keys in \(item.archivePath.lastPathComponent)\n", stderr)
                            }
                            
                            itemDeltasLock.lock()
                            latestItem.deltas.removeAll { $0 === delta }
                            itemDeltasLock.unlock()
                        }
                    }
                    group.leave()
                }
            }
        }
        
        let inferredAppName = updates[0].appPath.deletingPathExtension().lastPathComponent
        let appcast = Appcast(inferredAppName: inferredAppName, versionsInFeed: versionsPreservedInFeed, ignoredVersionsToInsert: ignoredVersionsToInsert, archives: archivesTable, deltaPathsUsed: deltaPathsUsed, deltaFromVersionsUsed: deltaFromVersionsUsed, changes: changes)
        appcastByFeed[feed] = appcast
    }
    
    group.wait()
    
    // Check for fatal signing errors
    for update in updateArchivesToSign {
        if let signingError = update.signingError {
            throw signingError
        }
    }

    return appcastByFeed
}

private func moveMLDSASignatureFile(archivePath: URL, oldFilesDirectory: URL, fileManager: FileManager, suFileManager: SUFileManager) -> Bool {
    let signatureFileURL = mlDsaSignatureFileURL(archivePath: archivePath)
    guard fileManager.fileExists(atPath: signatureFileURL.path) else {
        return false
    }
    
    do {
        try suFileManager.updateModificationAndAccessTimeOfItem(at: signatureFileURL)
    } catch {
        fputs("Warning: failed to update modification time for \(signatureFileURL.path): \(error)\n", stderr)
    }
    
    do {
        let destinationURL = oldFilesDirectory.appendingPathComponent(signatureFileURL.lastPathComponent)
        let _ = try? fileManager.removeItem(at: destinationURL)
        try fileManager.moveItem(at: signatureFileURL, to: destinationURL)
        return true
    } catch {
        fputs("Warning: failed to move \(signatureFileURL.lastPathComponent) to \(oldFilesDirectory.lastPathComponent): \(error)\n", stderr)
        return false
    }
}

func moveOldUpdatesFromAppcasts(archivesSourceDir: URL, oldFilesDirectory: URL, cacheDirectory: URL, appcasts: [Appcast], autoPruneUpdates: Bool) -> (movedFiles: [ChangedFile], prunedFiles: [URL]) {
    let fileManager = FileManager.default
    let suFileManager = SUFileManager()
    
    // Create old files updates directory if needed
    var createdOldFilesDirectory = false
    let makeOldFilesDirectory: () -> Bool = {
        guard !createdOldFilesDirectory else {
            return true
        }
        
        if fileManager.fileExists(atPath: oldFilesDirectory.path) {
            createdOldFilesDirectory = true
            return true
        }
        
        do {
            try fileManager.createDirectory(at: oldFilesDirectory, withIntermediateDirectories: false)
            
            createdOldFilesDirectory = true
            
            return true
        } catch {
            fputs("Warning: failed to create \(oldFilesDirectory.lastPathComponent) in \(archivesSourceDir.lastPathComponent): \(error)\n", stderr)
            return false
        }
    }
    
    var movedFiles: [ChangedFile] = []
    
    let recordMovedSignatureFile = { (archivePath: URL, version: String?) in
        let signatureFileURL = mlDsaSignatureFileURL(archivePath: archivePath)
        movedFiles.append(ChangedFile(url: signatureFileURL, kind: .mlDsaSignature, version: version, fromVersion: nil, destinationURL: oldFilesDirectory.appendingPathComponent(signatureFileURL.lastPathComponent)))
    }
    
    // Move aside all old unused update items
    for appcast in appcasts {
        let versionsInFeedSet = Set(appcast.versionsInFeed)
        for (version, update) in appcast.archives {
            guard !versionsInFeedSet.contains(version) && !appcast.deltaFromVersionsUsed.contains(version) && !appcast.ignoredVersionsToInsert.contains(version) else {
                continue
            }
            
            let archivePath = update.archivePath
            
            guard makeOldFilesDirectory() else {
                return (movedFiles, [])
            }
            
            do {
                try suFileManager.updateModificationAndAccessTimeOfItem(at: archivePath)
            } catch {
                fputs("Warning: failed to update modification time for \(archivePath.path): \(error)\n", stderr)
            }
            
            do {
                let archiveDestinationURL = oldFilesDirectory.appendingPathComponent(archivePath.lastPathComponent)
                try fileManager.moveItem(at: archivePath, to: archiveDestinationURL)
                
                movedFiles.append(ChangedFile(url: archivePath, kind: .archive, version: version, fromVersion: nil, destinationURL: archiveDestinationURL))
                
                if moveMLDSASignatureFile(archivePath: archivePath, oldFilesDirectory: oldFilesDirectory, fileManager: fileManager, suFileManager: suFileManager) {
                    recordMovedSignatureFile(archivePath, version)
                }
                
                // Remove cache for the update
                let appCachePath = update.appPath.deletingLastPathComponent()
                let _ = try? fileManager.removeItem(at: appCachePath)
            } catch {
                fputs("Warning: failed to move \(archivePath.lastPathComponent) to \(oldFilesDirectory.lastPathComponent): \(error)\n", stderr)
            }
            
            let htmlReleaseNotesFile = archivePath.deletingPathExtension().appendingPathExtension("html")
            let plainTextReleaseNotesFile = archivePath.deletingPathExtension().appendingPathExtension("txt")
            let markdownReleaseNotesFile = archivePath.deletingPathExtension().appendingPathExtension("md")
            let markdownSecondaryReleaseNotesFile = archivePath.deletingPathExtension().appendingPathExtension("markdown")
            
            let releaseNotesFile: URL?
            if fileManager.fileExists(atPath: htmlReleaseNotesFile.path) {
                releaseNotesFile = htmlReleaseNotesFile
            } else if fileManager.fileExists(atPath: plainTextReleaseNotesFile.path) {
                releaseNotesFile = plainTextReleaseNotesFile
            } else if fileManager.fileExists(atPath: markdownReleaseNotesFile.path) {
                releaseNotesFile = markdownReleaseNotesFile
            } else if fileManager.fileExists(atPath: markdownSecondaryReleaseNotesFile.path) {
                releaseNotesFile = markdownSecondaryReleaseNotesFile
            } else {
                releaseNotesFile = nil
            }
            
            if let releaseNotesFile = releaseNotesFile {
                do {
                    try suFileManager.updateModificationAndAccessTimeOfItem(at: releaseNotesFile)
                } catch {
                    fputs("Warning: failed to update modification time for \(releaseNotesFile.path): \(error)\n", stderr)
                }
                
                do {
                    let releaseNotesDestinationURL = oldFilesDirectory.appendingPathComponent(releaseNotesFile.lastPathComponent)
                    try fileManager.moveItem(at: releaseNotesFile, to: releaseNotesDestinationURL)
                    
                    movedFiles.append(ChangedFile(url: releaseNotesFile, kind: .releaseNotes, version: version, fromVersion: nil, destinationURL: releaseNotesDestinationURL))
                } catch {
                    fputs("Warning: failed to move \(releaseNotesFile.lastPathComponent) to \(oldFilesDirectory.lastPathComponent): \(error)\n", stderr)
                }
            }
        }
    }
    
    // Move aside all unused delta items in the archives directory
    // We will be missing out on ignore markers in the cache for delta items because they're difficult to fetch
    // However they are zero-sized so they don't take much space anyway
    do {
        let directoryContents = try fileManager.contentsOfDirectory(atPath: archivesSourceDir.path)
        for filename in directoryContents {
            guard filename.hasSuffix(".delta") else {
                continue
            }
            
            let deltaURL = archivesSourceDir.appendingPathComponent(filename)
            do {
                var foundDeltaItemUsage = false
                for appcast in appcasts {
                    if appcast.deltaPathsUsed.contains(deltaURL.path) {
                        foundDeltaItemUsage = true
                        break
                    }
                }
                
                guard !foundDeltaItemUsage else {
                    continue
                }
            }
            
            guard makeOldFilesDirectory() else {
                return (movedFiles, [])
            }
            
            do {
                try suFileManager.updateModificationAndAccessTimeOfItem(at: deltaURL)
            } catch {
                fputs("Warning: Failed to update modification time for \(deltaURL.lastPathComponent): \(error)\n", stderr)
            }
            
            do {
                let deltaDestinationURL = oldFilesDirectory.appendingPathComponent(filename)
                try fileManager.moveItem(at: deltaURL, to: deltaDestinationURL)
                
                movedFiles.append(ChangedFile(url: deltaURL, kind: .delta, version: nil, fromVersion: nil, destinationURL: deltaDestinationURL))
                
                if moveMLDSASignatureFile(archivePath: deltaURL, oldFilesDirectory: oldFilesDirectory, fileManager: fileManager, suFileManager: suFileManager) {
                    recordMovedSignatureFile(deltaURL, nil)
                }
            } catch {
                fputs("Warning: failed to move \(deltaURL.lastPathComponent) to \(oldFilesDirectory.lastPathComponent): \(error)\n", stderr)
            }
        }
    } catch {
        fputs("Warning: failed to list contents of \(archivesSourceDir.lastPathComponent) during pruning: \(error)\n", stderr)
    }
    
    var prunedFiles: [URL] = []
    if autoPruneUpdates {
        // Garbage collect the old updates directory
        do {
            let directoryContents = try fileManager.contentsOfDirectory(atPath: oldFilesDirectory.path)
            
            // Delete files that have roughly not been touched for 14 days
            let prunedFileDeletionInterval: TimeInterval = 86400 * 14
            
            let currentDate = Date()
            for filename in directoryContents {
                guard !filename.hasPrefix(".") else {
                    continue
                }
                
                let fileURL = oldFilesDirectory.appendingPathComponent(filename)
                
                if let resourceValues = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]),
                   let lastModificationDate = resourceValues.contentModificationDate {
                    if currentDate.timeIntervalSince(lastModificationDate) >= prunedFileDeletionInterval {
                        do {
                            try fileManager.removeItem(at: fileURL)
                            prunedFiles.append(fileURL)
                        } catch {
                            fputs("Warning: failed to delete old update file \(oldFilesDirectory.lastPathComponent)/\(fileURL.lastPathComponent): \(error)\n", stderr)
                        }
                    }
                }
            }
        } catch {
            // Nothing to log for failing to fetch prunedDirectory
        }
    }
    
    return (movedFiles, prunedFiles)
}

func markDeltaAsIgnored(delta: DeltaUpdate, version: String, markerPath: URL, changes: AppcastChanges) {
    if (try? FileManager.default.removeItem(at: delta.archivePath)) != nil {
        changes.recordRemovedFile(ChangedFile(url: delta.archivePath, kind: .delta, version: version, fromVersion: delta.fromVersion, destinationURL: nil))
    }
    let signatureFileURL = mlDsaSignatureFileURL(archivePath: delta.archivePath)
    if (try? FileManager.default.removeItem(at: signatureFileURL)) != nil {
        changes.recordRemovedFile(ChangedFile(url: signatureFileURL, kind: .mlDsaSignature, version: version, fromVersion: delta.fromVersion, destinationURL: nil))
    }
    _ = try? Data.init().write(to: markerPath); // 0-sized file
}
