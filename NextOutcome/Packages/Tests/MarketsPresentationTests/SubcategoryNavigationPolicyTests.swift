import XCTest
@testable import MarketsPresentation
import MarketsDomain
import DesignSystem

final class SubcategoryNavigationPolicyTests: XCTestCase {
    func testCultureMusicUsesTheSuppliedRelatedTagForItsDestination() {
        let culture = HubTab.topic("pop-culture", "Culture", "culture-tag")
        let music = Tag(id: "music-tag", label: "Music", slug: "music")

        let destination = SubcategoryNavigationPolicy.destinationCategory(for: music, in: culture)

        XCTAssertEqual(destination?.id, music.slug)
        XCTAssertEqual(destination?.title, music.label)
        XCTAssertEqual(destination?.tagID, music.id)
    }

    func testTechNvidiaUsesTheSuppliedRelatedTagForItsDestination() {
        let tech = HubTab.topic("tech", "Tech", "tech-tag")
        let nvidia = Tag(id: "nvidia-tag", label: "NVIDIA", slug: "nvidia")

        let destination = SubcategoryNavigationPolicy.destinationCategory(for: nvidia, in: tech)

        XCTAssertEqual(destination?.id, nvidia.slug)
        XCTAssertEqual(destination?.title, nvidia.label)
        XCTAssertEqual(destination?.tagID, nvidia.id)
    }

    func testOtherCategoryTagsKeepTheirInlineFilterBehavior() {
        let finance = HubTab.topic("finance", "Finance", "finance-tag")
        let culture = HubTab.topic("pop-culture", "Culture", "culture-tag")
        let tech = HubTab.topic("tech", "Tech", "tech-tag")
        let nvidia = Tag(id: "nvidia-tag", label: "NVIDIA", slug: "nvidia")
        let music = Tag(id: "music-tag", label: "Music", slug: "music")
        let science = Tag(id: "science-tag", label: "Science", slug: "science")

        XCTAssertNil(SubcategoryNavigationPolicy.destinationCategory(for: nvidia, in: finance))
        XCTAssertNil(SubcategoryNavigationPolicy.destinationCategory(for: music, in: finance))
        XCTAssertNil(SubcategoryNavigationPolicy.destinationCategory(for: science, in: culture))
        XCTAssertNil(SubcategoryNavigationPolicy.destinationCategory(for: music, in: tech))
    }
}
