//
//  main.swift
//  sign_update
//
//  Created by Kornel on 16/09/2018.
//  Copyright © 2018 Sparkle Project. All rights reserved.
//

import Foundation
import Security
import ArgumentParser

private let defaultAccount = "default"
private let legacyDefaultAccount = "ed25519"

func printJSON(_ object: [String: Any]) throws {
    let jsonData = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    guard let jsonString = String(data: jsonData, encoding: .utf8) else {
        print("ERROR! Unable to encode JSON output as UTF-8")
        throw ExitCode.failure
    }
    print(jsonString)
}

struct MLDSAKeyPair {
    let secretKey: Data
    let publicKey: Data
}

struct SigningKeys {
    let privateEdKey: Data
    let publicEdKey: Data
    let mlDsaKeyPair: MLDSAKeyPair?
}

func mlDsaKeyPair(seed: Data) throws -> MLDSAKeyPair {
    var publicKey = Array<UInt8>(repeating: 0, count: Int(MLDSA87_PUBLICKEYBYTES))
    var secretKey = Array<UInt8>(repeating: 0, count: Int(MLDSA87_SECRETKEYBYTES))
    let result = seed.withUnsafeBytes { seedBytes in
        mldsa_sparkle_keypair_internal(&publicKey, &secretKey, seedBytes.bindMemory(to: UInt8.self).baseAddress!)
    }
    guard result == 0 else {
        print("ERROR! Unable to derive ML-DSA key pair (error \(result)).")
        throw ExitCode.failure
    }
    return MLDSAKeyPair(secretKey: Data(secretKey), publicKey: Data(publicKey))
}

func mlDsaSignature(data: Data, secretKey: Data) throws -> String {
    return try mlDsaSignatureData(data: data, secretKey: secretKey).base64EncodedString()
}

func mlDsaSignatureData(data: Data, secretKey: Data) throws -> Data {
    var signature = Array<UInt8>(repeating: 0, count: Int(MLDSA87_BYTES))
    let result = data.withUnsafeBytes { dataBytes in
        secretKey.withUnsafeBytes { secretKeyBytes in
            mldsa_sparkle_signature(&signature, dataBytes.bindMemory(to: UInt8.self).baseAddress, dataBytes.count, nil, 0, secretKeyBytes.bindMemory(to: UInt8.self).baseAddress!)
        }
    }
    guard result == 0 else {
        print("ERROR! Unable to create ML-DSA signature (error \(result)).")
        throw ExitCode.failure
    }
    return Data(signature)
}

let detachedMLDSASignatureExtension = "mlDsaSignature"

func percentEncodedPathComponent(_ pathComponent: String) -> String {
    let allowedCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return pathComponent.addingPercentEncoding(withAllowedCharacters: allowedCharacters) ?? pathComponent
}

func mlDsaVerify(signature: Data, data: Data, publicKey: Data) -> Bool {
    guard signature.count == Int(MLDSA87_BYTES) else {
        return false
    }
    let result = signature.withUnsafeBytes { signatureBytes in
        data.withUnsafeBytes { dataBytes in
            publicKey.withUnsafeBytes { publicKeyBytes in
                mldsa_sparkle_verify(signatureBytes.bindMemory(to: UInt8.self).baseAddress!, dataBytes.bindMemory(to: UInt8.self).baseAddress, dataBytes.count, nil, 0, publicKeyBytes.bindMemory(to: UInt8.self).baseAddress!)
            }
        }
    }
    return result == 0
}

func signingKeys(bundle: PrivateKeyBundle) throws -> SigningKeys {
    guard let (privateEdKey, publicEdKey) = decodePrivateAndPublicEdKeys(secret: bundle.edSecret) else {
        print("ERROR! Failed to decode EdDSA private key")
        throw ExitCode.failure
    }
    return SigningKeys(privateEdKey: privateEdKey, publicEdKey: publicEdKey, mlDsaKeyPair: try mlDsaKeyPair(seed: bundle.mldsaSeed))
}

func signingKeys(pem: String) throws -> SigningKeys {
    guard let bundle = decodePrivateKeyBundle(pem) else {
        print("ERROR! Failed to decode the EdDSA and ML-DSA private keys")
        throw ExitCode.failure
    }
    return try signingKeys(bundle: bundle)
}

