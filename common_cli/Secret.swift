//
//  secret.swift
//  Sparkle
//
//  Created on 11/19/23.
//  Copyright © 2023 Sparkle Project. All rights reserved.
//

import Foundation

func secretUsesRegularEdSeed(secret: Data) -> Bool {
    return (secret.count == 32)
}

func secretUsesOldHashedEdSeed(secret: Data) -> Bool {
    return (secret.count == 64 + 32)
}

// Secret is the data we store in the keychain
// For newer generated keys, secret is the private seed
// For older generated keys, secret is the private orlp/Ed25519 key concatenated with the public key
// If the secret is of invalid length, this returns nil
func decodePrivateAndPublicEdKeys(secret: Data) -> (privateKey: Data, publicKey: Data)? {
    let privateKey: Data
    let publicKey: Data
    
    if secretUsesRegularEdSeed(secret: secret) {
        let seed = secret
        
        var privateEdKey = Array<UInt8>(repeating: 0, count: 64)
        var publicEdKey = Array<UInt8>(repeating: 0, count: 32)
        seed.withUnsafeBytes { seedBytes in
            let seedBuffer: UnsafePointer<UInt8> = seedBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
            ed25519_create_keypair(&publicEdKey, &privateEdKey, seedBuffer)
        }
        
        privateKey = Data(privateEdKey)
        publicKey = Data(publicEdKey)
    } else if secretUsesOldHashedEdSeed(secret: secret) {
        privateKey = secret[0..<64]
        publicKey = secret[64...]
    } else {
        return nil
    }
    
    return (privateKey, publicKey)
}

enum DecodeSecretStringError : LocalizedError {
    case unableToReadData
    case unableToDecodeDataAsUTF8String
    
    public var errorDescription: String? {
        switch self {
        case .unableToReadData:
            return "Unable to read EdDSA private key data"
        case .unableToDecodeDataAsUTF8String:
            return "Unable to read EdDSA private key data as UTF-8 string"
        }
    }
}

// Reads secret base64 string from a file
func decodeSecretString(filePath: String) throws -> String {
    // Use FileHandle because it supports process substitution:
    // https://github.com/sparkle-project/Sparkle/issues/2605
    let fileHandle = try FileHandle(forReadingFrom: URL(fileURLWithPath: filePath))
    
    guard let data = try fileHandle.readToEnd() else {
        throw DecodeSecretStringError.unableToReadData
    }
    
    guard let decodedPrivateKeyString = String(data: data, encoding: .utf8) else {
        throw DecodeSecretStringError.unableToDecodeDataAsUTF8String
    }
    
    let privateKeyString = decodedPrivateKeyString
    return privateKeyString.trimmingCharacters(in: .whitespacesAndNewlines)
}

private let ed25519PKCS8SeedPrefix: [UInt8] = [0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20]
private let mldsa87PKCS8SeedPrefix: [UInt8] = [0x30, 0x34, 0x02, 0x01, 0x00, 0x30, 0x0b, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x03, 0x13, 0x04, 0x22, 0x80, 0x20]

private let pemPrivateKeyLabel = "PRIVATE KEY"
private let pemLegacyEd25519PrivateKeyLabel = "SPARKLE LEGACY ED25519 PRIVATE KEY"

private let privateKeySeedLength = 32

struct PrivateKeyBundle {
    let edSecret: Data
    let mldsaSeed: Data
}

private func encodePEMBlock(label: String, der: Data) -> String {
    let body = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    return "-----BEGIN \(label)-----\n\(body)\n-----END \(label)-----\n"
}

func encodePrivateKeyBundle(_ bundle: PrivateKeyBundle) -> String? {
    var pem = ""

    if secretUsesRegularEdSeed(secret: bundle.edSecret) {
        pem += encodePEMBlock(label: pemPrivateKeyLabel, der: Data(ed25519PKCS8SeedPrefix) + bundle.edSecret)
    } else if secretUsesOldHashedEdSeed(secret: bundle.edSecret) {
        pem += encodePEMBlock(label: pemLegacyEd25519PrivateKeyLabel, der: bundle.edSecret)
    } else {
        return nil
    }

    guard bundle.mldsaSeed.count == privateKeySeedLength else {
        return nil
    }
    pem += encodePEMBlock(label: pemPrivateKeyLabel, der: Data(mldsa87PKCS8SeedPrefix) + bundle.mldsaSeed)

    return pem
}

func isEncodedPrivateKeyBundle(_ data: Data) -> Bool {
    return data.starts(with: Data("-----BEGIN ".utf8))
}

func decodePrivateKeyBundle(_ pem: String) -> PrivateKeyBundle? {
    var edSecret: Data? = nil
    var mldsaSeed: Data? = nil
    var currentLabel: String? = nil
    var currentBody = ""

    for rawLine in pem.split(whereSeparator: \.isNewline) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty {
            continue
        }

        guard let label = currentLabel else {
            let beginPrefix = "-----BEGIN "
            let boundarySuffix = "-----"
            guard line.hasPrefix(beginPrefix), line.hasSuffix(boundarySuffix), line.count > beginPrefix.count + boundarySuffix.count else {
                return nil
            }
            currentLabel = String(line.dropFirst(beginPrefix.count).dropLast(boundarySuffix.count))
            continue
        }

        guard line == "-----END \(label)-----" else {
            currentBody += line
            continue
        }

        guard let der = Data(base64Encoded: currentBody) else {
            return nil
        }

        switch label {
        case pemPrivateKeyLabel:
            if der.count == ed25519PKCS8SeedPrefix.count + privateKeySeedLength && der.starts(with: ed25519PKCS8SeedPrefix) {
                guard edSecret == nil else {
                    return nil
                }
                edSecret = Data(der.suffix(privateKeySeedLength))
            } else if der.count == mldsa87PKCS8SeedPrefix.count + privateKeySeedLength && der.starts(with: mldsa87PKCS8SeedPrefix) {
                guard mldsaSeed == nil else {
                    return nil
                }
                mldsaSeed = Data(der.suffix(privateKeySeedLength))
            }
        case pemLegacyEd25519PrivateKeyLabel:
            guard secretUsesOldHashedEdSeed(secret: der), edSecret == nil else {
                return nil
            }
            edSecret = der
        default:
            break
        }

        currentLabel = nil
        currentBody = ""
    }

    guard currentLabel == nil, let edSecret, let mldsaSeed else {
        return nil
    }

    return PrivateKeyBundle(edSecret: edSecret, mldsaSeed: mldsaSeed)
}
