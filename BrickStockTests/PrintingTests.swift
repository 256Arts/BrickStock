import BrickStoreKit
import PDFKit
import Testing
@testable import BrickStock

@MainActor
struct PrintingTests {
    private func job(_ template: PrintTemplate, lots count: Int) -> PrintJob {
        let lots = (0 ..< count).map { index -> BrickLink.Lot in
            var lot = BrickLink.Lot()
            lot.quantity = index + 1
            lot.price = 0.5
            lot.remarks = index.isMultiple(of: 2) ? "Box \(index)" : ""
            return lot
        }
        return PrintJob(title: "Test", currencyCode: "USD", template: template, paper: .letter, lots: lots)
    }

    @Test(arguments: PrintTemplate.allCases)
    func everyLotIsOnAPage(_ template: PrintTemplate) {
        let job = job(template, lots: 100)
        #expect(job.pages.flatMap { $0 }.count == 100)
        #expect(job.pages.count > 1)
    }

    @Test func emptyInventoryStillHasAPage() {
        #expect(job(.classicList, lots: 0).pages.count == 1)
    }

    @Test(arguments: PrintTemplate.allCases)
    func pdfHasOnePagePerPage(_ template: PrintTemplate) throws {
        let job = job(template, lots: 60)
        let document = try #require(PDFDocument(data: job.pdfData()))
        #expect(document.pageCount == job.pages.count)
    }

    @Test func pickListSortsByLocationWithBlanksLast() {
        let sorted = job(.pickList, lots: 5).orderedLots.map(\.remarks)
        #expect(sorted == ["Box 0", "Box 2", "Box 4", "", ""])
    }

    @Test func settingsEnumsRoundTrip() {
        for condition in BrickLink.Condition.allCases { #expect(BrickLink.Condition(rawValue: condition.rawValue) == condition) }
        for price in BrickLink.PriceGuide.PriceType.allCases { #expect(BrickLink.PriceGuide.PriceType(rawValue: price.rawValue) == price) }
        for action in BrickLink.MissingPriceGuideAction.allCases { #expect(BrickLink.MissingPriceGuideAction(rawValue: action.rawValue) == action) }
    }
}
