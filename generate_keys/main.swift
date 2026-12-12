//
//  main.swift
//  generate_keys
//
//  Created by Kornel on 15/09/2018.
//  Copyright © 2018 Sparkle Project. All rights reserved.
//

import Foundation
import Security
import ArgumentParser

let PRIVATE_KEY_LABEL = "Private key for signing Sparkle updates (PQC)"
let LEGACY_PRIVATE_KEY_LABEL = "Private key for signing Sparkle updates"
let DEFAULT_ACCOUNT = "default"
let LEGACY_DEFAULT_ACCOUNT = "ed25519"

private func commonKeychainItemAttributes(account: String) -> [String: Any] {
    /// Attributes used for both adding a new item and matching an existing one.
    return [
        /// The type of the item (a generic password).
        kSecClass        as String: kSecClassGenericPassword as String,
        
        /// The service string for the item (the Sparkle homepage URL).
        kSecAttrService  as String: "https://sparkle-project.org",
        
        /// The account name for the item (in this case, the key type).
        kSecAttrAccount  as String: account,
        
        /// The protocol used by the service (not actually used, so we claim SSH).
        kSecAttrProtocol as String: kSecAttrProtocolSSH as String,
    ]
}

private func failure(_ message: String) -> Never {
    /// Checking for both `TERM` and `isatty()` correctly detects Xcode.
    if ProcessInfo.processInfo.environment["TERM"] != nil && isatty(STDOUT_FILENO) != 0 {
        print("\u{001b}[1;91mERROR:\u{001b}[0m ", terminator: "")
    } else {
        print("ERROR: ", terminator: "")
    }
    print(message)
    exit(1)
}

private func corruptItemFailure() -> Never {
    failure("""
        Item found, but is corrupt or has been overwritten!

        Please delete the existing item from the keychain and try again.
        """)
}

func findKeychainItemData(account: String) -> Data? {
    var item: CFTypeRef?
    let res = SecItemCopyMatching(commonKeychainItemAttributes(account: account).merging([
        /// Return a matched item's value as a CFData object.
        kSecReturnData as String: kCFBooleanTrue!,
    ], uniquingKeysWith: { $1 }) as CFDictionary, &item)

    switch res {
        case errSecSuccess:
            if let data = item as? Data {
                return data
            } else {
                corruptItemFailure()
            }
        case errSecItemNotFound:
            return nil
        case errSecAuthFailed:
            failure("""
                Access denied. Can't check existing keys in the keychain.
                
                Go to Keychain Access.app, lock the login keychain, then unlock it again.
                """)
        case errSecUserCanceled:
            failure("""
                User canceled the authorization request.
                
                To retry, run this tool again.
                """)
        case errSecInteractionNotAllowed:
            failure("""
                The operating system has blocked access to the Keychain.
                
                You may be trying to run this command from a script over SSH, which is not supported.
                """)
        case let res:
            print("""
                Unable to access an existing item in the Keychain due to an unknown error: \(res).
                
                You can look up this error at <https://osstatus.com/search/results?search=\(res)>
                """)
                // Note: Don't bother percent-encoding `res`, it's always an integer value and will not need escaping.
    }
    exit(1)
}

enum StoredKey {
    case legacy(secret: Data)
    case bundle(PrivateKeyBundle)
}

func findStoredKey(account: String) -> StoredKey? {
    guard let data = findKeychainItemData(account: account) else {
        return nil
    }

    if isEncodedPrivateKeyBundle(data) {
        guard let pem = String(data: data, encoding: .utf8),
              let bundle = decodePrivateKeyBundle(pem) else {
            corruptItemFailure()
        }

        return .bundle(bundle)
    }

    guard let edSecret = Data(base64Encoded: data) else {
        corruptItemFailure()
    }

    return .legacy(secret: edSecret)
}

func generatePublicKeyAndSeed() -> (publicEdKey: Data, seed: Data) {
    var seed = Array<UInt8>(repeating: 0, count: 32)
    var publicEdKey = Array<UInt8>(repeating: 0, count: 32)
    var privateEdKey = Array<UInt8>(repeating: 0, count: 64)

    guard ed25519_create_seed(&seed) == 0 else {
        failure("Unable to initialize random seed. Try restarting your computer.")
    }
    ed25519_create_keypair(&publicEdKey, &privateEdKey, seed)
    
    return (Data(publicEdKey), Data(seed))
}

