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
        case dsaAndED = "DSAAndED"
        case codeSignedOnly = "CodeSignedOnly"
        case codeSignedDSAAndED = "CodeSignedDSAAndED"
        case codeSignedOnlyNew = "CodeSignedOnlyNew"
        case codeSignedDSAAndEDNew = "CodeSignedDSAAndEDNew"
        case codeSignedOldED = "CodeSignedOldED"
        case codeSignedInvalidOnly = "CodeSignedInvalidOnly"
        case codeSignedInvalid = "CodeSignedInvalid"
        case edAndMLDSA = "EDAndMLDSA"
        case codeSignedEDAndMLDSA = "CodeSignedEDAndMLDSA"
        case codeSignedEDAndMLDSANew = "CodeSignedEDAndMLDSANew"
        case codeSignedEDAndInvalidMLDSA = "CodeSignedEDAndInvalidMLDSA"
        case mlDsaOnly = "MLDSAOnly"
        case codeSignedMLDSAOnly = "CodeSignedMLDSAOnly"

        var hasAnyKeysWithoutMLDSA: Bool {
            switch self {
            case .none, .codeSignedOnly, .codeSignedOnlyNew, .codeSignedInvalidOnly:
                return false
            case .mlDsaOnly, .codeSignedMLDSAOnly:
                return false
            case .edOnly, .dsaAndED, .codeSignedDSAAndED, .codeSignedDSAAndEDNew, .codeSignedOldED, .codeSignedInvalid:
                return true
            case .edAndMLDSA, .codeSignedEDAndMLDSA, .codeSignedEDAndMLDSANew, .codeSignedEDAndInvalidMLDSA:
                return true
            case .dsaOnly:
                return true
            }
        }
        
        var isValidCodeSigned: Bool {
            switch self {
            case .codeSignedOnly, .codeSignedOnlyNew, .codeSignedDSAAndEDNew, .codeSignedOldED, .codeSignedDSAAndED:
                return true
            case .codeSignedEDAndMLDSA, .codeSignedEDAndMLDSANew, .codeSignedEDAndInvalidMLDSA, .codeSignedMLDSAOnly:
                return true
            case .none, .dsaOnly, .edOnly, .dsaAndED, .codeSignedInvalid, .codeSignedInvalidOnly:
                return false
            case .edAndMLDSA, .mlDsaOnly:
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
        var mlDsa: State = .none

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        static let allCases: [SignatureConfig] = State.allCases.flatMap { mlDsaState in
            State.allCases.flatMap { dsaState in
                State.allCases.map { edState in
                    SignatureConfig(ed: edState, dsa: dsaState, mlDsa: mlDsaState)
                }
            }
        }
#else
        static let allCases: [SignatureConfig] = State.allCases.flatMap { mlDsaState in
            State.allCases.map { edState in
                SignatureConfig(ed: edState, mlDsa: mlDsaState)
            }
        }
#endif

        var isValidWithoutMLDSA: Bool {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            return ed == .valid && dsa != .invalidFormat
#else
            return ed == .valid
#endif
        }

        var debugDescription: String {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            return "(ed: \(self.ed), dsa: \(self.dsa), mlDsa: \(self.mlDsa))"
#else
            return "(ed: \(self.ed), mlDsa: \(self.mlDsa))"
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

        let mlDsaSig: String?
        switch config.mlDsa {
        case .none: mlDsaSig = nil
        case .invalid: mlDsaSig = Self.invalidMLDSASignature
        case .invalidFormat: mlDsaSig = "%%" + Self.validMLDSASignature.dropFirst(2)
        case .valid: mlDsaSig = Self.validMLDSASignature
        }

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        return SUSignatures(ed: edSig, mlDsa: mlDsaSig, sha512Digest: nil, dsa: dsaSig)
#else
        return SUSignatures(ed: edSig, mlDsa: mlDsaSig, sha512Digest: nil)
#endif
    }
    
    static let mlDsaSeed: [UInt8] = [
        206, 158, 249, 88, 235, 136, 246, 126,
        24, 56, 183, 90, 240, 76, 23, 89,
        85, 190, 139, 16, 87, 237, 57, 32,
        63, 71, 193, 224, 96, 7, 157, 9
    ]
    
    static func mlDsaSignature(data: Data) -> String {
        var publicKey = [UInt8](repeating: 0, count: Int(MLDSA87_PUBLICKEYBYTES))
        var secretKey = [UInt8](repeating: 0, count: Int(MLDSA87_SECRETKEYBYTES))
        precondition(mldsa_sparkle_keypair_internal(&publicKey, &secretKey, mlDsaSeed) == 0)
        
        var signature = [UInt8](repeating: 0, count: Int(MLDSA87_BYTES))
        precondition(mldsa_sparkle_signature(&signature, Array(data), data.count, nil, 0, secretKey) == 0)
        return Data(signature).base64EncodedString()
    }
    
    static let validMLDSASignature: String = {
        let testBundle = Bundle(for: SUUpdateValidatorTest.self)
        let signedTestFileURL = testBundle.url(forResource: "signed-test-file", withExtension: "txt")!
        return mlDsaSignature(data: try! Data(contentsOf: signedTestFileURL))
    }()
    
    static let invalidMLDSASignature: String = mlDsaSignature(data: Data("different data".utf8))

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
            testPrevalidation(bundle: .dsaAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPrevalidation(bundle: .dsaAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
        }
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
            testPostValidation(bundle: .dsaAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPostValidation(bundle: .dsaAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif
        }
    }

    func testPostValidationWithCodeSigning() {
        for signatureConfig in SignatureConfig.allCases {
            testPostValidation(bundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: true)
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(bundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid && signatureConfig.dsa != .invalidFormat)
#else
            testPostValidation(bundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: signatureConfig.ed == .valid)
#endif

            testPostValidation(bundle: .codeSignedInvalidOnly, signatures: signatureConfig, expectedResult: false)
            testPostValidation(bundle: .codeSignedInvalid, signatures: signatureConfig, expectedResult: false)
        }
    }

    func testPostValidationWithKeyRemoval() {
        for bundleConfig in BundleConfig.allCases {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(oldBundle: .dsaOnly, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid, dsa: .valid), expectedResult: bundleConfig.hasAnyKeysWithoutMLDSA && bundleConfig != .codeSignedInvalid)
#else
            testPostValidation(oldBundle: .dsaOnly, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid), expectedResult: false)
#endif
            do {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                let signatureConfig = SignatureConfig(ed: .valid, dsa: .valid)
#else
                let signatureConfig = SignatureConfig(ed: .valid)
#endif
                testPostValidation(oldBundle: .edOnly, newBundle: bundleConfig, signatures: signatureConfig, expectedResult: bundleConfig.hasAnyKeysWithoutMLDSA && bundleConfig != .codeSignedInvalid)
            }
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
            testPostValidation(oldBundle: .dsaAndED, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid, dsa: .valid), expectedResult: bundleConfig.hasAnyKeysWithoutMLDSA && bundleConfig != .codeSignedInvalid)
#else
            testPostValidation(oldBundle: .dsaAndED, newBundle: bundleConfig, signatures: SignatureConfig(ed: .valid), expectedResult: bundleConfig.hasAnyKeysWithoutMLDSA && bundleConfig != .codeSignedInvalid)
#endif
            do {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                let signatureConfig = SignatureConfig(ed: .valid, dsa: .valid)
#else
                let signatureConfig = SignatureConfig(ed: .valid)
#endif
                testPostValidation(oldBundle: .codeSignedDSAAndED, newBundle: bundleConfig, signatures: signatureConfig, expectedResult: bundleConfig.hasAnyKeysWithoutMLDSA && bundleConfig.isValidCodeSigned)
            }
        }
    }

    func testPrevalidationWithMLDSA() {
        for signatureConfig in SignatureConfig.allCases {
            let signatureIsValid = signatureConfig.isValidWithoutMLDSA && signatureConfig.mlDsa == .valid
            
            testPrevalidation(bundle: .edAndMLDSA, signatures: signatureConfig, expectedResult: signatureIsValid)
            testPrevalidation(bundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureIsValid)
            
            testPrevalidation(bundle: .codeSignedEDAndInvalidMLDSA, signatures: signatureConfig, expectedResult: false)
            
            testPrevalidation(bundle: .mlDsaOnly, signatures: signatureConfig, expectedResult: signatureConfig.mlDsa == .valid)
            testPrevalidation(bundle: .codeSignedMLDSAOnly, signatures: signatureConfig, expectedResult: signatureConfig.mlDsa == .valid)
        }
    }
    
    func testValidationBeforeAndAfterExtraction(oldBundle oldBundleConfig: BundleConfig, newBundle newBundleConfig: BundleConfig, signatures signatureConfig: SignatureConfig, expectedResult: Bool, line: UInt = #line) {
        let oldBundle = self.bundle(oldBundleConfig)
        let host = SUHost(bundle: oldBundle)
        let validator = SUUpdateValidator(downloadPath: self.signedTestFilePath, signatures: self.signatures(signatureConfig), host: host, verifierInformation: nil)
        
        let updateDirectory = try! FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true), create: true)
        
        defer { try! FileManager.default.removeItem(at: updateDirectory) }
        let newBundle = self.bundle(newBundleConfig)
        try! FileManager.default.copyItem(at: newBundle.bundleURL, to: updateDirectory.appendingPathComponent(oldBundle.bundleURL.lastPathComponent))
        
        let result = (try? validator.validateHostHasPublicKeys()) != nil &&
            (try? validator.validateDownloadPathWithFallback(onCodeSigning: false)) != nil &&
            (try? validator.validate(withUpdateDirectory: updateDirectory.path)) != nil
        XCTAssertEqual(result, expectedResult, "oldBundle: \(oldBundleConfig), newBundle: \(newBundleConfig), signatures: \(signatureConfig)", line: line)
    }
    
    func testValidationBeforeAndAfterExtractionWithMLDSA() {
        for signatureConfig in SignatureConfig.allCases {
            let signatureIsValid = signatureConfig.isValidWithoutMLDSA && signatureConfig.mlDsa == .valid
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureIsValid)
            testValidationBeforeAndAfterExtraction(oldBundle: .edAndMLDSA, newBundle: .edAndMLDSA, signatures: signatureConfig, expectedResult: signatureIsValid)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .edAndMLDSA, newBundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureIsValid)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedEDAndMLDSANew, signatures: signatureConfig, expectedResult: signatureIsValid)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: false)
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedEDAndInvalidMLDSA, signatures: signatureConfig, expectedResult: false)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: false)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .edAndMLDSA, signatures: signatureConfig, expectedResult: false)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedEDAndMLDSA, newBundle: .codeSignedMLDSAOnly, signatures: signatureConfig, expectedResult: signatureIsValid)
            testValidationBeforeAndAfterExtraction(oldBundle: .edAndMLDSA, newBundle: .mlDsaOnly, signatures: signatureConfig, expectedResult: signatureIsValid)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedMLDSAOnly, newBundle: .codeSignedMLDSAOnly, signatures: signatureConfig, expectedResult: signatureConfig.mlDsa == .valid)
            testValidationBeforeAndAfterExtraction(oldBundle: .mlDsaOnly, newBundle: .mlDsaOnly, signatures: signatureConfig, expectedResult: signatureConfig.mlDsa == .valid)
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedMLDSAOnly, newBundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureConfig.mlDsa == .valid)
            
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedMLDSAOnly, newBundle: .codeSignedOldED, signatures: signatureConfig, expectedResult: false)
            testValidationBeforeAndAfterExtraction(oldBundle: .codeSignedMLDSAOnly, newBundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: false)
        }
    }
    
    func testPostValidationAddingMLDSA() {
        for signatureConfig in SignatureConfig.allCases {
            testPostValidation(oldBundle: .edOnly, newBundle: .edAndMLDSA, signatures: signatureConfig, expectedResult: signatureConfig.isValidWithoutMLDSA)
            testPostValidation(oldBundle: .codeSignedDSAAndED, newBundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureConfig.isValidWithoutMLDSA)
            
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedEDAndMLDSA, signatures: signatureConfig, expectedResult: signatureConfig.isValidWithoutMLDSA)
            
            testPostValidation(oldBundle: .edOnly, newBundle: .mlDsaOnly, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedMLDSAOnly, signatures: signatureConfig, expectedResult: false)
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
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: signatureIsValid)
            testPostValidation(oldBundle: .dsaAndED, newBundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: signatureIsValid)

            // If you want to change your code signing, you have to be using both forms of auth.
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedOnlyNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedDSAAndED, newBundle: .codeSignedOnlyNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedOnly, newBundle: .codeSignedDSAAndEDNew, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedDSAAndED, newBundle: .codeSignedDSAAndEDNew, signatures: signatureConfig, expectedResult: signatureIsValid)

            // If you want to change your keys, you have to be using both forms of auth.
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedOnly, signatures: signatureConfig, expectedResult: false)
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedDSAAndED, signatures: signatureConfig, expectedResult: signatureIsValid)

            // You can't change two things at once.
            testPostValidation(oldBundle: .codeSignedOldED, newBundle: .codeSignedDSAAndEDNew, signatures: signatureConfig, expectedResult: false)

            // You can't remove code signing.
            testPostValidation(oldBundle: .codeSignedDSAAndED, newBundle: .dsaAndED, signatures: signatureConfig, expectedResult: false)
        }
    }
}
