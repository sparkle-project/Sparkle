//
//  SUUpdateValidatorTest.swift
//  Sparkle
//
//  Created by Jordan Rose on 2020-06-13.
//  Copyright © 2020 Sparkle Project. All rights reserved.
//

import Foundation
import XCTest

class SUUpdateValidatorTest: XCTestCase {
    enum BundleConfig: String, CaseIterable, Equatable {
        case none = "None"
        case dsaOnly = "DSAOnly"
        case edOnly = "EDOnly"
        case both = "Both"
        case codeSignedOnly = "CodeSignedOnly"
        case codeSignedBoth = "CodeSignedBoth"
        case codeSignedOnlyNew = "CodeSignedOnlyNew"
        case codeSignedBothNew = "CodeSignedBothNew"
        case codeSignedOldED = "CodeSignedOldED"
        case codeSignedInvalidOnly = "CodeSignedInvalidOnly"
        case codeSignedInvalid = "CodeSignedInvalid"

        var hasAnyKeys: Bool {
            switch self {
            case .none, .codeSignedOnly, .codeSignedOnlyNew, .codeSignedInvalidOnly:
                return false
            case .edOnly, .both, .codeSignedBoth, .codeSignedBothNew, .codeSignedOldED, .codeSignedInvalid:
                return true
            case .dsaOnly:
                return true
            }
        }
        
        var isValidCodeSigned: Bool {
            switch self {
            case .codeSignedOnly, .codeSignedOnlyNew, .codeSignedBothNew, .codeSignedOldED, .codeSignedBoth:
                return true
            case .none, .dsaOnly, .edOnly, .both, .codeSignedInvalid, .codeSignedInvalidOnly:
                return false
            }
        }
    }

    struct SignatureConfig: CaseIterable, Equatable, CustomDebugStringConvertible {
        enum State: CaseIterable, Equatable {
            case none, invalid, invalidFormat, valid
        }

        var ed: State
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        var dsa: State
#endif

        static let allCases: [SignatureConfig] = State.allCases.flatMap { dsaState in
            State.allCases.map { edState in
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                SignatureConfig(ed: edState, dsa: dsaState)
#else
                SignatureConfig(ed: edState)
#endif
            }
        }

        var debugDescription: String {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            return "(ed: \(self.ed), dsa: \(self.dsa))"
#else
            return "(ed: \(self.ed))"
#endif
        }
    }

    func bundle(_ config: BundleConfig) -> Bundle {
        let testBundle = Bundle(for: SUUpdateValidatorTest.self)
        let configBundleURL = testBundle.url(forResource: config.rawValue, withExtension: "bundle", subdirectory: "SUUpdateValidatorTest")!
        return Bundle(url: configBundleURL)!
    }

    func signatures(_ config: SignatureConfig) -> SUSignatures {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        let dsaSig: String?
        switch config.dsa {
        case .none: dsaSig = nil
        case .invalid: dsaSig = "ABwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ=="
        // Use some invalid base64 strings
        case .invalidFormat: dsaSig = "%%wCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ=="
        case .valid: dsaSig = "MCwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ=="
        }
#endif

        let edSig: String?
        switch config.ed {
        case .none: edSig = nil
        case .invalid: edSig = "wTcpXCgWoa4NrJpsfzS61FXJIbv963//12U2ef9xstzVOLPHYK2N4/ojgpDV5N1/NGG1uWMBgK+kEWp0Z5zMDQ=="
        // Use some invalid base64 strings
        case .invalidFormat: edSig = "%%cpXCgWoa4NrJpsfzS61FXJIbv963//12U2ef9xstzVOLPHYK2N4/ojgpDV5N1/NGG1uWMBgK+kEWp0Z5zMDQ=="
        case .valid: edSig = "EIawm2YkDZ2gBfkEMF2+1VuuTeXnCGZOdnMdVgPPvDZioq7bvDayXqKkIIzSjKMmeFdcFJOHdnba5ZV60+gPBw=="
        }

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        return SUSignatures(ed: edSig, dsa: dsaSig)
#else
        return SUSignatures(ed: edSig)
#endif
    }