func generateMLDSASeed() -> Data {
    var seed = Data(count: Int(MLDSA_SEEDBYTES))
    let status = seed.withUnsafeMutableBytes { seedBytes in
        SecRandomCopyBytes(kSecRandomDefault, seedBytes.count, seedBytes.baseAddress!)
    }
    guard status == errSecSuccess else {
        failure("Unable to initialize random seed. Try restarting your computer.")
    }
    return seed
}

func mldsaPublicKey(seed: Data) -> Data {
    var publicKey = Array<UInt8>(repeating: 0, count: Int(MLDSA87_PUBLICKEYBYTES))
    var secretKey = Array<UInt8>(repeating: 0, count: Int(MLDSA87_SECRETKEYBYTES))
    defer {
        secretKey.withUnsafeMutableBytes { secretKeyBytes in
            _ = memset_s(secretKeyBytes.baseAddress, secretKeyBytes.count, 0, secretKeyBytes.count)
        }
    }

    let result = seed.withUnsafeBytes { seedBytes in
        mldsa_sparkle_keypair_internal(&publicKey, &secretKey, seedBytes.bindMemory(to: UInt8.self).baseAddress!)
    }
    guard result == 0 else {
        failure("Unable to derive ML-DSA key pair (error \(result)).")
    }

    return Data(publicKey)
}

func storeSecret(account: String, publicEdKey: Data, secret: Data) {
    addKeychainItem(account: account, comment: "Public key (SUPublicEDKey value) for this key is:\n\n\(publicEdKey.base64EncodedString())", label: LEGACY_PRIVATE_KEY_LABEL, value: secret.base64EncodedData())
}

func storeKeyBundle(account: String, edSecret: Data, mldsaSeed: Data, publicEdKey: Data, publicMLDSAKey: Data) {
    guard let pem = encodePrivateKeyBundle(PrivateKeyBundle(edSecret: edSecret, mldsaSeed: mldsaSeed)) else {
        failure("Unable to encode private keys.")
    }

    addKeychainItem(account: account, comment: "Public keys for this key are:\n\nSUPublicEDKey:\n\(publicEdKey.base64EncodedString())\n\nSUPublicMLDSAKey:\n\(publicMLDSAKey.base64EncodedString())", label: PRIVATE_KEY_LABEL, value: Data(pem.utf8))
}

private func addKeychainItem(account: String, comment: String, label: String, value: Data) {
    let query = commonKeychainItemAttributes(account: account).merging([
        /// Mark the new item as sensitive (requires keychain password to export - e.g. a private key).
        kSecAttrIsSensitive as String: kCFBooleanTrue!,

        /// Mark the new item as permanent (supposedly, "stored in the keychain when created", but not actually
        /// used for generic passwords - we set it anyway for good measure).
        kSecAttrIsPermanent as String: kCFBooleanTrue!,

        /// The label of the new item (shown as its name/title in Keychain Access).
        kSecAttrLabel       as String: label,

        /// A comment regarding the item's content (can be viewed in Keychain Access; we give the public key here).
        kSecAttrComment     as String: comment,

        /// A short description of the item's contents (shown as "kind" in Keychain Access").
        kSecAttrDescription as String: "private key",

        /// The actual data content of the new item.
        kSecValueData       as String: value as CFData
    
    ], uniquingKeysWith: { $1 }) as CFDictionary
    
    switch SecItemAdd(query, nil) {
        case errSecSuccess:
            break
        case errSecDuplicateItem:
            failure("You already have a conflicting key in your Keychain which was not found during lookup.")
        case errSecAuthFailed:
            failure("""
                System denied access to the Keychain. Unable to save the new key.
                Go to Keychain Access.app, lock the login keychain, then unlock it again.
                """)
        case let res:
            failure("""
                The key could not be saved to the Keychain due to an unknown error: \(res).
                
                You can look up this error at <https://osstatus.com/search/results?search=\(res)>
                """)
    }
}

func printNewPublicKeyUsage(_ publicKey: Data) {
    print("""
        A key has been generated and saved in your keychain. Add the `SUPublicEDKey` key to
        the Info.plist of each app for which you intend to use Sparkle for distributing
        updates. It should appear like this:
        
            <key>SUPublicEDKey</key>
            <string>\(publicKey.base64EncodedString())</string>

        """)
}

func printPreExistingPublicKeyUsage(_ publicKey: Data) {
    print("""
        A pre-existing signing key was found. This is how it should appear in your Info.plist:

            <key>SUPublicEDKey</key>
            <string>\(publicKey.base64EncodedString())</string>

        """)
}

