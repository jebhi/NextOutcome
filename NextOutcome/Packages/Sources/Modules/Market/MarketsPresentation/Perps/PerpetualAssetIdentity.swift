import Foundation

/// Display identity and search aliases never change the instrument's wire symbol.
enum PerpetualAssetIdentity {
    static func ticker(_ symbol: String) -> String {
        symbol.uppercased().split(whereSeparator: { $0 == "-" || $0 == "/" }).first.map(String.init) ?? symbol
    }

    static func canonicalTicker(_ symbol: String) -> String {
        let key = ticker(symbol)
        let alias = ["USA500": "SP500", "US100": "NAS100"][key] ?? key
        for suffix in ["USDC", "USDT", "USD", "PERP"] where alias.hasSuffix(suffix) {
            let base = String(alias.dropLast(suffix.count))
            if OfficialPerpetualAssetNames.values[base] != nil || chineseAliases[base] != nil { return base }
        }
        return alias
    }

    static func name(_ symbol: String) -> String {
        let key = canonicalTicker(symbol)
        return OfficialPerpetualAssetNames.values[key] ?? key
    }

    static func matches(_ symbol: String, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let key = canonicalTicker(symbol)
        let aliases = [symbol, ticker(symbol), key, name(symbol), key + "USD", key + "USDC", key + "USDT", key + "PERP"]
            + (chineseAliases[key] ?? [])
            + (key == "SP500" ? ["USA500", "SPX", "S&P500"] : [])
            + (key == "NAS100" ? ["US100", "NASDAQ", "NASDAQ100"] : [])
        let indexed = aliases.map(normalized)
        let terms = trimmed.split(whereSeparator: \.isWhitespace).map { normalized(String($0)) }.filter { !$0.isEmpty }
        return !terms.isEmpty && terms.allSatisfy { term in indexed.contains { $0.contains(term) } }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private static let chineseAliases: [String: [String]] = [
        "BTC": ["比特币", "大饼"], "ETH": ["以太坊", "以太币"], "SOL": ["索拉纳"],
        "DOGE": ["狗狗币"], "XRP": ["瑞波币"], "BNB": ["币安币"], "ADA": ["艾达币"],
        "AVAX": ["雪崩"], "DOT": ["波卡"], "LTC": ["莱特币"], "BCH": ["比特币现金"],
        "LINK": ["链环", "预言机"], "UNI": ["优尼"], "ZEC": ["大零币"], "HYPE": ["海波"],
        "AAPL": ["苹果"], "TSLA": ["特斯拉"], "NVDA": ["英伟达"], "MSFT": ["微软"],
        "AMZN": ["亚马逊"], "GOOGL": ["谷歌"], "GOOG": ["谷歌"], "META": ["脸书"],
        "NFLX": ["奈飞", "网飞"], "AMD": ["超微"], "COIN": ["币库"], "MSTR": ["微策略"],
        "SP500": ["标普", "标普500", "标普指数"], "NAS100": ["纳斯达克", "纳指", "纳斯达克100"],
        "XAU": ["黄金", "金"], "XAUUSD": ["黄金", "金"], "GOLD": ["黄金"],
        "XAG": ["白银"], "XAGUSD": ["白银"], "SILVER": ["白银"],
        "WTI": ["原油", "西德克萨斯原油"], "BRENT": ["原油", "布伦特原油"], "NATGAS": ["天然气"]
    ]
}
