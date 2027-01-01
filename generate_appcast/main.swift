//
//  main.swift
//  Appcast
//
//  Created by Kornel on 20/12/2016.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

import Foundation
import ArgumentParser

struct PrivateKeys {
    let privateDSAKey: SecKey?
    let privateEdKey: Data?
    let publicEdKey: Data?
    let mlDsaKeyPair: MLDSAKeyPair?

    init(privateDSAKey: SecKey?, signingKeys: SigningKeys?) {
        self.privateDSAKey = privateDSAKey
        self.privateEdKey = signingKeys?.privateEdKey
        self.publicEdKey = signingKeys?.publicEdKey
        self.mlDsaKeyPair = signingKeys?.mlDsaKeyPair
    }
}

func loadSigningKeys(fromFile keyFile: String) throws -> SigningKeys {
    do {
        return try findKeys(inFile: keyFile)
    } catch let exitCode as ExitCode {
        throw exitCode
    } catch {
        fputs("Unable to load private keys from \(keyFile) \n \(error.localizedDescription)\n", stderr)
        throw ExitCode(1)
    }
}

func loadSigningKeysFromKeychain(account: String?) throws -> SigningKeys? {
    let keychainData: Data?
    do {
        keychainData = try findKeychainItemDataWithFallback(account: account)
    } catch {
        fputs("Warning: Continuing without private keys from the Keychain.\n", stderr)
        return nil
    }

    guard let keychainData else {
        let accountDescription = account.map { " for account \($0)" } ?? ""
        fputs("Warning: Private keys\(accountDescription) not found in the Keychain. Please run the generate_keys tool\n", stderr)
        return nil
    }

    return try signingKeys(keychainData: keychainData)
}

let DEFAULT_MAX_CDATA_THRESHOLD = 1000

struct GenerateAppcast: ParsableCommand {
    static let programName = "generate_appcast"
    static let programNamePath: String = CommandLine.arguments.first ?? "./\(programName)"
    static let cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Sparkle_generate_appcast")
    static let oldFilesDirectoryName = "old_updates"
    
    static let DEFAULT_MAX_VERSIONS_PER_BRANCH_IN_FEED = 3
    static let DEFAULT_MAXIMUM_DELTAS = 5
    
    @Option(help: ArgumentHelp("The account name in your keychain associated with your private keys to use for signing new updates. If this is not specified, the \"\(defaultAccount)\" account is used, or the older \"\(legacyDefaultAccount)\" account if it does not exist."))
    var account: String?
    
    @Option(name: .customLong("key-file"), help: ArgumentHelp("Path to the file containing the private keys exported by generate_keys. If not specified, the private keys will be read from the Keychain instead. '-' can be used to echo the private keys from a 'secret' environment variable to the standard input stream. For example: echo \"$PRIVATE_KEY_SECRET\" | ./\(programName) --key-file -", valueName: "private-key-file"))
    var privateKeyFile: String?
    
    @Option(name: .customLong("ed-key-file"), help: .hidden)
    var deprecatedEdKeyFile: String?
    
    @Flag(name: [.customShort("i"), .customLong("inline-signatures")], help: ArgumentHelp("Outputs ML-DSA signatures inline in the appcast for update archives and delta updates. By default, ML-DSA signatures are instead written to detached .\(detachedMLDSASignatureExtension) files beside the archives, and their relative URLs and the SHA-512 digests of the archives are output in the appcast."))
    var inlineSignatures: Bool = false
    
    @Flag(name: .long, help: ArgumentHelp("Disables adding a warning to signed appcast and release note files explaining that further modifications will require re-signing them. This flag has no effect if the files already have a signing warning embedded."))
    var disableSigningWarning: Bool = false
    
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
    @Option(name: .customShort("f"), help: ArgumentHelp("Path to the private DSA key file. Only use this option for transitioning to ML-DSA/EdDSA from older updates.", valueName: "private-dsa-key-file"), transform: { URL(fileURLWithPath: $0) })
    var privateDSAKeyURL: URL?
    
