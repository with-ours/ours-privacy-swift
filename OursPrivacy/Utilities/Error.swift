//
//  Error.swift
//  OursPrivacy
//
//  Copyright © 2025 Ours Wellness Inc.  All rights reserved.
//
//  Created by Yarden Eitan on 6/10/16.
//  Copyright © 2016 Mixpanel. All rights reserved.
//

import Foundation

class Assertions {
    static let assertClosure: @Sendable (Bool, String, StaticString, UInt) -> Void = {
        Swift.assert($0, $1, file: $2, line: $3)
    }
}

func MPAssert(_ condition: @autoclosure () -> Bool,
              _ message: @autoclosure () -> String = "",
              file: StaticString = #file,
              line: UInt = #line) {
    Assertions.assertClosure(condition(), message(), file, line)
}
