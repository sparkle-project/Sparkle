//
//  SUFeedSignatureVerifierTest.swift
//  Sparkle Unit Tests
//
//  Created on 12/30/25.
//  Copyright © 2025 Sparkle Project. All rights reserved.
//

import Foundation
import XCTest

class SUFeedSignatureVerifierTest: XCTestCase {
    var privateEdKey: Data!
    var publicEdKey: Data!
    var privateMLDSAKey: [UInt8]!
    var publicMLDSAKey: [UInt8]!
    
    override func setUp() {
        super.setUp()
        
        // These are the same private and public keys the Sparkle Test App uses
        
        let privateKeyBytes: [UInt8] = [
            200, 238, 135, 84, 10, 189, 3, 193,
            61, 208, 203, 30, 133, 47, 12, 22,
            19, 52, 252, 99, 110, 205, 209, 94,
            215, 144, 201, 70, 27, 162, 163, 108,
            0, 164, 68, 184, 226, 93, 121, 199,
            172, 17, 26, 64, 89, 68, 232, 41,
            2, 26, 245, 175, 158, 165, 42, 55,
            5, 97, 8, 243, 251, 164, 93, 9
        ]
        
        privateEdKey = Data(privateKeyBytes)
        
        let publicKeyBytes: [UInt8] = [
            121, 17, 79, 45, 155, 141, 51, 169,
            188, 110, 91, 102, 182, 147, 215, 225,
            252, 202, 110, 231, 200, 215, 62, 171,
            40, 145, 237, 128, 130, 44, 150, 89
        ]

        publicEdKey = Data(publicKeyBytes)
        
        let mlDsaSeed: [UInt8] = [
            206, 158, 249, 88, 235, 136, 246, 126,
            24, 56, 183, 90, 240, 76, 23, 89,
            85, 190, 139, 16, 87, 237, 57, 32,
            63, 71, 193, 224, 96, 7, 157, 9
        ]
        
        privateMLDSAKey = [UInt8](repeating: 0, count: Int(MLDSA87_SECRETKEYBYTES))
        publicMLDSAKey = [UInt8](repeating: 0, count: Int(MLDSA87_PUBLICKEYBYTES))
        XCTAssertEqual(mldsa_sparkle_keypair_internal(&publicMLDSAKey, &privateMLDSAKey, mlDsaSeed), 0)
    }
    
    private func loadTestAppcastData() throws -> Data {
        let appcastURL = try XCTUnwrap(Bundle(for: SUFeedSignatureVerifierTest.self).url(forResource: "testappcast", withExtension: "xml"))
        return try Data(contentsOf: appcastURL)
    }
    
    private func mlDsaSignature(data: Data) -> String {
        var signature = [UInt8](repeating: 0, count: Int(MLDSA87_BYTES))
        XCTAssertEqual(mldsa_sparkle_signature(&signature, Array(data), data.count, nil, 0, privateMLDSAKey), 0)
        return Data(signature).base64EncodedString()
    }
    
    private func extractSignedAppcast(_ signedAppcastData: Data) -> (contentData: Data, edSignature: String?, mlDsaSignature: String?, contentLength: UInt64) {
        var edSignature: NSString?
        var mlDsaSignature: NSString?
        var contentLength: UInt64 = 0
        let contentData = SPUExtractAppcastContent(signedAppcastData, &edSignature, &mlDsaSignature, &contentLength)
        return (contentData, edSignature as String?, mlDsaSignature as String?, contentLength)
    }
    
    private func verifyAppcast(contentData: Data, edSignature: String?, mlDsaSignature: String?, usingMLDSAPublicKey: Bool) throws {
        let publicKeys = SUPublicKeys(ed: publicEdKey.base64EncodedString(), mlDsa: usingMLDSAPublicKey ? Data(publicMLDSAKey).base64EncodedString() : nil, dsa: nil)
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        let signatures = SUSignatures(ed: edSignature, mlDsa: mlDsaSignature, sha512Digest: nil, dsa: nil)
#else
        let signatures = SUSignatures(ed: edSignature, mlDsa: mlDsaSignature, sha512Digest: nil)
#endif
        
        let verifierInformation = SPUVerifierInformation(expectedVersion: nil, expectedContentLength: UInt64(contentData.count))
        verifierInformation.actualContentLength = UInt64(contentData.count)
        
        try SUSignatureVerifier(publicKeys: publicKeys).verifyData(contentData, signatures: signatures, fileKind: .appcast, verifierInformation: verifierInformation)
    }
    