    @Option(name: .customShort("n"), help: ArgumentHelp("The name of the private DSA key. This option must be used together with `-k`. Only use this option for transitioning to ML-DSA/EdDSA from older updates.", valueName: "dsa-key-name"))
    var privateDSAKeyName: String?
#endif
    
    @Option(name: .customShort("s"), help: ArgumentHelp("(DEPRECATED): The private EdDSA string (128 characters). This option is deprecated. Please use the Keychain, or pass the key as standard input when using the --key-file - option instead. This option is no longer supported for newly generated keys.", valueName: "private-EdDSA-key"))
    var privateEdString : String?
    
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
    @Option(name: .customShort("k"), help: ArgumentHelp("The path to the keychain to look up the private DSA key. This option must be used together with `-n`. Only use this option for transitioning to ML-DSA/EdDSA from older updates.", valueName: "keychain-for-dsa"), transform: { URL(fileURLWithPath: $0) })
    var keychainURL: URL?
#endif
    
    @Option(name: .customLong("download-url-prefix"), help: ArgumentHelp("A URL that will be used as prefix for the URL from where updates will be downloaded.", valueName: "url"), transform: { URL(string: $0) })
    var downloadURLPrefix : URL?
    
    @Option(name: .customLong("release-notes-url-prefix"), help: ArgumentHelp("A URL that will be used as prefix for constructing URLs for release notes.", valueName: "url"), transform: { URL(string: $0) })
    var releaseNotesURLPrefix : URL?
    
    @Flag(name: .customLong("embed-release-notes"), help: ArgumentHelp("Embed release notes in a new update's description. By default, release note files are only embedded if they are HTML and do not include DOCTYPE or body tags. This flag forces release note files for newly created updates to always be embedded."))
    var embedReleaseNotes : Bool = false
    
    @Option(name: .customLong("full-release-notes-url"), help: ArgumentHelp("A URL that will be used for the full release notes.", valueName: "url"))
    var fullReleaseNotesURL: String?
    
    @Option(name: .long, help: ArgumentHelp("A URL to the application's website which Sparkle may use for directing users to if they cannot download a new update from within the application. This will be used for new generated update items. By default, no product link is used.", valueName: "link"))
    var link: String?
    
    @Option(name: .long, help: ArgumentHelp("An optional comma delimited list of application versions (specified by CFBundleVersion) to generate new update items for. By default, new update items are inferred from the available archives and current feed. Use this option if you need to insert only a specific new version or insert an old update in the feed at a different branch point (e.g. with a different minimum OS version or channel).", valueName: "versions"), transform: { Set($0.components(separatedBy: ",")) })
    var versions: Set<String>?
    
    @Option(name: .customLong("maximum-versions"), help: ArgumentHelp("The maximum number of versions to preserve in the generated appcast for each branch point (e.g. with a different minimum OS requirement). If this value is 0, then all items in the appcast are preserved.", valueName: "maximum-versions"), transform: { value -> Int in
        if let intValue = Int(value) {
            return (intValue <= 0) ? Int.max : intValue
        } else {
            return DEFAULT_MAX_VERSIONS_PER_BRANCH_IN_FEED
        }
    })
    var maxVersionsPerBranchInFeed: Int = DEFAULT_MAX_VERSIONS_PER_BRANCH_IN_FEED
    
    @Option(name: .long, help: ArgumentHelp("The maximum number of delta items to create for the latest update for each branch point (e.g. with a different minimum OS requirement).", valueName: "maximum-deltas"))
    var maximumDeltas: Int = DEFAULT_MAXIMUM_DELTAS
    
    @Option(name: .long, help: ArgumentHelp(COMPRESSION_METHOD_ARGUMENT_DESCRIPTION, valueName: "delta-compression"))
    var deltaCompression: String = "default"
    
    @Option(name: .long, help: .hidden)
    var deltaCompressionLevel: UInt8 = 0
    
