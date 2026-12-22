// Which picture and which filter a product gets. Only from its name, only for the eye: sales never depend on it. The same words as in ProductKind.swift.
const FOOD = /sandui|sandwich|toast|tost|pic[ae]|pizza|burger|sallat|salad|sup[ae]?\b|soup|past[ae]|spaget|mish|pul[ae]\b|chicken|qebap|kebab|byrek|burek|croissant|kroasan|cake|tort|embels|akullor|ice cream|pancake|palacin|omlet|omelet|veze|\begg|patate|fries|fileto|steak|peshk|fish|rizoto|cookie|biskot|donut|muffin|brownie|tiramisu|baklav|mengjes|breakfast/;
const COLD = /cola|coca|pepsi|fanta|sprite|schweppes|red ?bull|energj|\buje\b|water|leng|juice|limonad|lemonade|birr|beer|peja|heineken|corona|tuborg|\bvere\b|wine|raki|vodka|whisk|\bgin\b|\brum\b|tequila|cocktail|koktej|spritz|prosecco|champ|ajran|smoothie|shake|ice ?tea|soda|tonic/;
const HOT = /kaf[ej]|coffee|espres|ma[kc]+[ih]+ato|cap+uc|kapuc|latte|americano|mocha|nescafe|\bcaj|\btea\b|kakao|cocoa|cokollate|salep/;
export function kindOf(name) {
  const n = name.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  return FOOD.test(n) ? ['food', 'food'] : COLD.test(n) ? ['drink', 'bottle'] : HOT.test(n) ? ['drink', 'cup'] : ['other', 'goods'];
}
