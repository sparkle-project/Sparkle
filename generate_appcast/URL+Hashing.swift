//
//  URL+Hashing.swift
//  generate_appcast
//
//  Created by Nate Weaver on 2020-05-01.
//  Copyright © 2020 Sparkle Project. All rights reserved.
//

import Foundation
import CryptoKit

extension FileHandle {

    /// Calculate the SHA-256 hash of the file referenced by the file handle.
    ///
    /// - Returns: The SHA-256 hash of the file (as a hexadecimal string).
    func sha256String() -> String {
        var hasher = SHA256()

        while true {
            let data = self.readData(ofLength: 65_536)

            guard data.count > 0 else { break }

            hasher.update(data: data)
        }

        return hasher.finalize().reduce("") { $0 + String(format: "%02x", $1) }
    }

}

extension URL {

    /// Calculates the SHA-256 hash of the file referenced by the URL.
    ///
    /// - Returns: The SHA-256 hash of the file (as a hexadecimal string), or `nil` if
    ///   the URL doesn't point to a file.
    func sha256String() -> String? {
        guard self.isFileURL else { return nil }
        guard let filehandle = try? FileHandle(forReadingFrom: self) else { return nil }

        return filehandle.sha256String()
    }

}

func sha512Digest(data: Data) -> String {
    return Data(SHA512.hash(data: data)).base64EncodedString()
}