    @Option(name: .long, help: ArgumentHelp("The Sparkle channel name that will be used for generating new updates. By default, no channel is used. Old applications need to be using Sparkle 2 to use this feature.", valueName: "channel-name"))
    var channel: String?
    
    @Option(name: .long, help: ArgumentHelp("The minimum update version requirement that will be used for generating new updates. By default, no minimum update version is used.", valueName: "minimum-update-version"))
    var minimumUpdateVersion: String?
    
    @Option(name: .long, help: ArgumentHelp("The last major or minimum autoupdate sparkle:version that will be used for generating new updates. By default, no last major version is used.", valueName: "major-version"))
    var majorVersion: String?
    
    @Option(name: .long, help: ArgumentHelp("Ignore skipped major upgrades below this specified version. Only applicable for major upgrades.", valueName: "below-version"))
    var ignoreSkippedUpgradesBelowVersion: String?
    
    @Option(name: .long, help: ArgumentHelp("The phased rollout interval in seconds that will be used for generating new updates. By default, no phased rollout interval is used.", valueName: "phased-rollout-interval"), transform: { Int($0) })
    var phasedRolloutInterval: Int?
    
    @Option(name: .long, help: ArgumentHelp("The last critical update sparkle:version that will be used for generating new updates. An empty string argument will treat this update as critical coming from any application version. By default, no last critical update version is used. Old applications need to be using Sparkle 2 to use this feature.", valueName: "critical-update-version"))
    var criticalUpdateVersion: String?
    
    @Option(name: .long, help: ArgumentHelp("A comma delimited list of application sparkle:version's that will see newly generated updates as being informational only. An empty string argument will treat this update as informational coming from any application version. Prefix a version string with '<' to indicate (eg \"<2.5\") to indicate older versions than the one specified should treat the update as informational only. By default, updates are not informational only. --link must also be provided. Old applications need to be using Sparkle 2 to use this feature, and 2.1 or later to use the '<' upper bound feature.", valueName: "informational-update-versions"), transform: { $0.components(separatedBy: ",").filter({$0.count > 0}) })
    var informationalUpdateVersions: [String]?
    
    @Flag(name: .customLong("auto-prune-update-files"), help: ArgumentHelp("Automatically remove old update files in \(oldFilesDirectoryName) that haven't been touched in 2 weeks"))
    var autoPruneUpdates: Bool = false
    
    @Flag(name: [.customShort("d"), .customLong("dump")], help: ArgumentHelp("Prints a JSON object to standard output describing the appcasts and update files that were added, updated, removed, moved, or pruned. See https://sparkle-project.org/files/generate_appcast_dump.json for a sample."))
    var dump: Bool = false
    
    @Option(name: .customShort("o"), help: ArgumentHelp("Path to filename for the generated appcast (allowed when only one will be created).", valueName: "output-path"), transform: { URL(fileURLWithPath: $0) })
    var outputPathURL: URL?
    
    @Argument(help: "The path to the directory containing the update archives and delta files.", transform: { URL(fileURLWithPath: $0, isDirectory: true) })
    var archivesSourceDir: URL
    
    @Flag(help: .hidden)
    var verbose: Bool = false
    
    @Flag(name: .customLong("disable-nested-code-check"), help: .hidden)
    var disableNestedCodeCheck: Bool = false
    
