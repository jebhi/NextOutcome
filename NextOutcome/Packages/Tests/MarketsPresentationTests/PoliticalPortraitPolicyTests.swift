import XCTest
import Foundation
import MarketsDomain
@testable import MarketsPresentation

final class PoliticalPortraitPolicyTests: XCTestCase {
    private func market(_ name: String, icon: String? = "https://example.com/person.png", image: String? = "https://example.com/banner.png") -> Market {
        Market(id: name, question: name, slug: "candidate", outcomes: [Outcome(id: "yes", title: "Yes", price: 0.6), Outcome(id: "no", title: "No", price: 0.4)],
               volume: 10, liquidity: 10, endDate: nil, isResolved: false, imageURL: image.flatMap(URL.init(string:)),
               groupItemTitle: name, iconURL: icon.flatMap(URL.init(string:)))
    }
    func testSuppliedCandidateIconWinsOverWideArtwork() {
        let candidate = market("Candidate Name")
        XCTAssertEqual(PoliticalPortraitPolicy.portrait(candidate), candidate.iconURL)
        XCTAssertEqual(PoliticalPortraitPolicy.candidateName(candidate), "Candidate Name")
    }
    func testNoSyntheticPortraitOrPartyAsPerson() {
        XCTAssertNil(PoliticalPortraitPolicy.portrait(market("Republican Party")))
        XCTAssertNil(PoliticalPortraitPolicy.portrait(market("Other")))
        XCTAssertNil(PoliticalPortraitPolicy.portrait(market("Candidate Name", icon: nil, image: nil)))
    }
    func testSuppliedImageFallbackAndInvalidScheme() {
        let candidate = market("Candidate Name", icon: nil)
        XCTAssertEqual(PoliticalPortraitPolicy.portrait(candidate), candidate.imageURL)
        XCTAssertNil(PoliticalPortraitPolicy.portrait(market("Candidate Name", icon: "file:///private/image.png", image: nil)))
    }
    func testHeaderUsesOnlyTheSingleIdentifiedPoliticalCandidate() {
        let candidate = market("Candidate Name")
        let political = Event(id: "e", title: "Election", slug: "election", markets: [candidate], volume: 10, imageURL: nil,
                              tags: [Tag(id: "p", label: "Politics", slug: "politics")])
        XCTAssertEqual(PoliticalPortraitPolicy.headerPortrait(political), candidate.iconURL)
        let sports = Event(id: "s", title: "Sports", slug: "sports", markets: [candidate], volume: 10, imageURL: nil)
        XCTAssertFalse(PoliticalPortraitPolicy.isPolitical(sports))
        XCTAssertNil(PoliticalPortraitPolicy.headerPortrait(sports))
    }
}
