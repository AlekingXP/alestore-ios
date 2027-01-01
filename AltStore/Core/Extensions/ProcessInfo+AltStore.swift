//
//  ProcessInfo+SideStore.swift
//  SideStore
//
//  Created by ny on 10/23/24.
//  Copyright © 2024 SideStore. All rights reserved.
//

import Foundation

extension ProcessInfo {
    public var shortVersion: String {
        operatingSystemVersionString
            .replacingOccurrences(of: "Version ", with: "")
            .replacingOccurrences(of: "Build ", with: "")
    }
    
    public var operatingSystemBuild: String {
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        if size > 0 {
            var osversion = [CChar](repeating: 0, count: size)
            if sysctlbyname("kern.osversion", &osversion, &size, nil, 0) == 0 {
                return String(cString: osversion)
            }
        }
        if let start = shortVersion.range(of: "(")?.upperBound,
           let end = shortVersion.range(of: ")")?.lowerBound {
            return String(shortVersion[start..<end].replacingOccurrences(of: "Build ", with: ""))
        } else {
            return "???"
        }
    }
}