func findKeychainItemData(account: String) throws -> Data? {
    var item: CFTypeRef?
    let res = SecItemCopyMatching([
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "https://sparkle-project.org",
        kSecAttrAccount as String: account,
        kSecAttrProtocol as String: kSecAttrProtocolSSH,
        kSecReturnData as String: kCFBooleanTrue!,
        ] as CFDictionary, &item)
    if res == errSecSuccess {
        guard let encoded = item as? Data else {
            print("ERROR! Unable to decode data from Keychain")
            throw ExitCode.failure
        }

        return encoded
    } else if res == errSecItemNotFound {
        return nil
    } else if res == errSecAuthFailed {
        print("ERROR! Access denied. Can't get keys from the keychain.")
        print("Go to Keychain Access.app, lock the login keychain, then unlock it again.")
    } else if res == errSecUserCanceled {
        print("ABORTED! You've cancelled the request to read the key from the Keychain. Please run the tool again.")
    } else if res == errSecInteractionNotAllowed {
        print("ERROR! The operating system has blocked access to the Keychain.")
    } else {
        print("ERROR! Unable to access required key in the Keychain: \(res) (you can look it up at osstatus.com)")
    }
    throw ExitCode.failure
}

func findKeysInKeychain(account: String?) throws -> SigningKeys {
    let encoded: Data
    if let account = account {
        guard let accountData = try findKeychainItemData(account: account) else {
            print("ERROR! Signing key not found for account \(account). Please run generate_keys tool first or provide key with --key-file <private_key_file>")
            throw ExitCode.failure
        }
        encoded = accountData
    } else if let defaultData = try findKeychainItemData(account: defaultAccount) {
        encoded = defaultData
    } else if let legacyData = try findKeychainItemData(account: legacyDefaultAccount) {
        encoded = legacyData
    } else {
        print("ERROR! Signing key not found. Please run generate_keys tool first or provide key with --key-file <private_key_file>")
        throw ExitCode.failure
    }

    if isEncodedPrivateKeyBundle(encoded) {
        guard let pem = String(data: encoded, encoding: .utf8) else {
            print("ERROR! Unable to decode data from Keychain as UTF-8")
            throw ExitCode.failure
        }
        return try signingKeys(pem: pem)
    }

    guard let secret = Data(base64Encoded: encoded) else {
        print("ERROR! Unable to decode data from Keychain as base64")
        throw ExitCode.failure
    }

    guard let (privateKey, publicKey) = decodePrivateAndPublicEdKeys(secret: secret) else {
        print("ERROR! Key pair data stored in keychain has \(secret.count) bytes which is invalid")
        throw ExitCode.failure
    }

    return SigningKeys(privateEdKey: privateKey, publicEdKey: publicKey, mlDsaKeyPair: nil)
}

func findKeys(inFile secretFile: String) throws -> SigningKeys {
    let secretString: String
    if secretFile == "-" && !FileManager.default.fileExists(atPath: secretFile) {
        guard let stdinData = try FileHandle.standardInput.readToEnd(), let stdinString = String(data: stdinData, encoding: .utf8) else {
            print("ERROR! Unable to read private key from standard input")
            throw ExitCode(1)
        }
        secretString = stdinString.trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
        secretString = try decodeSecretString(filePath: secretFile)
    }

    if isEncodedPrivateKeyBundle(Data(secretString.utf8)) {
        return try signingKeys(pem: secretString)
    }

    let (privateKey, publicKey) = try findKeys(inString: secretString, allowNewFormat: true)
    return SigningKeys(privateEdKey: privateKey, publicEdKey: publicKey, mlDsaKeyPair: nil)
}

func printVerificationFailure(expectedContentLength: UInt64, actualContentLength: Int) {
    print("Error: failed to pass signing verification.")
    let dataBytesCount = UInt64(actualContentLength)
    if expectedContentLength != dataBytesCount {
        print("\(expectedContentLength) bytes were expected to be signed, but actually read \(dataBytesCount) bytes.")
    }
}

