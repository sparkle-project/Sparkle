//
//  main.swift
//  sign_update
//
//  Created by Kornel on 16/09/2018.
//  Copyright © 2018 Sparkle Project. All rights reserved.
//

import Foundation
import Security
import CryptoKit
import ArgumentParser

func printJSON(_ object: [String: Any]) throws {
    let jsonData = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    guard let jsonString = String(data: jsonData, encoding: .utf8) else {
        print("ERROR! Unable to encode JSON output as UTF-8")
        throw ExitCode.failure
    }
    print(jsonString)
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

func verifySHA512Digest(_ base64Digest: String, data dataToVerify: Data) throws {
    guard let digestData = Data(base64Encoded: base64Digest, options: .ignoreUnknownCharacters) else {
        print("Error: failed to decode base64 SHA-512 digest: \(base64Digest)")
        throw ExitCode.failure
    }

    guard digestData == Data(SHA512.hash(data: dataToVerify)) else {
        print("Error: failed to pass SHA-512 digest verification.")
        throw ExitCode.failure
    }
}

struct PublicKeys {
    let publicEdKey: Data?
    let publicMLDSAKey: Data?
}

func decodePublicKey(_ value: Any?, keyName: String, expectedLength: Int) throws -> Data? {
    guard let value else {
        return nil
    }

    guard let base64Key = value as? String,
          let keyData = Data(base64Encoded: base64Key.trimmingCharacters(in: .whitespacesAndNewlines)),
          keyData.count == expectedLength else {
        print("Error: \(keyName) is not a valid public key.")
        throw ExitCode.failure
    }

    return keyData
}

func findPublicKeys(inBundleAtPath bundlePath: String) throws -> PublicKeys {
    let bundleURL = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath()

    var isDirectory: ObjCBool = false
    let infoPlistURL: URL
    if FileManager.default.fileExists(atPath: bundleURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
        infoPlistURL = bundleURL.appendingPathComponent("Contents").appendingPathComponent("Info.plist")
    } else {
        infoPlistURL = bundleURL
    }

    let infoPlistData: Data
    do {
        infoPlistData = try Data(contentsOf: infoPlistURL)
    } catch {
        print("Error: failed to read \(infoPlistURL.path): \(error)")
        throw ExitCode.failure
    }

    guard let infoPlist = (try? PropertyListSerialization.propertyList(from: infoPlistData, format: nil)) as? [String: Any] else {
        print("Error: \(infoPlistURL.path) is not a valid Info.plist.")
        throw ExitCode.failure
    }

    let publicEdKey = try decodePublicKey(infoPlist[SUPublicEDKeyKey], keyName: SUPublicEDKeyKey, expectedLength: 32)
    let publicMLDSAKey = try decodePublicKey(infoPlist[SUPublicMLDSAKeyKey], keyName: SUPublicMLDSAKeyKey, expectedLength: Int(MLDSA87_PUBLICKEYBYTES))

    guard publicEdKey != nil || publicMLDSAKey != nil else {
        print("Error: \(infoPlistURL.path) does not contain \(SUPublicEDKeyKey) or \(SUPublicMLDSAKeyKey).")
        throw ExitCode.failure
    }

    return PublicKeys(publicEdKey: publicEdKey, publicMLDSAKey: publicMLDSAKey)
}

struct SignUpdate: ParsableCommand {
    static let programName = "sign_update"
    
    @Option(help: ArgumentHelp("The account name in your keychain associated with your private keys to use for signing. If this is not specified, the \"\(defaultAccount)\" account is used, or the older \"\(legacyDefaultAccount)\" account if it does not exist."))
    var account: String?

    @Flag(help: ArgumentHelp("Verify that the file is signed correctly. If this is set, a second argument <verify-signature> denoting the signature must be passed after the <file-path>, except for appcast feeds, which have their signatures embedded. For update archives, if <verify-signature> is not passed, the detached <file-path>.\(detachedMLDSASignatureExtension) ML-DSA signature file beside the archive is verified instead.", valueName: "verify"))
    var verify: Bool = false
    
    @Option(help: ArgumentHelp("Verify that the SHA-512 digest of the file matches the base64 encoded <sha512-digest>. This can be used on its own or together with --verify.", valueName: "sha512-digest"))
    var verifyDigest: String?
    
    @Option(name: [.customShort("b"), .customLong("bundle")], help: ArgumentHelp("Use the public keys from the app bundle or Info.plist at <bundle-path> instead of your private signing keys when --verify is passed. Each signature embedded in an appcast feed is only required if the bundle has a public key for it.", valueName: "bundle-path"))
    var bundlePath: String?
    
    @Option(name: [.customShort("f"), .customLong("key-file")], help: ArgumentHelp("Path to the file containing the private keys exported by generate_keys. '-' can be used to echo the private keys from a 'secret' environment variable to the standard input stream. For example: echo \"$PRIVATE_KEY_SECRET\" | ./\(programName) --key-file -", valueName: "private-key-file"))
    var privateKeyFile: String?

    @Flag(name: [.customShort("d"), .customLong("dump")], help: ArgumentHelp("Prints all signing metadata as a JSON object instead of appcast attributes. Signatures are included inline and no detached ML-DSA signature file is written. This option is not supported for signing XML files."))
    var dump: Bool = false

    @Flag(name: [.customShort("i"), .customLong("inline-signatures")], help: ArgumentHelp("Outputs the ML-DSA signature inline when signing an update archive. By default, the ML-DSA signature is instead written to a detached <file-path>.\(detachedMLDSASignatureExtension) file beside the archive, overwriting any existing file, and its relative URL and the SHA-512 digest of the archive are output."))
    var inlineSignatures: Bool = false

    @Argument(help: "The update archive, delta update, package (pkg), release notes file, or update feed (xml) to sign or verify. If the file is a update feed (xml), the file will be modified to include the generated signature. If the file is a release notes file, the file may also be updated to include a warning that it is signed (unless --disable-signing-warning is specified).")
    var filePath: String
    
    @Flag(name: .long, help: ArgumentHelp("Disables adding a warning to signed appcast and release note files explaining that further modifications will require re-signing them. This flag has no effect if the files already have a signing warning embedded."))
    var disableSigningWarning: Bool = false
    
    @Argument(help: "The EdDSA or ML-DSA signature to verify when --verify is passed. Don't pass this option for verifying appcast XML feeds, which already have a signature embedded. If this is not passed when verifying an update archive, the detached <file-path>.\(detachedMLDSASignatureExtension) ML-DSA signature file beside the archive is verified instead.")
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
            
            The signing keys are automatically read from the Keychain if no <private-key-file> is specified. To verify a file without your private keys, pass --bundle with --verify to read the public keys from your app bundle or Info.plist instead.
            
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
        guard bundlePath == nil || verify else {
            throw ValidationError("-b, --bundle option can only be provided together with --verify.")
        }

        guard bundlePath == nil || (account == nil && privateKeyFile == nil && deprecatedEdKeyFile == nil && privateKey == nil) else {
            throw ValidationError("-b, --bundle option cannot be provided together with --account, --key-file, or -s.")
        }

        guard privateKeyFile == nil || deprecatedEdKeyFile == nil else {
            throw ValidationError("Both --key-file <private-key-file> and --ed-key-file <private-key-file> options cannot be provided.")
        }

        guard privateKey == nil || (privateKeyFile == nil && deprecatedEdKeyFile == nil) else {
            throw ValidationError("Both --key-file <private-key-file> and -s <private-key> options cannot be provided.")
        }

        guard !dump || (!printOnlySignature && !verify && verifyDigest == nil) else {
            throw ValidationError("--dump option cannot be provided together with -p, --verify, or --verify-digest.")
        }

        guard !dump || !self.filePathIsFeed else {
            throw ValidationError("--dump option is not supported for signing appcast feeds, which have their signatures embedded.")
        }

        guard !inlineSignatures || (!printOnlySignature && !dump && !verify && verifyDigest == nil && !self.filePathIsFeed && !self.filePathIsReleaseNotes) else {
            throw ValidationError("-i option can only be provided when signing an update archive without --dump or -p.")
        }

        guard verifyDigest == nil || !self.filePathIsFeed else {
            throw ValidationError("--verify-digest option is not supported for appcast feeds.")
        }
        
        guard verifyDigest == nil || !printOnlySignature else {
            throw ValidationError("Both --verify-digest and -p options cannot be provided.")
        }
        
        guard verifyDigest == nil || verify || verifySignature == nil else {
            throw ValidationError("<verify-signature> must not be passed with --verify-digest unless --verify is also passed.")
        }
        
        guard !verify || verifySignature != nil || !self.filePathIsReleaseNotes else {
            throw ValidationError("<verify-signature> must be passed as a second argument after <file-path> if --verify is passed for release notes.")
        }
        
        guard !self.filePathIsFeed || verifySignature == nil else {
            throw ValidationError("<verify-signature> must not be passed for signing appcast feeds, which already have the signature embedded.")
        }
        
        guard !verify || !printOnlySignature else {
            throw ValidationError("Both --verify and -p options cannot be provided.")
        }
    }
    
    private func loadSigningKeys() throws -> SigningKeys {
        if let privateKey = privateKey?.trimmingCharacters(in: .whitespacesAndNewlines) {
            fputs("Warning: The -s option for passing the private EdDSA key is insecure and deprecated. Please see its help usage for more information.\n", stderr)

            let (priv, pub) = try findKeys(inString: privateKey, allowNewFormat: false)
            return SigningKeys(privateEdKey: priv, publicEdKey: pub, mlDsaKeyPair: nil)
        } else if let privateKeyFile = privateKeyFile {
            return try findKeys(inFile: privateKeyFile)
        } else if let deprecatedEdKeyFile = deprecatedEdKeyFile {
            fputs("Warning: The --ed-key-file option is deprecated. Please use --key-file or -f instead.\n", stderr)

            return try findKeys(inFile: deprecatedEdKeyFile)
        } else {
            return try findKeysInKeychain(account: account)
        }
    }
    
    func run() throws {
        let fileURL = URL(fileURLWithPath: filePath, isDirectory: false).resolvingSymlinksInPath()
    
        let data = try Data.init(contentsOf: fileURL, options: .mappedIfSafe)

        if let verifyDigest {
            try verifySHA512Digest(verifyDigest, data: data)
            guard verify else {
                return
            }
        }

        if verify {
            // Verify the signature
            
            let publicKeys: PublicKeys
            if let bundlePath {
                publicKeys = try findPublicKeys(inBundleAtPath: bundlePath)
            } else {
                let keys = try loadSigningKeys()
                publicKeys = PublicKeys(publicEdKey: keys.publicEdKey, publicMLDSAKey: keys.mlDsaKeyPair?.publicKey)
            }
            
            if let verifySignature {
                let signatureData = try decodeBase64Signature(verifySignature)

                if signatureData.count == Int(MLDSA87_BYTES) {
                    guard !self.filePathIsReleaseNotes else {
                        print("Error: ML-DSA signatures are not used for release notes.")
                        throw ExitCode.failure
                    }

                    guard let publicMLDSAKey = publicKeys.publicMLDSAKey else {
                        print("Error: an ML-DSA signature was passed in, but \(bundlePath != nil ? "the bundle does not include an ML-DSA public key" : "the signing keys do not include an ML-DSA key").")
                        throw ExitCode.failure
                    }

                    try verifyMLDSASignature(signatureData, data: data, expectedContentLength: UInt64(data.count), publicKey: publicMLDSAKey)
                } else {
                    guard signatureData.count == 64 else {
                        print("Error: signature passed in has an invalid byte count.")
                        throw ExitCode.failure
                    }

                    guard let publicEdKey = publicKeys.publicEdKey else {
                        print("Error: an EdDSA signature was passed in, but the bundle does not include an EdDSA public key.")
                        throw ExitCode.failure
                    }

                    try verifyEdSignature(signatureData, data: data, expectedContentLength: UInt64(data.count), publicEdKey: publicEdKey)
                }
            } else if !self.filePathIsFeed {
                let signatureFileURL = fileURL.appendingPathExtension(detachedMLDSASignatureExtension)
                guard FileManager.default.fileExists(atPath: signatureFileURL.path) else {
                    print("Error: <verify-signature> (EdDSA or ML-DSA signature) must be passed as a second argument after <file-path>, or a detached ML-DSA signature file must exist at \(signatureFileURL.path).")
                    throw ExitCode.failure
                }

                let base64Signature: String
                do {
                    base64Signature = try String(contentsOf: signatureFileURL, encoding: .utf8)
                } catch {
                    print("Error: failed to read detached ML-DSA signature file at \(signatureFileURL.path): \(error)")
                    throw ExitCode.failure
                }

                let signatureData = try decodeBase64Signature(base64Signature)
                guard signatureData.count == Int(MLDSA87_BYTES) else {
                    print("Error: \(signatureFileURL.path) does not contain a valid ML-DSA signature.")
                    throw ExitCode.failure
                }

                guard let publicMLDSAKey = publicKeys.publicMLDSAKey else {
                    print("Error: found a detached ML-DSA signature file at \(signatureFileURL.path), but \(bundlePath != nil ? "the bundle does not include an ML-DSA public key" : "the signing keys do not include an ML-DSA key").")
                    throw ExitCode.failure
                }

                guard mlDsaVerify(signature: signatureData, data: data, publicKey: publicMLDSAKey) else {
                    print("Error: failed to pass signing verification using detached ML-DSA signature file at \(signatureFileURL.path).")
                    throw ExitCode.failure
                }
            } else {
                assert(self.filePathIsFeed)

                var processedBase64Signature: NSString? = nil
                var processedMLDSABase64Signature: NSString? = nil
                var processedExpectedContentLength: UInt64 = 0
                let dataToVerify = SPUExtractAppcastContent(data, &processedBase64Signature, &processedMLDSABase64Signature, &processedExpectedContentLength)

                if let publicEdKey = publicKeys.publicEdKey {
                    guard let processedBase64Signature else {
                        print("Error: failed to extract signature from appcast. Is the appcast signed?")
                        throw ExitCode.failure
                    }

                    try verifyEdSignature(try decodeBase64Signature(processedBase64Signature as String), data: dataToVerify, expectedContentLength: processedExpectedContentLength, publicEdKey: publicEdKey)
                }

                if let publicMLDSAKey = publicKeys.publicMLDSAKey {
                    guard let processedMLDSABase64Signature else {
                        print("Error: failed to extract ML-DSA signature from appcast. Is the appcast signed with an ML-DSA key?")
                        throw ExitCode.failure
                    }

                    try verifyMLDSASignature(try decodeBase64Signature(processedMLDSABase64Signature as String), data: dataToVerify, expectedContentLength: processedExpectedContentLength, publicKey: publicMLDSAKey)
                }
            }
        } else {
            let keys = try loadSigningKeys()

            if printOnlySignature {
                guard keys.mlDsaKeyPair == nil else {
                    print("ERROR! The -p option is not supported for signing keys that include an ML-DSA key. Please use --dump instead.")
                    throw ExitCode.failure
                }
                fputs("Warning: The -p option is deprecated. Please use --dump instead.\n", stderr)
            }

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
                        if inlineSignatures {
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
