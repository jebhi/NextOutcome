import Foundation
import MarketsDomain

enum HolderMapper {
    static func holders(from groups: [HolderGroupDTO]) -> [Holder] {
        var unique: [String: Holder] = [:]
        for group in groups {
            for row in group.holders {
                guard let wallet = row.proxyWallet?.trimmingCharacters(in: .whitespacesAndNewlines), !wallet.isEmpty, row.amount > 0 else { continue }
                let token = row.tokenId ?? group.tokenId ?? group.token
                let publicName = row.displayUsernamePublic == false ? nil : nonempty(row.name)
                let name = publicName ?? nonempty(row.pseudonym) ?? "Anonymous"
                let avatar = nonempty(row.profileImageOptimized) ?? nonempty(row.profileImage)
                let label = row.outcomeIndex == 0 ? "Yes" : row.outcomeIndex == 1 ? "No" : ""
                let holder = Holder(id: wallet, name: name, profileImageURL: avatar.flatMap(URL.init(string:)), outcome: label, shares: row.amount,
                    tokenID: token, outcomeIndex: row.outcomeIndex, averagePrice: row.avgPrice, currentValue: row.currentValue, totalPnL: row.totalPnl)
                if unique[holder.id].map({ $0.shares >= holder.shares }) != true { unique[holder.id] = holder }
            }
        }
        return unique.values.sorted { $0.shares == $1.shares ? $0.id < $1.id : $0.shares > $1.shares }
    }
    private static func nonempty(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? value : nil
    }
}
