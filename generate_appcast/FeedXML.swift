//
//  Created by Kornel on 22/12/2016.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

import Foundation

func findElement(name: String, parent: XMLElement) -> XMLElement? {
    if let found = try? parent.nodes(forXPath: name) {
        if found.count > 0 {
            if let element = found[0] as? XMLElement {
                return element
            }
        }
    }
    return nil
}

func createElement(name: String, parent: XMLElement) -> XMLElement {
    let element = XMLElement(name: name)
    parent.addChild(element)
    return element
}

func findOrCreateElement(name: String, parent: XMLElement) -> XMLElement {
    if let element = findElement(name: name, parent: parent) {
        return element
    }
    return createElement(name: name, parent: parent)
}

func text(_ text: String) -> XMLNode {
    return XMLNode.text(withStringValue: text) as! XMLNode
}

func extractVersion(parent: XMLNode) -> String? {
    guard let itemElement = parent as? XMLElement else {
        return nil
    }
    
    // Look for version attribute in enclosure
    if let enclosure = findElement(name: "enclosure", parent: itemElement) {
        if let versionAttribute = enclosure.attribute(forName: SUAppcastAttributeVersion) {
            return versionAttribute.stringValue
        }
    }

    // Look for top level version element
    if let versionElement = findElement(name: SUAppcastElementVersion, parent: itemElement) {
        return versionElement.stringValue
    }

    return nil
}

func readAppcast(archives: [String: ArchiveItem], appcastURL: URL) throws -> (updateBranches: [String: UpdateBranch], feedSignatures: [String: FeedItemSignatures]) {
    let options: XMLNode.Options = [
        XMLNode.Options.nodeLoadExternalEntitiesNever,
        XMLNode.Options.nodePreserveCDATA,
        XMLNode.Options.nodePreserveWhitespace,
    ]
    let doc = try XMLDocument(contentsOf: appcastURL, options: options)
    
    let rootNodes = try doc.nodes(forXPath: "/rss")
    if rootNodes.count != 1 {
        throw makeError(code: .appcastError, "Weird XML? \(appcastURL.path)")
    }
    
    let root = rootNodes[0] as! XMLElement
    
    let channelNodes = try root.nodes(forXPath: "channel")
    if channelNodes.count == 0 {
        throw makeError(code: .appcastError, "Weird Feed? No channels: \(appcastURL.path)")
    }
    
    let channel = channelNodes[0] as! XMLElement
    
    guard let itemNodes = try? channel.nodes(forXPath: "item") else {
        return ([:], [:])
    }
    
    var updateBranches: [String: UpdateBranch] = [:]
    var feedSignatures: [String: FeedItemSignatures] = [:]
    for item in itemNodes {
        guard let item = item as? XMLElement else {
            continue
        }
        
        let version: String?
        if let versionElement = findElement(name: SUAppcastElementVersion, parent: item) {
            version = versionElement.stringValue
        } else if let enclosure = findElement(name: "enclosure", parent: item), let versionAttribute = enclosure.attribute(forName: SUAppcastAttributeVersion) {
            version = versionAttribute.stringValue
        } else {
            version = nil
        }
        
        guard let version = version else {
            continue
        }
        
        let minimumUpdateVersion: String?
        if let minUpdateVer = findElement(name: SUAppcastElementMinimumUpdateVersion, parent: item) {
            minimumUpdateVersion = minUpdateVer.stringValue
        } else {
            minimumUpdateVersion = nil
        }
        
        let minimumSystemVersion: String?
        if let minVer = findElement(name: SUAppcastElementMinimumSystemVersion, parent: item) {
            minimumSystemVersion = minVer.stringValue
        } else if let archive = archives[version] {
            minimumSystemVersion = archive.minimumSystemVersion
        } else {
            minimumSystemVersion = nil
        }
        
        let maximumSystemVersion: String?
        if let maxVer = findElement(name: SUAppcastElementMaximumSystemVersion, parent: item) {
            maximumSystemVersion = maxVer.stringValue
        } else {
            maximumSystemVersion = nil
        }
        
        let minimumAutoupdateVersion: String?
        if let minimumAutoupdateVersionElement = findElement(name: SUAppcastElementMinimumAutoupdateVersion, parent: item) {
            minimumAutoupdateVersion = minimumAutoupdateVersionElement.stringValue
        } else {
            minimumAutoupdateVersion = nil
        }
        
        let hardwareRequirements: String?
        if let hardwareRequirementsElement = findElement(name: SUAppcastElementHardwareRequirements, parent: item) {
            hardwareRequirements = hardwareRequirementsElement.stringValue
        } else {
            hardwareRequirements = nil
        }
        
        let sparkleChannel: String?
        if let sparkleChannelElement = findElement(name: SUAppcastElementChannel, parent: item) {
            sparkleChannel = sparkleChannelElement.stringValue
        } else {
            sparkleChannel = nil
        }
        
        let updateBranch = UpdateBranch(minimumUpdateVersion: minimumUpdateVersion, minimumSystemVersion: minimumSystemVersion, maximumSystemVersion: maximumSystemVersion, minimumAutoupdateVersion: minimumAutoupdateVersion, hardwareRequirements: hardwareRequirements, channel: sparkleChannel)
        
        updateBranches[version] = updateBranch
        
        let feedUpdateSignatures = findElement(name: "enclosure", parent: item).map { FeedSignatures(enclosure: $0) }
        let feedDeltaSignatures = deltaEnclosures(item: item).mapValues { FeedSignatures(enclosure: $0) }
        feedSignatures[version] = FeedItemSignatures(update: feedUpdateSignatures, deltas: feedDeltaSignatures)
    }
    
    return (updateBranches, feedSignatures)
}