    var signedTestFilePath: String {
        let testBundle = Bundle(for: SUUpdateValidatorTest.self)
        return testBundle.path(forResource: "signed-test-file", ofType: "txt")!
    }

    func testPrevalidation(bundle bundleConfig: BundleConfig, signatures signatureConfig: SignatureConfig, expectedResult: Bool, line: UInt = #line) {
        let host = SUHost(bundle: self.bundle(bundleConfig))
        let signatures = self.signatures(signatureConfig)
        let validator = SUUpdateValidator(downloadPath: self.signedTestFilePath, signatures: signatures, host: host, verifierInformation: nil)

        let result = (try? validator.validateHostHasPublicKeys()) != nil && (try? validator.validateDownloadPathWithFallback(onCodeSigning: false)) != nil
        XCTAssertEqual(result, expectedResult, "bundle: \(bundleConfig), signatures: \(signatureConfig)", line: line)
    }

    func testPrevalidation() {
        for signatureConfig in SignatureConfig.allCases {
            testPrevalidation(bundle: .none, signatures: signatureConfig, expectedResult: false)
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPrevalidation(bundle: .dsaOnly, signatures: signatureConfig, expectedResult: signatureConfig.dsa == .valid)
#endif
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPrevalidation(bundle: .edOnly, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPrevalidation(bundle: .edOnly, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPrevalidation(bundle: .both, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPrevalidation(bundle: .both, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
        }
    }

    func testMLDSAArchiveMigration() throws {
        let testBundle = Bundle(for: SUUpdateValidatorTest.self)
        // Signed with the seed-format example key in RFC 9881, Appendix C.1.2.1.
        let fixtureDirectory = try XCTUnwrap(testBundle.resourceURL).appendingPathComponent("SUUpdateValidatorTest")
        let publicKey = try Data(contentsOf: fixtureDirectory.appendingPathComponent("mldsa65.pub"))
        let signature = try Data(contentsOf: fixtureDirectory.appendingPathComponent("mldsa65.sig"))
        let edSignature = "EIawm2YkDZ2gBfkEMF2+1VuuTeXnCGZOdnMdVgPPvDZioq7bvDayXqKkIIzSjKMmeFdcFJOHdnba5ZV60+gPBw=="

        func archiveSignatures(_ mlDsa: String?, includeEdSignature: Bool = true) throws -> SUSignatures {
            let mlDsaAttribute = mlDsa.map { "sparkle:mlDsaSignature=\"\($0)\"" } ?? ""
            let edAttribute = includeEdSignature ? "sparkle:edSignature=\"\(edSignature)\"" : ""
            let appcastXML = """
            <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
              <channel>
                <item>
                  <sparkle:version>3.0</sparkle:version>
                  <enclosure url="https://example.com/update.zip" \(edAttribute) \(mlDsaAttribute)/>
                </item>
              </channel>
            </rss>
            """
            let comparator = SUStandardVersionComparator.default
            let resolver = SPUAppcastItemStateResolver(hostVersion: "1.0", applicationVersionComparator: comparator, standardVersionComparator: comparator)
            let appcast = try SUAppcast(xmlData: Data(appcastXML.utf8), relativeTo: nil, stateResolver: resolver, signingValidationStatus: .skipped)
            let parsed = try XCTUnwrap(appcast.items.first?.signatures)
            let encoded = try NSKeyedArchiver.archivedData(withRootObject: parsed, requiringSecureCoding: true)
            let decoder = try NSKeyedUnarchiver(forReadingFrom: encoded)
            decoder.requiresSecureCoding = true
            // The test target recompiles the installer classes with distinct Objective-C names.
            decoder.setClass(SUSignatures.self, forClassName: NSStringFromClass(type(of: parsed)))
            defer { decoder.finishDecoding() }
            return try XCTUnwrap(decoder.decodeObject(of: SUSignatures.self, forKey: NSKeyedArchiveRootObjectKey))
        }

        let fm = FileManager.default
        let updateDirectory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: updateDirectory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: updateDirectory) }

        let legacyBundle = bundle(.edOnly)
        let candidate = updateDirectory.appendingPathComponent(legacyBundle.bundleURL.lastPathComponent)
        try fm.copyItem(at: legacyBundle.bundleURL, to: candidate)
        let infoURL = candidate.appendingPathComponent("Contents/Info.plist")
        let originalInfo = try Data(contentsOf: infoURL)
        var info = try XCTUnwrap(PropertyListSerialization.propertyList(from: originalInfo, format: nil) as? [String: Any])
        info["SUPublicMLDSA65Key"] = publicKey.base64EncodedString()
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoURL)

        let legacyHost = SUHost(bundle: legacyBundle)
        let strictHost = SUHost(bundle: try XCTUnwrap(Bundle(url: candidate)))
        let dualSignatures = try archiveSignatures(signature.base64EncodedString())
        XCTAssertEqual(dualSignatures.mlDsa65Signature, signature)

        func validator(_ host: SUHost, signatures: SUSignatures) -> SUUpdateValidator {
            SUUpdateValidator(downloadPath: signedTestFilePath, signatures: signatures, host: host, verifierInformation: nil)
        }

        let legacyValidator = validator(legacyHost, signatures: dualSignatures)
        XCTAssertNoThrow(try legacyValidator.validateDownloadPathWithFallback(onCodeSigning: false))
        XCTAssertNoThrow(try legacyValidator.validate(withUpdateDirectory: updateDirectory.path))

        let strictValidator = validator(strictHost, signatures: dualSignatures)
        XCTAssertNoThrow(try strictValidator.validateDownloadPathWithFallback(onCodeSigning: false))
        XCTAssertNoThrow(try strictValidator.validate(withUpdateDirectory: updateDirectory.path))

        var alteredSignature = signature
        alteredSignature[0] ^= 1
        for rejectedSignature in [nil, "not base64", signature.dropLast().base64EncodedString(), alteredSignature.base64EncodedString()] {
            let signatures = try archiveSignatures(rejectedSignature)
            XCTAssertThrowsError(try validator(strictHost, signatures: signatures).validateDownloadPathWithFallback(onCodeSigning: true))
        }

        let mlDsaOnly = try archiveSignatures(signature.base64EncodedString(), includeEdSignature: false)
        XCTAssertThrowsError(try validator(strictHost, signatures: mlDsaOnly).validateDownloadPathWithFallback(onCodeSigning: true))

        // A valid signature may only install another application that retains the opt-in.
        let replacementDirectory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: replacementDirectory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: replacementDirectory) }
        let replacement = replacementDirectory.appendingPathComponent(candidate.lastPathComponent)
        try fm.copyItem(at: legacyBundle.bundleURL, to: replacement)
        XCTAssertThrowsError(try strictValidator.validate(withUpdateDirectory: replacementDirectory.path))

