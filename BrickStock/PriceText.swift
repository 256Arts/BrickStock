import SwiftUI

extension Text {
    /// A price in `code`, formatted by Foundation (so the symbol and "US$"/"CA$" follow the user's locale), with what carries
    /// no information in secondary color: the currency symbol, and every leading zero, including the separator ("0.062" reads as
    /// **62**, "0.07" as **7**). Shows the currency's own decimals (cents), plus one more only when the value has a half cent, up to
    /// `maxDigits` (the inventory's precision), so a single half-cent lot doesn't lengthen every price.
    /// `narrowSymbol` writes just the symbol ("$", never "US$"), for lists where the qualifier would repeat on every item
    /// (the totals keep it); `showsSymbol: false` leaves it out (table columns name the currency in their header).
    static func price(_ value: Double, code: String, maxDigits: Int = 2, narrowSymbol: Bool = false, showsSymbol: Bool = true) -> Text {
        let base = PriceDigits.minorDigits(code)
        let scaled = value * pow(10, Double(base))
        let digits = maxDigits > base && abs(scaled - scaled.rounded()) > 0.01 ? min(maxDigits, base + 1) : base
        var string: AttributedString
        if showsSymbol {
            var style = FloatingPointFormatStyle<Double>.Currency(code: code).precision(.fractionLength(digits))
            if narrowSymbol { style = style.presentation(.narrow) }
            string = value.formatted(style.attributed)
        } else {
            string = value.formatted(.number.precision(.fractionLength(digits)).attributed)
        }
        let integerIsZero = string.runs.contains { $0.numberPart == Part.integer && string[$0.range].characters.allSatisfy { $0 == "0" } }
        for run in string.runs {
            if run.numberSymbol == Symbol.currency {
                string[run.range].foregroundColor = .secondary
            } else if integerIsZero && (run.numberPart == Part.integer || run.numberSymbol == Symbol.decimalSeparator) {
                string[run.range].foregroundColor = .secondary
            } else if integerIsZero && run.numberPart == Part.fraction {
                // Leading zeros of the fraction ("0.0" of 0.07), keeping the last digit so 0.00 still shows a value.
                let characters = string[run.range].characters
                let zeros = min(characters.prefix { $0 == "0" }.count, characters.count - 1)
                let end = string.index(run.range.lowerBound, offsetByCharacters: zeros)
                string[run.range.lowerBound ..< end].foregroundColor = .secondary
            }
        }
        return Text(string)
    }
}

private typealias Part = AttributeScopes.FoundationAttributes.NumberFormatAttributes.NumberPartAttribute.NumberPart

private typealias Symbol = AttributeScopes.FoundationAttributes.NumberFormatAttributes.SymbolAttribute.Symbol

enum PriceDigits {
    /// 2 for dollars and euros, 0 for yen, 3 for dinars.
    static func minorDigits(_ code: String) -> Int {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.maximumFractionDigits
    }
}