private func deltaEnclosures(item: XMLElement) -> [String: XMLElement] {
    var enclosures: [String: XMLElement] = [:]
    guard let deltas = findElement(name: SUAppcastElementDeltas, parent: item) else {
        return enclosures
    }
    
    for enclosure in deltas.elements(forName: "enclosure") {
        if let fromVersion = enclosure.attribute(forName: SUAppcastAttributeDeltaFrom)?.stringValue {
            enclosures[fromVersion] = enclosure
        }
    }
    return enclosures
}

private func mlDsaAttributes(signature: String?, sha512Digest: String?, archivePath: URL, inlineSignatures: Bool, sparkleNS: String) -> [XMLNode] {
    guard let signature else {
        return []
    }
    
    if inlineSignatures {
        return [XMLNode.attribute(withName: SUAppcastAttributeMLDSASignature, uri: sparkleNS, stringValue: signature) as! XMLNode]
    } else {
        guard let sha512Digest else {
            return []
        }
        
        let signatureURL = percentEncodedPathComponent(mlDsaSignatureFileURL(archivePath: archivePath).lastPathComponent)
        return [
            XMLNode.attribute(withName: SUAppcastAttributeMLDSASignatureURL, uri: sparkleNS, stringValue: signatureURL) as! XMLNode,
            XMLNode.attribute(withName: SUAppcastAttributeSHA512Digest, uri: sparkleNS, stringValue: sha512Digest) as! XMLNode,
        ]
    }
}

private func signReleaseNotesIfNeeded(element releaseNotesElement: XMLElement, filePath unresolvedReleaseNotesPath: URL, signedReleaseNoteFiles: inout [String: (String, UInt, String)], requiresSignedAppcast: Bool, usesMLDSA: Bool, disableEmbeddedSignWarning: Bool, keys: PrivateKeys, version: String, changes: AppcastChanges) throws {
    guard let publicEdKey = keys.publicEdKey, let privateEdKey = keys.privateEdKey else {
        return
    }
    
    let existingEdSignatureAttribute = releaseNotesElement.attribute(forName: SUAppcastAttributeEDSignature)
    let existingDigestAttribute = releaseNotesElement.attribute(forName: SUAppcastAttributeSHA512Digest)
    guard requiresSignedAppcast || existingEdSignatureAttribute != nil || existingDigestAttribute != nil else {
        return
    }
    
    let resolvedReleaseNotesPath = unresolvedReleaseNotesPath.resolvingSymlinksInPath()
    
    let releaseNotesBase64Signature: String
    let releaseNotesLength: UInt
    let releaseNotesDigest: String
    if let (existingReleaseNotesBase64Signature, existingReleaseNotesLength, existingReleaseNotesDigest) = signedReleaseNoteFiles[resolvedReleaseNotesPath.path] {
        releaseNotesBase64Signature = existingReleaseNotesBase64Signature
        releaseNotesLength = existingReleaseNotesLength
        releaseNotesDigest = existingReleaseNotesDigest
    } else {
        var releaseNotesData = try Data(contentsOf: resolvedReleaseNotesPath)
        
        if !disableEmbeddedSignWarning {
            // Update release notes file (except for plain-text ones) to include warning about making
            // future modifications in the file
            let pathExtension = resolvedReleaseNotesPath.pathExtension
            if pathExtension == "html" || pathExtension == "md" || pathExtension == "markdown" {
                do {
                    if let updatedReleaseNotesData = updateHTMLCommentSigningWarningInReleaseNotes(data: releaseNotesData) {
                        try updatedReleaseNotesData.write(to: resolvedReleaseNotesPath, options: .atomic)
                        changes.recordUpdatedFile(ChangedFile(url: resolvedReleaseNotesPath, kind: .releaseNotes, version: version, fromVersion: nil, destinationURL: nil))
                        fputs("Updated \(resolvedReleaseNotesPath.lastPathComponent) to include signing warning for making further modifications.\n", stderr)
                        
                        releaseNotesData = updatedReleaseNotesData
                    }
                } catch {
                    // Fallback to using original release notes
                    fputs("Warning: failed to update release notes to include signing warning for making further modifications. Skipping updating \(resolvedReleaseNotesPath.path)\n", stderr)
                }
            }
        }
        
        releaseNotesBase64Signature = try edSignature(path: resolvedReleaseNotesPath, publicEdKey: publicEdKey, privateEdKey: privateEdKey)
        releaseNotesLength = UInt(releaseNotesData.count)
        releaseNotesDigest = sha512Digest(data: releaseNotesData)
        
        signedReleaseNoteFiles[resolvedReleaseNotesPath.path] = (releaseNotesBase64Signature, releaseNotesLength, releaseNotesDigest)
    }
    
    if let existingEdSignatureAttribute {
        existingEdSignatureAttribute.stringValue = releaseNotesBase64Signature
    } else {
        let signatureAttribute = XMLNode.attribute(withName: SUAppcastAttributeEDSignature, stringValue: releaseNotesBase64Signature) as! XMLNode
        releaseNotesElement.addAttribute(signatureAttribute)
    }
    
    if let existingDigestAttribute {
        existingDigestAttribute.stringValue = releaseNotesDigest
    } else if usesMLDSA {
        let digestAttribute = XMLNode.attribute(withName: SUAppcastAttributeSHA512Digest, stringValue: releaseNotesDigest) as! XMLNode
        releaseNotesElement.addAttribute(digestAttribute)
    }
    
    if let existingLengthAttribute = releaseNotesElement.attribute(forName: SUAppcastAttributeLength) {
        existingLengthAttribute.stringValue = "\(releaseNotesLength)"
    } else {
        let lengthAttribute = XMLNode.attribute(withName: SUAppcastAttributeLength, stringValue: "\(releaseNotesLength)") as! XMLNode
        releaseNotesElement.addAttribute(lengthAttribute)
    }
}