        info["SUPublicMLDSA65Key"] = true
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: replacement.appendingPathComponent("Contents/Info.plist"))
        let malformedHost = SUHost(bundle: try XCTUnwrap(Bundle(url: replacement)))
        XCTAssertTrue(malformedHost.requiresMLDSAArchiveSignature)
        XCTAssertThrowsError(try validator(malformedHost, signatures: dualSignatures).validateDownloadPathWithFallback(onCodeSigning: true))
    }

    func testPostValidation(oldBundle oldBundleConfig: BundleConfig, newBundle newBundleConfig: BundleConfig, signatures signatureConfig: SignatureConfig, expectedResult: Bool, line: UInt = #line) {
        let oldBundle = self.bundle(oldBundleConfig)
        let host = SUHost(bundle: oldBundle)
        let signatures = self.signatures(signatureConfig)

        let validator = SUUpdateValidator(downloadPath: self.signedTestFilePath, signatures: signatures, host: host, verifierInformation: nil)
        
        let updateDirectory = try! FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true), create: true)

        defer { try! FileManager.default.removeItem(at: updateDirectory) }
        let newBundle = self.bundle(newBundleConfig)
        try! FileManager.default.copyItem(at: newBundle.bundleURL, to: updateDirectory.appendingPathComponent(oldBundle.bundleURL.lastPathComponent))

        let result = (try? validator.validate(withUpdateDirectory: updateDirectory.path)) != nil
        XCTAssertEqual(result, expectedResult, "oldBundle: \(oldBundleConfig), newBundle: \(newBundleConfig), signatures: \(signatureConfig)", line: line)
    }

    func testPostValidation(bundle bundleConfig: BundleConfig, signatures signatureConfig: SignatureConfig, expectedResult: Bool, line: UInt = #line) {
        testPostValidation(oldBundle: bundleConfig, newBundle: bundleConfig, signatures: signatureConfig, expectedResult: expectedResult, line: line)
    }

    func testPostValidationWithoutCodeSigning() {
        for signatureConfig in SignatureConfig.allCases {
            testPostValidation(bundle: .none, signatures: signatureConfig, expectedResult: false)
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(bundle: .dsaOnly, signatures: signatureConfig, expectedResult: signatureConfig.dsa == .valid)
#endif
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(bundle: .edOnly, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPostValidation(bundle: .edOnly, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(bundle: .both, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPostValidation(bundle: .both, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
        }
    }

    func testPostValidationWithCodeSigning() {
        for signatureConfig in SignatureConfig.allCases {
            testPostValidation(bundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: true)
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(bundle: .codeSignedBoth, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPostValidation(bundle: .codeSignedBoth, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif

            testPostValidation(bundle: .codeSignedInvalidOnly, signatures: signatureConfig, expectedResult: false)
            testPostValidation(bundle: .codeSignedInvalid, signatures: signatureConfig, expectedResult: false)
        }
    }

    func testPostValidationWithKeyRemoval() {
        for bundleConfig in BundleConfig.allCases {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(oldBundle: .dsaOnly, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid, dsa: .valid), expectedResult: bundleConfig.hasAnyKeys && bundleConfig != .codeSignedInvalid)
#else
            testPostValidation(oldBundle: .dsaOnly, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid), expectedResult: false)
#endif
            do {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                let signatureConfig = SignatureConfig(ed: .valid, dsa: .valid)
#else
                let signatureConfig = SignatureConfig(ed: .valid)
#endif
                testPostValidation(oldBundle: .edOnly, newBundle: bundleConfig, signatures: signatureConfig, expectedResult: bundleConfig.hasAnyKeys && bundleConfig != .codeSignedInvalid)
            }
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(oldBundle: .both, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid, dsa: .valid), expectedResult: bundleConfig.hasAnyKeys && bundleConfig != .codeSignedInvalid)
#else
            testPostValidation(oldBundle: .both, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid), expectedResult: bundleConfig.hasAnyKeys && bundleConfig != .codeSignedInvalid)
#endif
            do {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                let signatureConfig = SignatureConfig(ed: .valid, dsa: .valid)
#else
                let signatureConfig = SignatureConfig(ed: .valid)
#endif
                testPostValidation(oldBundle: .codeSignedBoth, newBundle: bundleConfig, signatures: signatureConfig, expectedResult: bundleConfig.hasAnyKeys && bundleConfig.isValidCodeSigned)
            }
        }
    }

    func testPostValidationWithKeyRotation() {
        for signatureConfig in SignatureConfig.allCases {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            let signatureIsValid = (signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            let signatureIsValid = (signatureConfig.ed == .valid)
#endif

            // It's okay to add DSA keys or add code signing.
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedBoth, signatures: signatureConfig, expectedResult: signatureIsValid)
            testPostValidation(oldBundle: .both, newBundle: .codeSignedBoth, signatures: signatureConfig, expectedResult: signatureIsValid)

            // If you want to change your code signing, you have to be using both forms of auth.
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedOnlyNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedBoth, newBundle: .codeSignedOnlyNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedBothNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedBoth, newBundle: .codeSignedBothNew, signatures: signatureConfig, expectedResult: signatureIsValid)

            // If you want to change your keys, you have to be using both forms of auth.
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedBoth, signatures: signatureConfig, expectedResult: signatureIsValid)

            // You can't change two things at once.
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedBothNew, signatures: signatureConfig, expectedResult: false)

            // You can't remove code signing.
            testPostValidation(oldBundle: .codeSignedBoth, newBundle: .both, signatures: signatureConfig, expectedResult: false)
        }
    }
}
