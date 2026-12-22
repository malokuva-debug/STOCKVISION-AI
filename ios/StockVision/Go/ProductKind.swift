import Foundation

/// Which picture and which filter a product gets. Only from its name, only for the eye: sales never depend on it. The same words as in web/js/kinds.js.
struct ProductKind {
    enum Group: CaseIterable { case drink, food, other; var title: String { switch self { case .drink: return tr("Drinks"); case .food: return tr("Food"); case .other: return tr("Other") } } }
    let group: Group
    let icon: String

    static func of(_ name: String) -> ProductKind {
        let n = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        func has(_ words: String) -> Bool { n.range(of: words, options: .regularExpression) != nil }
        if has(food) { return ProductKind(group: .food, icon: "fork.knife") }
        if has(cold) { return ProductKind(group: .drink, icon: "waterbottle") }
        if has(hot) { return ProductKind(group: .drink, icon: "cup.and.saucer") }
        return ProductKind(group: .other, icon: "shippingbox")
    }
    private static let food = #"sandui|sandwich|toast|tost|pic[ae]|pizza|burger|sallat|salad|sup[ae]?\b|soup|past[ae]|spaget|mish|pul[ae]\b|chicken|qebap|kebab|byrek|burek|croissant|kroasan|cake|tort|embels|akullor|ice cream|pancake|palacin|omlet|omelet|veze|\begg|patate|fries|fileto|steak|peshk|fish|rizoto|cookie|biskot|donut|muffin|brownie|tiramisu|baklav|mengjes|breakfast"#
    private static let cold = #"cola|coca|pepsi|fanta|sprite|schweppes|red ?bull|energj|\buje\b|water|leng|juice|limonad|lemonade|birr|beer|peja|heineken|corona|tuborg|\bvere\b|wine|raki|vodka|whisk|\bgin\b|\brum\b|tequila|cocktail|koktej|spritz|prosecco|champ|ajran|smoothie|shake|ice ?tea|soda|tonic"#
    private static let hot = #"kaf[ej]|coffee|espres|ma[kc]+[ih]+ato|cap+uc|kapuc|latte|americano|mocha|nescafe|\bcaj|\btea\b|kakao|cocoa|cokollate|salep"#
}