func verifyEdSignature(_ signatureData: Data, data dataToVerify: Data, expectedContentLength: UInt64, publicEdKey: Data) throws {
    let signatureBytes = Array(signatureData)
    guard signatureBytes.count == 64 else {
        print("Error: signature passed in has an invalid byte count.")
        throw ExitCode.failure
    }

    let dataBytesToVerify = Array(dataToVerify)
    let publicKeyBytes = Array(publicEdKey)

    if ed25519_verify(signatureBytes, dataBytesToVerify, dataBytesToVerify.count, publicKeyBytes) == 0 {
        printVerificationFailure(expectedContentLength: expectedContentLength, actualContentLength: dataBytesToVerify.count)
        throw ExitCode.failure
    }
}

func verifyMLDSASignature(_ signatureData: Data, data dataToVerify: Data, expectedContentLength: UInt64, publicKey: Data) throws {
    if !mlDsaVerify(signature: signatureData, data: dataToVerify, publicKey: publicKey) {
        printVerificationFailure(expectedContentLength: expectedContentLength, actualContentLength: dataToVerify.count)
        throw ExitCode.failure
    }
}

func decodeBase64Signature(_ base64Signature: String) throws -> Data {
    guard let signatureData = Data(base64Encoded: base64Signature, options: .ignoreUnknownCharacters) else {
        print("Error: failed to decode base64 signature: \(base64Signature)")
        throw ExitCode.failure
    }
    return signatureData
}

func findKeys(inString secretBase64String: String, allowNewFormat: Bool) throws -> (Data, Data) {
    guard let secret = Data(base64Encoded: secretBase64String, options: .init()) else {
        print("ERROR! Failed to decode base64 encoded key data")
        throw ExitCode.failure
    }
    
    guard allowNewFormat || !secretUsesRegularEdSeed(secret: secret) else {
        print("ERROR! Specifying private key as an argument is no longer supported.")
        throw ExitCode.failure
    }
    
    guard let (privateKey, publicKey) = decodePrivateAndPublicEdKeys(secret: secret) else {
        print("ERROR! Imported key must be 64 bytes or 96 bytes (for the older format) decoded. Instead it is \(secret.count) bytes decoded.")
        throw ExitCode.failure
    }
    
    return (privateKey, publicKey)
}

struct SignUpdate: ParsableCommand {
    static let programName = "sign_update"
    
    @Option(help: ArgumentHelp("The account name in your keychain associated with your private keys to use for signing. If this is not specified, the \"\(defaultAccount)\" account is used, or the older \"\(legacyDefaultAccount)\" account if it does not exist."))
    var account: String?

    @Flag(help: ArgumentHelp("Verify that the file is signed correctly. If this is set, a second argument <verify-signature> denoting the signature must be passed after the <update-path>.", valueName: "verify"))
    var verify: Bool = false
    
    @Option(name: [.customShort("f"), .customLong("key-file")], help: ArgumentHelp("Path to the file containing the private keys exported by generate_keys. '-' can be used to echo the private keys from a 'secret' environment variable to the standard input stream. For example: echo \"$PRIVATE_KEY_SECRET\" | ./\(programName) --key-file -", valueName: "private-key-file"))
    var privateKeyFile: String?

    @Flag(name: [.customShort("d"), .customLong("dump")], help: ArgumentHelp("Prints all signing metadata as a JSON object instead of appcast attributes. Signatures are included inline and no detached ML-DSA signature file is written. This option is not supported for signing XML files."))
    var dump: Bool = false

    @Flag(name: [.customShort("i"), .customLong("inline-signature")], help: ArgumentHelp("Outputs the ML-DSA signature inline when signing an update archive. By default, the ML-DSA signature is instead written to a detached <file-path>.\(detachedMLDSASignatureExtension) file beside the archive, overwriting any existing file, and its relative URL and the SHA-512 digest of the archive are output."))
    var inlineSignature: Bool = false

    @Argument(help: "The update archive, delta update, package (pkg), release notes file, or update feed (xml) to sign or verify. If the file is a update feed (xml), the file will be modified to include the generated signature. If the file is a release notes file, the file may also be updated to include a warning that it is signed (unless --disable-signing-warning is specified).")
    var filePath: String
    
    @Flag(name: .long, help: ArgumentHelp("Disables adding a warning to signed appcast and release note files explaining that further modifications will require re-signing them. This flag has no effect if the files already have a signing warning embedded."))
    var disableSigningWarning: Bool = false
    
    @Argument(help: "The signature to verify when --verify is passed. Don't pass this option for verifying appcast XML feeds, which already have a signature embedded.")
    var verifySignature: String?
    
