import XCTest
import MarketsDomain

final class MarketRuleLanguageTests: XCTestCase {
    func testBoilerplateTranslationPreservesFactsAndParagraphs() {
        let source = "This market will resolve to \"Yes\" if NVIDIA closes above $150.25 on November 30, 2026 at 4:00 PM Eastern Time (ET).\n\nOtherwise, this market will resolve to \"No\"."
        let translated = MarketRuleLanguage.simplifiedChinese(source)
        XCTAssertTrue(translated.contains("如果以下条件成立，本盘口将结算为“是”："))
        XCTAssertTrue(translated.contains("否则，本盘口将结算为 “否”"))
        XCTAssertTrue(translated.contains("NVIDIA closes above $150.25 on November 30, 2026 at 4:00 PM"))
        XCTAssertTrue(translated.contains("\n\n"))
        XCTAssertTrue(translated.contains("美东时间（ET）"))
    }
    func testLinksAndCodeArePreservedExactly() {
        let source = "Resolution source: [Official results](https://example.com/official-results/Yes?No=1). `official results`\n```\nThis market will resolve to \"Yes\"\n```"
        let translated = MarketRuleLanguage.simplifiedChinese(source)
        XCTAssertTrue(translated.contains("https://example.com/official-results/Yes?No=1"))
        XCTAssertTrue(translated.contains("`official results`"))
        XCTAssertTrue(translated.contains("```\nThis market will resolve to \"Yes\"\n```"))
        XCTAssertTrue(translated.contains("[官方结果]"))
    }
    func testNamesAndNonOutcomeNoAreNotChanged() {
        let source = "Yes Bank, No Labels and NVIDIA: no later than 2026-11-30. official_results_id=42"
        XCTAssertEqual(MarketRuleLanguage.simplifiedChinese(source), source)
    }
    func testComparisonsKeepTheirDistinction() {
        let translated = MarketRuleLanguage.simplifiedChinese("greater than or equal to 50; greater than 50; less than or equal to 40; less than 40")
        XCTAssertEqual(translated, "大于或等于 50; 大于 50; 小于或等于 40; 小于 40")
    }
    func testExistingChineseIsUnchanged() {
        let source = "本盘口将按官方结果结算。标的：英伟达；价格：150 美元。"
        XCTAssertEqual(MarketRuleLanguage.simplifiedChinese(source), source)
    }
}
