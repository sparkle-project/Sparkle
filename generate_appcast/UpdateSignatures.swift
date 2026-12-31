//
//  UpdateSignatures.swift
//  generate_appcast
//
//  Created on 12/16/26.
//  Copyright © 2026 Sparkle Project. All rights reserved.
//

import Foundation

struct FeedSignatures {
    let edSignature: String?
    let mlDsaSignature: String?

    init(enclosure: XMLElement) {
        self.edSignature = enclosure.attribute(forName: SUAppcastAttributeEDSignature)?.stringValue
        self.mlDsaSignature = enclosure.attribute(forName: SUAppcastAttributeMLDSASignature)?.stringValue
    }
}

struct FeedItemSignatures {
    let update: FeedSignatures?
    let deltas: [UpdateVersion: FeedSignatures]
}

struct UpdateSignatures {
    let edSignature: String?
    let mlDsaSignature: String?
    let sha512Digest: String?
}

func mlDsaSignatureFileURL(archivePath: URL) -> URL {
    return archivePath.appendingPathExtension(detachedMLDSASignatureExtension)
}

func readMLDSASignatureFile(archivePath: URL) -> String? {
    guard let contents = try? String(contentsOf: mlDsaSignatureFileURL(archivePath: archivePath), encoding: .utf8) else {
        return nil
    }
    return contents.trimmingCharacters(in: .whitespacesAndNewlines)
}

func edVerify(signature: Data, data: Data, publicKey: Data) -> Bool {
    guard signature.count == 64, publicKey.count == 32 else {
        return false
    }
    let dataBytes = Array(data)
    return ed25519_verify(Array(signature), dataBytes, dataBytes.count, Array(publicKey)) != 0
}

func isValidEdSignature(_ signature: String?, data: Data, publicKey: Data) -> Bool {
    guard let signature, let signatureData = Data(base64Encoded: signature) else {
        return false
    }
    return edVerify(signature: signatureData, data: data, publicKey: publicKey)
}

func isValidMLDSASignature(_ signature: String?, data: Data, publicKey: Data) -> Bool {
    guard let signature, let signatureData = Data(base64Encoded: signature) else {
        return false
    }
    return mlDsaVerify(signature: signatureData, data: data, publicKey: publicKey)
}

func updateSignatures(archivePath: URL, publicEdKey: Data?, publicMLDSAKey: Data?, feedSignatures: FeedSignatures?, keys: PrivateKeys, inlineSignatures: Bool) throws -> UpdateSignatures {
    let data = try Data(contentsOf: archivePath, options: .mappedIfSafe)

    let newEdSignature: String?
    if let publicEdKey, let privateEdKey = keys.privateEdKey, publicEdKey == keys.publicEdKey {
        newEdSignature = edSignature(data: data, publicEdKey: publicEdKey, privateEdKey: privateEdKey)
    } else if let publicEdKey, let existingEdSignature = feedSignatures?.edSignature, isValidEdSignature(existingEdSignature, data: data, publicKey: publicEdKey) {
        newEdSignature = existingEdSignature
    } else {
        newEdSignature = nil
    }

    guard let publicMLDSAKey else {
        return UpdateSignatures(edSignature: newEdSignature, mlDsaSignature: nil, sha512Digest: nil)
    }

    let detachedSignature = readMLDSASignatureFile(archivePath: archivePath)
    let existingMLDSASignatures = inlineSignatures ? [feedSignatures?.mlDsaSignature, detachedSignature] : [detachedSignature, feedSignatures?.mlDsaSignature]

    let newMLDSASignature: String?
    if let existingMLDSASignature = existingMLDSASignatures.compactMap({ $0 }).first(where: { isValidMLDSASignature($0, data: data, publicKey: publicMLDSAKey) }) {
        newMLDSASignature = existingMLDSASignature
    } else if let mlDsaKeyPair = keys.mlDsaKeyPair, mlDsaKeyPair.publicKey == publicMLDSAKey {
        newMLDSASignature = try mlDsaSignature(data: data, secretKey: mlDsaKeyPair.secretKey)
    } else {
        newMLDSASignature = nil
    }

    return UpdateSignatures(edSignature: newEdSignature, mlDsaSignature: newMLDSASignature, sha512Digest: (newMLDSASignature != nil && !inlineSignatures) ? sha512Digest(data: data) : nil)
}

func writeMLDSASignatureFileIfNeeded(signature: String, archivePath: URL) throws -> Bool {
    guard readMLDSASignatureFile(archivePath: archivePath) != signature else {
        return false
    }

    try Data(signature.utf8).write(to: mlDsaSignatureFileURL(archivePath: archivePath), options: .atomic)
    return true
}

func removeMLDSASignatureFile(archivePath: URL) -> Bool {
    let signatureFileURL = mlDsaSignatureFileURL(archivePath: archivePath)
    guard FileManager.default.fileExists(atPath: signatureFileURL.path) else {
        return false
    }

    do {
        try FileManager.default.removeItem(at: signatureFileURL)
        return true
    } catch {
        fputs("Warning: failed to remove unused signature file \(signatureFileURL.lastPathComponent): \(error)\n", stderr)
        return false
    }
}