    @Option(name: .customLong("ed-key-file"), help: .hidden)
    var deprecatedEdKeyFile: String?
    
    @Flag(name: .customShort("p"), help: ArgumentHelp("(DEPRECATED): Only prints the EdDSA signature when signing a file without extra metadata. Please use --dump instead. This option is not supported for signing keys that include an ML-DSA key. For signing XML files, nothing will be printed because the signature is embedded inside the file."))
    var printOnlySignature: Bool = false
    
    @Option(name: .customShort("s"), help: ArgumentHelp("(DEPRECATED): The private EdDSA (ed25519) key. Please use the Keychain, or pass the key as standard input when using --key-file - instead. This option is no longer supported for newly generated keys.", valueName: "private-key"))
    var privateKey: String?
    
    static var configuration: CommandConfiguration = CommandConfiguration(
        abstract: "Sign or verify an update file using your signing keys.",
        discussion:
            """
            sign_update can be used to sign or verify update archives, delta updates, pkg updates, appcast feeds, and release note files.
            
            The signing keys are automatically read from the Keychain if no <private-key-file> is specified.
            
            For signing update archives, sign_update will output signature and length attributes to use for your update's appcast item enclosure. If your signing keys include an ML-DSA key, the ML-DSA signature is written to a detached <file-path>.\(detachedMLDSASignatureExtension) file beside the archive, and its relative URL and the SHA-512 digest of the archive are output alongside the EdDSA signature. The digest is required to be included whenever the signature is detached. Use -i to output the ML-DSA signature inline instead.

            For signing release note files, sign_update will output an EdDSA signature, a SHA-512 digest, and length attributes to use for your update's appcast releaseNotesLink. A SHA-512 digest is only output if your signing keys include an ML-DSA key. Additionally, the release notes file may be modified to include a warning about making future modifications to the file (unless --disable-signing-warning is specified).
            
            For signing appcast feeds, sign_update will embed the signature inside the XML file and include a warning about making future modifications to the file (unless --disable-signing-warning is specified).
            
            For automation, you can use --dump to print all signing metadata as JSON.
            """)
    
    private var filePathIsFeed: Bool {
        return filePath.hasSuffix(".xml") || filePath.hasSuffix(".XML")
    }
    
    private var filePathIsHTMLReleaseNotes: Bool {
        return filePath.hasSuffix(".html") ||
               filePath.hasSuffix(".htm")
    }
    
    private var filePathIsMarkdownReleaseNotes: Bool {
        return filePath.hasSuffix(".md") ||
               filePath.hasSuffix(".markdown")
    }
    
    private var filePathIsReleaseNotes: Bool {
        return filePath.hasSuffix(".txt") ||
               self.filePathIsMarkdownReleaseNotes ||
               self.filePathIsHTMLReleaseNotes
    }
    
    func validate() throws {
        guard privateKeyFile == nil || deprecatedEdKeyFile == nil else {
            throw ValidationError("Both --key-file <private-key-file> and --ed-key-file <private-key-file> options cannot be provided.")
        }

        guard privateKey == nil || (privateKeyFile == nil && deprecatedEdKeyFile == nil) else {
            throw ValidationError("Both --key-file <private-key-file> and -s <private-key> options cannot be provided.")
        }

        guard !dump || (!printOnlySignature && !verify) else {
            throw ValidationError("--dump option cannot be provided together with -p or --verify.")
        }

        guard !dump || !self.filePathIsFeed else {
            throw ValidationError("--dump option is not supported for signing appcast feeds, which have their signatures embedded.")
        }

        guard !inlineSignature || (!printOnlySignature && !dump && !verify && !self.filePathIsFeed && !self.filePathIsReleaseNotes) else {
            throw ValidationError("-i option can only be provided when signing an update archive without --dump or -p.")
        }

        guard !verify || verifySignature != nil || self.filePathIsFeed else {
            throw ValidationError("<verify-signature> must be passed as a second argument after <file-path> if --verify is passed.")
        }
        
        guard !self.filePathIsFeed || verifySignature == nil else {
            throw ValidationError("<verify-signature> must not be passed for signing appcast feeds, which already have the signature embedded.")
        }
        
        guard !verify || !printOnlySignature else {
            throw ValidationError("Both --verify and -p options cannot be provided.")
        }
    }
    
