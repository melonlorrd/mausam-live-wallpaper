import Foundation

/// Pure source preparation for `ShaderLibrary` (docs/build.md, Shaders and hot reload).
enum ShaderSource {
    static let commonHeaderName = "Common.h"

    /// Replaces each `#include "Common.h"` line with the header's contents. `#line` directives keep
    /// compiler messages pointing at the right file and line.
    static func inliningCommon(_ source: String, fileName: String, common: String) -> String {
        var output: [String] = []
        for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if line.trimmingCharacters(in: .whitespaces) == "#include \"\(commonHeaderName)\"" {
                output.append("#line 1 \"\(commonHeaderName)\"")
                output.append(common)
                output.append("#line \(index + 2) \"\(fileName)\"")
            } else {
                output.append(String(line))
            }
        }
        return output.joined(separator: "\n")
    }
}
