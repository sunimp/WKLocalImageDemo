//
//  MIMETypeResolver.swift
//  LocalImageCore
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import UniformTypeIdentifiers

public enum MIMETypeResolver {
    public static func mimeType(forPathExtension ext: String) -> String {
        let lower = ext.lowercased()
        switch lower {
        case "html", "htm":
            return "text/html; charset=utf-8"
        case "js", "mjs":
            return "application/javascript; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "json":
            return "application/json; charset=utf-8"
        default:
            if let utType = UTType(filenameExtension: lower),
               let preferred = utType.preferredMIMEType {
                return preferred
            }
            return "application/octet-stream"
        }
    }

    public static func mimeType(for url: URL) -> String {
        mimeType(forPathExtension: url.pathExtension)
    }
}