    func run() throws {
        let keys: SigningKeys

        if let privateKey = privateKey?.trimmingCharacters(in: .whitespacesAndNewlines) {
            fputs("Warning: The -s option for passing the private EdDSA key is insecure and deprecated. Please see its help usage for more information.\n", stderr)

            let (priv, pub) = try findKeys(inString: privateKey, allowNewFormat: false)
            keys = SigningKeys(privateEdKey: priv, publicEdKey: pub, mlDsaKeyPair: nil)
        } else if let privateKeyFile = privateKeyFile {
            keys = try findKeys(inFile: privateKeyFile)
        } else if let deprecatedEdKeyFile = deprecatedEdKeyFile {
            fputs("Warning: The --ed-key-file option is deprecated. Please use --key-file or -f instead.\n", stderr)

            keys = try findKeys(inFile: deprecatedEdKeyFile)
        } else {
            keys = try findKeysInKeychain(account: account)
        }

        if printOnlySignature {
            guard keys.mlDsaKeyPair == nil else {
                print("ERROR! The -p option is not supported for signing keys that include an ML-DSA key. Please use --dump instead.")
                throw ExitCode.failure
            }
            fputs("Warning: The -p option is deprecated. Please use --dump instead.\n", stderr)
        }

        let fileURL = URL(fileURLWithPath: filePath, isDirectory: false).resolvingSymlinksInPath()
    
        let data = try Data.init(contentsOf: fileURL, options: .mappedIfSafe)
        if verify {
            // Verify the signature
            
            if let verifySignature {
                let signatureData = try decodeBase64Signature(verifySignature)

                if signatureData.count == Int(MLDSA87_BYTES) {
                    guard !self.filePathIsReleaseNotes else {
                        print("Error: ML-DSA signatures are not used for release notes.")
                        throw ExitCode.failure
                    }

                    guard let mlDsaKeyPair = keys.mlDsaKeyPair else {
                        print("Error: an ML-DSA signature was passed in, but the signing keys do not include an ML-DSA key.")
                        throw ExitCode.failure
                    }

                    try verifyMLDSASignature(signatureData, data: data, expectedContentLength: UInt64(data.count), publicKey: mlDsaKeyPair.publicKey)
                } else {
                    try verifyEdSignature(signatureData, data: data, expectedContentLength: UInt64(data.count), publicEdKey: keys.publicEdKey)
                }
            } else {
                assert(self.filePathIsFeed)

                var processedBase64Signature: NSString? = nil
                var processedMLDSABase64Signature: NSString? = nil
                var processedExpectedContentLength: UInt64 = 0
                let dataToVerify = SPUExtractAppcastContent(data, &processedBase64Signature, &processedMLDSABase64Signature, &processedExpectedContentLength)

                guard let processedBase64Signature else {
                    print("Error: failed to extract signature from appcast. Is the appcast signed?")
                    throw ExitCode.failure
                }

                try verifyEdSignature(try decodeBase64Signature(processedBase64Signature as String), data: dataToVerify, expectedContentLength: processedExpectedContentLength, publicEdKey: keys.publicEdKey)

                if let mlDsaKeyPair = keys.mlDsaKeyPair {
                    guard let processedMLDSABase64Signature else {
                        print("Error: failed to extract ML-DSA signature from appcast. Is the appcast signed with an ML-DSA key?")
                        throw ExitCode.failure
                    }

                    try verifyMLDSASignature(try decodeBase64Signature(processedMLDSABase64Signature as String), data: dataToVerify, expectedContentLength: processedExpectedContentLength, publicKey: mlDsaKeyPair.publicKey)
                }
            }
        } else {
            // Sign the update
            if self.filePathIsFeed {
                let contentData = SPUExtractAppcastContent(data, nil, nil, nil)
                
                let dataToSign: Data = disableSigningWarning ? contentData : addSignWarningToAppcast(data: contentData)
                let addedSignWarningToAppcast = (contentData.count != dataToSign.count)
                let mlDsaSigner: ((Data) throws -> String)?
                if let mlDsaKeyPair = keys.mlDsaKeyPair {
                    mlDsaSigner = { contentData in
                        try mlDsaSignature(data: contentData, secretKey: mlDsaKeyPair.secretKey)
                    }
                } else {
                    mlDsaSigner = nil
                }
                let signedData = try signAppcast(data: dataToSign, publicEdKey: keys.publicEdKey, privateEdKey: keys.privateEdKey, mlDsaSigner: mlDsaSigner)
                try signedData.write(to: fileURL, options: .atomic)

                if !printOnlySignature {
                    if !addedSignWarningToAppcast {
                        print("<!-- Updated signature inside \(fileURL.lastPathComponent) -->")
                    } else {
                        print("<!-- Updated signature inside \(fileURL.lastPathComponent) and added warning for making further modifications. -->")
                    }
                }
            } else {
                let signedData: Data
                let updatedSigningWarningInReleaseNotes: Bool
                
                if disableSigningWarning || (!self.filePathIsHTMLReleaseNotes && !self.filePathIsMarkdownReleaseNotes) {
                    signedData = data
                    updatedSigningWarningInReleaseNotes = false
                } else {
                    if let updatedDataForSigning = updateHTMLCommentSigningWarningInReleaseNotes(data: data) {
                        do {
                            try updatedDataForSigning.write(to: fileURL, options: .atomic)
                            signedData = updatedDataForSigning
                            updatedSigningWarningInReleaseNotes = true
                        } catch {
                            // Fallback to original data if the release notes is not updatable
                            signedData = data
                            updatedSigningWarningInReleaseNotes = false
                        }
                    } else {
                        signedData = data
                        updatedSigningWarningInReleaseNotes = false
                    }
                }
                
                let sig = edSignature(data: signedData, publicEdKey: keys.publicEdKey, privateEdKey: keys.privateEdKey)

                let mlDsaSignatureBytes: Data?
                if let mlDsaKeyPair = keys.mlDsaKeyPair, !self.filePathIsReleaseNotes, !printOnlySignature {
                    mlDsaSignatureBytes = try mlDsaSignatureData(data: signedData, secretKey: mlDsaKeyPair.secretKey)
                } else {
                    mlDsaSignatureBytes = nil
                }

                if printOnlySignature {
                    print(sig)
                } else if dump {
                    var metadata: [String: Any] = [
                        "edSignature": sig,
                        "length": signedData.count,
                    ]
                    if let mlDsaSignatureBytes {
                        metadata["mlDsaSignature"] = mlDsaSignatureBytes.base64EncodedString()
                    }
                    if keys.mlDsaKeyPair != nil {
                        metadata["sha512Digest"] = sha512Digest(data: signedData)
                    }
                    try printJSON(metadata)
                } else {
                    let mlDsaAttributes: String
                    if let mlDsaSignatureBytes {
                        if inlineSignature {
                            mlDsaAttributes = " sparkle:mlDsaSignature=\"\(mlDsaSignatureBytes.base64EncodedString())\""
                        } else {
                            let signatureFileURL = fileURL.appendingPathExtension(detachedMLDSASignatureExtension)
                            do {
                                // Note this will overwrite existing signature files
                                try Data(mlDsaSignatureBytes.base64EncodedString().utf8).write(to: signatureFileURL, options: .atomic)
                            } catch {
                                print("Error: failed to write ML-DSA signature file to \(signatureFileURL.path): \(error)")
                                throw ExitCode.failure
                            }

                            mlDsaAttributes = " sparkle:mlDsaSignatureURL=\"\(percentEncodedPathComponent(signatureFileURL.lastPathComponent))\" sparkle:sha512Digest=\"\(sha512Digest(data: signedData))\""
                        }
                    } else {
                        mlDsaAttributes = ""
                    }

                    if self.filePathIsReleaseNotes {
                        if updatedSigningWarningInReleaseNotes {
                            print("<!-- Updated \(fileURL.lastPathComponent) by adding warning for making further modifications. -->")
                        }
                        let digestAttribute = (keys.mlDsaKeyPair != nil) ? " sparkle:sha512Digest=\"\(sha512Digest(data: signedData))\"" : ""
                        print("sparkle:edSignature=\"\(sig)\"\(digestAttribute) sparkle:length=\"\(signedData.count)\"")
                    } else {
                        print("sparkle:edSignature=\"\(sig)\"\(mlDsaAttributes) length=\"\(signedData.count)\"")
                    }
                }
            }
        }
    }
}

SignUpdate.main()