func printNewPublicKeysUsage(publicEdKey: Data, publicMLDSAKey: Data) {
    print("""
        A key has been generated and saved in your keychain. Add the `SUPublicEDKey` and
        `SUPublicMLDSAKey` keys to the Info.plist of your app. They should appear like this:

            <key>SUPublicEDKey</key>
            <string>\(publicEdKey.base64EncodedString())</string>
            <key>SUPublicMLDSAKey</key>
            <string>\(publicMLDSAKey.base64EncodedString())</string>

        """)
}

func printPreExistingPublicKeysUsage(publicEdKey: Data, publicMLDSAKey: Data) {
    print("""
        A pre-existing signing key was found. This is how it should appear in your Info.plist:

            <key>SUPublicEDKey</key>
            <string>\(publicEdKey.base64EncodedString())</string>
            <key>SUPublicMLDSAKey</key>
            <string>\(publicMLDSAKey.base64EncodedString())</string>

        """)
}

func readPromptLine(_ message: String) -> String? {
    print(message, terminator: "")
    fflush(stdout)
    return readLine()?.trimmingCharacters(in: .whitespacesAndNewlines)
}

func promptForNewAccountName(sourceAccount: String) -> String {
    while true {
        guard let name = readPromptLine("Enter the new account name: ") else {
            failure("Migration canceled.")
        }

        if name.isEmpty {
            continue
        }

        if name == sourceAccount {
            print("The new account name must be different from \"\(sourceAccount)\".")
            continue
        }

        if findKeychainItemData(account: name) != nil {
            print("A key already exists for the account \"\(name)\". Please choose a different name.")
            continue
        }

        return name
    }
}

func offerMigration(sourceAccount: String, secret: Data, destinationAccount: String?) {
    guard let (_, publicEdKey) = decodePrivateAndPublicEdKeys(secret: secret) else {
        failure("Stored private key must be 32 or 96 bytes (for the older format) decoded. Instead it is \(secret.count) bytes decoded.")
    }

    guard isatty(STDIN_FILENO) != 0 else {
        printPreExistingPublicKeyUsage(publicEdKey)
        print("Note: The signing key for the account \"\(sourceAccount)\" can be migrated to include an ML-DSA key. Run this tool from a terminal to migrate it.")
        return
    }

    let destinationDescription = destinationAccount.map { "the account \"\($0)\"" } ?? "a new account"
    print("""
        A signing key for the account \"\(sourceAccount)\" was found that does not include an ML-DSA key.

        Migrating will copy your existing EdDSA key together with a newly generated ML-DSA key into
        \(destinationDescription). The existing key for the account \"\(sourceAccount)\" will be left unchanged.

        """)

    guard let answer = readPromptLine("Migrate now? [y/N] "), ["y", "yes"].contains(answer.lowercased()) else {
        print("")
        printPreExistingPublicKeyUsage(publicEdKey)
        return
    }

    let newAccount = destinationAccount ?? promptForNewAccountName(sourceAccount: sourceAccount)

    let mldsaSeed = generateMLDSASeed()
    let publicMLDSAKey = mldsaPublicKey(seed: mldsaSeed)

    storeKeyBundle(account: newAccount, edSecret: secret, mldsaSeed: mldsaSeed, publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)

    print("\nMigrated signing key to the account \"\(newAccount)\".\n")

    printNewPublicKeysUsage(publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)
}

func printJSON(_ object: [String: Any]) {
    guard let jsonData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let jsonString = String(data: jsonData, encoding: .utf8) else {
        failure("Unable to encode JSON output.")
    }
    print(jsonString)
}

struct GenerateKeys: ParsableCommand {
    @Option(help: ArgumentHelp("The account name to use when generating or looking up keys from your keychain. If this is not specified, a default global account is used instead. We recommend using different accounts for different organizations."))
    var account: String?

    private var legacyAccount: String {
        return account ?? LEGACY_DEFAULT_ACCOUNT
    }

    @Flag(name: [.customShort("d"), .customLong("dump")], help: ArgumentHelp("Looks up the existing public keys stored in the Keychain and prints them as a JSON object keyed by their Info.plist key names. If no account is specified, the \"\(DEFAULT_ACCOUNT)\" account is used, or the older \"\(LEGACY_DEFAULT_ACCOUNT)\" account if it does not exist."))
    var dump: Bool = false

    @Option(name: .customShort("x"), help: ArgumentHelp("Exports your private keys from your login keychain and writes them to private-key-file. If no account is specified, the \"\(DEFAULT_ACCOUNT)\" account is exported, or the older \"\(LEGACY_DEFAULT_ACCOUNT)\" account if it does not exist. If the private keys contain an ML-DSA key, the format is like PKCS#8 containing EdDSA and ML-DSA keys.", valueName: "private-key-file"))
    var exportedPrivateKeyFile: String?
    
