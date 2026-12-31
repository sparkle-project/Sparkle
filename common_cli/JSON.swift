//
//  JSON.swift
//  Sparkle
//
//  Created on 12/31/26.
//  Copyright © 2026 Sparkle Project. All rights reserved.
//

import Foundation

func printJSON(_ object: [String: Any]) throws {
    let jsonData = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: jsonData, as: UTF8.self))
}
