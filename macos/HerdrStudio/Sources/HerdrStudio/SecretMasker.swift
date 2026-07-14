import Foundation

enum SecretMasker {
    static func mask(_ text: String) -> String {
        let replacements = [
            (
                #"(?i)\b((?:[a-z0-9]+[_-])*(?:api[_-]?key|access[_-]?token|token|password|secret))(\s*[:=]\s*)(["']?)[^\s,"']+"#,
                "$1$2$3[REDACTED]"
            ),
            (
                #"(?i)(authorization\s*:\s*bearer\s+)[^\s]+"#,
                "$1[REDACTED]"
            ),
            (#"\bsk-[A-Za-z0-9_-]{8,}\b"#, "[REDACTED]"),
        ]

        return replacements.reduce(text) { result, replacement in
            guard let expression = try? NSRegularExpression(pattern: replacement.0) else {
                return result
            }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            return expression.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: replacement.1
            )
        }
    }
}