    @Option(name: .customShort("f"), help: ArgumentHelp("Imports the private keys from private-key-file into your keychain instead of generating a new key. This file has likely been exported via -x option from another machine. If no account is specified, a file containing EdDSA and ML-DSA keys is imported into the \"\(DEFAULT_ACCOUNT)\" account, and an older EdDSA-only key file is imported into the \"\(LEGACY_DEFAULT_ACCOUNT)\" account. Importing fails if a key already exists for that account.", valueName: "private-key-file"))
    var importedPrivateKeyFile: String?
    
    @Flag(name: .customShort("p"), help: ArgumentHelp("(DEPRECATED): Looks up and just prints the existing EdDSA public key stored in the Keychain. Please use --dump instead. This option is not supported for signing keys that include an ML-DSA key."))
    var lookUpPublicKey: Bool = false
    
    static var configuration: CommandConfiguration = CommandConfiguration(
        abstract: "Generate public & private keys for signing Sparkle based app updates.",
        discussion: """
        This tool generates a public & private keys and uses the macOS Keychain to store
        the private key for signing app updates which will be distributed via Sparkle.
        This key will be associated with your user account.
        
        Note: You only need one signing key, no matter how many apps you embed Sparkle in.
        
        The keychain may ask permission for this tool to access an existing key, if one
        exists, or for permission to save the new key. You must allow access in order to
        successfully proceed.
        
        In the default mode ran without any arguments, the public key and how it should be used
        in your application's Info.plist will be printed. If a private key was already generated in your Keychain,
        that key will be used and not overridden.
        
        You may additionally use options to only look up the existing public keys for automation (--dump),
        export the private key from your Keychain to a file for transferring the key (-x), or
        import the private key into your Keychain from a file (-f).
        """)
    
    func validate() throws {
        guard !dump || (!lookUpPublicKey && exportedPrivateKeyFile == nil && importedPrivateKeyFile == nil) else {
            throw ValidationError("--dump option cannot be provided together with -p, -x, or -f.")
        }

        if lookUpPublicKey {
            guard exportedPrivateKeyFile == nil && importedPrivateKeyFile == nil else {
                throw ValidationError("-p option cannot be provided together with -x or -f.")
            }
        } else {
            guard exportedPrivateKeyFile == nil || importedPrivateKeyFile == nil else {
                throw ValidationError("Both -x and -f options cannot be provided together.")
            }
        }
    }
    
    private func findExistingStoredKey() -> (account: String, storedKey: StoredKey) {
        if let account = account {
            guard let accountStoredKey = findStoredKey(account: account) else {
                failure("No existing signing key found!")
            }
            return (account, accountStoredKey)
        } else if let defaultStoredKey = findStoredKey(account: DEFAULT_ACCOUNT) {
            return (DEFAULT_ACCOUNT, defaultStoredKey)
        } else if let legacyStoredKey = findStoredKey(account: LEGACY_DEFAULT_ACCOUNT) {
            return (LEGACY_DEFAULT_ACCOUNT, legacyStoredKey)
        } else {
            failure("No existing signing key found!")
        }
    }

