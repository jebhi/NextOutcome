import Foundation

public enum TopicSymbol {
    public static func name(for topic: String) -> String {
        let s = topic.lowercased()
        let symbols: [(String, String)] = [
            ("all", "square.grid.2x2"), ("trump", "building.columns"),
            ("politic", "building.columns"), ("election", "checkmark.seal"), ("midterm", "checkmark.seal"),
            ("bitcoin", "bitcoinsign.circle"), ("btc", "bitcoinsign.circle"), ("crypto", "bitcoinsign.circle"),
            ("ethereum", "diamond"), ("solana", "sun.max"), ("up", "arrow.up.arrow.down"),
            ("above", "arrow.up.to.line"), ("range", "slider.horizontal.3"), ("hit", "scope"),
            ("basket", "basketball"), ("nba", "basketball"), ("soccer", "soccerball"),
            ("football", "american.football"), ("tennis", "tennisball"), ("baseball", "baseball"),
            ("esport", "gamecontroller"), ("combo", "square.stack.3d.up"), ("commodit", "shippingbox"),
            ("compute", "cpu"), ("breaking", "bolt"), ("spain", "flag"), ("art", "paintpalette"),
            ("hockey", "hockey.puck"), ("sport", "sportscourt"), ("game", "gamecontroller"),
            ("tech", "cpu"), ("ai", "sparkles"), ("science", "atom"), ("econom", "chart.line.uptrend.xyaxis"),
            ("finance", "banknote"), ("fed", "building.columns"), ("earn", "dollarsign.circle"),
            ("culture", "theatermasks"), ("music", "music.note"), ("movie", "film"),
            ("world", "globe"), ("war", "shield"), ("iran", "globe.asia.australia"),
            ("climate", "cloud.sun"), ("weather", "cloud.sun"), ("new", "sparkles"),
            ("live", "dot.radiowaves.left.and.right"), ("future", "chart.bar"), ("trend", "flame")
        ]
        return symbols.first { s.contains($0.0) }?.1 ?? "tag"
    }
}
