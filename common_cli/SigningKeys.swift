//
//  SigningKeys.swift
//  Sparkle
//
//  Created on 12/16/26.
//  Copyright © 2026 Sparkle Project. All rights reserved.
//

import Foundation
import Security
import ArgumentParser

let defaultAccount = "default"
let legacyDefaultAccount = "ed25519"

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
    guard signature.count == Int(MLDSA87_BYTES), publicKey.count == Int(MLDSA87_PUBLICKEYBYTES) else {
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

func findKeychainItemDataWithFallback(account: String?) throws -> Data? {
    if let account {
        return try findKeychainItemData(account: account)
    }

    if let defaultData = try findKeychainItemData(account: defaultAccount) {
        return defaultData
    }

    return try findKeychainItemData(account: legacyDefaultAccount)
}

func findKeysInKeychain(account: String?) throws -> SigningKeys {
    guard let encoded = try findKeychainItemDataWithFallback(account: account) else {
        let accountDescription = account.map { " for account \($0)" } ?? ""
        print("ERROR! Signing key not found\(accountDescription). Please run generate_keys tool first or provide key with --key-file <private_key_file>")
        throw ExitCode.failure
    }

    return try signingKeys(keychainData: encoded)
}

func signingKeys(keychainData encoded: Data) throws -> SigningKeys {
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
        secretString = try readSecretString(filePath: secretFile)
    }

    if isEncodedPrivateKeyBundle(Data(secretString.utf8)) {
        return try signingKeys(pem: secretString)
    }

    let (privateKey, publicKey) = try findKeys(inString: secretString, allowNewFormat: true)
    return SigningKeys(privateEdKey: privateKey, publicEdKey: publicKey, mlDsaKeyPair: nil)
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
        print("ERROR! Imported key must be 32 bytes or 96 bytes (for the older format) decoded. Instead it is \(secret.count) bytes decoded.")
        throw ExitCode.failure
    }
    
    return (privateKey, publicKey)
}