    static var configuration = CommandConfiguration(
        abstract: "Generate appcast from a directory of Sparkle update archives.",
        discussion: """
        Appcast files and deltas will be written to the archives directory.
        
        If an appcast file is already present in the archives directory, that file will be re-used and updated with new entries.
        Otherwise, a new appcast file will be generated and written.
        
        Old updates are automatically removed from the generated appcast feed and their update files are moved to \(oldFilesDirectoryName)/
        If --auto-prune-update-files is passed, old update files in this directory are deleted after 2 weeks.
        You may want to exclude files from this directory from being uploaded.
        
        Use the --versions option if you need to insert an update that is older than the latest update in your feed, or
        if you need to insert only a specific new version with certain parameters.
        
        .html, .md, or .txt files that have the same filename as an archive (except for the file extension) will be used for release notes for that item.
        For HTML release notes, if the contents of these files do not include a DOCTYPE or body tags, they will be treated as embedded CDATA release notes.
        Release notes for new items can be forced to be embedded by passing --embed-release-notes
        
        If an update's app includes an ML-DSA public key, the ML-DSA signatures for its archive and delta updates are written to detached .\(detachedMLDSASignatureExtension) files in the archives directory. These files must be uploaded alongside the update archives. Use --inline-signatures to include these signatures in the appcast instead.
        
        If appcast signing is required by any of the updates, the appcast and release note files may be updated for signing. If you make any manual modifications to the appcast or release note files, please re-run \(programName) to ensure all signatures are updated.
        
        For new update entries, Sparkle infers the minimum system OS and hardware requirements based on your update's bundle (e.g. via inspecting LSMinimumSystemVersion or detecting which architecture slices are available).
        
        An example of an archives directory may look like:
            ./my-app-release-zipfiles/
                MyApp 1.0.zip
                MyApp 1.0.zip.mlDsaSignature
                MyApp 1.0.html
                MyApp 1.1.dmg
                MyApp 1.1.dmg.mlDsaSignature
                MyApp 1.1.md
                appcast.xml
                \(oldFilesDirectoryName)/
                
        EXAMPLES:
            \(programNamePath) ./my-app-release-dmg-files/
            \(programNamePath) -o appcast-name.xml ./my-app-release-dmg-files/
        
        For more advanced options that can be used for publishing updates, see https://sparkle-project.org/documentation/publishing/ for further documentation.
        
        Extracted archives that are needed are cached in \((cacheDirectory.path as NSString).abbreviatingWithTildeInPath) to avoid re-computation in subsequent runs.
                
        For automation, you can use --dump to print the changes that were made as JSON. All other output is written to standard error.
        
        Note that \(programName) does not support package-based (.pkg) updates.
        """)
    
    func validate() throws {
#if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
        guard (keychainURL == nil) == (privateDSAKeyName == nil) else {
            throw ValidationError("Both -n <dsa-key-name> and -k <keychain> options must be provided together, or neither should be provided.")
        }
        
        // Both keychain/dsa key name options, and private dsa key file options cannot coexist
        guard (keychainURL == nil) || (privateDSAKeyURL == nil) else {
            throw ValidationError("-f <private-dsa-key-file> cannot be provided if -n <dsa-key-name> and -k <keychain> is provided")
        }
#endif
        
        guard (privateKeyFile == nil) || (deprecatedEdKeyFile == nil) else {
            throw ValidationError("Both --key-file <private-key-file> and --ed-key-file <private-key-file> options cannot be provided.")
        }
        
        guard (privateKeyFile == nil && deprecatedEdKeyFile == nil) || (privateEdString == nil) else {
            throw ValidationError("--key-file <private-key-file> cannot be provided if -s <private-EdDSA-key> is provided")
        }
        
        if let versions = versions {
            guard versions.count > 0 else {
                throw ValidationError("--versions must specify at least one application version.")
            }
        }
        
        guard (informationalUpdateVersions == nil) || (link != nil) else {
            throw ValidationError("--link must be specified if --informational-update-versions is specified.")
        }
        
        guard deltaCompressionLevel >= 0 && deltaCompressionLevel <= 9 else {
            throw ValidationError("Invalid --delta-compression-level value was passed.")
        }
        
        var validCompression: ObjCBool = false
        let _ = deltaCompressionModeFromDescription(deltaCompression, &validCompression)
        if !validCompression.boolValue {
            throw ValidationError("Invalid --delta-compression \(deltaCompression) was passed.")
        }
    }
    
