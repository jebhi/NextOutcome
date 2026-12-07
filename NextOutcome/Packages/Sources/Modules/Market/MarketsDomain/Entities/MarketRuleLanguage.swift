import Foundation

/// Translates recurring resolution boilerplate, preserving the market-specific facts.
public enum MarketRuleLanguage {
    private static let phrases: [(String, String)] = [
        ("This market will resolve to \"Yes\" if", "如果以下条件成立，本盘口将结算为“是”："),
        ("This market will resolve to \"No\" if", "如果以下条件成立，本盘口将结算为“否”："),
        ("This market resolves to \"Yes\" if", "如果以下条件成立，本盘口结算为“是”："),
        ("This market resolves to \"No\" if", "如果以下条件成立，本盘口结算为“否”："),
        ("This market will resolve to 'Yes' if", "如果以下条件成立，本盘口将结算为“是”："),
        ("This market will resolve to 'No' if", "如果以下条件成立，本盘口将结算为“否”："),
        ("The primary resolution source for this market will be", "本盘口的主要结算依据为"),
        ("The resolution source for this market will be", "本盘口的结算依据为"),
        ("The primary resolution source for this market is", "本盘口的主要结算依据为"),
        ("The resolution source for this market is", "本盘口的结算依据为"),
        ("This market will resolve to", "本盘口将结算为"),
        ("This market resolves to", "本盘口结算为"),
        ("this market will resolve", "本盘口将结算"),
        ("Otherwise, this market will resolve to", "否则，本盘口将结算为"),
        ("Otherwise, this market resolves to", "否则，本盘口结算为"),
        ("For the purposes of this market", "就本盘口而言"),
        ("For the purpose of this market", "就本盘口而言"),
        ("If the game is postponed", "如果比赛延期"),
        ("If the game is cancelled", "如果比赛取消"),
        ("If the game is canceled", "如果比赛取消"),
        ("If the match is postponed", "如果比赛延期"),
        ("If the match is cancelled", "如果比赛取消"),
        ("If the match is canceled", "如果比赛取消"),
        ("If the game ends in a tie", "如果比赛以平局结束"),
        ("If the match ends in a draw", "如果比赛以平局结束"),
        ("including overtime", "包括加时赛"),
        ("excluding overtime", "不包括加时赛"),
        ("including extra time", "包括加时赛"),
        ("excluding extra time", "不包括加时赛"),
        ("including penalty shootouts", "包括点球大战"),
        ("excluding penalty shootouts", "不包括点球大战"),
        ("regular season", "常规赛"),
        ("regular time", "常规比赛时间"),
        ("official results", "官方结果"),
        ("official result", "官方结果"),
        ("official announcement", "官方公告"),
        ("official data", "官方数据"),
        ("resolution criteria", "结算条件"),
        ("resolution source", "结算依据"),
        ("Eastern Time (ET)", "美东时间（ET）"),
        ("Eastern Time", "美东时间"),
        ("Pacific Time (PT)", "美国太平洋时间（PT）"),
        ("Pacific Time", "美国太平洋时间"),
        ("according to", "依据"),
        ("based on", "根据"),
        ("at least", "至少"),
        ("at most", "至多"),
        ("greater than or equal to", "大于或等于"),
        ("less than or equal to", "小于或等于"),
        ("greater than", "大于"),
        ("less than", "小于"),
        ("Otherwise", "否则"),
        ("\"Yes\"", "“是”"), ("\"No\"", "“否”"),
        ("'Yes'", "“是”"), ("'No'", "“否”"),
        ("“Yes”", "“是”"), ("“No”", "“否”")
    ].sorted { $0.0.count > $1.0.count }

    public static func simplifiedChinese(_ original: String) -> String {
        // URLs and code contain identifiers, not prose; leave their bytes unchanged.
        guard let protected = try? NSRegularExpression(pattern: #"https?://[^\s\]\)<>]+|```[\s\S]*?```|`[^`\n]*`"#) else { return original }
        let full = original as NSString
        let matches = protected.matches(in: original, range: NSRange(location: 0, length: full.length))
        var cursor = 0, result = ""
        for match in matches {
            result += translate(full.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            result += full.substring(with: match.range)
            cursor = NSMaxRange(match.range)
        }
        result += translate(full.substring(from: cursor))
        return result
    }

    private static func translate(_ text: String) -> String {
        phrases.reduce(text) { result, phrase in
            let escaped = NSRegularExpression.escapedPattern(for: phrase.0)
            guard let regex = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_])" + escaped + "(?![A-Za-z0-9_])", options: [.caseInsensitive]) else { return result }
            return regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: phrase.1)
        }
    }
}