    private func signTestAppcastWithEdDSAAndMLDSA() throws -> (contentData: Data, edSignature: String, mlDsaSignature: String) {
        let appcastData = try loadTestAppcastData()
        let signedAppcastData = try signAppcast(data: appcastData, publicEdKey: publicEdKey, privateEdKey: privateEdKey, mlDsaSigner: { self.mlDsaSignature(data: $0) })
        
        _ = try XMLDocument(data: signedAppcastData, options: XMLNode.Options())
        
        let extracted = extractSignedAppcast(signedAppcastData)
        XCTAssertEqual(extracted.contentData, appcastData)
        XCTAssertEqual(extracted.contentLength, UInt64(appcastData.count))
        
        return (extracted.contentData, try XCTUnwrap(extracted.edSignature), try XCTUnwrap(extracted.mlDsaSignature))
    }
    
    func testValidatingUnsignedAppcast() throws {
        let appcastData = try loadTestAppcastData()
        
        let extracted = extractSignedAppcast(appcastData)
        XCTAssertNil(extracted.edSignature)
        XCTAssertNil(extracted.mlDsaSignature)
        XCTAssertEqual(extracted.contentLength, 0)
        XCTAssertEqual(extracted.contentData, appcastData)
        
        XCTAssertThrowsError(try verifyAppcast(contentData: extracted.contentData, edSignature: nil, mlDsaSignature: nil, usingMLDSAPublicKey: false))
        XCTAssertThrowsError(try verifyAppcast(contentData: extracted.contentData, edSignature: nil, mlDsaSignature: nil, usingMLDSAPublicKey: true))
    }
    
    func testAddingSignWarningToAppcast() throws {
        let appcastData = try loadTestAppcastData()
        
        let appcastDataWithSigningWarning = addSignWarningToAppcast(data: appcastData)
        XCTAssertGreaterThan(appcastDataWithSigningWarning.count, appcastData.count)
        _ = try XMLDocument(data: appcastDataWithSigningWarning, options: XMLNode.Options())
        
        // Adding a signing warning again shouldn't change anything
        XCTAssertEqual(addSignWarningToAppcast(data: appcastDataWithSigningWarning), appcastDataWithSigningWarning)
    }
    
    func testSigningAndValidatingAppcastWithEdDSA() throws {
        let appcastData = addSignWarningToAppcast(data: try loadTestAppcastData())
        let signedAppcastData = try signAppcast(data: appcastData, publicEdKey: publicEdKey, privateEdKey: privateEdKey, mlDsaSigner: nil)
        
        // XML data should be valid after signing
        _ = try XMLDocument(data: signedAppcastData, options: XMLNode.Options())
        
        // Content of signed data should be same as content before it
        let extracted = extractSignedAppcast(signedAppcastData)
        XCTAssertNotNil(extracted.edSignature)
        XCTAssertNil(extracted.mlDsaSignature)
        XCTAssertEqual(extracted.contentLength, UInt64(appcastData.count))
        XCTAssertEqual(extracted.contentData, appcastData)
        
        XCTAssertNoThrow(try verifyAppcast(contentData: extracted.contentData, edSignature: extracted.edSignature, mlDsaSignature: nil, usingMLDSAPublicKey: false))
    }
    
    func testValidatingModifiedAppcastWithEdDSA() throws {
        let appcastData = try loadTestAppcastData()
        var signedAppcastData = try signAppcast(data: appcastData, publicEdKey: publicEdKey, privateEdKey: privateEdKey, mlDsaSigner: nil)
        
        // Insert a byte somewhere in the middle of the content and ensure signing validation fails
        signedAppcastData.insert(62, at: appcastData.count / 2)
        
        let modified = extractSignedAppcast(signedAppcastData)
        XCTAssertNotNil(modified.edSignature)
        XCTAssertEqual(modified.contentData.count, appcastData.count + 1)
        XCTAssertThrowsError(try verifyAppcast(contentData: modified.contentData, edSignature: modified.edSignature, mlDsaSignature: nil, usingMLDSAPublicKey: false))
        
        // Re-signing should fix the signature however
        let resigned = extractSignedAppcast(try signAppcast(data: modified.contentData, publicEdKey: publicEdKey, privateEdKey: privateEdKey, mlDsaSigner: nil))
        XCTAssertEqual(resigned.contentData, modified.contentData)
        XCTAssertNoThrow(try verifyAppcast(contentData: resigned.contentData, edSignature: resigned.edSignature, mlDsaSignature: nil, usingMLDSAPublicKey: false))
    }
    