func writeAppcast(appcastDestPath: URL, keys: PrivateKeys, disableEmbeddedSignWarning: Bool, appcast: Appcast, fullReleaseNotesLink: String?, preferToEmbedReleaseNotes: Bool, link: String?, newChannel: String?, newMinimumUpdateVersion: String?, majorVersion: String?, ignoreSkippedUpgradesBelowVersion: String?, phasedRolloutInterval: Int?, criticalUpdateVersion: String?, informationalUpdateVersions: [String]?, inlineSignatures: Bool) throws {
    let appBaseName = appcast.inferredAppName

    let sparkleNS = "http://www.andymatuschak.org/xml-namespaces/sparkle"

    let outputOptions: XMLNode.Options = [.nodeCompactEmptyElement, .nodePrettyPrint]

    let appcastWasPreviouslySigned: Bool
    
    // This state is tracked to determine if we need to re-sign the appcast feed with a new signature
    // Due to the way ML-DSA hedged signing works, signing a file again may produce a different signature,
    // and this avoids generating a different signature if the content has not changed.
    var previousContentData: Data? = nil
    var previousFormattedData: Data? = nil
    var previousEdSignature: NSString? = nil
    var previousMLDSASignature: NSString? = nil
    var previousContentLength: UInt64 = 0
    
    var doc: XMLDocument
    do {
        let options: XMLNode.Options = [
            XMLNode.Options.nodeLoadExternalEntitiesNever,
            XMLNode.Options.nodePreserveCDATA,
            XMLNode.Options.nodePreserveWhitespace,
        ]
        
        let xmlData = try Data(contentsOf: appcastDestPath)
        doc = try XMLDocument(data: xmlData, options: options)
        
        let contentData = SPUExtractAppcastContent(xmlData, &previousEdSignature, &previousMLDSASignature, &previousContentLength)
        previousContentData = contentData
        previousFormattedData = doc.xmlData(options: outputOptions)
        appcastWasPreviouslySigned = contentData.count != xmlData.count
    } catch {
        let root = XMLElement(name: "rss")
        root.addAttribute(XMLNode.attribute(withName: "xmlns:sparkle", stringValue: sparkleNS) as! XMLNode)
        root.addAttribute(XMLNode.attribute(withName: "version", stringValue: "2.0") as! XMLNode)
        doc = XMLDocument(rootElement: root)
        doc.isStandalone = true
        
        appcastWasPreviouslySigned = false
    }

    var channel: XMLElement

    let rootNodes = try doc.nodes(forXPath: "/rss")
    if rootNodes.count != 1 {
        throw makeError(code: .appcastError, "Weird XML? \(appcastDestPath.path)")
    }
    let root = rootNodes[0] as! XMLElement
    let channelNodes = try root.nodes(forXPath: "channel")
    
    if channelNodes.count > 0 {
        channel = channelNodes[0] as! XMLElement
        
        // Enumerate through all existing update items and remove any that we aren't going to keep
        let versionsInFeedSet = Set(appcast.versionsInFeed)
        var nodesToRemove: [XMLElement] = []
        if let itemNodes = try? channel.nodes(forXPath: "item") {
            for item in itemNodes {
                guard let item = item as? XMLElement else {
                    continue
                }
                
                let version: String?
                if let versionElement = findElement(name: SUAppcastElementVersion, parent: item) {
                    version = versionElement.stringValue
                } else if let enclosure = findElement(name: "enclosure", parent: item), let versionAttribute = enclosure.attribute(forName: SUAppcastAttributeVersion) {
                    version = versionAttribute.stringValue
                } else {
                    version = nil
                }
                
                guard let version = version else {
                    continue
                }
                
                if !versionsInFeedSet.contains(version) {
                    nodesToRemove.append(item)
                    appcast.changes.removedItems.append(version)
                }
            }
            
            // Remove old nodes from highest-to-lowest index order
            for node in nodesToRemove.reversed() {
                channel.removeChild(at: node.index)
            }
        }
    } else {
        channel = XMLElement(name: "channel")
        channel.addChild(XMLElement.element(withName: "title", stringValue: appBaseName) as! XMLElement)
        root.addChild(channel)
    }
    
    // If appcast has not already been signed, see if any of its update archives require signing
    let requiresSignedAppcast: Bool
    if appcastWasPreviouslySigned {
        requiresSignedAppcast = true
    } else {
        var requiresSignedAppcastFromArchives = false
        for version in appcast.versionsInFeed {
            guard let update = appcast.archives[version] else {
                continue
            }
            
            if update.requiresSignedAppcast {
                requiresSignedAppcastFromArchives = true
                break
            }
        }
        
        requiresSignedAppcast = requiresSignedAppcastFromArchives
    }

    let usesMLDSA = previousMLDSASignature != nil || appcast.versionsInFeed.contains(where: { appcast.archives[$0]?.publicMLDSAKey != nil })
    if requiresSignedAppcast && usesMLDSA && keys.mlDsaKeyPair == nil {
        throw makeError(code: .insufficientSigningError, "Could not sign \(appcastDestPath.lastPathComponent) due to lack of private ML-DSA key")
    }

    if requiresSignedAppcast && keys.publicEdKey != nil && keys.privateEdKey != nil {
        let existingBundleIdentifiers = Set(channel.elements(forName: SUAppcastElementBundleIdentifier).compactMap({ $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }))
        let archiveBundleIdentifiers = Set(appcast.versionsInFeed.compactMap({ appcast.archives[$0]?.bundleIdentifier }))

        var bundleIdentifierIndex = try channel.nodes(forXPath: "item").first?.index ?? channel.childCount
        for bundleIdentifier in archiveBundleIdentifiers.subtracting(existingBundleIdentifiers).sorted() {
            let bundleIdentifierElement = XMLElement.element(withName: SUAppcastElementBundleIdentifier, uri: sparkleNS) as! XMLElement
            bundleIdentifierElement.setChildren([text(bundleIdentifier)])
            channel.insertChild(bundleIdentifierElement, at: bundleIdentifierIndex)
            bundleIdentifierIndex += 1
        }
    }

    // Keep track of already signed release note files so we avoid
    // re-signing the same file in case the developer is using symlinks
    // Path -> [(EdSignature, Length, SHA512Digest)]
    var signedReleaseNoteFiles: [String: (String, UInt, String)] = [:]
    
    var mlDsaSignedFiles: [(archivePath: URL, signature: String, version: String, fromVersion: String?)] = []
    
    let versionComparator = SUStandardVersionComparator()
    
    var numItems = 0
    for version in appcast.versionsInFeed {
        guard let update = appcast.archives[version] else {
            continue
        }
        
        var item: XMLElement
        
        var existingItems = try channel.nodes(forXPath: "item[enclosure[@\(SUAppcastAttributeVersion)=\"\(update.version)\"]]")
        if existingItems.count == 0 {
            // Fall back to see if any items are using the element version variant
            existingItems = try channel.nodes(forXPath: "item[\(SUAppcastElementVersion)=\"\(update.version)\"]")
        }
        
        let createNewItem = (existingItems.count == 0)
        
        if createNewItem {
            appcast.changes.addedItems.append(update.version)
        }
        numItems += 1

        if createNewItem {
            item = XMLElement.element(withName: "item") as! XMLElement
            
            // When we insert a new item, find the best place to insert the new update item in
            // This takes account of existing items and even ones that we don't have existing info on
            var foundBestUpdateInsertion = false
            if let itemNodes = try? channel.nodes(forXPath: "item") {
                for childItemNode in itemNodes {
                    guard let childItemNode = childItemNode as? XMLElement else {
                        continue
                    }
                    
                    guard let childItemVersion = extractVersion(parent: childItemNode) else {
                        continue
                    }

                    if versionComparator.compareVersion(update.version, toVersion: childItemVersion) == .orderedDescending {
                        channel.insertChild(item, at: childItemNode.index)
                        foundBestUpdateInsertion = true
                        break
                    }
                }
            }

            if !foundBestUpdateInsertion {
                channel.addChild(item)
            }
        } else {
            item = existingItems[0] as! XMLElement
        }

        let originalItemXMLString = createNewItem ? nil : item.xmlString(options: outputOptions)

        if nil == findElement(name: "title", parent: item) {
            item.addChild(XMLElement.element(withName: "title", stringValue: update.shortVersion) as! XMLElement)
        }
        if nil == findElement(name: "pubDate", parent: item) {
            item.addChild(XMLElement.element(withName: "pubDate", stringValue: update.pubDate) as! XMLElement)
        }
        
        if createNewItem {
            // Set link
            if let link = link,
               let linkElement = XMLElement.element(withName: SURSSElementLink, uri: sparkleNS) as? XMLElement {
                linkElement.setChildren([text(link)])
                item.addChild(linkElement)
            }
            
            // Set full release notes
            if let fullReleaseNotesLink = fullReleaseNotesLink,
               let fullReleaseNotesElement = XMLElement.element(withName: SUAppcastElementFullReleaseNotesLink, uri: sparkleNS) as? XMLElement {
                fullReleaseNotesElement.setChildren([text(fullReleaseNotesLink)])
                item.addChild(fullReleaseNotesElement)
            }
            
            // Set new channel name
            if let newChannelName = newChannel,
               let channelNameElement = XMLElement.element(withName: SUAppcastElementChannel, uri: sparkleNS) as? XMLElement {
                channelNameElement.setChildren([text(newChannelName)])
                item.addChild(channelNameElement)
            }
            
            // Set minimum update version
            if let newMinimumUpdateVersion,
               let minimumUpdateVersionElement = XMLElement.element(withName: SUAppcastElementMinimumUpdateVersion, uri: sparkleNS) as? XMLElement {
                minimumUpdateVersionElement.setChildren([text(newMinimumUpdateVersion)])
                item.addChild(minimumUpdateVersionElement)
            }
            
            // Set last major version
            if let minimumAutoupdateVersion = majorVersion,
               let minimumAutoupdateVersionElement = XMLElement.element(withName: SUAppcastElementMinimumAutoupdateVersion, uri: sparkleNS) as? XMLElement {
                minimumAutoupdateVersionElement.setChildren([text(minimumAutoupdateVersion)])
                item.addChild(minimumAutoupdateVersionElement)
            }
            
            // Set ignore skipped upgrades below version
            if let ignoreSkippedUpgradesBelowVersion = ignoreSkippedUpgradesBelowVersion, let ignoreSkippedUpgradesBelowVersionElement = XMLElement.element(withName: SUAppcastElementIgnoreSkippedUpgradesBelowVersion, uri: sparkleNS) as? XMLElement {
                ignoreSkippedUpgradesBelowVersionElement.setChildren([text(ignoreSkippedUpgradesBelowVersion)])
                item.addChild(ignoreSkippedUpgradesBelowVersionElement)
            }
            
            // Set phased rollout interval
            if let phasedRolloutInterval = phasedRolloutInterval,
               let phasedRolloutIntervalElement = XMLElement.element(withName: SUAppcastElementPhasedRolloutInterval, uri: sparkleNS) as? XMLElement {
                phasedRolloutIntervalElement.setChildren([text(String(phasedRolloutInterval))])
                item.addChild(phasedRolloutIntervalElement)
            }
            
            // Set last critical update version
            if let criticalUpdateVersion = criticalUpdateVersion,
               let criticalUpdateElement = XMLElement.element(withName: SUAppcastElementCriticalUpdate, uri: sparkleNS) as? XMLElement {
                if criticalUpdateVersion.count > 0 {
                    criticalUpdateElement.setAttributesWith([SUAppcastAttributeVersion: criticalUpdateVersion])
                }
                item.addChild(criticalUpdateElement)
            }
            
            // Set informational update versions
            if let informationalUpdateVersions = informationalUpdateVersions,
               let informationalUpdateElement = XMLElement.element(withName: SUAppcastElementInformationalUpdate, uri: sparkleNS) as? XMLElement {
                let versionElements: [XMLElement] = informationalUpdateVersions.compactMap({ informationalUpdateVersion in
                    let element: XMLElement?
                    let informationalVersionText: String
                    if informationalUpdateVersion.hasPrefix("<") {
                        element = XMLElement.element(withName: SUAppcastElementBelowVersion, uri: sparkleNS) as? XMLElement
                        informationalVersionText = String(informationalUpdateVersion.dropFirst())
                    } else {
                        element = XMLElement.element(withName: SUAppcastElementVersion, uri: sparkleNS) as? XMLElement
                        informationalVersionText = informationalUpdateVersion
                    }
                    
                    element?.setChildren([text(informationalVersionText)])
                    return element
                })
                
                informationalUpdateElement.setChildren(versionElements)
                item.addChild(informationalUpdateElement)
            }
        }
        
        var versionElement = findElement(name: SUAppcastElementVersion, parent: item)
        if nil == versionElement {
            versionElement = XMLElement.element(withName: SUAppcastElementVersion, uri: sparkleNS) as? XMLElement
            item.addChild(versionElement!)
        }
        versionElement?.setChildren([text(update.version)])
        
        var shortVersionElement = findElement(name: SUAppcastElementShortVersionString, parent: item)
        if nil == shortVersionElement {
            shortVersionElement = XMLElement.element(withName: SUAppcastElementShortVersionString, uri: sparkleNS) as? XMLElement
            item.addChild(shortVersionElement!)
        }
        shortVersionElement?.setChildren([text(update.shortVersion)])
        
        // Override the minimum system version with the version from the archive,
        // only if an existing item doesn't specify one
        let minimumSystemVersion: String
        var minVer = findElement(name: SUAppcastElementMinimumSystemVersion, parent: item)
        if let minVer = minVer {
            minimumSystemVersion = minVer.stringValue ?? update.minimumSystemVersion
        } else {
            minVer = XMLElement.element(withName: SUAppcastElementMinimumSystemVersion, uri: sparkleNS) as? XMLElement
            item.addChild(minVer!)
            
            minimumSystemVersion = update.minimumSystemVersion
        }
        minVer?.setChildren([text(minimumSystemVersion)])
        
        // Override the hardware requirements with requirements from the archive,
        // only if an existing item doesn't specify one
        if let hardwareRequirements = update.hardwareRequirements,
           findElement(name: SUAppcastElementHardwareRequirements, parent: item) == nil {
            if let hardwareRequirementsElement = XMLElement.element(withName: SUAppcastElementHardwareRequirements, uri: sparkleNS) as? XMLElement {
                hardwareRequirementsElement.setChildren([text(hardwareRequirements)])
                item.addChild(hardwareRequirementsElement)
            }
        }
        
        // Look for an existing release notes element
        let releaseNotesXpath = "\(SUAppcastElementReleaseNotesLink)"
        let results = ((try? item.nodes(forXPath: releaseNotesXpath)) as? [XMLElement])?
            .filter { !($0.attributes ?? [])
            .contains(where: { $0.name == SUXMLLanguage }) }
        let relElement = results?.first
        
        // If an existing item has a release notes item, don't automatically embed release notes even if the user
        // prefers to embed release notes (we only respect this choice for updates without a release notes item or a new item)
        let embedReleaseNotesAlways = preferToEmbedReleaseNotes && (relElement == nil)
        if let (descriptionContents, descriptionFormat) = update.releaseNotesContent(embedReleaseNotesAlways: embedReleaseNotesAlways) {
            let descElement = findOrCreateElement(name: "description", parent: item)
            let cdata = XMLNode(kind: .text, options: .nodeIsCDATA)
            cdata.stringValue = descriptionContents
            descElement.setChildren([cdata])
            if descriptionFormat != "html" {
                descElement.addAttribute(XMLNode.attribute(withName: SUAppcastAttributeFormat, stringValue: descriptionFormat) as! XMLNode)
            } else {
                // html is the default format, so drop a format left over from previously embedded release notes
                descElement.removeAttribute(forName: SUAppcastAttributeFormat)
            }
        } else if let existingDescriptionElement = findElement(name: "description", parent: item) {
            // The update doesn't include embedded release notes. Remove it.
            item.removeChild(at: existingDescriptionElement.index)
        }
        
        if let releaseNotesFilePath = update.releaseNotesPath,
           let url = update.releaseNotesURL(releaseNotesPath: releaseNotesFilePath, embedReleaseNotesAlways: embedReleaseNotesAlways) {
            // The update includes a valid release notes URL
            let releaseNotesElement: XMLElement
            if let existingReleaseNotesElement = relElement {
                releaseNotesElement = existingReleaseNotesElement
            } else {
                releaseNotesElement = XMLElement.element(withName: SUAppcastElementReleaseNotesLink) as! XMLElement
                item.addChild(releaseNotesElement)
            }
            
            // Update release notes
            releaseNotesElement.stringValue = url.absoluteString
            
            // Sign the release notes
            try signReleaseNotesIfNeeded(element: releaseNotesElement, filePath: releaseNotesFilePath, signedReleaseNoteFiles: &signedReleaseNoteFiles, requiresSignedAppcast: requiresSignedAppcast, usesMLDSA: usesMLDSA, disableEmbeddedSignWarning: disableEmbeddedSignWarning, keys: keys, version: update.version, changes: appcast.changes)
        } else if let childIndex = relElement?.index {
            // The update doesn't include a release notes URL. Remove it.
            item.removeChild(at: childIndex)
        }

        // Retrieve all existing language nodes for release notes
        let languageNotesNodes = ((try? item.nodes(forXPath: releaseNotesXpath)) as? [XMLElement])?
            .map { ($0, $0.attribute(forName: SUXMLLanguage)?.stringValue )}
            .filter { $0.1 != nil } ?? []
        
        // Remove all language nodes that don't have corresponding release notes file
        let localizedReleaseNotes = update.localizedReleaseNotes()
        for (node, language) in languageNotesNodes.reversed()
            where !localizedReleaseNotes.contains(where: { $0.0 == language }) {
            item.removeChild(at: node.index)
        }
        // Update all existing and insert missing localized release notes nodes
        for (language, url, releaseNotesFilePath) in localizedReleaseNotes {
            let localizedReleaseNotesElement: XMLElement
            if let foundNodeIndex = languageNotesNodes.firstIndex(where: { $0.1 == language }) {
                localizedReleaseNotesElement = languageNotesNodes[foundNodeIndex].0
                localizedReleaseNotesElement.stringValue = url.absoluteString
            } else {
                let localizedNode = XMLNode.element(
                    withName: SUAppcastElementReleaseNotesLink,
                    children: [XMLNode.text(withStringValue: url.absoluteString) as! XMLNode],
                    attributes: [XMLNode.attribute(withName: SUXMLLanguage, stringValue: language) as! XMLNode]) as! XMLElement
                
                item.addChild(localizedNode)
                
                localizedReleaseNotesElement = localizedNode
            }
            
            // Sign the localized release notes
            try signReleaseNotesIfNeeded(element: localizedReleaseNotesElement, filePath: releaseNotesFilePath, signedReleaseNoteFiles: &signedReleaseNoteFiles, requiresSignedAppcast: requiresSignedAppcast, usesMLDSA: usesMLDSA, disableEmbeddedSignWarning: disableEmbeddedSignWarning, keys: keys, version: update.version, changes: appcast.changes)
        }

        var enclosure = findElement(name: "enclosure", parent: item)
        if nil == enclosure {
            enclosure = XMLElement.element(withName: "enclosure") as? XMLElement
            item.addChild(enclosure!)
        }

        guard let archiveURL = update.archiveURL?.absoluteString else {
            throw makeError(code: .appcastError, "Bad archive name or feed URL")
        }
        var attributes = [
            XMLNode.attribute(withName: "url", stringValue: archiveURL) as! XMLNode,
            XMLNode.attribute(withName: "length", stringValue: String(update.fileSize)) as! XMLNode,
            XMLNode.attribute(withName: "type", stringValue: update.mimeType) as! XMLNode,
        ]
        if let sig = update.edSignature {
            attributes.append(XMLNode.attribute(withName: SUAppcastAttributeEDSignature, uri: sparkleNS, stringValue: sig) as! XMLNode)
        }
        attributes.append(contentsOf: mlDsaAttributes(signature: update.mlDsaSignature, sha512Digest: update.sha512Digest, archivePath: update.archivePath, inlineSignatures: inlineSignatures, sparkleNS: sparkleNS))
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
        if let sig = update.dsaSignature {
            attributes.append(XMLNode.attribute(withName: SUAppcastAttributeDSASignature, uri: sparkleNS, stringValue: sig) as! XMLNode)
        }
#endif
        enclosure!.attributes = attributes

        if update.deltas.count > 0 {
            var deltas = findElement(name: SUAppcastElementDeltas, parent: item)
            if nil == deltas {
                deltas = XMLElement.element(withName: SUAppcastElementDeltas, uri: sparkleNS) as? XMLElement
                item.addChild(deltas!)
            } else {
                deltas!.setChildren([])
            }
            for delta in update.deltas {
                var attributes = [
                    XMLNode.attribute(withName: "url", stringValue: URL(string: delta.archivePath.lastPathComponent.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed)!, relativeTo: update.archiveURL)!.absoluteString) as! XMLNode,
                    XMLNode.attribute(withName: SUAppcastAttributeDeltaFrom, uri: sparkleNS, stringValue: delta.fromVersion) as! XMLNode,
                    XMLNode.attribute(withName: "length", stringValue: String(delta.fileSize)) as! XMLNode,
                    XMLNode.attribute(withName: "type", stringValue: "application/octet-stream") as! XMLNode,
                    ]
                
                if let sparkleExecutableFileSize = delta.sparkleExecutableFileSize {
                    attributes.append(XMLNode.attribute(withName: SUAppcastAttributeDeltaFromSparkleExecutableSize, stringValue: String(sparkleExecutableFileSize)) as! XMLNode)
                }
                
                if let sparkleLocales = delta.sparkleLocales {
                    attributes.append(XMLNode.attribute(withName: SUAppcastAttributeDeltaFromSparkleLocales, stringValue: sparkleLocales) as! XMLNode)
                }
                
                if let sig = delta.edSignature {
                    attributes.append(XMLNode.attribute(withName: SUAppcastAttributeEDSignature, uri: sparkleNS, stringValue: sig) as! XMLNode)
                }
                attributes.append(contentsOf: mlDsaAttributes(signature: delta.mlDsaSignature, sha512Digest: delta.sha512Digest, archivePath: delta.archivePath, inlineSignatures: inlineSignatures, sparkleNS: sparkleNS))
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
                if let sig = delta.dsaSignature {
                    attributes.append(XMLNode.attribute(withName: SUAppcastAttributeDSASignature, uri: sparkleNS, stringValue: sig) as! XMLNode)
                }
#endif
                deltas!.addChild(XMLNode.element(withName: "enclosure", children: nil, attributes: attributes) as! XMLElement)
            }
        }
        
        if update.olderDeltas.count > 0 {
            let olderDeltaEnclosures = deltaEnclosures(item: item)
            for delta in update.olderDeltas {
                guard delta.mlDsaSignature != nil, let olderDeltaEnclosure = olderDeltaEnclosures[delta.fromVersion] else {
                    continue
                }
                
                for attributeName in [SUAppcastAttributeMLDSASignature, SUAppcastAttributeMLDSASignatureURL, SUAppcastAttributeSHA512Digest] {
                    olderDeltaEnclosure.removeAttribute(forName: attributeName)
                }
                for attribute in mlDsaAttributes(signature: delta.mlDsaSignature, sha512Digest: delta.sha512Digest, archivePath: delta.archivePath, inlineSignatures: inlineSignatures, sparkleNS: sparkleNS) {
                    olderDeltaEnclosure.addAttribute(attribute)
                }
            }
        }
        
        if let mlDsaSignature = update.mlDsaSignature {
            mlDsaSignedFiles.append((update.archivePath, mlDsaSignature, update.version, nil))
        }
        for delta in update.deltas + update.olderDeltas {
            if let mlDsaSignature = delta.mlDsaSignature {
                mlDsaSignedFiles.append((delta.archivePath, mlDsaSignature, update.version, delta.fromVersion))
            }
        }
        
        if let originalItemXMLString, item.xmlString(options: outputOptions) != originalItemXMLString {
            appcast.changes.updatedItems.append(update.version)
        }
    }

    let unsignedDocData = doc.xmlData(options: outputOptions)
    
    // Sign the appcast if needed
    let finalDocData: Data?
    if requiresSignedAppcast, let publicKey = keys.publicEdKey, let privateKey = keys.privateEdKey {
        let contentData = SPUExtractAppcastContent(unsignedDocData, nil, nil, nil)
        let dataToSign = disableEmbeddedSignWarning ? contentData : addSignWarningToAppcast(data: contentData)
        let mlDsaKeyPair = usesMLDSA ? keys.mlDsaKeyPair : nil
        
        let appcastIsUnchanged: Bool
        if let previousContentData, unsignedDocData == previousFormattedData, dataToSign == contentData, previousContentLength == UInt64(previousContentData.count) {
            let hasValidEdSignature = isValidEdSignature(previousEdSignature as String?, data: previousContentData, publicKey: publicKey)
            let hasValidMLDSASignature = mlDsaKeyPair.map { isValidMLDSASignature(previousMLDSASignature as String?, data: previousContentData, publicKey: $0.publicKey) } ?? true
            appcastIsUnchanged = hasValidEdSignature && hasValidMLDSASignature
        } else {
            appcastIsUnchanged = false
        }
        
        if let latestUpdate = appcast.versionsInFeed.lazy.compactMap({ appcast.archives[$0] }).first(where: { $0.publicEdKey != nil || $0.publicMLDSAKey != nil }),
           (latestUpdate.publicEdKey != nil && latestUpdate.publicEdKey != publicKey) || (latestUpdate.publicMLDSAKey != nil && latestUpdate.publicMLDSAKey != mlDsaKeyPair?.publicKey) {
            fputs("Warning: \(appcastDestPath.lastPathComponent) is signed with keys that do not match the public keys in \(latestUpdate.archivePath.lastPathComponent). Apps that require a signed feed may reject it. Use --account if the app uses keys from another Keychain account (e.g. --account \(legacyDefaultAccount))\n", stderr)
        }
        
        if appcastIsUnchanged {
            finalDocData = nil
        } else {
            let mlDsaSigner: ((Data) throws -> String)? = mlDsaKeyPair.map { keyPair in
                { try mlDsaSignature(data: $0, secretKey: keyPair.secretKey) }
            }
            finalDocData = try signAppcast(data: dataToSign, publicEdKey: publicKey, privateEdKey: privateKey, mlDsaSigner: mlDsaSigner)
        }
    } else {
        finalDocData = unsignedDocData
    }
    
    if let finalDocData {
        _ = try XMLDocument(data: finalDocData, options: XMLNode.Options()); // Verify that it was generated correctly, which does not always happen!
    }
    
    if !inlineSignatures {
        for (archivePath, signature, version, fromVersion) in mlDsaSignedFiles {
            let signatureFileURL = mlDsaSignatureFileURL(archivePath: archivePath)
            let signatureFileExisted = FileManager.default.fileExists(atPath: signatureFileURL.path)
            if try writeMLDSASignatureFileIfNeeded(signature: signature, archivePath: archivePath) {
                let changedFile = ChangedFile(url: signatureFileURL, kind: .mlDsaSignature, version: version, fromVersion: fromVersion, destinationURL: nil)
                if signatureFileExisted {
                    appcast.changes.recordUpdatedFile(changedFile)
                } else {
                    appcast.changes.recordAddedFile(changedFile)
                }
            }
        }
    }
    
    if let finalDocData, (try? Data(contentsOf: appcastDestPath)) != finalDocData {
        appcast.changes.appcastChanged = true
        try finalDocData.write(to: appcastDestPath)
    }
    
    if inlineSignatures {
        let signatureFileCandidates: [(archivePath: URL, version: String, fromVersion: String?)] = mlDsaSignedFiles.map({ ($0.archivePath, $0.version, $0.fromVersion) }) + appcast.archives.values.map({ ($0.archivePath, $0.version, nil) })
        for (archivePath, version, fromVersion) in signatureFileCandidates {
            if removeMLDSASignatureFile(archivePath: archivePath) {
                let signatureFileURL = mlDsaSignatureFileURL(archivePath: archivePath)
                appcast.changes.recordRemovedFile(ChangedFile(url: signatureFileURL, kind: .mlDsaSignature, version: version, fromVersion: fromVersion, destinationURL: nil))
            }
        }
    }
}