    func run() throws {
        if lookUpPublicKey || dump {
            /// Lookup mode - print just the public keys and exit
            let (_, storedKey) = findExistingStoredKey()

            if lookUpPublicKey {
                if case .bundle = storedKey {
                    failure("The -p option is not supported for signing keys that include an ML-DSA key. Please use --dump instead.")
                }
                fputs("Warning: The -p option is deprecated. Please use --dump instead.\n", stderr)
            }

            let publicEdKey: Data
            let publicMLDSAKey: Data?
            switch storedKey {
            case let .bundle(bundle):
                guard let (_, bundlePublicEdKey) = decodePrivateAndPublicEdKeys(secret: bundle.edSecret) else {
                    corruptItemFailure()
                }
                publicEdKey = bundlePublicEdKey
                publicMLDSAKey = mldsaPublicKey(seed: bundle.mldsaSeed)
            case let .legacy(secret):
                guard let (_, legacyPublicEdKey) = decodePrivateAndPublicEdKeys(secret: secret) else {
                    failure("Stored private key must be 32 or 96 bytes (for the older format) decoded. Instead it is \(secret.count) bytes decoded.")
                }
                publicEdKey = legacyPublicEdKey
                publicMLDSAKey = nil
            }

            if dump {
                var publicKeys: [String: Any] = ["SUPublicEDKey": publicEdKey.base64EncodedString()]
                if let publicMLDSAKey {
                    publicKeys["SUPublicMLDSAKey"] = publicMLDSAKey.base64EncodedString()
                }
                printJSON(publicKeys)
            } else {
                print(publicEdKey.base64EncodedString())
            }
        } else if let exportedPrivateKeyFile = exportedPrivateKeyFile {
            /// Export mode - export the key-pair file from the user's keychain
            let exportURL = URL(fileURLWithPath: exportedPrivateKeyFile)
            if let reachable = try? exportURL.checkResourceIsReachable(), reachable {
                failure("private-key-file already exists: \(exportURL.path)")
            }

            let (_, storedKey) = findExistingStoredKey()

            let exportedContents: String
            switch storedKey {
            case let .bundle(bundle):
                guard let pem = encodePrivateKeyBundle(bundle) else {
                    failure("Unable to encode private keys.")
                }
                exportedContents = pem
            case let .legacy(secret):
                exportedContents = secret.base64EncodedString()
            }

            do {
                try exportedContents.write(to: exportURL, atomically: true, encoding: .utf8)
            } catch {
                failure("Failed to write exported file: \(error)")
            }
        } else if let importedPrivateKeyFile = importedPrivateKeyFile {
            /// Import mode - import the specified key-pair file
            let secretBase64File = importedPrivateKeyFile
            let secretBase64: String
            do {
                secretBase64 = try decodeSecretString(filePath: secretBase64File)
            } catch {
                failure("Failed to read private-key-file: \(error.localizedDescription)")
            }

            if isEncodedPrivateKeyBundle(Data(secretBase64.utf8)) {
                guard let bundle = decodePrivateKeyBundle(secretBase64),
                      let (_, publicEdKey) = decodePrivateAndPublicEdKeys(secret: bundle.edSecret) else {
                    failure("Failed to decode the EdDSA and ML-DSA private keys from private-key-file.")
                }

                let importAccount = account ?? DEFAULT_ACCOUNT
                if findKeychainItemData(account: importAccount) != nil {
                    failure("A signing key already exists for the account \"\(importAccount)\".")
                }

                let publicMLDSAKey = mldsaPublicKey(seed: bundle.mldsaSeed)

                print("Importing signing keys..\n")

                storeKeyBundle(account: importAccount, edSecret: bundle.edSecret, mldsaSeed: bundle.mldsaSeed, publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)

                printNewPublicKeysUsage(publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)
            } else {
                guard let secret = Data(base64Encoded: secretBase64, options: .init()) else {
                    failure("Failed to decode base64 encoded key data")
                }
                
                guard let (_, publicEdKey) = decodePrivateAndPublicEdKeys(secret: secret) else {
                    failure("Imported key must be 32 or 96 bytes (for the older format) decoded. Instead it is \(secret.count) bytes decoded.")
                }
                
                if findKeychainItemData(account: legacyAccount) != nil {
                    failure("A signing key already exists for the account \"\(legacyAccount)\".")
                }

                print("Importing signing key..\n")

                storeSecret(account: legacyAccount, publicEdKey: publicEdKey, secret: secret)
                
                printNewPublicKeyUsage(publicEdKey)
            }
        } else {
            /// Default mode - find an existing public key and print its usage, offer to migrate an older key, or generate new keys
            let targetAccount = account ?? DEFAULT_ACCOUNT
            switch findStoredKey(account: targetAccount) {
            case let .bundle(bundle)?:
                guard let (_, publicEdKey) = decodePrivateAndPublicEdKeys(secret: bundle.edSecret) else {
                    corruptItemFailure()
                }
                let publicMLDSAKey = mldsaPublicKey(seed: bundle.mldsaSeed)

                printPreExistingPublicKeysUsage(publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)
            case let .legacy(secret)?:
                offerMigration(sourceAccount: targetAccount, secret: secret, destinationAccount: nil)
            case nil:
                if account == nil, case let .legacy(secret)? = findStoredKey(account: LEGACY_DEFAULT_ACCOUNT) {
                    offerMigration(sourceAccount: LEGACY_DEFAULT_ACCOUNT, secret: secret, destinationAccount: DEFAULT_ACCOUNT)
                } else {
                    print("Generating a new signing key. This may take a moment, depending on your machine.")

                    let (publicEdKey, edSeed) = generatePublicKeyAndSeed()
                    let mldsaSeed = generateMLDSASeed()
                    let publicMLDSAKey = mldsaPublicKey(seed: mldsaSeed)

                    storeKeyBundle(account: targetAccount, edSecret: edSeed, mldsaSeed: mldsaSeed, publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)

                    printNewPublicKeysUsage(publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)
                }
            }
        }
    }
}

GenerateKeys.main()