    func testValidatingEdDSAAndMLDSASignaturesWithEdDSAPublicKey() throws {
        let signed = try signTestAppcastWithEdDSAAndMLDSA()
        XCTAssertNoThrow(try verifyAppcast(contentData: signed.contentData, edSignature: signed.edSignature, mlDsaSignature: signed.mlDsaSignature, usingMLDSAPublicKey: false))
    }
    
    func testValidatingEdDSAAndMLDSASignaturesWithEdDSAAndMLDSAPublicKeys() throws {
        let signed = try signTestAppcastWithEdDSAAndMLDSA()
        XCTAssertNoThrow(try verifyAppcast(contentData: signed.contentData, edSignature: signed.edSignature, mlDsaSignature: signed.mlDsaSignature, usingMLDSAPublicKey: true))
    }
    
    func testValidatingOnlyMLDSASignatureWithEdDSAAndMLDSAPublicKeys() throws {
        let signed = try signTestAppcastWithEdDSAAndMLDSA()
        XCTAssertThrowsError(try verifyAppcast(contentData: signed.contentData, edSignature: nil, mlDsaSignature: signed.mlDsaSignature, usingMLDSAPublicKey: true))
    }
    
    func testValidatingOnlyEdDSASignatureWithEdDSAAndMLDSAPublicKeys() throws {
        let signed = try signTestAppcastWithEdDSAAndMLDSA()
        XCTAssertThrowsError(try verifyAppcast(contentData: signed.contentData, edSignature: signed.edSignature, mlDsaSignature: nil, usingMLDSAPublicKey: true))
    }
    
    func testValidatingMismatchedMLDSASignatureWithEdDSAAndMLDSAPublicKeys() throws {
        let signed = try signTestAppcastWithEdDSAAndMLDSA()
        let mismatchedMLDSASignature = mlDsaSignature(data: Data("different data".utf8))
        XCTAssertThrowsError(try verifyAppcast(contentData: signed.contentData, edSignature: signed.edSignature, mlDsaSignature: mismatchedMLDSASignature, usingMLDSAPublicKey: true))
    }
    
    func testAddingSignWarningToHTMLReleaseNotes() {
        let releaseNotesURL = Bundle(for: SUFeedSignatureVerifierTest.self).url(forResource: "testreleasenotes", withExtension: "html")!
        
        let releaseNotesData = try! Data(contentsOf: releaseNotesURL)
        
        // Add sign warning to release notes
        let releaseNotesDataWithSigningWarning = updateHTMLCommentSigningWarningInReleaseNotes(data: releaseNotesData)!
        XCTAssertGreaterThan(releaseNotesDataWithSigningWarning.count, releaseNotesData.count)
        
        // Test that the content is the same minus the beginning signing warning
        do {
            let byteDifference = releaseNotesDataWithSigningWarning.count - releaseNotesData.count
            XCTAssertEqual(releaseNotesDataWithSigningWarning.subdata(in: releaseNotesDataWithSigningWarning.startIndex.advanced(by: byteDifference) ..< releaseNotesDataWithSigningWarning.endIndex), releaseNotesData)
        }
        
        // Test the content using SPUExtractReleaseNotesContent()
        do {
            let releaseNotesContent = SPUExtractReleaseNotesContent(releaseNotesDataWithSigningWarning)
            XCTAssertEqual(releaseNotesContent, releaseNotesData)
            
            // Extracting content again should return same data
            let releaseNotesContentAgain = SPUExtractReleaseNotesContent(releaseNotesContent)
            XCTAssertEqual(releaseNotesContentAgain, releaseNotesData)
        }
        
        // Test signing warning data without newline
        do {
            let signWarning = "<!-- sparkle-sign-warning:-->foobar"
            let signWarningData = Data(signWarning.utf8)
            
            let releaseNotesContent = SPUExtractReleaseNotesContent(signWarningData)
            XCTAssertEqual(releaseNotesContent, Data("foobar".utf8))
        }
        
        // Test minimal signing warning data
        do {
            let signWarning = "<!-- sparkle-sign-warning:-->"
            let signWarningData = Data(signWarning.utf8)
            
            let releaseNotesContent = SPUExtractReleaseNotesContent(signWarningData)
            XCTAssertEqual(releaseNotesContent.count, 0)
        }
        
        // Test minimal signing warning data with just a newline
        do {
            let signWarning = "<!-- sparkle-sign-warning:-->\n"
            let signWarningData = Data(signWarning.utf8)
            
            // This should skip over the newline
            let releaseNotesContent = SPUExtractReleaseNotesContent(signWarningData)
            XCTAssertEqual(releaseNotesContent.count, 0)
        }
    }
}