    func run() throws {
        // Ignore SIGPIPE because we won't want read or write failures due to broken pipe to unexpectably
        // terminate the process, when extracting archives
        signal(SIGPIPE, SIG_IGN)
        
        // This satisfies unarchiving disk images in interactive sessions without diskutil (macOS 27.2+)
        // making it require the user to enter a response for images that have license agreements
        setenv("PAGER", "true", 1)
        
        // Extract the keys
        let privateDSAKey : SecKey?
    #if GENERATE_APPCAST_BUILD_LEGACY_DSA_SUPPORT
        if let privateDSAKeyURL = privateDSAKeyURL {
            do {
                privateDSAKey = try loadPrivateDSAKey(at: privateDSAKeyURL)
            } catch {
                fputs("Unable to load DSA private key from \(privateDSAKeyURL.path) \n \(error)\n", stderr)
                throw ExitCode(1)
            }
        } else if let keychainURL = keychainURL, let privateDSAKeyName = privateDSAKeyName {
            do {
                privateDSAKey = try loadPrivateDSAKey(named: privateDSAKeyName, fromKeychainAt: keychainURL)
            } catch {
                fputs("Unable to load DSA private key '\(privateDSAKeyName)' from keychain at \(keychainURL.path) \n \(error)\n", stderr)
                throw ExitCode(1)
            }
        } else {
            privateDSAKey = nil
        }
    #else
        privateDSAKey = nil
    #endif
        
        let signingKeys: SigningKeys?
        if let privateEdString {
            fputs("Warning: The -s option for passing the private EdDSA key is insecure and deprecated. Please see its help usage for more information.\n", stderr)
            
            let (privateEdKey, publicEdKey) = try findKeys(inString: privateEdString, allowNewFormat: false)
            signingKeys = SigningKeys(privateEdKey: privateEdKey, publicEdKey: publicEdKey, mlDsaKeyPair: nil)
        } else if let privateKeyFile {
            signingKeys = try loadSigningKeys(fromFile: privateKeyFile)
        } else if let deprecatedEdKeyFile {
            fputs("Warning: The --ed-key-file option is deprecated. Please use --key-file instead.\n", stderr)
            
            signingKeys = try loadSigningKeys(fromFile: deprecatedEdKeyFile)
        } else {
            signingKeys = try loadSigningKeysFromKeychain(account: account)
        }
        
        let keys = PrivateKeys(privateDSAKey: privateDSAKey, signingKeys: signingKeys)
        
        do {
            let appcastsByFeed = try makeAppcasts(archivesSourceDir: archivesSourceDir, outputPathURL: outputPathURL, cacheDirectory: GenerateAppcast.cacheDirectory, keys: keys, versions: versions, maxVersionsPerBranchInFeed: maxVersionsPerBranchInFeed, newChannel: channel, newMinimumUpdateVersion: minimumUpdateVersion, majorVersion: majorVersion, maximumDeltas: maximumDeltas, deltaCompressionModeDescription: deltaCompression, deltaCompressionLevel: deltaCompressionLevel, disableNestedCodeCheck: disableNestedCodeCheck, downloadURLPrefix: downloadURLPrefix, releaseNotesURLPrefix: releaseNotesURLPrefix, inlineSignatures: inlineSignatures, verbose: verbose)
            
            let oldFilesDirectory = archivesSourceDir.appendingPathComponent(GenerateAppcast.oldFilesDirectoryName)
            
            let pluralizeWord = { $0 == 1 ? $1 : "\($1)s" }
            
            var writtenAppcasts: [(appcastURL: URL, appcast: Appcast)] = []
            for (appcastFile, appcast) in appcastsByFeed {
                // If an output filename was specified, use it.
                // Otherwise, use the name of the appcast file found in the archive.
                let appcastDestPath = outputPathURL ?? URL(fileURLWithPath: appcastFile,
                                                                relativeTo: archivesSourceDir)

                // Write the appcast
                try writeAppcast(appcastDestPath: appcastDestPath, keys: keys, disableEmbeddedSignWarning: disableSigningWarning, appcast: appcast, fullReleaseNotesLink: fullReleaseNotesURL, preferToEmbedReleaseNotes: embedReleaseNotes, link: link, newChannel: channel, newMinimumUpdateVersion: minimumUpdateVersion, majorVersion: majorVersion, ignoreSkippedUpgradesBelowVersion: ignoreSkippedUpgradesBelowVersion, phasedRolloutInterval: phasedRolloutInterval, criticalUpdateVersion: criticalUpdateVersion, informationalUpdateVersions: informationalUpdateVersions, inlineSignatures: inlineSignatures)
                
                writtenAppcasts.append((appcastDestPath, appcast))

                // Inform the user, pluralizing "update" if necessary
                let changes = appcast.changes
                let numNewUpdates = changes.addedItems.count
                let numExistingUpdates = changes.updatedItems.count
                let numUpdatesRemoved = changes.removedItems.count
                let writtenSignatureFiles = (changes.addedFiles + changes.updatedFiles).filter({ $0.kind == .mlDsaSignature }).map({ $0.url.lastPathComponent })
                let removedSignatureFiles = changes.removedFiles.filter({ $0.kind == .mlDsaSignature }).map({ $0.url.lastPathComponent })
                
                let pluralizeUpdates = { pluralizeWord($0, "update") }
                let newUpdatesString = pluralizeUpdates(numNewUpdates)
                let existingUpdatesString = pluralizeUpdates(numExistingUpdates)
                let removedUpdatesString = pluralizeUpdates(numUpdatesRemoved)
                
                fputs("Wrote \(numNewUpdates) new \(newUpdatesString), updated \(numExistingUpdates) existing \(existingUpdatesString), and removed \(numUpdatesRemoved) old \(removedUpdatesString) in \(appcastFile)\n", stderr)
                
                if writtenSignatureFiles.count > 0 {
                    fputs("Wrote \(writtenSignatureFiles.count) ML-DSA signature \(pluralizeWord(writtenSignatureFiles.count, "file")) alongside the update archives: \(writtenSignatureFiles.joined(separator: ", "))\n", stderr)
                }
                
                if removedSignatureFiles.count > 0 {
                    fputs("Removed \(removedSignatureFiles.count) unused ML-DSA signature \(pluralizeWord(removedSignatureFiles.count, "file")) alongside the update archives: \(removedSignatureFiles.joined(separator: ", "))\n", stderr)
                }
            }
            
            let (movedFiles, prunedFiles) = moveOldUpdatesFromAppcasts(archivesSourceDir: archivesSourceDir, oldFilesDirectory: oldFilesDirectory, cacheDirectory: GenerateAppcast.cacheDirectory, appcasts: Array(appcastsByFeed.values), autoPruneUpdates: autoPruneUpdates)
            if movedFiles.count > 0 {
                fputs("Moved \(movedFiles.count) old update \(pluralizeWord(movedFiles.count, "file")) to \(oldFilesDirectory.lastPathComponent)\n", stderr)
            }
            if prunedFiles.count > 0 {
                fputs("Pruned \(prunedFiles.count) old update \(pluralizeWord(prunedFiles.count, "file"))\n", stderr)
            }
            
            if dump {
                let appcastObjects = writtenAppcasts
                    .sorted(by: { $0.appcastURL.path < $1.appcastURL.path })
                    .map { $0.appcast.changes.jsonObject(appcastURL: $0.appcastURL, relativeTo: archivesSourceDir) }
                
                let dumpObject: [String: Any] = [
                    "appcasts": appcastObjects,
                    "moved": movedFiles.map { $0.jsonObject(relativeTo: archivesSourceDir) },
                    "pruned": prunedFiles.map { reportPath($0, relativeTo: archivesSourceDir) },
                ]
                
                try printJSON(dumpObject)
            }
        } catch {
            fputs("Error generating appcast from directory \(archivesSourceDir.path) \n \(error)\n", stderr)
            throw ExitCode(1)
        }
    }
}

DispatchQueue.global().async(execute: {
    GenerateAppcast.main()
    CFRunLoopStop(CFRunLoopGetMain())
})
CFRunLoopRun()
